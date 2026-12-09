import CoreImage.CIFilterBuiltins
import SwiftUI

/// A tab's own page.
struct MacTabPage: View {
    let tab: MacTab

    var body: some View {
        switch tab {
        case .home: HomePage()
        case .lists: MacListsPage()
        case .search: MacSearchPage()
        case .me: MacMePage()
        }
    }
}

/// What opens in the right pane (or moves to the left).
struct MacRoutePage: View {
    @Environment(AppModel.self) private var model
    let route: Route
    let pane: MacPane

    var body: some View {
        switch route {
        case .playlist(let p), .page(let p): MacPlaylistPage(playlist: p, pane: pane)
        case .daily: MacSongsPage(title: "每日推荐", songs: model.daily, pane: pane)
        case .history: MacHistoryPage(pane: pane)
        case .charts(let kind): MacChartsPage(pane: pane, kind: kind)
        case .artist(let name, let id): MacArtistPage(name: name, id: id, pane: pane)
        case .album(let a): MacAlbumPage(album: a, pane: pane)
        case .gs(let id): MacGsListPage(id: id, pane: pane)
        case .imports: MacPhonePage(title: "歌单管理", pane: pane) { ImportPage() }
        case .session(let id):
            if let s = model.importer.sessions.first(where: { $0.id == id }) { MacPhonePage(title: s.list.name, pane: pane) { SessionPage(session: s) } }
            else { MacPhonePage(title: "", pane: pane) { MacEmpty(text: "这次导入已经结束") } }
        case .record(let id): MacPhonePage(title: "导入记录", pane: pane) { RecordPage(gsId: id) }
        default:
            VStack(alignment: .leading) {
                MacPaneHeader(title: "", pane: pane)
                MacEmpty(text: "这个页面在 Mac 上还没做")
            }
            .padding(24)
        }
    }
}

/// 我的, laid out as the phone's (`MePage`): who is signed in and how long was heard, history, then the
/// settings in the phone's sections, with 灵动岛 for the Mac.
struct MacMePage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @AppStorage("listenUnit") private var unit = "hours"

    var body: some View {
        Form {
            Section {
                account("网易云音乐", model.account) { model.login = .netease } out: { Task { await model.logout() } }
                account("QQ 音乐", model.qqAccount) { model.login = .qq } out: { Task { await model.logoutQq() } }
                listened
            }
            Section {
                Button { model.open(.history) } label: {
                    LabeledContent("播放历史", value: "\(player.history.entries.count) 首").contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            MacSettingsSections()
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .top, spacing: 0) {
            Text("我的").font(.system(size: 30, weight: .bold)).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24).padding(.top, 12)
        }
        .modifier(MacCatSide())
    }

    private func account(_ name: String, _ a: Account?, login: @escaping () -> Void, out: @escaping () -> Void) -> some View {
        HStack(spacing: 14) {
            CoverImage(url: a?.avatarUrl ?? "", px: 120, radius: 22).frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(a?.nickname ?? "未登录").font(.system(size: 15, weight: .bold)).lineLimit(1)
                Text(name).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if a == nil { Button("登录", action: login) } else { Button("退出", role: .destructive, action: out).foregroundStyle(.red) }
        }
        .padding(.vertical, 2)
    }

    /// GluSpot 听歌时长, live, in rolling digits (phone `MePage.listened`).
    private var listened: some View {
        let ms = player.history.listenMs, total = ms.values.reduce(0, +)
        let text = unit == "hours" ? String(format: "%.1f", Double(total) / 3_600_000) : "\(total / 60_000)"
        let parts = [("netease", "网易云"), ("qq", "QQ 音乐"), ("other", "其他")].compactMap { k, name in
            (ms[k] ?? 0) > 0 ? String(format: "%@ %.1f 小时", name, Double(ms[k] ?? 0) / 3_600_000) : nil
        }
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("GluSpot 听歌时长").font(.system(size: 12)).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(text).font(.system(size: 30, weight: .bold).monospacedDigit()).contentTransition(.numericText()).animation(.appleSmooth, value: text)
                    Text(unit == "hours" ? "小时" : "分钟").font(.system(size: 14, weight: .semibold))
                }
                Text(parts.isEmpty ? "开始播放后将在此累计" : parts.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Picker("单位", selection: $unit) { Text("小时").tag("hours"); Text("分钟").tag("minutes") }.pickerStyle(.segmented).fixedSize().labelsHidden()
        }
    }
}

/// A list of songs with a header (每日推荐 and the like), as any list: main cover and drifting covers.
struct MacSongsPage: View {
    @Environment(Player.self) private var player
    let title: String
    let songs: [Song]
    let pane: MacPane

    var body: some View {
        let arts = MacListScaffold<EmptyView, EmptyView>.arts(songs)
        MacListScaffold(arts: arts, pane: pane) {
            MacListHead(own: "", arts: arts, title: title, sub: "\(songs.count) 首", pane: pane) {
                Button { player.play(songs, at: 0) } label: { Label("播放", systemImage: "play.fill") }.buttonStyle(.borderedProminent)
                Button { player.play(songs.shuffled(), at: 0) } label: { Label("随机播放", systemImage: "shuffle") }
            }
        } rows: {
            MacSongTable(songs: songs, compact: pane == .left)
        }
    }
}

struct MacShelf<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.weight(.bold))
            content
        }
    }
}

struct MacEmpty: View {
    let text: String
    var action: (String, () -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            CatIdle().frame(width: 110, height: 110)
            Text(text).foregroundStyle(.secondary)
            if let action { Button(action.0, action: action.1).buttonStyle(.borderedProminent) }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 40)
    }
}

/// Playlists as covers; click opens it in the right pane, right-click plays.
struct MacPlaylistGrid: View {
    @Environment(AppModel.self) private var model
    let lists: [Playlist]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 210), spacing: 18)], alignment: .leading, spacing: 20) {
            ForEach(lists) { p in
                MacPlaylistTile(playlist: p)
                    .onTapGesture { model.open(.playlist(p)) }
                    .contextMenu {
                        Button("打开") { model.open(.playlist(p)) }
                        Button("播放") { play(p) }
                        if !model.signedIn.isEmpty {
                            Button(model.pinned(p.id) ? "取消置顶" : "置顶到首页") { model.togglePin(p) }
                        }
                    }
            }
        }
    }

    private func play(_ p: Playlist) {
        Task { if let songs = try? await model.tracks(p.id), !songs.isEmpty { model.player.play(songs, at: 0) } }
    }
}

struct MacPlaylistTile: View {
    let playlist: Playlist
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverImage(url: playlist.artworkUrl, px: 400, radius: 12)
                .aspectRatio(1, contentMode: .fit)
                .shadow(color: .black.opacity(hover ? 0.25 : 0.1), radius: hover ? 10 : 4, y: hover ? 6 : 2)
                .scaleEffect(hover ? 1.03 : 1)
            Text(playlist.title).font(.callout).lineLimit(2)
            if playlist.trackCount > 0 { Text("\(playlist.trackCount) 首").font(.caption).foregroundStyle(.secondary) }
        }
        .contentShape(.rect)
        .onHover { h in withAnimation(.appleSnappy) { hover = h } }
    }
}

/// A playlist's songs, under the phone's header: its cover with two of its songs' standing out behind,
/// and its songs' covers drifting by behind the page's top (`MacListScaffold`).
struct MacPlaylistPage: View {
    @Environment(AppModel.self) private var model
    let playlist: Playlist
    var pane: MacPane = .right
    @State private var songs: [Song] = []
    @State private var loading = true

    var body: some View {
        MacListScaffold(arts: MacListScaffold<EmptyView, EmptyView>.arts(songs), pane: pane) {
            MacListHead(own: playlist.artworkUrl, arts: MacListScaffold<EmptyView, EmptyView>.arts(songs), title: playlist.title,
                        sub: loading ? "" : "\(songs.count) 首", pane: pane) {
                if !songs.isEmpty {
                    Button { model.player.play(songs, at: 0) } label: { Label("播放", systemImage: "play.fill") }.buttonStyle(.borderedProminent)
                    Button { model.player.play(songs.shuffled(), at: 0) } label: { Label("随机播放", systemImage: "shuffle") }
                }
                pin
            }
        } rows: {
            if loading { SkeletonRows(count: 8).padding(.top, 12) }
            else if songs.isEmpty { MacEmpty(text: "这个歌单里没有歌") }
            else { MacSongTable(songs: songs, compact: pane == .left) }
        }
        .task {
            loading = true
            songs = (try? await model.tracks(playlist.id)) ?? []
            loading = false
        }
    }
}

/// A list page: back, the header, the rows; behind the top, the list's songs' covers drifting in three rows
/// (phone `StreamBand`), from the window's top edge under the tab bar, fading as the page scrolls on.
struct MacListScaffold<Head: View, Rows: View>: View {
    let arts: [String]
    let pane: MacPane
    @ViewBuilder let head: () -> Head
    @ViewBuilder let rows: () -> Rows
    @State private var y: CGFloat = 0

    /// Up to 42 distinct covers of the songs, in order.
    static func arts(_ songs: [Song]) -> [String] {
        var seen: Set<String> = []
        return Array(songs.map(\.artworkUrl).filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(42))
    }

    var body: some View {
        GeometryReader { g in
            let top = g.safeAreaInsets.top, band = top + 300
            let away = min(1, max(0, y / 260))
            ZStack(alignment: .top) {
                if arts.count >= 3 {
                    CoverStream(arts: arts, height: band).frame(height: band)
                        .mask(LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .black.opacity(0.62), location: 0.35),
                                                     .init(color: .black.opacity(0.3), location: 0.72), .init(color: .clear, location: 1)],
                                             startPoint: .top, endPoint: .bottom))
                        .opacity(1 - away).offset(y: -band * 0.18 * away)
                        .ignoresSafeArea(.container, edges: .top)
                        .allowsHitTesting(false)
                        .transition(.opacity.animation(.easeInOut(duration: 1.2)))
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        MacPaneHeader(title: "", pane: pane)
                        head()
                        rows()
                    }
                    .padding(.horizontal, 20).padding(.vertical, 12)
                }
                .scrollIndicators(.never)
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, v in y = v }
            }
        }
    }
}

/// The header of a list: the main cover (`MainCover`, songs fanned behind it), the title, a line, buttons.
struct MacListHead<Title: View, Buttons: View>: View {
    let own: String
    let arts: [String]
    let title: String
    let sub: String
    let pane: MacPane
    @ViewBuilder var mark: () -> Title
    @ViewBuilder let buttons: () -> Buttons

    init(own: String, arts: [String], title: String, sub: String, pane: MacPane,
         @ViewBuilder mark: @escaping () -> Title = { EmptyView() }, @ViewBuilder buttons: @escaping () -> Buttons) {
        self.own = own; self.arts = arts; self.title = title; self.sub = sub; self.pane = pane; self.mark = mark; self.buttons = buttons
    }

    var body: some View {
        let side: CGFloat = pane == .left ? 120 : 180
        HStack(alignment: .bottom, spacing: 22) {
            MainCover(own: own, songs: arts, size: side, corner: 16, spread: arts.count >= 2 ? 1 : 0)
                .padding(.horizontal, side * 0.16)
                .animation(.compose(0.82, 420), value: arts.count >= 2)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(title).font(.system(size: pane == .left ? 20 : 28, weight: .bold)).lineLimit(2)
                    mark()
                }
                if !sub.isEmpty { Text(sub).foregroundStyle(.secondary) }
                HStack { buttons() }
            }
        }
        .padding(.top, 6)
    }
}

extension MacPlaylistPage {
    /// The phone's 置顶到首页: the list becomes a block on 推荐.
    @ViewBuilder var pin: some View {
        if !model.signedIn.isEmpty {
            let on = model.pinned(playlist.id)
            Button { Haptics.confirm(); withAnimation(.compose(0.82, 420)) { model.togglePin(playlist) } } label: {
                Label(on ? "取消置顶" : "置顶到首页", systemImage: on ? "pin.slash" : "pin")
            }
        }
    }
}

/// Songs as rows: hover lights a row, a click chooses it, double-click or Return plays from it, the arrow
/// keys move the choice, right-click has the rest.
struct MacSongTable: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(MacShellState.self) private var shell
    let songs: [Song]
    var compact = false
    /// A GluSpot list's songs can be taken out of it.
    var remove: ((Song) -> Void)? = nil
    /// Instead of playing the list from a song (search plays only that song, right after the current one).
    var playOne: ((Song) -> Void)? = nil
    /// The platforms each song (by id) was found on, shown as the phone's marks.
    var marks: [String: [String]] = [:]
    @State private var hovered: String?
    @State private var chosen: Int?

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(songs.enumerated()), id: \.element.id) { i, s in
                let on = player.current?.id == s.id
                HStack(spacing: 12) {
                    ZStack {
                        if hovered == s.id {
                            Button { start(i) } label: { Image(systemName: "play.fill") }.buttonStyle(.borderless)
                        } else if on {
                            Image(systemName: player.playing ? "speaker.wave.2.fill" : "speaker.fill").foregroundStyle(.tint)
                        } else {
                            Text("\(i + 1)").monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 28)
                    CoverImage(url: s.artworkUrl, px: 100, radius: 5).frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.title).lineLimit(1).foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        Text(s.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !compact {
                        Text(s.album).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let m = marks[s.id], !m.isEmpty { Marks(platforms: m) }
                    if model.liked.contains(s.id) { Image(systemName: "heart.fill").font(.caption).foregroundStyle(.pink) }
                    Text(clock(s.durationMs)).font(.callout).monospacedDigit().foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(chosen == i ? Color.primary.opacity(0.13) : hovered == s.id ? Color.primary.opacity(0.07) : .clear, in: .rect(cornerRadius: 8))
                .contentShape(.rect)
                .onHover { if $0 { hovered = s.id } else if hovered == s.id { hovered = nil } }
                .gesture(TapGesture(count: 2).onEnded { chosen = i; start(i) }
                    .exclusively(before: TapGesture(count: 1).onEnded { chosen = i }))
                .contextMenu {
                    Button("播放") { start(i) }
                    Button("下一首播放") { player.playNext(s) }
                    let who = ArtistData.main(s.artist)
                    if !who.isEmpty { Button("歌手：\(who)") { shell.open(.artist(who, nil)) } }
                    Divider()
                    Button(model.liked.contains(s.id) ? "取消喜欢" : "喜欢") { Task { await model.toggleLike(s) } }
                    Button("加入歌单…") { model.adding = [s] }
                    if let remove { Button("从歌单中删除", role: .destructive) { remove(s) } }
                }
            }
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.return) { if let c = chosen, songs.indices.contains(c) { start(c); return .handled }; return .ignored }
        .onKeyPress(.downArrow) { chosen = min(songs.count - 1, (chosen ?? -1) + 1); return .handled }
        .onKeyPress(.upArrow) { chosen = max(0, (chosen ?? 1) - 1); return .handled }
    }

    private func start(_ i: Int) { if let playOne { playOne(songs[i]) } else { player.play(songs, at: i) } }
}

/// 搜索, as the phone's `SearchPage`: every platform at once as you type, the artist the query names, the best
/// match large, then the rest with the platforms each was found on; a song plays right after the current
/// one. Recent searches when the field is empty. Tapping 搜索 drops the field down under the tab bar;
/// scrolled past, the field goes up into the tab bar (`MacTabsBar`) and typing carries on there.
struct MacSearchPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(MacShellState.self) private var shell
    @AppStorage("searchHistory") private var stored = ""
    @State private var results: [MoreSearch.Row]?
    @State private var artist: ArtistInfo?
    @State private var busy = false
    @State private var editing = false
    @State private var confirmClear = false
    @State private var dropped = false
    @FocusState private var focused: Bool

    private var history: [String] { stored.isEmpty ? [] : stored.components(separatedBy: "\n") }
    private var query: String { shell.searchText }

    var body: some View {
        @Bindable var shell = shell
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("搜索").font(.system(size: 30, weight: .bold))
                if dropped {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("歌曲、歌手、专辑", text: $shell.searchText).textFieldStyle(.plain).font(.title3)
                            .focused($focused)
                            .onSubmit { shell.searchSubmit += 1 }
                        if busy { ProgressView().controlSize(.small) }
                        else if !query.isEmpty {
                            Button { shell.searchText = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                    .glassEffect(.regular, in: .capsule)
                    .opacity(shell.searchDocked ? 0 : 1)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
                Text("聚合 网易云 · QQ 音乐 · Apple Music · 酷狗").font(.system(size: 12)).foregroundStyle(.secondary)
                if let results {
                    if results.isEmpty { MacEmpty(text: "没有找到「\(query)」") }
                    if let artist, !results.isEmpty {
                        Button { remember(); shell.open(.artist(artist.name, artist.id)) } label: { who(artist) }.buttonStyle(CardPress())
                    }
                    if let first = results.first {
                        Button { play(first.song) } label: { best(first) }.buttonStyle(CardPress())
                            .contextMenu { Button("播放全部") { remember(); player.play(results.map(\.song), at: 0) } }
                    }
                    let rest = Array(results.dropFirst())
                    if !rest.isEmpty {
                        MacSongTable(songs: rest.map(\.song), playOne: play,
                                     marks: Dictionary(rest.map { ($0.song.id, $0.platforms) }) { a, _ in a })
                    }
                } else if busy {
                    SkeletonRows(count: 8).padding(.top, 8)
                } else if history.isEmpty {
                    Text("输入歌名、歌手或专辑，边打边搜；点一首歌会排在正在播放的后面。").font(.system(size: 14)).foregroundStyle(.secondary)
                } else {
                    recent
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
        }
        .scrollIndicators(.never)
        // Past its own field, the field goes up into the tab bar.
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 74 } action: { _, past in
            if past != shell.searchDocked { shell.searchDocked = past }
        }
        .task(id: query) { await search() }
        .onAppear {
            // Comes down from under the tab bar, ready to type.
            withAnimation(.compose(0.8, 380).delay(0.05)) { dropped = true }
            Task { try? await Task.sleep(for: .milliseconds(120)); if !shell.searchDocked { focused = true } }
        }
        .onDisappear { shell.searchDocked = false; shell.searchEditing = false }
        .onChange(of: shell.searchFocus) { if !shell.searchDocked { focused = true } }
        .onChange(of: shell.searchDocked) { _, docked in if !docked, shell.searchEditing { focused = true } }
        .onChange(of: focused) { _, now in if now { shell.searchEditing = true } else if !shell.searchDocked { shell.searchEditing = false } }
        .onChange(of: shell.searchSubmit) { remember() }
        .confirmationDialog("清除全部搜索记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清除", role: .destructive) { stored = ""; editing = false }
        } message: { Text("最近搜索会全部删除，无法恢复。") }
    }

    /// Recent searches. Deleting is a mode of its own, so a click can never remove one by accident.
    private var recent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("最近搜索").font(.system(size: 17, weight: .bold))
                Spacer()
                if editing { Button("全部清除", role: .destructive) { confirmClear = true } }
                Button(editing ? "完成" : "编辑") { withAnimation(.appleSnappy) { editing.toggle() } }.fontWeight(.semibold)
            }
            .buttonStyle(.borderless)
            WordFlow(gap: 8) {
                ForEach(history, id: \.self) { h in
                    Button {
                        if editing { withAnimation(.appleSnappy) { stored = history.filter { $0 != h }.joined(separator: "\n") } } else { shell.searchText = h }
                    } label: {
                        HStack(spacing: 6) {
                            Text(h).font(.system(size: 14)).lineLimit(1)
                            if editing { Image(systemName: "xmark.circle.fill").font(.system(size: 14)).opacity(0.5) }
                        }
                        .frame(maxWidth: 240).fixedSize()
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.primary.opacity(0.07), in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
            if editing { Text("点一条即可删除").font(.system(size: 12)).foregroundStyle(.secondary) }
        }
    }

    /// The artist this search is, above the songs; it opens their page.
    private func who(_ a: ArtistInfo) -> some View {
        HStack(spacing: 14) {
            CoverImage(url: a.avatar, px: 200, radius: 28).frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text("歌手").font(.system(size: 12)).foregroundStyle(.secondary)
                Text(a.name).font(.system(size: 18, weight: .bold)).lineLimit(1)
                Text("\(a.songCount) 首歌曲 · \(a.albumCount) 张专辑").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
        }
        .padding(12)
        .background(.primary.opacity(0.06), in: .rect(cornerRadius: 22, style: .continuous))
        .contentShape(.rect)
    }

    private func best(_ row: MoreSearch.Row) -> some View {
        HStack(spacing: 14) {
            CoverImage(url: row.song.artworkUrl, px: 240, radius: 14).frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 2) {
                HStack { Text("最佳匹配").font(.system(size: 12)).foregroundStyle(.secondary); Marks(platforms: row.platforms) }
                Text(marked(row.song.title)).font(.system(size: 19, weight: .bold)).lineLimit(2).multilineTextAlignment(.leading)
                Text(marked(row.song.artist)).font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "play.fill").foregroundStyle(.white).frame(width: 42, height: 42).background(.tint, in: .circle)
        }
        .padding(12)
        .background(.primary.opacity(0.06), in: .rect(cornerRadius: 22, style: .continuous))
        .contentShape(.rect)
    }

    /// The parts that match the query's words.
    private func marked(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        for word in query.split(whereSeparator: \.isWhitespace) {
            var from = out.startIndex
            while from < out.endIndex, let r = out[from...].range(of: word, options: .caseInsensitive) {
                out[r].foregroundColor = .accentColor
                out[r].inlinePresentationIntent = .stronglyEmphasized
                from = r.upperBound
            }
        }
        return out
    }

    private func play(_ song: Song) { Haptics.confirm(); remember(); player.playNow(song) }

    private func remember() {
        let q = query.trimmed
        if !q.isEmpty { stored = ([q] + history.filter { $0 != q }).prefix(12).joined(separator: "\n") }
    }

    /// The phone's search, unchanged: after a short pause in the typing, every platform at once.
    private func search() async {
        let q = query.trimmed
        guard !q.isEmpty else { results = nil; artist = nil; busy = false; return }
        try? await Task.sleep(for: .milliseconds(350))
        if Task.isCancelled { return }
        busy = true
        async let netease = (try? model.api.search(q)) ?? []
        async let qq = model.qq.search(q)
        async let apple = MoreSearch.apple(q)
        async let kugou = MoreSearch.kugou(q)
        async let people = (try? await model.api.searchArtists(q, limit: 3)) ?? []
        let lists = await [(name: "netease", songs: netease), (name: "qq", songs: qq), (name: "apple", songs: apple), (name: "kugou", songs: kugou)]
        if Task.isCancelled { return }
        let found = await people
        if Task.isCancelled { return }
        let rows = MoreSearch.merge(lists, signedIn: model.signedIn, query: q)
        let who = MoreSearch.singer(q, found, rows)
        withAnimation(.appleSmooth) { artist = who; results = rows }
        busy = false
    }
}

/// 排行榜, as the phone's `ChartsPage`: 歌曲榜 (one chip per chart) or 歌手榜 (by region), each merged from
/// 网易云, QQ 音乐 and 酷狗 and sortable by one of them. Opened as 歌手排行榜 it starts on the singers.
struct MacChartsPage: View {
    @Environment(AppModel.self) private var model
    @Environment(MacShellState.self) private var shell
    var pane: MacPane = .right
    var kind = "songs"

    private static let sorts = [("综合", "all"), ("网易云", "netease"), ("QQ 音乐", "qq"), ("酷狗", "kugou")]

    var body: some View {
        @Bindable var c = model.charts
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MacPaneHeader(title: c.kind == "songs" ? "歌曲排行榜" : "歌手排行榜", pane: pane)
                HStack(spacing: 12) {
                    Picker("榜单", selection: $c.kind.animation(.appleSmooth)) { Text("歌曲榜").tag("songs"); Text("歌手榜").tag("artists") }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 180)
                    Picker("排序", selection: $c.sort.animation(.appleSmooth)) { ForEach(Self.sorts, id: \.1) { Text($0.0).tag($0.1) } }
                        .pickerStyle(.segmented).labelsHidden().frame(width: 300)
                }
                if c.kind == "songs" {
                    Picker("榜单", selection: $c.song) { ForEach(Charts.songs) { Text($0.label).tag($0.id) } }
                        .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 560)
                    if let rows = c.shownSongs {
                        MacSongTable(songs: rows.map(\.song), compact: pane == .left,
                                     marks: Dictionary(rows.map { ($0.song.id, $0.ranks.keys.sorted()) }) { a, _ in a })
                    } else { SkeletonRows(count: 12).padding(.top, 8) }
                } else {
                    Picker("地区", selection: $c.region.animation(.appleSmooth)) { ForEach(1...4, id: \.self) { Text(Charts.regions[$0 - 1]).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 400)
                    if let list = c.shownArtists { artists(list) } else { SkeletonRows(count: 12).padding(.top, 8) }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .scrollIndicators(.never)
        .onAppear { if c.kind != kind { c.kind = kind } }
        .task(id: "\(c.kind) \(c.song) \(c.region)") { await c.load(model) }
    }

    private func artists(_ list: [MergedArtist]) -> some View {
        LazyVStack(spacing: 6) {
            ForEach(Array(list.enumerated()), id: \.element.id) { i, a in
                Button { model.open(.artist(a.name, a.neteaseId)) } label: {
                    HStack(spacing: 12) {
                        Text("\(i + 1)").font(.system(size: 17, weight: i < 3 ? .black : .semibold))
                            .foregroundStyle(i < 3 ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)).frame(width: 34)
                        CoverImage(url: a.avatar, px: 200, radius: 26).frame(width: 52, height: 52)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(a.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                            ranks(a.ranks)
                        }
                        Spacer(minLength: 0)
                        if let t = a.trend, t != 0 {
                            Text(t > 0 ? "↑\(t)" : "↓\(-t)").font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(t > 0 ? Color(Rgb(hex: 0x34C759)) : Color(Rgb(hex: 0xFF3B30)))
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(.primary.opacity(0.06), in: .rect(cornerRadius: 18, style: .continuous))
                    .contentShape(.rect)
                }
                .buttonStyle(CardPress())
            }
        }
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

/// 最近播放, newest first.
struct MacHistoryPage: View {
    @Environment(Player.self) private var player
    var pane: MacPane = .right

    var body: some View {
        let songs = player.history.entries.map(\.song)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MacPaneHeader(title: "最近播放", pane: pane)
                if songs.isEmpty { MacEmpty(text: "播放过的歌曲将显示在这里") } else {
                    MacSongTable(songs: Array(songs.prefix(300)), compact: pane == .left)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .scrollIndicators(.never)
    }
}

/// QR sign-in in a sheet: scan with the phone app, or (NetEase) sign in on its own web page.
struct MacLoginSheet: View {
    let platform: Platform
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var qr: NSImage?
    @State private var text = "正在获取二维码…"
    @State private var expired = false
    @State private var round = 0
    @State private var web = false
    @State private var webFailed = false

    var body: some View {
        if web { webPage } else { qrPage }
    }

    /// 网页登录: GluSpot takes only the session the page leaves; it never sees what is typed there.
    private var webPage: some View {
        VStack(spacing: 0) {
            HStack {
                Button { web = false } label: { Label("扫码登录", systemImage: "chevron.left") }
                Spacer()
                Text("网页登录").font(.headline)
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
            NeteaseWebLogin { session in
                Task { if !(await model.webSignedIn(session)) { web = false; webFailed = true } }
            }
        }
        .frame(width: 560, height: 640)
    }

    private var qrPage: some View {
        VStack(spacing: 18) {
            Text("登录\(platform.label)").font(.title2.weight(.bold))
            ZStack {
                RoundedRectangle(cornerRadius: 18).fill(.white).frame(width: 232, height: 232)
                if let qr {
                    Image(nsImage: qr).interpolation(.none).resizable().scaledToFit().frame(width: 204, height: 204).opacity(expired ? 0.3 : 1)
                } else if !expired {
                    CatLoader().frame(width: 90, height: 90)
                }
            }
            Text(text).multilineTextAlignment(.center).foregroundStyle(.secondary)
            HStack {
                if expired { Button("刷新二维码") { round += 1 }.buttonStyle(.borderedProminent) }
                if platform == .netease { Button("网页登录") { webFailed = false; web = true } }
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if platform == .netease {
                Text(webFailed ? "网页登录没有成功，请再试一次，或者扫码。" : "网页登录：在网易云的官方网页上用手机号、验证码或密码登录；GluSpot 只取登录后的会话。")
                    .font(.caption).foregroundStyle(webFailed ? .red : .secondary).multilineTextAlignment(.center)
            }
        }
        .padding(28)
        .frame(width: 340)
        .task(id: round) { await run() }
    }

    private func run() async {
        qr = nil
        expired = false
        text = "正在获取二维码…"
        switch platform {
        case .netease:
            let key: String
            do { key = try await model.api.qrKey() } catch {
                if Task.isCancelled { return }
                text = error.localizedDescription; expired = true; return
            }
            qr = Self.code(model.api.qrUrl(key))
            text = "用网易云音乐 App 扫码登录"
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let state = try? await model.api.qrCheck(key) else { continue }
                switch state {
                case .waiting: break
                case .scanned: text = "已扫码，请在手机上确认"
                case .expired: text = "二维码已过期"; expired = true; return
                case .confirmed: text = "登录成功"; await model.loggedIn(); return
                }
            }
        case .qq:
            await model.qq.login { event in
                await MainActor.run {
                    switch event {
                    case .code(let png): qr = NSImage(data: png); text = "用 QQ 音乐 App 扫码登录"
                    case .scanned: text = "已扫码，请在手机上确认"
                    case .done(let a): text = "登录成功"; model.qqSignedIn(a)
                    case .failed(let why): text = why; expired = true
                    }
                }
            }
        }
    }

    private static func code(_ s: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(s.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}

/// ⌘, : the few settings the Mac page has so far.
/// The Settings window: the same sections as 我的.
struct MacSettings: View {
    var body: some View {
        Form { MacSettingsSections() }.formStyle(.grouped).modifier(MacCatSide())
    }
}

/// Settings on the left, the cat resting on the right; a narrow window keeps only the settings.
struct MacCatSide: ViewModifier {
    func body(content: Content) -> some View {
        GeometryReader { g in
            let wide = g.size.width >= 820
            HStack(spacing: 0) {
                content.frame(width: wide ? min(640, g.size.width * 0.58) : g.size.width)
                if wide {
                    VStack(spacing: 14) {
                        CatIdle().frame(width: 220, height: 220)
                        Text("GluSpot").font(.system(size: 20, weight: .bold))
                        Text("版本 " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
                }
            }
            .animation(.appleSmooth, value: wide)
        }
    }
}

/// The phone's settings sections (`MePage`) — 播放, 性能与存储, 外观, 歌词 — with 灵动岛 for the Mac.
struct MacSettingsSections: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @AppStorage("cacheMB") private var cacheMB = 256
    @AppStorage("mac.island.solid") private var islandSolid = false
    @AppStorage("mac.island.screen") private var screen = 0
    @State private var used = -1
    @State private var providers = false

    var body: some View {
        @Bindable var model = model
        @Bindable var player = player
        Section {
            Picker("音质", selection: $player.quality) { ForEach(Quality.levels, id: \.key) { Text($0.label).tag($0.key) } }
            Picker("漫游风格", selection: Binding(get: { model.roamMode.id }, set: { model.roamMode = RoamMode.of($0) })) {
                ForEach(RoamMode.netease) { Text($0.label).tag($0.id) }
            }
            Toggle(isOn: $model.djEnabled.animation()) { note("私人 DJ", "私人漫游时，在歌曲之间插播 DJ 串场语音") }
                .task(id: model.djEnabled) { if model.djEnabled { await model.loadDjVoices() } }
            if model.djEnabled, !model.djVoices.isEmpty {
                Picker("DJ 音色", selection: Binding(get: { model.djChosen }, set: { model.djVoice = $0 })) { ForEach(model.djVoices) { Text($0.name).tag($0.id) } }
            }
            HStack {
                note("自定义音源", model.providers.smartMatch ? "音源智能匹配已开，\(model.providers.active.count) 个音源启用" : "GluSpot 不提供任何音源；可以添加自己有权使用的音源脚本")
                Spacer()
                Button("管理…") { providers = true }
            }
            .sheet(isPresented: $providers) {
                NavigationStack {
                    ProvidersPage().navigationTitle("自定义音源")
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { providers = false } } }
                }
                .frame(minWidth: 560, minHeight: 640)
            }
        } header: { Text("播放") } footer: { Text("网易云按会员等级和版权给出实际音质；播放页显示实际拿到的音质，也可以在那里直接切换。").foregroundStyle(.secondary) }
        Section("性能与存储") {
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("图片缓存上限", value: cacheMB >= 1024 ? String(format: "%.1f GB", Double(cacheMB) / 1024) : "\(cacheMB) MB")
                // Squared, so most of the slider is the useful small sizes.
                Slider(value: Binding(get: { (Double(cacheMB - 5) / 2043).squareRoot() }, set: { cacheMB = 5 + Int(2043 * $0 * $0) })) { editing in
                    if !editing { URLCache.shared.diskCapacity = cacheMB << 20; measure() }
                }
            }
            HStack {
                Text(used < 0 ? "正在计算缓存…" : String(format: "已缓存 %.1f MB", Double(used) / 1_048_576)).font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Button("清除缓存", role: .destructive) { URLCache.shared.removeAllCachedResponses(); measure() }
            }
        }
        .onAppear(perform: measure)
        Section("外观") {
            Picker("背景样式", selection: Binding(get: { model.background.family }, set: { model.background = model.background.with($0) }).animation()) {
                ForEach(Background.Family.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            if model.background.solidFamily {
                Toggle(isOn: Binding(get: { model.background == .sea }, set: { model.background = $0 ? .sea : .solid }).animation()) {
                    note("随副歌变色", "副歌到来时背景转为第二种颜色，播放页显示海平面效果；关闭后是固定的封面色")
                }
                // 纯色 and 随副歌变色 keep their own share; 随副歌变色 at most 40 %.
                VStack(alignment: .leading, spacing: 4) {
                    if model.background == .sea {
                        LabeledContent("背景混色", value: String(format: "黑/白 %.0f%%", model.seaMix * 100))
                        Slider(value: $model.seaMix, in: 0.1...Tint.seaMixMost)
                    } else {
                        LabeledContent("背景混色", value: String(format: "黑/白 %.0f%%", model.solidMix * 100))
                        Slider(value: $model.solidMix, in: 0.1...0.9)
                    }
                    Text("封面颜色里混入主题的黑（深色）或白（浅色），混黑用白字、混白用黑字。随副歌变色单独调节，最多 40%。").font(.caption).foregroundStyle(.secondary)
                }
            }
            accent
            Picker("主题", selection: $model.theme) { ForEach(ThemeMode.allCases) { Text($0.label).tag($0) } }
        }
        Section("灵动岛") {
            Picker("位置", selection: $model.macIsland) { ForEach(MacIslandMode.allCases) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
            Picker(selection: $islandSolid) { Text("玻璃").tag(false); Text("纯色").tag(true) } label: {
                note("外观", "纯色：整块用颜色一 / 颜色二，没有封面颜色时全黑，没有玻璃边")
            }
            .pickerStyle(.segmented)
            MacNotchControls()
            if NSScreen.screens.count > 1 {
                Picker("显示器", selection: Binding(get: { screen }, set: { screen = $0; MacIsland.shared.screenChanged() })) {
                    Text("自动").tag(0)
                    ForEach(NSScreen.screens, id: \.self) { Text($0.localizedName).tag(MacIsland.displayID($0)) }
                }
            }
        }
        Section("歌词") {
            Picker("字重", selection: $model.lyricStyle.weight) { Text("常规").tag(400); Text("中等").tag(500); Text("粗").tag(700); Text("特粗").tag(900) }
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("字号", value: String(format: "%.0f%%", model.lyricStyle.scale * 100))
                Slider(value: $model.lyricStyle.scale, in: 0.75...1.4)
            }
            Toggle(isOn: $model.showTranslation.animation()) { note("歌词翻译", "在每行歌词下方显示翻译") }
            Toggle(isOn: $model.lyricStyle.blur) { note("景深模糊", "当前行以外的歌词轻微虚化；关闭后所有歌词保持清晰") }
            if model.showTranslation {
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent("翻译字号", value: String(format: "%.0f%%", model.lyricStyle.translationScale * 100))
                    Slider(value: $model.lyricStyle.translationScale, in: 0.7...1.5)
                }
            }
        }
        Section("关于") { AboutRows() }
    }

    private func measure() { used = URLCache.shared.currentDiskUsage }

    private func note(_ title: String, _ hint: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(hint).font(.caption).foregroundStyle(.secondary)
        }
    }

    /// 配色: follow the playing cover, or a colour of one's own from the swatches or the hue slider.
    private var accent: some View {
        @Bindable var model = model
        let swatches = [0xFF3B30, 0xFF9500, 0xFFCC00, 0x34C759, 0x00C7BE, 0x30B0C7, 0x32ADE6, 0x007AFF, 0x5856D6, 0xAF52DE, 0xFF2D55, 0xA2845E]
        let now = macRgb(model.accentColor)
        func hex(_ c: Rgb) -> Int { Int((c.r * 255).rounded()) << 16 | Int((c.g * 255).rounded()) << 8 | Int((c.b * 255).rounded()) }
        return VStack(alignment: .leading, spacing: 10) {
            Picker("配色", selection: $model.accentMode) { Text("跟随封面").tag("follow"); Text("自定义").tag("custom") }.pickerStyle(.segmented)
            HStack(spacing: 10) {
                ForEach(swatches, id: \.self) { c in
                    Button { model.accentColor = c; model.accentMode = "custom" } label: {
                        Circle().fill(Color(macRgb(c))).frame(width: 24, height: 24)
                            .overlay { if c == model.accentColor { Circle().strokeBorder(.primary, lineWidth: 2.5) } }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(format: "颜色 %06X", c))
                }
            }
            LabeledContent("色相", value: String(format: "%.0f°", max(0, now.hue)))
            Slider(value: Binding(get: { max(0, now.hue) }, set: {
                model.accentColor = hex(Rgb.hsv($0, max(0.6, now.saturation), max(0.75, now.value)))
                model.accentMode = "custom"
            }), in: 0...359)
            Text(model.accentMode == "custom" ? "按钮、开关、选中的标签都用这个颜色。" : "跟着正在播放的封面变色；没在放歌时用上面选的颜色。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
