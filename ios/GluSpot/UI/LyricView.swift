import SwiftUI

/// Apple-style lyric column with Android's values: the line being read at 0.43 of the height, the rows
/// around it following on their own springs, a drag pausing the following for three seconds.
struct LyricView: View {
    @Environment(Player.self) private var player
    @Environment(AppModel.self) private var model
    let ink: Color
    let topFade: CGFloat
    /// False: the tap only brought the controls back.
    let mayTap: () -> Bool
    let sideways: (DragGesture.Value, Bool) -> Void
    @State private var rows: [Reading.Row] = []
    @State private var active = -1
    @State private var tops: [Int: CGFloat] = [:]
    @State private var heights: [Int: CGFloat] = [:]
    @State private var pulled: CGFloat = 0
    @State private var pullBase: CGFloat = 0
    @State private var browsing = false
    @State private var axis = 0
    @State private var resume: Task<Void, Never>?

    private var size: Double { 28 * model.lyricStyle.scale }

    var body: some View {
        GeometryReader { g in
            let target = max(0, active)
            let rest = g.size.height * Reading.anchor - (tops[target] ?? 0)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows.indices, id: \.self) { i in
                    let distance = active < 0 ? i + 1 : abs(i - active)
                    let steps = Double(min(5, max(0, i - (target - 1))))
                    row(i, distance)
                        .offset(y: rest + pulled)
                        .animation(browsing ? nil : .compose(1, 220 + 13 * steps).delay(0.028 * steps), value: rest)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("lyrics")) } action: { tops[i] = $0.minY; heights[i] = $0.height }
                }
            }
            .coordinateSpace(.named("lyrics"))
            .frame(width: g.size.width, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: g.size.width, height: g.size.height, alignment: .top)
            .contentShape(.rect)
            .gesture(drag(rest, g.size.height))
        }
        .clipped()
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: topFade)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 24)
            }
        }
        .overlay { if rows.isEmpty { Text("纯音乐，或暂无歌词").font(.system(size: 18)).foregroundStyle(ink.opacity(0.55)) } }
        .onChange(of: player.lyrics, initial: true) {
            resume?.cancel()
            browsing = false
            pulled = 0
            tops = [:]
            rows = Reading.rows(player.lyrics.lines)
            active = -1
            update()
        }
        .task(id: player.playing) {
            update()
            while player.playing, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33))
                update()
            }
        }
        .onChange(of: player.positionMs) { update() }
    }

    /// The view moves to the next row 350 ms early; words still fill on time.
    private func update() {
        let pos = player.livePositionMs + Reading.leadMs
        let i = rows.lastIndex { $0.startMs <= pos } ?? -1
        if i != active { active = i }
    }

    private func drag(_ rest: CGFloat, _ height: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { d in
                if axis == 0 { axis = abs(d.translation.height) >= abs(d.translation.width) ? 1 : 2; pullBase = pulled }
                if axis == 2 { sideways(d, false); return }
                resume?.cancel()
                browsing = true
                pulled = pullBase + d.translation.height
            }
            .onEnded { d in
                let was = axis
                axis = 0
                if was == 2 { sideways(d, true); return }
                // Never past the first or the last row.
                let last = tops[rows.count - 1] ?? 0, anchor = height * Reading.anchor
                let to = min(anchor - rest, max(anchor - last - rest, pullBase + d.predictedEndTranslation.height))
                withAnimation(.interpolatingSpring(stiffness: 60, damping: 16)) { pulled = to }
                resume = Task {
                    try? await Task.sleep(for: .seconds(3))
                    if !Task.isCancelled { follow() }
                }
            }
    }

    private func follow() {
        resume?.cancel()
        withAnimation(.appleSmooth) { pulled = 0; browsing = false }
    }

    @ViewBuilder private func row(_ i: Int, _ distance: Int) -> some View {
        let on = i == active
        switch rows[i] {
        case .line(let n, let line):
            let next = n + 1 < player.lyrics.lines.count ? player.lyrics.lines[n + 1] : nil
            LineRow(line: line, next: next, on: on, distance: distance, ink: ink, size: size, style: model.lyricStyle,
                    translation: model.showTranslation, sharp: browsing, moving: player.playing, position: { player.livePositionMs })
                .onTapGesture { tapped(line.startMs) }
        case .gap(let gap):
            GapDots(gap: gap, on: on, moving: player.playing, ink: ink, size: size, center: model.lyricStyle.center, position: { player.livePositionMs })
                .opacity(Reading.alpha(active: on, distance: distance))
                .scaleEffect(on ? 1 : Reading.otherScale, anchor: model.lyricStyle.center ? .center : .leading)
                .animation(.compose(0.85, 220), value: on)
                .onTapGesture { tapped(gap.startMs) }
        }
    }

    private func tapped(_ ms: Int) {
        guard mayTap() else { return }
        Haptics.tick()
        player.seek(ms)
        follow()
    }
}

private struct LineRow: View {
    let line: LyricLine
    let next: LyricLine?
    let on: Bool
    let distance: Int
    let ink: Color
    let size: Double
    let style: LyricStyle
    let translation: Bool
    let sharp: Bool
    let moving: Bool
    let position: () -> Int

    var body: some View {
        let side: HorizontalAlignment = style.center ? .center : .leading
        let text: TextAlignment = style.center ? .center : .leading
        let blur = on || sharp || !style.blur ? 0 : Reading.blur(distance: distance)
        VStack(alignment: side, spacing: 0) {
            Group {
                if on {
                    TimelineView(.animation(minimumInterval: nil, paused: !moving)) { _ in
                        let pos = position()
                        ReadingLine(units: Reading.units(line), pos: pos, ink: ink, size: size, weight: style.font, center: style.center, bloom: false)
                    }
                } else {
                    Text(line.text).font(.system(size: size, weight: style.font)).foregroundStyle(ink).multilineTextAlignment(text)
                }
            }
            if !line.aside.isEmpty { aside(text) }
            if translation, !line.translation.isEmpty {
                Text(line.translation).font(.system(size: size * 0.5 * style.translationScale, weight: .semibold))
                    .foregroundStyle(ink.opacity(0.45)).multilineTextAlignment(text)
                    .padding(.top, size * 0.25)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(maxWidth: .infinity, alignment: style.center ? .center : .leading)
        .padding(.horizontal, 28)
        .padding(.vertical, size * (Reading.blockGap - 1) / 2)
        .scaleEffect(on ? 1 : Reading.otherScale, anchor: style.center ? .center : .leading)
        .opacity(Reading.alpha(active: on, distance: distance))
        // Far rows are nearly invisible, and off this phone's screen: no blur is spent on them.
        .blur(radius: distance > 8 ? 0 : blur)
        .animation(.compose(0.85, 220), value: on)
        .animation(.compose(1, 200), value: sharp)
        .animation(.appleBouncy, value: translation)
        .contentShape(.rect)
    }

    /// The bracketed vocal: read on its own window with every unit glowing, then settling into a blur.
    @ViewBuilder private func aside(_ text: TextAlignment) -> some View {
        let w = Reading.asideWindow(line, next), small = size * 0.84
        let timed = line.asideStartMs >= 0 && !line.asideWords.isEmpty
        TimelineView(.animation(minimumInterval: nil, paused: !moving || !(on || Reading.asideLive(line, next, position())))) { _ in
            let pos = position()
            if pos >= w.start, pos < w.end {
                let pieces = Reading.pieces(line.aside), span = max(1, w.end - w.start) / max(1, pieces.count)
                let units = timed ? Reading.units(line.asideWords) : pieces.enumerated().map {
                    ReadUnit(text: $0.element.text, startMs: w.start + $0.offset * span, durationMs: span, spaceAfter: $0.element.space)
                }
                ReadingLine(units: units, pos: pos, ink: ink, size: small, weight: style.font, center: style.center, bloom: true)
            } else {
                let settled = pos < w.end ? 0 : Reading.smooth(Double(pos - w.end) / Double(Reading.dissolveMs))
                Text(line.aside).font(.system(size: small, weight: style.font)).multilineTextAlignment(text)
                    .foregroundStyle(ink.opacity(pos < w.end ? Reading.unread : 1 - (1 - Reading.unread) * settled))
                    .blur(radius: 3 * settled)
                    .offset(y: pos < w.end ? 0 : -small * 0.08)
            }
        }
        .padding(.top, small * 0.18)
    }
}

/// A line read unit by unit: a feathered front in each, one shared rise, long notes floating letter by letter.
private struct ReadingLine: View {
    let units: [ReadUnit]
    let pos: Int
    let ink: Color
    let size: Double
    let weight: Font.Weight
    let center: Bool
    let bloom: Bool

    var body: some View {
        let progress = units.map { $0.progress(pos) }
        let sentence = progress.isEmpty ? 0 : progress.reduce(0, +) / Double(progress.count)
        WordFlow(center: center) {
            ForEach(units.indices, id: \.self) { i in
                let u = units[i]
                let spoken = Reading.isCjk(u.text) ? u.text.count : 1
                let sparse = Double(u.durationMs) / Double(max(1, spoken)) >= Reading.sparseMsPerUnit
                Group {
                    if sparse, !bloom {
                        let glyphs = Array(u.text), clock = Double(pos - u.startMs) / Double(max(1, u.durationMs))
                        HStack(spacing: 0) {
                            ForEach(glyphs.indices, id: \.self) { k in
                                let f = Reading.glyph(clock, k, glyphs.count)
                                wiped(String(glyphs[k]), f.read, 1, glow: f.glow).scaleEffect(f.scale).offset(y: -size * 0.12 * f.lift)
                            }
                        }
                    } else {
                        let level = bloom && progress[i] > 0 ? 0.5 + 0.5 * Reading.smooth(progress[i]) : 0
                        wiped(u.text, progress[i], max(1, u.text.count), glow: Reading.sparseGlow * level)
                            .scaleEffect(1 + Reading.sparseGrowth * level)
                            .offset(y: -size * 0.08 * Reading.lift(sentence, i, units.count))
                    }
                }
                .padding(.trailing, u.spaceAfter ? size * 0.26 : 0)
            }
        }
    }

    private func wiped(_ text: String, _ p: Double, _ chars: Int, glow: Double) -> some View {
        let t = Text(text).font(.system(size: size, weight: weight)).fixedSize()
        let feather = 0.75 / Double(chars), front = (1 + feather) * p
        return t.foregroundStyle(ink.opacity(Reading.unread))
            .overlay {
                if p > 0 {
                    t.foregroundStyle(ink).mask {
                        if p >= 1 { Rectangle() } else {
                            LinearGradient(stops: [.init(color: .black, location: min(1, max(0, front - feather))),
                                                   .init(color: .clear, location: min(1, max(0, front)))],
                                           startPoint: .leading, endPoint: .trailing)
                        }
                    }
                }
            }
            .background { if glow > 0.01 { t.foregroundStyle(ink.opacity(glow)).blur(radius: size * 0.26 * glow / Reading.sparseGlow) } }
    }
}

/// Words left to right, wrapping at the width.
struct WordFlow: Layout {
    var center = false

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
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0, first = 0
        var points: [CGPoint] = []
        func close(_ end: Int) {
            widest = max(widest, x)
            if center, width.isFinite { for k in first..<end { points[k].x += (width - x) / 2 } }
        }
        for (i, v) in subviews.enumerated() {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width + 0.5 { close(i); first = i; x = 0; y += rowHeight; rowHeight = 0 }
            points.append(CGPoint(x: x, y: y))
            x += s.width
            rowHeight = max(rowHeight, s.height)
        }
        close(subviews.count)
        return (CGSize(width: center && width.isFinite ? width : widest, height: y + rowHeight), points)
    }
}

/// Three dots that light one after another over a stretch with no singing.
private struct GapDots: View {
    let gap: LyricGap
    let on: Bool
    let moving: Bool
    let ink: Color
    let size: Double
    let center: Bool
    let position: () -> Int

    var body: some View {
        let r = max(4, size * 0.17)
        TimelineView(.animation(minimumInterval: nil, paused: !on || !moving)) { _ in
            let front = on ? gap.progress(position()) * 3 : 0
            HStack(spacing: r * 1.35) {
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(ink.opacity(Reading.unread + (1 - Reading.unread) * Reading.smooth(front - Double(i)))).frame(width: r * 2, height: r * 2)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: size * 1.22, alignment: center ? .center : .leading)
        .padding(.horizontal, 28)
        .padding(.vertical, size * (Reading.blockGap - 1) / 2)
        .contentShape(.rect)
    }
}
