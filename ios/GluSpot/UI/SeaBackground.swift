import SwiftUI

extension Color {
    init(_ c: Rgb) { self.init(.sRGB, red: c.r, green: c.g, blue: c.b) }
}

/// The sea: a vignette field, and the chorus colour growing from below the bottom edge as a soft ball.
struct SeaBackground: View {
    let pair: SeaPlan.Pair
    let plan: SeaPlan
    let position: () -> Int
    let moving: Bool

    var body: some View {
        // Still unless the change is on screen, so the page costs nothing between changes.
        TimelineView(.animation(minimumInterval: nil, paused: !moving || plan.changeEndMs == nil)) { _ in
            let covered = plan.covered(position())
            ZStack {
                Field(v: pair.before.vignette())
                if covered > 0 {
                    Field(v: pair.after.vignette()).mask { Ball(covered: covered) }
                }
            }
        }
        .ignoresSafeArea()
    }
}

private struct Field: View {
    let v: SeaField.Vignette

    var body: some View {
        GeometryReader { g in
            RadialGradient(colors: [Color(v.centre), Color(v.edge)],
                           center: UnitPoint(x: max(0.5, v.x), y: v.y),
                           startRadius: 0, endRadius: max(g.size.width, g.size.height) * 0.85)
        }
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
