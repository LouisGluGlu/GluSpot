import SwiftUI

/// GluSpot's loading mark (Android CatLoader): the cat's two eyeballs and its striped tail going round
/// clockwise. Like the classic loading ring, the tail stretches out as its tip races ahead, then draws in
/// as its end catches up; the eyes lead the tip.
struct CatLoader: View {
    private static let orange = Color(red: 0xEE / 255, green: 0x87 / 255, blue: 0x30 / 255)
    private static let stripe = Color(red: 0xD0 / 255, green: 0x6A / 255, blue: 0x1C / 255)
    private static let cream = Color(red: 1, green: 0xEC / 255, blue: 0xC7 / 255)
    private static let pupil = Color(red: 0x57 / 255, green: 0x2E / 255, blue: 0x01 / 255)

    var body: some View {
        TimelineView(.animation) { time in
            Canvas { g, size in
                let t = time.date.timeIntervalSinceReferenceDate
                let d = min(size.width, size.height), c = CGPoint(x: size.width / 2, y: size.height / 2), ring = d * 0.34
                // One turn every 1.8 s; one stretch-and-gather every 1.3 s, each leaving the tail further round.
                let turn = t.truncatingRemainder(dividingBy: 1.8) / 1.8 * 360
                let cycles = t / 1.3, n = cycles.rounded(.down), f = cycles - n
                func ease(_ x: Double) -> Double { x * x * (3 - 2 * x) }
                let grow = 176.0
                let (off, sweep) = f < 0.5 ? (n * grow, 34 + grow * ease(f * 2))
                                           : (n * grow + grow * ease((f - 0.5) * 2), 34 + grow - grow * ease((f - 0.5) * 2))
                let start = (turn + off).truncatingRemainder(dividingBy: 360)
                let tail = d * 0.15
                func arc(_ from: Double, _ by: Double) -> Path {
                    // Angles as on Android: 0 at three o'clock, growing clockwise on screen.
                    Path { $0.addArc(center: c, radius: ring, startAngle: .degrees(from), endAngle: .degrees(from + by), clockwise: false) }
                }
                g.stroke(arc(start, sweep), with: .color(Self.orange), style: StrokeStyle(lineWidth: tail, lineCap: .round))
                for k in [0.38, 0.68] { g.stroke(arc(start + sweep * k, 8), with: .color(Self.stripe), style: StrokeStyle(lineWidth: tail, lineCap: .butt)) }
                let tip = start + sweep
                for gap in [28.0, 60.0] {
                    let a = (tip + gap) * .pi / 180
                    let p = CGPoint(x: c.x + ring * cos(a), y: c.y + ring * sin(a)), r = d * 0.12
                    g.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color(Self.cream))
                    let ahead = (tip + gap + 90) * .pi / 180, q = CGPoint(x: p.x + r * 0.32 * cos(ahead), y: p.y + r * 0.32 * sin(ahead)), pr = r * 0.52
                    g.fill(Path(ellipseIn: CGRect(x: q.x - pr, y: q.y - pr, width: pr * 2, height: pr * 2)), with: .color(Self.pupil))
                }
            }
        }
        .accessibilityLabel("正在加载")
    }
}

/// GluSpot's orange cat, idling (Android CatIdle), built from the artist's drawing in layers: the body
/// breathes, the tail (its own layer) swings about its root, and the eyes are drawn live — open, a sleepy
/// half-lid, closed in a soft curve, and open again, as in the artist's animation.
struct CatIdle: View {
    private struct Pose { var top, cut, drop, shut, dip: Double }
    private static let step = 0.22
    // Frame by frame: open, open, drowsy (half-moon pupils), shut, shut, squinting, half-open, open, open.
    // The head is down from the shut frames on.
    private static let keys = [Pose(top: 0, cut: 0, drop: 0, shut: 0, dip: 0), Pose(top: 0, cut: 0, drop: 0, shut: 0, dip: 0),
                               Pose(top: 0, cut: 11, drop: 0, shut: 0, dip: 2), Pose(top: 0, cut: 0, drop: 0, shut: 1, dip: 7),
                               Pose(top: 0, cut: 0, drop: 0, shut: 1, dip: 7), Pose(top: 18, cut: 21, drop: 3, shut: 0, dip: 7),
                               Pose(top: 8, cut: 12, drop: 0, shut: 0, dip: 7), Pose(top: 0, cut: 0, drop: 0, shut: 0, dip: 7),
                               Pose(top: 0, cut: 0, drop: 0, shut: 0, dip: 3)]
    private static var loop: Double { Double(keys.count) * step }
    private static let white = Color(red: 1, green: 0xEC / 255, blue: 0xC7 / 255)
    private static let dark = Color(red: 0x57 / 255, green: 0x2E / 255, blue: 0x01 / 255)

    private static func pose(_ s: Double) -> Pose {
        let x = s / step, i = min(max(Int(x), 0), keys.count - 1)
        let a = keys[i], b = keys[(i + 1) % keys.count], f = min(max(x - Double(i), 0), 1), e = f * f * (3 - 2 * f)
        func mix(_ p: Double, _ q: Double) -> Double { p + (q - p) * e }
        return Pose(top: mix(a.top, b.top), cut: mix(a.cut, b.cut), drop: mix(a.drop, b.drop), shut: mix(a.shut, b.shut), dip: mix(a.dip, b.dip))
    }

    var body: some View {
        TimelineView(.animation) { time in
            Canvas { g, size in
                guard let body = g.resolveSymbol(id: 0), let tail = g.resolveSymbol(id: 1) else { return }
                let k = min(size.width, size.height) / 412
                var g = g
                g.translateBy(x: (size.width - 412 * k) / 2, y: (size.height - 412 * k) / 2)
                g.scaleBy(x: k, y: k)
                let s = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.loop), p = Self.pose(s)
                // The head dips as the eyes close (its top from y 34 to 41); the feet stay.
                var cat = g
                cat.translateBy(x: 206, y: 378)
                cat.scaleBy(x: 1, y: (344 - p.dip) / 344)
                cat.translateBy(x: -206, y: -378)
                // The tail bends: still at the root, more and more towards the tip.
                let bend = 10 * sin(s / Self.loop * 2 * .pi), pivot = CGPoint(x: 318, y: 362), bands = 14
                for i in 0..<bands {
                    let r0 = 112 * Double(i) / Double(bands), r1 = i < bands - 1 ? 112 * Double(i + 1) / Double(bands) + 1.5 : 400
                    var ring = Path(ellipseIn: CGRect(x: pivot.x - r1, y: pivot.y - r1, width: r1 * 2, height: r1 * 2))
                    if r0 > 0 { ring.addEllipse(in: CGRect(x: pivot.x - r0, y: pivot.y - r0, width: r0 * 2, height: r0 * 2)) }
                    let f = (Double(i) + 0.5) / Double(bands)
                    var band = cat
                    band.clip(to: ring, style: FillStyle(eoFill: true))
                    band.translateBy(x: pivot.x, y: pivot.y)
                    band.rotate(by: .degrees(bend * f * f))
                    band.translateBy(x: -pivot.x, y: -pivot.y)
                    band.draw(tail, in: CGRect(x: 0, y: 0, width: 412, height: 412))
                }
                cat.draw(body, in: CGRect(x: 0, y: 0, width: 412, height: 412))
                // The eyes stay where they are, as in the artist's frames.
                eye(g, 130, 150, 134, p)
                eye(g, 215.5, 149, 208.5, p)
            } symbols: {
                Image("CatBody").resizable().frame(width: 412, height: 412).tag(0)
                Image("CatTail").resizable().frame(width: 412, height: 412).tag(1)
            }
        }
        .accessibilityHidden(true)
    }

    /// One eye as the artist draws it: a cream white whose top edge comes down when squinting, a pupil cut
    /// flat across its top when drowsy, and, shut, a soft "‿" curve lying low in the eye.
    private func eye(_ g: GraphicsContext, _ cx: Double, _ cy: Double, _ px: Double, _ p: Pose) {
        let r = 35.5
        if p.shut < 1 {
            let bottom = cy + r, top = cy - r + p.top + (2 * r - p.top - 6) * p.shut
            let white = CGRect(x: cx - r, y: top, width: 2 * r, height: bottom - top)
            var e = g
            e.clip(to: Path(ellipseIn: white))
            e.opacity = 1 - p.shut
            e.fill(Path(ellipseIn: white), with: .color(Self.white))
            let pc = CGPoint(x: px, y: cy + 0.5 + p.drop), lid = pc.y - 17.5 + p.cut
            e.clip(to: Path(CGRect(x: cx - r, y: lid, width: 2 * r, height: max(0, bottom - lid))))
            e.fill(Path(ellipseIn: CGRect(x: pc.x - 17.5, y: pc.y - 17.5, width: 35, height: 35)), with: .color(Self.dark))
        }
        if p.shut > 0 {
            var c = g
            c.opacity = p.shut
            let curve = Path { $0.move(to: CGPoint(x: cx - 31, y: cy + 8)); $0.addQuadCurve(to: CGPoint(x: cx + 31, y: cy + 8), control: CGPoint(x: cx, y: cy + 46)) }
            c.stroke(curve, with: .color(Self.dark), style: StrokeStyle(lineWidth: 6, lineCap: .round))
        }
    }
}

/// A list with no picture at all: the idle cat on cream (Android PlaylistTile).
struct IdleCover: View {
    var radius: CGFloat = 14
    var inset: CGFloat = 12
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Color(red: 1, green: 0xF4 / 255, blue: 0xE6 / 255).opacity(scheme == .dark ? 0.12 : 1)
            .overlay { CatIdle().padding(inset) }
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
    }
}
