import AppKit
import ApplicationServices
import SwiftUI

// The island and the status-bar state (docs/desktop-spec.md §5).
//
// 岛态: a notch-shaped piece at the top centre: around the notch in black, or, without a notch, hanging from
// the top edge in dark Liquid Glass. 状态栏态: the island plus the sung line in the menu bar, which never
// covers the app menus or the status icons. Hover or click opens a mini player.

/// Off, 岛态 or 状态栏态, kept in the settings the phone already has: 灵动岛 (`island`) and 显示歌词 (`barLyrics`).
enum MacIslandMode: String, CaseIterable, Identifiable {
    case island, bar, off
    var id: String { rawValue }
    var label: String {
        switch self {
        case .island: "岛态"
        case .bar: "状态栏态"
        case .off: "关"
        }
    }
}

extension AppModel {
    var macIsland: MacIslandMode {
        get { !island ? .off : barLyrics ? .bar : .island }
        set {
            island = newValue != .off
            barLyrics = newValue == .bar
        }
    }
}

/// Where the lyric block sits next to a notch.
enum MacLyricSide: String { case left, right, below }

/// What the screen offers: the notch, the menu bar, and the free gap in it.
struct MacMenuBarGeometry: Equatable {
    var screen: CGRect = .zero
    /// The notch in screen coordinates, if any.
    var notch: CGRect?
    var menuHeight: CGFloat = 24
    /// Right end of the front app's menus, when Accessibility lets us read them.
    var menusEnd: CGFloat?
    /// Left end of the status icons.
    var iconsStart: CGFloat = .infinity
    var top: CGFloat { screen.maxY }
}

@MainActor @Observable
final class MacIslandState {
    static let shared = MacIslandState()

    var bar = MacMenuBarGeometry()
    var expanded = false
    /// The line being sung for the menu-bar item (title without lyrics).
    var line = ""
    var side = MacLyricSide(rawValue: UserDefaults.standard.string(forKey: "mac.island.side") ?? "") ?? .right {
        didSet { UserDefaults.standard.set(side.rawValue, forKey: "mac.island.side") }
    }
    /// Without a notch, where the 状态栏态 strip is centred, per screen; nil is the middle.
    var stripX: CGFloat? {
        get { (UserDefaults.standard.object(forKey: stripKey) as? Double).map { CGFloat($0) } }
        set { if let newValue { UserDefaults.standard.set(Double(newValue), forKey: stripKey) } else { UserDefaults.standard.removeObject(forKey: stripKey) }; stripTick += 1 }
    }
    private var stripTick = 0
    private var stripKey: String { _ = stripTick; return "mac.island.stripX.\(Int(bar.screen.width))x\(Int(bar.screen.height))" }
}

/// The layout of the panel, in its own coordinates (top-left origin).
struct MacIslandLook: Equatable {
    enum Kind { case notch, hanging, strip }
    var kind = Kind.notch
    /// The island piece: around the notch, or the hanging glass piece, or the menu-bar strip.
    var island = CGRect.zero
    /// The notch inside the island (empty without one).
    var notch = CGRect.zero
    /// The lyric block (状态栏态 beside a notch), or zero.
    var lyric = CGRect.zero
    var side = MacLyricSide.right
    /// The mini player, when open.
    var mini = CGRect.zero
    var size = CGSize.zero
}

// MARK: - controller

@MainActor
final class MacIsland {
    static let shared = MacIsland()

    private var model: AppModel?
    private var shell: MacShellState?
    private let state = MacIslandState.shared
    private var panel: MacIslandPanel?
    private var look = MacIslandLook()
    private var origin = CGPoint.zero
    private var timer: Timer?
    private var lastScan = Date.distantPast
    private var shrink: DispatchWorkItem?
    private let lookModel = MacIslandLookBox()

    func start(_ model: AppModel, _ shell: MacShellState) {
        guard self.model == nil else { return }
        self.model = model
        self.shell = shell
        let p = MacIslandPanel()
        let root = MacIslandView(box: lookModel, open: { [weak self] in self?.openPlayer() }, hover: { [weak self] in self?.hover($0) },
                                 drag: { [weak self] in self?.drag($0) }, dropped: { [weak self] in self?.dropped() },
                                 recentre: { [weak self] in self?.state.stripX = nil; self?.relayout() })
            .environment(model).environment(model.player).environment(state)
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        p.contentView = host
        panel = p
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scan(force: true) }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scan(force: true) }
        }
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        scan(force: true)
    }

    private func tick() {
        guard let model else { return }
        let p = model.player
        if let s = p.current {
            let i = p.lyrics.index(at: p.livePositionMs + Reading.leadMs)
            let text = i >= 0 ? p.lyrics.lines[i].text : s.title
            if state.line != text { state.line = text }
        } else if !state.line.isEmpty { state.line = "" }
        if model.macIsland == .bar, !AXIsProcessTrusted(), !UserDefaults.standard.bool(forKey: "mac.island.axAsked") {
            // Once: the app menus' extent needs Accessibility; the user decides in System Settings.
            UserDefaults.standard.set(true, forKey: "mac.island.axAsked")
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        }
        scan(force: false)
        relayout()
    }

    // MARK: the screen

    private func scan(force: Bool) {
        guard force || Date().timeIntervalSince(lastScan) > 1 else { return }
        lastScan = Date()
        let screens = NSScreen.screens
        guard let screen = screens.first(where: { $0.auxiliaryTopLeftArea != nil }) ?? screens.first else { return }
        var b = MacMenuBarGeometry()
        b.screen = screen.frame
        if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea {
            let h = screen.safeAreaInsets.top
            b.notch = CGRect(x: l.maxX, y: screen.frame.maxY - h, width: r.minX - l.maxX, height: h)
            b.menuHeight = h
        } else if UserDefaults.standard.bool(forKey: "mac.island.fakeNotch") {
            // 模拟刘海: a 14-inch MacBook Pro's notch, for screens without one.
            let w: CGFloat = 185, h: CGFloat = 32
            b.notch = CGRect(x: screen.frame.midX - w / 2, y: screen.frame.maxY - h, width: w, height: h)
            b.menuHeight = h
        } else {
            let h = screen.frame.maxY - screen.visibleFrame.maxY
            b.menuHeight = h > 10 && h < 60 ? h : 24
        }
        // Global window coordinates run down from the top of the first screen; x is shared.
        let cgTop = (screens.first?.frame.maxY ?? screen.frame.maxY) - screen.frame.maxY
        b.iconsStart = Self.iconsStart(screen.frame, cgTop: cgTop, height: b.menuHeight)
        b.menusEnd = Self.menusEnd(screen.frame, cgTop: cgTop, height: b.menuHeight)
        if b != state.bar { state.bar = b }
    }

    /// The left end of the status icons on this screen's menu bar (status-level windows along the top).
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

    /// The right end of the front app's menus (Accessibility); nil when not allowed.
    private static func menusEnd(_ frame: CGRect, cgTop: CGFloat, height: CGFloat) -> CGFloat? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.menuBarOwningApplication ?? NSWorkspace.shared.frontmostApplication else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        var bar: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXMenuBarAttribute as CFString, &bar) == .success, let bar else { return nil }
        var kids: CFTypeRef?
        guard AXUIElementCopyAttributeValue(bar as! AXUIElement, kAXChildrenAttribute as CFString, &kids) == .success, let items = kids as? [AXUIElement] else { return nil }
        var end = frame.minX
        for item in items {
            var pv: CFTypeRef?, sv: CFTypeRef?
            guard AXUIElementCopyAttributeValue(item, kAXPositionAttribute as CFString, &pv) == .success,
                  AXUIElementCopyAttributeValue(item, kAXSizeAttribute as CFString, &sv) == .success else { continue }
            var p = CGPoint.zero, s = CGSize.zero
            AXValueGetValue(pv as! AXValue, .cgPoint, &p)
            AXValueGetValue(sv as! AXValue, .cgSize, &s)
            if p.x >= frame.minX - 1, p.x < frame.maxX, abs(p.y - cgTop) < height { end = max(end, p.x + s.width) }
        }
        return end
    }

    // MARK: layout

    /// How wide the sung line wants to be.
    private func textWidth(_ t: String) -> CGFloat {
        ceil((t as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)]).width) + 28
    }

    private func relayout() {
        guard let model, let panel else { return }
        let mode = model.macIsland, b = state.bar
        guard mode != .off, model.player.current != nil, b.screen.width > 0 else {
            if panel.isVisible { panel.orderOut(nil) }
            state.expanded = false
            return
        }
        // The screen rectangle of each piece (top-left based, y down from the screen top).
        var island: CGRect, notch = CGRect.zero, lyric = CGRect.zero, kind: MacIslandLook.Kind
        let want = min(textWidth(state.line), 420)
        let margin: CGFloat = 10
        var side = state.side
        if let n = b.notch {
            kind = .notch
            let h = n.height, wing = h + 4
            let nx = n.minX - b.screen.minX
            island = CGRect(x: nx - wing, y: 0, width: n.width + wing * 2, height: h)
            notch = CGRect(x: nx, y: 0, width: n.width, height: h)
            if mode == .bar, !state.line.isEmpty {
                if side == .left, b.menusEnd == nil { side = .right }
                switch side {
                case .right:
                    let room = b.iconsStart - b.screen.minX - margin - island.maxX
                    let w = min(want, room)
                    if w >= 60 { lyric = CGRect(x: island.maxX, y: 0, width: w, height: h) }
                case .left:
                    let room = island.minX - ((b.menusEnd ?? b.screen.maxX) - b.screen.minX) - margin
                    let w = min(want, room)
                    if w >= 60 { lyric = CGRect(x: island.minX - w, y: 0, width: w, height: h) }
                case .below:
                    let w = max(island.width, min(want, 420))
                    island = CGRect(x: island.midX - w / 2, y: 0, width: w, height: h + 26)
                    lyric = CGRect(x: island.minX, y: h, width: w, height: 26)
                }
            }
        } else if mode == .island {
            kind = .hanging
            let h = b.menuHeight + 8, w = min(max(220, want + 22 + 40 + 24), 460)
            island = CGRect(x: b.screen.width / 2 - w / 2, y: 0, width: w, height: h)
        } else {
            kind = .strip
            let h = b.menuHeight
            let lo = (b.menusEnd ?? b.screen.minX) - b.screen.minX + margin, hi = b.iconsStart - b.screen.minX - margin
            let w = min(want + 22 + 40 + 12, max(0, hi - lo))
            let c = state.stripX ?? b.screen.width / 2
            let x = min(max(c - w / 2, lo), hi - w)
            island = CGRect(x: x, y: 0, width: w, height: h)
            if w < 70 { island.size.width = 0 }
        }
        guard island.width > 0 else { if panel.isVisible { panel.orderOut(nil) }; return }
        let all = island.union(lyric.width > 0 ? lyric : island)
        // The mini player hangs under the island's centre.
        let mw: CGFloat = 400, mh = (kind == .strip ? b.menuHeight : island.height) + 158
        let mx = min(max(island.midX - mw / 2, 8), b.screen.width - mw - 8)
        let miniRect = CGRect(x: mx, y: 0, width: mw, height: mh)
        let span = state.expanded || shrink != nil ? all.union(miniRect) : all
        var l = MacIslandLook()
        l.kind = kind
        l.side = side
        l.island = island.offsetBy(dx: -span.minX, dy: 0)
        l.notch = notch == .zero ? .zero : notch.offsetBy(dx: -span.minX, dy: 0)
        l.lyric = lyric == .zero ? .zero : lyric.offsetBy(dx: -span.minX, dy: 0)
        l.mini = miniRect.offsetBy(dx: -span.minX, dy: 0)
        l.size = span.size
        let frame = CGRect(x: b.screen.minX + span.minX, y: b.top - span.height, width: span.width, height: span.height)
        if l != look || panel.frame != frame {
            look = l
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { lookModel.look = l }
            panel.setFrame(frame, display: true)
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    // MARK: pointer

    private func hover(_ inside: Bool) {
        if inside {
            shrink?.cancel(); shrink = nil
            guard !state.expanded else { return }
            state.expanded = true
            relayout()
        } else {
            guard state.expanded else { return }
            state.expanded = false
            // The panel keeps the mini player's room until it has folded away.
            let w = DispatchWorkItem { [weak self] in self?.shrink = nil; self?.relayout() }
            shrink = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: w)
        }
    }

    private func openPlayer() {
        guard let shell else { return }
        NSApp.activate()
        if let w = NSApp.windows.first(where: { $0.canBecomeMain && !($0 is NSPanel) }) { w.makeKeyAndOrderFront(nil) }
        shell.playerUp = true
    }

    /// Dragging the lyric block: beside a notch it goes to the side the pointer is on, or below the island;
    /// without a notch the strip follows the pointer along the menu bar.
    private func drag(_ start: Bool) {
        let p = NSEvent.mouseLocation, b = state.bar
        if let n = b.notch {
            let below = p.y < b.top - n.height - 12
            let s: MacLyricSide = below ? .below : p.x < n.midX ? .left : .right
            if s != state.side { withAnimation(.spring(duration: 0.35, bounce: 0.2)) { state.side = s } }
        } else {
            state.stripX = p.x - b.screen.minX
        }
        relayout()
    }

    private func dropped() { relayout() }
}

/// Holds the layout for the view without making the controller observable.
@MainActor @Observable
final class MacIslandLookBox { var look = MacIslandLook() }

/// A borderless panel over the menu bar that never takes focus.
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
        acceptsMouseMovedEvents = true
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - views

/// The notch outline: a flat top with small outward flares, rounded lower corners.
struct NotchShape: Shape {
    var bottom: CGFloat = 10
    var flare: CGFloat = 6
    var animatableData: CGFloat { get { bottom } set { bottom = newValue } }

    func path(in r: CGRect) -> Path {
        var p = Path()
        let f = min(flare, r.height / 2), b = min(bottom, r.height / 2, r.width / 4)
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

struct MacIslandView: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(MacIslandState.self) private var state
    let box: MacIslandLookBox
    let open: () -> Void
    let hover: (Bool) -> Void
    let drag: (Bool) -> Void
    let dropped: () -> Void
    let recentre: () -> Void
    @State private var dragging = false

    var body: some View {
        let l = box.look
        ZStack(alignment: .topLeading) {
            Color.clear
            if state.expanded {
                mini(l)
                    .frame(width: l.mini.width, height: l.mini.height)
                    .offset(x: l.mini.minX)
                    .transition(.scale(scale: 0.3, anchor: .top).combined(with: .opacity))
            } else {
                collapsed(l)
                    .transition(.opacity)
            }
        }
        .frame(width: l.size.width, height: l.size.height, alignment: .topLeading)
        .animation(.spring(duration: 0.42, bounce: 0.22), value: state.expanded)
        .preferredColorScheme(.dark)
    }

    // MARK: collapsed

    @ViewBuilder private func collapsed(_ l: MacIslandLook) -> some View {
        let tint = Color(player.tint ?? Rgb(r: 0.56, g: 0.56, b: 0.58)).mix(with: .white, by: 0.35)
        switch l.kind {
        case .notch:
            let h = l.notch.height
            let whole = l.island.union(l.lyric == .zero ? l.island : l.lyric)
            ZStack(alignment: .topLeading) {
                background(l, whole)
                // Cover left of the notch, wave right of it.
                cover(h - 10).position(x: l.island.minX + (l.notch.minX - l.island.minX) / 2 + 3, y: h / 2)
                wave(tint, h).position(x: l.notch.maxX + (l.island.maxX - l.notch.maxX) / 2 - 3, y: h / 2)
                if l.lyric != .zero {
                    let inset: CGFloat = l.side == .below ? 14 : 10
                    lyricLine(width: l.lyric.width - inset * 2)
                        .frame(width: l.lyric.width - inset * 2, height: l.lyric.height)
                        .position(x: l.lyric.midX, y: l.lyric.midY)
                        .contentShape(.rect)
                        .gesture(lyricDrag)
                        .help("拖到刘海左右两侧或岛下方")
                }
            }
            .frame(width: l.size.width, height: l.size.height, alignment: .topLeading)
            .contentShape(NotchShape(bottom: 10, flare: 0).offset(x: whole.minX).size(width: whole.width, height: whole.height))
            .onTapGesture { hover(true) }
        case .hanging:
            HStack(spacing: 8) {
                cover(22)
                lyricLine(width: l.island.width - 22 - 40 - 44)
                wave(tint, 24)
            }
            .padding(.horizontal, 18)
            .padding(.top, 2)
            .frame(width: l.island.width, height: l.island.height)
            .glassEffect(.regular.tint(.black.opacity(0.55)), in: NotchShape(bottom: 14, flare: 7))
            .offset(x: l.island.minX)
            .onTapGesture { hover(true) }
        case .strip:
            HStack(spacing: 7) {
                cover(16)
                lyricLine(width: l.island.width - 16 - 30 - 20)
                wave(Color.primary, l.island.height)
            }
            .padding(.horizontal, 6)
            .frame(width: l.island.width, height: l.island.height)
            .contentShape(.rect)
            .offset(x: l.island.minX)
            .environment(\.colorScheme, .dark)
            .gesture(TapGesture(count: 2).onEnded(recentre).exclusively(before: TapGesture(count: 1).onEnded { hover(true) }).exclusively(before: lyricDrag))
            .help("左右拖动；双击回到中间")
        }
    }

    /// Black around the notch, flowing into dark glass under the lyric with a soft edge.
    @ViewBuilder private func background(_ l: MacIslandLook, _ whole: CGRect) -> some View {
        let shape = NotchShape(bottom: l.side == .below && l.lyric != .zero ? 14 : 10, flare: 6)
        if l.lyric == .zero {
            shape.fill(.black).frame(width: whole.width, height: whole.height).offset(x: whole.minX)
        } else {
            let fade: CGFloat = 54
            // Where black gives way to glass, as fractions across the whole piece.
            let stops: [Gradient.Stop] = {
                switch l.side {
                case .right:
                    let a = (l.island.maxX - whole.minX) / whole.width, b = min(1, a + fade / whole.width)
                    return [.init(color: .black, location: 0), .init(color: .black, location: a), .init(color: .black.opacity(0), location: b)]
                case .left:
                    let a = (l.island.minX - whole.minX) / whole.width, b = max(0, a - fade / whole.width)
                    return [.init(color: .black.opacity(0), location: b), .init(color: .black, location: a), .init(color: .black, location: 1)]
                case .below:
                    return []
                }
            }()
            ZStack {
                Color.clear.glassEffect(.regular.tint(.black.opacity(0.5)), in: shape)
                if l.side == .below {
                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: l.notch.height / whole.height),
                                           .init(color: .black.opacity(0), location: min(1, (l.notch.height + 22) / whole.height))],
                                   startPoint: .top, endPoint: .bottom).clipShape(shape)
                } else {
                    LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing).clipShape(shape)
                }
            }
            .frame(width: whole.width, height: whole.height)
            .offset(x: whole.minX)
        }
    }

    private var lyricDrag: some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { _ in dragging = true; drag(true) }
            .onEnded { _ in dragging = false; dropped() }
    }

    private func cover(_ side: CGFloat) -> some View {
        CoverImage(url: player.current?.artworkUrl ?? "", px: 100, radius: side * 0.24).frame(width: side, height: side)
    }

    private func wave(_ tint: Color, _ h: CGFloat) -> some View {
        Image(systemName: "waveform")
            .font(.system(size: min(15, h * 0.48), weight: .semibold))
            .foregroundStyle(tint)
            .symbolEffect(.variableColor.iterative.dimInactiveLayers, options: .repeating, isActive: player.playing)
            .frame(width: 26)
    }

    /// The sung line with the player page's reading; scrolls along when longer than the room, ends faded.
    @ViewBuilder private func lyricLine(width: CGFloat) -> some View {
        MacIslandLyric(width: max(0, width), size: 13)
    }

    // MARK: mini player

    private func mini(_ l: MacIslandLook) -> some View {
        let top = l.kind == .strip ? state.bar.menuHeight : l.island.height
        let s = player.current
        return VStack(alignment: .leading, spacing: 10) {
            Color.clear.frame(height: max(0, top - 6))
            HStack(spacing: 12) {
                cover(56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s?.title ?? "").font(.system(size: 15, weight: .bold)).lineLimit(1)
                    Text(s?.artist ?? "").font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let s {
                    Button { Task { await model.toggleLike(s) } } label: {
                        Image(systemName: model.liked.contains(s.id) ? "heart.fill" : "heart").font(.system(size: 15))
                    }
                    .buttonStyle(.plain)
                }
            }
            MacIslandLyric(width: 360, size: 14)
                .frame(height: 22)
            MacIslandProgress()
            HStack(spacing: 34) {
                Spacer()
                Button { player.previous() } label: { Image(systemName: "backward.fill") }
                Button { player.toggle() } label: { Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: 22)) }
                Button { player.next() } label: { Image(systemName: "forward.fill") }
                Spacer()
            }
            .font(.system(size: 17))
            .buttonStyle(.plain)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.bottom, 14)
        .background {
            if l.kind == .notch { NotchShape(bottom: 26, flare: 8).fill(.black) }
            else { Color.clear.glassEffect(.regular.tint(.black.opacity(0.55)), in: NotchShape(bottom: 26, flare: 8)) }
        }
        .contentShape(.rect)
        .onTapGesture(perform: open)
        .onHover { if !$0 { hover(false) } }
        .help("点按打开播放页")
    }
}

/// The sung line for the island: reading on the current line, scrolled to follow it when it is too long.
private struct MacIslandLyric: View {
    @Environment(Player.self) private var player
    let width: CGFloat
    let size: CGFloat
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
                        MacReadingLayer(units: Reading.units(line), ink: .white, size: size, weight: .semibold, center: false, position: { p.livePositionMs })
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { natural = $0 }
                    .offset(x: natural > width ? -(natural - width) * min(1, max(0, t * 1.15 - 0.08)) : 0)
                    .id(i)
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                } else {
                    Text(player.current?.title ?? "").font(.system(size: size, weight: .semibold)).lineLimit(1).fixedSize()
                }
            }
            .frame(width: width, alignment: natural > width ? .leading : .center)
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

private struct MacIslandProgress: View {
    @Environment(Player.self) private var player

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let d = max(1, player.durationMs), p = min(d, player.livePositionMs)
            VStack(spacing: 3) {
                GeometryReader { g in
                    Capsule().fill(.white.opacity(0.2))
                        .overlay(alignment: .leading) { Capsule().fill(.white).frame(width: g.size.width * CGFloat(p) / CGFloat(d)) }
                }
                .frame(height: 4)
                HStack {
                    Text(Self.time(p)); Spacer(); Text("-" + Self.time(d - p))
                }
                .font(.system(size: 10).monospacedDigit()).foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    static func time(_ ms: Int) -> String { let s = ms / 1000; return String(format: "%d:%02d", s / 60, s % 60) }
}

// MARK: - menu-bar item

/// The menu-bar item: an icon and the sung line (only the icon while 状态栏态 shows the line itself).
struct MacMenuBarLabel: View {
    @Environment(AppModel.self) private var model
    @Environment(MacIslandState.self) private var state

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "music.note")
        }
    }
}

struct MacMenuBarMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(MacShellState.self) private var shell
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
