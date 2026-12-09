import SwiftUI

/// The player page, come down from the top of the window. Three layouts — 仅专辑封面, 专辑外歌词,
/// 播放列表 — stepped through with button one, Tab or a click on the cover; button two enters and leaves
/// 专辑块. Below 760 pt wide it takes the phone's portrait arrangement. Esc, the chevron, or dragging an
/// empty part of the page up or sideways closes it (desktop spec § Player page).
struct MacPlayerPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(MacShellState.self) private var shell
    @Environment(\.colorScheme) private var scheme
    @State private var chromeShown = true
    @State private var idle: Task<Void, Never>?
    @Namespace private var coverSpace
    /// The cover's size under a pinch or wheel on its way into 专辑块, and how far the covers around it show.
    @State private var zoom: CGFloat = 1
    @State private var hint: CGFloat = 0
    @State private var entering = false
    @State private var coverRect = CGRect.zero
    @State private var wheel: Any?
    @State private var sheet: MacPlayerSheet?

    private static let narrowBelow: CGFloat = 760

    /// The controls' glass. Over a 纯色 page plain glass takes the page's colour; a neutral tint keeps it as
    /// grey as over 灵动.
    private var glass: Glass {
        guard model.background.solidFamily else { return .regular }
        return .regular.tint(scheme == .dark ? Color.black.opacity(0.3) : Color.white.opacity(0.45))
    }

    var body: some View {
        GeometryReader { g in
            let narrow = g.size.width < Self.narrowBelow
            let layout = effectiveLayout
            ZStack {
                // Empty parts of the page are the backdrop: a drag there carries the whole page away.
                PlayerBackdrop(dark: scheme == .dark).ignoresSafeArea()
                if hint > 0.01, !shell.wall {
                    let origin = g.frame(in: .global).origin
                    WallHint(covers: player.queue.map(\.artworkUrl), center: CGPoint(x: coverRect.midX - origin.x, y: coverRect.midY - origin.y),
                             side: coverRect.width, progress: hint)
                        .allowsHitTesting(false)
                }
                VStack(spacing: 0) {
                    topBar(narrow: narrow)
                    Group {
                        if shell.wall {
                            MacAlbumWall(albums: MacAlbumWall.albums(player), current: player.current, entry: shell.wallEntry,
                                         tap: pick, leave: leaveWall)
                        } else {
                            content(layout, narrow: narrow, size: g.size)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .id(shell.wall ? "wall" : layout.rawValue)
                    // The cover itself travels between layouts (matched geometry); the rest only fades.
                    .transition(.opacity)
                    // With lyrics or the queue the card floats over the bottom of their column, which runs on under
                    // it (`floating`); 仅专辑封面 narrow carries it in its own column.
                    if shell.wall || (!narrow && layout == .cover) { bottomBar(narrow: narrow, layout: layout) }
                }
            }
            .overlay { if !chromeShown, player.playing { MacGlowProgress().transition(.opacity) } }
            .environment(\.macCoverZoom, zoom)
            .onPreferenceChange(CoverFrameKey.self) { coverRect = $0 }
            .simultaneousGesture(MagnifyGesture().onChanged { pinched($0.magnification) }.onEnded { _ in pinchEnded() })
            .environment(\.macCoverSpace, coverSpace)
            .animation(.appleSnappy, value: layout)
            .animation(.appleSnappy, value: shell.wall)
            .animation(.appleSmooth, value: narrow)
        }
        .onExitCommand { withAnimation(.appleSheet) { shell.playerUp = false } }
        // The queue stopped qualifying (a short list started): 专辑块 gives way to the page.
        .onChange(of: player.wallAllowed) { _, allowed in if !allowed, shell.wall { withAnimation(.appleSnappy) { shell.wall = false } } }
        .onContinuousHover { phase in if case .active = phase { wake() } }
        .onAppear { wake(); listenWheel() }
        .onDisappear { if let wheel { NSEvent.removeMonitor(wheel) }; wheel = nil }
        .onChange(of: player.playing) { _, _ in wake() }
        .onChange(of: sheet == nil) { _, _ in wake() }
        .sheet(item: $sheet) { s in
            Group {
                switch s {
                case .font: MacFontSheet()
                case .sources: MacSourcesSheet()
                case .add(let songs): MacAddToList(songs: songs)
                }
            }
            .environment(model).environment(player)
        }
    }

    // MARK: into 专辑块 and out

    /// A pinch on the page: smaller brings the covers around it in, larger grows it toward a cap; past
    /// either threshold the rest plays by itself into the wall. Without a long enough queue it only gives.
    private func pinched(_ m: CGFloat) {
        guard !shell.wall, !entering else { return }
        let allowed = player.wallAllowed
        if m < 1 {
            zoom = 1 - (1 - m) * (allowed ? 0.7 : 0.15)
            hint = allowed ? min(1, (1 - m) / 0.3) : 0
            if allowed, m < 0.75 { enter(.shrink) }
        } else {
            zoom = allowed ? min(1.3, 1 + (m - 1) * 0.9) : 1 + min(0.05, (m - 1) * 0.15)
            hint = 0
            if allowed, m > 1.18 { enter(.grow) }
        }
    }

    private func pinchEnded() {
        guard !entering else { return }
        withAnimation(.appleBouncy) { zoom = 1; hint = 0 }
    }

    /// The cover keeps going on its own — down with the covers coming in, or up to its cap — then the wall.
    private func enter(_ kind: WallEntry) {
        guard !entering else { return }
        entering = true
        Haptics.threshold()
        let done = {
            shell.wallEntry = kind
            withAnimation(.easeOut(duration: 0.18)) { shell.wall = true }
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { zoom = 1; hint = 0 }
            entering = false
        }
        if kind == .grow {
            withAnimation(.spring(duration: 0.34, bounce: 0.28)) { zoom = 1.42 } completion: { done() }
        } else {
            withAnimation(.spring(duration: 0.34, bounce: 0.2)) { zoom = 0.62; hint = 1 } completion: { done() }
        }
    }

    /// Back from the wall: the cover lands a little large and settles.
    private func leaveWall() {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { zoom = 1.12 }
        withAnimation(.easeOut(duration: 0.18)) { shell.wall = false }
        withAnimation(.appleBouncy.delay(0.05)) { zoom = 1 }
    }

    /// A tile of the wall: its playing song leaves (the wall does that); another album plays — from the
    /// queue when it is there, else straight after the current song.
    private func pick(_ a: WallAlbum) {
        let s = a.songs.first { e in player.queue.contains { $0.id == e.song.id } }?.song ?? a.top
        if let i = player.queue.firstIndex(where: { $0.id == s.id }) { player.jump(to: i) } else { player.playNow(s) }
    }

    /// The mouse wheel over the cover (anywhere in 仅专辑封面): up grows it, down shrinks it, straight into the
    /// wall. Elsewhere, and for trackpad scrolling, the wheel scrolls as usual.
    private func listenWheel() {
        guard wheel == nil else { return }
        wheel = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            guard shell.playerUp, !shell.wall, !e.hasPreciseScrollingDeltas, e.scrollingDeltaY != 0,
                  let h = e.window?.contentView?.bounds.height else { return e }
            let p = CGPoint(x: e.locationInWindow.x, y: h - e.locationInWindow.y)
            guard coverRect.insetBy(dx: -8, dy: -8).contains(p) || (effectiveLayout == .cover && !shell.wall) else { return e }
            // The wheel's own direction, whatever the scrolling preference.
            let up = (e.isDirectionInvertedFromDevice ? -e.scrollingDeltaY : e.scrollingDeltaY) > 0
            if player.wallAllowed { enter(up ? .grow : .shrink) } else if !entering {
                withAnimation(.spring(duration: 0.2)) { zoom = up ? 1.04 : 0.96 } completion: { withAnimation(.appleBouncy) { zoom = 1 } }
            }
            return nil
        }
    }

    /// A click on the cover steps to the next layout, as the layout button does.
    private func next() { Haptics.toggle(); shell.cycleLayout(hasLyrics: !player.lyrics.lines.isEmpty) }

    /// No lyrics: 专辑外歌词 shows the cover instead.
    private var effectiveLayout: PlayerLayout {
        shell.layout == .lyrics && player.lyrics.lines.isEmpty ? .cover : shell.layout
    }

    // MARK: chrome

    private func topBar(narrow: Bool) -> some View {
        HStack(spacing: 6) {
            Button { withAnimation(.appleSheet) { shell.playerUp = false } } label: {
                Image(systemName: "chevron.up").font(.system(size: 15, weight: .semibold)).frame(width: 40, height: 34).contentShape(.rect)
            }
            .buttonStyle(.plain).glassEffect(glass.interactive(), in: .capsule).help("收起播放页（Esc）")
            if player.roaming { MacRoamPicker() }
            Spacer()
            HStack(spacing: 0) {
                if effectiveLayout == .lyrics, !shell.wall, !player.lyrics.lines.isEmpty {
                    MacTranslateButton().transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
                LayoutButton()
                WallButton()
                MacRoutePicker().frame(width: 40, height: 34).help("投放与输出")
                MacMoreMenu(sheet: $sheet)
            }
            .glassEffect(glass.interactive(), in: .capsule)
            MacIslandButton()
        }
        // Icons take the page's ink by the theme rule rather than the glass's vibrant grey.
        .foregroundStyle(scheme == .dark ? Color.white : .black)
        // Level with the library's top bar, right of the window buttons.
        .frame(height: 50)
        .padding(.leading, 84).padding(.trailing, 16).padding(.top, 8).padding(.bottom, 4)
        .opacity(chromeShown ? 1 : 0)
        .allowsHitTesting(chromeShown)
    }

    /// The phone's control card: the seek bar (sea marker, times, quality) over previous / play / next.
    private func bottomBar(narrow: Bool, layout: PlayerLayout) -> some View {
        var plan = player.plan
        if model.background != .sea { plan.changeEndMs = nil }
        return VStack(spacing: 2) {
            MacSeekBar(marker: plan.changeEndMs, markerColor: plan.pair(dark: scheme == .dark, mix: model.mix).after.color)
            MacTransportButtons(size: narrow ? 22 : 26)
                .frame(height: narrow ? 48 : 56)
        }
        .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 10)
        .glassEffect(glass, in: .rect(cornerRadius: 26, style: .continuous))
        .frame(maxWidth: 560)
        .padding(.horizontal, 20).padding(.bottom, 18)
        .opacity(chromeShown ? 1 : 0)
        .allowsHitTesting(chromeShown)
    }

    /// As on the phone: five seconds after the pointer rests, while playing, the controls go and a glowing
    /// line is left; moving brings them back. Paused, or with a sheet open, they stay.
    private func wake() {
        if !chromeShown { withAnimation(.easeOut(duration: 0.2)) { chromeShown = true } }
        idle?.cancel()
        guard player.playing, sheet == nil else { return }
        idle = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled, player.playing, sheet == nil { withAnimation(.appleSheet) { chromeShown = false } }
        }
    }

    // MARK: layouts

    /// The left column's cover: as large as the column allows, with the title under it and the top bar above.
    private static func coverSide(_ size: CGSize) -> CGFloat {
        max(160, min(size.width * 0.42 - 72, size.height - 62 - 150))
    }

    /// Lyrics or the queue with the control card over their bottom: they run the column's full height and
    /// pass under its glass, so the card may cover lines past the sung one but never cuts the column short.
    /// The sung line sits at 38 % of the height, well above the card.
    private func floating<C: View>(narrow: Bool, layout: PlayerLayout, @ViewBuilder _ list: () -> C) -> some View {
        ZStack(alignment: .bottom) {
            list().frame(maxWidth: .infinity, maxHeight: .infinity)
            bottomBar(narrow: narrow, layout: layout)
        }
    }

    @ViewBuilder
    private func content(_ layout: PlayerLayout, narrow: Bool, size: CGSize) -> some View {
        switch layout {
        case .lyrics:
            if narrow {
                VStack(spacing: 0) {
                    SongHeader(cover: 56).padding(.horizontal, 22).padding(.vertical, 8)
                        .onTapGesture { next() }
                    floating(narrow: true, layout: layout) { MacLyricsView(align: .leading) }
                }
            } else {
                HStack(spacing: 0) {
                    CoverColumn(side: Self.coverSide(size), tap: next)
                        .frame(width: size.width * 0.42)
                    floating(narrow: false, layout: layout) { MacLyricsView(align: .leading).padding(.trailing, 40) }
                }
            }
        case .cover:
            VStack(spacing: 22) {
                Spacer(minLength: 0)
                BigCover(side: min(size.width - 80, size.height * (narrow ? 0.5 : 0.52), 520))
                    .onTapGesture { next() }
                SongTitle(center: true)
                if narrow { bottomBar(narrow: true, layout: .cover) }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
        case .queue:
            if narrow {
                VStack(spacing: 0) {
                    SongHeader(cover: 56).padding(.horizontal, 22).padding(.vertical, 8)
                        .onTapGesture { next() }
                    floating(narrow: true, layout: layout) { MacQueueList() }
                }
            } else {
                HStack(spacing: 0) {
                    CoverColumn(side: Self.coverSide(size), tap: next).frame(width: size.width * 0.42)
                    floating(narrow: false, layout: layout) { MacQueueList().padding(.trailing, 32) }
                }
            }
        }
    }
}

/// Button one: it shows the layout on screen, and each click (or Tab, or a click on the cover) steps to
/// the next of the three, the glyph turning into the next one's. In 专辑块 it returns to that layout.
struct LayoutButton: View {
    @Environment(MacShellState.self) private var shell
    @Environment(Player.self) private var player

    var body: some View {
        let lyrics = !player.lyrics.lines.isEmpty
        let shown = !lyrics && shell.layout == .lyrics ? PlayerLayout.cover : shell.layout
        Button { Haptics.toggle(); shell.cycleLayout(hasLyrics: lyrics) } label: {
            Image(systemName: shown.symbol)
                .contentTransition(.symbolEffect(.replace.magic(fallback: .downUp.byLayer), options: .nonRepeating))
                .font(.system(size: 16, weight: .medium))
                .frame(width: 40, height: 34)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("\(shown.label) · 点击切换版式（Tab）")
        .accessibilityLabel("版式：\(shown.label)")
    }
}

/// Button two: into 专辑块 and out of it. Only for a queue of more than ten songs or 私人漫游.
struct WallButton: View {
    @Environment(MacShellState.self) private var shell
    @Environment(Player.self) private var player

    var body: some View {
        let allowed = player.wallAllowed
        Button { Haptics.toggle(); shell.wallEntry = .button; withAnimation(.appleSnappy) { shell.wall.toggle() } } label: {
            Image(systemName: shell.wall ? "square.grid.3x3.fill" : "square.grid.3x3")
                .contentTransition(.symbolEffect(.replace))
                .font(.system(size: 16, weight: .medium))
                .frame(width: 40, height: 34)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!allowed && !shell.wall)
        .opacity(allowed || shell.wall ? 1 : 0.35)
        .help(shell.wall ? "退出专辑块" : allowed ? "专辑块（在封面上捏合或滚轮也可进入）" : "专辑块需要超过 10 首的播放列表，或私人漫游")
        .accessibilityLabel(shell.wall ? "退出专辑块" : "专辑块")
    }
}

/// Cover with title underneath, centred in its column (the wide layouts' left side).
private struct CoverColumn: View {
    let side: CGFloat
    let tap: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            BigCover(side: side).contentShape(.rect).onTapGesture(perform: tap)
            SongTitle(center: false).frame(width: side, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct BigCover: View {
    @Environment(Player.self) private var player
    @Environment(\.macCoverZoom) private var zoom
    let side: CGFloat

    var body: some View {
        let speaking = Dj.isVoice(player.current?.id ?? "")
        Group {
            // 私人 DJ talking: its face in the cover's place (phone `PlayerPage.artwork`).
            if speaking { MacDjFace() } else { CoverImage(url: player.current?.artworkUrl ?? "", px: 800, radius: side * 0.06) }
        }
            .frame(width: side, height: side)
            .background { GeometryReader { Color.clear.preference(key: CoverFrameKey.self, value: $0.frame(in: .global)) } }
            .modifier(CoverMatch())
            .scaleEffect(zoom)
            .shadow(color: .black.opacity(speaking ? 0 : 0.3), radius: 24, y: 12)
            .scaleEffect(player.playing ? 1 : 0.92)
            .animation(.appleBouncy, value: player.playing)
            .id(player.current?.id)
            .transition(.opacity)
    }
}

struct SongTitle: View {
    @Environment(Player.self) private var player
    let center: Bool

    var body: some View {
        VStack(alignment: center ? .center : .leading, spacing: 4) {
            Text(player.current?.title ?? "").font(.title2.weight(.bold)).lineLimit(2)
            Text(player.current?.artist ?? "").font(.title3).foregroundStyle(.secondary).lineLimit(1).modifier(ArtistLink())
        }
        .multilineTextAlignment(center ? .center : .leading)
    }
}

/// The narrow layouts' header: a small cover and the song; clicking returns to the big cover.
private struct SongHeader: View {
    @Environment(Player.self) private var player
    @Environment(\.macCoverZoom) private var zoom
    let cover: CGFloat

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if Dj.isVoice(player.current?.id ?? "") { MacDjFace() } else { CoverImage(url: player.current?.artworkUrl ?? "", px: 200, radius: 10) }
            }
                .frame(width: cover, height: cover)
                .background { GeometryReader { Color.clear.preference(key: CoverFrameKey.self, value: $0.frame(in: .global)) } }
                .modifier(CoverMatch())
                .scaleEffect(zoom)
            VStack(alignment: .leading, spacing: 2) {
                Text(player.current?.title ?? "").font(.headline).lineLimit(1)
                Text(player.current?.artist ?? "").font(.subheadline).foregroundStyle(.secondary).lineLimit(1).modifier(ArtistLink())
            }
            Spacer()
        }
        .contentShape(.rect)
    }
}

/// 播放列表: the queue; the playing song marked, double-click to jump.
struct MacQueueList: View {
    @Environment(Player.self) private var player
    @State private var hovered: Int?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(player.queue.enumerated()), id: \.offset) { i, s in
                        let on = i == player.index
                        HStack(spacing: 12) {
                            CoverImage(url: s.artworkUrl, px: 100, radius: 6).frame(width: 40, height: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.title).font(.body.weight(on ? .bold : .regular)).lineLimit(1)
                                Text(s.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if on { Image(systemName: player.playing ? "speaker.wave.2.fill" : "speaker.fill") }
                        }
                        .padding(8)
                        .background(on ? Color.primary.opacity(0.12) : hovered == i ? Color.primary.opacity(0.06) : .clear, in: .rect(cornerRadius: 10))
                        .contentShape(.rect)
                        .onHover { if $0 { hovered = i } else if hovered == i { hovered = nil } }
                        .onTapGesture(count: 2) { player.jump(to: i) }
                        .id(i)
                    }
                }
                .padding(.vertical, 20)
            }
            .scrollIndicators(.never)
            // The last songs can rise clear of the control card floating over the bottom.
            .contentMargins(.bottom, 150, for: .scrollContent)
            .onAppear { proxy.scrollTo(player.index, anchor: .center) }
        }
    }
}

extension EnvironmentValues {
    /// The cover's scale while a pinch or the wheel carries it toward 专辑块.
    @Entry var macCoverZoom: CGFloat = 1
    /// The player page's space in which the cover travels from one layout to the next.
    @Entry var macCoverSpace: Namespace.ID?
}

/// One cover across the layouts: when the layout changes it flies from its old place and size to the new.
private struct CoverMatch: ViewModifier {
    @Environment(\.macCoverSpace) private var space

    func body(content: Content) -> some View {
        if let space { content.matchedGeometryEffect(id: "cover", in: space) } else { content }
    }
}

/// The DJ's face, coloured by the playing cover, in the cover's place.
private struct MacDjFace: View {
    @Environment(Player.self) private var player
    @Environment(AppModel.self) private var model

    var body: some View {
        DjFace(mood: player.playing ? .speaking : player.loading ? .preparing : .idle,
               accent: model.coverTint ?? Rgb(r: 1.0 / 3, g: 1.0 / 3, b: 1.0 / 3), seed: player.current?.id ?? "")
    }
}

/// Where the cover is, in window coordinates: the wheel zooms only over it.
struct CoverFrameKey: PreferenceKey {
    static let defaultValue = CGRect.zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) { let n = nextValue(); if n != .zero { value = n } }
}

/// The queue's covers coming in around the shrinking cover, nearer ones first, before the wall takes over.
private struct WallHint: View {
    let covers: [String]
    let center: CGPoint
    let side: CGFloat
    let progress: CGFloat

    var body: some View {
        let cell = max(40, side * 0.5), list = covers.filter { !$0.isEmpty }
        ZStack {
            if !list.isEmpty {
                ForEach(Array(Self.spots.enumerated()), id: \.offset) { k, s in
                    let d = hypot(s.x, s.y), a = min(1, max(0, progress * 1.6 - (d - 1.4) * 0.35))
                    CoverImage(url: list[k % list.count], px: 200, radius: cell * 0.06)
                        .frame(width: cell * 0.94, height: cell * 0.94)
                        .scaleEffect(0.6 + 0.4 * a)
                        .opacity(a)
                        .position(x: center.x + s.x * cell * (1.15 - 0.15 * progress), y: center.y + s.y * cell * (1.15 - 0.15 * progress))
                }
            }
        }
    }

    /// Cell centres around a 2 × 2 hole where the cover sits, out to three rings.
    private static let spots: [CGPoint] = {
        var out: [CGPoint] = []
        for j in -4...3 { for i in -4...3 {
            let x = CGFloat(i) + 0.5, y = CGFloat(j) + 0.5
            if abs(x) < 1, abs(y) < 1 { continue }
            out.append(CGPoint(x: x, y: y))
        } }
        return out.sorted { hypot($0.x, $0.y) < hypot($1.x, $1.y) }
    }()
}

/// The artist name opens the artist page (the first of several), closing the player page.
private struct ArtistLink: ViewModifier {
    @Environment(Player.self) private var player
    @Environment(MacShellState.self) private var shell
    @State private var hover = false

    func body(content: Content) -> some View {
        let a = ArtistData.main(player.current?.artist ?? "")
        content
            .underline(hover && !a.isEmpty)
            .contentShape(.rect)
            .onHover { hover = $0 }
            .onTapGesture { if !a.isEmpty { Haptics.tick(); shell.open(.artist(a, nil)) } }
            .help(a.isEmpty ? "" : "歌手：\(a)")
    }
}
