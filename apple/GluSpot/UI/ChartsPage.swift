import SwiftUI

/// What 排行榜 shows, and what it has read (kept while the app runs).
@MainActor @Observable
final class ChartsData {
    var kind = "songs"
    var song = "hot"
    var region = 1
    var sort = "all"
    private(set) var songs: [String: [ChartSong]] = [:]
    private(set) var artists: [Int: [MergedArtist]] = [:]
    @ObservationIgnored private var asked: Set<String> = []

    func load(_ model: AppModel) async { if kind == "songs" { await loadSongs(model, song) } else { await loadArtists(model, region) } }

    func loadSongs(_ model: AppModel, _ id: String) async {
        guard songs[id] == nil, asked.insert(id).inserted else { return }
        defer { asked.remove(id) }
        let def = Charts.of(id), api = model.api
        @Sendable func netease() async -> [Song] { guard let x = def.netease else { return [] }; return Array(((try? await api.playlistTracks("\(x)")) ?? []).prefix(100)) }
        @Sendable func qq() async -> [Song] { guard let x = def.qq else { return [] }; return await MoreSearch.qqTop(x) }
        @Sendable func kugou() async -> [Song] { guard let x = def.kugou else { return [] }; return await MoreSearch.kugouTop(x) }
        async let n = netease()
        async let q = qq()
        async let k = kugou()
        let lists = await [(name: "netease", songs: n), (name: "qq", songs: q), (name: "kugou", songs: k)]
        songs[id] = Charts.merge(lists, signedIn: model.signedIn)
    }

    func loadArtists(_ model: AppModel, _ r: Int) async {
        guard artists[r] == nil, asked.insert("\(r)").inserted else { return }
        defer { asked.remove("\(r)") }
        let api = model.api
        async let n = (try? await api.artistChart(r)) ?? []
        async let q = MoreSearch.qqSingers(r)
        async let k = MoreSearch.kugouSingers(r)
        let lists = await [(name: "netease", list: n), (name: "qq", list: q), (name: "kugou", list: k)]
        artists[r] = Charts.merge(lists.filter { !$0.list.isEmpty })
    }

    var shownSongs: [ChartSong]? { songs[song].map { l in sort == "all" ? l : l.filter { $0.ranks[sort] != nil }.sorted { ($0.ranks[sort] ?? 0) < ($1.ranks[sort] ?? 0) } } }
    var shownArtists: [MergedArtist]? {
        artists[region].map { l in Array((sort == "all" ? l : l.filter { $0.ranks[sort] != nil }.sorted { ($0.ranks[sort] ?? 0) < ($1.ranks[sort] ?? 0) }).prefix(100)) }
    }
}

/// 排行榜: GluSpot's song and artist charts. The chip opens a glass panel with every filter; any change
/// returns the list to the top.
struct ChartsPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    let kind: String
    @State private var open = false
    @State private var position = ScrollPosition(edge: .top)
    @State private var shown = false

    private static let sorts = [("综合", "all"), ("网易云", "netease"), ("QQ 音乐", "qq"), ("酷狗", "kugou")]

    var body: some View {
        let c = model.charts
        ScrollView {
            LazyVStack(spacing: 8) {
                if c.kind == "songs" { songs(c.shownSongs) } else { artists(c.shownArtists) }
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
        }
        .scrollPosition($position)
        .barsPage()
        .overlay {
            ZStack(alignment: .topTrailing) {
                if open {
                    Color.black.opacity(0.22).ignoresSafeArea().allowsHitTesting(open).transition(.opacity).onTapGesture { if open { toggle() } }
                    panel.transition(.scale(scale: 0.82, anchor: .topTrailing).combined(with: .opacity))
                }
            }
        }
        .navigationTitle("排行榜")
        .navigationSubtitle("网易云 · QQ 音乐 · 酷狗 综合")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button { toggle() } label: {
                HStack(spacing: 4) {
                    Text(label).font(.system(size: 13, weight: .semibold)).contentTransition(.numericText())
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).rotationEffect(.degrees(open ? 180 : 0))
                }
            }
        }
        .onAppear { if !shown { shown = true; c.kind = kind } }
        .task(id: "\(c.kind) \(c.song) \(c.region)") { await c.load(model) }
        .onChange(of: "\(c.kind) \(c.song) \(c.region) \(c.sort)") { position.scrollTo(edge: .top) }
    }

    private func toggle() { Haptics.tick(); withAnimation(.appleBouncy) { open.toggle() } }

    private var label: String {
        let c = model.charts
        return (c.kind == "songs" ? Charts.of(c.song).label : Charts.regions[c.region - 1]) + " · " + (Self.sorts.first { $0.1 == c.sort }?.0 ?? "")
    }

    private var panel: some View {
        @Bindable var c = model.charts
        return VStack(alignment: .leading, spacing: 10) {
            caption("榜单")
            Picker("榜单", selection: $c.kind.animation(.appleSmooth)) { Text("歌曲榜").tag("songs"); Text("歌手榜").tag("artists") }.pickerStyle(.segmented)
            if c.kind == "songs" {
                WordFlow(gap: 8) {
                    ForEach(Charts.songs) { d in
                        let on = d.id == c.song
                        Button { if !on { Haptics.tick(); withAnimation(.appleSmooth) { c.song = d.id } } } label: {
                            Text(d.label).font(.system(size: 14, weight: on ? .semibold : .medium)).foregroundStyle(on ? AnyShapeStyle(.background) : AnyShapeStyle(.primary))
                                .fixedSize().padding(.horizontal, 14).padding(.vertical, 7)
                                .background(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.08)), in: .capsule)
                        }
                        .buttonStyle(CardPress())
                    }
                }
            } else {
                Picker("地区", selection: $c.region.animation(.appleSmooth)) { ForEach(1...4, id: \.self) { Text(Charts.regions[$0 - 1]).tag($0) } }.pickerStyle(.segmented)
            }
            caption("排序")
            Picker("排序", selection: $c.sort.animation(.appleSmooth)) { ForEach(Self.sorts, id: \.1) { Text($0.0).tag($0.1) } }.pickerStyle(.segmented)
        }
        .onChange(of: c.kind) { Haptics.tick() }
        .onChange(of: c.region) { Haptics.tick() }
        .onChange(of: c.sort) { Haptics.tick() }
        .padding(16)
        .frame(maxWidth: 336)
        .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 12)
    }

    private func caption(_ t: String) -> some View { Text(t).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary) }

    @ViewBuilder private func songs(_ list: [ChartSong]?) -> some View {
        if let list {
            if list.isEmpty { Text("该榜单暂无数据").foregroundStyle(.secondary).padding(20) } else {
                let all = list.map(\.song)
                HStack(spacing: 12) {
                    PlayPill(symbol: "play.fill", label: "播放全部", filled: true) { player.play(all, at: 0) }
                    PlayPill(symbol: "shuffle", label: "随机播放", filled: false) { player.play(all.shuffled(), at: 0) }
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                ForEach(Array(list.enumerated()), id: \.element.id) { i, row in
                    Button { Haptics.confirm(); player.playNow(row.song) } label: {
                        HStack(spacing: 12) {
                            rank(i + 1)
                            Cover(url: row.song.artworkUrl, px: 150, radius: 10).frame(width: 50, height: 50)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.song.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                                Text(row.song.artist).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                                ranks(row.ranks)
                            }
                            Spacer(minLength: 0)
                        }
                        .modifier(ChartRow())
                    }
                    .buttonStyle(CardPress())
                    .contextMenu { SongMenu(song: row.song) }
                }
            }
        } else { SkeletonRows(count: 14) }
    }

    @ViewBuilder private func artists(_ list: [MergedArtist]?) -> some View {
        if let list {
            ForEach(Array(list.enumerated()), id: \.element.id) { i, a in
                NavigationLink(value: Route.artist(a.name, a.neteaseId)) {
                    HStack(spacing: 12) {
                        rank(i + 1)
                        Cover(url: a.avatar, px: 200, radius: 26).frame(width: 52, height: 52)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                            ranks(a.ranks)
                        }
                        Spacer(minLength: 0)
                        if let t = a.trend, t != 0 {
                            Text(t > 0 ? "↑\(t)" : "↓\(-t)").font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(t > 0 ? Color(Rgb(hex: 0x34C759)) : Color(Rgb(hex: 0xFF3B30)))
                        }
                    }
                    .modifier(ChartRow())
                }
                .buttonStyle(CardPress())
            }
        } else { SkeletonRows(count: 14) }
    }

    private func rank(_ n: Int) -> some View {
        Text("\(n)").font(.system(size: 17, weight: n <= 3 ? .black : .semibold)).foregroundStyle(n <= 3 ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)).frame(width: 34)
    }

    /// Each platform's place: 网 #3  Q #1  酷 —.
    private func ranks(_ r: [String: Int]) -> some View {
        HStack(spacing: 10) {
            ForEach(["netease", "qq", "kugou"], id: \.self) { p in
                HStack(spacing: 3) {
                    Marks(platforms: [p]).scaleEffect(0.8)
                    Text(r[p].map { "#\($0)" } ?? "—").font(.system(size: 12, weight: p == model.charts.sort ? .bold : .regular))
                        .foregroundStyle(p == model.charts.sort ? .primary : .secondary)
                }
            }
        }
    }
}

private struct ChartRow: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.horizontal, 10).padding(.vertical, 8)
            .background(.primary.opacity(0.06), in: .rect(cornerRadius: 18, style: .continuous)).contentShape(.rect)
    }
}
