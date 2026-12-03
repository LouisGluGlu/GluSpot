import SwiftUI

/// Apple-style lyric column with Android's values: the line being read at 0.43 of the height, the rows
/// around it following on their own springs, a drag pausing the following for three seconds.
struct LyricView: View {
    @Environment(Player.self) private var player
    @Environment(AppModel.self) private var model
    let ink: Rgb
    let topFade: CGFloat
    /// False: the tap only brought the controls back.
    let mayTap: () -> Bool
    let sideways: (DragGesture.Value, Bool) -> Void
    /// The lyrics' size before the chosen style scales it (larger in landscape, as on Android).
    var base: Double = 28
    @State private var rows: [Reading.Row] = []
    @State private var active = -1
    @State private var live: Set<Int> = []
    @State private var tops: [Int: CGFloat] = [:]
    @State private var heights: [Int: CGFloat] = [:]
    @State private var pulled: CGFloat = 0
    @State private var pullBase: CGFloat = 0
    @State private var browsing = false
    @State private var axis = 0
    @State private var resume: Task<Void, Never>?

    private var size: Double { base * model.lyricStyle.scale }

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
        .overlay { if rows.isEmpty { Text("纯音乐，或暂无歌词").font(.system(size: 18)).foregroundStyle(Color(ink).opacity(0.55)) } }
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
        .onChange(of: player.seeks) { update() }
    }

    /// The view moves to the next row 350 ms early; words still fill on time.
    private func update() {
        let pos = player.livePositionMs + Reading.leadMs
        let i = rows.lastIndex { $0.startMs <= pos } ?? -1
        if i != active { active = i }
        var now: Set<Int> = []
        for k in max(0, i - 3)..<max(max(0, i - 3), min(rows.count, i + 2)) where k >= 0 {
            guard case .line(let n, let line) = rows[k], !line.aside.isEmpty else { continue }
            let next = n + 1 < player.lyrics.lines.count ? player.lyrics.lines[n + 1] : nil
            if Reading.asideLive(line, next, player.livePositionMs) { now.insert(k) }
        }
        if now != live { live = now }
    }

    private func drag(_ rest: CGFloat, _ height: CGFloat) -> some Gesture {
        // Global: the page moves under the finger, and a local gesture would lose what it moved.
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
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
            LineRow(line: line, next: next, on: on, asideLive: live.contains(i), distance: distance, ink: ink, size: size, style: model.lyricStyle,
                    translation: model.showTranslation, sharp: browsing, moving: player.playing, position: { player.livePositionMs })
                .onTapGesture { tapped(line.startMs) }
        case .gap(let gap):
            GapDots(gap: gap, on: on, moving: player.playing, ink: Color(ink), size: size, center: model.lyricStyle.center, position: { player.livePositionMs })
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
    /// The aside is being read, or breaking up, right now (it may outlast its line).
    let asideLive: Bool
    let distance: Int
    let ink: Rgb
    let size: Double
    let style: LyricStyle
    let translation: Bool
    let sharp: Bool
    let moving: Bool
    let position: () -> Int

    var body: some View {
        let side: HorizontalAlignment = style.center ? .center : .leading
        let text: TextAlignment = style.center ? .center : .leading
        // Far rows are nearly invisible, and off this phone's screen: no blur is spent on them.
        let blur = on || sharp || !style.blur || distance > 8 ? 0 : Reading.blur(distance: distance)
        let look = Reading.alpha(active: on, distance: distance)
        VStack(alignment: side, spacing: 0) {
            Group {
                if on {
                    ReadingLayer(units: Reading.units(line), ink: UIColor(Color(ink)), size: size, weight: style.uiFont, center: style.center, bloom: false, position: position)
                } else {
                    Text(line.text).font(.system(size: size, weight: style.font)).foregroundStyle(Color(ink)).multilineTextAlignment(text)
                }
            }
            .opacity(look)
            .blur(radius: blur)
            if !line.aside.isEmpty { aside(text, look, blur) }
            if translation, !line.translation.isEmpty {
                Text(line.translation).font(.system(size: size * 0.5 * style.translationScale, weight: .semibold))
                    .foregroundStyle(Color(ink).opacity(0.45)).multilineTextAlignment(text)
                    .padding(.top, size * 0.25)
                    .opacity(look)
                    .blur(radius: blur)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(maxWidth: .infinity, alignment: style.center ? .center : .leading)
        .padding(.horizontal, 28)
        .padding(.vertical, size * (Reading.blockGap - 1) / 2)
        .scaleEffect(on ? 1 : Reading.otherScale, anchor: style.center ? .center : .leading)
        .animation(.compose(0.85, 220), value: on)
        .animation(.compose(1, 200), value: sharp)
        .animation(.appleBouncy, value: translation)
        .contentShape(.rect)
    }

    /// The bracketed vocal: every unit glows as it is read, at full ink even when its line is past; then it
    /// breaks into grains and rests as a blur right where it was read.
    @ViewBuilder private func aside(_ text: TextAlignment, _ look: Double, _ blur: Double) -> some View {
        let w = Reading.asideWindow(line, next), small = size * 0.84
        Group {
            if asideLive {
                TimelineView(.animation(minimumInterval: nil, paused: !moving)) { _ in
                    let pos = position()
                    if pos < w.end {
                        ReadingLayer(units: Reading.asideUnits(line, w), ink: UIColor(Color(ink)), size: small, weight: style.uiFont, center: style.center, bloom: true, position: position)
                    } else {
                        AsideDissolve(text: line.aside, phase: min(1, Double(pos - w.end) / Double(Reading.dissolveMs)), ink: Color(ink), size: small, weight: style.uiFont)
                            .offset(y: -small * 0.08).scaleEffect(1 + Reading.sparseGrowth)
                    }
                }
            } else {
                let done = position() >= w.end
                Text(line.aside).font(.system(size: small, weight: style.font)).multilineTextAlignment(text)
                    .foregroundStyle(Color(ink).opacity(Reading.unread))
                    .opacity(look)
                    .blur(radius: done ? max(3, blur) : blur)
                    .offset(y: done ? -small * 0.08 : 0)
                    .scaleEffect(done ? 1 + Reading.sparseGrowth : 1)
            }
        }
        .padding(.top, small * 0.18)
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
