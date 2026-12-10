import SwiftUI

/// The phone's four tabs.
enum MacTab: Int, CaseIterable {
    case home, lists, search, me
    var label: String { ["推荐", "歌单", "搜索", "我的"][rawValue] }
    var symbol: String { ["house.fill", "music.note.list", "magnifyingglass", "person.crop.circle.fill"][rawValue] }
}

/// The window: the phone's tab bar and play bar along the top; under them the tab's page, full width
/// until something is opened, which then takes a second pane on the right (Android two panes, used only
/// when there is something to show there). The player page covers it all.
struct MacRootView: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(MacShellState.self) private var shell
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool { scheme == .dark }

    /// The library takes the cover's colour, as on the phone.
    private var base: Rgb {
        let plain = dark ? Ambient.darkBase : Ambient.lightBase
        guard player.current != nil, let tint = model.coverTint else { return plain }
        switch model.background {
        case .dynamic, .none: return plain
        case .solid: return Tint.solidSurface(tint, dark: dark, mix: model.mix)
        case .sea: return player.plan.pair(dark: dark, mix: model.mix).before.color
        }
    }

    var body: some View {
        @Bindable var model = model
        let base = base
        let accent = Color(model.neutralAccent(dark: dark) ?? Tint.accent(model.followAccent ?? macRgb(model.accentColor), base: base, dark: dark))
        ZStack {
            Group {
                if model.background == .dynamic { BlobBackground(pool: player.pool, dark: dark, moving: player.playing && !shell.playerUp) }
                else { Color(base).animation(.easeInOut(duration: 1.3), value: base) }
            }
            .ignoresSafeArea()
            // The bar floats over the pages: they scroll under its glass, as under the phone's tab bar.
            // A bar, not just an inset: pages run on to the window's top under it, and scrolling content
            // softens beneath it (the scroll edge effect) instead of meeting a band of plain background.
            MacPanes()
                .safeAreaBar(edge: .top, spacing: 0) { MacTopBar() }
                .ignoresSafeArea(edges: .top)
            if shell.playerUp, player.current != nil {
                // Over the whole window, title-bar strip included, so nothing of the library shows above it.
                MacPlayerPage()
                    .ignoresSafeArea()
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(1)
            }
        }
        .tint(accent)
        .sheet(isPresented: $model.loginOpen) { MacLoginSheet(platform: model.login ?? .netease) }
        // Errors and notices (`model.toast`) both pass through `model.error`: a toast, as on the phone.
        .overlay(alignment: .bottom) { MacToast() }
        .sheet(item: Binding(get: { model.adding.map(SongBatch.init) }, set: { if $0 == nil { model.adding = nil } })) { b in
            MacAddToList(songs: b.songs).environment(model).environment(player)
        }
        .onChange(of: player.current == nil) { _, none in if none { shell.playerUp = false } }
        .onChange(of: model.route) { _, r in
            guard let r else { return }
            model.route = nil
            shell.open(r)
        }
    }
}

/// Along the top, right of the window buttons: the tabs in a glass capsule, and the play bar beside them.
struct MacTopBar: View {
    @Environment(Player.self) private var player
    @Environment(MacShellState.self) private var shell

    var body: some View {
        HStack(spacing: 10) {
            MacTabsBar()
                .frame(width: shell.tab == .search && shell.searchDocked ? 480 : 330)
            if player.current != nil {
                MacMusicBar()
                    .frame(maxWidth: 560)
                    .transition(.scale(scale: 0.9, anchor: .leading).combined(with: .opacity))
            }
            Spacer(minLength: 0)
            MacIslandButton()
        }
        .frame(height: 50)
        .padding(.leading, 84)
        .padding(.trailing, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .animation(.compose(0.7, 400), value: player.current == nil)
        .animation(.compose(0.82, 380), value: shell.tab == .search && shell.searchDocked)
    }
}

/// The phone's tab bar: a lens slides to the chosen tab; hover lights the one under the pointer. On 搜索,
/// once its page has scrolled past its own field, the 搜索 tab opens into that field (iOS 26's search tab):
/// typing carries on there.
struct MacTabsBar: View {
    @Environment(MacShellState.self) private var shell
    @Namespace private var lens
    @State private var over: MacTab?
    @FocusState private var typing: Bool

    var body: some View {
        @Bindable var shell = shell
        HStack(spacing: 0) {
            ForEach(MacTab.allCases, id: \.self) { t in
                let on = shell.tab == t
                if t == .search, on, shell.searchDocked {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 14)).foregroundStyle(.tint)
                        TextField("歌曲、歌手、专辑", text: $shell.searchText)
                            .textFieldStyle(.plain).font(.system(size: 13))
                            .focused($typing)
                            .onSubmit { shell.searchSubmit += 1 }
                        if !shell.searchText.isEmpty {
                            Button { shell.searchText = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(width: 210)
                    .frame(maxHeight: .infinity)
                    .background { Capsule().fill(.primary.opacity(0.1)).matchedGeometryEffect(id: "lens", in: lens) }
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                } else {
                    Button { shell.select(t) } label: {
                        HStack(spacing: 5) {
                            Image(systemName: t.symbol).font(.system(size: 14))
                            Text(t.label).font(.system(size: 13, weight: .medium))
                        }
                        .foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            if on { Capsule().fill(.primary.opacity(0.1)).matchedGeometryEffect(id: "lens", in: lens) }
                            else if over == t { Capsule().fill(.primary.opacity(0.05)) }
                        }
                        .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .onHover { over = $0 ? t : (over == t ? nil : over) }
                    .help("\(t.label)（⌘\(t.rawValue + 1)）")
                }
            }
        }
        .padding(4)
        .glassEffect(.regular.interactive(), in: .capsule)
        .animation(.compose(0.62, 380), value: shell.tab)
        // The keyboard follows the field up into the bar and back down to the page.
        .onChange(of: shell.searchDocked) { _, docked in if docked, shell.searchEditing { typing = true } }
        .onChange(of: shell.searchFocus) { if shell.searchDocked { typing = true } }
        .onChange(of: typing) { _, now in if now { shell.searchEditing = true } else if shell.searchDocked { shell.searchEditing = false } }
    }
}

/// The phone's play bar, on top: the record turns while playing; the title, or the sung line; click opens
/// the player page. Previous shows on hover. A hairline along the bottom is the song's progress.
struct MacMusicBar: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(MacShellState.self) private var shell
    @State private var hover = false
    @State private var turned = 0.0
    @State private var since: Date?

    var body: some View {
        HStack(spacing: 10) {
            Button { withAnimation(.appleSheet) { shell.playerUp = true } } label: {
                HStack(spacing: 10) {
                    // Under the player page nothing here is seen, so it rests and leaves the frames to the lyrics.
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: since == nil || shell.playerUp)) { t in
                        CoverImage(url: player.current?.artworkUrl ?? "", px: 120, radius: 17).frame(width: 34, height: 34)
                            .rotationEffect(.degrees(turned + (since.map { t.date.timeIntervalSince($0) * 30 } ?? 0)))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(player.current?.title ?? "").font(.system(size: 13, weight: .semibold))
                        MacBarLine().font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("打开播放页（⇧⌘P）")
            if hover {
                Button { player.previous() } label: { Image(systemName: "backward.fill").frame(width: 30, height: 34) }
                    .transition(.opacity)
            }
            Button { player.toggle() } label: {
                Image(systemName: player.playing || (player.loading && player.willPlay) ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace)).frame(width: 30, height: 34)
            }
            Button { player.next() } label: { Image(systemName: "forward.fill").frame(width: 30, height: 34) }
        }
        .font(.system(size: 15))
        .buttonStyle(.plain)
        .padding(.leading, 8).padding(.trailing, 10)
        .frame(height: 50)
        .overlay(alignment: .bottom) { if !shell.playerUp { MacHairline().padding(.horizontal, 22) } }
        .glassEffect(.regular.tint(model.coverTint.map { Color($0).opacity(0.25) } ?? .clear).interactive(), in: .capsule)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .onChange(of: player.playing, initial: true) { _, on in
            if on { since = Date() } else if let s = since { turned += Date().timeIntervalSince(s) * 30; since = nil }
        }
    }
}

/// The artist, or with lyrics the line being sung.
private struct MacBarLine: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(MacShellState.self) private var shell

    var body: some View {
        if player.lyrics.lines.isEmpty {
            Text(player.current?.artist ?? "")
        } else {
            TimelineView(.animation(minimumInterval: 0.25, paused: shell.playerUp)) { _ in
                let i = player.lyrics.index(at: player.livePositionMs)
                Text(i >= 0 ? player.lyrics.lines[i].text : player.current?.artist ?? "")
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: 0.3), value: i)
            }
        }
    }
}

private struct MacHairline: View {
    @Environment(Player.self) private var player

    var body: some View {
        GeometryReader { g in
            let f = player.durationMs > 0 ? min(1, Double(player.positionMs) / Double(player.durationMs)) : 0
            Capsule().fill(.tint).frame(width: g.size.width * f, height: 2)
        }
        .frame(height: 2)
        .padding(.bottom, 3)
    }
}

/// The tab's page, and — only once something is opened — a second pane on the right. Opening from the
/// left replaces the right pane; opening from the right moves it left (Android).
struct MacPanes: View {
    @Environment(MacShellState.self) private var shell

    var body: some View {
        let shown = shell.path
        let n = shown.count
        GeometryReader { g in
            HStack(spacing: 0) {
                Group {
                    if n >= 2 { MacRoutePage(route: shown[n - 2], pane: .left) } else { MacTabPage(tab: shell.tab) }
                }
                .id(n >= 2 ? AnyHashable(shown[n - 2]) : AnyHashable(shell.tab))
                .frame(width: n >= 1 ? g.size.width * 0.44 : g.size.width)
                // The left pane changes at once: animating its width re-lays its whole grid or list every frame,
                // which is what stalled the screen on back and on opening. Only the right pane moves.
                .transaction { $0.animation = nil }
                .onContinuousHover { hovering($0, .left) }
                if let r = shown.last {
                    Rectangle().fill(.primary.opacity(0.08)).frame(width: 1).padding(.vertical, 20)
                        .transaction { $0.animation = nil }
                    MacRoutePage(route: r, pane: .right)
                        .id(AnyHashable(r))
                        .frame(maxWidth: .infinity)
                        .onContinuousHover { hovering($0, .right) }
                        .transition(.asymmetric(insertion: .offset(x: 60).combined(with: .opacity), removal: .opacity))
                }
            }
        }
        .animation(.compose(0.9, 320), value: shell.path)
        .onExitCommand { if !shell.path.isEmpty { shell.back() } }
    }
}

extension MacPanes {
    /// Which pane the pointer is over, so what is opened from it lands in the right place.
    private func hovering(_ phase: HoverPhase, _ pane: MacPane) {
        switch phase {
        case .active: if shell.pointer != pane { shell.pointer = pane }
        case .ended: if shell.pointer == pane { shell.pointer = nil }
        }
    }
}

enum MacPane { case left, right }

/// The stored accent colour (0xRRGGBB). The phone's `Rgb(hex:)` lives in an iOS-only page for now.
func macRgb(_ hex: Int) -> Rgb { Rgb(r: Double(hex >> 16 & 255) / 255, g: Double(hex >> 8 & 255) / 255, b: Double(hex & 255) / 255) }

/// A pane's header: back (right pane) and the title.
struct MacPaneHeader: View {
    @Environment(MacShellState.self) private var shell
    let title: String
    let pane: MacPane

    var body: some View {
        HStack(spacing: 8) {
            if pane == .right { MacBackButton() }
            Text(title).font(.system(size: 22, weight: .bold)).lineLimit(1)
            Spacer()
        }
    }
}

/// Back, for the right pane: a long glass capsule, easy to hit, the whole of it the button.
struct MacBackButton: View {
    @Environment(MacShellState.self) private var shell

    var body: some View {
        Button { shell.back() } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold))
                Text("返回").font(.system(size: 14, weight: .semibold))
            }
            .padding(.leading, 14).padding(.trailing, 18)
            .frame(height: 38)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
        .help("返回（Esc）")
    }
}

// MARK: shared bits

struct MacTransportButtons: View {
    @Environment(Player.self) private var player
    var size: CGFloat

    var body: some View {
        HStack(spacing: size * 1.4) {
            Button { player.previous() } label: { Image(systemName: "backward.fill") }.help("上一首（⌘←）")
            Button { player.toggle() } label: {
                Image(systemName: player.playing || (player.loading && player.willPlay) ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace))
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
    @State private var image: CGImage?

    var body: some View {
        Color.secondary.opacity(0.15)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill().transition(.opacity)
                } else {
                    Image(systemName: "music.note").foregroundStyle(.tertiary)
                }
            }
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
            .task(id: "\(url)#\(px)") {
                let key = "\(url)#\(px)"
                if let hit = CoverDecoder.cached(key) { image = hit; return }
                image = nil
                let got = await CoverDecoder.load(url, px)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.2)) { image = got }
            }
    }
}

/// Covers fetched and decoded away from the main thread into the screen's own pixel format. A plain
/// AsyncImage hands Core Animation a still-compressed JPEG, which it then decodes and converts on the main
/// thread when the frame commits — the hitch on every song change.
enum CoverDecoder {
    private final class Box { let image: CGImage; init(_ i: CGImage) { image = i } }
    nonisolated(unsafe) private static let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>(); c.totalCostLimit = 120 << 20; return c
    }()

    static func cached(_ key: String) -> CGImage? { cache.object(forKey: key as NSString)?.image }

    nonisolated static func load(_ url: String, _ px: Int) async -> CGImage? {
        let key = "\(url)#\(px)"
        guard let u = Art.sized(url, px), let (data, _) = try? await URLSession.shared.data(from: u) else { return nil }
        return await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let src = CGImageSourceCreateWithData(data as CFData, nil),
                  let raw = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
            // Redrawn as premultiplied BGRA in sRGB, which Core Animation shows without converting.
            let w = raw.width, h = raw.height
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return raw }
            c.interpolationQuality = .high
            c.draw(raw, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let out = c.makeImage() else { return raw }
            cache.setObject(Box(out), forKey: key as NSString, cost: w * h * 4)
            return out
        }.value
    }
}
