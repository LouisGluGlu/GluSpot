import AppKit
import CoreImage
import SwiftUI

/// The line being read, as on the phone (`ReadingLayer`): every word is a picture made once and each
/// display frame only moves layers, so words rise and fill as smoothly as the display allows. Timings,
/// lift, growth and glow come from the shared `Reading`; only the drawing is AppKit here.
struct MacReadingLayer: NSViewRepresentable {
    let units: [ReadUnit]
    let ink: NSColor
    let size: CGFloat
    let weight: NSFont.Weight
    let center: Bool
    let position: () -> Int

    func makeNSView(context: Context) -> MacReadingLayerView { MacReadingLayerView() }
    func updateNSView(_ v: MacReadingLayerView, context: Context) { v.set(self) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MacReadingLayerView, context: Context) -> CGSize? {
        nsView.set(self)
        return nsView.arrange(proposal.width ?? 480)
    }
    static func dismantleNSView(_ v: MacReadingLayerView, coordinator: ()) { v.stop() }
}

@MainActor
final class MacReadingLayerView: NSView {
    /// One piece that moves on its own: a word, or a letter of a long note.
    private struct Piece {
        var unit: Int, glyph: Int, glyphs: Int, chars: Int
        var size: CGSize
        let box = CALayer(), fill = CAGradientLayer(), glow = CALayer()
    }
    private var given: MacReadingLayer?
    private var pieces: [Piece] = []
    private var arranged: CGFloat = -1
    private var fitted = CGSize.zero
    private var link: CADisplayLink?
    private let margin: CGFloat = 12

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    /// Clicks go through to the line (a click seeks to it).
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var intrinsicContentSize: NSSize { fitted }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stop()
        guard window != nil else { return }
        let l = displayLink(target: Ticker(self), selector: #selector(Ticker.tick))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
        if pieces.isEmpty { build() } else { tick() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        build()
    }

    func stop() { link?.invalidate(); link = nil }

    /// The link holds its target; this keeps it from holding the view.
    @MainActor private final class Ticker: NSObject {
        weak var view: MacReadingLayerView?
        init(_ v: MacReadingLayerView) { view = v }
        @objc func tick() { view?.tick() }
    }

    func set(_ new: MacReadingLayer) {
        let old = given
        given = new
        if old?.units != new.units || old?.size != new.size || old?.weight != new.weight || old?.center != new.center {
            build()
        } else if old?.ink != new.ink { tick() }
    }

    private var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    private func build() {
        guard let g = given, let host = layer else { return }
        pieces.forEach { $0.box.removeFromSuperlayer() }
        pieces = []
        arranged = -1
        let font = NSFont.systemFont(ofSize: g.size, weight: g.weight), scale = scale
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        for (i, u) in g.units.enumerated() {
            let spoken = Reading.isCjk(u.text) ? u.text.count : 1
            // A long note floats letter by letter.
            let apart = Double(u.durationMs) / Double(max(1, spoken)) >= Reading.sparseMsPerUnit
            let texts = apart ? u.text.map { String($0) } : [u.text]
            for (k, t) in texts.enumerated() {
                let s = NSAttributedString(string: t, attributes: [.font: font, .foregroundColor: NSColor.white])
                let size = CGSize(width: ceil(s.size().width * scale) / scale, height: lineHeight)
                let p = Piece(unit: i, glyph: k, glyphs: texts.count, chars: apart ? 1 : max(1, t.count), size: size)
                let whole = CGRect(origin: .zero, size: CGSize(width: size.width + margin * 2, height: size.height + margin * 2))
                guard let image = Self.draw(s, in: whole.size, at: CGPoint(x: margin, y: margin), scale: scale) else { continue }
                p.box.bounds = whole
                p.fill.frame = whole
                p.fill.startPoint = CGPoint(x: margin / whole.width, y: 0.5)
                p.fill.endPoint = CGPoint(x: 1 - margin / whole.width, y: 0.5)
                let mask = CALayer()
                mask.frame = whole
                mask.contents = image
                mask.contentsScale = scale
                p.fill.mask = mask
                if apart, let soft = Self.blurred(image, g.size * 0.2 * scale) {
                    let m = CALayer()
                    m.frame = whole
                    m.contents = soft
                    m.contentsScale = scale
                    p.glow.frame = whole
                    p.glow.mask = m
                    p.glow.opacity = 0
                    p.box.addSublayer(p.glow)
                }
                p.box.addSublayer(p.fill)
                p.box.contentsScale = scale
                host.addSublayer(p.box)
                pieces.append(p)
            }
        }
        if bounds.width > 0 { _ = arrange(bounds.width) }
        tick()
        invalidateIntrinsicContentSize()
    }

    /// The text drawn white into an image (top-left origin), used as the fill's mask.
    private static func draw(_ s: NSAttributedString, in size: CGSize, at point: CGPoint, scale: CGFloat) -> CGImage? {
        let w = max(1, Int(ceil(size.width * scale))), h = max(1, Int(ceil(size.height * scale)))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.translateBy(x: 0, y: CGFloat(h))
        c.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        s.draw(at: point)
        NSGraphicsContext.restoreGraphicsState()
        return c.makeImage()
    }

    private static let ci = CIContext()
    private static func blurred(_ image: CGImage, _ radius: CGFloat) -> CGImage? {
        let i = CIImage(cgImage: image)
        return ci.createCGImage(i.applyingGaussianBlur(sigma: radius), from: i.extent)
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

    override func layout() {
        super.layout()
        if bounds.width > 0, bounds.width != arranged { _ = arrange(bounds.width) }
    }

    func tick() {
        guard let g = given, !pieces.isEmpty else { return }
        let pos = g.position(), n = g.units.count
        let sentence = g.units.reduce(0) { $0 + $1.progress(pos) } / Double(max(1, n))
        let ink = g.ink.cgColor, dim = g.ink.withAlphaComponent(Reading.unread).cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for p in pieces {
            let u = g.units[p.unit]
            var lift = 0.0, grow = 1.0, read = u.progress(pos), glow = 0.0
            if p.glyphs > 1 || p.glow.superlayer != nil {
                let f = Reading.glyph(Double(pos - u.startMs) / Double(max(1, u.durationMs)), p.glyph, p.glyphs)
                lift = 0.12 * f.lift
                grow = f.scale
                read = f.read
                glow = f.glow
            } else {
                lift = 0.08 * Reading.lift(sentence, p.unit, n)
            }
            // Flipped view: up is negative y.
            p.box.setAffineTransform(CGAffineTransform(translationX: 0, y: -lift * g.size).scaledBy(x: grow, y: grow))
            p.glow.opacity = Float(glow)
            p.glow.backgroundColor = ink
            let feather = 0.75 / Double(p.chars), front = (1 + feather) * read
            p.fill.locations = [NSNumber(value: min(1, max(0, front - feather))), NSNumber(value: min(1, max(0, front)))]
            // A finished or untouched word has no front inside it, so no edge of ink shows before it is sung.
            if read >= 1 { p.fill.colors = [ink, ink] }
            else if read <= 0 { p.fill.colors = [dim, dim] }
            else { p.fill.colors = [ink, dim] }
        }
        CATransaction.commit()
    }
}
