import Foundation

struct Rgb: Equatable, Hashable, Sendable {
    var r: Double, g: Double, b: Double
    var value: Double { max(r, g, b) }
    var saturation: Double { value <= 0 ? 0 : (value - min(r, g, b)) / value }
    var lightness: Double { (value + min(r, g, b)) / 2 }
    /// Degrees, or -1 for a grey.
    var hue: Double {
        let d = value - min(r, g, b)
        if d <= 1e-6 { return -1 }
        var h: Double
        if value == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
        else if value == g { h = (b - r) / d + 2 }
        else { h = (r - g) / d + 4 }
        h *= 60
        return h < 0 ? h + 360 : h
    }
    static func hsv(_ hue: Double, _ s: Double, _ v: Double) -> Rgb {
        let m360 = hue.truncatingRemainder(dividingBy: 360)
        let hh = (m360 < 0 ? m360 + 360 : m360) / 60, c = v * s, m = v - c
        let x = c * (1 - abs(hh.truncatingRemainder(dividingBy: 2) - 1))
        switch Int(hh) {
        case 0: return Rgb(r: c + m, g: x + m, b: m)
        case 1: return Rgb(r: x + m, g: c + m, b: m)
        case 2: return Rgb(r: m, g: c + m, b: x + m)
        case 3: return Rgb(r: m, g: x + m, b: c + m)
        case 4: return Rgb(r: x + m, g: m, b: c + m)
        default: return Rgb(r: c + m, g: m, b: x + m)
        }
    }
    func mixed(_ o: Rgb, _ t: Double) -> Rgb { Rgb(r: r + (o.r - r) * t, g: g + (o.g - g) * t, b: b + (o.b - b) * t) }
    static let white = Rgb(r: 1, g: 1, b: 1)
    static let black = Rgb(r: 0, g: 0, b: 0)
}

enum Ink: Sendable { case white, black }

struct SeaField: Equatable, Sendable {
    var color: Rgb
    var ink: Ink
    struct Vignette { var centre: Rgb, edge: Rgb, x: Double, y: Double }

    /// The field shows its own colour in the middle (the same as 纯色), shading a little toward the edges.
    func vignette() -> Vignette {
        Vignette(centre: color, edge: color.mixed(.black, ink == .white ? 0.24 : 0.10), x: 0.5, y: 0.46)
    }
}

/// The colours of a song: 颜色一 is the 纯色 colour (`Tint.album`), 颜色二 the one 随副歌变色 turns to at the
/// chorus. Both are mixed by `Tint.render`.
enum SeaColors {
    static let charcoal = Rgb(r: 22.0 / 255, g: 22.0 / 255, b: 24.0 / 255)
    static let paper = Rgb(r: 242.0 / 255, g: 242.0 / 255, b: 240.0 / 255)
    struct Swatch: Hashable, Sendable { var color: Rgb; var share: Double }

    /// 颜色二 for 随副歌变色: next to 颜色一 (the 纯色 colour, `Tint.album`), the cover's next most vivid or
    /// characteristic colour that is clearly another colour, else a partner (neighbour or contrast) of 颜色一.
    static func second(_ first: Rgb, _ pool: [Swatch]) -> Rgb {
        let coloured = pool.filter { $0.color.hue >= 0 && $0.color.saturation >= 0.15 && $0.share >= 0.003 }
        var candidates: [(color: Rgb, real: Bool)] = []
        for s in coloured where s.share >= 0.03 && s.color.value >= 0.30 && vivid(s.color) >= 0.22 {
            candidates.append((color: s.color, real: true))
        }
        for c in partners(first) { candidates.append((color: c, real: false)) }
        var best = Rgb.hsv(max(0, first.hue) + 150, 0.80, 0.62), bestScore = 0.0
        for c in candidates {
            let s = score(first, c.color, c.real)
            if s > bestScore { best = c.color; bestScore = s }
        }
        return best
    }

    static func vivid(_ c: Rgb) -> Double { pow(c.saturation, 1.2) * (0.35 + 0.65 * c.value) }

    private static func harmony(_ a: Rgb, _ b: Rgb) -> Double {
        var gap = a.hue < 0 || b.hue < 0 ? 0 : abs(a.hue - b.hue)
        gap = min(gap, 360 - gap)
        if gap < 12 { return 0.55 }
        if gap <= 60 { return 1.0 }
        if gap < 75 { return 0.65 }
        if gap <= 120 { return 0.20 }
        return gap <= 165 ? 0.50 : 0.40
    }

    private static func partners(_ f: Rgb) -> [Rgb] {
        let hue = max(0, f.hue)
        let offsets: [Double] = [-40, -28, 28, 40, -150, 150, 180], values: [Double] = [0.42, 0.62, 0.86]
        var out: [Rgb] = []
        for o in offsets { for v in values { out.append(.hsv(hue + o, 0.80, v)) } }
        out.append(.hsv(hue, min(1, f.saturation * 1.05), 0.36))
        return out
    }

    private static func score(_ f: Rgb, _ p: Rgb, _ real: Bool) -> Double {
        let d = distance(f, p)
        if d < 0.16 { return -1 }
        let muddy = p.hue >= 50 && p.hue <= 95 && p.value < 0.6
        let base = 0.50 * harmony(f, p) + 0.28 * vivid(p) + 0.22 * min(1, d / 0.35)
        return base + (real ? 0.12 : 0) - (muddy ? 0.4 : 0)
    }

    private static func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
    static func luminance(_ c: Rgb) -> Double { 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b) }
    static func contrast(_ a: Rgb, _ b: Rgb) -> Double {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    private static func oklab(_ c: Rgb) -> (Double, Double, Double) {
        let r = linear(c.r), g = linear(c.g), b = linear(c.b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let x: Double = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let y: Double = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let z: Double = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        return (x, y, z)
    }

    static func distance(_ a: Rgb, _ b: Rgb) -> Double {
        let p = oklab(a), q = oklab(b)
        let x = p.0 - q.0, y = p.1 - q.1, z = p.2 - q.2
        return (x * x + y * y + z * z).squareRoot()
    }
}

extension Rgb {
    init(hex: Int) { self.init(r: Double(hex >> 16 & 255) / 255, g: Double(hex >> 8 & 255) / 255, b: Double(hex & 255) / 255) }
    var hex: Int { Int((r * 255).rounded()) << 16 | Int((g * 255).rounded()) << 8 | Int((b * 255).rounded()) }
}
