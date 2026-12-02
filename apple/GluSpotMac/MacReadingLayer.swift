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
    /// An aside (bracketed vocal): each unit glows whole as it is read, instead of filling.
    var bloom = false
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
    /// The scale the pieces were drawn at, and which build the glows being blurred belong to.
    private var builtScale: CGFloat = 0
    private var generation = 0
    /// Glow blurs run here, off the main thread: blurring every letter of a line on it stalled each line change.
    private static let blurQueue = DispatchQueue(label: "app.gluspot.reading-glow", qos: .userInitiated)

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
        // 60 is smooth for a fill and halves the window's recompositing on a 120/144 Hz screen.
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        l.add(to: .main, forMode: .common)
        link = l
        if pieces.isEmpty { build() } else { tick() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        // Moving into the window reports this too: only a real change of scale draws again.
        if !pieces.isEmpty, builtScale != scale { build() }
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
        if old?.units != new.units || old?.size != new.size || old?.weight != new.weight || old?.bloom != new.bloom || old?.center != new.center {
            build()
        } else if old?.ink != new.ink { tick() }
    }

    private var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    private func build() {
        guard let g = given, let host = layer else { return }
        pieces.forEach { $0.box.removeFromSuperlayer() }
        pieces = []
        arranged = -1
        generation += 1
        let font = NSFont.systemFont(ofSize: g.size, weight: g.weight), scale = scale
        builtScale = scale
        var glows: [(mask: CALayer, image: CGImage)] = []
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        for (i, u) in g.units.enumerated() {
            let spoken = Reading.isCjk(u.text) ? u.text.count : 1
            // A long note floats letter by letter; asides glow whole.
            let apart = !g.bloom && Double(u.durationMs) / Double(max(1, spoken)) >= Reading.sparseMsPerUnit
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
                if apart || g.bloom {
                    // The glow's soft mask arrives a moment later from the blur queue; it only shows once sung.
                    let m = CALayer()
                    m.frame = whole
                    m.contentsScale = scale
                    glows.append((m, image))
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
        guard !glows.isEmpty else { return }
        let built = generation, radius = g.size * 0.2 * scale, images = glows.map(\.image)
        Self.blurQueue.async { [weak self] in
            let soft = images.map { Self.blurred($0, radius) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == built else { return }
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    for (k, g) in glows.enumerated() { g.mask.contents = soft[k] }
                    CATransaction.commit()
                }
            }
        }
    }

    /// The text drawn white into an image (top-left origin), used as the fill's mask.
    private static func draw(_ s: NSAttributedString, in size: CGSize, at point: CGPoint, scale: CGFloat) -> CGImage? {
        let w = max(1, Int(ceil(size.width * scale))), h = max(1, Int(ceil(size.height * scale)))
        // Premultiplied BGRA in sRGB, the format Core Animation takes as is; any other it converts on the
        // main thread when the frame commits, for every letter of every new line.
        guard let space = Self.space,
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.translateBy(x: 0, y: CGFloat(h))
        c.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        s.draw(at: point)
        NSGraphicsContext.restoreGraphicsState()
        return c.makeImage()
    }

    nonisolated private static let ci = CIContext()
    nonisolated private static let space = CGColorSpace(name: CGColorSpace.sRGB)
    nonisolated private static func blurred(_ image: CGImage, _ radius: CGFloat) -> CGImage? {
        let i = CIImage(cgImage: image)
        return ci.createCGImage(i.applyingGaussianBlur(sigma: radius), from: i.extent, format: .BGRA8, colorSpace: space)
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

/// A read aside breaking into fine grains, left to right, that lift and settle into its blur — the phone's
/// `AsideDissolve` with the glyphs sampled through AppKit.
struct MacAsideDissolve: View {
    let text: String
    let phase: Double
    let ink: Color
    let size: CGFloat
    let weight: NSFont.Weight
    @State private var grains: Grains?

    struct Grain { var x: CGFloat, y: CGFloat, cover: Double, fx: Double, a: Double, b: Double }
    struct Grains { var list: [Grain], side: CGFloat, width: CGFloat }
    private static let sweep = 0.45, flight = 0.55

    var body: some View {
        let label = Text(text).font(.system(size: size, weight: Self.font(weight))).lineLimit(1).fixedSize().foregroundStyle(ink)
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

    static func font(_ w: NSFont.Weight) -> Font.Weight { w == .black ? .black : w == .bold ? .bold : w == .medium ? .medium : .regular }

    /// Grains carry the glyphs' ink: the crisp text sampled into cells.
    private static func sample(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight) -> Grains? {
        let s = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor.white])
        let w = max(1, Int(ceil(s.size().width))), h = max(1, Int(ceil(s.size().height)))
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = px.withUnsafeMutableBytes { b -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            // Row 0 of the buffer is the top of the text, as on the phone.
            c.translateBy(x: 0, y: CGFloat(h))
            c.scaleBy(x: 1, y: -1)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
            s.draw(at: .zero)
            NSGraphicsContext.restoreGraphicsState()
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
