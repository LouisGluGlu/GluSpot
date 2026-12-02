import CoreImage.CIFilterBuiltins
import SwiftUI

/// 推荐: daily songs, recommended playlists and the account's own, as a grid that follows the window width.
struct MacHomePage: View {
    @Environment(AppModel.self) private var model
    @Environment(MacShellState.self) private var shell

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if model.account == nil, model.ready {
                    MacEmpty(text: "登录网易云音乐后，这里会有每日推荐和你的歌单", action: ("登录网易云音乐", { model.login = .netease }))
                }
                if !model.daily.isEmpty {
                    MacShelf(title: "每日推荐") {
                        MacSongTable(songs: Array(model.daily.prefix(10)), compact: true)
                    }
                }
                if !model.recommended.isEmpty {
                    MacShelf(title: "推荐歌单") { MacPlaylistGrid(lists: model.recommended) }
                } else if model.recommendedLoading {
                    ProgressView().frame(maxWidth: .infinity)
                }
                if !model.playlists.isEmpty {
                    MacShelf(title: "我的歌单") { MacPlaylistGrid(lists: model.playlists) }
                }
            }
            .padding(24)
        }
        .navigationTitle("推荐")
        .refreshable { await model.refresh() }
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

/// Playlists as covers; click opens, double-click plays.
struct MacPlaylistGrid: View {
    @Environment(AppModel.self) private var model
    @Environment(MacShellState.self) private var shell
    let lists: [Playlist]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 210), spacing: 18)], alignment: .leading, spacing: 20) {
            ForEach(lists) { p in
                MacPlaylistTile(playlist: p)
                    .onTapGesture(count: 2) { play(p) }
                    .onTapGesture { shell.section = .playlist(p) }
                    .contextMenu {
                        Button("打开") { shell.section = .playlist(p) }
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
    @State private var songs: [Song] = []
    @State private var loading = true

    var body: some View {
        Group {
            if loading {
                CatLoader().frame(width: 90, height: 90).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if songs.isEmpty {
                MacEmpty(text: "这个歌单里没有歌")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(alignment: .bottom, spacing: 20) {
                            CoverImage(url: playlist.artworkUrl, px: 500, radius: 14).frame(width: 170, height: 170)
                            VStack(alignment: .leading, spacing: 10) {
                                Text(playlist.title).font(.largeTitle.weight(.bold)).lineLimit(2)
                                Text("\(songs.count) 首").foregroundStyle(.secondary)
                                HStack {
                                    Button { model.player.play(songs, at: 0) } label: { Label("播放", systemImage: "play.fill") }
                                        .buttonStyle(.borderedProminent)
                                    Button { model.player.play(songs.shuffled(), at: 0) } label: { Label("随机播放", systemImage: "shuffle") }
                                }
                            }
                        }
                        MacSongTable(songs: songs)
                    }
                    .padding(24)
                }
            }
        }
        .navigationTitle(playlist.title)
        .task {
            loading = true
            songs = (try? await model.tracks(playlist.id)) ?? []
            loading = false
        }
    }
}

/// Songs as rows: hover lights a row, double-click plays from it, right-click has the rest.
struct MacSongTable: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    let songs: [Song]
    var compact = false
    @State private var hovered: String?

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
                .background(hovered == s.id ? Color.primary.opacity(0.07) : .clear, in: .rect(cornerRadius: 8))
                .contentShape(.rect)
                .onHover { if $0 { hovered = s.id } else if hovered == s.id { hovered = nil } }
                .onTapGesture(count: 2) { player.play(songs, at: i) }
                .contextMenu {
                    Button("播放") { player.play(songs, at: i) }
                    Button("下一首播放") { player.playNext(s) }
                    Divider()
                    Button(model.liked.contains(s.id) ? "取消喜欢" : "喜欢") { Task { await model.toggleLike(s) } }
                }
            }
        }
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
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
            .padding(24)
            if results.isEmpty {
                Spacer()
                if !busy { MacEmpty(text: text.isEmpty ? "输入后按回车搜索" : "没有找到") }
                Spacer()
            } else {
                ScrollView { MacSongTable(songs: results).padding(.horizontal, 24).padding(.bottom, 24) }
            }
        }
        .navigationTitle("搜索")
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

    var body: some View {
        let c = model.charts
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("榜单", selection: Binding(get: { c.song }, set: { c.song = $0 })) {
                    ForEach(Charts.songs) { Text($0.label).tag($0.id) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 560)
                if let rows = c.songs[c.song] {
                    MacSongTable(songs: rows.map(\.song))
                } else {
                    CatLoader().frame(width: 80, height: 80).frame(maxWidth: .infinity).padding(.top, 60)
                }
            }
            .padding(24)
        }
        .navigationTitle("排行榜")
        .task(id: c.song) { await c.loadSongs(model, c.song) }
    }
}

/// 最近播放, newest first.
struct MacHistoryPage: View {
    @Environment(Player.self) private var player

    var body: some View {
        let songs = player.history.entries.map(\.song)
        Group {
            if songs.isEmpty { MacEmpty(text: "播放过的歌曲将显示在这里") } else {
                ScrollView { MacSongTable(songs: Array(songs.prefix(300))).padding(24) }
            }
        }
        .navigationTitle("最近播放")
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
struct MacSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player

    var body: some View {
        @Bindable var model = model
        @Bindable var player = player
        Form {
            Picker("深浅色", selection: $model.theme) { ForEach(ThemeMode.allCases) { Text($0.label).tag($0) } }
            Picker("主题", selection: Binding(get: { model.background == .dynamic ? "dynamic" : "solid" },
                                            set: { model.background = $0 == "dynamic" ? .dynamic : .sea })) {
                Text("纯色").tag("solid")
                Text("灵动").tag("dynamic")
            }
            if model.background.solidFamily {
                Toggle("随副歌变色", isOn: Binding(get: { model.background == .sea }, set: { model.background = $0 ? .sea : .solid }))
            }
            Toggle("显示翻译", isOn: $model.showTranslation)
            Picker("音质", selection: $player.quality) { ForEach(Quality.levels, id: \.key) { Text($0.label).tag($0.key) } }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .padding()
    }
}
