import AVKit
import SwiftUI

/// An artist, as the phone's `ArtistPage` (from the shared `ArtistData`): the page in the artist's colours,
/// their MVs playing silently behind the header (`MacMvReel`), the round photo, then what they do, play /
/// shuffle, hot songs (all of them on request), MVs, albums and the bio. Scrolled past the header, the photo
/// and name sit in a glass bar.
struct MacArtistPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(MacShellState.self) private var shell
    @Environment(\.colorScheme) private var scheme
    let name: String
    let id: Int?
    let pane: MacPane
    @State private var data: ArtistData?
    @State private var all = false
    @State private var bioOpen = false
    @State private var scroll: CGFloat = 0
    @State private var playingMv: Int?
    @State private var watching: Mv?
    @State private var light = false

    var body: some View {
        // Up to the window's top, under the tab bar: the header and the page colour start there, as on the
        // phone under its status bar; only the back button and the docked bar keep below the tab bar.
        GeometryReader { g in
            if let d = data { page(d, g.size, top: g.safeAreaInsets.top) } else { Color.clear }
        }
        .ignoresSafeArea(edges: .top)
        .onAppear {
            if data == nil { data = model.artistData(name, id) }
            data?.load(model)
        }
        .sheet(item: $watching) { mv in MacMvViewer(mv: mv).environment(model).environment(player) }
    }

    /// Kept out of the extremes so text reads on it (phone `ArtistPage.tone`).
    private func tone(_ c: Rgb) -> Rgb {
        let l = SeaColors.luminance(c)
        return l > 0.72 ? c.mixed(.black, 0.22) : l < 0.05 ? c.mixed(.white, 0.10) : c
    }

    private func colours(_ d: ArtistData) -> (top: Rgb, bottom: Rgb, photo: Rgb) {
        let still = d.mvs.first { $0.id == playingMv }?.still ?? d.head?.cover ?? ""
        let plain = scheme == .dark ? Ambient.darkBase : Ambient.lightBase
        let photo = CoverTints.shared.found[d.info?.avatar ?? ""] ?? plain
        let motion = CoverTints.shared.found[still] ?? photo
        return (tone(photo.mixed(motion, 0.5)), tone(photo), photo)
    }

    /// The photo's colour pushed toward the text's until it stands clear of the page (3:1).
    private func accent(_ photo: Rgb, _ base: Rgb, _ ink: Rgb) -> Rgb {
        var c = photo.mixed(ink, 0.35), k = 0
        while k < 8, SeaColors.contrast(c, base) < 3 { c = c.mixed(ink, 0.25); k += 1 }
        return c
    }

    private func page(_ d: ArtistData, _ size: CGSize, top: CGFloat) -> some View {
        let c = colours(d), height = min(420, (size.height - top) * 0.56) + top
        let lum = (SeaColors.luminance(c.top) + SeaColors.luminance(c.bottom)) / 2
        let ink: Rgb = light ? Rgb(r: 0.08, g: 0.08, b: 0.08) : .white
        let docked = min(1, max(0, (scroll - (height - 150)) / 80))
        return ZStack(alignment: .top) {
            LinearGradient(stops: [.init(color: Color(c.top), location: 0), .init(color: Color(c.top), location: 0.45), .init(color: Color(c.bottom), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .animation(.easeInOut(duration: 1.6), value: c.top).animation(.easeInOut(duration: 1.6), value: c.bottom)
            MacArtistHeader(data: d, held: shell.playerUp || watching != nil) { playingMv = $0 }
                .frame(width: size.width, height: height)
                .offset(y: -min(max(0, scroll), height))
                .scaleEffect(1 + max(0, -scroll) / height, anchor: .top)
                .allowsHitTesting(false)
            ScrollView {
                content(d, c.top, height)
            }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in scroll = y }
            .scrollIndicators(.never)
            bar(d, docked, top: top)
        }
        .clipped()
        .environment(\.colorScheme, light ? .light : .dark)
        .tint(Color(accent(c.photo, c.bottom, ink)))
        // Light or dark text changes only when the page has clearly crossed over.
        .onChange(of: lum, initial: true) { withAnimation(.easeInOut(duration: 0.7)) { light = light ? lum > 0.38 : lum > 0.52 } }
        .onChange(of: d.info?.avatar, initial: true) { CoverTints.shared.want(d.info?.avatar ?? "") }
        .onChange(of: d.head?.cover, initial: true) { CoverTints.shared.want(d.head?.cover ?? "") }
        .onChange(of: playingMv) { if let s = d.mvs.first(where: { $0.id == playingMv })?.still { CoverTints.shared.want(s) } }
    }

    /// The back button; past the header, a glass bar with the photo and name.
    private func bar(_ d: ArtistData, _ docked: Double, top: CGFloat) -> some View {
        HStack(spacing: 10) {
            if pane == .right {
                Button { shell.back() } label: { Image(systemName: "chevron.left").font(.system(size: 14, weight: .semibold)).frame(width: 28, height: 28) }
                    .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle).help("返回（Esc）")
            }
            Group {
                CoverImage(url: d.info?.avatar ?? "", px: 120, radius: 15).frame(width: 30, height: 30).clipShape(.circle)
                Text(d.info?.name ?? d.name).font(.system(size: 15, weight: .bold)).lineLimit(1)
            }
            .opacity(docked)
            Spacer()
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .padding(.top, top)
        .background { Rectangle().fill(.ultraThinMaterial).opacity(docked).ignoresSafeArea() }
    }

    private func content(_ d: ArtistData, _ top: Rgb, _ height: CGFloat) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                let t = Color(top)
                // A long, even fade into the page colour.
                LinearGradient(stops: [.init(color: t.opacity(0.18), location: 0), .init(color: t.opacity(0), location: 0.25), .init(color: t.opacity(0.12), location: 0.5),
                                       .init(color: t.opacity(0.5), location: 0.7), .init(color: t.opacity(0.85), location: 0.86), .init(color: t, location: 1)],
                               startPoint: .top, endPoint: .bottom).animation(.easeInOut(duration: 1.6), value: top)
                HStack(alignment: .bottom, spacing: 18) {
                    CoverImage(url: d.info?.avatar ?? "", px: 400, radius: 55).frame(width: 110, height: 110).clipShape(.circle)
                        .overlay { Circle().stroke(.white.opacity(0.85), lineWidth: 3) }
                        .shadow(color: .black.opacity(0.3), radius: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.info?.name ?? d.name).font(.system(size: 34, weight: .black)).lineLimit(2).minimumScaleFactor(0.7)
                        if let a = d.info?.alias, !a.isEmpty { Text(a.joined(separator: " · ")).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    .padding(.bottom, 8)
                }
                .padding(.horizontal, 24).padding(.bottom, 14)
            }
            .frame(height: height)
            let facts = Array(d.head?.roles.prefix(2) ?? []) + (d.info.map { ["\($0.songCount) 首歌曲", "\($0.albumCount) 张专辑"] } ?? []) + (d.mvs.isEmpty ? [] : ["\(d.mvs.count) 支 MV"])
            if facts.isEmpty, d.loading { Skeleton(radius: 6).frame(width: 200, height: 12).padding(.leading, 24).padding(.bottom, 6) }
            else { Text(facts.joined(separator: " · ")).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1).padding(.horizontal, 24).padding(.bottom, 6) }
            if d.loading { SkeletonRows(count: 8).padding(.top, 12) }
            if !d.songs.isEmpty { songs(d) }
            if !d.mvs.isEmpty { mvs(d) }
            if !d.albums.isEmpty { albums(d) }
            if !d.bio.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("简介").font(.system(size: 20, weight: .bold))
                    Text(d.bio).font(.system(size: 14)).lineSpacing(5).opacity(0.85).lineLimit(bioOpen ? nil : 4)
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.07), in: .rect(cornerRadius: 24, style: .continuous))
                .contentShape(.rect)
                .onTapGesture { withAnimation(.appleSmooth) { bioOpen.toggle() } }
                .padding(.horizontal, 16).padding(.vertical, 16)
            }
            if !d.loading, d.songs.isEmpty, d.albums.isEmpty { MacEmpty(text: "未找到该歌手的资料").padding(20) }
        }
        .padding(.bottom, 24)
        .foregroundStyle(.primary)
    }

    private func title(_ t: String) -> some View { Text(t).font(.system(size: 20, weight: .bold)).padding(.leading, 24).padding(.top, 16).padding(.bottom, 8) }

    @ViewBuilder private func songs(_ d: ArtistData) -> some View {
        HStack(spacing: 12) {
            Button { player.play(d.songs, at: 0) } label: { Label("播放热门歌曲", systemImage: "play.fill").padding(.horizontal, 6) }
                .buttonStyle(.borderedProminent).controlSize(.large)
            Button { player.play(d.songs.shuffled(), at: 0) } label: { Label("随机播放", systemImage: "shuffle").padding(.horizontal, 6) }
                .buttonStyle(.bordered).controlSize(.large)
        }
        .padding(.horizontal, 24).padding(.vertical, 8)
        title("热门歌曲")
        MacSongTable(songs: all ? d.songs : Array(d.songs.prefix(10)), compact: pane == .left).padding(.horizontal, 16)
        if all, d.loadingMore { SkeletonRows(count: 2, cat: false).padding(.vertical, 8) }
        if all, d.more, !d.loadingMore {
            Color.clear.frame(height: 1).onAppear { Task { await d.loadMore(model.api) } }
        }
        Button(all ? "收起" : "查看全部 \(d.info?.songCount ?? d.songs.count) 首") {
            withAnimation(.appleSmooth) { all.toggle() }
            if all { Task { await d.loadMore(model.api) } }
        }
        .buttonStyle(.link)
        .padding(.horizontal, 24).padding(.vertical, 10)
    }

    @ViewBuilder private func mvs(_ d: ArtistData) -> some View {
        title("MV · \(d.mvs.count)")
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(d.mvs) { mv in
                    Button { watching = mv } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            CoverImage(url: mv.still, px: 500, radius: 14).frame(width: 240, height: 135)
                                .overlay { Image(systemName: "play.fill").foregroundStyle(.white).frame(width: 40, height: 40).background(.black.opacity(0.4), in: .circle) }
                                .overlay(alignment: .bottomLeading) {
                                    if mv.id == playingMv {
                                        Text("页头播放中").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 3)
                                            .background(.black.opacity(0.45), in: .capsule).padding(8)
                                    }
                                }
                            Text(mv.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text(clock(mv.durationMs)).font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        .frame(width: 240)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 24)
        }
        .frame(height: 186)
    }

    @ViewBuilder private func albums(_ d: ArtistData) -> some View {
        title("专辑")
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(d.albums) { a in
                    Button { shell.open(.album(a)) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            CoverImage(url: a.artworkUrl, px: 300, radius: 14).frame(width: 150, height: 150)
                            Text(a.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text([a.publishTime > 0 ? Date(timeIntervalSince1970: Double(a.publishTime) / 1000).formatted(.dateTime.year(.defaultDigits).locale(Locale(identifier: "en_US_POSIX"))) : "",
                                  a.size > 0 ? "\(a.size) 首" : ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        .frame(width: 150)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 24)
        }
        .frame(height: 204)
    }
}

/// The picture and the silent MVs behind the header.
private struct MacArtistHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    let data: ArtistData
    let held: Bool
    let playing: (Int) -> Void

    var body: some View {
        let still = data.head?.cover ?? ""
        let own = data.names.isDisjoint(with: (player.current?.artist ?? "").split(whereSeparator: { "/,、&".contains($0) }).map { BiliMatch.norm(String($0)) })
            ? nil : MvMatch.of(player.current?.title ?? "", data.mvs)
        Color.clear
            .overlay { CoverImage(url: still.isEmpty ? data.info?.avatar ?? "" : still, px: 1000, radius: 0) }
            .overlay { if !data.reel.isEmpty { MacMvReel(mvs: data.reel, songs: data.songs, own: own, held: held, api: model.api, playing: playing) } }
            .clipped()
    }
}

/// The artist's own videos playing silently, five seconds of each from its chorus, round and round
/// (phone `MvReel`). When one of their songs plays, its MV comes next: six clips spread over it.
private struct MacMvReel: NSViewRepresentable {
    let mvs: [Mv]
    let songs: [Song]
    let own: Mv?
    let held: Bool
    let api: NeteaseApi
    let playing: (Int) -> Void

    func makeNSView(context: Context) -> MacReelView { MacReelView() }
    func updateNSView(_ v: MacReelView, context: Context) {
        v.songs = songs
        v.playing = playing
        v.feature(own)
        v.held = held
        v.start(mvs, api)
    }
    static func dismantleNSView(_ v: MacReelView, coordinator: ()) { v.stop() }
}

@MainActor
private final class MacReelView: NSView {
    private final class Screen {
        let layer = AVPlayerLayer()
        let player = AVPlayer()
        var until = 0
        init() {
            player.isMuted = true
            player.preventsDisplaySleepDuringVideoPlayback = false
            layer.player = player
            layer.videoGravity = .resizeAspectFill
            layer.opacity = 0
        }
    }
    private let screens = [Screen(), Screen()]
    private var front = 0
    private var job: Task<Void, Never>?
    private var featured: [(mv: Mv, start: Int)] = []
    private var ownId: Int?
    var songs: [Song] = []
    var playing: (Int) -> Void = { _ in }
    var held = false {
        didSet {
            guard held != oldValue else { return }
            if held { screens.forEach { $0.player.pause() } } else if screens[front].layer.opacity > 0 { screens[front].player.play() }
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        screens.forEach { layer?.addSublayer($0.layer) }
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        // 16:9 filling the header, a little larger to lose letterbox bars.
        let w = max(bounds.width, bounds.height * 16 / 9) * 1.18
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for s in screens { s.layer.bounds = CGRect(x: 0, y: 0, width: w, height: w * 9 / 16); s.layer.position = CGPoint(x: bounds.midX, y: bounds.midY) }
        CATransaction.commit()
    }

    func feature(_ mv: Mv?) {
        guard mv?.id != ownId else { return }
        ownId = mv?.id
        featured = []
        guard let mv else { return }
        let from = Int(Double(mv.durationMs) * 0.04), bin = (Int(Double(mv.durationMs) * 0.96) - from) / 6
        featured = bin < 5000 ? [(mv, 0)] : (0..<6).map { (mv, from + bin * $0 + Int.random(in: 0...(bin - 5000))) }
    }

    func start(_ mvs: [Mv], _ api: NeteaseApi) {
        guard job == nil else { return }
        // The newest 20 five times as likely to come early.
        let order = mvs.enumerated().filter { MvMatch.own($0.element) }.map { ($0.element, pow(Double.random(in: 0..<1), $0.offset < 20 ? 0.2 : 1)) }.sorted { $0.1 > $1.1 }.map(\.0)
        job = Task { [weak self] in
            var i = 0, dead = 0
            var known: [Int: Int] = [:]
            while !Task.isCancelled {
                guard let me = self else { return }
                let clip: (mv: Mv, start: Int)
                if !me.featured.isEmpty { clip = me.featured.removeFirst() } else {
                    if order.isEmpty { try? await Task.sleep(for: .seconds(1)); continue }
                    let mv = order[i % order.count]
                    i += 1
                    if known[mv.id] == nil { known[mv.id] = mv.durationMs > 12_000 ? await MvMatch.highlight(mv, me.songs, api) : 0 }
                    clip = (mv, known[mv.id] ?? 0)
                }
                let ok = await me.show(clip.mv, clip.start, api)
                dead = ok ? 0 : dead + 1
                // Nothing plays: the still picture stays.
                if dead > max(3, order.count) { return }
            }
        }
    }

    func stop() { job?.cancel(); screens.forEach { $0.player.replaceCurrentItem(with: nil) } }

    private func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

    /// Readies one clip on the hidden screen, lets the shown one finish, then swaps.
    private func show(_ mv: Mv, _ start: Int, _ api: NeteaseApi) async -> Bool {
        guard let url = await api.mvUrl(mv.id), !Task.isCancelled else { return false }
        let back = screens[1 - front], item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 8
        back.player.replaceCurrentItem(with: item)
        var waited = 0
        while item.status != .readyToPlay || !item.isPlaybackLikelyToKeepUp {
            if item.status == .failed || waited > 15_000 || Task.isCancelled { return false }
            if item.status == .readyToPlay, waited > 8000 { break }
            await pause(100)
            waited += 100
        }
        // Portrait videos never play in the landscape header.
        if item.presentationSize.height > item.presentationSize.width { return false }
        let at = CMTime(value: CMTimeValue(start), timescale: 1000)
        _ = await item.seek(to: at, toleranceBefore: CMTime(seconds: 1, preferredTimescale: 600), toleranceAfter: CMTime(seconds: 1, preferredTimescale: 600))
        waited = 0
        while !item.isPlaybackLikelyToKeepUp, waited < 8000, !Task.isCancelled { await pause(100); waited += 100 }
        let shown = screens[front], first = shown.layer.opacity == 0
        if !first {
            while !Task.isCancelled, let now = shown.player.currentItem, shown.until > 0 {
                let t = Int(now.currentTime().seconds.isFinite ? now.currentTime().seconds * 1000 : 0)
                if t >= shown.until || now.status == .failed || (now.duration.isNumeric && t >= Int(now.duration.seconds * 1000) - 120) { break }
                await pause(60)
            }
        }
        while held, !Task.isCancelled { await pause(300) }
        if Task.isCancelled { return false }
        back.until = Int(item.currentTime().seconds * 1000) + 5000
        back.player.play()
        playing(mv.id)
        layer?.addSublayer(back.layer)
        front = 1 - front
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = first ? 0.9 : 0.25
        back.layer.opacity = 1
        back.layer.add(fade, forKey: "fade")
        await pause(first ? 900 : 300)
        shown.layer.opacity = 0
        shown.player.pause()
        return true
    }
}

/// An MV in a window of its own; the music steps aside and comes back after.
private struct MacMvViewer: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    let mv: Mv
    @State private var av = AVPlayer()
    @State private var failed = false
    @State private var resume = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black
            if failed { Text("这支 MV 暂时无法播放").foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else { VideoPlayer(player: av) }
            HStack(spacing: 10) {
                Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 32, height: 32) }
                    .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .circle).keyboardShortcut(.cancelAction)
                Text(mv.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(.white).padding(12)
        }
        .frame(minWidth: 800, idealWidth: 960, minHeight: 450, idealHeight: 540)
        .task {
            resume = player.playing
            player.pause()
            guard let url = await model.api.mvUrl(mv.id) else { failed = true; return }
            av.replaceCurrentItem(with: AVPlayerItem(url: url))
            av.play()
        }
        .onDisappear { av.replaceCurrentItem(with: nil); if resume { player.resume() } }
    }
}

/// An album's songs (iOS `AlbumPage`).
struct MacAlbumPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    let album: Album
    let pane: MacPane
    @State private var songs: [Song]?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MacPaneHeader(title: "", pane: pane)
                HStack(alignment: .bottom, spacing: 18) {
                    CoverImage(url: album.artworkUrl, px: 400, radius: 12).frame(width: 160, height: 160)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(album.name).font(.system(size: 26, weight: .bold)).lineLimit(2)
                        if let s = songs, !s.isEmpty {
                            HStack {
                                Button { player.play(s, at: 0) } label: { Label("播放", systemImage: "play.fill") }.buttonStyle(.borderedProminent)
                                Button { player.play(s.shuffled(), at: 0) } label: { Label("随机播放", systemImage: "shuffle") }
                            }
                        }
                    }
                }
                if let s = songs {
                    if s.isEmpty { MacEmpty(text: "这张专辑没有可播放的歌曲") } else { MacSongTable(songs: s, compact: pane == .left) }
                } else { SkeletonRows(count: 8).padding(.top, 12) }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .scrollIndicators(.never)
        .task(id: album.id) {
            if songs == nil { do { songs = try await model.api.album(album.id) } catch { if !Task.isCancelled { songs = []; model.report(error) } } }
        }
    }
}
