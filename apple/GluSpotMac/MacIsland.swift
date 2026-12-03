import AppKit
import SwiftUI

// The island, after the previous macOS GluSpot (branch `mac`: `local/island_stack_visual.py`,
// `local/macos_notch_geometry.py`, `local/taskbar_positioning.py`, README "macOS 适配进度"):
//
// - Three places: 自由 (free, dragged anywhere), 吸顶 (top: around the notch, or without one the whole
//   island hanging from the top edge, centred), 状态栏 (in the menu bar, glass only under the pointer).
// - Dragging: the place is where the pointer is — in the menu bar, its middle (the notch, or where a top
//   island hangs) is 吸顶 and its sides 状态栏; below the menu bar 自由. Shown live while dragging (with some
//   slack before it changes) and kept on release.
// - Another app in full screen: only a real notch keeps the island (with its lyric block beside it); any
//   other screen, 模拟刘海 included, is forced into 状态栏 mode.
// - A notch screen can show a lyric block left of, under or right of the island (menu or drag). Beside it
//   the block is menu-bar tall with glass only under the pointer; 岛下 makes the island itself taller and
//   sings in that row (no translation).
// - A click opens the expanded island or folds it; a click on its cover turns it into the window.
//   Island and window are one player: never both on screen.
// - One width for the whole song: the 60th percentile of its line widths, so lines never resize it.
// - Every drawn part has a non-zero alpha floor, so clicks land on it instead of passing through.

/// Where the lyric block sits around a notch.
enum MacLyricSide: String, CaseIterable, Identifiable {
    case left, below, right, hidden
    var id: String { rawValue }
    var label: String {
        switch self {
        case .left: "岛左"
        case .below: "岛下"
        case .right: "岛右"
        case .hidden: "隐藏"
        }
    }
    static var stored: MacLyricSide {
        get { MacLyricSide(rawValue: UserDefaults.standard.string(forKey: "mac.island.lyricSide") ?? "") ?? .hidden }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "mac.island.lyricSide") }
    }
}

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
    /// The notch is the screen's own, not 模拟刘海.
    var realNotch = false
    var menuHeight: CGFloat = 24
    var iconsStart: CGFloat = .infinity
    /// Another app fills this screen in full screen.
    var fullscreen = false
    /// The user keeps the menu bar shown in full screen (System Settings › Menu Bar).
    var menuInFullscreen = false
}

/// Old `VISUAL_SCALE`: the free island's measures are the Windows ones × 0.75.
private let u: CGFloat = 0.75

@MainActor @Observable
final class MacIslandState {
    static let shared = MacIslandState()
    var bar = MacMenuBarGeometry()
    var expanded = false
    /// The panel is on screen; nothing draws or ticks while it is not.
    var shown = false
    var dragging = false
    /// The place being drawn (follows a drag before it is kept).
    var place = MacIslandMode.top
    /// The island and the expanded island in the panel's coordinates (top-left origin).
    var compact = CGRect.zero
    var open = CGRect.zero
    var notch = CGRect.zero
    var size = CGSize.zero
    /// The lyric block around a notch (panel coordinates), and the side it is drawn for.
    var block = CGRect.zero
    var blockSide = MacLyricSide.hidden
    /// The pointer is over the lyric block / the 状态栏 island: only then do they show a background.
    var hoverBlock = false
    var hoverBar = false
    /// The song has translations and 翻译 is on: a top island shows them under the line.
    var translated = false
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
    private var widthKey = ""
    /// Screen rects last drawn, so a change of place can spring from them.
    private var drawn: (c: CGRect, o: CGRect, block: CGRect, canvas: CGRect)?
    /// The lyric row merged into a top island under the notch (screen coordinates): dragging it moves the block.
    private var mergedRow: CGRect?
    private var morphUntil = Date.distantPast
    private var morphCanvas = CGRect.null
    /// The place drawn under the pointer while dragging.
    private var preview = MacIslandMode.free
    /// The lyric block is being dragged, not the island.
    private var blockDrag: CGRect?
    private var blockPreview = MacLyricSide.right
    private var translationKey = ""
    private var songTranslated = false
    private var outsideSince: Date?

    /// Old island motion: response 0.34, damping 0.76 for every size and place change.
    static let spring = Animation.spring(response: 0.34, dampingFraction: 0.76)

    /// The kept place, or what full screen turns it into.
    private var place: MacIslandMode {
        let kept = model?.macIsland ?? .off
        guard kept != .off, state.bar.fullscreen else { return kept }
        // Only a real notch keeps the island; every other screen (模拟刘海 too) is forced into the menu bar.
        return state.bar.realNotch ? .top : .bar
    }

    /// The lyric block's side: the kept one; in full screen around a notch it is always shown.
    private var lyricSide: MacLyricSide {
        let kept = MacLyricSide.stored
        return state.bar.fullscreen && kept == .hidden ? .right : kept
    }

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
            cover: { [weak self] in self?.openPlayer() },
            block: { [weak self] in self?.blockMenu() }))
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

    func screenChanged() { scan(force: true); layout(morph: true) }

    private func tick() {
        // With the window open there is no island: no window-list scans (they cost the player page frames).
        if windowShown {
            if state.shown { layout() }
            return
        }
        scan(force: false)
        measure()
        if let p = model?.player, let s = p.current {
            let key = "\(s.id)#\(p.lyrics.lines.count)"
            if key != translationKey { translationKey = key; songTranslated = p.lyrics.lines.contains { !$0.translation.isEmpty } }
            let t = songTranslated && model?.showTranslation == true
            if state.translated != t { state.translated = t; layout(morph: true) }
        }
        if !state.dragging { layout() }
        watchPointer()
        watchHover()
    }

    /// Hover read from the pointer, like `watchPointer` (the panel is never key).
    private func watchHover() {
        let m = NSEvent.mouseLocation, d = drawn
        let block = state.dragging || (d.map { $0.block != .zero && $0.block.contains(m) } ?? false)
        let bar = !state.expanded && state.place == .bar && (state.dragging || (d.map { $0.c.contains(m) } ?? false))
        guard block != state.hoverBlock || bar != state.hoverBar else { return }
        withAnimation(.easeOut(duration: 0.18)) {
            if state.hoverBlock != block { state.hoverBlock = block }
            if state.hoverBar != bar { state.hoverBar = bar }
        }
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
        let chosen = UserDefaults.standard.integer(forKey: "mac.island.screen")
        guard let screen = screens.first(where: { Self.displayID($0) == chosen && chosen != 0 })
                ?? screens.first(where: { $0.auxiliaryTopLeftArea != nil }) ?? screens.first else { return }
        var b = MacMenuBarGeometry()
        b.screen = screen.frame
        let bar = screen.frame.maxY - screen.visibleFrame.maxY
        b.menuHeight = bar > 10 && bar < 60 ? bar : 24
        if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea, screen.safeAreaInsets.top > 0 {
            // A real notch: the gap between the two areas beside it, as tall as the safe area.
            let h = screen.safeAreaInsets.top
            b.notch = CGRect(x: l.maxX, y: screen.frame.maxY - h, width: r.minX - l.maxX, height: h)
            b.realNotch = true
            b.menuHeight = h
        } else if UserDefaults.standard.bool(forKey: "mac.island.fakeNotch") {
            // 模拟刘海: a 14-inch MacBook Pro's notch, for screens without one.
            let w: CGFloat = 185, h = max(32, b.menuHeight)
            b.notch = CGRect(x: screen.frame.midX - w / 2, y: screen.frame.maxY - h, width: w, height: h)
            b.menuHeight = h
        }
        let cgTop = (screens.first?.frame.maxY ?? screen.frame.maxY) - screen.frame.maxY
        b.iconsStart = Self.iconsStart(screen.frame, cgTop: cgTop, height: b.menuHeight)
        b.fullscreen = Self.fullscreen(screen.frame, cgTop: cgTop)
        b.menuInFullscreen = Self.menuInFullscreen
        if b != state.bar { state.bar = b; layout(morph: true) }
    }

    static func displayID(_ s: NSScreen) -> Int {
        (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.intValue ?? 0
    }

    /// Another app's window covers the whole screen, menu bar included (no permission needed).
    private static func fullscreen(_ frame: CGRect, cgTop: CGFloat) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        let me = Int(ProcessInfo.processInfo.processIdentifier)
        return list.contains { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0, (w[kCGWindowOwnerPID as String] as? Int) != me,
                  let d = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: d) else { return false }
            return abs(r.minY - cgTop) < 1 && abs(r.minX - frame.minX) < 1 && abs(r.width - frame.width) < 1 && abs(r.height - frame.height) < 1
        }
    }

    /// System Settings › Menu Bar › 自动隐藏和显示菜单栏: shown in full screen only when set to 永不.
    private static var menuInFullscreen: Bool {
        let any = kCFPreferencesAnyApplication
        let always = CFPreferencesCopyAppValue("_HIHideMenuBar" as CFString, any) as? Bool ?? false
        let full = CFPreferencesCopyAppValue("AppleMenuBarVisibleInFullscreen" as CFString, any) as? Bool ?? false
        return full && !always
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
            // 纯色: room for the outline's curve into the screen edge on both sides.
            let f = topFlare
            if let n = b.notch {
                let ear = n.height + f
                // 岛下: the island grows down a menu bar's height and sings in that row (no translation).
                guard mergesRow else {
                    return CGRect(x: n.minX - ear, y: s.maxY - n.height, width: n.width + ear * 2, height: n.height)
                }
                let w = max(n.width + ear * 2, min(state.lyricWidth, 300) + 32 + f * 2), h = n.height + b.menuHeight
                return CGRect(x: n.midX - w / 2, y: s.maxY - h, width: w, height: h)
            }
            // No notch: the whole island hangs from the top edge, as tall as the menu bar (a line taller
            // with translations).
            let h = b.menuHeight + (state.translated ? 15 : 0)
            return CGRect(x: s.midX - wide / 2 - f, y: s.maxY - h, width: wide + f * 2, height: h)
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

    /// 岛下 around a notch: the lyric row is part of the island (not while the block is being dragged).
    private var mergesRow: Bool { state.bar.notch != nil && blockDrag == nil && lyricSide == .below }

    /// The 纯色 top outline's curve into the screen edge (the view draws it as `flare`, 12 pt).
    private var topFlare: CGFloat { model?.background.solidFamily == true ? 12 : 0 }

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

    /// The lyric block around a notch: in the menu bar beside the island, or hanging under it.
    private func blockRect(_ side: MacLyricSide) -> CGRect? {
        let b = state.bar, s = b.screen
        guard b.notch != nil else { return nil }
        let t = compactRect(.top), h = b.menuHeight, w = min(state.lyricWidth, 300) + 24
        switch side {
        case .left:
            let x = max(s.minX + 8, t.minX - 8 - w)
            return CGRect(x: x, y: s.maxY - h, width: t.minX - 8 - x, height: h)
        case .right:
            let x = t.maxX + 8, room = b.iconsStart - 8 - x
            return room > 60 ? CGRect(x: x, y: s.maxY - h, width: min(w, room), height: h) : nil
        case .below:
            // Only seen while dragged: the row it becomes inside the island.
            return CGRect(x: t.midX - w / 2, y: t.minY - h, width: w, height: h)
        case .hidden:
            return nil
        }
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
            let extra = state.bar.notch?.height ?? 0, f = topFlare
            return CGRect(x: x - f, y: s.maxY - h - extra, width: w + f * 2, height: h + extra)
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
            if state.shown { state.shown = false }
            // Observation fires on every set, even of the same value: only real changes.
            if state.expanded { state.expanded = false }
            drawn = nil
            return
        }
        let shown: MacIslandMode = dragRect != nil ? preview : place
        let c = dragRect ?? compactRect(place)
        let o = openRect(c, shown)
        let side = blockDrag != nil ? blockPreview : lyricSide
        let k = shown == .top && !state.expanded ? (blockDrag ?? (side == .below ? nil : blockRect(side))) : nil
        let merged = shown == .top && !state.expanded && mergesRow
        mergedRow = merged ? CGRect(x: c.minX, y: c.minY, width: c.width, height: state.bar.menuHeight) : nil
        // The panel holds both, so the change between them animates inside it; its empty parts pass clicks.
        // While dragged it covers the screen, so the island can spring after the pointer in one space.
        var canvas = state.dragging ? state.bar.screen : c.union(o).union(k ?? c).insetBy(dx: -14, dy: -14)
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
                if from.block != .zero { state.block = local(from.block) }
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
            let kb = k.map(local) ?? .zero
            if self.state.block != kb { self.state.block = kb }
            if self.state.blockSide != side { self.state.blockSide = side }
            if self.state.size != canvas.size { self.state.size = canvas.size }
        }
        if let anim, from != nil { withAnimation(anim, apply) } else { withTransaction(t, apply) }
        drawn = (c, o, k ?? .zero, canvas)
        if !state.shown { state.shown = true }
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
        guard let w = mainWindow else { panel?.orderOut(nil); state.shown = false; openMain?(); return }
        if w.isMiniaturized { w.deminiaturize(nil); return }
        guard !w.isVisible, from != .zero, !w.styleMask.contains(.fullScreen) else { w.makeKeyAndOrderFront(nil); return }
        let home = w.frame
        w.alphaValue = 0
        w.setFrame(from, display: false)
        w.makeKeyAndOrderFront(nil)
        panel?.orderOut(nil)
        state.shown = false
        drawn = nil
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.42
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            w.animator().setFrame(home, display: true)
            w.animator().alphaValue = 1
        }
    }

    private func drag() {
        let p = NSEvent.mouseLocation
        if !state.dragging {
            state.dragging = true
            outsideSince = nil
            withAnimation(Self.spring) { state.expanded = false }
            if let k = drawn.map({ $0.block }).flatMap({ $0 == .zero ? nil : $0 }) ?? mergedRow, k.insetBy(dx: -4, dy: -4).contains(p) {
                blockDrag = k
                blockPreview = lyricSide
                grab = CGPoint(x: p.x - k.minX, y: k.maxY - p.y)
            } else {
                let c = compactRect(place)
                grab = CGPoint(x: p.x - c.minX, y: c.maxY - p.y)
                preview = place
            }
        }
        if blockDrag != nil { followBlock(p) } else { follow(p) }
    }

    /// The menu bar's middle, where a top island hangs (around the notch, or the centred island).
    private func middle(slack: CGFloat) -> ClosedRange<CGFloat> {
        let t = compactRect(.top)
        return (t.minX - slack)...(t.maxX + slack)
    }

    /// Where a dragged island lands. In the menu bar its middle is 吸顶 and its sides 状态栏; below it 自由.
    /// The current place keeps some slack, so the island does not flick between places at a boundary.
    private func zone(_ p: CGPoint) -> MacIslandMode {
        let b = state.bar, band = b.screen.maxY - b.menuHeight
        let inBar = preview == .free ? p.y >= band - 4 : p.y >= band - 22
        guard inBar else { return .free }
        let slack: CGFloat = preview == .top ? 36 : 8
        return middle(slack: slack).contains(p.x) ? .top : .bar
    }

    /// Draws the island as it would land under the pointer; springs when that place changes.
    private func follow(_ p: CGPoint) {
        let z = zone(p)
        let changed = dragRect == nil || z != preview
        preview = z
        switch z {
        case .bar:
            dragRect = barRect(x: p.x - min(grab.x, barWidth - 10))
        case .top:
            // Held at its place: the middle of the menu bar.
            dragRect = compactRect(.top)
        default:
            let w = compactRect(.free).width, h: CGFloat = 36
            dragRect = CGRect(x: p.x - min(grab.x, w - 10), y: p.y + min(grab.y, h - 6) - h, width: w, height: h)
        }
        layout(morph: changed)
    }

    /// The lyric block follows the pointer and lands left of, under or right of the island.
    private func followBlock(_ p: CGPoint) {
        let t = compactRect(.top)
        let z: MacLyricSide = p.y < t.minY - 4 ? .below : p.x < t.midX ? .left : .right
        let changed = z != blockPreview
        blockPreview = z
        let size = (blockRect(z) ?? blockDrag ?? .zero).size
        blockDrag = CGRect(x: p.x - min(grab.x, size.width - 10), y: p.y + min(grab.y, size.height - 4) - size.height,
                           width: size.width, height: size.height)
        layout(morph: changed)
    }

    private func dropped() {
        guard state.dragging else { return }
        state.dragging = false
        if blockDrag != nil {
            MacLyricSide.stored = blockPreview
            blockDrag = nil
            layout(morph: true)
            return
        }
        var next = place
        if let r = dragRect {
            next = preview
            if next == .bar { storeBar(r) }
            if next == .free { UserDefaults.standard.set([Double(r.minX), Double(r.maxY)], forKey: "mac.island.free") }
        }
        dragRect = nil
        if next != place, let model { model.macIsland = next } else { layout(morph: true) }
    }

    /// A click on the lyric block: where it goes.
    private func blockMenu() {
        let menu = NSMenu()
        for side in MacLyricSide.allCases {
            let item = MacClosureItem(title: side.label) { [weak self] in
                MacLyricSide.stored = side
                self?.layout(morph: true)
            }
            item.state = side == MacLyricSide.stored ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
}

/// A menu item that runs a closure.
final class MacClosureItem: NSMenuItem {
    private let run: () -> Void
    init(title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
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
    let block: () -> Void
}

struct MacIslandView: View {
    /// The panel's space, in which the island, its controls and its lights are placed.
    static let space = "macIsland"

    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(MacIslandState.self) private var state
    @Environment(\.colorScheme) private var scheme
    let actions: MacIslandActions
    /// Lights spreading across the island: a press's ring, and the song change's from the cover.
    @State private var ripples = MacIslandRipples()
    /// 外观 纯色: the whole island is the theme colour (颜色一 / 颜色二), black without one; no glass rim.
    @AppStorage("mac.island.solid") private var solid = false

    /// 灵动 theme: a top island keeps the notch's black inside.
    private var blackTop: Bool { state.place == .top && !model.background.solidFamily }
    /// 纯色 theme on top: the outline curves out into the screen edge, black at the top, then the theme colour.
    private var flaredTop: Bool { state.place == .top && model.background.solidFamily }
    /// The theme colour, mixed by the same rule as the library and the player page (颜色一 with 随副歌变色);
    /// the system surface without a cover.
    private var field: SeaField? {
        guard !blackTop, let tint = player.tint else { return nil }
        guard model.background == .sea, player.plan.first != nil else { return Tint.render(tint, dark: scheme == .dark, mix: model.mix) }
        // 随副歌变色: the island turns with the page, from the first colour to the chorus colour.
        let pair = player.plan.pair(dark: scheme == .dark, mix: model.mix), k = player.plan.covered(player.positionMs)
        return SeaField(color: pair.before.color.mixed(pair.after.color, k), ink: k < 0.5 ? pair.before.ink : pair.after.ink)
    }
    private var album: Rgb? { field?.color }
    private var face: Color {
        if blackTop { return .black }
        if let a = album { return Color(red: a.r, green: a.g, blue: a.b) }
        return scheme == .dark || solid ? .black : Color(white: 0.957)
    }
    private var dark: Bool {
        // Top islands start black at the screen edge: their words are always white.
        if blackTop || flaredTop { return true }
        if let f = field { return f.ink == .white }
        return scheme == .dark || solid
    }
    /// The outward curve where a 纯色 top island meets the screen edge.
    private var flare: CGFloat { flaredTop ? 12 : state.place == .top && state.notch != .zero ? 6 : 0 }
    private var ink: NSColor { dark ? .white : NSColor(white: 0, alpha: 0.96) }
    /// The menu bar's text colour follows the wallpaper, not the app: read it off our status-bar window.
    private var barInk: NSColor {
        let bar = NSApp.windows.first { String(describing: type(of: $0)).contains("StatusBar") }?.effectiveAppearance ?? NSApp.effectiveAppearance
        return bar.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .white : .black
    }

    var body: some View {
        let open = state.expanded
        let r = open ? state.open : state.compact
        ZStack(alignment: .topLeading) {
            Color.clear
            if state.shown { content(r, open: open) }
        }
        .coordinateSpace(.named(Self.space))
        .frame(width: state.size.width, height: state.size.height, alignment: .topLeading)
        .animation(.easeInOut(duration: 0.6), value: album)
        .onChange(of: player.current?.id) { old, new in
            guard old != nil, new != nil, state.shown else { return }
            let r = state.expanded ? state.open : state.compact
            let c = coverCentre(r, open: state.expanded)
            ripples.album(from: CGPoint(x: r.minX + c.x, y: r.minY + c.y), card: r)
        }
    }

    @ViewBuilder private func content(_ r: CGRect, open: Bool) -> some View {
            island(r, open: open)
                .frame(width: r.width, height: r.height)
                .offset(x: r.minX, y: r.minY)
            Group {
                if open {
                    expanded(r).transition(.opacity)
                } else {
                    // Each place lays the island out its own way: cross-fade while the outline springs.
                    compact(r).id(state.place).transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .frame(width: state.size.width, height: state.size.height, alignment: .topLeading)
            // Held inside the outline as it springs: the opening card is laid out at its full size at once
            // and would otherwise show past the still-small island for the first frames (and the closing one
            // past the shrinking island). The mask's frame animates with the outline itself.
            .mask(alignment: .topLeading) {
                shape(open: open, height: r.height).fill(.black)
                    .frame(width: r.width, height: r.height)
                    .offset(x: r.minX, y: r.minY)
            }
            if state.block != .zero {
                lyricBlock(state.block)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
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

    private func shape(open: Bool, height: CGFloat) -> IslandShape {
        switch state.place {
        case .top:
            IslandShape(top: 0, bottom: open ? 30 * u : state.notch != .zero ? 10 : 12, flare: flare)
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
        // A wide rim of clear glass: the face only holds the middle.
        // Open, the rim is narrower: more of the card is the theme colour (and its black top).
        let fade: CGFloat = open ? 15 : 12
        let atTop = state.place == .top
        // 纯色 on top: black along the screen edge (and the notch) running down into the theme colour.
        let notchEnd = state.notch == .zero ? 0 : state.notch.height / max(1, r.height)
        let black = max(notchEnd, open ? 0.2 : 0.32)
        let fill: AnyShapeStyle = flaredTop
            ? AnyShapeStyle(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: black),
                                                   .init(color: face, location: min(1, black + (open ? 0.26 : 0.5))), .init(color: face, location: 1)],
                                           startPoint: .top, endPoint: .bottom))
            : AnyShapeStyle(face)
        return ZStack {
            if solid {
                s.fill(fill)
            } else {
                MacClearGlass(shape: s, edgeAtTop: atTop)
                s.fill(fill)
                    .mask {
                        s.fill(.black)
                            .padding(EdgeInsets(top: atTop ? -fade * 2 : fade * 0.6, leading: fade * 0.6, bottom: fade * 0.6, trailing: fade * 0.6))
                            .blur(radius: fade * 0.55)
                    }
            }
            MacIslandRippleLayer(ripples: ripples, origin: r.origin, light: !dark)
                .clipShape(s)
                .allowsHitTesting(false)
        }
        .opacity(bare ? 0 : 1)
        .background(bare ? Color.black.opacity(0.004) : .clear)
        .shadow(color: .black.opacity(atTop || bare ? 0 : 0.16), radius: 10, y: 3)
        .contentShape(s)
        .onTapGesture(perform: actions.tap)
    }

    private var pigment: Color {
        let c = NSColor(Color(player.tint ?? Rgb(r: 0.56, g: 0.56, b: 0.58))).usingColorSpace(.deviceRGB) ?? .gray
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return Color(hue: h, saturation: min(s, 0.75), brightness: max(0.82, b))
    }

    /// Where the cover sits inside the island, for the song-change light.
    private func coverCentre(_ r: CGRect, open: Bool) -> CGPoint {
        if open { return CGPoint(x: flare + 12 + 15, y: (state.notch == .zero ? 0 : state.notch.height) + 11 + 15) }
        if state.notch != .zero { return CGPoint(x: flare + (state.notch.minX - r.minX - flare) / 2, y: r.height / 2) }
        let inset: CGFloat = state.place == .free ? 6 : 4, side = min(r.height, 36) - inset * 2
        return CGPoint(x: flare + inset + side / 2, y: r.height / 2)
    }

    /// The cover turns the island into the window (old `music:open_surface`); it flips on a song change.
    private func coverButton(_ side: CGFloat, radius: CGFloat) -> some View {
        Button(action: actions.cover) {
            MacIslandFlipCover(url: player.current?.artworkUrl ?? "", side: side, radius: radius)
        }
        .buttonStyle(MacIslandPress())
        .help("点按变为窗口")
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
            // Drawn only: clicks must still reach the island under it, which opens the card.
            .background { if state.hoverBar { Color.clear.glassEffect(.clear, in: .rect(cornerRadius: 6)).allowsHitTesting(false) } }
            .offset(x: r.minX, y: r.minY)
        } else if state.notch != .zero {
            // Around a notch: the cover in the left ear, the bars in the right; nothing under the notch.
            // 岛下: the island is taller and the line sits in the row under the notch, in the island's ink.
            let row = state.notch.height, merged = state.blockSide == .below && r.height > row + 4
            let ear = state.notch.minX - r.minX - flare, side = max(8, row - 12), mid = r.minY + row / 2
            coverButton(side, radius: 4).position(x: r.minX + flare + ear / 2, y: mid)
            MacIslandBars(color: pigment).frame(width: 16, height: 12)
                .position(x: state.notch.maxX + (r.maxX - flare - state.notch.maxX) / 2, y: mid).allowsHitTesting(false)
            if merged {
                MacIslandLyric(width: max(0, r.width - flare * 2 - 28), size: 13, centered: true, ink: ink)
                    .frame(width: r.width - flare * 2, height: r.height - row)
                    .position(x: r.midX, y: r.minY + row + (r.height - row) / 2)
                    .allowsHitTesting(false)
            }
        } else {
            // Old compact: cover inset 4 (6 when free), the line centred in the rest; on top with 翻译 the
            // translation under it, smaller.
            let inset: CGFloat = state.place == .free ? 6 : 4
            let both = state.place == .top && state.translated
            let side = (both ? r.height - 15 : r.height) - inset * 2, room = max(0, r.width - side - inset * 2 - 20 - flare * 2)
            HStack(spacing: 10) {
                coverButton(side, radius: min(5, side / 5))
                VStack(spacing: 1) {
                    MacIslandLyric(width: room, size: 15, centered: true, ink: ink)
                    if both { MacIslandTranslation(width: room, ink: ink) }
                }
                .allowsHitTesting(false)
            }
            .padding(.leading, inset + flare)
            .padding(.trailing, 10 + flare)
            .frame(width: r.width, height: r.height, alignment: .leading)
            .offset(x: r.minX, y: r.minY)
        }
    }

    /// The lyric block beside a notch: as tall as the menu bar, the menu bar's ink, and like the 状态栏
    /// island a clear-glass background only under the pointer (or while dragged). 岛下 is drawn inside the
    /// island instead. A click picks its place; it can also be dragged there.
    private func lyricBlock(_ k: CGRect) -> some View {
        MacIslandLyric(width: max(0, k.width - 20), size: 13, centered: true, ink: barInk)
            .frame(width: k.width, height: k.height)
            .background {
                Capsule().fill(Color.black.opacity(0.004))
                if state.hoverBlock { Color.clear.glassEffect(.clear, in: .capsule) }
            }
            .contentShape(.capsule)
            .onTapGesture(perform: actions.block)
            .help("点按选择位置，或拖到岛左、岛下、岛右")
            .offset(x: k.minX, y: k.minY)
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
                MacIslandTransport(ink: self.ink, card: r, ripples: ripples, cover: {
                    let c = coverCentre(r, open: true); return CGPoint(x: r.minX + c.x, y: r.minY + c.y)
                })
                .padding(.trailing, 4)
            }
            .animation(MacIsland.spring, value: s?.id)
            MacIslandRows(width: r.width - 28, ink: self.ink)
                .padding(.top, 8)
                .allowsHitTesting(false)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12 + flare)
        .padding(.top, top + 11)
        .frame(width: r.width, height: r.height, alignment: .top)
        .offset(x: r.minX, y: r.minY)
    }
}

/// High-clarity glass: the desktop shows through unblurred; only a faint sheen, a bright rim lit from above
/// and a soft inner glow mark the edge (system Liquid Glass frosts and greys out in a panel that is never key).
private struct MacClearGlass<S: Shape>: View {
    let shape: S
    var edgeAtTop = false

    var body: some View {
        ZStack {
            shape.fill(LinearGradient(colors: [.white.opacity(0.10), .white.opacity(0.03), .white.opacity(0.07)],
                                      startPoint: .top, endPoint: .bottom))
            shape.stroke(.white.opacity(0.22), lineWidth: 6).blur(radius: 4).clipShape(shape)
            shape.stroke(LinearGradient(colors: [.white.opacity(edgeAtTop ? 0.15 : 0.8), .white.opacity(0.18), .white.opacity(0.5)],
                                        startPoint: .top, endPoint: .bottom), lineWidth: 1)
                .clipShape(shape)
        }
        .allowsHitTesting(false)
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

/// Old track cover flip (`track_cover_transition`, 0.64 s): the old cover turns edge-on, the new one turns in,
/// darkening toward edge-on.
private struct MacIslandFlipCover: View {
    let url: String
    let side: CGFloat
    let radius: CGFloat
    @State private var shown = ""
    @State private var angle: Double = 0
    @State private var hovered = false

    var body: some View {
        CoverImage(url: shown.isEmpty ? url : shown, px: 160, radius: radius)
            .frame(width: side, height: side)
            .overlay {
                // Hovered: darkened, with the window sign, so the cover reads as "becomes the window".
                ZStack {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.black.opacity(0.42))
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: max(7, side * 0.4), weight: .bold))
                        .foregroundStyle(.white)
                }
                .opacity(hovered ? 1 : 0)
                .scaleEffect(hovered ? 1 : 0.9)
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: hovered)
            }
            .onHover { hovered = $0 }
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

/// The old island's lights (`_paint_island_button_ripples`): a soft ring of pearl light with a violet
/// edge. A control's press sends a short one (0.38 s) out from the control across the card; previous, next
/// and the song change send a long one (1.72 s) from the cover that reaches the card's far edge.
@MainActor @Observable
final class MacIslandRipples {
    struct Ripple { let start: Date; let centre: CGPoint; let card: CGRect; let album: Bool; let source: CGFloat }
    private(set) var list: [Ripple] = []
    @ObservationIgnored private var lastAlbum = Date.distantPast

    func press(at centre: CGPoint, side: CGFloat, card: CGRect) {
        add(Ripple(start: Date(), centre: centre, card: card, album: false, source: side * 0.42))
    }

    /// From the cover; a press of previous or next and the song change it brings make one light, not two.
    func album(from centre: CGPoint, card: CGRect) {
        guard Date().timeIntervalSince(lastAlbum) > 1.2 else { return }
        lastAlbum = Date()
        add(Ripple(start: Date(), centre: centre, card: card, album: true, source: 0))
    }

    private func add(_ r: Ripple) {
        let now = Date()
        list = Array((list.filter { now.timeIntervalSince($0.start) < ($0.album ? 1.72 : 0.38) } + [r]).suffix(4))
    }

    func prune(_ now: Date) {
        if list.contains(where: { now.timeIntervalSince($0.start) >= ($0.album ? 1.72 : 0.38) }) {
            list = list.filter { now.timeIntervalSince($0.start) < ($0.album ? 1.72 : 0.38) }
        }
    }
}

/// Draws the lights over the island's face, in the panel's coordinates shifted to the island's.
private struct MacIslandRippleLayer: View {
    let ripples: MacIslandRipples
    let origin: CGPoint
    /// A light island (dark ink): softer, cooler light.
    let light: Bool

    var body: some View {
        TimelineView(.animation(paused: ripples.list.isEmpty)) { t in
            Canvas { ctx, _ in
                let now = t.date
                for r in ripples.list { draw(r, now, &ctx) }
            }
            .onChange(of: t.date) { _, now in ripples.prune(now) }
        }
    }

    private func draw(_ rp: MacIslandRipples.Ripple, _ now: Date, _ ctx: inout GraphicsContext) {
        let elapsed = now.timeIntervalSince(rp.start), duration = rp.album ? 1.72 : 0.38
        let p = elapsed / duration
        guard p >= 0, p < 1 else { return }
        let c = CGPoint(x: rp.centre.x - origin.x, y: rp.centre.y - origin.y)
        let card = rp.card.offsetBy(dx: -origin.x, dy: -origin.y)
        let short = min(card.width, card.height)
        var lum: Double, maxR: CGFloat, startR: CGFloat, expansion: Double
        if rp.album {
            let travel = min(1, elapsed / 1.5)
            expansion = 0.4 * travel + 0.6 * travel * travel
            let tail = max(0, 1 - max(0, elapsed - 1.5) / 0.22)
            lum = min(1, expansion / 0.09) * (1 - 0.22 * expansion) * tail
            maxR = max(0, card.maxX - c.x)
            startR = 0
        } else {
            lum = min(1, p / 0.10) * pow(1 - p, 1.05)
            let room = min(max(0, c.y - card.minY), max(0, card.maxY - c.y))
            maxR = min(short * 0.60, max(short * 0.46, room * 1.18))
            startR = min(maxR * 0.83, max(3, rp.source))
            expansion = 1 - pow(1 - p, 1.7)
        }
        guard lum > 0.001 else { return }
        let pearl = light ? (225.0, 219.0, 242.0) : (255.0, 252.0, 248.0)
        let chroma = light ? (145.0, 130.0, 190.0) : (187.0, 171.0, 238.0)
        func col(_ k: (Double, Double, Double), _ a: Double) -> Color { Color(red: k.0 / 255, green: k.1 / 255, blue: k.2 / 255, opacity: a / 255 * lum) }
        let radius = startR + (maxR - startR) * expansion
        let band = max(8.25, short * (rp.album ? 0.30 : 0.15))
        let g = radius + band * 1.8
        let inner = max(0, radius - band * 1.6) / g
        var at = inner
        func next(_ x: CGFloat) -> CGFloat { at = max(at + 0.001, min(1, x)); return at }
        let stops: [Gradient.Stop] = [
            .init(color: col(pearl, 0), location: 0),
            .init(color: col(pearl, 0), location: inner),
            .init(color: col(chroma, light ? 24 : 39), location: next((radius - band * 0.95) / g)),
            .init(color: col(pearl, light ? 58 : 103), location: next((radius - band * 0.24) / g)),
            .init(color: col(pearl, light ? 78 : 145), location: next(radius / g)),
            .init(color: col(pearl, light ? 45 : 83), location: next((radius + band * 0.38) / g)),
            .init(color: col(chroma, light ? 10 : 17), location: next((radius + band * 1.15) / g)),
            .init(color: col(pearl, 0), location: 1),
        ]
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - g, y: c.y - g, width: g * 2, height: g * 2)),
                 with: .radialGradient(Gradient(stops: stops), center: c, startRadius: 0, endRadius: g))
    }
}

/// The old island's transport (`_paint_music_standard_transport`): previous, play / pause, next as rounded
/// glass squares (36 u, corner 13 u, 45 u apart) with the old drawn glyphs. Hover grows one by 10 % and
/// nudges its neighbours away on a spring; a press overshoots by 10.5 % and sends a ring across the card.
private struct MacIslandTransport: View {
    @Environment(Player.self) private var player
    let ink: NSColor
    let card: CGRect
    let ripples: MacIslandRipples
    let cover: () -> CGPoint
    @State private var over: Int?

    private static let side: CGFloat = 36 * 0.75, gap: CGFloat = 9 * 0.75

    var body: some View {
        // 私人漫游 goes back only when it has songs behind it.
        let back = !(player.roaming && player.index <= 0)
        HStack(spacing: Self.gap) {
            // Previous and next light from the cover (the song's own change), play / pause from itself.
            if back { key(0, glyph: .previous, face: 24, ring: false) { player.previous(); ripples.album(from: cover(), card: card) } }
            key(1, glyph: player.playing || (player.loading && player.willPlay) ? .pause : .play, face: 36, ring: true) { player.toggle() }
            key(2, glyph: .next, face: 24, ring: false) { player.next(); ripples.album(from: cover(), card: card) }
        }
    }

    private func key(_ i: Int, glyph: MacIslandGlyph.Kind, face: Double, ring: Bool, _ run: @escaping () -> Void) -> some View {
        // Away from the hovered one: neighbours give way a few points (old `neighbor_displacement`).
        let push: CGFloat = over.map { $0 == i ? 0 : ($0 < i ? 1 : -1) * min(12, max(3, Self.side * 0.18)) * 0.9 } ?? 0
        return MacIslandKey(glyph: glyph, ink: ink, face: face, side: Self.side) { centre in
            run()
            if ring { ripples.press(at: centre, side: Self.side, card: card) }
        }
        .scaleEffect(over == i ? 1.10 : 1)
        .offset(x: push)
        .animation(.interpolatingSpring(stiffness: 784, damping: 42), value: over)
        .onHover { h in if h { over = i } else if over == i { over = nil } }
    }
}

private struct MacIslandKey: View {
    let glyph: MacIslandGlyph.Kind
    let ink: NSColor
    /// The face's alpha on the old 0–255 scale (24 for the sides, 36 for play / pause).
    let face: Double
    let side: CGFloat
    let action: (CGPoint) -> Void
    @State private var kick = 0
    @State private var frame = CGRect.zero

    var body: some View {
        let lightInk = (ink.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 1) >= 0.5
        // Old `music_control_fill_color`: a dark face under light ink, a light one under dark ink.
        let fill = lightInk ? Color(red: 18 / 255, green: 20 / 255, blue: 24 / 255).opacity(face / 255)
                            : Color(red: 246 / 255, green: 247 / 255, blue: 248 / 255).opacity(face / 255)
        let corner = 13 * 0.75 * side / 27
        Button { kick += 1; action(CGPoint(x: frame.midX, y: frame.midY)) } label: {
            MacIslandGlyph(kind: glyph)
                .fill(Color(nsColor: ink).opacity(232 / 255))
                .frame(width: side - 2 * 5.25, height: side - 2 * 5.25)
                .contentTransition(.opacity)
                .frame(width: side, height: side)
                .background(fill, in: .rect(cornerRadius: corner, style: .continuous))
                .contentShape(.rect(cornerRadius: corner, style: .continuous))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: corner, style: .continuous))
        // The old press: a quick overshoot (sin over 0.34 s, 10.5 %).
        .keyframeAnimator(initialValue: 1.0, trigger: kick) { c, v in c.scaleEffect(v) } keyframes: { _ in
            CubicKeyframe(1.105, duration: 0.15)
            CubicKeyframe(1.0, duration: 0.19)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(MacIslandView.space)) } action: { frame = $0 }
        .animation(.easeInOut(duration: 0.18), value: glyph)
    }
}

/// The old island's control glyphs (assets/music_controls: 上一首, 暂停, 播放2), redrawn from their paths.
struct MacIslandGlyph: Shape {
    enum Kind { case previous, next, play, pause }
    var kind: Kind

    func path(in r: CGRect) -> Path {
        var p = Path()
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        switch kind {
        case .play:
            p.move(to: pt(128, 138.667))
            p.addCurve(to: pt(202.176, 95.104), control1: pt(128, 91.435), control2: pt(161.323, 72))
            p.addLine(to: pt(865.323, 470.059))
            p.addCurve(to: pt(865.323, 553.942), control1: pt(906.283, 493.227), control2: pt(906.176, 530.859))
            p.addLine(to: pt(202.176, 928.896))
            p.addCurve(to: pt(128, 885.333), control1: pt(161.216, 952.064), control2: pt(128, 932.565))
            p.closeSubpath()
        case .pause:
            p.addRoundedRect(in: CGRect(x: 194.4, y: 130.7, width: 158.9, height: 762.5), cornerSize: CGSize(width: 44, height: 44))
            p.addRoundedRect(in: CGRect(x: 670.7, y: 130.7, width: 158.9, height: 762.5), cornerSize: CGSize(width: 44, height: 44))
        case .previous, .next:
            p.move(to: pt(364.302, 465.603))
            p.addLine(to: pt(687.954, 218.588))
            p.addCurve(to: pt(781.745, 264.984), control1: pt(726.37, 189.26), control2: pt(781.745, 216.659))
            p.addLine(to: pt(781.745, 759.013))
            p.addCurve(to: pt(687.954, 805.411), control1: pt(781.745, 807.338), control2: pt(726.37, 834.739))
            p.addLine(to: pt(364.302, 558.397))
            p.addCurve(to: pt(364.302, 465.603), control1: pt(333.701, 535.039), control2: pt(333.701, 488.961))
            p.closeSubpath()
            p.move(to: pt(238.945, 780.798))
            p.addLine(to: pt(238.945, 287.122))
            p.addCurve(to: pt(256.003, 211.281), control1: pt(238.945, 267.494), control2: pt(233.04, 226.646))
            p.addCurve(to: pt(315.751, 243.2), control1: pt(281.527, 194.212), control2: pt(315.751, 212.491))
            p.addLine(to: pt(315.751, 736.877))
            p.addCurve(to: pt(298.704, 812.718), control1: pt(315.751, 756.505), control2: pt(321.666, 797.351))
            p.addCurve(to: pt(238.945, 780.798), control1: pt(273.17, 829.787), control2: pt(238.945, 811.506))
            p.closeSubpath()
        }
        var t = CGAffineTransform(scaleX: r.width / 1024, y: r.height / 1024)
        if kind == .next { t = CGAffineTransform(translationX: r.width, y: 0).scaledBy(x: -r.width / 1024, y: r.height / 1024) }
        return p.applying(t).offsetBy(dx: r.minX, dy: r.minY)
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

/// The sung line's translation, under it on a top island.
private struct MacIslandTranslation: View {
    @Environment(Player.self) private var player
    let width: CGFloat
    let ink: NSColor

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let lines = player.lyrics.lines, i = player.lyrics.index(at: player.livePositionMs + Reading.leadMs)
            Text(lines.indices.contains(i) ? lines[i].translation : " ")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(nsColor: ink).opacity(0.62))
                .lineLimit(1)
                .frame(width: width)
                .id(i)
                .transition(.opacity)
                .animation(.spring(duration: 0.35), value: i)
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
    @AppStorage("mac.island.lyricSide") private var lyricSide = MacLyricSide.hidden
    @AppStorage("mac.island.screen") private var screen = 0
    @AppStorage("mac.island.solid") private var solid = false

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
        Picker("刘海歌词块", selection: Binding(get: { lyricSide }, set: { lyricSide = $0; MacIsland.shared.screenChanged() })) {
            ForEach(MacLyricSide.allCases) { Text($0.label).tag($0) }
        }
        if NSScreen.screens.count > 1 {
            // With several screens the island stays on one: the notch screen by default, or the one picked.
            Picker("显示器", selection: Binding(get: { screen }, set: { screen = $0; MacIsland.shared.screenChanged() })) {
                Text("自动").tag(0)
                ForEach(NSScreen.screens, id: \.self) { Text($0.localizedName).tag(MacIsland.displayID($0)) }
            }
        }
        Picker("外观", selection: $solid) { Text("玻璃").tag(false); Text("纯色").tag(true) }
        Toggle("模拟刘海", isOn: Binding(get: { fakeNotch }, set: { fakeNotch = $0; MacIsland.shared.screenChanged() }))
        Divider()
        Button("打开 GluSpot") {
            NSApp.activate()
            if let w = NSApp.windows.first(where: { $0.canBecomeMain && !($0 is NSPanel) }) { w.makeKeyAndOrderFront(nil) } else { openWindow(id: "main") }
        }
        Button("退出 GluSpot") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

