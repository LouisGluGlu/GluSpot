import Foundation

/// One song's sea for both themes, and when the second colour has landed (ms), if known.
struct SeaPlan: Equatable, Sendable {
    struct Pair: Equatable, Sendable { var before: SeaField, after: SeaField }
    var dark: Pair
    var light: Pair
    var changeEndMs: Int?

    static let plain: SeaPlan = {
        let d = SeaField(color: Rgb(r: 16.0 / 255, g: 17.0 / 255, b: 20.0 / 255), ink: .white)
        let l = SeaField(color: Rgb(r: 247.0 / 255, g: 247.0 / 255, b: 245.0 / 255), ink: .black)
        return SeaPlan(dark: Pair(before: d, after: d), light: Pair(before: l, after: l), changeEndMs: nil)
    }()

    func pair(dark isDark: Bool) -> Pair { isDark ? dark : light }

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
}
