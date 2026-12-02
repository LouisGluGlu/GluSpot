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
