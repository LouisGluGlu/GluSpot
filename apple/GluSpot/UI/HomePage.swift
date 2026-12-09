import SwiftUI

/// Which platform a block comes from.
struct PlatformTag: View {
    let account: String
    var body: some View {
        Text(account == "local" ? "GluSpot" : account.hasPrefix("qq:") ? "QQ 音乐" : "网易云").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(account == "local" ? Brand.gluspot : account.hasPrefix("qq:") ? Brand.qq : Brand.netease, in: .rect(cornerRadius: 6))
    }
}

/// 推荐: blocks from the signed-in account and this phone, in the user's order. Hold one to edit.
struct HomePage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    #if os(iOS)
    @Environment(Bars.self) private var bars
    #endif
    @State private var editor = BlockEditor()
    @State private var scroll = ScrollPosition(edge: .top)
    @State private var offset: CGFloat = 0
    @State private var view = CGRect.zero
    @Environment(\.nav) private var nav
    #if os(macOS)
    @AppStorage("mac.home.cell2") private var macCell = 130.0
    #endif

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5...10: "早上好"
        case 11...13: "中午好"
        case 14...17: "下午好"
        default: "晚上好"
        }
    }

    var body: some View {
        GeometryReader { g in
            let width = Self.width(g.size.width)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    header
                    if model.ready, model.account == nil {
                        Button("登录网易云音乐") { model.loginOpen = true }.buttonStyle(.glassProminent).controlSize(.large)
                    }
                    BlockGrid(editor: editor, specs: specs, cols: cols(width), width: width,
                              resize: { id, w, h in model.change(id) { $0.w = w; $0.h = h } },
                              remove: { id in model.sections.removeAll { $0.id == id } },
                              extra: { chip($0.id) }) { block($0.id, width) }
                    if editor.editing { addList }
                }
                .frame(width: width)
                .padding(.top, 8)
                .padding(.bottom, editor.editing ? 140 : 12)
                .frame(maxWidth: .infinity)
                .background { Color.clear.contentShape(.rect)
                    .onTapGesture { if editor.editing { finish() } }
                    .onLongPressGesture(minimumDuration: 0.5) { if !editor.editing { Haptics.lift(); withAnimation(.compose(0.7, 300)) { editor.editing = true } } }
                }
            }
            .scrollPosition($scroll)
            .scrollDisabled(editor.dragging != nil || editor.resizing != nil)
            .scrollIndicators(.hidden)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in offset = y }
            .barsPage()
            .refreshable { await model.refresh() }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { view = $0 }
        .overlay { CarriedBlock(editor: editor) { block($0, Self.width(view.width)) } }
        .overlay(alignment: .bottom) { if editor.editing { tray.transition(.move(edge: .bottom).combined(with: .opacity)) } }
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: editor.editing) { _, on in withAnimation(.compose(0.9, 260)) { bars.away = on } }
        #endif
        .onAppear { editor.onMove = { model.move($0, onto: $1) } }
        .onDisappear { if editor.editing { finish() } }
        .task(id: editor.dragging) { await edgeScroll() }
    }

    /// The phone's column of blocks; a Mac window gives them room to a comfortable reading width.
    private static func width(_ room: CGFloat) -> CGFloat {
        #if os(iOS)
        max(120, min(room, 560) - 32)
        #else
        max(120, min(room - 48, 1180))
        #endif
    }

    private var specs: [BlockSpec] { model.liveSections.map { BlockSpec(id: $0.id, w: $0.w, h: $0.h, full: $0.list) } }

    private func finish() { Haptics.tick(); withAnimation(.compose(0.8, 300)) { editor.editing = false } }

    /// Near the top or bottom the page scrolls under the carried block.
    private func edgeScroll() async {
        while editor.dragging != nil, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(16))
            let up = (view.minY + 130 - editor.pointer.y) / 96, down = (editor.pointer.y - (view.maxY - 96)) / 96
            let speed = up > 0 ? -min(1, up) * 11 : down > 0 ? min(1, down) * 11 : 0
            if speed != 0, editor.lifted { scroll.scrollTo(y: max(0, offset + speed)); editor.hover() }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(greeting).font(.system(size: 32, weight: .bold))
                Spacer()
                if editor.editing { Button("完成") { finish() }.font(.system(size: 17, weight: .semibold)).transition(.scale.combined(with: .opacity)) }
                #if os(macOS)
                // No long press on a mouse by habit: the way into editing stays in sight.
                if !editor.editing {
                    Button { Haptics.lift(); withAnimation(.compose(0.7, 300)) { editor.editing = true } } label: { Label("编辑首页", systemImage: "square.grid.2x2") }
                        .buttonStyle(.glass).help("排列、缩放、添加或移除卡片（也可以长按卡片）")
                }
                #endif
            }
            .frame(height: 44)
            if let a = model.account {
                HStack(spacing: 6) {
                    Cover(url: a.avatarUrl, px: 100, radius: 12).frame(width: 24, height: 24)
                    Text("网易云 · \(a.nickname)").font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                    if let q = model.qqAccount {
                        Cover(url: q.avatarUrl, px: 100, radius: 12).frame(width: 24, height: 24).padding(.leading, 6)
                        Text("QQ · \(q.nickname)").font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                    } else {
                        Spacer(minLength: 0)
                        Button("+ QQ 音乐") { model.login = .qq }.font(.system(size: 13))
                    }
                }
            }
        }
        .padding(.horizontal, 4)
    }

    private var tray: some View {
        @Bindable var model = model
        return VStack(spacing: 8) {
            Text(Self.trayTitle).font(.system(size: 12)).foregroundStyle(.secondary)
            #if os(iOS)
            Picker("列数", selection: $model.homeCols.animation(.compose(0.82, 420))) { ForEach(Self.colChoices, id: \.self) { Text("\($0) 列").tag($0) } }
                .pickerStyle(.segmented)
            #else
            Picker("卡片大小", selection: $macCell.animation(.compose(0.82, 420))) { Text("小").tag(110.0); Text("中").tag(130.0); Text("大").tag(160.0) }
                .pickerStyle(.segmented).labelsHidden().frame(width: 260)
            #endif
        }
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 28, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    #if os(iOS)
    private static let colChoices = [2, 3, 4]
    private static let trayTitle = "列数"
    /// The phone's chosen number of columns.
    private func cols(_ width: CGFloat) -> Int { model.homeCols }
    #else
    private static let trayTitle = "卡片大小"
    /// A Mac window is far wider than a phone: the cells keep a card's size and the window takes as many
    /// columns as fit (at least the phone's four), so a 4×2 block reads as on the phone, not stretched.
    private func cols(_ width: CGFloat) -> Int { max(4, Int((width + 12) / (macCell + 12))) }
    #endif

    @ViewBuilder private var addList: some View {
        let add = model.addableSections
        if !add.isEmpty {
            Text("添加卡片").font(.system(size: 20, weight: .bold)).padding(.top, 16)
            ForEach(add) { s in
                Button { Haptics.confirm(); withAnimation(.compose(0.82, 420)) { model.sections.append(s) } } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "plus").font(.system(size: 17, weight: .bold)).foregroundStyle(.tint)
                        PlatformTag(account: s.account)
                        Text(s.name).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 10)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private func chip(_ id: String) -> some View {
        if let s = model.sections.first(where: { $0.id == id }), s.list {
            Button(s.layout == "grid" ? "向下展开" : "横向滑动") {
                Haptics.detent()
                withAnimation(.compose(0.82, 420)) { model.change(id) { $0.layout = $0.layout == "grid" ? "row" : "grid" } }
            }
            .font(.system(size: 12)).foregroundStyle(.black).buttonStyle(.plain)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color(white: 0.92).opacity(0.94), in: .capsule).shadow(radius: 2).padding(8)
        }
    }

    /// Letting go of a block that was held is not a tap on it.
    private func tap(_ run: () -> Void) { if !editor.editing { run() } }
    private func push(_ r: Route) { if let nav { nav.push(r) } else { model.open(r) } }

    // MARK: blocks

    @ViewBuilder private func block(_ id: String, _ width: CGFloat) -> some View {
        if let s = model.sections.first(where: { $0.id == id }) {
            let cell = (width - 12 * CGFloat(cols(width) - 1)) / CGFloat(cols(width))
            switch s.kind {
            case .daily:
                FeatureCard(title: "每日推荐", subtitle: "根据你的口味，每天 6:00 更新", plain: (Rgb(r: 1, g: 0.36, b: 0.478), Rgb(r: 0.69, g: 0.188, b: 0.43)),
                            mark: "网", arts: Array(model.daily.map(\.artworkUrl).filter { !$0.isEmpty }.prefix(5))) { tap { push(.daily) } }
            case .fm:
                FeatureCard(title: "网易云漫游", subtitle: "风格：\(model.roamMode.label)", plain: (Rgb(r: 0.227, g: 0.482, b: 0.835), Rgb(r: 0.106, g: 0.165, b: 0.42)),
                            mark: "网", arts: Array(model.roamNext.map(\.artworkUrl).filter { !$0.isEmpty }.prefix(5))) { tap { Task { await model.playRoam() } } }
            case .songChart:
                let top = model.charts.songs[model.charts.song] ?? []
                FeatureCard(title: "歌曲排行榜", subtitle: top.isEmpty ? "网易云 · QQ 音乐 · 酷狗 综合排名" : top.prefix(3).map(\.song.title).joined(separator: " · "),
                            plain: (Rgb(hex: 0xFF7A45), Rgb(hex: 0xC2185B)), mark: "G", arts: Array(top.prefix(6).map(\.song.artworkUrl).filter { !$0.isEmpty }.prefix(5))) { tap { model.open(.charts("songs")) } }
                    .task { await model.charts.loadSongs(model, model.charts.song) }
            case .artistChart:
                let top = model.charts.artists[model.charts.region] ?? []
                FeatureCard(title: "歌手排行榜", subtitle: top.isEmpty ? "网易云 · QQ 音乐 · 酷狗 综合排名" : top.prefix(3).map(\.name).joined(separator: " · "),
                            plain: (Rgb(hex: 0x7B4BFF), Rgb(hex: 0x2B1F7A)), mark: "G", arts: Array(top.prefix(6).map(\.avatar).filter { !$0.isEmpty }.prefix(5))) { tap { model.open(.charts("artists")) } }
                    .task { await model.charts.loadArtists(model, model.charts.region) }
            case .qqRoam:
                FeatureCard(title: "QQ 音乐漫游", subtitle: "风格：猜你喜欢", plain: (Rgb(r: 0.192, g: 0.761, b: 0.486), Rgb(r: 0.075, g: 0.42, b: 0.271)),
                            mark: "Q", arts: []) { tap { Task { await model.playQqRoam() } } }
            case .playlist:
                PinnedCard(section: s) { tap { push(.page((model.playlists + model.qqPlaylists).first { $0.id == s.ref } ?? Playlist(id: s.ref, title: s.title, artworkUrl: s.art, trackCount: 0, owned: false))) } }
            case .recommended:
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("推荐歌单").font(.system(size: 20, weight: .bold))
                        PlatformTag(account: s.account)
                        Spacer()
                        if !editor.editing {
                            Button { Haptics.tick(); Task { await model.shuffleRecommended() } } label: {
                                Label("换一批", systemImage: "arrow.clockwise").font(.system(size: 14))
                                    .symbolEffect(.rotate, isActive: model.recommendedLoading)
                            }
                        }
                    }
                    covers(model.recommended, s, width, cell, art: \.artworkUrl, title: \.title, sub: { "\($0.trackCount) 首" }) { p in tap { push(.page(p)) } }
                }
                .padding(.top, 12)
            case .recent, .again:
                let songs = s.kind == .recent ? Array(player.history.entries.prefix(20).map(\.song)) : player.history.again
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) { Text(s.name).font(.system(size: 20, weight: .bold)); PlatformTag(account: "local") }
                    if songs.isEmpty {
                        Text("播放过的歌曲将显示在这里").font(.system(size: 13)).foregroundStyle(.secondary).padding(.vertical, 8)
                    } else {
                        covers(songs, s, width, cell, art: \.artworkUrl, title: \.title, sub: \.artist) { song in
                            tap { player.play(songs, at: songs.firstIndex(of: song) ?? 0) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 12)
            }
        }
    }

    /// A row of covers: stacked sideways, or opening downwards on the page's columns; while editing just the first row.
    @ViewBuilder private func covers<T: Identifiable & Equatable>(_ items: [T], _ s: HomeSection, _ width: CGFloat, _ cell: CGFloat, art: @escaping (T) -> String,
                                                                  title: @escaping (T) -> String, sub: @escaping (T) -> String, open: @escaping (T) -> Void) -> some View {
        if items.isEmpty {
            if s.kind == .recommended, model.recommendedLoading { CatLoader().frame(width: 72, height: 72).frame(maxWidth: .infinity, minHeight: 120) }
        } else if editor.editing || s.layout == "grid" {
            let shown = editor.editing ? Array(items.prefix(cols(width))) : items
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell), spacing: 12, alignment: .top), count: cols(width)), spacing: 14) {
                ForEach(shown) { item in
                    Button { open(item) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Cover(url: art(item), radius: 14).frame(width: cell, height: cell)
                            Text(title(item)).font(.system(size: 14)).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                            Text(sub(item)).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .buttonStyle(CardPress())
                }
            }
        } else {
            CoverStack(items: items, width: width + 32, size: max(112, min(210, cell * 1.55)), art: art, title: title, sub: sub, open: open)
                .padding(.horizontal, -16)
        }
    }
}


#if os(iOS)
/// A sideways pan that leaves up and down to the page.
private struct SidePan: UIGestureRecognizerRepresentable {
    let moved: (CGFloat) -> Void
    let ended: (_ translation: CGFloat, _ velocity: CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let p = g as? UIPanGestureRecognizer else { return true }
            let v = p.velocity(in: p.view)
            return abs(v.x) > abs(v.y)
        }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.delegate = context.coordinator
        return g
    }
    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        let x = g.translation(in: g.view).x
        switch g.state {
        case .changed: moved(x)
        case .ended, .cancelled, .failed: ended(x, g.state == .ended ? g.velocity(in: g.view).x : 0)
        default: break
        }
    }
}

#else
/// The Mac's sideways drag of the stack; the speed it leaves with is read from where it would coast to.
@MainActor private func SidePan(moved: @escaping (CGFloat) -> Void, ended: @escaping (_ translation: CGFloat, _ velocity: CGFloat) -> Void) -> some Gesture {
    DragGesture(minimumDistance: 6)
        .onChanged { moved($0.translation.width) }
        .onEnded { ended($0.translation.width, ($0.predictedEndTranslation.width - $0.translation.width) * 4) }
}
#endif

/// Covers stacked from the centre out, running to the screen's edges (Android CoverStack.kt). Only the
/// covers that can be seen exist: a lazy stack would make hundreds to start from the middle.
private struct CoverStack<T: Identifiable & Equatable>: View {
    let items: [T]
    let width: CGFloat
    let size: CGFloat
    let art: (T) -> String
    let title: (T) -> String
    let sub: (T) -> String
    let open: (T) -> Void
    @State private var at = 0.0
    @State private var from: Double?
    @State private var centre = 0
    @State private var glide: Task<Void, Never>?
    @State private var started = false
    #if os(macOS)
    @State private var over = false
    @State private var wheel: Any?
    @State private var rest: Task<Void, Never>?
    #endif

    private var loop: Bool { items.count >= 5 }

    var body: some View {
        let n = items.count, small = size < 120
        let spread = min(1.75, max(0.9, (width / 2 - size * 0.34) / (size * StackPose(4).x)))
        let shown = loop ? Array((centre - 5)...(centre + 5)) : Array(0..<n)
        ZStack {
            ForEach(shown, id: \.self) { i in
                let item = items[((i % n) + n) % n]
                Button {
                    if i == centre { Haptics.confirm(); open(item) } else { settle(Double(i)) }
                } label: { face(item, small) }
                    .buttonStyle(CardPress())
                    .frame(width: size, height: size)
                    .modifier(Posed(d: Double(i) - at, size: size, spread: spread))
                    .zIndex(-abs(Double(i) - at))
                    .accessibilityLabel(title(item))
            }
        }
        .frame(width: width, height: size + 28)
        .contentShape(.rect)
        .gesture(SidePan(moved: { x in
            if from == nil { glide?.cancel(); from = at }
            at = clamp((from ?? at) - x / (size * 0.56))
            note()
        }, ended: { x, v in
            from = nil
            // Thrown, it runs on as far as the throw carries it and settles on whichever cover that is.
            settle((at - v / (size * 0.56) * 0.28).rounded())
        }))
        .onAppear { if !started { started = true; reset() } }
        .onChange(of: items) { reset() }
        #if os(macOS)
        .onHover { over = $0 }
        .onAppear(perform: listenWheel)
        .onDisappear { if let wheel { NSEvent.removeMonitor(wheel) }; wheel = nil }
        #endif
    }

    #if os(macOS)
    /// Under the pointer the stack takes the scrolling: a mouse wheel steps one cover a notch; a trackpad's
    /// sideways swipe slides it and it settles when the fingers stop. Up and down on a trackpad stay the page's.
    private func listenWheel() {
        guard wheel == nil else { return }
        wheel = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            guard over, !items.isEmpty else { return e }
            if e.hasPreciseScrollingDeltas {
                let dx = e.scrollingDeltaX, dy = e.scrollingDeltaY
                guard abs(dx) > abs(dy) else { return e }
                glide?.cancel()
                at = clamp(at - dx / (size * 0.56))
                note()
                rest?.cancel()
                rest = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(140))
                    if !Task.isCancelled { settle(at.rounded()) }
                }
                return nil
            }
            let d = e.scrollingDeltaY != 0 ? e.scrollingDeltaY : e.scrollingDeltaX
            guard d != 0 else { return e }
            settle(Double(centre) + (d > 0 ? -1 : 1))
            return nil
        }
    }
    #endif

    private func clamp(_ x: Double) -> Double { loop ? x : min(Double(items.count) - 0.6, max(-0.4, x)) }
    private func reset() { centre = loop ? 0 : min(2, items.count - 1); at = Double(centre) }

    private func note() {
        let c = Int(at.rounded())
        if c != centre { centre = c; Haptics.tick() }
    }

    /// The stack springs to `to` frame by frame, so each cover passing the centre on the way gives its tick.
    private func settle(_ to: Double) {
        let target = loop ? to : min(Double(items.count - 1), max(0, to))
        let stiffness = abs(target - at) > 2 ? 90.0 : 160.0, damping = 2 * 0.82 * stiffness.squareRoot()
        glide?.cancel()
        glide = Task { @MainActor in
            var v = 0.0, last = Date()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(8))
                let now = Date(), dt = min(0.03, now.timeIntervalSince(last))
                last = now
                // Small steps keep the spring steady.
                for _ in 0..<4 { let a = -stiffness * (at - target) - damping * v; v += a * dt / 4; at += v * dt / 4 }
                note()
                if abs(at - target) < 0.002, abs(v) < 0.01 { at = target; break }
            }
        }
    }
}

/// Where a cover stands, recomputed for every step of an animation (not just its ends).
private struct Posed: ViewModifier, Animatable {
    var d: Double
    let size: CGFloat
    let spread: CGFloat
    var animatableData: Double { get { d } set { d = newValue } }

    func body(content: Content) -> some View {
        let pose = StackPose(d)
        content
            // Side covers fall into shade.
            .overlay { RoundedRectangle(cornerRadius: size < 120 ? 14 : 20, style: .continuous).fill(.black.opacity(min(0.5, abs(d) * 0.16))).allowsHitTesting(false) }
            .scaleEffect(pose.scale)
            .rotation3DEffect(.degrees(pose.turn), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
            .offset(x: pose.x * spread * size)
            .opacity(min(1, max(0, 5.4 - abs(d))))
    }
}

extension CoverStack {
    private func face(_ item: T, _ small: Bool) -> some View {
        Cover(url: art(item), radius: small ? 14 : 20)
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title(item)).font(.system(size: small ? 12 : 14, weight: .bold)).lineLimit(2).multilineTextAlignment(.leading)
                    Text(sub(item)).font(.system(size: small ? 10 : 12)).opacity(0.75).lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(small ? 8 : 11)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .background(LinearGradient(stops: [.init(color: .clear, location: 0.4), .init(color: .black.opacity(0.82), location: 1)], startPoint: .top, endPoint: .bottom),
                            in: .rect(cornerRadius: small ? 14 : 20, style: .continuous))
            }
            .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
    }
}


/// A feature card at any size of the grid, laid out for the room it really has (Android GridFeature).
private struct FeatureCard: View {
    let title: String
    let subtitle: String
    let plain: (Rgb, Rgb)
    let mark: String
    let arts: [String]
    let open: () -> Void

    var body: some View {
        let tint = arts.first.flatMap { CoverTints.shared.found[$0] }
        let top = tint?.mixed(.black, 0.12) ?? plain.0, bottom = tint?.mixed(.black, 0.6) ?? plain.1
        Button(action: { Haptics.confirm(); open() }) {
            GeometryReader { g in inside(g.size) }
                .background { LivingGradient(top: Color(top), bottom: Color(bottom)) }
                .clipShape(.rect(cornerRadius: 24, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(CardPress())
        .foregroundStyle(.white)
        .onChange(of: arts, initial: true) { if let a = arts.first { CoverTints.shared.want(a) } }
    }

    @ViewBuilder private func inside(_ s: CGSize) -> some View {
        let w = s.width, h = s.height, low = h < 118, slim = w < 118
        if low, slim {
            ZStack(alignment: .topLeading) {
                if let a = arts.first { Cover(url: a, radius: 0) }
                shade(0.25, 0.72)
                platformMark(16).padding(8)
                Text(title).font(.system(size: min(14, max(11, w / 6.6)), weight: .bold)).lineLimit(2).padding(8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        } else if low {
            let side = h - 20
            HStack(spacing: 12) {
                if !arts.isEmpty { pile(side, w > 520 ? 5 : w > 300 ? 3 : 1, side * 0.3) }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) { platformMark(16); Text(title).font(.system(size: w > 240 ? 17 : 14, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8) }
                    if h > 64 { Text(subtitle).font(.system(size: 11)).opacity(0.8).lineLimit(h > 90 ? 2 : 1) }
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(width: w, height: h)
        } else if slim || h > w * 1.3 {
            VStack(alignment: .leading, spacing: 4) {
                if slim, let a = arts.first { Cover(url: a, radius: 14).aspectRatio(1, contentMode: .fit) } else if !arts.isEmpty { StackedCovers(arts: arts) }
                Spacer(minLength: 0)
                HStack(spacing: 6) { if !slim { platformMark(18) }; Text(title).font(.system(size: slim ? 13 : 18, weight: .bold)).lineLimit(2) }
                // The taller the block, the more of the subtitle it shows.
                if !slim || h > 190 { Text(subtitle).font(.system(size: slim ? 10 : 12)).opacity(0.8).lineLimit(slim ? 2 : min(6, max(3, Int((h - w) / 26)))) }
            }
            .multilineTextAlignment(.leading)
            .padding(slim ? 9 : 14)
            .frame(width: w, height: h, alignment: .leading)
        } else if w > h * 1.45 {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    platformMark(22)
                    Text(title).font(.system(size: h > 260 ? 30 : w > 280 ? 23 : 18, weight: .bold)).lineLimit(2)
                    Spacer(minLength: 0)
                    Text(subtitle).font(.system(size: h > 260 ? 15 : 13)).opacity(0.8).lineLimit(h > 260 ? 3 : 2)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                // A long block fans out more of its covers.
                if !arts.isEmpty { let side = min(h - 44, w * 0.34); pile(side, w > h * 2.4 ? 5 : 3, side * (w > h * 2.4 ? 0.22 : 0.16)) }
            }
            .padding(16)
            .frame(width: w, height: h)
        } else {
            ZStack(alignment: .top) {
                if !arts.isEmpty { StackedCovers(arts: arts).frame(width: min(w, h) * 0.74).padding(.top, 10) }
                shade(0.5, 0.62)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) { platformMark(h > 300 ? 24 : 20); Text(title).font(.system(size: h > 300 ? 22 : 17, weight: .bold)).lineLimit(1) }
                    Text(subtitle).font(.system(size: h > 300 ? 13 : 11)).opacity(0.8).lineLimit(h > 220 ? 2 : 1)
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
            .frame(width: w, height: h)
        }
    }

    // Not "badge": with a whole number that is SwiftUI's own View.badge, of this card, inside this card, without end.
    private func platformMark(_ size: CGFloat) -> some View {
        Text(mark).font(.system(size: size * 0.5, weight: .black)).frame(width: size, height: size)
            .background(arts.isEmpty ? Color.white.opacity(0.25) : mark == "网" ? Brand.netease : mark == "Q" ? Brand.qq : Brand.gluspot, in: .rect(cornerRadius: size * 0.3))
    }

    private func shade(_ from: Double, _ dark: Double) -> some View {
        LinearGradient(stops: [.init(color: .clear, location: from), .init(color: .black.opacity(dark), location: 1)], startPoint: .top, endPoint: .bottom)
    }

    /// Covers one behind another, the first in front.
    private func pile(_ size: CGFloat, _ most: Int, _ step: CGFloat) -> some View {
        let n = max(1, min(most, arts.count))
        return ZStack(alignment: .leading) {
            ForEach(Array(arts.prefix(n).enumerated()).reversed(), id: \.offset) { i, art in
                let d = Double(i)
                Cover(url: art, radius: size * 0.16).frame(width: size, height: size)
                    .scaleEffect(1 - 0.09 * d).opacity(1 - 0.2 * d).shadow(color: .black.opacity(0.25), radius: 5)
                    .offset(x: step * CGFloat(n - 1 - i))
            }
        }
        .frame(width: size + step * CGFloat(n - 1), height: size, alignment: .leading)
    }
}

/// The card's two colours turning slowly about each other, with a soft light drifting across.
private struct LivingGradient: View {
    let top: Color
    let bottom: Color
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(AppModel.self) private var model

    var body: some View {
        // Still under the player page.
        TimelineView(.animation(minimumInterval: 1 / 15, paused: still || model.playerUp)) { time in
            let a = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 28) / 14 * 2 * Double.pi
            let x = 0.5 + 0.5 * cos(a), y = 0.5 + 0.5 * sin(a)
            LinearGradient(colors: [top, bottom], startPoint: UnitPoint(x: x, y: y), endPoint: UnitPoint(x: 1 - x, y: 1 - y))
                .overlay {
                    GeometryReader { g in
                        RadialGradient(colors: [.white.opacity(0.16), .clear], center: UnitPoint(x: 0.3 + 0.4 * sin(a * 0.5 + 1), y: 0.35 + 0.3 * cos(a)),
                                       startRadius: 0, endRadius: max(g.size.width, g.size.height) * 0.6)
                    }
                }
        }
    }
}

private struct PinnedCard: View {
    let section: HomeSection
    let open: () -> Void

    var body: some View {
        Button(action: { Haptics.confirm(); open() }) {
            GeometryReader { g in
                if g.size.height < 118, g.size.width >= 150 {
                    HStack(spacing: 12) {
                        Cover(url: section.art, radius: 12).frame(width: g.size.height - 24, height: g.size.height - 24)
                        VStack(alignment: .leading) {
                            Text(section.title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                            Text("置顶歌单").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .frame(width: g.size.width, height: g.size.height)
                    .background(.primary.opacity(0.07))
                } else if g.size.width > g.size.height * 1.6 {
                    wide(g.size)
                } else if g.size.height > g.size.width * 1.35, g.size.width >= 118 {
                    tall(g.size)
                } else {
                    let small = g.size.width < 118
                    Cover(url: section.art, px: 600, radius: 0)
                        .overlay { LinearGradient(stops: [.init(color: .clear, location: 0.5), .init(color: .black.opacity(0.6), location: 1)], startPoint: .top, endPoint: .bottom) }
                        .overlay(alignment: .bottomLeading) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(section.title).font(.system(size: small ? 12 : 18, weight: .bold)).lineLimit(2)
                                if !small { Text("置顶歌单").font(.system(size: 12)).opacity(0.75) }
                            }
                            .multilineTextAlignment(.leading).foregroundStyle(.white).padding(small ? 8 : 16)
                        }
                }
            }
            .clipShape(.rect(cornerRadius: 24, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(CardPress())
    }

    /// The cover blurred behind, so a block of any shape reads as this playlist.
    private var wash: some View {
        Cover(url: section.art, px: 200, radius: 0).blur(radius: 28).scaleEffect(1.3)
            .overlay(Color.black.opacity(0.32))
    }

    /// A long block: the cover square on the left, the name beside it.
    private func wide(_ s: CGSize) -> some View {
        let side = s.height - 28
        return HStack(spacing: 16) {
            Cover(url: section.art, radius: 16).frame(width: side, height: side).shadow(color: .black.opacity(0.3), radius: 8, y: 4)
            VStack(alignment: .leading, spacing: 4) {
                Text(section.title).font(.system(size: s.height > 220 ? 26 : 19, weight: .bold)).lineLimit(3)
                Text("置顶歌单").font(.system(size: 13)).opacity(0.75)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(14)
        .frame(width: s.width, height: s.height)
        .background { wash }
    }

    /// A tall block: the cover on top, the name under it.
    private func tall(_ s: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Cover(url: section.art, radius: 16).aspectRatio(1, contentMode: .fit).shadow(color: .black.opacity(0.3), radius: 8, y: 4)
            Spacer(minLength: 0)
            Text(section.title).font(.system(size: 18, weight: .bold)).lineLimit(3)
            Text("置顶歌单").font(.system(size: 12)).opacity(0.75)
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(.white)
        .padding(14)
        .frame(width: s.width, height: s.height, alignment: .leading)
        .background { wash }
    }
}
