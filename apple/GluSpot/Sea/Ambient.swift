import Foundation

/// 灵动背景's colours and drifting shapes (Android BlobBackground.kt).
enum Ambient {
    static let darkBase = Rgb(r: 16.0 / 255, g: 17.0 / 255, b: 20.0 / 255)
    static let lightBase = Rgb(r: 247.0 / 255, g: 247.0 / 255, b: 245.0 / 255)
    static let maxColors = 6
    static let maxLuminance = 0.265
    static let intensity = 0.74
    struct Blob: Equatable, Sendable { var color: Rgb; var strength: Double }

    static func blobs(_ pool: [SeaColors.Swatch], dark: Bool) -> [Blob] {
        pool.sorted { $0.share > $1.share }.prefix(maxColors - 1).map {
            Blob(color: dark ? ambient($0.color) : lighten($0.color), strength: min(1, max(0.18, ($0.share / 0.08).squareRoot())))
        }
    }

    private static func lighten(_ c: Rgb) -> Rgb {
        c.hue < 0 ? Rgb(r: 0.86, g: 0.86, b: 0.86) : .hsv(c.hue, min(0.65, c.saturation * 0.75), 0.92)
    }

    static func ambient(_ c: Rgb) -> Rgb {
        let v = c.value, spread = v - min(c.r, c.g, c.b)
        if c.hue < 0 || c.saturation * 255 < 35 || spread * 255 < 12 {
            let level = (31 + 109 * pow(v, 0.85)) / 255
            return Rgb(r: level, g: level, b: level)
        }
        let color = Rgb.hsv(c.hue, c.saturation, min(220, 80 + v * 255 * 0.55) / 255)
        let original = bounded(color, maxLuminance)
        let soften = Reading.smooth((c.saturation * 255 - 180) / 60) * Reading.smooth((v * 255 - 64) / 96)
        if soften <= 0 { return original }
        let softened = Rgb.hsv(c.hue, c.saturation * (1 - 0.34 * soften), color.value * (1 - 0.16 * soften))
        return bounded(softened, min(maxLuminance, SeaColors.luminance(original) * (1 - 0.16 * soften)))
    }

    private static func bounded(_ c: Rgb, _ most: Double) -> Rgb {
        if SeaColors.luminance(c) <= most { return c }
        var lo = 0.0, hi = 1.0
        for _ in 0..<12 {
            let f = (lo + hi) / 2
            if SeaColors.luminance(Rgb(r: c.r * f, g: c.g * f, b: c.b * f)) > most { hi = f } else { lo = f }
        }
        return Rgb(r: c.r * lo, g: c.g * lo, b: c.b * lo)
    }

    /// The closed contour of one blob at `t` seconds: ten points, joined by cubics.
    static func contour(width: Double, height: Double, index: Int, t: Double, strength: Double) -> [(x: Double, y: Double)] {
        let i = Double(index), phase = 0.90 + i * 1.91
        let cx = 0.50 + 0.72 * sin(t * (0.16 + i * 0.009) + phase)
        let cy = 0.56 + 0.76 * cos(t * (0.14 + i * 0.011) + phase * 1.45)
        let rx = width * (0.35 + 0.085 * sin(t * 0.19 + phase)) * strength
        let ry = height * (0.30 + 0.10 * cos(t * 0.17 + phase)) * strength
        let turn = phase * 0.39 + t * 0.16 + 0.25 * sin(t * 0.11 + phase)
        return (0..<10).map { v in
            let a = Double(v) * 2 * Double.pi / 10
            let shape = 1 + 0.17 * sin(a * 3 + phase + t * 0.19) + 0.12 * cos(a * 2 - phase + t * 0.13) + 0.06 * sin(a * 5 + phase * 0.5 - t * 0.11)
            let x = rx * shape * cos(a), y = ry * shape * sin(a)
            return (x: width * cx + x * cos(turn) - y * sin(turn), y: height * cy + x * sin(turn) + y * cos(turn))
        }
    }
}

/// Theme colours taken from the cover (Android Theme.kt).
enum Tint {
    /// 随副歌变色's most black or white, so both colours stay colours.
    static let seaMixMost = 0.4

    /// One rule for 纯色 and 随副歌变色: the colour with the theme's black (dark) or white (light) mixed in,
    /// white words on black-mixed and black words on white-mixed. If those words would not read (4.5:1), a
    /// little more is mixed in until they do.
    static func render(_ c: Rgb, dark: Bool, mix: Double) -> SeaField {
        let toward = dark ? Rgb.black : .white, ink = dark ? Ink.white : .black
        let words = dark ? Rgb.white : .black
        var m = min(1, max(0, mix)), out = c.mixed(toward, m)
        while SeaColors.contrast(out, words) < 4.5, m < 0.95 {
            m += 0.03
            out = c.mixed(toward, m)
        }
        return SeaField(color: out, ink: ink)
    }

    static func solidSurface(_ album: Rgb, dark: Bool, mix: Double) -> Rgb { render(album, dark: dark, mix: mix).color }

    static func hsl(_ c: Rgb) -> (h: Double, s: Double, l: Double) {
        let d = c.value - min(c.r, c.g, c.b), l = c.lightness
        return (max(0, c.hue), d <= 1e-6 ? 0 : min(1, d / (1 - abs(2 * l - 1))), l)
    }

    static func fromHsl(_ h: Double, _ s: Double, _ l: Double) -> Rgb {
        let v = l + s * min(l, 1 - l)
        return .hsv(h, v <= 0 ? 0 : 2 * (1 - l / v), v)
    }

    /// The cover's colour made usable as an accent: 3:1 against the page.
    static func accent(_ album: Rgb, base: Rgb, dark: Bool) -> Rgb {
        var (h, s, l) = hsl(album)
        s = s < 0.12 ? s : min(0.9, max(0.55, s))
        l = dark ? 0.66 : 0.45
        var c = fromHsl(h, s, l)
        for _ in 0..<12 where SeaColors.contrast(c, base) < 3 {
            l = min(0.9, max(0.1, l + (dark ? 0.03 : -0.03)))
            c = fromHsl(h, s, l)
        }
        return c
    }

    /// Palette's vibrant swatch, else the dominant one.
    static func album(_ pool: [SeaColors.Swatch]) -> Rgb? {
        guard let top = pool.max(by: { $0.share < $1.share }) else { return nil }
        // Palette gives LIGHT_VIBRANT its pick first, and no colour is used twice.
        func pick(_ lo: Double, _ target: Double, _ hi: Double, not used: Rgb?) -> Rgb? {
            let fit = pool.filter { let v = hsl($0.color); return v.s >= 0.35 && v.l >= lo && v.l <= hi && $0.color != used }
            func score(_ s: SeaColors.Swatch) -> Double {
                let v = hsl(s.color)
                return 0.24 * v.s + 0.52 * (1 - abs(v.l - target)) + 0.24 * s.share / max(1e-9, top.share)
            }
            return fit.max { score($0) < score($1) }?.color
        }
        return pick(0.3, 0.5, 0.7, not: pick(0.55, 0.74, 1, not: nil)) ?? top.color
    }
}
