import SwiftUI

/// Lyrics that follow the song: the sung line bright and full size, word-timed lines filling as they are
/// sung, the rest smaller and softer. Scrolling with the wheel or trackpad lets you read ahead; three
/// seconds after the last scroll it returns to the sung line. Click a line to play from it.
struct MacLyricsView: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    var align: HorizontalAlignment = .leading

    /// Lines move a little before they are sung, as on Windows and Android; words keep the true time.
    private static let leadMs = 300
    @State private var shown = -1
    @State private var browsing = false
    @State private var back: Task<Void, Never>?

    var body: some View {
        let lines = player.lyrics.lines
        GeometryReader { g in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: align, spacing: 22) {
                        Color.clear.frame(height: g.size.height * 0.38)
                        ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                            LyricLineView(line: line, index: i, current: i == shown, distance: abs(i - shown),
                                          browsing: browsing, translation: model.showTranslation, width: g.size.width)
                                .id(i)
                                .onTapGesture { player.seek(line.startMs) ; settle() }
                        }
                        Color.clear.frame(height: g.size.height * 0.5)
                    }
                    .frame(maxWidth: .infinity, alignment: Alignment(horizontal: align, vertical: .center))
                    .padding(.horizontal, 8)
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
                        let i = player.lyrics.index(at: player.livePositionMs + Self.leadMs)
                        if i != shown {
                            shown = i
                            if !browsing { withAnimation(.spring(response: 0.55, dampingFraction: 0.86)) { proxy.scrollTo(max(0, i), anchor: UnitPoint(x: 0.5, y: 0.38)) } }
                        }
                        try? await Task.sleep(for: .milliseconds(50))
                    }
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

private struct LyricLineView: View {
    @Environment(Player.self) private var player
    @Environment(AppModel.self) private var model
    let line: LyricLine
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
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if current, line.timedWords {
                    TimelineView(.animation) { _ in SungText(line: line, position: player.livePositionMs, size: size, weight: style.font) }
                } else {
                    Text(line.text).font(.system(size: size, weight: style.font))
                }
            }
            if translation, !line.translation.isEmpty {
                Text(line.translation).font(.system(size: size * 0.55 * style.translationScale, weight: .medium)).opacity(0.8)
            }
        }
        .foregroundStyle(.primary)
        .opacity(current ? 1 : browsing || hover ? 0.6 : max(0.22, 0.5 - Double(distance) * 0.06))
        .blur(radius: current || browsing || hover || !style.blur ? 0 : min(3, Double(distance) * 0.7))
        .scaleEffect(current ? 1 : 0.92, anchor: .leading)
        .animation(.spring(response: 0.5, dampingFraction: 0.82), value: current)
        .padding(.vertical, 4).padding(.horizontal, 10)
        .background(hover ? Color.primary.opacity(0.06) : .clear, in: .rect(cornerRadius: 12))
        .contentShape(.rect)
        .onHover { hover = $0 }
    }
}

/// A word-timed line: each word fills left to right as it is sung.
private struct SungText: View {
    let line: LyricLine
    let position: Int
    let size: CGFloat
    let weight: Font.Weight

    var body: some View {
        WordFlow {
            ForEach(Array(line.words.enumerated()), id: \.offset) { _, w in
                let p = w.durationMs <= 0 ? (position >= w.startMs ? 1 : 0) : min(1, max(0, Double(position - w.startMs) / Double(w.durationMs)))
                Text(w.text).font(.system(size: size, weight: weight))
                    .opacity(0.35)
                    .overlay(alignment: .leading) {
                        Text(w.text).font(.system(size: size, weight: weight))
                            .mask(alignment: .leading) {
                                GeometryReader { g in
                                    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: max(0, p - 0.08)),
                                                           .init(color: .clear, location: min(1, p + 0.08))],
                                                   startPoint: .leading, endPoint: .trailing)
                                        .frame(width: g.size.width)
                                }
                            }
                    }
                    .offset(y: p > 0 && p < 1 ? -1.5 : p >= 1 ? -1 : 0)
            }
        }
    }
}
