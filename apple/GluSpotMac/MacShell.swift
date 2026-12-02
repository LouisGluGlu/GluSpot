import SwiftUI

/// The window: sidebar and page, the transport bar along the bottom, and the player page over both.
struct MacRootView: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(MacShellState.self) private var shell

    var body: some View {
        @Bindable var shell = shell
        @Bindable var model = model
        ZStack {
            NavigationSplitView {
                MacSidebar()
                    .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 300)
            } detail: {
                MacDetail()
                    .safeAreaInset(edge: .bottom, spacing: 0) { if player.current != nil { MacTransportBar() } }
            }
            if shell.playerUp, player.current != nil {
                MacPlayerPage()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(1)
            }
        }
        .sheet(isPresented: $model.loginOpen) { MacLoginSheet(platform: model.login ?? .netease) }
        .alert("出错了", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("好") { model.error = nil }
        } message: { Text(model.error ?? "") }
        .onChange(of: player.current == nil) { _, none in if none { shell.playerUp = false } }
    }
}

struct MacSidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(MacShellState.self) private var shell

    var body: some View {
        @Bindable var shell = shell
        List(selection: $shell.section) {
            Section {
                Label("推荐", systemImage: "house").tag(MacSection.home)
                Label("排行榜", systemImage: "chart.bar").tag(MacSection.charts)
                Label("搜索", systemImage: "magnifyingglass").tag(MacSection.search)
                Label("最近播放", systemImage: "clock").tag(MacSection.history)
            }
            if !model.playlists.isEmpty {
                Section("网易云歌单") {
                    ForEach(model.playlists) { p in
                        Label(p.title, systemImage: p.owned ? "music.note.list" : "star").lineLimit(1).tag(MacSection.playlist(p))
                    }
                }
            }
            if !model.qqPlaylists.isEmpty {
                Section("QQ 音乐歌单") {
                    ForEach(model.qqPlaylists) { p in Label(p.title, systemImage: "music.note.list").lineLimit(1).tag(MacSection.playlist(p)) }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) { MacAccountRow().padding(10) }
    }
}

/// Who is signed in, at the foot of the sidebar; signing in starts here.
struct MacAccountRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 8) {
            if let a = model.account {
                CoverImage(url: a.avatarUrl, px: 80, radius: 14).frame(width: 28, height: 28)
                Text(a.nickname).lineLimit(1)
                Spacer()
                Menu {
                    Button("退出网易云") { Task { await model.logout() } }
                    if model.qqAccount == nil { Button("登录 QQ 音乐") { model.login = .qq } } else { Button("退出 QQ 音乐") { Task { await model.logoutQq() } } }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            } else if model.ready {
                Button { model.login = .netease } label: { Label("登录网易云音乐", systemImage: "person.crop.circle") }
                    .buttonStyle(.borderless)
                Spacer()
            }
        }
        .font(.callout)
    }
}

struct MacDetail: View {
    @Environment(MacShellState.self) private var shell

    var body: some View {
        NavigationStack {
            switch shell.section ?? .home {
            case .home: MacHomePage()
            case .charts: MacChartsPage()
            case .search: MacSearchPage()
            case .history: MacHistoryPage()
            case .playlist(let p): MacPlaylistPage(playlist: p).id(p.id)
            }
        }
    }
}

/// The transport bar: the song (click opens the player page), controls in the middle, progress and repeat.
struct MacTransportBar: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(MacShellState.self) private var shell
    @State private var hover = false

    var body: some View {
        HStack(spacing: 14) {
            if let s = player.current {
                Button { withAnimation(.appleSheet) { shell.playerUp = true } } label: {
                    HStack(spacing: 10) {
                        CoverImage(url: s.artworkUrl, px: 120, radius: 6).frame(width: 44, height: 44)
                            .overlay { if hover { Image(systemName: "chevron.up").font(.headline).foregroundStyle(.white).shadow(radius: 3) } }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.title).font(.callout.weight(.semibold)).lineLimit(1)
                            Text(s.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .onHover { hover = $0 }
                .help("打开播放页（⇧⌘P）")
                .frame(width: 240, alignment: .leading)
            }
            Spacer(minLength: 8)
            MacTransportButtons(size: 15)
            Spacer(minLength: 8)
            MacProgress().frame(maxWidth: 320)
            Button { player.repeatMode = player.repeatMode == .all ? .one : .all } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
            }
            .buttonStyle(.borderless).help(player.repeatMode == .one ? "单曲循环" : "列表循环")
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

struct MacTransportButtons: View {
    @Environment(Player.self) private var player
    var size: CGFloat

    var body: some View {
        HStack(spacing: size * 1.4) {
            Button { player.previous() } label: { Image(systemName: "backward.fill") }.help("上一首（⌘←）")
            Button { player.toggle() } label: {
                Image(systemName: player.playing || (player.loading && player.willPlay) ? "pause.fill" : "play.fill")
                    .font(.system(size: size * 1.5)).frame(width: size * 2)
            }
            .help("播放 / 暂停（空格）")
            Button { player.next() } label: { Image(systemName: "forward.fill") }.help("下一首（⌘→）")
        }
        .font(.system(size: size))
        .buttonStyle(.borderless)
    }
}

/// Time, a scrubbable bar and the length; dragging only seeks when it lets go.
struct MacProgress: View {
    @Environment(Player.self) private var player
    var tint: Color? = nil
    @State private var dragging: Double?

    var body: some View {
        let total = max(1, Double(player.durationMs))
        let now = dragging ?? Double(player.positionMs)
        HStack(spacing: 8) {
            Text(clock(Int(now))).monospacedDigit()
            Slider(value: Binding(get: { now }, set: { dragging = $0 }), in: 0...total) { editing in
                if !editing, let d = dragging { player.seek(Int(d)); dragging = nil }
            }
            .controlSize(.small)
            .tint(tint)
            Text(clock(player.durationMs)).monospacedDigit()
        }
        .font(.caption2).foregroundStyle(.secondary)
    }
}

func clock(_ ms: Int) -> String {
    let s = max(0, ms / 1000)
    return String(format: "%d:%02d", s / 60, s % 60)
}

/// A cover from the network at a size; grey with a note until it comes.
struct CoverImage: View {
    let url: String
    var px = 300
    var radius: CGFloat = 8

    var body: some View {
        Color.secondary.opacity(0.15)
            .overlay {
                AsyncImage(url: Art.sized(url, px)) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: "music.note").foregroundStyle(.tertiary)
                }
            }
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
    }
}
