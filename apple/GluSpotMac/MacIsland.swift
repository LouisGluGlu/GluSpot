import AppKit
import SwiftUI

// The island, after the previous macOS GluSpot (branch `mac`: `local/island_stack_visual.py`,
// `local/macos_notch_geometry.py`, `local/taskbar_positioning.py`, README "macOS 适配进度"):
//
// - Three places: 自由 (free, dragged anywhere), 吸顶 (top: around the notch, or without one the whole
//   island hanging from the top edge, centred), 状态栏 (in the menu bar, no background).
// - Dragging: the place is where the pointer is — in the menu bar band 状态栏, just under it 吸顶, lower
//   自由 — shown live while dragging and kept on release. From top, pushing up squashes it, and past half
//   it goes into the menu bar; along the menu bar a 状态栏 island slides.
// - A click opens the expanded island or folds it; a click on its cover turns it into the window.
//   Island and window are one player: never both on screen.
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
    var lyricWidth: CGFloat = 258
    var titleWidth: CGFloat = 120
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
    /// The window comes back from SwiftUI when it was closed (set by the menu-bar item).
    var openMain: (() -> Void)?
    /// The island's screen rectangle while dragged (Cocoa coordinates).
    private var dragRect: CGRect?
    private var grab = CGPoint.zero
    private var dragStart = CGPoint.zero
    private var widthKey = ""
    /// Screen rects last drawn, so a change of place can spring from them.
    private var drawn: (c: CGRect, o: CGRect, canvas: CGRect)?
    private var morphUntil = Date.distantPast
    private var morphCanvas = CGRect.null
    /// The drag has left the island's place; from then on `preview` is the place under the pointer.
    private var left = false
    private var preview = MacIslandMode.free
    private var outsideSince: Date?

    /// Old island motion: response 0.34, damping 0.76 for every size and place change.
    static let spring = Animation.spring(response: 0.34, dampingFraction: 0.76)

    private var place: MacIslandMode { model?.macIsland ?? .off }

    /// Island, window and full screen are one player at three sizes: while the window is open (any page,
    /// covered or not), there is no island.
    private var windowShown: Bool {
        guard let w = mainWindow else { return false }
        return w.isVisible && !w.isMiniaturized
    }

    private var mainWindow: NSWindow? { NSApp.windows.first { $0.canBecomeMain && !($0 is NSPanel) && $0.contentView != nil } }

    /// The player window shrinks into the island, then the island takes over.
    func shrinkWindow() {
        guard let w = mainWindow, model?.macIsland != .off, model?.player.current != nil else { return }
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
        p.onDrag = { [weak self] ended in if ended { self?.dropped() } else { self?.drag() } }
        let host = MacIslandHost(rootView: AnyView(MacIslandView(actions: .init(
            tap: { [weak self] in self?.tap() },
            cover: { [weak self] in self?.openPlayer() }))
            .environment(model).environment(model.player).environment(state)))
        host.sizingOptions = []
        p.contentView = host
        panel = p
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scan(force: true) }
        }
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        scan(force: true)
    }

    func placeChanged() { state.expanded = false; layout(morph: true) }

    private func tick() {
        scan(force: false)
        measure()
        if !state.dragging { layout() }
        watchPointer()
    }

    /// Old rule: the pointer away from the expanded island for half a second folds it. Read from the pointer
    /// itself, not hover events, which also fire when the island's content changes under a still pointer.
    private func watchPointer() {
        guard state.expanded, !state.dragging, let d = drawn else { outsideSince = nil; return }
        let m = NSEvent.mouseLocation
        if d.o.insetBy(dx: -8, dy: -8).contains(m) || d.c.insetBy(dx: -4, dy: -4).contains(m) { outsideSince = nil; return }
        guard let since = outsideSince else { outsideSince = Date(); return }
        if Date().timeIntervalSince(since) >= 0.5 {
            outsideSince = nil
            withAnimation(Self.spring) { state.expanded = false }
        }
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

    private static let lyricFont = NSFont.systemFont(ofSize: 14, weight: .bold)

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
        let lw = min(457.5 - 64.5, max(322.5 - 64.5, content))
        if state.lyricWidth != lw { state.lyricWidth = lw }
        let title = (s.title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .bold)]).width
        let artist = (s.artist as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 10)]).width
        state.titleWidth = max(title, artist * 0.88)
    }

    // MARK: layout

    /// The compact island's screen rectangle (Cocoa coordinates) for a place.
    private func compactRect(_ place: MacIslandMode) -> CGRect {
        let b = state.bar, s = b.screen
        // Old compact width: lead (9 + 45 + 32) × 0.75 plus the song's lyric width, 322.5…457.5.
        let wide = 64.5 + state.lyricWidth
        switch place {
        case .top:
            if let n = b.notch {
                let ear = n.height
                return CGRect(x: n.minX - ear, y: s.maxY - n.height, width: n.width + ear * 2, height: n.height)
            }
            // No notch: the whole island hangs from the top edge, as tall as the menu bar.
            let h = b.menuHeight
            return CGRect(x: s.midX - wide / 2, y: s.maxY - h, width: wide, height: h)
        case .free:
            let h: CGFloat = 36
            let at = UserDefaults.standard.object(forKey: "mac.island.free") as? [Double]
            var x = at.map { CGFloat($0[0]) } ?? s.midX - wide / 2, top = at.map { CGFloat($0[1]) } ?? s.maxY - b.menuHeight - 80
            x = min(max(x, s.minX + 4), s.maxX - wide - 4)
            top = min(max(top, s.minY + h + 4), s.maxY - b.menuHeight - 4)
            return CGRect(x: x, y: top - h, width: wide, height: h)
        case .bar:
            // Left, middle or right third: anchored at the cover end, the centre, or the far end.
            let f = CGFloat(UserDefaults.standard.object(forKey: "mac.island.barX") as? Double ?? 0.5)
            let w = barWidth, at = s.minX + s.width * f
            return barRect(x: f < 1 / 3 ? at : f > 2 / 3 ? at - w : at - w / 2)
        case .off:
            return .zero
        }
    }

    private var barWidth: CGFloat { let h = state.bar.menuHeight; return 6 + (h - 8) + 8 + min(state.lyricWidth, 300) + 6 }

    /// The menu-bar island starting at x, kept left of the status icons and off the notch.
    private func barRect(x: CGFloat) -> CGRect {
        let b = state.bar, s = b.screen, h = b.menuHeight, w = barWidth
        let hi = b.iconsStart - 8 - w
        var x = min(max(x, s.minX + 8), hi)
        // Never over the notch: to the side the island is mostly on.
        if let n = b.notch, x < n.maxX, x + w > n.minX {
            x = x + w / 2 < n.midX ? n.minX - 6 - w : min(n.maxX + 6, hi)
        }
        return CGRect(x: x, y: s.maxY - h, width: w, height: h)
    }

    /// Keeps a menu-bar island where it is drawn, by the thirds rule its width grows from.
    private func storeBar(_ r: CGRect) {
        let s = state.bar.screen, f = (r.midX - s.minX) / max(1, s.width)
        let keep = f < 1 / 3 ? (r.minX - s.minX) / s.width : f > 2 / 3 ? (r.maxX - s.minX) / s.width : f
        UserDefaults.standard.set(Double(keep), forKey: "mac.island.barX")
    }

    /// The expanded island: grows down from the top (top / menu bar) or around the compact island (free).
    private func openRect(_ c: CGRect, _ place: MacIslandMode) -> CGRect {
        let s = state.bar.screen
        let w = min(705, max(352.5, (58 + 16 + 15 + 132 + 48) * u + max(state.titleWidth, state.lyricWidth * 0.82))), h: CGFloat = 132
        var x = c.midX - w / 2
        x = min(max(x, s.minX + 6), s.maxX - w - 6)
        switch place {
        case .top:
            // With a notch the content sits under it.
            let extra = state.bar.notch?.height ?? 0
            return CGRect(x: x, y: s.maxY - h - extra, width: w, height: h + extra)
        case .bar: return CGRect(x: x, y: s.maxY - state.bar.menuHeight - 3 - h, width: w, height: h)
        default:
            let y = min(c.maxY, s.maxY - state.bar.menuHeight - 4) - h
            return CGRect(x: x, y: max(s.minY + 4, y), width: w, height: h)
        }
    }

    private func layout(morph: Bool = false) {
        guard let model, let panel else { return }
        let place = self.place
        guard place != .off, model.player.current != nil, state.bar.screen.width > 0, !windowShown else {
            if panel.isVisible { panel.orderOut(nil) }
            state.expanded = false
            drawn = nil
            return
        }
        let shown: MacIslandMode = dragRect != nil ? preview : place
        let c = dragRect ?? compactRect(place)
        let o = openRect(c, shown)
        // The panel holds both, so the change between them animates inside it; its empty parts pass clicks.
        // While dragged it covers the screen, so the island can spring after the pointer in one space.
        var canvas = state.dragging ? state.bar.screen : c.union(o).insetBy(dx: -14, dy: -14)
        let anim: Animation? = morph ? Self.spring : state.dragging ? .interactiveSpring(response: 0.16, dampingFraction: 0.86) : nil
        let from = anim != nil && panel.isVisible ? drawn : nil
        if morph, let from {
            morphCanvas = from.canvas.union(canvas)
            morphUntil = Date().addingTimeInterval(0.7)
        }
        if !state.dragging, Date() < morphUntil { canvas = morphCanvas.union(canvas) }
        func local(_ r: CGRect) -> CGRect { CGRect(x: r.minX - canvas.minX, y: canvas.maxY - r.maxY, width: r.width, height: r.height) }
        var t = Transaction()
        t.disablesAnimations = true
        if let from, from.canvas != canvas {
            // Same picture in the new panel first, then the spring.
            withTransaction(t) {
                state.size = canvas.size
                state.compact = local(from.c)
                state.open = local(from.o)
                if state.notch != .zero, let n = state.bar.notch { state.notch = local(n) }
            }
        }
        if panel.frame != canvas { panel.setFrame(canvas, display: true) }
        // Only real changes: a rewrite every tick would cut a running spring short.
        let n = shown == .top ? state.bar.notch.map(local) ?? .zero : .zero
        let apply = {
            if self.state.place != shown { self.state.place = shown }
            if self.state.compact != local(c) { self.state.compact = local(c) }
            if self.state.open != local(o) { self.state.open = local(o) }
            if self.state.notch != n { self.state.notch = n }
            if self.state.size != canvas.size { self.state.size = canvas.size }
        }
        if let anim, from != nil { withAnimation(anim, apply) } else { withTransaction(t, apply) }
        drawn = (c, o, canvas)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    // MARK: pointer

    private func tap() {
        outsideSince = nil
        withAnimation(Self.spring) { state.expanded.toggle() }
    }

    /// The island grows into the window (the player page); the island leaves the screen.
    private func openPlayer() {
        guard let shell else { return }
        let from = drawn?.c ?? .zero
        shell.playerUp = true
        state.expanded = false
        NSApp.activate()
        guard let w = mainWindow else { panel?.orderOut(nil); openMain?(); return }
        if w.isMiniaturized { w.deminiaturize(nil); return }
        guard !w.isVisible, from != .zero, !w.styleMask.contains(.fullScreen) else { w.makeKeyAndOrderFront(nil); return }
        let home = w.frame
        w.alphaValue = 0
        w.setFrame(from, display: false)
        w.makeKeyAndOrderFront(nil)
        panel?.orderOut(nil)
        drawn = nil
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
            outsideSince = nil
            withAnimation(Self.spring) { state.expanded = false }
            let c = compactRect(place)
            grab = CGPoint(x: p.x - c.minX, y: c.maxY - p.y)
            dragStart = p
            left = false
            preview = place
        }
        let band = b.screen.maxY - b.menuHeight
        if !left {
            switch place {
            case .top:
                let dy = p.y - dragStart.y
                if dy > 0 {
                    // Pushed up: squashed against the top edge; past half it goes into the menu bar.
                    state.squash = min(1, dy / max(16, compactRect(.top).height))
                    return
                }
                state.squash = 0
                guard p.y < band - 6 else { return }
            case .bar:
                if p.y >= band - 6 {
                    // Along the menu bar.
                    storeBar(barRect(x: p.x - grab.x))
                    layout()
                    return
                }
            default: break
            }
            left = true
        }
        follow(p)
    }

    /// Where a dragged island lands: the menu bar band, just under it, or anywhere lower.
    private func zone(_ p: CGPoint) -> MacIslandMode {
        let b = state.bar, band = b.screen.maxY - b.menuHeight
        if p.y >= band { return .bar }
        if p.y >= band - 70 { return .top }
        return .free
    }

    /// Draws the island as it would land under the pointer; springs when that place changes.
    private func follow(_ p: CGPoint) {
        let z = zone(p), s = state.bar.screen
        let changed = dragRect == nil || z != preview
        preview = z
        switch z {
        case .bar:
            dragRect = barRect(x: p.x - min(grab.x, barWidth - 10))
        case .top:
            // Attached at the top; without a notch it still follows the pointer sideways.
            let t = compactRect(.top)
            dragRect = state.bar.notch != nil ? t : t.offsetBy(dx: min(max(p.x - min(grab.x, t.width - 10), s.minX + 4), s.maxX - t.width - 4) - t.minX, dy: 0)
        default:
            let w = compactRect(.free).width, h: CGFloat = 36
            dragRect = CGRect(x: p.x - min(grab.x, w - 10), y: p.y + min(grab.y, h - 6) - h, width: w, height: h)
        }
        layout(morph: changed)
    }

    private func dropped() {
        guard state.dragging else { return }
        state.dragging = false
        var next = place
        if !left {
            if place == .top, state.squash > 0.5 { next = .bar; storeBar(barRect(x: dragStart.x - barWidth / 2)) }
        } else if let r = dragRect {
            next = preview
            if next == .bar { storeBar(r) }
            if next == .free { UserDefaults.standard.set([Double(r.minX), Double(r.maxY)], forKey: "mac.island.free") }
        }
        dragRect = nil
        left = false
        withAnimation(Self.spring) { state.squash = 0 }
        if next != place, let model { model.macIsland = next } else { layout(morph: true) }
    }
}

/// A borderless panel above the menu bar that never takes focus.
final class MacIslandPanel: NSPanel {
    /// Drags are taken here, under SwiftUI, so they live on while the island changes shape, place and panel
    /// size; `true` is the release.
    var onDrag: ((Bool) -> Void)?
    private var down: CGPoint?
    private var dragging = false

    override func sendEvent(_ e: NSEvent) {
        switch e.type {
        case .leftMouseDown:
            down = NSEvent.mouseLocation
            dragging = false
        case .leftMouseDragged:
            guard let d = down else { break }
            let p = NSEvent.mouseLocation
            if !dragging, hypot(p.x - d.x, p.y - d.y) > 5 {
                dragging = true
                // The press is a drag now: release it far away so no button or tap fires.
                if let up = NSEvent.mouseEvent(with: .leftMouseUp, location: CGPoint(x: -10_000, y: -10_000), modifierFlags: [],
                                               timestamp: e.timestamp, windowNumber: windowNumber, context: nil,
                                               eventNumber: 0, clickCount: 1, pressure: 0) { super.sendEvent(up) }
            }
            if dragging { onDrag?(false); return }
        case .leftMouseUp:
            down = nil
            if dragging { dragging = false; onDrag?(true); return }
        default: break
        }
        super.sendEvent(e)
    }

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

/// The island's outline: top corners `top` (0 hangs from the screen edge, with small outward flares where a
/// notch meets it), lower corners `bottom`. One shape for every place, so changes between them spring.
struct IslandShape: Shape {
    var top: CGFloat
    var bottom: CGFloat
    var flare: CGFloat = 0
    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { .init(.init(top, bottom), flare) }
        set { top = newValue.first.first; bottom = newValue.first.second; flare = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        var p = Path()
        let f = min(flare, r.height / 2), w = r.width - 2 * f
        let b = max(0, min(bottom, r.height / 2, w / 2)), t = f > 0 ? 0 : max(0, min(top, r.height / 2, w / 2))
        if f > 0 {
            p.move(to: CGPoint(x: r.minX, y: r.minY))
            p.addQuadCurve(to: CGPoint(x: r.minX + f, y: r.minY + f), control: CGPoint(x: r.minX + f, y: r.minY))
        } else {
            p.move(to: CGPoint(x: r.minX, y: r.minY + t))
        }
        p.addLine(to: CGPoint(x: r.minX + f, y: r.maxY - b))
        p.addQuadCurve(to: CGPoint(x: r.minX + f + b, y: r.maxY), control: CGPoint(x: r.minX + f, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - f - b, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - f, y: r.maxY - b), control: CGPoint(x: r.maxX - f, y: r.maxY))
        if f > 0 {
            p.addLine(to: CGPoint(x: r.maxX - f, y: r.minY + f))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - f, y: r.minY))
        } else {
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY + t))
            p.addQuadCurve(to: CGPoint(x: r.maxX - t, y: r.minY), control: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.minX + t, y: r.minY))
            p.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY + t), control: CGPoint(x: r.minX, y: r.minY))
        }
        p.closeSubpath()
        return p
    }
}

struct MacIslandActions {
    let tap: () -> Void
    let cover: () -> Void
}

struct MacIslandView: View {
    @Environment(Player.self) private var player
    @Environment(MacIslandState.self) private var state
    @Environment(\.colorScheme) private var scheme
    let actions: MacIslandActions

    /// Old "solid album" face: the cover's most occupied colour, chroma-restrained; black around a notch,
    /// the system surface without a cover.
    private var album: Rgb? {
        guard state.notch == .zero, let top = player.pool.max(by: { $0.share < $1.share }) else { return nil }
        return SolidAlbum.field(top.color)
    }
    private var face: Color {
        if let a = album { return Color(red: a.r, green: a.g, blue: a.b) }
        return scheme == .dark || state.notch != .zero ? .black : Color(white: 0.957)
    }
    private var dark: Bool {
        if let a = album { return SeaColors.contrast(Rgb(r: 1, g: 1, b: 1), a) > SeaColors.contrast(Rgb(r: 0, g: 0, b: 0), a) }
        return scheme == .dark || state.notch != .zero
    }
    private var ink: NSColor { dark ? .white : NSColor(white: 0, alpha: 0.96) }
    /// The menu bar's text colour follows the wallpaper, not the app: read it off our status-bar window.
    private var barInk: NSColor {
        let bar = NSApp.windows.first { String(describing: type(of: $0)).contains("StatusBar") }?.effectiveAppearance ?? NSApp.effectiveAppearance
        return bar.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .white : .black
    }

    var body: some View {
        let open = state.expanded
        let r = open ? state.open : squashed(state.compact)
        ZStack(alignment: .topLeading) {
            Color.clear
            island(r, open: open)
                .frame(width: r.width, height: r.height)
                .offset(x: r.minX, y: r.minY)
            Group {
                if open { expanded(r).transition(.opacity) } else { compact(r).transition(.opacity) }
            }
            if open, state.place == .bar {
                // The menu-bar spot still answers while the card is open: a click there folds it.
                Color.black.opacity(0.004)
                    .frame(width: state.compact.width, height: state.compact.height)
                    .contentShape(.rect)
                    .onTapGesture(perform: actions.tap)
                    .offset(x: state.compact.minX, y: state.compact.minY)
            }
        }
        .frame(width: state.size.width, height: state.size.height, alignment: .topLeading)
        .animation(.easeInOut(duration: 0.6), value: album)
    }

    private func shape(open: Bool, height: CGFloat) -> IslandShape {
        switch state.place {
        case .top:
            IslandShape(top: 0, bottom: open ? 30 * u : state.notch != .zero ? 10 : 12, flare: state.notch == .zero ? 0 : 6)
        case .bar:
            IslandShape(top: open ? 30 * u : 6, bottom: open ? 30 * u : 6)
        default:
            IslandShape(top: open ? 30 * u : height / 2, bottom: open ? 30 * u : height / 2)
        }
    }

    /// The face, solid in the middle and fading out to Liquid Glass toward the rim (at the top edge it stays
    /// solid, so a top island fades to the sides and down). In the menu bar the folded island has no face.
    private func island(_ r: CGRect, open: Bool) -> some View {
        let s = shape(open: open, height: r.height)
        let bare = state.place == .bar && !open
        let fade: CGFloat = open ? 14 : 7
        let atTop = state.place == .top
        return ZStack {
            s.fill(.clear).glassEffect(.regular, in: s)
            s.fill(face)
                .mask {
                    s.fill(.black)
                        .padding(EdgeInsets(top: atTop ? -fade * 2 : fade * 0.6, leading: fade * 0.6, bottom: fade * 0.6, trailing: fade * 0.6))
                        .blur(radius: fade * 0.55)
                }
            MacIslandTrackLight(origin: coverCentre(r, open: open), tint: pigment)
                .clipShape(s)
                .allowsHitTesting(false)
        }
        .opacity(bare ? 0 : 1)
        .background(bare ? Color.black.opacity(0.004) : .clear)
        .shadow(color: .black.opacity(atTop || bare ? 0 : 0.16), radius: 10, y: 3)
        .contentShape(s)
        .onTapGesture(perform: actions.tap)
    }

    private func squashed(_ r: CGRect) -> CGRect {
        guard state.squash > 0 else { return r }
        return CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * (1 - 0.5 * state.squash))
    }

    private var pigment: Color {
        let c = NSColor(Color(player.tint ?? Rgb(r: 0.56, g: 0.56, b: 0.58))).usingColorSpace(.deviceRGB) ?? .gray
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return Color(hue: h, saturation: min(s, 0.75), brightness: max(0.82, b))
    }

    /// Where the cover sits inside the island, for the song-change light.
    private func coverCentre(_ r: CGRect, open: Bool) -> CGPoint {
        if open { return CGPoint(x: 12 + 15, y: (state.notch == .zero ? 0 : state.notch.height) + 11 + 15) }
        if state.notch != .zero { return CGPoint(x: (state.notch.minX - r.minX) / 2, y: r.height / 2) }
        let inset: CGFloat = state.place == .free ? 6 : 4
        return CGPoint(x: inset + (r.height - inset * 2) / 2, y: r.height / 2)
    }

    /// The cover turns the island into the window (old `music:open_surface`); it flips on a song change.
    private func coverButton(_ side: CGFloat, radius: CGFloat) -> some View {
        Button(action: actions.cover) {
            MacIslandFlipCover(url: player.current?.artworkUrl ?? "", side: side, radius: radius)
        }
        .buttonStyle(MacIslandPress())
        .help("变为窗口")
    }

    // MARK: compact

    @ViewBuilder private func compact(_ r: CGRect) -> some View {
        if state.place == .bar {
            // In the menu bar: cover and the line, no background, ink following the menu bar.
            let side = r.height - 8
            HStack(spacing: 8) {
                coverButton(side, radius: 4)
                MacIslandLyric(width: max(0, r.width - side - 20), size: 13, centered: false, ink: barInk)
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, 6)
            .frame(width: r.width, height: r.height, alignment: .leading)
            .offset(x: r.minX, y: r.minY)
        } else if state.notch != .zero {
            // Around a notch: the cover in the left ear, the bars in the right; nothing under the notch.
            let ear = state.notch.minX - r.minX, side = max(8, r.height - 12)
            coverButton(side, radius: 4).position(x: r.minX + ear / 2, y: r.midY)
            MacIslandBars(color: pigment).frame(width: 16, height: 12)
                .position(x: state.notch.maxX + (r.maxX - state.notch.maxX) / 2, y: r.midY).allowsHitTesting(false)
        } else {
            // Old compact: cover inset 4 (6 when free), the line centred in the rest.
            let inset: CGFloat = state.place == .free ? 6 : 4, side = r.height - inset * 2
            HStack(spacing: 10) {
                coverButton(side, radius: min(5, side / 5))
                MacIslandLyric(width: max(0, r.width - side - inset * 2 - 20), size: 15, centered: true, ink: ink)
                    .allowsHitTesting(false)
            }
            .padding(.leading, inset)
            .padding(.trailing, 10)
            .frame(width: r.width, height: r.height, alignment: .leading)
            .offset(x: r.minX, y: r.minY)
        }
    }

    // MARK: expanded (old standard layout: cover, title and artist, pause and next, three lyric rows)

    private func expanded(_ r: CGRect) -> some View {
        let top = state.notch == .zero ? 0 : state.notch.height
        let s = player.current, ink = Color(nsColor: ink)
        return VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                coverButton(30, radius: 7)
                VStack(alignment: .leading, spacing: 9) {
                    Text(s?.title ?? "").font(.system(size: 13, weight: .bold)).foregroundStyle(ink).lineLimit(1)
                    Text(s?.artist ?? "").font(.system(size: 10, weight: .semibold)).foregroundStyle(ink.opacity(0.55)).lineLimit(1)
                }
                .id(s?.id)
                .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    MacIslandRound(symbol: player.playing ? "pause.fill" : "play.fill", ink: self.ink) { player.toggle() }
                    MacIslandRound(symbol: "forward.end.fill", ink: self.ink) { player.next() }
                }
                .padding(.trailing, 12)
            }
            .animation(MacIsland.spring, value: s?.id)
            MacIslandRows(width: r.width - 28, ink: self.ink)
                .padding(.top, 8)
                .allowsHitTesting(false)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.top, top + 11)
        .frame(width: r.width, height: r.height, alignment: .top)
        .offset(x: r.minX, y: r.minY)
    }
}

/// Liquid Glass press: squeezes in and springs back.
private struct MacIslandPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.84 : 1)
            .animation(.spring(response: 0.26, dampingFraction: 0.5), value: configuration.isPressed)
    }
}

/// A round Liquid Glass control with the old press ripple (a wash from the middle, 0.38 s).
private struct MacIslandRound: View {
    let symbol: String
    let ink: NSColor
    let action: () -> Void
    @State private var hits = 0

    var body: some View {
        Button { hits += 1; action() } label: {
            Image(systemName: symbol).font(.system(size: 12, weight: .heavy)).foregroundStyle(Color(nsColor: ink))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 27, height: 27)
                .background {
                    Circle().fill(Color(nsColor: ink))
                        .keyframeAnimator(initialValue: 1.0, trigger: hits) { c, v in
                            c.scaleEffect(0.35 + 0.75 * v).opacity(0.22 * (1 - v))
                        } keyframes: { _ in
                            LinearKeyframe(0, duration: 0)
                            CubicKeyframe(1, duration: 0.38)
                        }
                }
                .contentShape(.circle)
        }
        .buttonStyle(MacIslandPress())
        .glassEffect(.regular.interactive(), in: .circle)
    }
}

/// Old track cover flip (`track_cover_transition`, 0.64 s): the old cover turns edge-on, the new one turns in,
/// darkening toward edge-on.
private struct MacIslandFlipCover: View {
    let url: String
    let side: CGFloat
    let radius: CGFloat
    @State private var shown = ""
    @State private var angle: Double = 0

    var body: some View {
        CoverImage(url: shown.isEmpty ? url : shown, px: 160, radius: radius)
            .frame(width: side, height: side)
            .modifier(MacIslandFlip(angle: angle, radius: radius))
            .onAppear { shown = url }
            .onChange(of: url) { old, new in
                guard !old.isEmpty else { shown = new; return }
                withAnimation(.easeIn(duration: 0.32)) { angle = 90 } completion: {
                    shown = new
                    var t = Transaction()
                    t.disablesAnimations = true
                    withTransaction(t) { angle = -90 }
                    withAnimation(.easeOut(duration: 0.32)) { angle = 0 }
                }
            }
    }
}

private struct MacIslandFlip: ViewModifier, Animatable {
    var angle: Double
    let radius: CGFloat
    var animatableData: Double { get { angle } set { angle = newValue } }

    func body(content: Content) -> some View {
        content
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.black.opacity(0.4 * abs(sin(angle * .pi / 180)))))
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.55)
    }
}

/// The song-change light: a ripple of the cover's colour spreads from the cover across the island and fades.
private struct MacIslandTrackLight: View {
    @Environment(Player.self) private var player
    let origin: CGPoint
    let tint: Color

    var body: some View {
        GeometryReader { g in
            let reach = 2.2 * hypot(max(origin.x, g.size.width - origin.x), max(origin.y, g.size.height - origin.y))
            Color.clear
                .keyframeAnimator(initialValue: 1.0, trigger: player.current?.id) { c, v in
                    c.overlay {
                        ZStack {
                            Circle().fill(RadialGradient(colors: [tint.opacity(0.5), tint.opacity(0)], center: .center,
                                                         startRadius: 0, endRadius: max(1, reach * v / 2)))
                            Circle().stroke(tint.opacity(0.8), lineWidth: 8).blur(radius: 5)
                        }
                        .frame(width: max(1, reach * v), height: max(1, reach * v))
                        .position(origin)
                        .opacity(v >= 1 ? 0 : (1 - v) * min(1, v * 6))
                    }
                } keyframes: { _ in
                    LinearKeyframe(0, duration: 0)
                    CubicKeyframe(1, duration: 1.5)
                }
        }
    }
}

/// Previous line, the sung line with reading, next line (old expanded lyric viewport).
private struct MacIslandRows: View {
    @Environment(Player.self) private var player
    let width: CGFloat
    let ink: NSColor

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let lines = player.lyrics.lines, i = player.lyrics.index(at: player.livePositionMs + Reading.leadMs)
            let ink = Color(nsColor: self.ink)
            VStack(spacing: 10) {
                Text(i > 0 && lines.indices.contains(i - 1) ? lines[i - 1].text : " ")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(ink.opacity(0.22)).lineLimit(1)
                MacIslandLyric(width: width, size: 18, centered: true, ink: self.ink).frame(height: 24)
                Text(lines.indices.contains(i + 1) ? lines[i + 1].text : " ")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(ink.opacity(0.22)).lineLimit(1)
            }
            .frame(width: width)
            .animation(.spring(duration: 0.4), value: i)
        }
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

/// The menu-bar item: only the icon. It also lends the island a way to bring a closed window back.
struct MacMenuBarLabel: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: "music.note")
            .onAppear { MacIsland.shared.openMain = { openWindow(id: "main") } }
    }
}

/// Window → island: the same player, smaller. Top right in the player page and the library.
struct MacIslandButton: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player

    var body: some View {
        if model.island, player.current != nil {
            Button { MacIsland.shared.shrinkWindow() } label: {
                Image(systemName: "pip.enter").font(.system(size: 14, weight: .semibold)).frame(width: 40, height: 34).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
            .help("变为灵动岛")
        }
    }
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

/// Old `restrained_field_color`: keep the cover tone's hue and lightness, cap OKLab chroma with a soft shoulder
/// (reds lower), since a whole field reads far louder than the same pigment on a cover.
enum SolidAlbum {
    static func field(_ c: Rgb) -> Rgb {
        var (l, a, b) = oklab(c)
        let chroma = hypot(a, b)
        guard chroma > 1e-6, c.saturation >= 0.08 else { return c }
        let hue = atan2(b, a) * 180 / .pi
        let redness = pow(max(0, cos((hue - 25) * .pi / 180)), 4)
        let limit = 0.19 - (0.19 - 0.14) * redness, knee = limit * 0.7
        guard chroma > knee else { return c }
        let shoulder = limit - knee
        let fraction = (knee + shoulder * (1 - exp(-(chroma - knee) / shoulder))) / chroma
        l *= 1 - 0.25 * (1 - fraction)
        a *= fraction; b *= fraction
        return rgb(l, a, b)
    }

    private static func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    private static func gam(_ v: Double) -> Double {
        let x = min(1, max(0, v)); return x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055
    }

    private static func oklab(_ c: Rgb) -> (Double, Double, Double) {
        let r = lin(c.r), g = lin(c.g), b = lin(c.b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    private static func rgb(_ L: Double, _ a: Double, _ b: Double) -> Rgb {
        let l = pow(L + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(L - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(L - 0.0894841775 * a - 1.2914855480 * b, 3)
        return Rgb(r: gam(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
                   g: gam(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
                   b: gam(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s))
    }
}
