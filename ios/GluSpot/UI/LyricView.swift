import SwiftUI

/// Scrolling lyrics: the sung line fills word by word; dragging pauses following for three seconds.
struct LyricView: View {
    @Environment(Player.self) private var player
    let ink: Color
    let translation: Bool
    @State private var active = -1
    @State private var gap: LyricGap?
    @State private var browsing = false
    @State private var settle: Task<Void, Never>?

    var body: some View {
        let lyrics = player.lyrics
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(lyrics.lines.indices, id: \.self) { i in
                        if i == 0, let gap, gap.afterLine < 0 { Dots(gap: gap, ink: ink, position: { player.livePositionMs }) }
                        LineView(line: lyrics.lines[i], on: i == active, moving: player.playing, ink: ink, translation: translation,
                                 position: { player.livePositionMs })
                            .opacity(i == active ? 1 : browsing ? 0.6 : max(0.2, 0.5 - 0.07 * Double(abs(i - active))))
                            .blur(radius: browsing || i == active ? 0 : min(3, 0.6 * Double(abs(i - active))))
                            .onTapGesture { player.seek(lyrics.lines[i].startMs); player.resume(); browsing = false }
                            .id(i)
                        if let gap, gap.afterLine == i { Dots(gap: gap, ink: ink, position: { player.livePositionMs }) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 180)
                .padding(.horizontal, 24)
            }
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { settle?.cancel(); browsing = true }
                if phase == .idle, browsing {
                    settle?.cancel()
                    settle = Task {
                        try? await Task.sleep(for: .seconds(3))
                        if Task.isCancelled { return }
                        browsing = false
                        follow(proxy)
                    }
                }
            }
            .onChange(of: active) { if !browsing { follow(proxy) } }
            .onChange(of: browsing) { if !browsing { follow(proxy) } }
            .onAppear { update(); follow(proxy) }
        }
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                                   .init(color: .black, location: 0.85), .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
        // A line can change between the player's quarter-second ticks, so look more often while playing.
        .task(id: player.playing) {
            update()
            while player.playing, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                update()
            }
        }
        .onChange(of: player.lyrics) { active = -1; update() }
        .overlay { if lyrics.lines.isEmpty { Text("暂无歌词").foregroundStyle(ink.opacity(0.5)) } }
    }

    private func update() {
        let pos = player.livePositionMs
        let i = player.lyrics.index(at: pos)
        if i != active { active = i }
        let g = LyricGap.of(player.lyrics.lines).first { $0.startMs <= pos && pos < $0.endMs }
        if g != gap { withAnimation(.smooth) { gap = g } }
    }

    private func follow(_ proxy: ScrollViewProxy) {
        guard !player.lyrics.lines.isEmpty else { return }
        withAnimation(.spring(response: 0.55, dampingFraction: 0.86)) { proxy.scrollTo(max(0, active), anchor: UnitPoint(x: 0.5, y: 0.38)) }
    }
}

private struct LineView: View {
    let line: LyricLine
    let on: Bool
    let moving: Bool
    let ink: Color
    let translation: Bool
    let position: () -> Int

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            row(line.text, line.words, 28)
            if !line.aside.isEmpty { row(line.aside, line.asideWords, 19).opacity(0.8) }
            if translation, !line.translation.isEmpty {
                Text(line.translation).font(.system(size: 16, weight: .medium)).foregroundStyle(ink.opacity(0.7))
            }
        }
        .contentShape(.rect)
    }

    @ViewBuilder private func row(_ text: String, _ words: [LyricWord], _ size: CGFloat) -> some View {
        let font = Font.system(size: size, weight: .heavy)
        if on, !words.isEmpty {
            TimelineView(.animation(minimumInterval: nil, paused: !moving)) { _ in
                let pos = position()
                WordFlow {
                    ForEach(words.indices, id: \.self) { i in
                        let w = words[i]
                        let p = min(1, max(0, Double(pos - w.startMs) / Double(max(1, w.durationMs))))
                        Text(w.text).font(font).fixedSize().foregroundStyle(ink.opacity(0.35))
                            .overlay {
                                Text(w.text).font(font).fixedSize().foregroundStyle(ink).mask {
                                    LinearGradient(stops: [.init(color: .black, location: max(0, p * 1.2 - 0.2)),
                                                           .init(color: .clear, location: min(1, p * 1.2))],
                                                   startPoint: .leading, endPoint: .trailing)
                                        .opacity(p <= 0 ? 0 : 1)
                                }
                            }
                            .offset(y: -1.5 * p)
                    }
                }
            }
        } else if !words.isEmpty {
            // The same layout as the sung line, so nothing moves when it lights up.
            WordFlow { ForEach(words.indices, id: \.self) { Text(words[$0].text).font(font).fixedSize().foregroundStyle(ink) } }
        } else {
            Text(text).font(font).foregroundStyle(ink)
        }
    }
}

/// Words left to right, wrapping at the width.
struct WordFlow: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let p = place(bounds.width, subviews)
        for (v, at) in zip(subviews, p.points) {
            v.place(at: CGPoint(x: bounds.minX + at.x, y: bounds.minY + at.y), anchor: .topLeading, proposal: .unspecified)
        }
    }

    private func place(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        var points: [CGPoint] = []
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width + 0.5 { x = 0; y += rowHeight + 2; rowHeight = 0 }
            points.append(CGPoint(x: x, y: y))
            x += s.width
            rowHeight = max(rowHeight, s.height)
            widest = max(widest, x)
        }
        return (CGSize(width: widest, height: y + rowHeight), points)
    }
}

/// Three dots that fill over a stretch with no singing.
private struct Dots: View {
    let gap: LyricGap
    let ink: Color
    let position: () -> Int

    var body: some View {
        TimelineView(.animation) { _ in
            let p = gap.progress(position()) * 3
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(ink.opacity(0.25 + 0.75 * min(1, max(0, p - Double(i))))).frame(width: 11, height: 11)
                }
            }
        }
    }
}
