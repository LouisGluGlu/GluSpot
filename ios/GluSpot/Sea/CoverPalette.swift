import CoreGraphics
import UIKit

/// The cover's main colours and their shares. Android uses androidx Palette (median cut, 16 colours);
/// this counts a small copy in 4-bit bins, so picks can differ a little. Compare the two on real covers.
enum CoverPalette {
    private struct Bin { var n = 0.0, r = 0.0, g = 0.0, b = 0.0 }

    static func pool(_ image: UIImage) -> [SeaColors.Swatch] {
        guard let cg = image.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return [] }
        let side = 64
        var px = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = px.withUnsafeMutableBytes { buf -> Bool in
            guard let c = CGContext(data: buf.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                    space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            c.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        if !drawn { return [] }
        var bins = [Bin](repeating: Bin(), count: 4096)
        for i in stride(from: 0, to: px.count, by: 4) {
            let r = Int(px[i]), g = Int(px[i + 1]), b = Int(px[i + 2])
            let k = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4)
            bins[k].n += 1
            bins[k].r += Double(r)
            bins[k].g += Double(g)
            bins[k].b += Double(b)
        }
        // Close bins join a larger one until sixteen colours stand for the cover.
        var out: [(c: Rgb, n: Double)] = []
        for b in bins.filter({ $0.n > 0 }).sorted(by: { $0.n > $1.n }) {
            let c = Rgb(r: b.r / b.n / 255, g: b.g / b.n / 255, b: b.b / b.n / 255)
            func gap(_ o: Rgb) -> Double { abs(o.r - c.r) + abs(o.g - c.g) + abs(o.b - c.b) }
            if let near = out.indices.min(by: { gap(out[$0].c) < gap(out[$1].c) }), gap(out[near].c) < 0.22 || out.count >= 16 {
                out[near].n += b.n
            } else {
                out.append((c: c, n: b.n))
            }
        }
        let total = Double(side * side)
        return out.map { SeaColors.Swatch(color: $0.c, share: $0.n / total) }
    }
}
