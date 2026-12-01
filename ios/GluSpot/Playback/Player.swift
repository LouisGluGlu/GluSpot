import AVFoundation
import MediaPlayer
import Observation
import UIKit

enum RepeatMode: String, CaseIterable { case all, one }

/// The queue and the audio engine. AVPlayer streams; addresses are asked for just before they are needed.
@MainActor @Observable
final class Player {
    private(set) var queue: [Song] = []
    private(set) var index = 0
    private(set) var playing = false
    private(set) var loading = false
    private(set) var stream: AudioStream?
    private(set) var lyrics = Lyrics.empty
    private(set) var plan = SeaPlan.plain
    /// The cover's colours, and its main one (nil until known).
    private(set) var pool: [SeaColors.Swatch] = []
    private(set) var tint: Rgb?
    /// Which way the last skip went (1 next, -1 previous): song-change motion follows it.
    private(set) var direction = 1
    /// Coarse position for the slider; animations read livePositionMs.
    private(set) var positionMs = 0
    var message: String?
    var repeatMode = RepeatMode(rawValue: UserDefaults.standard.string(forKey: "repeat") ?? "") ?? .all {
        didSet { UserDefaults.standard.set(repeatMode.rawValue, forKey: "repeat") }
    }
    var quality = UserDefaults.standard.string(forKey: "quality") ?? "exhigh" {
        didSet { UserDefaults.standard.set(quality, forKey: "quality"); dropPrefetched(); if quality != oldValue { reloadQuality() } }
    }

    var current: Song? { queue.indices.contains(index) ? queue[index] : nil }
    var durationMs: Int {
        let d = av.currentItem?.duration.seconds ?? .nan
        return d.isFinite && d > 0 ? Int(d * 1000) : current?.durationMs ?? 0
    }
    var livePositionMs: Int {
        // Until a seek lands the clock may still be at the old place: the new one counts from the tap.
        if let t = seekTarget { return t }
        let t = av.currentTime().seconds
        return t.isFinite ? max(0, Int(t * 1000)) : 0
    }

    @ObservationIgnored private let api: NeteaseApi
    @ObservationIgnored private let av = AVPlayer()
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var detailTask: Task<Void, Never>?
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
    /// Counts seeks, for views that show the position while nothing plays.
    private(set) var seeks = 0

    init(api: NeteaseApi) {
        self.api = api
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
                if self.repeatMode == .one { self.seek(0); self.av.play() } else { self.step(1) }
            }
        }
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
        remoteCommands()
    }

    // MARK: control

    func play(_ songs: [Song], at i: Int) {
        guard songs.indices.contains(i) else { return }
        queue = songs
        index = i
        failures = 0
        load(autoplay: true)
    }

    func playNext(_ song: Song) {
        if queue.isEmpty { play([song], at: 0) } else { queue.insert(song, at: index + 1); dropPrefetched() }
    }

    /// What comes next changed: an address already asked for, or on its way, no longer fits.
    private func dropPrefetched() {
        prefetchTask?.cancel()
        prefetchTask = nil
        prefetched = nil
    }

    func jump(to i: Int) { if queue.indices.contains(i) { index = i; failures = 0; load(autoplay: true) } }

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
        guard !queue.isEmpty else { return }
        direction = by < 0 ? -1 : 1
        index = (index + by + queue.count) % queue.count
        load(autoplay: true)
    }

    /// Back: over three seconds in, the song starts again.
    func previous() { livePositionMs > 3000 ? seek(0) : step(-1) }

    func next() { failures = 0; step(1) }

    /// A backward swipe: the song before, however far in this one is; at the first song, its start.
    func skipBack() { failures = 0; if index > 0 { step(-1) } else { seek(0) } }

    var willPlay: Bool { wantsPlay }

    func neighbour(_ by: Int) -> Song? { queue.indices.contains(index + by) ? queue[index + by] : nil }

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
        item.seek(to: CMTime(value: CMTimeValue(ms), timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.av.currentItem === item else { return }
                if self.seekTarget != ms { self.land(); return }
                self.seekTarget = nil
                self.seeking = false
                self.publish()
            }
        }
    }

    func stop() {
        loadTask?.cancel()
        detailTask?.cancel()
        prefetchTask?.cancel()
        wantsPlay = false
        av.replaceCurrentItem(with: nil)
        queue = []
        index = 0
        lyrics = .empty
        plan = .plain
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    /// Asks again at the chosen quality and carries on from here.
    func reloadQuality() { if current != nil { load(autoplay: wantsPlay, from: livePositionMs) } }

    // MARK: loading

    private func load(autoplay: Bool, from start: Int = 0) {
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
        if start == 0 { loadDetails(song) }
        // Between songs in the background there is no audio to keep the app running.
        let hold = BackgroundHold()
        loadTask = Task { [weak self, api, quality] in
            defer { hold.end() }
            do {
                let s: AudioStream
                if let p = self?.prefetched, p.id == song.id, Date().timeIntervalSince(p.at) < 600 { s = p.stream }
                else { s = try await api.stream(song.id, level: quality) }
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
        // Without precise timing a seek in a FLAC lands up to two seconds from where the player says it is.
        let item = AVPlayerItem(asset: AVURLAsset(url: s.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]))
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
        if ms > 1 { seek(ms) }
        if wantsPlay { activate(); av.play() } else { loading = false }
        if s.trial { message = "只有试听片段" }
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
        lyrics = .empty
        artwork = nil
        plan = .plain
        detailTask = Task { [weak self, api] in
            async let words = LyricService(api: api).load(song)
            async let chorus = api.chorusStartMs(song.id)
            async let cover = Player.image(song.artworkUrl, 600)
            // The size Android picks colours from; another size gives other colours.
            async let small = Player.image(song.artworkUrl, 200)
            let image = await cover, sample = await small
            guard !Task.isCancelled, let self else { return }
            let pool = (sample ?? image).map { CoverPalette.pool($0) } ?? []
            self.pool = pool
            self.tint = Tint.album((sample ?? image).map { CoverPalette.pool($0, 12) } ?? [])
            let dark = SeaColors.pick(pool), light = SeaColors.pickLight(pool)
            self.artwork = image
            // Without a cover the page stays the plain theme surface.
            if !pool.isEmpty { self.plan = SeaPlan(dark: .init(before: dark.before, after: dark.after),
                                light: .init(before: light.before, after: light.after), changeEndMs: nil) }
            self.publish()
            let l = await words, c = await chorus
            guard !Task.isCancelled else { return }
            self.lyrics = l
            let section = SeaClimax.lyricSection(l.lines.map { .init(ms: $0.startMs, text: $0.text) }, durationMs: song.durationMs)
            self.plan.changeEndMs = SeaClimax.choose(c, section, durationMs: song.durationMs)
        }
    }

    nonisolated private static func image(_ url: String, _ px: Int) async -> UIImage? {
        guard let u = Art.sized(url, px), let (d, _) = try? await URLSession.shared.data(from: u) else { return nil }
        return UIImage(data: d)
    }

    private func tick() {
        if av.currentItem != nil { positionMs = livePositionMs }
        // The next address is ready before this song ends.
        guard durationMs > 0, durationMs - positionMs < 40_000, queue.count > 1, repeatMode == .all, prefetchTask == nil else { return }
        let song = queue[(index + 1) % queue.count]
        if prefetched?.id == song.id { return }
        prefetchTask = Task { [weak self, api, quality] in
            let s = try? await api.stream(song.id, level: quality)
            guard !Task.isCancelled, let self else { return }
            if let s { self.prefetched = (id: song.id, stream: s, at: Date()) }
        }
    }

    // MARK: system

    private func activate() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, policy: .longFormAudio)
        try? s.setActive(true)
    }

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

    @ObservationIgnored private var artwork: UIImage?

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
