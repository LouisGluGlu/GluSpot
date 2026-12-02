import SwiftUI

/// The player page over the window. Four layouts — 专辑外歌词, 仅专辑封面, 播放列表, 专辑块 — stepped
/// through with Tab or the switcher at the top. Below 760 pt wide it takes the phone's portrait arrangement.
/// Esc or the chevron closes it.
struct MacPlayerPage: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(MacShellState.self) private var shell
    @Environment(\.colorScheme) private var scheme
    @State private var chromeShown = true
    @State private var idle: Task<Void, Never>?

    private static let narrowBelow: CGFloat = 760

    var body: some View {
        GeometryReader { g in
            let narrow = g.size.width < Self.narrowBelow
            let layout = effectiveLayout
            ZStack {
                PlayerBackdrop(dark: scheme == .dark).ignoresSafeArea()
                VStack(spacing: 0) {
                    topBar(narrow: narrow)
                    content(layout, narrow: narrow, size: g.size)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .id(layout)
                        .transition(.asymmetric(insertion: .scale(scale: 0.96).combined(with: .opacity), removal: .opacity))
                    if layout != .cover || narrow == false { bottomBar(narrow: narrow, layout: layout) }
                }
            }
            .animation(.appleSnappy, value: layout)
            .animation(.appleSmooth, value: narrow)
        }
        .onExitCommand { withAnimation(.appleSheet) { shell.playerUp = false } }
        .onContinuousHover { phase in if case .active = phase { wake() } }
        .onAppear { wake() }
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
                Image(systemName: "chevron.down").font(.title3.weight(.semibold)).frame(width: 30, height: 30)
            }
            .buttonStyle(.plain).help("关闭播放页（Esc）")
            Spacer()
            LayoutButton().glassEffect(.regular.interactive(), in: .capsule)
        }
        .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 4)
        .opacity(chromeShown ? 1 : 0)
    }

    private func bottomBar(narrow: Bool, layout: PlayerLayout) -> some View {
        VStack(spacing: 10) {
            MacProgress()
            HStack {
                Button { Task { if let s = player.current { await model.toggleLike(s) } } } label: {
                    Image(systemName: player.current.map { model.liked.contains($0.id) } == true ? "heart.fill" : "heart")
                }
                .buttonStyle(.borderless).help("喜欢（⇧⌘L）")
                Spacer()
                MacTransportButtons(size: narrow ? 18 : 20)
                Spacer()
                Button { player.repeatMode = player.repeatMode == .all ? .one : .all } label: {
                    Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                }
                .buttonStyle(.borderless)
            }
            .font(.title3)
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .frame(maxWidth: 560)
        .padding(.horizontal, 20).padding(.bottom, 18)
        .opacity(chromeShown || layout == .cover ? 1 : 0)
    }

    /// The chrome fades after the pointer rests, as the desktop player page does; moving brings it back.
    private func wake() {
        if !chromeShown { withAnimation(.easeOut(duration: 0.2)) { chromeShown = true } }
        idle?.cancel()
        idle = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled, effectiveLayout != .cover { withAnimation(.easeInOut(duration: 0.6)) { chromeShown = false } }
        }
    }

    // MARK: layouts

    @ViewBuilder
    private func content(_ layout: PlayerLayout, narrow: Bool, size: CGSize) -> some View {
        switch layout {
        case .lyrics:
            if narrow {
                VStack(spacing: 0) {
                    SongHeader(cover: 56).padding(.horizontal, 22).padding(.vertical, 8)
                        .onTapGesture { next() }
                    MacLyricsView(align: .leading)
                }
            } else {
                HStack(spacing: 0) {
                    CoverColumn(side: min(size.width * 0.32, size.height * 0.5), tap: next)
                        .frame(width: size.width * 0.42)
                    MacLyricsView(align: .leading).padding(.trailing, 40)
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
                    MacQueueList()
                }
            } else {
                HStack(spacing: 0) {
                    CoverColumn(side: min(size.width * 0.3, size.height * 0.5), tap: next).frame(width: size.width * 0.42)
                    MacQueueList().padding(.trailing, 32)
                }
            }
        case .wall:
            MacAlbumWall(cols: narrow ? 4 : max(6, Int(size.width / 120)))
        }
    }
}

/// One button for the four layouts: it shows the layout on screen, and each click (or Tab, or a click on
/// the cover) steps to the next, the glyph turning into the next one's.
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
    let side: CGFloat

    var body: some View {
        CoverImage(url: player.current?.artworkUrl ?? "", px: 800, radius: side * 0.06)
            .frame(width: side, height: side)
            .shadow(color: .black.opacity(0.3), radius: 24, y: 12)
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
            Text(player.current?.artist ?? "").font(.title3).foregroundStyle(.secondary).lineLimit(1)
        }
        .multilineTextAlignment(center ? .center : .leading)
    }
}

/// The narrow layouts' header: a small cover and the song; clicking returns to the big cover.
private struct SongHeader: View {
    @Environment(Player.self) private var player
    let cover: CGFloat

    var body: some View {
        HStack(spacing: 12) {
            CoverImage(url: player.current?.artworkUrl ?? "", px: 200, radius: 10).frame(width: cover, height: cover)
            VStack(alignment: .leading, spacing: 2) {
                Text(player.current?.title ?? "").font(.headline).lineLimit(1)
                Text(player.current?.artist ?? "").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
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
            .onAppear { proxy.scrollTo(player.index, anchor: .center) }
        }
    }
}
