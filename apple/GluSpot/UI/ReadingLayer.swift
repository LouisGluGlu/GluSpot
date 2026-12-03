import SwiftUI
import UIKit

/// A line being read. Every word is a picture made once; each frame only moves layers, so the rise is
/// as smooth as the display (SwiftUI text laid out per frame snaps to whole pixels and drops frames).
struct ReadingLayer: UIViewRepresentable {
    let units: [ReadUnit]
    let ink: UIColor
    let size: CGFloat
    let weight: UIFont.Weight
    let center: Bool
    let bloom: Bool
    let position: () -> Int

    func makeUIView(context: Context) -> ReadingLayerView { ReadingLayerView() }
    func updateUIView(_ v: ReadingLayerView, context: Context) { v.set(self) }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ReadingLayerView, context: Context) -> CGSize? {
        uiView.set(self)
        return uiView.arrange(proposal.width ?? 320)
    }
    static func dismantleUIView(_ v: ReadingLayerView, coordinator: ()) { v.stop() }
}

@MainActor
final class ReadingLayerView: UIView {
    /// One piece that moves on its own: a word, or a letter of a long note.
    private struct Piece {
        var unit: Int, glyph: Int, glyphs: Int, chars: Int
        var size: CGSize
        let box = CALayer(), fill = CAGradientLayer(), glow = CALayer()
    }
    private var given: ReadingLayer?
    private var pieces: [Piece] = []
    private var arranged: CGFloat = -1
    private var fitted = CGSize.zero
    private var link: CADisplayLink?
    private let margin: CGFloat = 12

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        stop()
        guard window != nil else { return }
        let l = CADisplayLink(target: Ticker(self), selector: #selector(Ticker.tick))
        // As fast as the display goes (120 Hz on Pro phones).
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
        tick()
    }

    func stop() { link?.invalidate(); link = nil }

    /// The link holds its target; this keeps it from holding the view.
    @MainActor private final class Ticker: NSObject {
        weak var view: ReadingLayerView?
        init(_ v: ReadingLayerView) { view = v }
        @objc func tick() { view?.tick() }
    }

    func set(_ new: ReadingLayer) {
        let old = given
        given = new
        if old?.units != new.units || old?.size != new.size || old?.weight != new.weight || old?.bloom != new.bloom || old?.center != new.center {
            build()
        } else if old?.ink != new.ink { paint() }
    }

    private func build() {
        guard let g = given else { return }
        pieces.forEach { $0.box.removeFromSuperlayer() }
        pieces = []
        arranged = -1
        let font = UIFont.systemFont(ofSize: g.size, weight: g.weight), scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : 2
        for (i, u) in g.units.enumerated() {
            let spoken = Reading.isCjk(u.text) ? u.text.count : 1
            // A long note floats letter by letter; asides glow whole.
            let apart = !g.bloom && Double(u.durationMs) / Double(max(1, spoken)) >= Reading.sparseMsPerUnit
            let texts = apart ? u.text.map { String($0) } : [u.text]
            for (k, t) in texts.enumerated() {
                let s = NSAttributedString(string: t, attributes: [.font: font, .foregroundColor: UIColor.white])
                let size = CGSize(width: ceil(s.size().width * scale) / scale, height: ceil(font.lineHeight))
                let p = Piece(unit: i, glyph: k, glyphs: texts.count, chars: apart ? 1 : max(1, t.count), size: size)
                let whole = CGRect(origin: .zero, size: CGSize(width: size.width + margin * 2, height: size.height + margin * 2))
                let format = UIGraphicsImageRendererFormat()
                format.scale = scale
                let image = UIGraphicsImageRenderer(bounds: whole, format: format).image { _ in s.draw(at: CGPoint(x: margin, y: margin)) }
                p.box.bounds = whole
                p.fill.frame = whole
                p.fill.startPoint = CGPoint(x: margin / whole.width, y: 0.5)
                p.fill.endPoint = CGPoint(x: 1 - margin / whole.width, y: 0.5)
                let mask = CALayer()
                mask.frame = whole
                mask.contents = image.cgImage
                mask.contentsScale = scale
                p.fill.mask = mask
                if apart || g.bloom, let soft = Self.blurred(image, g.size * 0.2) {
                    let m = CALayer()
                    m.frame = whole
                    m.contents = soft
                    p.glow.frame = whole
                    p.glow.mask = m
                    p.glow.opacity = 0
                    p.box.addSublayer(p.glow)
                }
                p.box.addSublayer(p.fill)
                layer.addSublayer(p.box)
                pieces.append(p)
            }
        }
        paint()
        invalidateIntrinsicContentSize()
    }

    private static let ci = CIContext()
    private static func blurred(_ image: UIImage, _ radius: CGFloat) -> CGImage? {
        guard let c = image.cgImage else { return nil }
        let i = CIImage(cgImage: c)
        return ci.createCGImage(i.applyingGaussianBlur(sigma: radius * image.scale), from: i.extent)
    }

    private func paint() {
        guard let g = given else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for p in pieces {
            p.fill.colors = [g.ink.cgColor, g.ink.withAlphaComponent(Reading.unread).cgColor]
            p.glow.backgroundColor = g.ink.cgColor
        }
        CATransaction.commit()
        tick()
    }

    func arrange(_ width: CGFloat) -> CGSize {
        guard let g = given else { return .zero }
        if arranged == width { return fitted }
        arranged = width
        var x: CGFloat = 0, y: CGFloat = 0, high: CGFloat = 0, widest: CGFloat = 0, first = 0
        var at = [CGPoint](repeating: .zero, count: pieces.count)
        func close(_ end: Int) {
            widest = max(widest, x)
            if g.center { for k in first..<end { at[k].x += (width - x) / 2 } }
        }
        var i = 0
        while i < pieces.count {
            // The letters of one word stay together.
            var j = i, w: CGFloat = 0
            while j < pieces.count, pieces[j].unit == pieces[i].unit { w += pieces[j].size.width; j += 1 }
            if x > 0, x + w > width + 0.5 { close(i); first = i; x = 0; y += high; high = 0 }
            for k in i..<j { at[k] = CGPoint(x: x, y: y); x += pieces[k].size.width; high = max(high, pieces[k].size.height) }
            if g.units[pieces[i].unit].spaceAfter, j < pieces.count { x += g.size * 0.26 }
            i = j
        }
        close(pieces.count)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (k, p) in pieces.enumerated() {
            p.box.position = CGPoint(x: at[k].x + p.size.width / 2, y: at[k].y + p.size.height / 2)
        }
        CATransaction.commit()
        fitted = CGSize(width: g.center ? width : widest, height: y + high)
        return fitted
    }

    func tick() {
        guard let g = given, !pieces.isEmpty else { return }
        let pos = g.position(), n = g.units.count
        let sentence = g.units.reduce(0) { $0 + $1.progress(pos) } / Double(max(1, n))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for p in pieces {
            let u = g.units[p.unit]
            var lift = 0.0, grow = 1.0, read = u.progress(pos), glow = 0.0
            if p.glyphs > 1 || (p.glow.superlayer != nil && !g.bloom) {
                let f = Reading.glyph(Double(pos - u.startMs) / Double(max(1, u.durationMs)), p.glyph, p.glyphs)
                lift = 0.12 * f.lift
                grow = f.scale
                read = f.read
                glow = f.glow
            } else {
                let level = g.bloom && read > 0 ? 0.5 + 0.5 * Reading.smooth(read) : 0
                lift = 0.08 * Reading.lift(sentence, p.unit, n)
                grow = 1 + Reading.sparseGrowth * level
                glow = Reading.sparseGlow * level
            }
            p.box.setAffineTransform(CGAffineTransform(translationX: 0, y: -lift * g.size).scaledBy(x: grow, y: grow))
            p.glow.opacity = Float(glow)
            let feather = 0.75 / Double(p.chars), front = (1 + feather) * read
            p.fill.locations = [NSNumber(value: min(1, max(0, front - feather))), NSNumber(value: min(1, max(0, front)))]
            // A finished or untouched word has no front inside it.
            let dim = g.ink.withAlphaComponent(Reading.unread).cgColor
            if read >= 1 { p.fill.colors = [g.ink.cgColor, g.ink.cgColor] }
            else if read <= 0 { p.fill.colors = [dim, dim] }
            else { p.fill.colors = [g.ink.cgColor, dim] }
        }
        CATransaction.commit()
    }
}

/// A read aside breaking into fine grains, left to right, that lift and settle into its blur (aside_dissolve).
struct AsideDissolve: View {
    let text: String
    let phase: Double
    let ink: Color
    let size: CGFloat
    let weight: UIFont.Weight
    @State private var grains: Grains?

    struct Grain { var x: CGFloat, y: CGFloat, cover: Double, fx: Double, a: Double, b: Double }
    struct Grains { var list: [Grain], side: CGFloat, width: CGFloat }
    private static let sweep = 0.45, flight = 0.55

    var body: some View {
        let label = Text(text).font(.system(size: size, weight: Font.Weight(weight))).lineLimit(1).fixedSize().foregroundStyle(ink)
        label.opacity(0)
            .background {
                // The blur condenses column by column behind the grains.
                label.opacity(Reading.unread).blur(radius: 3).mask {
                    LinearGradient(stops: (0...12).map { i in
                        let fx = Double(i) / 12
                        let local = min(1, max(0, (phase - fx * Self.sweep) / Self.flight))
                        return .init(color: .black.opacity(Reading.smooth((local - 0.25) / 0.6)), location: fx)
                    }, startPoint: .leading, endPoint: .trailing).padding(-8)
                }
            }
            .background(alignment: .leading) {
                GeometryReader { g in
                    let front = min(1, phase / Self.sweep)
                    label.mask(alignment: .trailing) { Rectangle().frame(width: g.size.width * (1 - front)) }
                    if let grains {
                        Canvas { c, _ in
                            let scale = max(0.6, size / 24)
                            for p in grains.list where p.fx * Self.sweep < phase {
                                let local = min(1, max(0, (phase - p.fx * Self.sweep) / Self.flight))
                                let up = sin(Double.pi * local)
                                let a = (1 - Reading.smooth((local - 0.35) / 0.65)) * p.cover
                                if a <= 0.03 { continue }
                                let s = grains.side * (1 - 0.25 * up)
                                let x = p.x + 24 + ((p.a - 0.5) * 6 + 2) * scale * up, y = p.y + 24 - (2 + 6 * p.b) * scale * up
                                c.fill(Path(CGRect(x: x, y: y, width: s, height: s)), with: .color(ink.opacity(a)))
                            }
                        }
                        .padding(-24)
                    }
                }
            }
            .onAppear { if grains == nil { grains = Self.sample(text, size, weight) } }
    }

    /// Grains carry the glyphs' ink: the crisp text sampled into cells.
    private static func sample(_ text: String, _ size: CGFloat, _ weight: UIFont.Weight) -> Grains? {
        let s = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: UIColor.white])
        let w = max(1, Int(ceil(s.size().width))), h = max(1, Int(ceil(s.size().height)))
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = px.withUnsafeMutableBytes { b -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.translateBy(x: 0, y: CGFloat(h))
            c.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(c)
            s.draw(at: .zero)
            UIGraphicsPopContext()
            return true
        }
        guard drawn else { return nil }
        var random = SystemRandomNumberGenerator()
        var step = max(1, Int(size / 16))
        while true {
            var out: [Grain] = []
            for y in stride(from: 0, through: h - step, by: step) {
                for x in stride(from: 0, through: w - step, by: step) {
                    var sum = 0
                    for dy in 0..<step { for dx in 0..<step { sum += Int(px[((y + dy) * w + x + dx) * 4 + 3]) } }
                    let cover = Double(sum) / Double(255 * step * step)
                    if cover > 0.08 {
                        out.append(Grain(x: CGFloat(x), y: CGFloat(y), cover: cover, fx: (Double(x) + Double(step) / 2) / Double(w),
                                         a: .random(in: 0...1, using: &random), b: .random(in: 0...1, using: &random)))
                    }
                }
            }
            if out.count <= 1500 { return Grains(list: out, side: CGFloat(step), width: CGFloat(w)) }
            step += 1
        }
    }
}

extension Font.Weight {
    init(_ w: UIFont.Weight) { self = w == .black ? .black : w == .bold ? .bold : w == .medium ? .medium : .regular }
}
