import SwiftUI

extension Color {
    init(_ c: Rgb) { self.init(.sRGB, red: c.r, green: c.g, blue: c.b) }
}

/// The player's background in the chosen style. The sea keeps its own colours in light and dark;
/// dark only deepens it a little (Android PlayerBackdrop).
struct PlayerBackdrop: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    let dark: Bool

    var body: some View {
        switch model.background {
        case .sea:
            // The calmer of 颜色一 / 颜色二 first, the more vivid at the chorus, mixed by the same rule.
            let pair = player.plan.pair(dark: dark, mix: model.mix)
            // Only the seconds around the change move; the rest of the song the field is still.
            let near = player.plan.changeEndMs.map { abs(player.positionMs - $0) < 4000 } ?? false
            SeaBackground(pair: pair, plan: player.plan, position: { player.livePositionMs }, moving: player.playing && near)
                .animation(.timingCurve(0.6, 0, 0.3, 1, duration: 1.5), value: pair)
        case .solid:
            Color(player.tint.map { Tint.solidSurface($0, dark: dark, mix: model.mix) } ?? (dark ? Ambient.darkBase : Ambient.lightBase))
                .animation(.easeInOut(duration: 1.5), value: player.tint)
        case .dynamic:
            BlobBackground(pool: player.pool, dark: dark, moving: player.playing)
        case .none:
            Color(dark ? Ambient.darkBase : Ambient.lightBase)
        }
    }
}

/// The sea: a vignette field, and the chorus colour growing from below the bottom edge as a soft ball.
struct SeaBackground: View {
    let pair: SeaPlan.Pair
    let plan: SeaPlan
    let position: () -> Int
    let moving: Bool

    var body: some View {
        // Still unless the change is under way, so the page costs nothing the rest of the song.
        TimelineView(.animation(minimumInterval: nil, paused: !moving || plan.changeEndMs == nil)) { _ in
            let pos = position()
            let covered = plan.covered(pos), push = plan.pushGlow(pos)
            ZStack {
                Field(v: pair.before.vignette())
                if covered > 0 { Field(v: pair.after.vignette()).mask { Ball(covered: covered) } }
                if push > 0.01 { PushLight(level: push, color: pair.after.vignette().centre.mixed(.white, 0.55)) }
            }
        }
        .ignoresSafeArea()
    }
}

private struct Field: View {
    let v: SeaField.Vignette

    var body: some View {
        GeometryReader { g in
            RadialGradient(colors: [Color(v.centre), Color(v.edge)], center: UnitPoint(x: max(0.5, v.x), y: v.y),
                           startRadius: 0, endRadius: max(g.size.width, g.size.height) * 0.85)
        }
    }
}

/// One light from below the bottom edge for the change's pushes.
private struct PushLight: View {
    let level: Double
    let color: Rgb

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let reach = max(1, min(h * (0.40 + 0.06 * level), w * 0.50))
            let across = max(w * 0.42, min(w * 0.70, reach * 1.25))
            RadialGradient(stops: [.init(color: Color(color).opacity(0.62 * level), location: 0),
                                   .init(color: Color(color).opacity(0.26 * level), location: 0.40),
                                   .init(color: Color(color).opacity(0), location: 1)],
                           center: .center, startRadius: 0, endRadius: reach)
                .frame(width: reach * 2, height: reach * 2)
                .scaleEffect(x: across / reach, y: 1)
                .position(x: w * 0.5, y: h * 1.08)
        }
        .allowsHitTesting(false)
    }
}

/// The ball's soft edge: the feather follows smoothstep in sixteen stops, so it never bands.
private struct Ball: View {
    let covered: Double

    var body: some View {
        GeometryReader { g in
            let full = hypot(g.size.width * 0.5, g.size.height * 1.12)
            let outer = max(1, full * 1.55 * covered)
            let inner = min(0.999, max(0, (outer - full * 0.55) / outer))
            if covered >= 1 { Color.black } else {
                RadialGradient(stops: Self.stops(inner), center: UnitPoint(x: 0.5, y: 1.12), startRadius: 0, endRadius: outer)
            }
        }
    }

    private static func stops(_ inner: Double) -> [Gradient.Stop] {
        var out = [Gradient.Stop(color: .black, location: 0)]
        for k in 0...15 {
            let f = Double(k) / 15
            out.append(Gradient.Stop(color: .black.opacity(1 - f * f * (3 - 2 * f)), location: inner + (1 - inner) * f))
        }
        return out
    }
}

/// 灵动背景: the cover's colours drifting over the theme's base. Drawn at a quarter of the size and
/// scaled up: it is all blur, so nothing is lost and the phone does a sixteenth of the work.
struct BlobBackground: View {
    let pool: [SeaColors.Swatch]
    let dark: Bool
    let moving: Bool
    @State private var start = Date()

    var body: some View {
        let blobs = Ambient.blobs(pool, dark: dark)
        let base = dark ? Ambient.darkBase : Ambient.lightBase
        let spread = 1 + 0.45 * min(1, SeaColors.luminance(base) / Ambient.maxLuminance)
        GeometryReader { g in
            let w = g.size.width / 4, h = g.size.height / 4
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !moving)) { time in
                Canvas { context, _ in
                    let t = time.date.timeIntervalSince(start) * Ambient.intensity
                    context.addFilter(.blur(radius: max(w, h) * 0.055 * 1.6 * 0.577))
                    context.drawLayer { layer in
                        for (i, b) in blobs.enumerated() {
                            let p = Ambient.contour(width: w, height: h, index: i, t: t, strength: b.strength * spread)
                            layer.fill(Self.path(p), with: .color(Color(b.color).opacity(0.92)))
                        }
                    }
                }
            }
            .frame(width: w, height: h)
            .scaleEffect(4, anchor: .topLeading)
            .id(pool)
            .transition(.opacity)
        }
        .animation(.easeInOut(duration: 1.2), value: pool)
        .background(Color(base))
        .ignoresSafeArea()
    }

    private static func path(_ p: [(x: Double, y: Double)]) -> Path {
        let n = p.count
        var path = Path()
        path.move(to: CGPoint(x: p[0].x, y: p[0].y))
        for v in 0..<n {
            let a = p[(v + n - 1) % n], s = p[v], e = p[(v + 1) % n], f = p[(v + 2) % n]
            path.addCurve(to: CGPoint(x: e.x, y: e.y), control1: CGPoint(x: s.x + (e.x - a.x) / 6, y: s.y + (e.y - a.y) / 6),
                          control2: CGPoint(x: e.x - (f.x - s.x) / 6, y: e.y - (f.y - s.y) / 6))
        }
        path.closeSubpath()
        return path
    }
}
