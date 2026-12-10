import SwiftUI

enum AppTab: Int, CaseIterable {
    case home, lists, search, me
    var label: String { ["推荐", "歌单", "搜索", "我的"][rawValue] }
    var symbol: String { ["house.fill", "music.note.list", "magnifyingglass", "person.crop.circle.fill"][rawValue] }
}

/// The library: pages under a floating glass tab bar and the play bar (Android LibraryHome).
/// Scrolling down folds the tabs into a small button beside a slimmer play bar.
struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var bars = Bars()
    @State private var tab = AppTab.home
    @State private var seen: Set<AppTab> = [.home]
    @State private var paths: [AppTab: [Route]] = [:]
    /// Landscape (and anything as wide): two panes, the bars side by side (Android LibraryHome).
    @State private var wide = false
    @State private var playerOpen = false
    /// Where the play bar is, in the window: the player page grows out of it and goes back into it.
    @State private var barFrame = CGRect.zero
    /// 单行紧凑: the play bar is the open side (else the tabs are).
    @State private var musicSide = true
    @State private var turned = false

    private var dark: Bool { scheme == .dark }

    private func showPlayer(_ on: Bool) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { playerOpen = on }
    }

    /// The library takes the cover's colour; with 随副歌变色, the sea's, which turns at the chorus.
    private var base: Rgb {
        let plain = dark ? Ambient.darkBase : Ambient.lightBase
        guard player.current != nil, let tint = model.coverTint else { return plain }
        switch model.background {
        case .dynamic, .none: return plain
        case .solid: return Tint.solidSurface(tint, dark: dark, mix: model.mix)
        case .sea:
            let p = player.plan.pair(dark: dark, mix: model.mix)
            return turned ? p.after.color : p.before.color
        }
    }

    var body: some View {
        @Bindable var model = model
        let base = base
        let accent = Color(model.neutralAccent(dark: dark) ?? Tint.accent(model.followAccent ?? Rgb(hex: model.accentColor), base: base, dark: dark))
        ZStack(alignment: .bottom) {
            Group {
                if model.background == .dynamic { BlobBackground(pool: player.pool, dark: dark, moving: player.playing && !model.playerUp) }
                else { Color(base).animation(.easeInOut(duration: 1.3), value: base).ignoresSafeArea() }
            }
            ForEach(AppTab.allCases, id: \.self) { t in
                // A page is made when it is first opened, and kept.
                if seen.contains(t) {
                    Group {
                        if wide { panes(t) } else { stack(t) }
                    }
                    .opacity(t == tab ? 1 : 0).allowsHitTesting(t == tab).accessibilityHidden(t != tab)
                }
            }
            barsView.offset(y: bars.away ? 240 : 0).opacity(bars.away ? 0 : 1)
                .frame(maxHeight: .infinity, alignment: .bottom).ignoresSafeArea(.keyboard)
            SeaWatch(turned: $turned)
        }
        .onGeometryChange(for: Bool.self) { g in
            let w = g.size.width + g.safeAreaInsets.leading + g.safeAreaInsets.trailing, h = g.size.height + g.safeAreaInsets.top + g.safeAreaInsets.bottom
            return (w >= 700 && w > h) || w >= 840
        } action: { wide = $0 }
        .tint(accent)
        .environment(bars)
        .statusBarHidden(model.hideStatusBar || model.wallUp)
        // The page does its own growing out of the bar and back (the system zoom transition left a layer over
        // the page once the bar's song changed, and every tap after that was lost): the cover itself comes and
        // goes without animation.
        .fullScreenCover(isPresented: $playerOpen) {
            PlayerPage(dark: dark, from: barFrame) { showPlayer(false) }
                .environment(model).environment(player)
        }
        .onChange(of: playerOpen) {
            // The library's own motion (the bar's water, the turning record, the cards' light) stops the moment the
            // page starts up, and starts again only once it is fully down: drawn under the moving page, it cost
            // the page its frames.
            if playerOpen { model.playerUp = true; return }
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                if !playerOpen { model.playerUp = false }
            }
        }
        .onOpenURL { if $0.host == "player", player.current != nil { showPlayer(true) } }
        .onChange(of: model.wantsPlayer) { _, on in if on { model.wantsPlayer = false; showPlayer(true) } }
        .onChange(of: model.route) { _, r in
            guard let r else { return }
            model.route = nil
            showPlayer(false)
            paths[tab, default: []].append(r)
        }
        .sideSheet(item: Binding(get: { model.adding.map(SongBatch.init) }, set: { model.adding = $0?.songs })) { AddToListSheet(songs: $0.songs) }
        .sheet(item: $model.login) { LoginPage(platform: $0) }
        .overlay { if !playerOpen { ShareCards() } }
        .overlay(alignment: .top) { Notice() }
        .onChange(of: scenePhase, initial: true) { _, p in
            if p == .active, model.ready { model.importer.noticeClipboard(); Task { await model.importer.opened() } }
        }
        .onChange(of: model.ready) { if model.ready { model.importer.noticeClipboard() } }
    }

    @ViewBuilder private func page(_ t: AppTab) -> some View {
        switch t {
        case .home: HomePage()
        case .lists: PlaylistsPage()
        case .search: SearchPage()
        case .me: MePage()
        }
    }

    /// Portrait: one stack per tab.
    private func stack(_ t: AppTab) -> some View {
        let path = paths[t] ?? []
        let set = { (p: [Route]) in paths[t] = p }
        let nav = Nav(push: { set(path + [$0]) }, replace: { set(Array(path.dropLast()) + [$0]) }, pop: { set(Array(path.dropLast())) })
        return NavigationStack(path: Binding(get: { paths[t] ?? [] }, set: { paths[t] = $0 })) { page(t).songDestinations() }
            .environment(\.nav, nav)
    }

    /// Two panes (Android): the left is where you came from (the tab, or the page before), the right what you
    /// opened. Opening from the left replaces the right; opening from the right moves that page to the left.
    /// 专辑块 is the exception: it covers both panes (Android FullWall), the panes keeping what was under it.
    @ViewBuilder private func panes(_ t: AppTab) -> some View {
        let all = paths[t] ?? [], full = all.last == .wall
        let path = full ? Array(all.dropLast()) : all, n = path.count
        let set = { (p: [Route]) in paths[t] = p }
        let left = Nav(push: { set(Array(path.prefix(max(0, n - 1))) + [$0]) },
                       replace: { r in n >= 2 ? set(Array(path.prefix(n - 2)) + [r]) : set([r]) },
                       pop: { set(Array(path.prefix(max(0, n - 2)))) })
        let right = Nav(push: { set(path + [$0]) }, replace: { set(Array(path.dropLast()) + [$0]) }, pop: { set(Array(path.dropLast())) })
        GeometryReader { g in HStack(spacing: 0) {
            pane(left) { if n >= 2 { RoutePage(route: path[n - 2]) } else { page(t) } }
                .id(n >= 2 ? AnyHashable(path[n - 2]) : AnyHashable(t))
                .frame(width: (g.size.width - 1) * 0.46)
            Rectangle().fill(.primary.opacity(0.08)).frame(width: 1).padding(.vertical, 24)
            ZStack {
                if let r = path.last {
                    pane(right) { RoutePage(route: r).toolbar { ToolbarItem(placement: .topBarLeading) { Button("返回", systemImage: "chevron.left") { Haptics.tick(); right.pop() } } } }
                        .id(AnyHashable(r))
                        .transition(.asymmetric(insertion: .modifier(active: PaneIn(k: 1), identity: PaneIn(k: 0)), removal: .opacity))
                } else { EmptyPane() }
            }
            .frame(maxWidth: .infinity)
            .animation(.compose(0.9, 380), value: path.last)
        }
        .overlay {
            if full {
                let back = Nav(push: { set(all + [$0]) }, replace: { set(path + [$0]) }, pop: { set(path) })
                pane(back) { RoutePage(route: .wall).toolbar { ToolbarItem(placement: .topBarLeading) { Button("返回", systemImage: "chevron.left") { Haptics.tick(); back.pop() } } } }
                    .transition(.opacity.combined(with: .scale(scale: 1.04)))
            }
        }
        .animation(.compose(0.9, 380), value: full)
        }
    }

    /// One pane: its own bars; whatever is pushed in it goes to `nav` instead of stacking here.
    private func pane<P: View>(_ nav: Nav, @ViewBuilder _ root: () -> P) -> some View {
        NavigationStack(path: Binding(get: { [Route]() }, set: { for r in $0 { nav.push(r) } })) { root().songDestinations() }
            .environment(\.nav, nav)
    }

    private func select(_ t: AppTab) {
        if t != tab { Haptics.tick() }
        seen.insert(t)
        withAnimation(.compose(0.9, 500)) { tab = t }
        bars.settle(0)
    }

    private var barsView: some View {
        GeometryReader { g in
            let full = g.size.width
            Group {
                switch model.barLayout {
                case .split: splitBars(full)
                case .merged: mergedBars(full)
                case .compact: compactBars(full)
                }
            }
            .frame(width: full, height: g.size.height, alignment: .bottomLeading)
        }
        .frame(height: barsHeight)
        .frame(maxWidth: wide ? 900 : .infinity)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .animation(.compose(0.7, 400), value: player.current == nil)
        .animation(.compose(0.7, 400), value: model.barLayout)
        .onChange(of: model.barsPinned || model.barLayout == .compact, initial: true) { _, on in bars.pinned = on }
    }

    private var barsHeight: CGFloat {
        switch model.barLayout {
        case .split: wide ? 64 : 140
        case .merged: wide || player.current == nil ? 64 : 124
        case .compact: 60
        }
    }

    /// The play bar; the player page grows out of where it is.
    private func miniBar(chrome: Bool, inner: Bool = false) -> some View {
        MiniPlayer(chrome: chrome, inner: inner) { showPlayer(true) }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { barFrame = $0 }
    }

    /// The tab bar (`width` wide), or at k = 1 only the chosen tab's icon, which opens it again.
    private func tabsPiece(_ k: CGFloat, width: CGFloat, size: CGFloat, reopen: @escaping () -> Void) -> some View {
        ZStack {
            TabsBar(tab: tab, select: select).frame(width: width).opacity(max(0, 1 - k * 2.2)).allowsHitTesting(k < 0.5)
            Button { Haptics.tick(); reopen() } label: {
                Image(systemName: tab.symbol).font(.system(size: 21)).foregroundStyle(.tint).frame(width: size, height: size).contentShape(.circle)
            }
            .buttonStyle(.plain).opacity(max(0, (k - 0.5) * 2)).allowsHitTesting(k >= 0.5)
            .accessibilityLabel("展开标签栏").accessibilityHidden(k < 0.5)
        }
    }

    /// 上下分布: the play bar over the tab bar, two glasses; folded, the chosen tab's icon and the play bar in one row.
    /// Landscape: the tab bar takes its share and the play bar sits beside it.
    private func splitBars(_ full: CGFloat) -> some View {
        let f = bars.fold
        let mix = { (a: CGFloat, b: CGFloat) -> CGFloat in a + (b - a) * f }
        let tabsW = wide ? min(full * 0.42, 380) : full
        return ZStack(alignment: .bottomLeading) {
            tabsPiece(f, width: tabsW, size: 56) { bars.settle(0) }
                .frame(width: mix(tabsW, 56), height: mix(64, 56))
                .clipShape(.capsule)
                .glassEffect(.regular.interactive(), in: .capsule)
            if player.current != nil {
                let start = wide ? mix(tabsW + 10, 66) : mix(0, 66)
                miniBar(chrome: true)
                    .frame(width: max(56, full - start), height: mix(64, 56))
                    .padding(.leading, start)
                    .padding(.bottom, wide ? 0 : mix(76, 0))
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
    }

    /// 合并: the same two rows in one glass with no gap between them; folds as 上下分布 does, into one capsule.
    /// The play bar keeps a frame of its own inside it, in the bar's 外观 (玻璃 / 纯色, the water). With nothing
    /// playing the glass folds into a ball around the chosen tab's icon.
    private func mergedBars(_ full: CGFloat) -> some View {
        let f = bars.fold, playing = player.current != nil
        let mix = { (a: CGFloat, b: CGFloat) -> CGFloat in a + (b - a) * f }
        let tabsW = wide && playing ? min(full * 0.42, 380) : full
        let height = wide || !playing ? mix(64, 56) : mix(124, 56)
        let lead = wide ? mix(tabsW, 56) : mix(0, 56)
        let inset: CGFloat = 4
        return ZStack(alignment: .bottomLeading) {
            tabsPiece(f, width: tabsW, size: 56) { bars.settle(0) }
                .frame(width: mix(tabsW, 56), height: mix(64, 56))
                .clipShape(.capsule)
            if playing {
                miniBar(chrome: false, inner: true)
                    .frame(width: max(48, full - lead - inset * 2), height: (wide ? mix(64, 56) : mix(60, 56)) - inset * 2)
                    .padding(.leading, lead + inset)
                    .padding(.bottom, (wide ? 0 : mix(64, 0)) + inset)
                    .transition(.opacity)
            }
        }
        .frame(width: playing ? full : mix(full, 56), height: height, alignment: .bottomLeading)
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: wide || !playing ? height / 2 : mix(30, 28), style: .continuous))
    }

    /// 单行紧凑: one row, one side open at a time. Tapping the closed side opens it and closes the other: the tabs
    /// become the chosen tab's icon, the play bar its cover. Open, the play bar opens the player page.
    private func compactBars(_ full: CGFloat) -> some View {
        let playing = player.current != nil
        let k: CGFloat = playing && musicSide ? 1 : 0
        let row: CGFloat = 60, gap: CGFloat = 8
        let tabsW = playing ? full - row - gap : full
        let tw = tabsW + (row - tabsW) * k
        return ZStack(alignment: .bottomLeading) {
            tabsPiece(k, width: tabsW, size: row) { withAnimation(.compose(0.62, 340)) { musicSide = false } }
                .frame(width: tw, height: row)
                .clipShape(.capsule)
                .glassEffect(.regular.interactive(), in: .capsule)
            if playing {
                ZStack(alignment: .leading) {
                    miniBar(chrome: false)
                        .frame(width: full - row - gap, height: row)
                        .opacity(k).allowsHitTesting(k > 0.5)
                    if let s = player.current {
                        Button { Haptics.tick(); withAnimation(.compose(0.62, 340)) { musicSide = true } } label: {
                            TurningCover(url: s.artworkUrl).frame(width: 42, height: 42).padding(9).contentShape(.circle)
                        }
                        .buttonStyle(.plain)
                        .opacity(1 - k).allowsHitTesting(k < 0.5)
                        .accessibilityLabel("展开播放条").accessibilityHidden(k > 0.5)
                    }
                }
                .frame(width: full - tw - gap, height: row, alignment: .leading)
                .clipShape(.capsule)
                .modifier(BarChrome(shape: Capsule()))
                .padding(.leading, tw + gap)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        }
    }
}

/// The right pane before anything is opened.
private struct EmptyPane: View {
    var body: some View {
        VStack(spacing: 10) {
            CatIdle().frame(width: 96, height: 96)
            Text("点开左边的内容，会在这里显示").font(.system(size: 13)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A page coming into the right pane: from a third of the way out, fading in.
private struct PaneIn: ViewModifier {
    let k: CGFloat
    func body(content: Content) -> some View {
        content.visualEffect { e, g in e.offset(x: g.size.width / 3 * k) }.opacity(1 - k)
    }
}

/// Reads the clock for the library's colour, so the pages are not made again four times a second.
private struct SeaWatch: View {
    @Environment(Player.self) private var player
    @Binding var turned: Bool

    var body: some View {
        let now = player.plan.covered(player.positionMs) > 0.5
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true).onChange(of: now, initial: true) { turned = now }
    }
}

/// Four tabs with a lens under the chosen one (the numbers are LiquidBottomTabs'): pressed, it swells to
/// 70/56 on a loose spring; dragged, it stretches with its speed, and the bar leans after the finger.
private struct TabsBar: View {
    @Environment(AppModel.self) private var model
    let tab: AppTab
    let select: (AppTab) -> Void
    @State private var value: CGFloat?
    @State private var pressed = false
    @State private var speed: CGFloat = 0
    @State private var lean: CGFloat = 0
    @State private var over: Int?

    var body: some View {
        GeometryReader { g in
            let w = (g.size.width - 8) / 4
            let x = value ?? CGFloat(tab.rawValue)
            let v = speed / 10, swell: CGFloat = pressed ? 70.0 / 56 : 1
            let near = over ?? tab.rawValue
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(pressed ? 0.05 : 0.1))
                    .overlay { Capsule().strokeBorder(.primary.opacity(pressed ? 0.22 : 0), lineWidth: 1) }
                    .frame(width: w, height: 56)
                    .scaleEffect(x: swell / (1 - min(0.2, max(-0.2, v * 0.75))), y: swell * (1 - min(0.2, max(-0.2, abs(v) * 0.25))))
                    .offset(x: x * w)
                    .animation(.compose(0.6, 250), value: pressed)
                    .animation(.compose(0.5, 300), value: speed)
                    .animation(value == nil ? .compose(0.62, 380) : .interactiveSpring(response: 0.12, dampingFraction: 0.9), value: x)
                HStack(spacing: 0) {
                    ForEach(AppTab.allCases, id: \.self) { t in
                        VStack(spacing: 2) {
                            Image(systemName: t.symbol).font(.system(size: 20)).frame(height: 24)
                            Text(t.label).font(.system(size: 11, weight: .medium))
                        }
                        // Under 无 the lens alone marks the tab: a grey tint would leave it fainter than the others.
                        .foregroundStyle(t.rawValue == near && model.background != .none ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        .scaleEffect(pressed && t.rawValue == near ? 1.2 : 1)
                        .animation(.compose(0.6, 250), value: pressed && t.rawValue == near)
                        .frame(width: w, height: 56)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(t == tab ? [.isButton, .isSelected] : .isButton)
                        .accessibilityAction { select(t) }
                    }
                }
            }
            .padding(4)
            .offset(x: lean)
            .scaleEffect(pressed ? 1 + 16 / max(1, g.size.width) : 1)
            .animation(.compose(0.6, 300), value: pressed)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { d in
                    if !pressed { pressed = true; Haptics.tick() }
                    guard value != nil || abs(d.translation.width) > 10 else { return }
                    // A drag carries the lens from where it is; past an end it resists.
                    let raw = CGFloat(tab.rawValue) + d.translation.width / w
                    let at = raw < 0 ? raw * 0.15 : raw > 3 ? 3 + (raw - 3) * 0.15 : raw
                    value = at
                    speed = d.velocity.width / w / 3
                    let f = min(1, max(-1, d.translation.width / g.size.width))
                    lean = 4 * (f < 0 ? -1 : 1) * (1 - pow(1 - abs(f), 2))
                    let i = min(3, max(0, Int(at.rounded())))
                    if i != over { if over != nil { Haptics.tick() }; over = i }
                }
                .onEnded { d in
                    let dragged = value != nil
                    let i = dragged ? min(3, max(0, Int((value ?? 0).rounded())))
                        : min(3, max(0, Int((d.startLocation.x - g.frame(in: .global).minX - 4) / w)))
                    withAnimation(.compose(0.6, 300)) { lean = 0 }
                    value = nil
                    over = nil
                    speed = 0
                    pressed = false
                    if dragged { Haptics.confirm() }
                    if let t = AppTab(rawValue: i) { select(t) }
                })
        }
        .frame(height: 64)
    }
}

/// Short messages from the app or the player, gone after three seconds.
struct Notice: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    private var text: String? { model.error ?? player.message }

    var body: some View {
        ZStack {
            if let text {
                Text(text).font(.subheadline).padding(.horizontal, 16).padding(.vertical, 10)
                    .glassEffect(.regular, in: .capsule).padding(.horizontal, 20)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: text) {
                        try? await Task.sleep(for: .seconds(3))
                        if Task.isCancelled { return }
                        model.error = nil
                        player.message = nil
                    }
            }
        }
        .animation(.snappy, value: text)
    }
}

/// The play bar: a turning cover, the song (or the line being sung) and two buttons. Swipe sideways
/// for the next or the last song, up (or tap) for the player.
/// The play bar's look, on whatever shape holds it: 播放条外观 纯色 (颜色一, turning to 颜色二 with 随副歌变色;
/// black without a cover) or glass tinted by the cover, with the 纯色 family's ripple under it.
struct BarChrome<S: Shape>: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(\.colorScheme) private var scheme
    @AppStorage("island.solid") private var solid = false
    let shape: S
    var on = true
    /// A frame inside a glass the bars share (合并): the 外观 without a second glass, and a hairline edge.
    var inner = false

    func body(content: Content) -> some View {
        if on && inner {
            content
                .foregroundStyle(solidField.map { $0.ink == .white ? Color.white : Color.black } ?? (solid ? .white : .primary))
                .background {
                    if solid { shape.fill(solidField.map { Color($0.color) } ?? .black) }
                    else if model.background.solidFamily { Ripple(color: water, theme: base, moving: player.playing && !model.playerUp).clipShape(shape) }
                    else { shape.fill(Color(base.mixed(model.coverTint ?? base, 0.32)).opacity(0.55)) }
                }
                .overlay { if !solid { shape.stroke(.primary.opacity(0.1), lineWidth: 0.5) } }
                .animation(.easeInOut(duration: 0.9), value: model.coverTint)
        } else if on {
            content
                .foregroundStyle(solidField.map { $0.ink == .white ? Color.white : Color.black } ?? (solid ? .white : .primary))
                .background {
                    if solid { shape.fill(solidField.map { Color($0.color) } ?? .black).shadow(color: .black.opacity(0.18), radius: 10, y: 3) }
                    else if model.background.solidFamily { Ripple(color: water, theme: base, moving: player.playing && !model.playerUp).clipShape(shape) }
                }
                .glassEffect(solid ? .identity : .regular.tint(Color(base.mixed(model.coverTint ?? base, 0.32)).opacity(0.5)), in: shape)
                .animation(.easeInOut(duration: 0.9), value: model.coverTint)
        } else {
            content
        }
    }

    private var base: Rgb { scheme == .dark ? Ambient.darkBase : Ambient.lightBase }
    /// The 纯色 bar's colour, by the same rule as the library and the player page.
    private var solidField: SeaField? {
        guard solid, let tint = model.coverTint else { return nil }
        guard model.background == .sea, player.plan.first != nil else { return Tint.render(tint, dark: scheme == .dark, mix: model.mix) }
        let pair = player.plan.pair(dark: scheme == .dark, mix: model.mix), k = player.plan.covered(player.positionMs)
        return SeaField(color: pair.before.color.mixed(pair.after.color, k), ink: k < 0.5 ? pair.before.ink : pair.after.ink)
    }
    private var water: Rgb { model.background == .sea ? player.plan.first ?? base : player.tint ?? base }
}

struct MiniPlayer: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    /// Its own capsule; without, it sits in a glass the bars share (合并, 单行紧凑).
    var chrome = true
    /// In 合并: a frame of its own inside the shared glass, in the bar's 外观.
    var inner = false
    let open: () -> Void
    @State private var strip: CGFloat = 0
    @State private var axis = 0
    @State private var crossed = false
    @State private var turned = 0.0
    @State private var since: Date?
    @State private var lift: CGFloat = 0
    @State private var held = false

    var body: some View {
        HStack(spacing: 0) {
            GeometryReader { g in
                let w = g.size.width
                ZStack {
                    if strip < 0, let s = player.neighbour(1) { track(s, live: false).offset(x: strip + w) }
                    if strip > 0, let s = player.neighbour(-1) { track(s, live: false).offset(x: strip - w) }
                    if let s = player.current { track(s, live: true).offset(x: strip) }
                }
                .frame(width: w, height: g.size.height)
                .clipped()
                .contentShape(.rect)
                .onTapGesture { Haptics.confirm(); open() }
                .highPriorityGesture(drag(w))
                .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in if !held { held = true } }.onEnded { _ in held = false })
            }
            Button { Haptics.confirm(); player.toggle() } label: {
                Image(systemName: player.playing || (player.loading && player.willPlay) ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace)).frame(width: 44, height: 44).contentShape(.rect)
            }
            .accessibilityLabel(player.playing ? "暂停" : "播放")
            Button { Haptics.tick(); player.next() } label: { Image(systemName: "forward.fill").frame(width: 44, height: 44).contentShape(.rect) }
                .accessibilityLabel("下一首")
        }
        .font(.system(size: 19))
        .buttonStyle(PressGlow())
        .padding(.horizontal, 11)
        .modifier(BarChrome(shape: Capsule(), on: chrome || inner, inner: inner))
        // The bar itself gives: it leans and stretches after the finger, and swells under it.
        .scaleEffect(x: (held ? 1.02 : 1) + abs(strip) / 6000, y: (held ? 1.035 : 1) - abs(strip) / 9000)
        .offset(x: axis == 1 ? strip * 0.05 : 0, y: lift)
        .animation(.compose(0.5, 320), value: held)
        .animation(.compose(0.55, 320), value: axis)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "打开播放页", open)
        .onChange(of: player.playing, initial: true) { _, on in
            if on { since = Date() } else if let s = since { turned += Date().timeIntervalSince(s) * 30; since = nil }
        }
    }

    private func track(_ song: Song, live: Bool) -> some View {
        HStack(spacing: 12) {
            // The record turns while playing (once in twelve seconds) and stops where it is.
            TimelineView(.animation(minimumInterval: nil, paused: !live || since == nil || model.playerUp)) { t in
                Cover(url: song.artworkUrl, px: 150, radius: 21).frame(width: 42, height: 42)
                    .rotationEffect(.degrees(live ? turned + (since.map { t.date.timeIntervalSince($0) * 30 } ?? 0) : 0))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(song.title).font(.system(size: 16, weight: .semibold))
                if live, model.barLyrics, !player.lyrics.lines.isEmpty { BarLyric() }
                else { Text(song.artist).font(.system(size: 12)).opacity(0.65) }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    private func drag(_ w: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { d in
                if axis == 0 { axis = abs(d.translation.width) >= abs(d.translation.height) ? 1 : 2 }
                if axis == 1 {
                    // No song on that side: the strip resists instead of following.
                    let free = player.neighbour(d.translation.width < 0 ? 1 : -1) != nil
                    strip = free ? d.translation.width : d.translation.width * 0.25
                    let past = free && abs(d.translation.width) > w * 0.28
                    if past != crossed { crossed = past; if past { Haptics.threshold() } else { Haptics.tick() } }
                } else if axis == 2 {
                    let y = d.translation.height
                    lift = y < 0 ? y * 0.5 : y * 0.15
                    let past = y < -36
                    if past != crossed { crossed = past; if past { Haptics.threshold() } else { Haptics.tick() } }
                }
            }
            .onEnded { d in
                let was = axis
                axis = 0
                held = false
                let passed = crossed
                crossed = false
                if was == 2 {
                    if passed || d.velocity.height < -350 { open() }
                    withAnimation(.compose(0.55, 320)) { lift = 0 }
                    return
                }
                let free = player.neighbour(strip < 0 ? 1 : -1) != nil
                // Past the mark, or thrown that way; thrown back, it stays.
                let thrown = abs(d.velocity.width) > 350
                let go = free && abs(strip) > 12 && (thrown ? d.velocity.width * strip > 0 : passed)
                guard go else { withAnimation(.compose(0.55, 320)) { strip = 0 }; return }
                let next = strip < 0
                Haptics.confirm()
                withAnimation(.compose(0.8, 420), completionCriteria: .logicallyComplete) { strip = next ? -w : w } completion: {
                    // The neighbour becomes the current song where it already is.
                    strip = 0
                    if next { player.next() } else { player.skipBack() }
                }
            }
    }
}

/// The song's cover as a record: it turns while playing (once in twelve seconds) and stops where it is.
struct TurningCover: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    let url: String
    @State private var turned = 0.0
    @State private var since: Date?

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: since == nil || model.playerUp)) { t in
            Cover(url: url, px: 150, radius: 21)
                .rotationEffect(.degrees(turned + (since.map { t.date.timeIntervalSince($0) * 30 } ?? 0)))
        }
        .onChange(of: player.playing, initial: true) { _, on in
            if on { since = Date() } else if let s = since { turned += Date().timeIntervalSince(s) * 30; since = nil }
        }
    }
}

/// The line being sung, its sung words at full ink.
private struct BarLyric: View {
    @Environment(Player.self) private var player

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !player.playing)) { _ in
            let pos = player.livePositionMs, i = player.lyrics.index(at: pos + Reading.leadMs)
            if i >= 0 { Self.text(player.lyrics.lines[i], pos).font(.system(size: 12, weight: .semibold)) } else { Text("…").font(.system(size: 12)) }
        }
    }

    private static func text(_ line: LyricLine, _ pos: Int) -> Text {
        var out = AttributedString()
        if line.words.isEmpty {
            let p = min(1, max(0, Double(pos - line.startMs) / Double(max(1, line.endMs - line.startMs))))
            let cut = Int(Double(line.text.count) * p)
            out = AttributedString(String(line.text.prefix(cut)))
            var rest = AttributedString(String(line.text.dropFirst(cut)))
            rest.foregroundColor = .primary.opacity(0.5)
            out += rest
        }
        for w in line.words {
            var part = AttributedString(w.text)
            if pos < w.startMs { part.foregroundColor = .primary.opacity(0.5) }
            out += part
        }
        return Text(out)
    }
}

/// Water in the play bar. Android's follows the sound; AVPlayer gives no samples, so this keeps the
/// same three drifting waves at a steady height while playing.
private struct Ripple: View {
    let color: Rgb
    let theme: Rgb
    let moving: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !moving)) { time in
            Canvas { c, size in
                let t = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
                let water = size.height * 0.6, high = moving ? size.height * 0.11 : 0.2, drift = 0.22 * sin(t * 0.17), tau = 2 * Double.pi
                var p = Path()
                p.move(to: CGPoint(x: 0, y: size.height))
                for k in 0...48 {
                    let x = Double(k) / 48
                    let y = 0.58 * sin(x * tau * 1.10 - t * 0.72 + drift) + 0.29 * sin(x * tau * 2.25 + t * 0.49 - drift) + 0.13 * sin(x * tau * 3.65 - t * 0.31 + 0.8)
                    p.addLine(to: CGPoint(x: size.width * x, y: water - y * high))
                }
                p.addLine(to: CGPoint(x: size.width, y: size.height))
                p.closeSubpath()
                c.fill(p, with: .linearGradient(Gradient(colors: [Color(color).opacity(0.95), Color(theme)]),
                                                startPoint: CGPoint(x: 0, y: water - size.height * 0.15), endPoint: CGPoint(x: 0, y: size.height)))
            }
        }
    }
}

struct Cover: View {
    let url: String
    var px = 300
    var radius: CGFloat = 10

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

extension View {
    func songDestinations() -> some View {
        navigationDestination(for: Route.self) { RoutePage(route: $0) }
    }
}

/// The page a route opens.
struct RoutePage: View {
    @Environment(AppModel.self) private var model
    let route: Route
    var body: some View {
        switch route {
        case .artist(let name, let id): ArtistPage(name: name, id: id)
        case .album(let a): AlbumPage(album: a)
        case .wall: AlbumWallPage()
        case .gs(let id): GsListPage(id: id)
        case .imports: ImportPage()
        case .charts(let kind): ChartsPage(kind: kind)
        case .playlist(let p): PlatformList(playlist: p)
        case .page(let p): PlaylistPage(playlist: p)
        case .daily: SongListPage(title: "每日推荐", songs: model.daily)
        case .history: HistoryPage()
        case .accounts: AccountsPage()
        case .providers: ProvidersPage().barsPage().navigationTitle("自定义音源").navigationBarTitleDisplayMode(.inline)
        case .appIcons: AppIconPage()
        case .session(let id): if let s = model.importer.sessions.first(where: { $0.id == id }) { SessionPage(session: s) }
        case .record(let id): RecordPage(gsId: id)
        }
    }
}
