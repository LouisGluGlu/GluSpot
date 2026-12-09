import AVFoundation
import MediaPlayer
import Observation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// 播放顺序 (stored under "repeat"; "all" and "one" are the values from before 6.54).
enum RepeatMode: String, CaseIterable {
    case all, shuffle, one

    var label: String { switch self { case .all: "列表循环"; case .shuffle: "随机播放"; case .one: "单曲循环" } }
    var symbol: String { switch self { case .all: "repeat"; case .shuffle: "shuffle"; case .one: "repeat.1" } }
    /// The next one a tap moves to. 私人漫游 has only its own order (shown as 漫游) and 单曲循环.
    func next(roaming: Bool) -> RepeatMode {
        if roaming { return self == .one ? .all : .one }
        switch self { case .all: return .shuffle; case .shuffle: return .one; case .one: return .all }
    }
}

/// 随机播放: the order the queue is heard in, a round at a time. Each round plays every song once; the
/// next round is dealt the moment the last song of this one starts, so what comes next is always known
/// (the play bar shows it) and never the song just heard. Back goes the way the songs were heard.
struct ShuffleOrder {
    private(set) var order: [Int]
    private(set) var at = 0
    private var count: Int

    init<R: RandomNumberGenerator>(count: Int, current: Int, using random: inout R) {
        self.count = count
        order = [current] + (0..<count).filter { $0 != current }.shuffled(using: &random)
        deal(using: &random)
    }

    init(count: Int, current: Int) { var r = SystemRandomNumberGenerator(); self.init(count: count, current: current, using: &r) }

    var current: Int { order[at] }
    var upNext: Int { order[at + 1] }
    var before: Int? { at > 0 ? order[at - 1] : nil }

    mutating func forward() { var r = SystemRandomNumberGenerator(); forward(using: &r) }
    mutating func forward<R: RandomNumberGenerator>(using random: inout R) { at += 1; deal(using: &random) }
    mutating func back() { if at > 0 { at -= 1 } }

    /// A song put into the queue at [i] (playNext / playNow): everything after shifts, and it comes next.
    mutating func inserted(at i: Int) {
        order = order.map { $0 >= i ? $0 + 1 : $0 }
        order.insert(i, at: at + 1)
        count += 1
    }

    /// The song at [i] chosen from the list: it plays now, and the round goes on from there.
    mutating func jumped(to i: Int) {
        guard i != current else { return }
        if let later = order.indices.dropFirst(at + 1).first(where: { order[$0] == i }) { order.remove(at: later) }
        order.insert(i, at: at + 1)
        at += 1
        var r = SystemRandomNumberGenerator(); deal(using: &r)
    }

    private mutating func deal<R: RandomNumberGenerator>(using random: inout R) {
        guard at == order.count - 1 else { return }
        var round = Array(0..<count).shuffled(using: &random)
        if count > 1, round.first == order.last { round.swapAt(0, Int.random(in: 1..<count, using: &random)) }
        order += round
    }
}

/// The queue and the audio engine. AVPlayer streams; addresses are asked for just before they are needed.
@MainActor @Observable
final class Player {
    private(set) var queue: [Song] = []
    private(set) var index = 0
    private(set) var playing = false
    private(set) var loading = false
    private(set) var stream: AudioStream?
    private(set) var lyrics = Lyrics.empty
    /// Which source the shown lyrics came from.
    private(set) var lyricOrigin: LyricOrigin?
    /// Songs' own covers, where another one was chosen.
    private(set) var ownArt: [String: String] = [:]
    private(set) var plan = SeaPlan.plain
    /// The cover's colours, and its main one (nil until known).
    private(set) var pool: [SeaColors.Swatch] = []
    private(set) var tint: Rgb?
    /// Which way the last skip went (1 next, -1 previous): song-change motion follows it.
    private(set) var direction = 1
    private var roam: (() async -> [Song])?
    @ObservationIgnored private var roamTask: Task<Void, Never>?
    let history = PlayHistory()
    @ObservationIgnored private var heardMs = 0
    @ObservationIgnored private var counted = false
    /// Coarse position for the slider; animations read livePositionMs.
    private(set) var positionMs = 0
    var message: String?
    var repeatMode = RepeatMode(rawValue: UserDefaults.standard.string(forKey: "repeat") ?? "") ?? .all {
        didSet {
            UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeat")
            // From the song playing: switched on, a round starts with it; switched off, the list goes on from it.
            reshuffle()
            dropPrefetched()
        }
    }
    /// 随机播放's order; nil in the other orders and while roaming (漫游 has its own).
    @ObservationIgnored private var shuffle: ShuffleOrder?
    private var shuffling: Bool { repeatMode == .shuffle && roam == nil }

    private func reshuffle() { shuffle = shuffling && !queue.isEmpty ? ShuffleOrder(count: queue.count, current: index) : nil }

    /// The queue position [by] songs away in the order heard (1 next, -1 previous), nil when there is none.
    private func position(_ by: Int) -> Int? {
        guard !queue.isEmpty else { return nil }
        if let shuffle {
            return by > 0 ? shuffle.upNext : by < 0 ? shuffle.before : index
        }
        return (index + by + queue.count) % queue.count
    }
    var quality = UserDefaults.standard.string(forKey: "quality") ?? "exhigh" {
        didSet { UserDefaults.standard.set(quality, forKey: "quality"); dropPrefetched(); if quality != oldValue { reloadQuality() } }
    }

    var current: Song? { queue.indices.contains(index) ? queue[index] : nil }
    var durationMs: Int {
        // Never asked of the item here: that can wait for the network, on the main thread.
        itemDurationMs > 0 ? itemDurationMs : current?.durationMs ?? 0
    }
    var livePositionMs: Int {
        // Until a seek lands the clock may still be at the old place: the new one counts from the tap.
        if let t = seekTarget { return t }
        let t = av.currentTime().seconds
        return base + (t.isFinite ? max(0, Int(t * 1000)) : 0)
    }

    @ObservationIgnored private let api: NeteaseApi
    @ObservationIgnored let streams: Streams
    @ObservationIgnored private let av = AVPlayer()
    /// 播完再停止: the song ends and nothing follows.
    var stopAtEnd = false
    /// The sleep timer's fade (1: full volume).
    @ObservationIgnored var fade: Float = 1 { didSet { av.volume = fade } }
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var detailTask: Task<Void, Never>?
    @ObservationIgnored private var lyricTask: Task<Void, Never>?
    /// The next song's lyrics, fetched while this one plays so a skip shows them at once.
    @ObservationIgnored private var nextWords: (id: String, task: Task<(lyrics: Lyrics, origin: LyricOrigin?), Never>)?
    @ObservationIgnored private var prefetchTask: Task<Void, Never>?
    @ObservationIgnored private var prefetched: (id: String, stream: AudioStream, at: Date)?
    @ObservationIgnored private var statusWatch: NSKeyValueObservation?
    @ObservationIgnored private var controlWatch: NSKeyValueObservation?
    @ObservationIgnored private var retried = false
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var resumeAfterInterruption = false
    @ObservationIgnored private var wantsPlay = false
    @ObservationIgnored private var seekTarget: Int?
    @ObservationIgnored private var seeking = false
    /// Where the item playing starts in the song (a FLAC sought in starts at the frame sought).
    @ObservationIgnored private var base = 0
    @ObservationIgnored private var itemDurationMs = 0
    @ObservationIgnored private var flac: FlacSource?
    @ObservationIgnored private var flacTask: Task<FlacSource?, Never>?
    @ObservationIgnored private var durationWatch: NSKeyValueObservation?
    /// Counts seeks, for views that show the position while nothing plays.
    private(set) var seeks = 0

    init(api: NeteaseApi, streams: Streams) {
        self.api = api
        self.streams = streams
        av.allowsExternalPlayback = false
        controlWatch = av.observe(\.timeControlStatus) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.playing = self.av.timeControlStatus != .paused
                // With no item yet the address is still being asked for.
                self.loading = self.wantsPlay && (self.av.currentItem == nil || self.av.timeControlStatus == .waitingToPlayAtSpecifiedRate)
                self.publish()
            }
        }
        _ = av.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        let nc = NotificationCenter.default
        nc.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let item = note.object as? AVPlayerItem
            MainActor.assumeIsolated {
                guard let self, item === self.av.currentItem else { return }
                self.failures = 0
                if self.stopAtEnd { self.stopAtEnd = false; self.pause(); self.seek(0); return }
                if self.repeatMode == .one { self.seek(0); self.av.play() } else { self.step(1) }
            }
        }
        #if os(iOS)
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            MainActor.assumeIsolated { self?.interrupted(type: type, options: options) }
        }
        nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            MainActor.assumeIsolated {
                // Headphones unplugged: the system stops the music, and it stays stopped.
                if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { self?.pause() }
            }
        }
        #endif
        remoteCommands()
    }

    // MARK: control

    func play(_ songs: [Song], at i: Int) {
        guard songs.indices.contains(i) else { return }
        queue = songs
        index = i
        failures = 0
        roam = nil
        reshuffle()
        load(autoplay: true)
    }

    func playNext(_ song: Song) {
        if queue.isEmpty { play([song], at: 0) } else { queue.insert(song, at: index + 1); shuffle?.inserted(at: index + 1); dropPrefetched() }
    }

    /// What comes next changed: an address already asked for, or on its way, no longer fits.
    private func dropPrefetched() {
        prefetchTask?.cancel()
        prefetchTask = nil
        prefetched = nil
    }

    /// 私人漫游: more songs are asked for as the queue runs out.
    func playRoam(_ songs: [Song], more: @escaping () async -> [Song]) {
        play(songs, at: 0)
        roam = more
        shuffle = nil
    }

    var roaming: Bool { roam != nil }

    private func feedRoam() {
        guard let more = roam, index >= queue.count - 2, roamTask == nil else { return }
        roamTask = Task { [weak self] in
            let songs = await more()
            guard let self else { return }
            self.roamTask = nil
            if self.roam != nil { self.queue += songs.filter { s in !self.queue.contains { $0.id == s.id } } }
        }
    }

    func jump(to i: Int) { if queue.indices.contains(i) { index = i; shuffle?.jumped(to: i); failures = 0; load(autoplay: true) } }

    func toggle() { if playing || (loading && wantsPlay) { pause() } else { resume() } }

    func resume() {
        guard current != nil else { return }
        wantsPlay = true
        // A failed or missing item needs a fresh address.
        if av.currentItem == nil || av.currentItem?.status == .failed { load(autoplay: true); return }
        activate()
        av.play()
    }

    func pause() { wantsPlay = false; resumeAfterInterruption = false; av.pause() }

    func step(_ by: Int) {
        guard let to = position(by) else { return }
        direction = by < 0 ? -1 : 1
        if by > 0 { shuffle?.forward() } else if by < 0 { shuffle?.back() }
        index = to
        load(autoplay: true)
    }

    /// Back: over three seconds in, the song starts again.
    func previous() { livePositionMs > 3000 ? seek(0) : step(-1) }

    func next() { failures = 0; step(1) }

    /// A backward swipe: the song before, however far in this one is; at the first song, its start.
    func skipBack() { failures = 0; if shuffle.map({ $0.before != nil }) ?? (index > 0) { step(-1) } else { seek(0) } }

    var willPlay: Bool { wantsPlay }

    /// Puts the song right after the one playing and plays it, without touching the rest of the queue.
    func playNow(_ song: Song) {
        if queue.isEmpty { play([song], at: 0); return }
        queue.insert(song, at: index + 1)
        shuffle?.inserted(at: index + 1)
        step(1)
    }

    /// The remembered cover, so the page, the bar and the lock screen all show it.
    private func dress() {
        guard let s = current, let chosen = LyricService.coverChoice(s.id), chosen != s.artworkUrl else { return }
        if ownArt[s.id] == nil { ownArt[s.id] = s.artworkUrl }
        queue[index].artworkUrl = chosen
    }

    func chooseCover(_ url: String?) {
        guard let s = current else { return }
        LyricService.setCoverChoice(s.id, url)
        if let url { if ownArt[s.id] == nil { ownArt[s.id] = s.artworkUrl }; queue[index].artworkUrl = url }
        else if let own = ownArt[s.id] { queue[index].artworkUrl = own }
        if let now = current { loadDetails(now) }
    }

    /// Use this source for the song from now on (nil: back to automatic).
    func chooseLyrics(_ o: LyricOrigin?) {
        guard let s = current else { return }
        LyricService.setLyricChoice(s.id, o)
        loadDetails(s)
    }

    /// The song a swipe would bring: in 随机播放 the one heard next or before.
    func neighbour(_ by: Int) -> Song? {
        if shuffle != nil { return position(by).map { queue[$0] } }
        return queue.indices.contains(index + by) ? queue[index + by] : nil
    }

    func seek(_ ms: Int) {
        positionMs = ms
        seekTarget = ms
        seeks += 1
        // One at a time: taps in quick succession only move where the next one goes.
        if !seeking { land() }
    }

    private func land() {
        guard let ms = seekTarget, let item = av.currentItem else { seekTarget = nil; seeking = false; return }
        seeking = true
        Task { [weak self] in
            guard let self else { return }
            // A FLAC is started again at the very frame; anything else the player seeks well by itself.
            let source = await self.flacTask?.value
            guard self.av.currentItem === item else { return }
            if self.seekTarget != ms { self.land(); return }
            if let made = await source?.item(at: ms) {
                guard self.av.currentItem === item else { return }
                if self.seekTarget != ms { self.land(); return }
                self.flac = source
                self.base = made.startMs
                self.attach(made.item)
                await made.item.seek(to: CMTime(value: CMTimeValue(max(0, ms - made.startMs)), timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
                guard self.av.currentItem === made.item else { return }
                if self.wantsPlay { self.av.play() }
            } else {
                await item.seek(to: CMTime(value: CMTimeValue(max(0, ms - self.base)), timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
                guard self.av.currentItem === item else { return }
            }
            if self.seekTarget != ms { self.land(); return }
            self.seekTarget = nil
            self.seeking = false
            self.publish()
        }
    }

    func stop() {
        loadTask?.cancel()
        detailTask?.cancel()
        prefetchTask?.cancel()
        wantsPlay = false
        roam = nil
        shuffle = nil
        av.replaceCurrentItem(with: nil)
        queue = []
        index = 0
        lyrics = .empty
        plan = .plain
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    /// Plays another candidate the 自定义音源 found for this song, from here, and keeps the choice.
    func pickSource(_ option: ProviderStore.Option) {
        guard let song = current else { return }
        streams.providers.pick(song.id, option)
        prefetched = nil
        reloadQuality()
    }

    func reloadQuality() { if current != nil { load(autoplay: wantsPlay, from: livePositionMs) } }

    // MARK: loading

    private func load(autoplay: Bool, from start: Int = 0) {
        dress()
        guard let song = current else { return }
        loadTask?.cancel()
        prefetchTask?.cancel()
        prefetchTask = nil
        statusWatch = nil
        if start == 0 { retried = false }
        wantsPlay = autoplay
        loading = true
        stream = nil
        positionMs = start
        seekTarget = nil
        seeking = false
        av.replaceCurrentItem(with: nil)
        publish()
        if start == 0 { loadDetails(song); heardMs = 0; counted = false }
        feedRoam()
        // Between songs in the background there is no audio to keep the app running.
        let hold = BackgroundHold()
        loadTask = Task { [weak self, streams, quality] in
            defer { hold.end() }
            do {
                let s: AudioStream
                if let p = self?.prefetched, p.id == song.id, Date().timeIntervalSince(p.at) < 600 { s = p.stream }
                else { s = try await streams.stream(song, level: quality) }
                guard !Task.isCancelled, let self, self.current?.id == song.id else { return }
                self.prefetched = nil
                self.start(s, at: start)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.failed(song, error.localizedDescription)
            }
        }
    }

    private func start(_ s: AudioStream, at ms: Int) {
        stream = s
        base = 0
        itemDurationMs = 0
        flac = nil
        flacTask = s.type.lowercased() == "flac" && s.headers.isEmpty ? Task { await FlacSource.open(s.url) } : nil
        // A 自定义音源 may need headers sent along, and may name a container its server does not.
        var options: [String: Any] = [:]
        if !s.headers.isEmpty { options["AVURLAssetHTTPHeaderFieldsKey"] = s.headers }
        if let mime = s.mime { options[AVURLAssetOverrideMIMETypeKey] = mime }
        let item = options.isEmpty ? AVPlayerItem(url: s.url) : AVPlayerItem(asset: AVURLAsset(url: s.url, options: options))
        attach(item)
        durationWatch = item.observe(\.duration) { [weak self] item, _ in
            let d = item.duration.seconds
            Task { @MainActor [weak self] in if d.isFinite, d > 0, item === self?.av.currentItem { self?.itemDurationMs = Int(d * 1000) } }
        }
        if ms > 1 { seek(ms) }
        if wantsPlay { activate(); av.play() } else { loading = false }
        if s.trial { message = "只有试听片段" }
    }

    private func attach(_ item: AVPlayerItem) {
        statusWatch = item.observe(\.status) { [weak self] item, _ in
            Task { @MainActor [weak self] in
                guard let self, item === self.av.currentItem else { return }
                if item.status == .readyToPlay { self.publish() }
                if item.status == .failed, let song = self.current {
                    // The address may have gone stale: ask once more, from here.
                    if !self.retried { self.retried = true; self.load(autoplay: self.wantsPlay, from: max(1, self.positionMs)) }
                    else { self.failed(song, "播放失败") }
                }
            }
        }
        av.replaceCurrentItem(with: item)
    }

    private func failed(_ song: Song, _ why: String) {
        message = "《\(song.title)》\(why)"
        loading = false
        failures += 1
        // Skip what will not play, but never loop round a whole unplayable queue.
        if wantsPlay, queue.count > 1, failures < min(5, queue.count) { step(1) } else { wantsPlay = false }
    }

    private func loadDetails(_ song: Song) {
        detailTask?.cancel()
        lyricTask?.cancel()
        lyrics = .empty
        lyricOrigin = nil
        artwork = nil
        plan = .plain
        // Lyrics come on their own, without waiting for the cover and its colours.
        let ready = nextWords?.id == song.id ? nextWords?.task : nil
        lyricTask = Task { [weak self, api] in
            async let chorus = LyricService.isNetease(song.id) ? api.chorusStartMs(song.id) : nil
            // A prefetch that came back empty (offline at the time) is tried again.
            var found = await ready?.value
            if found?.lyrics.lines.isEmpty ?? true { found = await Player.words(song, api) }
            guard let found else { return }
            guard !Task.isCancelled, let self else { return }
            self.lyrics = found.lyrics
            self.lyricOrigin = found.origin
            self.prefetchWords()
            let c = await chorus
            guard !Task.isCancelled else { return }
            let section = SeaClimax.lyricSection(found.lyrics.lines.map { .init(ms: $0.startMs, text: $0.text) }, durationMs: song.durationMs)
            self.plan.changeEndMs = SeaClimax.choose(c, section, durationMs: song.durationMs)
        }
        detailTask = Task { [weak self] in
            async let cover = Player.image(song.artworkUrl, 600)
            // The size Android picks colours from; another size gives other colours.
            async let small = Player.image(song.artworkUrl, 200)
            let image = await cover, sample = await small
            guard !Task.isCancelled, let self else { return }
            // Counting colours would hold the page up for a moment, so it is done elsewhere.
            let (pool, tint) = await Task.detached { () -> ([SeaColors.Swatch], Rgb?) in
                let cover = sample ?? image
                return (cover.map { CoverPalette.pool($0) } ?? [], Tint.album(cover.map { CoverPalette.pool($0, 12) } ?? []))
            }.value
            guard !Task.isCancelled else { return }
            self.pool = pool
            self.tint = tint
            let second = tint.map { SeaColors.second($0, pool) }
            self.artwork = image
            // Without a cover the page stays the plain theme surface; the chorus time may already be known.
            if !pool.isEmpty, let tint {
                // 随副歌变色: the more vivid of the two always comes at the chorus (one of them is the 纯色 colour).
                let (a, b) = second.map { SeaColors.vivid($0) < SeaColors.vivid(tint) ? ($0, tint) : (tint, $0) } ?? (tint, nil)
                self.plan = SeaPlan(first: a, second: b, changeEndMs: self.plan.changeEndMs)
            }
            self.publish()
        }
    }

    /// Fetches the next song's lyrics in the background (one song ahead).
    private func prefetchWords() {
        guard queue.count > 1 else { return }
        let next = queue[(index + 1) % queue.count]
        guard next.id != current?.id, nextWords?.id != next.id else { return }
        nextWords?.task.cancel()
        let api = api
        nextWords = (id: next.id, task: Task { await Player.words(next, api) })
    }

    /// An introduction has no lyrics to look for.
    nonisolated private static func words(_ song: Song, _ api: NeteaseApi) async -> (lyrics: Lyrics, origin: LyricOrigin?) {
        Dj.isVoice(song.id) ? (.empty, nil) : await LyricService(api: api).load(song)
    }

    nonisolated private static func image(_ url: String, _ px: Int) async -> UIImage? {
        guard let u = Art.sized(url, px), let (d, _) = try? await URLSession.shared.data(from: u) else { return nil }
        return UIImage(data: d)
    }

    private func tick() {
        if av.currentItem != nil { positionMs = livePositionMs }
        if av.timeControlStatus == .playing, let song = current {
            heardMs += 250
            history.heard(250, song.id)
            // A listen counts after thirty seconds, or half of a shorter song.
            if !counted, !Dj.isVoice(song.id), heardMs >= (durationMs > 0 ? min(30_000, durationMs / 2) : 30_000) { counted = true; history.record(song) }
        }
        // The next address is ready before this song ends.
        guard durationMs > 0, durationMs - positionMs < 40_000, queue.count > 1, repeatMode != .one, prefetchTask == nil,
              let after = position(1) else { return }
        let song = queue[after]
        if prefetched?.id == song.id { return }
        prefetchTask = Task { [weak self, streams, quality] in
            let s = try? await streams.stream(song, level: quality)
            guard !Task.isCancelled, let self else { return }
            if let s { self.prefetched = (id: song.id, stream: s, at: Date()) }
        }
    }

    // MARK: system

    private func activate() {
        #if os(iOS)
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, policy: .longFormAudio)
        try? s.setActive(true)
        #endif
    }

    #if os(iOS)
    private func interrupted(type: UInt?, options: UInt) {
        guard let type, let kind = AVAudioSession.InterruptionType(rawValue: type) else { return }
        if kind == .began {
            // A second interruption before the first ends must not forget that music was playing.
            let again = resumeAfterInterruption || wantsPlay
            pause()
            resumeAfterInterruption = again
        } else if resumeAfterInterruption {
            resumeAfterInterruption = false
            if AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) { resume() }
        }
    }
    #endif

    private func remoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ run: @escaping @MainActor (Player) -> Void) {
            command.addTarget { [weak self] _ in
                Task { @MainActor [weak self] in if let self { run(self) } }
                return .success
            }
        }
        on(c.playCommand) { $0.resume() }
        on(c.pauseCommand) { $0.pause() }
        on(c.togglePlayPauseCommand) { $0.toggle() }
        on(c.nextTrackCommand) { $0.next() }
        on(c.previousTrackCommand) { $0.previous() }
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let ms = Int(e.positionTime * 1000)
            Task { @MainActor [weak self] in self?.seek(ms) }
            return .success
        }
    }

    @ObservationIgnored private(set) var artwork: UIImage?

    private func publish() {
        guard let song = current else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title, MPMediaItemPropertyArtist: song.artist, MPMediaItemPropertyAlbumTitle: song.album,
            MPMediaItemPropertyPlaybackDuration: Double(durationMs) / 1000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(av.currentItem == nil ? positionMs : livePositionMs) / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: av.timeControlStatus == .playing ? 1.0 : 0.0,
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = Self.mediaArtwork(artwork) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// Outside the main actor: the system calls the handler on its own queue.
    nonisolated private static func mediaArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}

/// Keeps the app running for a short network request; safe to end twice.
#if os(iOS)
@MainActor
private final class BackgroundHold {
    private var id = UIBackgroundTaskIdentifier.invalid
    init() { id = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?.end() } } }
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
#else
/// A Mac app is not suspended in the background; nothing to hold.
@MainActor
private final class BackgroundHold {
    func end() {}
}
#endif
