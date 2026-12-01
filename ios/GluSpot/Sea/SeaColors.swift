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

    func vignette() -> Vignette {
        let hue = max(0, color.hue), sat = color.saturation, v = color.value
        let neutral = color.hue < 0 || sat < 0.12
        if ink == .white {
            if neutral || sat < 0.5 {
                return Vignette(centre: .hsv(hue, neutral ? 0 : sat * 0.62, min(0.62, 0.22 + v * 0.75)),
                                edge: .hsv(hue, neutral ? 0 : min(1, sat * 0.9), min(0.13, v * 0.35)), x: 0.36, y: 0.46)
            }
            return Vignette(centre: .hsv(hue, sat * 0.62, 0.60), edge: .hsv(hue + 20, min(1, sat * 0.9), 0.13), x: 0.36, y: 0.46)
        }
        return Vignette(centre: .hsv(hue, neutral ? 0 : min(1, sat * 0.95), neutral ? 0.93 : 0.78),
                        edge: .hsv(hue, neutral ? 0 : min(1, sat * 1.05), neutral ? 0.62 : 0.42), x: 0.5, y: 0.5)
    }
}

/// The two field colours of a song (Android SeaColors.kt): the cover's most vivid colour lands after the change.
enum SeaColors {
    static let charcoal = Rgb(r: 22.0 / 255, g: 22.0 / 255, b: 24.0 / 255)
    static let paper = Rgb(r: 242.0 / 255, g: 242.0 / 255, b: 240.0 / 255)
    struct Swatch: Equatable, Sendable { var color: Rgb; var share: Double }

    static func pick(_ pool: [Swatch]) -> (before: SeaField, after: SeaField) {
        let coloured = pool.filter { $0.color.hue >= 0 && $0.color.saturation >= 0.15 && $0.share >= 0.003 }
        guard var top = coloured.first else {
            return (SeaField(color: charcoal, ink: .white), SeaField(color: paper, ink: .black))
        }
        for s in coloured where (vivid(s.color), s.share) > (vivid(top.color), top.share) { top = s }
        let feature = enrich(top.color)
        var candidates: [(color: Rgb, real: Bool)] = []
        for s in coloured where s.share >= 0.05 && s.color != top.color && s.color.value >= 0.30 && vivid(s.color) >= 0.22 {
            candidates.append((color: enrich(s.color), real: true))
        }
        for c in partners(feature) { candidates.append((color: c, real: false)) }
        let after = tasteful(feature, nil)
        let other: Ink = after.ink == .black ? .white : .black
        var best = Rgb.hsv(feature.hue + 150, 0.80, 0.62), bestScore = 0.0
        for c in candidates {
            var s = score(feature, c.color, c.real)
            if s > 0, naturalInk(c.color) == other { s += 0.30 }
            if s > bestScore { best = c.color; bestScore = s }
        }
        return (tasteful(best, other), after)
    }

    /// The same two colours lightened until black words read (light theme).
    static func pickLight(_ pool: [Swatch]) -> (before: SeaField, after: SeaField) {
        let p = pick(pool)
        return (tasteful(p.before.color, .black), tasteful(p.after.color, .black))
    }

    static func vivid(_ c: Rgb) -> Double { pow(c.saturation, 1.2) * (0.35 + 0.65 * c.value) }

    static func enrich(_ c: Rgb) -> Rgb {
        c.hue < 0 ? c : .hsv(c.hue, max(0.70, min(1, c.saturation * 1.12)), max(0.50, min(0.92, c.value)))
    }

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

    static func naturalInk(_ c: Rgb) -> Ink {
        let warm = c.hue >= 0 && (c.hue >= 330 || c.hue <= 65) && c.saturation > 0.25
        if warm { return .black }
        return c.lightness < 0.62 ? .white : .black
    }

    /// The colour adjusted until its ink reads (4.5:1 white, 5.6:1 black).
    static func tasteful(_ color: Rgb, _ want: Ink?) -> SeaField {
        let ink = want ?? naturalInk(color)
        let target = ink == .black ? Rgb.black : Rgb.white
        var c = color
        for _ in 0..<40 {
            if contrast(c, target) >= (ink == .black ? 5.6 : 4.5) { break }
            var s = c.saturation, v = c.value
            if ink == .white { v -= 0.02 } else if v < 0.999 { v += 0.02 } else { s -= 0.03 }
            c = .hsv(max(0, c.hue), min(1, max(0, s)), min(1, max(0, v)))
        }
        return SeaField(color: c, ink: ink)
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
