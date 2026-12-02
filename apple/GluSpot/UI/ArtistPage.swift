import AVKit
import SwiftUI

/// A page opened over the tab: pushed by value.
/// A page that can be opened: every push goes through one typed path, so two panes can show where you came
/// from and what you opened (Android two panes).
enum Route: Hashable {
    case artist(String, Int?), album(Album), charts(String), wall, gs(String), imports
    /// A platform's playlist (or the GluSpot list that follows it); `page` its own page whatever follows it.
    case playlist(Playlist), page(Playlist)
    case daily, history, accounts, appIcons
    case session(ObjectIdentifier), record(String)
}

/// How a page moves on (Android two panes): in portrait the tab's path; in landscape, from the left pane
/// what is opened replaces the right one, and from the right pane it moves that page to the left.
struct Nav {
    var push: (Route) -> Void
    /// Opens `r` in this page's place.
    var replace: (Route) -> Void
    var pop: () -> Void
}

extension EnvironmentValues {
    @Entry var nav: Nav? = nil
}

/// An artist's page: NetEase's profile, hot songs merged with QQ's, albums, MVs and bio, shown as they arrive.
@MainActor @Observable
final class ArtistData {
    let name: String
    var info: ArtistInfo?
    var head: ArtistHead?
    var songs: [Song] = []
    var albums: [Album] = []
    var mvs: [Mv] = []
    /// What the header plays: the first page of MVs; later ones never restart it.
    var reel: [Mv] = []
    var bio = ""
    var loading = true
    var more = true
    var loadingMore = false
    @ObservationIgnored private(set) var id: Int?
    @ObservationIgnored private var next = 0
    @ObservationIgnored private var started: Task<Void, Never>?
    @ObservationIgnored let made = Date()

    init(_ name: String, _ id: Int?) { self.name = name; self.id = id }

    /// The first of a song's artists ("A / B" → "A").
    static func main(_ line: String) -> String { line.split(whereSeparator: { "/,、&".contains($0) }).first.map { String($0).trimmed } ?? "" }

    var names: Set<String> { Set(([name] + (info.map { [$0.name] + $0.alias } ?? [])).map(BiliMatch.norm).filter { !$0.isEmpty }) }

    /// Runs once, whatever becomes of the page that asked.
    func load(_ model: AppModel) { if started == nil { started = Task { await fetch(model) } } }

    private func fetch(_ model: AppModel) async {
        let api = model.api, n = name, key = BiliMatch.norm(n), signedIn = model.signedIn
        async let qqFound = model.qq.search(n)
        if id == nil {
            let found = (try? await api.searchArtists(n)) ?? []
            id = (found.first { BiliMatch.norm($0.name) == key || $0.alias.contains { BiliMatch.norm($0) == key } } ?? found.first)?.id
        }
        func merged(_ hot: [Song], _ qq: [Song], _ names: Set<String>) -> [Song] {
            let theirs = qq.filter { $0.artist.split(whereSeparator: { "/,、&".contains($0) }).contains { names.contains(BiliMatch.norm(Hans.of(String($0)))) } }
            return MoreSearch.merge([(name: "netease", songs: hot), (name: "qq", songs: theirs)], signedIn: signedIn).map(\.song)
        }
        guard let id else {
            songs = merged([], await qqFound, [key])
            loading = false
            more = false
            return
        }
        Task { albums = (try? await api.artistAlbums(id)) ?? [] }
        Task { bio = (try? await api.artistIntro(id)) ?? "" }
        Task { head = try? await api.artistHead(id) }
        Task {
            var offset = 0
            while offset < 400, let page = try? await api.artistMvs(id, offset: offset) {
                var seen = Set(mvs.map(\.id))
                mvs += page.mvs.filter { seen.insert($0.id).inserted }
                if offset == 0 { reel = mvs }
                offset += page.mvs.count
                if !page.more || page.mvs.isEmpty { break }
            }
        }
        let detail = try? await api.artist(id)
        withAnimation(.appleSmooth) {
            info = detail?.info
            songs = detail?.hot ?? []
            loading = false
        }
        let all = merged(detail?.hot ?? [], await qqFound, Set([n, detail?.info.name ?? ""].map(BiliMatch.norm).filter { !$0.isEmpty }))
        let have = Set(all.map(\.id) + (detail?.hot ?? []).map(\.id))
        songs = all + songs.filter { !have.contains($0.id) }
    }

    /// The rest of the artist's songs, a page at a time.
    func loadMore(_ api: NeteaseApi) async {
        guard let id, !loading, !loadingMore, more else { return }
        loadingMore = true
        defer { loadingMore = false }
        guard let page = try? await api.artistSongs(id, offset: next) else { more = false; return }
        var have = Set(songs.map(\.id))
        songs += page.songs.filter { have.insert($0.id).inserted }
        next += page.songs.count
        more = page.more && !page.songs.isEmpty
    }
}

/// How far a page is scrolled, read only by the parts that follow it.
@MainActor @Observable
final class PageScroll { var y: CGFloat = 0 }

/// A header half folded goes the rest of the way.
struct HeaderSnap: ScrollTargetBehavior {
    let travel: CGFloat
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let y = target.rect.minY
        if y > 0, y < travel { target.rect.origin.y = y < travel / 2 ? 0 : travel }
    }
}

/// 播放 / 随机播放.
struct PlayPill: View {
    let symbol: String
    let label: String
    let filled: Bool
    let run: () -> Void
    var body: some View {
        let l = Label(label, systemImage: symbol).font(.system(size: 16, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity).frame(height: 50)
        Button { Haptics.confirm(); run() } label: {
            if filled { l.foregroundStyle(.background).background(.tint, in: .capsule) } else { l.foregroundStyle(.tint).glassEffect(.regular, in: .capsule) }
        }
        .buttonStyle(CardPress())
    }
}

/// A resting shape where something is still loading.
struct Skeleton: View {
    var radius: CGFloat = 8
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { t in
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(.primary.opacity(0.07 + 0.04 * sin(t.date.timeIntervalSinceReferenceDate * 3.6)))
        }
    }
}

struct SkeletonRows: View {
    let count: Int
    /// The cat turns over the placeholders (Android SkeletonRows).
    var cat = true
    var body: some View {
        VStack(spacing: 16) {
            ForEach(0..<count, id: \.self) { i in
                HStack(spacing: 12) {
                    Skeleton(radius: 8).frame(width: 46, height: 46)
                    VStack(alignment: .leading, spacing: 8) {
                        Skeleton(radius: 6).frame(width: CGFloat(130 + i * 37 % 90), height: 13)
                        Skeleton(radius: 5).frame(width: CGFloat(70 + i * 23 % 60), height: 10)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 20)
        .overlay(alignment: .top) {
            if cat { CatLoader().frame(width: count < 4 ? 40 : 84, height: count < 4 ? 40 : 84).padding(.top, count < 4 ? 24 : 150) }
        }
    }
}

/// An artist (Android ArtistPage): MVs playing silently behind the header, the photo shrinking into the bar,
/// and the page in their colours.
struct ArtistPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(\.colorScheme) private var scheme
    let name: String
    let id: Int?
    @State private var data: ArtistData?
    @State private var scroll = PageScroll()
    @State private var playingMv: Int?
    @State private var watching: Mv?
    @State private var all = false
    @State private var bioOpen = false
    @State private var light = false
    @State private var up = true

    var body: some View {
        GeometryReader { g in
            if let data { page(data, g).ignoresSafeArea(.container, edges: .top) }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .onAppear {
            up = true
            if data == nil { data = model.artistData(name, id) }
            data?.load(model)
        }
        .onDisappear { up = false }
        .fullScreenCover(item: $watching) { mv in MvViewer(mv: mv).environment(model).environment(player) }
    }

    /// Kept out of the extremes so text reads on it.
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

    private func page(_ d: ArtistData, _ g: GeometryProxy) -> some View {
        let c = colours(d), inset = g.safeAreaInsets.top, height = min(400, (g.size.height + g.safeAreaInsets.top) * 0.62)
        let restY = height - 96 - 52, dockY = max(0, inset - 49), travel = max(1, restY - dockY)
        let lum = (SeaColors.luminance(c.top) + SeaColors.luminance(c.bottom)) / 2
        let ink: Rgb = light ? Rgb(hex: 0x151515) : .white
        return ZStack(alignment: .topLeading) {
            LinearGradient(stops: [.init(color: Color(c.top), location: 0), .init(color: Color(c.top), location: 0.45), .init(color: Color(c.bottom), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea().animation(.easeInOut(duration: 1.6), value: c.top).animation(.easeInOut(duration: 1.6), value: c.bottom)
            ArtistHeader(data: d, scroll: scroll, height: height, held: !up || watching != nil || model.playerUp) { playingMv = $0 }
                // Edge to edge, past the side insets of a landscape screen.
                .frame(width: g.size.width + g.safeAreaInsets.leading + g.safeAreaInsets.trailing, height: height)
                .offset(x: -g.safeAreaInsets.leading)
            ScrollView { content(d, c.top, height, restY, travel) }
                .contentMargins(.top, 0, for: .scrollContent)
                .scrollTargetBehavior(HeaderSnap(travel: travel))
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in scroll.y = y }
                .scrollIndicators(.hidden)
                .barsPage()
                .ignoresSafeArea(.container, edges: .top)
            ArtistBar(data: d, scroll: scroll, restY: restY, dockY: dockY, travel: travel, inset: inset)
        }
        .environment(\.colorScheme, light ? .light : .dark)
        .toolbarColorScheme(light ? .light : .dark, for: .navigationBar)
        .tint(Color(accent(c.photo, c.bottom, ink)))
        // Light or dark text changes only when the page has clearly crossed over.
        .onChange(of: lum, initial: true) { withAnimation(.easeInOut(duration: 0.7)) { light = light ? lum > 0.38 : lum > 0.52 } }
        .onChange(of: d.info?.avatar, initial: true) { CoverTints.shared.want(d.info?.avatar ?? "") }
        .onChange(of: d.head?.cover, initial: true) { CoverTints.shared.want(d.head?.cover ?? "") }
        .onChange(of: playingMv) { if let s = d.mvs.first(where: { $0.id == playingMv })?.still { CoverTints.shared.want(s) } }
    }

    private func content(_ d: ArtistData, _ top: Rgb, _ height: CGFloat, _ restY: CGFloat, _ travel: CGFloat) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                let t = Color(top)
                // A long, even fade into the page colour.
                LinearGradient(stops: [.init(color: t.opacity(0.18), location: 0), .init(color: t.opacity(0), location: 0.25), .init(color: t.opacity(0.12), location: 0.5),
                                       .init(color: t.opacity(0.5), location: 0.7), .init(color: t.opacity(0.85), location: 0.86), .init(color: t, location: 1)],
                               startPoint: .top, endPoint: .bottom).animation(.easeInOut(duration: 1.6), value: top)
                ArtistName(data: d, scroll: scroll, travel: travel).padding(.leading, 130).padding(.trailing, 20).offset(y: restY + 10)
            }
            .frame(height: height)
            let facts = Array(d.head?.roles.prefix(2) ?? []) + (d.info.map { ["\($0.songCount) 首歌曲", "\($0.albumCount) 张专辑"] } ?? []) + (d.mvs.isEmpty ? [] : ["\(d.mvs.count) 支 MV"])
            if facts.isEmpty, d.loading { Skeleton(radius: 6).frame(width: 200, height: 12).padding(.leading, 20).padding(.bottom, 6) }
            else { Text(facts.joined(separator: " · ")).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1).padding(.horizontal, 20).padding(.bottom, 6) }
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
                .onTapGesture { Haptics.tick(); withAnimation(.appleSmooth) { bioOpen.toggle() } }
                .padding(.horizontal, 12).padding(.vertical, 16)
            }
            if !d.loading, d.songs.isEmpty, d.albums.isEmpty { Text("未找到该歌手的资料").foregroundStyle(.secondary).padding(20) }
        }
        .foregroundStyle(.primary)
    }

    private func title(_ t: String) -> some View { Text(t).font(.system(size: 20, weight: .bold)).padding(.leading, 20).padding(.top, 14).padding(.bottom, 6) }

    @ViewBuilder private func songs(_ d: ArtistData) -> some View {
        HStack(spacing: 12) {
            PlayPill(symbol: "play.fill", label: "播放热门歌曲", filled: true) { player.play(d.songs, at: 0) }
            PlayPill(symbol: "shuffle", label: "随机播放", filled: false) { player.play(d.songs.shuffled(), at: 0) }
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        title("热门歌曲")
        let shown = all ? d.songs : Array(d.songs.prefix(10))
        ForEach(Array(shown.enumerated()), id: \.element.id) { i, song in
            Button { Haptics.confirm(); player.playNow(song) } label: {
                HStack(spacing: 12) {
                    Text("\(i + 1)").font(.system(size: 15, weight: .bold)).foregroundStyle(.secondary).frame(width: 28)
                    Cover(url: song.artworkUrl, px: 150, radius: 8).frame(width: 46, height: 46)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).lineLimit(1).foregroundStyle(player.current?.id == song.id ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        Text(song.album.isEmpty ? song.artist : song.album).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Text(PlayerPage.time(song.durationMs)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(.primary.opacity(0.06), in: .rect(cornerRadius: 16, style: .continuous))
                .contentShape(.rect)
            }
            .buttonStyle(CardPress())
            .contextMenu { SongMenu(song: song) }
            .padding(.horizontal, 12).padding(.vertical, 3)
            .onAppear { if all, i >= shown.count - 5 { Task { await d.loadMore(model.api) } } }
        }
        if all, d.loadingMore { SkeletonRows(count: 2).padding(.vertical, 8) }
        Button(all ? "收起" : "查看全部 \(d.info?.songCount ?? d.songs.count) 首") {
            Haptics.tick()
            withAnimation(.appleSmooth) { all.toggle() }
            if all { Task { await d.loadMore(model.api) } }
        }
        .padding(.horizontal, 24).padding(.vertical, 10)
    }

    @ViewBuilder private func mvs(_ d: ArtistData) -> some View {
        title("MV · \(d.mvs.count)")
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(d.mvs) { mv in
                    Button { Haptics.confirm(); watching = mv } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Cover(url: mv.still, px: 500, radius: 14).frame(width: 220, height: 124)
                                .overlay { Image(systemName: "play.fill").foregroundStyle(.white).frame(width: 40, height: 40).background(.black.opacity(0.4), in: .circle) }
                                .overlay(alignment: .bottomLeading) {
                                    if mv.id == playingMv {
                                        Text("页头播放中").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 3)
                                            .background(.black.opacity(0.45), in: .capsule).padding(8)
                                    }
                                }
                            Text(mv.name).font(.system(size: 14)).lineLimit(1)
                            Text(PlayerPage.time(mv.durationMs)).font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        .frame(width: 220)
                    }
                    .buttonStyle(CardPress())
                }
            }
            .padding(.horizontal, 16)
        }
        .frame(height: 172)
    }

    @ViewBuilder private func albums(_ d: ArtistData) -> some View {
        title("专辑")
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(d.albums) { a in
                    NavigationLink(value: Route.album(a)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Cover(url: a.artworkUrl, radius: 14).frame(width: 140, height: 140)
                            Text(a.name).font(.system(size: 14)).lineLimit(1)
                            Text([a.publishTime > 0 ? Date(timeIntervalSince1970: Double(a.publishTime) / 1000).formatted(.dateTime.year(.defaultDigits).locale(Locale(identifier: "en_US_POSIX"))) : "",
                                  a.size > 0 ? "\(a.size) 首" : ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        .frame(width: 140)
                    }
                    .buttonStyle(CardPress())
                }
            }
            .padding(.horizontal, 16)
        }
        .frame(height: 188)
    }
}

private struct ArtistName: View {
    let data: ArtistData
    let scroll: PageScroll
    let travel: CGFloat
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(data.info?.name ?? data.name).font(.system(size: 30, weight: .black)).lineLimit(2).minimumScaleFactor(0.7)
            if let a = data.info?.alias, !a.isEmpty { Text(a.joined(separator: " · ")).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1) }
        }
        .opacity(1 - min(1, max(0, scroll.y / travel)))
    }
}

/// The picture and MVs behind the list; they slide up with it and never restart while it scrolls.
private struct ArtistHeader: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    let data: ArtistData
    let scroll: PageScroll
    let height: CGFloat
    let held: Bool
    let playing: (Int) -> Void

    var body: some View {
        let still = data.head?.cover ?? "", own = data.names.isDisjoint(with: (player.current?.artist ?? "").split(whereSeparator: { "/,、&".contains($0) }).map { BiliMatch.norm(String($0)) })
            ? nil : MvMatch.of(player.current?.title ?? "", data.mvs)
        Color.clear
            .overlay { AsyncImage(url: Art.sized(still.isEmpty ? data.info?.avatar ?? "" : still, 1000)) { $0.resizable().scaledToFill() } placeholder: { Color.clear } }
            .overlay { if !data.reel.isEmpty { MvReel(mvs: data.reel, songs: data.songs, own: own, held: held, api: model.api, playing: playing) } }
            .clipped()
            .offset(y: -min(max(0, scroll.y), height))
            .scaleEffect(1 + max(0, -scroll.y) / height, anchor: .top)
            .allowsHitTesting(false)
    }
}

/// The glass bar fading in, and the round photo travelling into it.
private struct ArtistBar: View {
    let data: ArtistData
    let scroll: PageScroll
    let restY: CGFloat
    let dockY: CGFloat
    let travel: CGFloat
    let inset: CGFloat

    var body: some View {
        let p = min(1, max(0, scroll.y / travel)), size = 96 + (34 - 96) * p
        ZStack(alignment: .topLeading) {
            BarGlass().frame(height: inset + 12).opacity(min(1, max(0, (p - 0.6) / 0.4)))
            Cover(url: data.info?.avatar ?? "", px: 300, radius: size / 2).frame(width: size, height: size)
                .overlay { Circle().stroke(.white.opacity(0.85), lineWidth: 3 - 2 * p) }
                .shadow(color: .black.opacity(0.3), radius: 10 - 8 * p)
                .offset(x: 20 + (76 - 20) * p, y: p < 1 ? restY - min(scroll.y, travel) : dockY)
            Text(data.info?.name ?? data.name).font(.system(size: 17, weight: .bold)).lineLimit(1)
                .frame(height: 34).padding(.leading, 120).padding(.trailing, 16).offset(y: dockY)
                .opacity(min(1, max(0, (p - 0.75) / 0.25)))
        }
        .allowsHitTesting(false)
    }
}

/// The artist's own videos playing silently, five seconds of each from its chorus, round and round
/// (Android MvReel). When one of their songs plays, its MV comes next: six clips spread over it.
private struct MvReel: UIViewRepresentable {
    let mvs: [Mv]
    let songs: [Song]
    let own: Mv?
    let held: Bool
    let api: NeteaseApi
    let playing: (Int) -> Void

    func makeUIView(context: Context) -> ReelView { ReelView() }
    func updateUIView(_ v: ReelView, context: Context) {
        v.songs = songs
        v.playing = playing
        v.feature(own)
        v.held = held
        v.start(mvs, api)
    }
    static func dismantleUIView(_ v: ReelView, coordinator: ()) { v.stop() }
}

@MainActor
private final class ReelView: UIView {
    private final class Screen: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        let player = AVPlayer()
        init() {
            super.init(frame: .zero)
            player.isMuted = true
            player.preventsDisplaySleepDuringVideoPlayback = false
            player.automaticallyWaitsToMinimizeStalling = true
            (layer as? AVPlayerLayer)?.player = player
            (layer as? AVPlayerLayer)?.videoGravity = .resizeAspectFill
            alpha = 0
        }
        required init?(coder: NSCoder) { nil }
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
            if held { screens.forEach { $0.player.pause() } } else if screens[front].alpha > 0 { screens[front].player.play() }
        }
    }

    init() {
        super.init(frame: .zero)
        clipsToBounds = true
        isUserInteractionEnabled = false
        screens.forEach(addSubview)
    }
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        // 16:9 filling the header, a little larger to lose letterbox bars.
        let w = max(bounds.width, bounds.height * 16 / 9) * 1.18
        for s in screens { s.bounds = CGRect(x: 0, y: 0, width: w, height: w * 9 / 16); s.center = CGPoint(x: bounds.midX, y: bounds.midY) }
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
        let shown = screens[front], first = shown.alpha == 0
        if !first {
            while !Task.isCancelled, let now = shown.player.currentItem, shown.tag > 0 {
                let t = Int(now.currentTime().seconds.isFinite ? now.currentTime().seconds * 1000 : 0)
                if t >= shown.tag || now.status == .failed || (now.duration.isNumeric && t >= Int(now.duration.seconds * 1000) - 120) { break }
                await pause(60)
            }
        }
        while held, !Task.isCancelled { await pause(300) }
        if Task.isCancelled { return false }
        back.tag = Int(item.currentTime().seconds * 1000) + 5000
        back.player.play()
        playing(mv.id)
        bringSubviewToFront(back)
        front = 1 - front
        UIView.animate(withDuration: first ? 0.9 : 0.25, delay: 0, options: [.allowUserInteraction]) { back.alpha = 1 } completion: { _ in shown.alpha = 0; shown.player.pause() }
        await pause(first ? 900 : 300)
        return true
    }
}

/// An MV full screen; the music steps aside and comes back after.
private struct MvViewer: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(\.dismiss) private var dismiss
    let mv: Mv
    @State private var av = AVPlayer()
    @State private var failed = false
    @State private var resume = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            if failed { Text("这支 MV 暂时无法播放").foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else { VideoBox(player: av).ignoresSafeArea() }
            HStack(spacing: 10) {
                Button("关闭", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: .circle)
                Text(mv.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(.white).buttonStyle(.plain).padding(.horizontal, 12).padding(.top, 8)
        }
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

private struct VideoBox: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let c = AVPlayerViewController()
        c.player = player
        // The lock screen stays the music's.
        c.updatesNowPlayingInfoCenter = false
        c.allowsPictureInPicturePlayback = false
        return c
    }
    func updateUIViewController(_ c: AVPlayerViewController, context: Context) {}
}

/// A song's long-press menu.
struct SongMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    let song: Song
    var body: some View {
        Button("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward") { player.playNext(song) }
        Button(model.liked.contains(song.id) ? "取消喜欢" : "喜欢", systemImage: "heart") { Task { await model.toggleLike(song) } }
        Button("加入歌单…", systemImage: "text.badge.plus") { model.adding = [song] }
        let a = ArtistData.main(song.artist)
        if !a.isEmpty { Button("歌手：\(a)", systemImage: "music.mic") { model.open(.artist(a, nil)) } }
    }
}

/// The bar's glass, softening out at its lower edge.
struct BarGlass: View {
    var body: some View {
        Rectangle().fill(.ultraThinMaterial)
            .mask(LinearGradient(stops: [.init(color: .black, location: 0.82), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
    }
}
