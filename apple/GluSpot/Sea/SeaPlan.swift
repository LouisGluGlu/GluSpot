import Foundation

/// One song's sea: 颜色一 (the 纯色 colour) until the chorus, 颜色二 after it, and when the second colour has
/// landed (ms), if known.
struct SeaPlan: Equatable, Sendable {
    struct Pair: Equatable, Sendable { var before: SeaField, after: SeaField }
    var first: Rgb?
    var second: Rgb?
    var changeEndMs: Int?

    static let plain = SeaPlan(first: nil, second: nil, changeEndMs: nil)

    /// Both colours mixed for the theme (the same rule as 纯色); the plain surface without a cover.
    func pair(dark: Bool, mix: Double) -> Pair {
        guard let first else {
            let f = dark ? SeaField(color: Rgb(r: 16.0 / 255, g: 17.0 / 255, b: 20.0 / 255), ink: .white)
                         : SeaField(color: Rgb(r: 247.0 / 255, g: 247.0 / 255, b: 245.0 / 255), ink: .black)
            return Pair(before: f, after: f)
        }
        return Pair(before: Tint.render(first, dark: dark, mix: mix), after: Tint.render(second ?? first, dark: dark, mix: mix))
    }

    /// How much of the page the new colour covers, 0...1 (seaCovered: 1300 ms cover + 900 ms lead).
    func covered(_ pos: Int) -> Double {
        guard let end = changeEndMs else { return 0 }
        let x = min(1, max(0, Double(pos - (end - 2200)) / 2200))
        return Self.curve(x)
    }

    /// cubic-bezier(0.6, 0, 0.3, 1), slow-quick-slow.
    static func curve(_ x: Double) -> Double {
        if x <= 0 || x >= 1 { return x }
        func at(_ t: Double, _ a: Double, _ b: Double) -> Double {
            let u = 1 - t
            return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
        }
        var lo = 0.0, hi = 1.0
        for _ in 0..<24 {
            let mid = (lo + hi) / 2
            if at(mid, 0.6, 0.3) < x { lo = mid } else { hi = mid }
        }
        return at(lo, 0, 1)
    }

    /// 0 is the first ink, 1 the second; the words turn as the ball's edge passes 62 %...28 % from the top.
    func inkTurn(_ covered: Double, aspect: Double) -> Double {
        func coverage(_ fromTop: Double) -> Double {
            let full = hypot(0.5, aspect * 1.12)
            return min(1, max(0, ((1.12 - fromTop) * aspect + full * 0.55 * 0.5) / (full * 1.55)))
        }
        if covered <= 0 { return 0 }
        let lo = coverage(0.62), hi = coverage(0.28)
        let t = min(1, max(0, (covered - lo) / max(1e-6, hi - lo)))
        return t * t * (3 - 2 * t)
    }

    /// The light under the bottom edge while the colour is being pushed up (pushGlow), 0...1.
    func pushGlow(_ pos: Int) -> Double {
        guard let end = changeEndMs, pos >= end - 2300, pos <= end + 600 else { return 0 }
        var glow = 0.0
        for p in Self.pushes {
            let since = (Double(pos - (end - 2200)) - p.at.rounded(.down)) / 1000
            if since < 0 { continue }
            glow = max(glow, (0.35 + 2.2 * p.weight) * min(1, since / 0.18) * exp(-since / 0.26))
        }
        return min(1, max(0, glow))
    }

    /// Push times (ms from the change's beginning) and weights, closer together as it goes.
    private static let pushes: [(at: Double, weight: Double)] = {
        let span = 2200.0, first = min(800, span * 0.25)
        var times: [Double] = [], t = 0.0
        while t < span { times.append(t); t += first * pow(120 / first, t / span) }
        let edges = times.map { $0 / span } + [1]
        let weights = zip(edges, edges.dropFirst()).map { max(0, curve($1) - curve($0)) }
        let total = max(1e-9, weights.reduce(0, +))
        return zip(times, weights).map { (at: $0, weight: $1 / total) }
    }()
}
