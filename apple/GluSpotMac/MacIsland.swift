import AppKit
import SwiftUI

// The island, after the previous macOS GluSpot (branch `mac`: `local/island_stack_visual.py`,
// `local/macos_notch_geometry.py`, `local/taskbar_positioning.py`, README "macOS 适配进度"):
//
// - Three places: 自由 (free, dragged anywhere), 吸顶 (top: around the notch, or without one the whole
//   island hanging from the top edge, centred), 状态栏 (in the menu bar, no background).
// - Dragging: free → near the top becomes top; from top, pushing further up squashes it and past half
//   goes into the menu bar; pulling down from top frees it; from the menu bar, letting go in the upper
//   third of the screen gives top, lower gives free.
// - Black island; a click opens the expanded island (a click on its cover opens the player page).
// - One width for the whole song: the 60th percentile of its line widths, so lines never resize it.
// - Every drawn part has a non-zero alpha floor, so clicks land on it instead of passing through.

enum MacIslandMode: String, CaseIterable, Identifiable {
    case free, top, bar, off
    var id: String { rawValue }
    var label: String {
        switch self {
        case .free: "自由"
        case .top: "吸顶"
        case .bar: "状态栏"
        case .off: "关"
        }
    }
}

extension AppModel {
    /// On / off is the phone's 灵动岛 setting; the place is kept separately.
    var macIsland: MacIslandMode {
        get { island ? MacIslandMode(rawValue: UserDefaults.standard.string(forKey: "mac.island.place") ?? "") ?? .top : .off }
        set {
            island = newValue != .off
            if newValue != .off { UserDefaults.standard.set(newValue.rawValue, forKey: "mac.island.place") }
            MacIsland.shared.placeChanged()
        }
    }
}

/// What the screen offers: the notch, the menu bar and where the status icons begin.
struct MacMenuBarGeometry: Equatable {
    var screen: CGRect = .zero
    var notch: CGRect?
    var menuHeight: CGFloat = 24
    var iconsStart: CGFloat = .infinity
}

/// Old `VISUAL_SCALE`: the free island's measures are the Windows ones × 0.75.
private let u: CGFloat = 0.75

@MainActor @Observable
final class MacIslandState {
    static let shared = MacIslandState()
    var bar = MacMenuBarGeometry()
    var expanded = false
    /// 0…1 while pushing a top island up into the menu bar.
    var squash: CGFloat = 0
    var dragging = false
    /// The place being drawn (follows a drag before it is kept).
    var place = MacIslandMode.top
    /// The island and the expanded island in the panel's coordinates (top-left origin).
    var compact = CGRect.zero
    var open = CGRect.zero
    var notch = CGRect.zero
    var size = CGSize.zero
    /// The song's one lyric width.
    var lyricWidth: CGFloat = 200
}

// MARK: - controller

@MainActor
final class MacIsland {
    static let shared = MacIsland()

    private var model: AppModel?
    private var shell: MacShellState?
    private let state = MacIslandState.shared
    private var panel: MacIslandPanel?
    private var timer: Timer?
    private var lastScan = Date.distantPast
    private var outside: Any?
    /// The island's screen rectangle while dragged (Cocoa coordinates).
    private var dragRect: CGRect?
    private var grab = CGPoint.zero
    private var dragStart = CGPoint.zero
    private var widthKey = ""

    private var place: MacIslandMode { model?.macIsland ?? .off }

    /// Island, window and full screen are one player at three sizes: while the player page is on screen
    /// (window or full screen), there is no island.
    private var playerShown: Bool {
        guard let shell, shell.playerUp, let w = mainWindow else { return false }
        return w.isVisible && !w.isMiniaturized && w.occlusionState.contains(.visible)
    }

    private var mainWindow: NSWindow? { NSApp.windows.first { $0.canBecomeMain && !($0 is NSPanel) && $0.contentView != nil } }

    /// The player window shrinks into the island, then the island takes over.
    func shrinkWindow() {
        guard let w = mainWindow, model?.macIsland != .off else { return }
        if w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil); return }
        let home = w.frame
        let target = compactRect(place)
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = 0.38
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0, 0.2, 1)
            w.animator().setFrame(target, display: true)
            w.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                w.orderOut(nil)
                w.alphaValue = 1
                w.setFrame(home, display: false)
                self.layout()
            }
        })
    }

    func start(_ model: AppModel, _ shell: MacShellState) {
        guard self.model == nil else { return }
        self.model = model
        self.shell = shell
        let p = MacIslandPanel()
        let host = MacIslandHost(rootView: AnyView(MacIslandView(actions: .init(
            tap: { [weak self] in self?.tap() },
            cover: { [weak self] in self?.openPlayer() },
            drag: { [weak self] in self?.drag() },
            dropped: { [weak self] in self?.dropped() }))
            .environment(model).environment(model.player).environment(state)))
        host.sizingOptions = []
        p.contentView = host
        panel = p
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scan(force: true) }
        }
        // A click anywhere else folds the expanded island.
        outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.fold() }
        }
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        scan(force: true)
    }

    func placeChanged() { state.expanded = false; layout() }

    private func tick() {
        scan(force: false)
        measure()
        if !state.dragging { layout() }
    }

    // MARK: the screen

    private func scan(force: Bool) {
        guard force || Date().timeIntervalSince(lastScan) > 1 else { return }
        lastScan = Date()
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.auxiliaryTopLeftArea != nil }) ?? screens.first else { return }
        var b = MacMenuBarGeometry()
        b.screen = screen.frame
        let bar = screen.frame.maxY - screen.visibleFrame.maxY
        b.menuHeight = bar > 10 && bar < 60 ? bar : 24
        if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea, screen.safeAreaInsets.top > 0 {
            // A real notch: the gap between the two areas beside it, as tall as the safe area.
            let h = screen.safeAreaInsets.top
            b.notch = CGRect(x: l.maxX, y: screen.frame.maxY - h, width: r.minX - l.maxX, height: h)
            b.menuHeight = h
        } else if UserDefaults.standard.bool(forKey: "mac.island.fakeNotch") {
            // 模拟刘海: a 14-inch MacBook Pro's notch, for screens without one.
            let w: CGFloat = 185, h = max(32, b.menuHeight)
            b.notch = CGRect(x: screen.frame.midX - w / 2, y: screen.frame.maxY - h, width: w, height: h)
            b.menuHeight = h
        }
        let cgTop = (screens.first?.frame.maxY ?? screen.frame.maxY) - screen.frame.maxY
        b.iconsStart = Self.iconsStart(screen.frame, cgTop: cgTop, height: b.menuHeight)
        if b != state.bar { state.bar = b; layout() }
    }

    /// Left end of the status icons on this screen (status-level windows along the top; no permission).
    private static func iconsStart(_ frame: CGRect, cgTop: CGFloat, height: CGFloat) -> CGFloat {
        let level = Int(CGWindowLevelForKey(.statusWindow))
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return frame.maxX }
        var start = frame.maxX
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == level,
                  let d = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: d) else { continue }
            if abs(r.minY - cgTop) < 2, r.height <= height + 4, r.minX >= frame.minX, r.maxX <= frame.maxX + 1 { start = min(start, r.minX) }
        }
        return start
    }

    // MARK: one width per song

    private static let lyricFont = NSFont.systemFont(ofSize: 15, weight: .bold)

    private func measure() {
        guard let p = model?.player, let s = p.current else { return }
        let key = "\(s.id)#\(p.lyrics.lines.count)"
        guard key != widthKey else { return }
        widthKey = key
        func w(_ t: String) -> CGFloat { (t as NSString).size(withAttributes: [.font: Self.lyricFont]).width }
        let widths = p.lyrics.lines.map { w($0.text) }.filter { $0 > 0 }.sorted()
        // The 60th percentile fits a typical line; longer ones scroll.
        let song = widths.isEmpty ? 0 : widths[Int((Double(widths.count - 1) * 0.6).rounded())]
        let content = max(song, w(s.title) * 0.64)
        state.lyricWidth = min(457 - 64, max(322 - 64, content))
    }

    // MARK: layout

    /// The compact island's screen rectangle (Cocoa coordinates) for a place.
    private func compactRect(_ place: MacIslandMode) -> CGRect {
        let b = state.bar, s = b.screen
        let wide = 8 + 20 + 12 + state.lyricWidth + 12 + 22 + 8
        switch place {
        case .top:
            if let n = b.notch {
                let ear = n.height
                return CGRect(x: n.minX - ear, y: s.maxY - n.height, width: n.width + ear * 2, height: n.height)
            }
            let h: CGFloat = 36
            return CGRect(x: s.midX - wide / 2, y: s.maxY - h, width: wide, height: h)
        case .free:
            let h: CGFloat = 36
            let at = UserDefaults.standard.object(forKey: "mac.island.free") as? [Double]
            var x = at.map { CGFloat($0[0]) } ?? s.midX - wide / 2, top = at.map { CGFloat($0[1]) } ?? s.maxY - b.menuHeight - 80
            x = min(max(x, s.minX + 4), s.maxX - wide - 4)
            top = min(max(top, s.minY + h + 4), s.maxY - b.menuHeight - 4)
            return CGRect(x: x, y: top - h, width: wide, height: h)
        case .bar:
            let h = b.menuHeight, w = 6 + (h - 8) + 8 + min(state.lyricWidth, 300) + 6
            // Left, middle or right third: anchored at the cover end, the centre, or the far end.
            let f = CGFloat(UserDefaults.standard.object(forKey: "mac.island.barX") as? Double ?? 0.5)
            let at = s.minX + s.width * f
            var x = f < 1 / 3 ? at : f > 2 / 3 ? at - w : at - w / 2
            let hi = b.iconsStart - 8 - w
            x = min(max(x, s.minX + 8), hi)
            // Never over the notch: to the side the island is mostly on.
            if let n = b.notch, x < n.maxX, x + w > n.minX {
                x = x + w / 2 < n.midX ? n.minX - 6 - w : min(n.maxX + 6, hi)
            }
            return CGRect(x: x, y: s.maxY - h, width: w, height: h)
        case .off:
            return .zero
        }
    }

    /// The expanded island: grows down from the top (top / menu bar) or around the compact island (free).
    private func openRect(_ c: CGRect, _ place: MacIslandMode) -> CGRect {
        let s = state.bar.screen
        let w = min(705, max(352, (58 + 16 + 15 + 132 + 48) * u + max(state.lyricWidth * 0.82, 220))), h: CGFloat = 148
        var x = c.midX - w / 2
        x = min(max(x, s.minX + 6), s.maxX - w - 6)
        switch place {
        case .top:
            // With a notch the content sits under it.
            let extra = state.bar.notch?.height ?? 0
            return CGRect(x: x, y: s.maxY - h - extra, width: w, height: h + extra)
        case .bar: return CGRect(x: x, y: s.maxY - state.bar.menuHeight - 6 - h, width: w, height: h)
        default:
            let y = min(c.maxY, s.maxY - state.bar.menuHeight - 4) - h
            return CGRect(x: x, y: max(s.minY + 4, y), width: w, height: h)
        }
    }

    private func layout() {
        guard let model, let panel else { return }
        let place = self.place
        guard place != .off, model.player.current != nil, state.bar.screen.width > 0, !playerShown else {
            if panel.isVisible { panel.orderOut(nil) }
            state.expanded = false
            return
        }
        let shown: MacIslandMode = dragRect != nil ? .free : place
        let c = dragRect ?? compactRect(place)
        let o = openRect(c, place)
        // The panel holds both, so the change between them animates inside it; its empty parts pass clicks.
        let canvas = (state.dragging ? c : c.union(o)).insetBy(dx: -4, dy: -4)
        func local(_ r: CGRect) -> CGRect { CGRect(x: r.minX - canvas.minX, y: canvas.maxY - r.maxY, width: r.width, height: r.height) }
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            if state.place != shown { state.place = shown }
            state.compact = local(c)
            state.open = local(o)
            state.notch = shown == .top ? state.bar.notch.map(local) ?? .zero : .zero
            state.size = canvas.size
        }
        if panel.frame != canvas { panel.setFrame(canvas, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    // MARK: pointer

    private func tap() {
        withAnimation(.spring(duration: 0.45, bounce: 0.18)) { state.expanded.toggle() }
    }

    private func fold() {
        guard state.expanded, let panel, !panel.frame.contains(NSEvent.mouseLocation) else { return }
        withAnimation(.spring(duration: 0.4, bounce: 0.1)) { state.expanded = false }
    }

    /// The island grows into the player window.
    private func openPlayer() {
        guard let shell, let w = mainWindow else { return }
        let from = panel.map { _ in compactRect(place) } ?? .zero
        shell.playerUp = true
        state.expanded = false
        NSApp.activate()
        if w.isMiniaturized { w.deminiaturize(nil); return }
        guard !w.isVisible || !w.occlusionState.contains(.visible), from != .zero, !w.styleMask.contains(.fullScreen) else { w.makeKeyAndOrderFront(nil); return }
        let home = w.frame
        w.alphaValue = 0
        w.setFrame(from, display: false)
        w.makeKeyAndOrderFront(nil)
        panel?.orderOut(nil)
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.42
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            w.animator().setFrame(home, display: true)
            w.animator().alphaValue = 1
        }
    }

    private func drag() {
        let p = NSEvent.mouseLocation, b = state.bar
        if !state.dragging {
            state.dragging = true
            state.expanded = false
            let c = compactRect(place)
            grab = CGPoint(x: p.x - c.minX, y: c.maxY - p.y)
            dragStart = p
        }
        switch place {
        case .top where dragRect == nil:
            let dy = p.y - dragStart.y
            if dy > 0 {
                // Pushed up: squashed against the top edge.
                state.squash = min(1, dy / max(16, compactRect(.top).height))
                return
            }
            state.squash = 0
            guard dy < -24 else { return }
            free(at: p)
        case .bar where dragRect == nil:
            // Along the menu bar, or pulled down off it.
            if dragStart.y - p.y > b.menuHeight + 8 { free(at: p); return }
            UserDefaults.standard.set(Double((p.x - b.screen.minX) / max(1, b.screen.width)), forKey: "mac.island.barX")
            layout()
        default:
            free(at: p)
        }
    }

    /// Follow the pointer as a free island.
    private func free(at p: CGPoint) {
        let c = compactRect(.free)
        let w = c.width, h: CGFloat = 36
        dragRect = CGRect(x: p.x - min(grab.x, w - 10), y: p.y + min(grab.y, h - 6) - h, width: w, height: h)
        layout()
    }

    private func dropped() {
        guard state.dragging else { return }
        state.dragging = false
        let b = state.bar, p = NSEvent.mouseLocation
        var next = place
        if place == .top, dragRect == nil {
            // Squashed past half: into the menu bar.
            if state.squash > 0.5 { next = .bar; UserDefaults.standard.set(Double((p.x - b.screen.minX) / max(1, b.screen.width)), forKey: "mac.island.barX") }
        } else if let r = dragRect {
            if place == .bar, p.y > b.screen.maxY - b.screen.height / 3 { next = .top }
            else if place != .bar, r.maxY > b.screen.maxY - b.menuHeight - 24 { next = .top }
            else {
                next = .free
                UserDefaults.standard.set([Double(r.minX), Double(r.maxY)], forKey: "mac.island.free")
            }
        }
        dragRect = nil
        withAnimation(.spring(duration: 0.4, bounce: 0.2)) { state.squash = 0 }
        if next != place, let model { model.macIsland = next } else { layout() }
    }
}

/// A borderless panel above the menu bar that never takes focus.
final class MacIslandPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Takes the first click even though the app is not active.
final class MacIslandHost: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - views

/// Flat top, rounded lower corners (and small outward flares where it meets the top edge).
struct NotchShape: Shape {
    var bottom: CGFloat = 10
    var flare: CGFloat = 0
    var animatableData: CGFloat { get { bottom } set { bottom = newValue } }

    func path(in r: CGRect) -> Path {
        var p = Path()
        let f = min(flare, r.height / 2), b = max(0, min(bottom, r.height / 2, (r.width - 2 * f) / 2))
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + f, y: r.minY + f), control: CGPoint(x: r.minX + f, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + f, y: r.maxY - b))
        p.addQuadCurve(to: CGPoint(x: r.minX + f + b, y: r.maxY), control: CGPoint(x: r.minX + f, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - f - b, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - f, y: r.maxY - b), control: CGPoint(x: r.maxX - f, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - f, y: r.minY + f))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - f, y: r.minY))
        p.closeSubpath()
        return p
    }
}

struct MacIslandActions {
    let tap: () -> Void
    let cover: () -> Void
    let drag: () -> Void
    let dropped: () -> Void
}

struct MacIslandView: View {
    @Environment(Player.self) private var player
    @Environment(MacIslandState.self) private var state
    let actions: MacIslandActions

    var body: some View {
        let open = state.expanded
        let r = open ? state.open : squashed(state.compact)
        let flat = state.place != .free
        let radius = open ? 30 * u : r.height / 2
        ZStack(alignment: .topLeading) {
            Color.clear
            if state.place == .bar, !open {
                barStrip(r)
            } else {
                // The black body: one shape that grows between compact and expanded.
                Group {
                    if flat { NotchShape(bottom: radius, flare: state.notch == .zero ? 0 : 6).fill(.black) }
                    else { RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.black) }
                }
                .frame(width: r.width, height: r.height)
                .contentShape(.rect)
                .gesture(press)
                .offset(x: r.minX, y: r.minY)
                if open { expanded(r).transition(.opacity) }
                else { compact(r).transition(.opacity) }
            }
        }
        .frame(width: state.size.width, height: state.size.height, alignment: .topLeading)
        .environment(\.colorScheme, .dark)
    }

    private func squashed(_ r: CGRect) -> CGRect {
        guard state.squash > 0 else { return r }
        return CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * (1 - 0.5 * state.squash))
    }

    /// A click toggles the expanded island; a drag moves it between the places.
    private var press: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { v in if hypot(v.translation.width, v.translation.height) > 3 || state.dragging { actions.drag() } }
            .onEnded { v in
                if hypot(v.translation.width, v.translation.height) <= 3, !state.dragging { actions.tap() } else { actions.dropped() }
            }
    }

    private var pigment: Color {
        // The cover's colour, lifted to read as a small stroke on black (old `_sea_level_bar_color`).
        let c = NSColor(Color(player.tint ?? Rgb(r: 0.56, g: 0.56, b: 0.58))).usingColorSpace(.deviceRGB) ?? .gray
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return Color(hue: h, saturation: min(s, 0.75), brightness: max(0.82, b))
    }

    // MARK: compact

    @ViewBuilder private func compact(_ r: CGRect) -> some View {
        if state.notch != .zero {
            // Around a notch: the cover in the left ear, the bars in the right; nothing under the notch.
            let ear = state.notch.minX - r.minX, side = max(8, r.height - 12)
            cover(side, radius: 4).position(x: r.minX + ear / 2, y: r.midY).allowsHitTesting(false)
            MacIslandBars(color: pigment).frame(width: 16, height: 12)
                .position(x: state.notch.maxX + (r.maxX - state.notch.maxX) / 2, y: r.midY).allowsHitTesting(false)
        } else {
            let side = r.height - 16
            HStack(spacing: 12) {
                cover(side, radius: min(side / 4, r.height / 2 - 8))
                MacIslandLyric(width: max(0, r.width - side - 22 - 16 - 24), size: 15, centered: true, ink: .white)
                MacIslandBars(color: pigment).frame(width: 22, height: 18)
            }
            .padding(.horizontal, 8)
            .frame(width: r.width, height: r.height)
            .offset(x: r.minX, y: r.minY)
            .allowsHitTesting(false)
        }
    }

    /// In the menu bar: cover and the line, no background, ink following the system appearance.
    private func barStrip(_ r: CGRect) -> some View {
        let side = r.height - 8
        // The menu bar's text colour follows the wallpaper, not the app: read it off our status-bar window.
        let bar = NSApp.windows.first { String(describing: type(of: $0)).contains("StatusBar") }?.effectiveAppearance ?? NSApp.effectiveAppearance
        let dark = bar.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return HStack(spacing: 8) {
            cover(side, radius: 4)
            MacIslandLyric(width: max(0, r.width - side - 20), size: 13, centered: false, ink: dark ? .white : .black)
        }
        .padding(.horizontal, 6)
        .frame(width: r.width, height: r.height)
        // Invisible but hit: alpha 1/255 keeps the click on the strip.
        .background(Color.black.opacity(0.004))
        .contentShape(.rect)
        .gesture(press)
        .offset(x: r.minX, y: r.minY)
        .help("点按展开；拖动移动；向下拉离开菜单栏")
    }

    private func cover(_ side: CGFloat, radius: CGFloat) -> some View {
        CoverImage(url: player.current?.artworkUrl ?? "", px: 120, radius: radius).frame(width: side, height: side)
    }

    // MARK: expanded (old `_paint_music_expanded`, standard layout)

    private func expanded(_ r: CGRect) -> some View {
        let top = state.notch == .zero ? 0 : state.notch.height
        let s = player.current, side = 58 * u
        return VStack(alignment: .leading, spacing: 10 * u) {
            HStack(alignment: .top, spacing: 15 * u) {
                Button(action: actions.cover) {
                    cover(side, radius: 17 * u)
                }
                .buttonStyle(.plain)
                .help("打开播放页")
                VStack(alignment: .leading, spacing: 2) {
                    Text(s?.title ?? "").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.94)).lineLimit(1)
                    Text(s?.artist ?? "").font(.system(size: 10)).foregroundStyle(.white.opacity(0.53)).lineLimit(1)
                }
                .padding(.top, 2 * u)
                Spacer(minLength: 0)
                HStack(spacing: 18) {
                    Button { player.previous() } label: { Image(systemName: "backward.fill") }
                    Button { player.toggle() } label: { Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: 20)) }
                    Button { player.next() } label: { Image(systemName: "forward.fill") }
                }
                .font(.system(size: 15))
                .foregroundStyle(.white)
                .buttonStyle(.plain)
                .frame(width: 132 * u)
                .padding(.top, 12 * u)
            }
            MacIslandLyric(width: r.width - 16 * u - 22 * u, size: 17, centered: true, ink: .white)
                .frame(maxHeight: .infinity)
                .allowsHitTesting(false)
        }
        .padding(.leading, 16 * u)
        .padding(.trailing, 22 * u)
        .padding(.top, top + 14 * u)
        .padding(.bottom, 14 * u)
        .frame(width: r.width, height: r.height, alignment: .topLeading)
        .offset(x: r.minX, y: r.minY)
    }
}

/// Four columns in the cover's colour (old sea-level island bars). The shared player has no spectrum yet,
/// so they follow the sung words' timing: each word start lifts them, then they fall back.
private struct MacIslandBars: View {
    @Environment(Player.self) private var player
    let color: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !player.playing)) { _ in
            let levels = Self.levels(player)
            GeometryReader { g in
                let t = g.size.width / (4 + 3 * 0.45), gap = t * 0.45
                HStack(alignment: .center, spacing: gap) {
                    ForEach(0..<4, id: \.self) { i in
                        Capsule().fill(color).frame(width: t, height: t + (g.size.height - t) * levels[i])
                    }
                }
                .frame(width: g.size.width, height: g.size.height)
            }
        }
    }

    static func levels(_ p: Player) -> [CGFloat] {
        guard p.playing else { return [0, 0, 0, 0] }
        let pos = p.livePositionMs, lines = p.lyrics.lines
        let i = p.lyrics.index(at: pos)
        guard i >= 0, lines.indices.contains(i) else { return [0.15, 0.25, 0.2, 0.1] }
        let starts = lines[i].words.isEmpty ? [lines[i].startMs] : lines[i].words.map(\.startMs)
        return (0..<4).map { k in
            let lag = pos - k * 60
            let last = starts.last { $0 <= lag } ?? lines[i].startMs
            let since = CGFloat(max(0, lag - last))
            let shape: [CGFloat] = [0.75, 1, 0.85, 0.6]
            return min(1, max(0.12, shape[k] * exp(-since / 260)))
        }
    }
}

/// The sung line with the player page's reading; scrolls along when longer than the room, ends faded.
private struct MacIslandLyric: View {
    @Environment(Player.self) private var player
    let width: CGFloat
    let size: CGFloat
    let centered: Bool
    let ink: NSColor
    @State private var natural: CGFloat = 0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !player.playing)) { _ in
            let pos = player.livePositionMs, lines = player.lyrics.lines
            let i = player.lyrics.index(at: pos + Reading.leadMs)
            Group {
                if i >= 0, lines.indices.contains(i) {
                    let line = lines[i], p = player
                    let run = max(1, line.endMs - line.startMs), t = min(1, max(0, CGFloat(pos - line.startMs) / CGFloat(run)))
                    Unwrapped {
                        MacReadingLayer(units: Reading.units(line), ink: ink, size: size, weight: .bold, center: false, position: { p.livePositionMs })
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { natural = $0 }
                    .offset(x: natural > width ? -(natural - width) * min(1, max(0, t * 1.15 - 0.08)) : 0)
                    .id(i)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                } else {
                    Text(player.current?.title ?? "").font(.system(size: size, weight: .bold)).foregroundStyle(Color(nsColor: ink)).lineLimit(1).fixedSize()
                }
            }
            .frame(width: width, alignment: natural > width || !centered ? .leading : .center)
            .animation(.spring(duration: 0.35), value: i)
        }
        .frame(width: width)
        .clipped()
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: min(0.5, 10 / max(1, width))),
                                   .init(color: .black, location: max(0.5, 1 - 10 / max(1, width))), .init(color: .clear, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        }
    }
}

/// Lays its child out on one line however long it is.
private struct Unwrapped: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: 4000, height: nil)) ?? .zero
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: 4000, height: nil))
    }
}

// MARK: - menu-bar item

/// The menu-bar item: only the icon.
struct MacMenuBarLabel: View {
    var body: some View { Image(systemName: "music.note") }
}

struct MacMenuBarMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(\.openWindow) private var openWindow
    @AppStorage("mac.island.fakeNotch") private var fakeNotch = false

    var body: some View {
        @Bindable var model = model
        if let s = player.current {
            Text(s.title)
            Text(s.artist)
            Divider()
            Button("上一首") { player.previous() }
            Button(player.playing ? "暂停" : "播放") { player.toggle() }
            Button("下一首") { player.next() }
            Button(model.liked.contains(s.id) ? "取消喜欢" : "喜欢") { Task { await model.toggleLike(s) } }
            Divider()
        } else {
            Text("未在播放")
            Divider()
        }
        Picker("灵动岛", selection: $model.macIsland) {
            ForEach(MacIslandMode.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.inline)
        Toggle("模拟刘海", isOn: $fakeNotch)
        Divider()
        Button("打开 GluSpot") {
            NSApp.activate()
            if let w = NSApp.windows.first(where: { $0.canBecomeMain && !($0 is NSPanel) }) { w.makeKeyAndOrderFront(nil) } else { openWindow(id: "main") }
        }
        Button("退出 GluSpot") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
