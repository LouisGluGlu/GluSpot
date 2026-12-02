import SwiftUI

/// 私人 DJ in the cover's place: a round face whose eyes sit on a sphere, speaking while the voice plays
/// (Android BroadcastIndicator.kt; the face model follows Jérémy Perret's MIT-licensed bloub measurements).
struct DjFace: View {
    enum Mood { case preparing, speaking, idle }
    let mood: Mood
    let accent: Rgb
    let seed: String
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation) { time in
            Canvas { c, size in Self.paint(&c, size, time.date.timeIntervalSince(start), mood, accent, seed) }
        }
        .accessibilityLabel("私人 DJ")
    }

    /// The moments of the blinks, as the desktop's.
    static let blinks: [Double] = {
        var out: [Double] = [], t = 1.4
        while t < 900 { out.append(t); t += 1.9; out.append(t); t += 0.24 }
        return out
    }()

    private struct Look { var gaze: (Double, Double, Double), split: Double, w: Double, h: Double, tilt: Double, wander: Double }
    private static func look(_ m: Mood) -> Look {
        switch m {
        case .idle: Look(gaze: (28.49, 28.62, -13), split: 15.46, w: 0.186, h: 0.412, tilt: 0, wander: 1)
        case .preparing: Look(gaze: (-16, 6, -6), split: 16.5, w: 0.20, h: 0.40, tilt: 0, wander: 0.55)
        case .speaking: Look(gaze: (8, 4, -8), split: 16, w: 0.22, h: 0.48, tilt: -6, wander: 1.15)
        }
    }

    private enum Ease { case both, out, into
        var c: (Double, Double, Double, Double) { switch self { case .both: (0.42, 0, 0.58, 1); case .out: (0.22, 1, 0.36, 1); case .into: (0.55, 0, 0.85, 0.35) } }
    }
    private typealias Key = (t: Double, v: Double, e: Ease)
    private struct Clip { var duration: Double, wander: Double, tracks: [String: [Key]] }
    private static func k(_ p: [(Double, Double)], _ ease: [Int: Ease] = [:]) -> [Key] { p.enumerated().map { (t: $0.element.0, v: $0.element.1, e: ease[$0.offset] ?? .both) } }
    private static let clips: [String: Clip] = [
        "working": Clip(duration: 2.4, wander: 0.35, tracks: [
            "pitch": k([(0, 9), (0.3, 13), (0.6, 9), (0.9, 13), (1.2, 9), (1.6, 6), (2, 10), (2.4, 9)]),
            "yaw": k([(0, 6), (1.2, 10), (1.6, -4), (2, 4), (2.4, 6)]), "eye_h": k([(0, 0.86)])]),
        "coding": Clip(duration: 3, wander: 0.15, tracks: [
            "yaw": k([(0, -16), (0.45, -16), (0.7, -4), (1.1, -4), (1.35, 9), (1.8, 9), (2.05, 18), (2.55, 18), (2.8, -16), (3, -16)], [2: .out, 4: .out, 6: .out, 8: .into]),
            "pitch": k([(0, 4), (2.55, 7), (2.8, 3), (3, 4)]), "roll": k([(0, -2), (1.5, 2), (3, -2)]), "eye_h": k([(0, 0.78)]), "eye_w": k([(0, 1.08)])]),
        "thinking": Clip(duration: 2.8, wander: 0.25, tracks: [
            "yaw": k([(0, -16), (1.4, -22), (2.8, -16)]), "pitch": k([(0, -16), (1.4, -20), (2.8, -16)]), "roll": k([(0, 6), (1.4, 9), (2.8, 6)])]),
        "suspicious": Clip(duration: 3.2, wander: 0, tracks: [
            "yaw": k([(0, -20), (0.5, -20), (1.3, 20), (2.1, 20), (2.9, -20), (3.2, -20)]), "roll": k([(0, -5), (1.3, 5), (2.9, -5), (3.2, -5)]),
            "eye_h": k([(0, 0.46)]), "eye_w": k([(0, 1.2)]), "sway": k([(0, -0.02), (1.3, 0.02), (2.9, -0.02), (3.2, -0.02)])]),
    ]

    private static func bezier(_ x0: Double, _ c: (Double, Double, Double, Double)) -> Double {
        let x = min(1, max(0, x0))
        func sample(_ a: Double, _ b: Double, _ s: Double) -> Double { ((1 - 3 * b + 3 * a) * s + (3 * b - 6 * a)) * s * s + 3 * a * s }
        var s = x
        for _ in 0..<8 {
            let err = sample(c.0, c.2, s) - x, d = 3 * (1 - 3 * c.2 + 3 * c.0) * s * s + 2 * (3 * c.2 - 6 * c.0) * s + 3 * c.0
            if abs(err) < 1e-6 || abs(d) < 1e-6 { break }
            s -= err / d
        }
        return sample(c.1, c.3, min(1, max(0, s)))
    }

    private static func value(_ clip: Clip, _ name: String, _ t: Double, _ rest: Double) -> Double {
        guard let keys = clip.tracks[name], let first = keys.first, let end = keys.last else { return rest }
        if t <= first.t { return first.v }
        for (a, b) in zip(keys, keys.dropFirst()) where t <= b.t { return a.v + (b.v - a.v) * bezier((t - a.t) / max(1e-6, b.t - a.t), b.e.c) }
        return end.v
    }

    private static func noise(_ t: Double, _ period: Double, _ seed: Double) -> Double {
        let p = t / period * 2 * .pi
        return 0.55 * sin(p + seed) + 0.30 * sin(2 * p + seed * 1.7 + 1.1) + 0.15 * sin(3 * p + seed * 2.3 + 2.4)
    }

    static func lid(_ t: Double) -> Double {
        for s in blinks {
            if t < s { break }
            let k = (t - s) / 0.18
            if k <= 1 { return k < 0.45 ? 1 - k / 0.45 : (k - 0.45) / 0.55 }
        }
        return 1
    }

    /// The cover's colour, held dark enough for white eyes.
    static func body(_ accent: Rgb) -> Rgb {
        let m = Rgb(r: 10.0 / 255, g: 10.0 / 255, b: 12.0 / 255).mixed(accent, 0.72), l = SeaColors.luminance(m)
        if l <= 0.18 { return m }
        func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        func srgb(_ c: Double) -> Double { min(1, max(0, c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055)) }
        let k = 0.17 / l
        return Rgb(r: srgb(lin(m.r) * k), g: srgb(lin(m.g) * k), b: srgb(lin(m.b) * k))
    }

    private typealias V = (Double, Double, Double)
    private static func spin(_ u: V, _ v: V, _ deg: Double) -> (V, V) {
        let a = deg * .pi / 180, c = cos(a), s = sin(a)
        return ((u.0 * c + v.0 * s, u.1 * c + v.1 * s, u.2 * c + v.2 * s), (v.0 * c - u.0 * s, v.1 * c - u.1 * s, v.2 * c - u.2 * s))
    }

    private static func paint(_ g: inout GraphicsContext, _ size: CGSize, _ t: Double, _ mood: Mood, _ accent: Rgb, _ seed: String) {
        let ex = look(mood), odd = seed.unicodeScalars.reduce(0) { $0 &+ Int($1.value) } % 2 == 1
        let clip = clips[mood == .speaking ? (odd ? "coding" : "working") : mood == .preparing ? (odd ? "suspicious" : "thinking") : "working"]!
        let local = t.truncatingRemainder(dividingBy: clip.duration), wander = ex.wander * clip.wander
        let yaw = ex.gaze.0 + (noise(t, 11.3, 0.4) * 5.5 + noise(t, 3.7, 2.1) * 1.6) * wander + value(clip, "yaw", local, 0)
        let pitch = ex.gaze.1 + (noise(t, 9.1, 1.3) * 4.2 + noise(t, 4.3, 0.7) * 1.3) * wander + value(clip, "pitch", local, 0)
        let roll = ex.gaze.2 + noise(t, 13.7, 3.2) * 2.2 * wander + value(clip, "roll", local, 0)
        let radius = min(size.width, size.height) * 0.46 * 0.88
        let cx = size.width / 2 + noise(t, 7.9, 1.9) * 0.006 * radius + value(clip, "sway", local, 0) * radius
        let cy = size.height / 2 + noise(t, 5.3, 0.3) * 0.007 * radius
        let b = body(accent)
        g.fill(Path(ellipseIn: CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2)),
               with: .radialGradient(Gradient(stops: [.init(color: Color(b.mixed(.white, 0.22)), location: 0), .init(color: Color(b.mixed(.white, 0.06)), location: 0.42),
                                                      .init(color: Color(b), location: 0.78), .init(color: Color(b.mixed(.black, 0.30)), location: 1)]),
                                     center: CGPoint(x: cx - radius * 0.38, y: cy - radius * 0.46), startRadius: 0, endRadius: radius * 1.55))
        var forward: V = (0, 0, 1), right: V = (1, 0, 0), down: V = (0, 1, 0)
        (forward, right) = spin(forward, right, yaw)
        (down, forward) = spin(down, forward, pitch)
        (right, down) = spin(right, down, roll)
        let blink = 0.06 + 0.94 * lid(t), w = ex.w * value(clip, "eye_w", local, 1) * radius, h = ex.h * value(clip, "eye_h", local, 1) * radius
        for side in [-1.0, 1.0] {
            let (ef, er) = spin(forward, right, ex.split * side)
            if ef.2 <= 0.02 { continue }
            let a = side * ex.tilt * .pi / 180, c = cos(a), s = sin(a)
            var eye = g
            eye.concatenate(CGAffineTransform(a: er.0 * c + down.0 * s, b: (er.1 * c + down.1 * s) * blink, c: -er.0 * s + down.0 * c, d: (-er.1 * s + down.1 * c) * blink,
                                              tx: cx + ef.0 * radius, ty: cy + ef.1 * radius))
            eye.fill(Path(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerRadius: min(w, h) / 2),
                     with: .color(Color(red: 245 / 255, green: 246 / 255, blue: 248 / 255).opacity(min(1, ef.2 / 0.12))))
        }
    }
}
