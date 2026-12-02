import CoreImage.CIFilterBuiltins
import SwiftUI

/// A tab's own page.
struct MacTabPage: View {
    let tab: MacTab

    var body: some View {
        switch tab {
        case .home: MacHomePage()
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
        case .charts: MacChartsPage(pane: pane)
        case .artist(let name, let id): MacArtistPage(name: name, id: id, pane: pane)
        case .album(let a): MacAlbumPage(album: a, pane: pane)
        default:
            VStack(alignment: .leading) {
                MacPaneHeader(title: "", pane: pane)
                MacEmpty(text: "这个页面在 Mac 上还没做")
            }
            .padding(24)
        }
    }
}

/// 推荐: the phone's blocks — daily, roam, charts, recent — then recommended playlists. 专辑块 lives in
/// the player page only (desktop spec § Layouts).
struct MacHomePage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Text(Self.greeting).font(.system(size: 30, weight: .bold))
                if model.account == nil, model.ready {
                    MacEmpty(text: "登录网易云音乐后，这里会有每日推荐和你的歌单", action: ("登录网易云音乐", { model.login = .netease }))
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 260), spacing: 14)], spacing: 14) {
                    if !model.daily.isEmpty {
                        MacBlock(title: "每日推荐", sub: "\(model.daily.count) 首", arts: model.daily.prefix(3).map(\.artworkUrl)) { model.open(.daily) }
                    }
                    if model.account != nil {
                        MacBlock(title: "私人漫游", sub: model.roamMode.label, arts: model.roamNext.prefix(3).map(\.artworkUrl), symbol: "dot.radiowaves.left.and.right") {
                            Task { await model.playRoam() }
                        }
                    }
                    MacBlock(title: "排行榜", sub: "网易云 · QQ · 酷狗", arts: [], symbol: "chart.bar.fill") { model.open(.charts("songs")) }
                    MacBlock(title: "最近播放", sub: "\(player.history.entries.count) 首", arts: player.history.entries.prefix(3).map(\.song.artworkUrl), symbol: "clock.fill") { model.open(.history) }
                }
                if !model.recommended.isEmpty {
                    MacShelf(title: "推荐歌单") { MacPlaylistGrid(lists: model.recommended) }
                } else if model.recommendedLoading {
                    CatLoader().frame(width: 80, height: 80).frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
        }
        .scrollIndicators(.never)
    }

    static var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 5 ? "夜深了" : h < 11 ? "早上好" : h < 13 ? "中午好" : h < 18 ? "下午好" : "晚上好"
    }
}

/// A home block: up to three covers fanned behind the name; hover lifts it.
struct MacBlock: View {
    let title: String
    let sub: String
    let arts: [String]
    var symbol = "music.note"
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.primary.opacity(hover ? 0.1 : 0.06))
                HStack(spacing: -26) {
                    ForEach(Array(arts.filter { !$0.isEmpty }.prefix(3).enumerated()), id: \.offset) { i, a in
                        CoverImage(url: a, px: 200, radius: 10).frame(width: 58, height: 58)
                            .rotationEffect(.degrees(Double(i - 1) * 7))
                            .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
                            .zIndex(Double(3 - i))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(14)
                if arts.allSatisfy(\.isEmpty) {
                    Image(systemName: symbol).font(.system(size: 26)).foregroundStyle(.tint)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(16)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 17, weight: .bold))
                    Text(sub).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(14)
            }
            .frame(height: 132)
            .contentShape(.rect(cornerRadius: 20))
            .scaleEffect(hover ? 1.02 : 1)
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.appleSnappy) { hover = h } }
    }
}

/// 歌单: the account's playlists on each platform.
struct MacListsPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Text("歌单").font(.system(size: 30, weight: .bold))
                if model.playlists.isEmpty, model.qqPlaylists.isEmpty {
                    MacEmpty(text: "登录后，你的歌单会在这里", action: model.account == nil ? ("登录网易云音乐", { model.login = .netease }) : nil)
                }
                if !model.playlists.isEmpty { MacShelf(title: "网易云音乐") { MacPlaylistGrid(lists: model.playlists) } }
                if !model.qqPlaylists.isEmpty { MacShelf(title: "QQ 音乐") { MacPlaylistGrid(lists: model.qqPlaylists) } }
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
        }
        .scrollIndicators(.never)
    }
}

/// 我的: accounts and the few settings the Mac has so far.
struct MacMePage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("我的").font(.system(size: 30, weight: .bold))
                VStack(spacing: 0) {
                    account("网易云音乐", model.account) { model.login = .netease } out: { Task { await model.logout() } }
                    Divider().padding(.leading, 56)
                    account("QQ 音乐", model.qqAccount) { model.login = .qq } out: { Task { await model.logoutQq() } }
                }
                .background(.primary.opacity(0.05), in: .rect(cornerRadius: 16))
                MacBlock(title: "最近播放", sub: "播放历史", arts: [], symbol: "clock.fill") { model.open(.history) }.frame(maxWidth: 300)
                MacSettings()
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
        }
        .scrollIndicators(.never)
    }

    private func account(_ name: String, _ a: Account?, login: @escaping () -> Void, out: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            CoverImage(url: a?.avatarUrl ?? "", px: 80, radius: 16).frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(a?.nickname ?? name).font(.system(size: 14, weight: .semibold))
                Text(a == nil ? "未登录" : name).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            if a == nil { Button("登录", action: login) } else { Button("退出", action: out) }
        }
        .padding(12)
    }
}

/// A list of songs with a header (每日推荐 and the like).
struct MacSongsPage: View {
    @Environment(Player.self) private var player
    let title: String
    let songs: [Song]
    let pane: MacPane

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MacPaneHeader(title: title, pane: pane)
                HStack {
                    Button { player.play(songs, at: 0) } label: { Label("播放", systemImage: "play.fill") }.buttonStyle(.borderedProminent)
                    Button { player.play(songs.shuffled(), at: 0) } label: { Label("随机播放", systemImage: "shuffle") }
                }
                MacSongTable(songs: songs, compact: pane == .left)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .scrollIndicators(.never)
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

/// A playlist's songs.
struct MacPlaylistPage: View {
    @Environment(AppModel.self) private var model
    let playlist: Playlist
    var pane: MacPane = .right
    @State private var songs: [Song] = []
    @State private var loading = true

    var body: some View {
        Group {
            if loading {
                VStack { MacPaneHeader(title: playlist.title, pane: pane); Spacer(); CatLoader().frame(width: 90, height: 90); Spacer() }
                    .padding(20)
            } else if songs.isEmpty {
                VStack { MacPaneHeader(title: playlist.title, pane: pane); MacEmpty(text: "这个歌单里没有歌"); Spacer() }.padding(20)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        MacPaneHeader(title: "", pane: pane)
                        HStack(alignment: .bottom, spacing: 20) {
                            CoverImage(url: playlist.artworkUrl, px: 500, radius: 14).frame(width: pane == .left ? 110 : 170, height: pane == .left ? 110 : 170)
                            VStack(alignment: .leading, spacing: 10) {
                                Text(playlist.title).font(.system(size: pane == .left ? 20 : 28, weight: .bold)).lineLimit(2)
                                Text("\(songs.count) 首").foregroundStyle(.secondary)
                                HStack {
                                    Button { model.player.play(songs, at: 0) } label: { Label("播放", systemImage: "play.fill") }
                                        .buttonStyle(.borderedProminent)
                                    Button { model.player.play(songs.shuffled(), at: 0) } label: { Label("随机播放", systemImage: "shuffle") }
                                }
                            }
                        }
                        MacSongTable(songs: songs, compact: pane == .left)
                    }
                    .padding(.horizontal, 20).padding(.vertical, 12)
                }
                .scrollIndicators(.never)
            }
        }
        .task {
            loading = true
            songs = (try? await model.tracks(playlist.id)) ?? []
            loading = false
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
    @State private var hovered: String?
    @State private var chosen: Int?

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(songs.enumerated()), id: \.element.id) { i, s in
                let on = player.current?.id == s.id
                HStack(spacing: 12) {
                    ZStack {
                        if hovered == s.id {
                            Button { player.play(songs, at: i) } label: { Image(systemName: "play.fill") }.buttonStyle(.borderless)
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
                    if model.liked.contains(s.id) { Image(systemName: "heart.fill").font(.caption).foregroundStyle(.pink) }
                    Text(clock(s.durationMs)).font(.callout).monospacedDigit().foregroundStyle(.secondary).frame(width: 48, alignment: .trailing)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(chosen == i ? Color.primary.opacity(0.13) : hovered == s.id ? Color.primary.opacity(0.07) : .clear, in: .rect(cornerRadius: 8))
                .contentShape(.rect)
                .onHover { if $0 { hovered = s.id } else if hovered == s.id { hovered = nil } }
                .gesture(TapGesture(count: 2).onEnded { chosen = i; player.play(songs, at: i) }
                    .exclusively(before: TapGesture(count: 1).onEnded { chosen = i }))
                .contextMenu {
                    Button("播放") { player.play(songs, at: i) }
                    Button("下一首播放") { player.playNext(s) }
                    let who = ArtistData.main(s.artist)
                    if !who.isEmpty { Button("歌手：\(who)") { shell.open(.artist(who, nil)) } }
                    Divider()
                    Button(model.liked.contains(s.id) ? "取消喜欢" : "喜欢") { Task { await model.toggleLike(s) } }
                }
            }
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.return) { if let c = chosen, songs.indices.contains(c) { player.play(songs, at: c); return .handled }; return .ignored }
        .onKeyPress(.downArrow) { chosen = min(songs.count - 1, (chosen ?? -1) + 1); return .handled }
        .onKeyPress(.upArrow) { chosen = max(0, (chosen ?? 1) - 1); return .handled }
    }
}

/// 搜索: ⌘F lands in the field; Return searches.
struct MacSearchPage: View {
    @Environment(AppModel.self) private var model
    @Environment(MacShellState.self) private var shell
    @State private var text = ""
    @State private var results: [Song] = []
    @State private var busy = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("歌曲、歌手、专辑", text: $text).textFieldStyle(.plain).font(.title3)
                    .focused($focused)
                    .onSubmit { Task { await search() } }
                if busy { ProgressView().controlSize(.small) }
            }
            .padding(12)
            .glassEffect(.regular, in: .capsule)
            .padding(.horizontal, 24).padding(.vertical, 12)
            if results.isEmpty {
                Spacer()
                if !busy { MacEmpty(text: text.isEmpty ? "输入后按回车搜索" : "没有找到") }
                Spacer()
            } else {
                ScrollView { MacSongTable(songs: results).padding(.horizontal, 24).padding(.bottom, 24) }
            }
        }
        .onAppear { focused = true }
        .onChange(of: shell.searchFocus) { focused = true }
    }

    private func search() async {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        busy = true
        defer { busy = false }
        do { results = try await model.api.search(q) } catch { model.report(error) }
    }
}

/// 排行榜: the merged song charts, one chip per chart.
struct MacChartsPage: View {
    @Environment(AppModel.self) private var model
    var pane: MacPane = .right

    var body: some View {
        let c = model.charts
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                MacPaneHeader(title: "排行榜", pane: pane)
                Picker("榜单", selection: Binding(get: { c.song }, set: { c.song = $0 })) {
                    ForEach(Charts.songs) { Text($0.label).tag($0.id) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 560)
                if let rows = c.songs[c.song] {
                    MacSongTable(songs: rows.map(\.song), compact: pane == .left)
                } else {
                    CatLoader().frame(width: 80, height: 80).frame(maxWidth: .infinity).padding(.top, 60)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .scrollIndicators(.never)
        .task(id: c.song) { await c.loadSongs(model, c.song) }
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

/// QR sign-in in a sheet: scan with the phone app.
struct MacLoginSheet: View {
    let platform: Platform
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var qr: NSImage?
    @State private var text = "正在获取二维码…"
    @State private var expired = false
    @State private var round = 0

    var body: some View {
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
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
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
        case .bili:
            text = "哔哩哔哩登录稍后加入"
            expired = true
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
/// Settings in four groups — 外观, 歌词, 灵动岛, 播放 — drawn like the account card above them: one row
/// per choice, the name on the left and its control on the right.
struct MacSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @AppStorage("mac.island.fakeNotch") private var fakeNotch = false
    @AppStorage("mac.island.lyricSide") private var lyricSide = MacLyricSide.hidden
    @AppStorage("mac.island.screen") private var screen = 0

    var body: some View {
        @Bindable var model = model
        @Bindable var player = player
        VStack(alignment: .leading, spacing: 18) {
            group("外观") {
                row("深浅色") {
                    Picker("", selection: $model.theme) { ForEach(ThemeMode.allCases) { Text($0.label).tag($0) } }
                        .pickerStyle(.segmented).fixedSize()
                }
                Divider()
                row("主题") {
                    Picker("", selection: Binding(get: { model.background == .dynamic ? "dynamic" : "solid" },
                                                  set: { model.background = $0 == "dynamic" ? .dynamic : .sea })) {
                        Text("纯色").tag("solid")
                        Text("灵动").tag("dynamic")
                    }
                    .pickerStyle(.segmented).fixedSize()
                }
                if model.background.solidFamily {
                    Divider()
                    row("随副歌变色") {
                        Toggle("", isOn: Binding(get: { model.background == .sea }, set: { model.background = $0 ? .sea : .solid }))
                            .toggleStyle(.switch).controlSize(.small)
                    }
                    Divider()
                    // 纯色 and 随副歌变色 keep their own share of the theme's black or white; 随副歌变色 at most 40 %.
                    let sea = model.background == .sea
                    let share = sea ? model.seaMix : model.solidMix
                    row("混入黑/白", note: sea ? "变色时最多 40%，两种颜色都看得清" : nil) {
                        HStack(spacing: 10) {
                            if sea { Slider(value: $model.seaMix, in: 0.1...Tint.seaMixMost) } else { Slider(value: $model.solidMix, in: 0.1...0.9) }
                            Text("\(Int((share * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                        }
                        .frame(width: 220)
                    }
                }
            }
            group("歌词") {
                row("显示翻译") { Toggle("", isOn: $model.showTranslation).toggleStyle(.switch).controlSize(.small) }
            }
            group("灵动岛") {
                row("位置") {
                    Picker("", selection: $model.macIsland) { ForEach(MacIslandMode.allCases) { Text($0.label).tag($0) } }
                        .pickerStyle(.segmented).fixedSize()
                }
                Divider()
                row("刘海歌词块", note: "仅刘海屏（或模拟刘海）") {
                    Picker("", selection: Binding(get: { lyricSide }, set: { lyricSide = $0; MacIsland.shared.screenChanged() })) {
                        ForEach(MacLyricSide.allCases) { Text($0.label).tag($0) }
                    }
                    .fixedSize()
                }
                Divider()
                row("模拟刘海") {
                    Toggle("", isOn: Binding(get: { fakeNotch }, set: { fakeNotch = $0; MacIsland.shared.screenChanged() }))
                        .toggleStyle(.switch).controlSize(.small)
                }
                if NSScreen.screens.count > 1 {
                    Divider()
                    row("显示器") {
                        Picker("", selection: Binding(get: { screen }, set: { screen = $0; MacIsland.shared.screenChanged() })) {
                            Text("自动").tag(0)
                            ForEach(NSScreen.screens, id: \.self) { Text($0.localizedName).tag(MacIsland.displayID($0)) }
                        }
                        .fixedSize()
                    }
                }
            }
            group("播放") {
                row("音质") {
                    Picker("", selection: $player.quality) { ForEach(Quality.levels, id: \.key) { Text($0.label).tag($0.key) } }
                        .fixedSize()
                }
            }
        }
        .labelsHidden()
        .frame(maxWidth: 560, alignment: .leading)
        .animation(.easeInOut(duration: 0.2), value: model.background)
    }

    private func group<C: View>(_ title: String, @ViewBuilder _ rows: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).foregroundStyle(.secondary).padding(.leading, 4)
            VStack(spacing: 0) { rows() }
                .padding(.horizontal, 14)
                .background(.primary.opacity(0.05), in: .rect(cornerRadius: 16))
        }
    }

    private func row<C: View>(_ name: String, note: String? = nil, @ViewBuilder _ control: () -> C) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 12)
            control()
        }
        .padding(.vertical, 9)
        .frame(minHeight: 40)
    }
}
