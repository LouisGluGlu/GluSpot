import SwiftUI

/// GluSpot for the Mac: the Android landscape app with desktop handling — a sidebar instead of tabs,
/// a transport bar along the bottom, menus and keyboard shortcuts, hover and right-click.
@main
struct GluSpotMacApp: App {
    @State private var model = AppModel()
    @State private var shell = MacShellState()

    var body: some Scene {
        WindowGroup("GluSpot", id: "main") {
            MacRootView()
                .environment(model)
                .environment(model.player)
                .environment(shell)
                .preferredColorScheme(model.theme.scheme)
                .frame(minWidth: 420, minHeight: 520)
                .task { MacIsland.shared.start(model, shell); await model.restore() }
        }
        .defaultSize(width: 1180, height: 760)
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        .commands { MacCommands(model: model, shell: shell) }

        MenuBarExtra {
            MacMenuBarMenu().environment(model).environment(model.player).environment(shell)
        } label: {
            MacMenuBarLabel()
        }
        .menuBarExtraStyle(.menu)

        Settings {
            MacSettings().frame(width: 920, height: 660).environment(model).environment(model.player)
        }
    }
}

/// What the window shows besides the model: the tab and what is opened in it, the player page and its layout.
@MainActor @Observable
final class MacShellState {
    var tab = MacTab.home
    /// What each tab has opened, oldest first; the last one is in the right pane.
    var paths: [MacTab: [Route]] = [:]
    var playerUp = false
    var layout = PlayerLayout.stored() { didSet { UserDefaults.standard.set(layout.rawValue, forKey: "mac.playerLayout") } }
    var searchFocus = 0
    /// 搜索's query, shared by the page's own field and the tab bar's.
    var searchText = ""
    /// The page has scrolled past its field: the field now lives in the tab bar, where you type on.
    var searchDocked = false
    /// One of the two fields has the keyboard, so docking or undocking carries it across.
    var searchEditing = false
    /// Return pressed in either field (the query is then remembered).
    var searchSubmit = 0

    var path: [Route] { paths[tab] ?? [] }

    func select(_ t: MacTab) {
        if t == tab, !path.isEmpty { paths[t] = []; return }
        tab = t
    }

    /// The pane under the pointer (`MacPanes`): opening from the left pane replaces the right one, opening
    /// from the right moves the right one to the left (Android two panes). Kept out of observation.
    @ObservationIgnored var pointer: MacPane?

    func open(_ r: Route) {
        playerUp = false
        guard path.last != r else { return }
        // What the left pane shows stays; the right pane becomes the new page.
        if pointer == .left, !path.isEmpty { paths[tab] = Array(path.dropLast()) + [r] }
        else { paths[tab, default: []].append(r) }
    }

    func back() { if !path.isEmpty { paths[tab]?.removeLast() } }

    /// 专辑块: a mode over the layouts, not one of them.
    var wall = false
    /// How 专辑块 was entered, so it comes in the matching way.
    var wallEntry = WallEntry.button

    /// Button one, Tab and a click on the cover. In 专辑块 it first returns to the layout under it.
    func cycleLayout(hasLyrics: Bool) {
        if wall { withAnimation(.appleSnappy) { wall = false }; return }
        let all = PlayerLayout.allCases.filter { hasLyrics || $0 != .lyrics }
        // Without lyrics 专辑外歌词 shows as the cover, so the step starts from there.
        let shown = !hasLyrics && layout == .lyrics ? PlayerLayout.cover : layout
        let i = all.firstIndex(of: shown) ?? -1
        withAnimation(.appleSnappy) { layout = all[(i + 1) % all.count] }
    }
}

extension Player {
    /// 专辑块 needs more than ten songs to tile, or 私人漫游 (desktop spec § Layouts).
    var wallAllowed: Bool { roaming || queue.count > 10 }
}

/// The player page's three layouts, in the order button one, Tab and the cover step through them.
enum PlayerLayout: String, CaseIterable, Identifiable {
    case cover, lyrics, queue
    var id: String { rawValue }
    var label: String {
        switch self {
        case .lyrics: "专辑外歌词"
        case .cover: "仅专辑封面"
        case .queue: "播放列表"
        }
    }
    var symbol: String {
        switch self {
        case .lyrics: "quote.bubble"
        case .cover: "photo"
        case .queue: "list.bullet"
        }
    }
    static func stored() -> PlayerLayout { PlayerLayout(rawValue: UserDefaults.standard.string(forKey: "mac.playerLayout") ?? "") ?? .lyrics }
}

/// The menu bar: playback and view commands with the usual Mac shortcuts.
struct MacCommands: Commands {
    let model: AppModel
    let shell: MacShellState

    var body: some Commands {
        CommandMenu("播放") {
            Button(model.player.playing ? "暂停" : "播放") { model.player.toggle() }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(model.player.current == nil)
            Button("下一首") { model.player.next() }
                .keyboardShortcut(.rightArrow, modifiers: .command)
            Button("上一首") { model.player.previous() }
                .keyboardShortcut(.leftArrow, modifiers: .command)
            Divider()
            Button("快进 10 秒") { model.player.seek(model.player.livePositionMs + 10_000) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            Button("快退 10 秒") { model.player.seek(max(0, model.player.livePositionMs - 10_000)) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Divider()
            Picker("循环", selection: Binding(get: { model.player.repeatMode }, set: { model.player.repeatMode = $0 })) {
                Text("列表循环").tag(RepeatMode.all)
                Text("单曲循环").tag(RepeatMode.one)
            }
            if let s = model.player.current {
                Button(model.liked.contains(s.id) ? "取消喜欢" : "喜欢") { Task { await model.toggleLike(s) } }
                    .keyboardShortcut("l", modifiers: [.command, .shift])
            }
        }
        CommandGroup(after: .sidebar) {
            Button(shell.playerUp ? "关闭播放页" : "打开播放页") { withAnimation(.appleSheet) { shell.playerUp.toggle() } }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(model.player.current == nil)
            Button("切换版式") { shell.cycleLayout(hasLyrics: !model.player.lyrics.lines.isEmpty) }
                .keyboardShortcut(.tab, modifiers: [])
                .disabled(!shell.playerUp)
            Divider()
            Button("搜索") { shell.playerUp = false; shell.tab = .search; shell.searchFocus += 1 }
                .keyboardShortcut("f", modifiers: .command)
            Divider()
            ForEach(MacTab.allCases, id: \.self) { t in
                Button(t.label) { shell.playerUp = false; shell.select(t) }
                    .keyboardShortcut(KeyEquivalent(Character("\(t.rawValue + 1)")), modifiers: .command)
            }
        }
    }
}
