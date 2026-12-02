import SwiftUI

/// Lyrics that follow the song: the sung line bright and full size, word-timed lines filling as they are
/// sung, the rest smaller and softer. Scrolling with the wheel or trackpad lets you read ahead; three
/// seconds after the last scroll it returns to the sung line. Click a line to play from it.
struct MacLyricsView: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    var align: HorizontalAlignment = .leading

    /// Lines move a little before they are sung (the phone's lead); words keep the true time.
    private static let leadMs = Reading.leadMs
    @State private var shown = -1
    @State private var browsing = false
    @State private var back: Task<Void, Never>?
    /// Rows whose aside is being read, or breaking up, right now (it may outlast its line).
    @State private var live: Set<Int> = []

    var body: some View {
        let lines = player.lyrics.lines
        GeometryReader { g in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: align, spacing: 0) {
                        Color.clear.frame(height: g.size.height * 0.38)
                        ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                            LyricLineView(line: line, next: i + 1 < lines.count ? lines[i + 1] : nil, asideLive: live.contains(i),
                                          index: i, current: i == shown, distance: abs(i - shown),
                                          browsing: browsing, translation: model.showTranslation, width: g.size.width)
                                .id(i)
                                .onTapGesture { player.seek(line.startMs) ; settle() }
                        }
                        Color.clear.frame(height: g.size.height * 0.5)
                    }
                    .frame(maxWidth: .infinity, alignment: Alignment(horizontal: align, vertical: .center))
                    .padding(.horizontal, 8)
                    .animation(.spring(response: 0.42, dampingFraction: 0.86), value: model.showTranslation)
                }
                .scrollIndicators(.never)
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting || phase == .decelerating { browsing = true; back?.cancel() }
                    if phase == .idle, browsing { settleLater() }
                }
                .task(id: player.current?.id) {
                    shown = -1
                    // The line follows the clock; a quarter of a second is enough to look immediate.
                    while !Task.isCancelled {
                        let pos = player.livePositionMs, all = player.lyrics.lines
                        var now = Set<Int>()
                        for (k, l) in all.enumerated() where !l.aside.isEmpty && Reading.asideLive(l, k + 1 < all.count ? all[k + 1] : nil, pos) { now.insert(k) }
                        if now != live { live = now }
                        let i = player.lyrics.index(at: pos + Self.leadMs)
                        if i != shown {
                            shown = i
                            if !browsing { withAnimation(.spring(response: 0.55, dampingFraction: 0.86)) { proxy.scrollTo(max(0, i), anchor: UnitPoint(x: 0.5, y: 0.38)) } }
                        }
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                }
                .onChange(of: model.showTranslation) {
                    // Rows above grow or shrink: the sung line stays where it is read.
                    if !browsing { withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { proxy.scrollTo(max(0, shown), anchor: UnitPoint(x: 0.5, y: 0.38)) } }
                }
                .onChange(of: browsing) { _, now in
                    if !now { withAnimation(.appleSmooth) { proxy.scrollTo(max(0, shown), anchor: UnitPoint(x: 0.5, y: 0.38)) } }
                }
            }
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                                     .init(color: .black, location: 0.85), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
    }

    private func settleLater() {
        back?.cancel()
        back = Task { try? await Task.sleep(for: .seconds(3)); if !Task.isCancelled { browsing = false } }
    }

    private func settle() { back?.cancel(); browsing = false }
}

/// A blur drawn once into a bitmap (with room for its spread) instead of a live filter the window
/// recomposites every frame: on a 5K 144 Hz screen a dozen live blurs under the reading line cost frames.
/// The phone bakes its blurs the same way (`ReadingLayer.blurred`).
private struct BakedBlur: ViewModifier {
    let radius: Double

    func body(content: Content) -> some View {
        if radius > 0 {
            let room = radius * 3
            content.padding(room).blur(radius: radius).drawingGroup().padding(-room)
        } else {
            content
        }
    }
}

/// One row, as the phone's `LineRow`: the sung line read word by word (rise, fill and glow from the
/// shared `Reading`), the others smaller, softer and blurred by distance. Hover lights a row only while
/// browsing, so the sung line never carries a box during playback.
private struct LyricLineView: View {
    @Environment(Player.self) private var player
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    let line: LyricLine
    let next: LyricLine?
    /// The aside is being read, or breaking up, right now.
    let asideLive: Bool
    let index: Int
    let current: Bool
    let distance: Int
    let browsing: Bool
    let translation: Bool
    let width: CGFloat
    @State private var hover = false

    var body: some View {
        let style = model.lyricStyle
        let size = min(40, max(24, width * 0.045)) * style.scale
        let ink = scheme == .dark ? NSColor.white : NSColor(red: 0.067, green: 0.067, blue: 0.067, alpha: 1)
        let look = browsing ? max(0.5, Reading.alpha(active: current, distance: distance)) : Reading.alpha(active: current, distance: distance)
        // Half the phone's blur: the big desktop page reads the lines around the sung one more easily.
        let blur = current || browsing || !style.blur || distance > 8 ? 0 : Reading.blur(distance: distance) * 0.5
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if current {
                    let player = player
                    MacReadingLayer(units: Reading.units(line), ink: ink, size: size, weight: style.uiFont, center: false,
                                    position: { player.livePositionMs })
                } else {
                    Text(line.text).font(.system(size: size, weight: style.font)).foregroundStyle(Color(nsColor: ink))
                        .modifier(BakedBlur(radius: blur))
                }
            }
            .opacity(look)
            if !line.aside.isEmpty { aside(ink, size, style, look, blur) }
            if translation, !line.translation.isEmpty {
                Text(line.translation).font(.system(size: size * 0.5 * style.translationScale, weight: .semibold))
                    .foregroundStyle(Color(nsColor: ink).opacity(0.45))
                    .modifier(BakedBlur(radius: blur))
                    .padding(.top, size * 0.25)
                    .opacity(look)
                    // 翻译 on/off: the line under it unfolds and folds away instead of jumping.
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: -size * 0.3)).combined(with: .scale(scale: 0.96, anchor: .topLeading)),
                                            removal: .opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading))))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, size * (Reading.blockGap - 1) / 2)
        .background(browsing && hover ? Color.primary.opacity(0.06) : .clear, in: .rect(cornerRadius: 12))
        .scaleEffect(current ? 1 : Reading.otherScale, anchor: .leading)
        .animation(.compose(0.85, 220), value: current)
        .animation(.compose(1, 200), value: browsing)
        .animation(.spring(response: 0.42, dampingFraction: 0.86), value: translation)
        .contentShape(.rect)
        .onHover { hover = $0 }
    }

    /// The bracketed vocal (the phone's `LineRow.aside`): every unit glows as it is read, at full ink even
    /// when its line is past; then it breaks into grains and rests as a blur right where it was read.
    @ViewBuilder private func aside(_ ink: NSColor, _ size: CGFloat, _ style: LyricStyle, _ look: Double, _ blur: Double) -> some View {
        let w = Reading.asideWindow(line, next), small = size * 0.84, player = player
        Group {
            if asideLive {
                TimelineView(.animation(minimumInterval: nil, paused: !player.playing)) { _ in
                    let pos = player.livePositionMs
                    if pos < w.end {
                        MacReadingLayer(units: Reading.asideUnits(line, w), ink: ink, size: small, weight: style.uiFont, center: false, bloom: true,
                                        position: { player.livePositionMs })
                    } else {
                        MacAsideDissolve(text: line.aside, phase: min(1, Double(pos - w.end) / Double(Reading.dissolveMs)), ink: Color(nsColor: ink),
                                         size: small, weight: style.uiFont)
                            .offset(y: -small * 0.08).scaleEffect(1 + Reading.sparseGrowth)
                    }
                }
            } else {
                let done = player.livePositionMs >= w.end
                Text(line.aside).font(.system(size: small, weight: style.font))
                    .foregroundStyle(Color(nsColor: ink).opacity(Reading.unread))
                    .opacity(look)
                    .blur(radius: done ? max(3, blur) : blur)
                    .offset(y: done ? -small * 0.08 : 0)
                    .scaleEffect(done ? 1 + Reading.sparseGrowth : 1)
            }
        }
        .padding(.top, small * 0.18)
    }
}
