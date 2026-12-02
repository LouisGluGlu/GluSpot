import CoreGraphics
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// The cover's main colours and their shares, as Android gets them from androidx Palette
/// (Palette.from(bitmap).maximumColorCount(16)): 112 x 112, 5 bits a channel, boxes split at the
/// median, with the default filter. Adapted from ColorCutQuantizer and Palette (Apache-2.0),
/// see apple/THIRD_PARTY_NOTICES.md.
enum CoverPalette {
    private static let area = 112.0 * 112.0

    static func pool(_ image: UIImage, _ maxColors: Int = 16) -> [SeaColors.Swatch] {
        guard let cg = image.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return [] }
        let scale = min(1, (area / Double(cg.width * cg.height)).squareRoot())
        let w = Int((Double(cg.width) * scale).rounded(.up)), h = Int((Double(cg.height) * scale).rounded(.up))
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = px.withUnsafeMutableBytes { buf -> Bool in
            guard let c = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            // Android scales without filtering here.
            c.interpolationQuality = .none
            c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drawn ? swatches(px, maxColors) : []
    }

    /// `pixels` is RGBX, four bytes each.
    static func swatches(_ pixels: [UInt8], _ maxColors: Int = 16) -> [SeaColors.Swatch] {
        var count = [Int](repeating: 0, count: 1 << 15)
        for i in stride(from: 0, to: pixels.count - 3, by: 4) {
            count[Int(pixels[i] >> 3) << 10 | Int(pixels[i + 1] >> 3) << 5 | Int(pixels[i + 2] >> 3)] += 1
        }
        for c in count.indices where count[c] > 0 && ignored(parts(c)) { count[c] = 0 }
        let colors = count.indices.filter { count[$0] > 0 }
        let found: [(c: [Int], n: Int)] = colors.count <= maxColors
            ? colors.map { (c: parts($0), n: count[$0]) } : quantized(colors, count, maxColors)
        let total = Double(max(1, found.reduce(0) { $0 + $1.n }))
        return found.map { SeaColors.Swatch(color: color($0.c), share: Double($0.n) / total) }
    }

    private struct Box { var range: ClosedRange<Int>, volume: Int, population: Int, longest: Int }

    private static func quantized(_ distinct: [Int], _ count: [Int], _ maxColors: Int) -> [(c: [Int], n: Int)] {
        var colors = distinct
        func box(_ range: ClosedRange<Int>) -> Box {
            var lo = [31, 31, 31], hi = [0, 0, 0], population = 0
            for c in colors[range] {
                population += count[c]
                for (k, v) in parts(c).enumerated() { lo[k] = min(lo[k], v); hi[k] = max(hi[k], v) }
            }
            let side = (0..<3).map { hi[$0] - lo[$0] }
            let longest = side[0] >= side[1] && side[0] >= side[2] ? 0 : side[1] >= side[2] ? 1 : 2
            return Box(range: range, volume: side.reduce(1) { $0 * ($1 + 1) }, population: population, longest: longest)
        }
        var boxes = [box(0...(colors.count - 1))]
        // The largest box is split until there are enough.
        while boxes.count < maxColors, let i = boxes.indices.max(by: { boxes[$0].volume < boxes[$1].volume }), boxes[i].range.count > 1 {
            let b = boxes.remove(at: i)
            let order = [[0, 1, 2], [1, 0, 2], [2, 1, 0]][b.longest]
            func key(_ c: Int) -> Int { let p = parts(c); return p[order[0]] << 10 | p[order[1]] << 5 | p[order[2]] }
            colors.replaceSubrange(b.range, with: colors[b.range].sorted { key($0) < key($1) })
            var split = b.range.lowerBound, seen = 0
            for k in b.range {
                seen += count[colors[k]]
                if seen >= b.population / 2 { split = min(b.range.upperBound - 1, k); break }
            }
            boxes.append(box((split + 1)...b.range.upperBound))
            boxes.append(box(b.range.lowerBound...split))
        }
        return boxes.compactMap { b in
            var sum = [0, 0, 0]
            for c in colors[b.range] { for (k, v) in parts(c).enumerated() { sum[k] += v * count[c] } }
            let mean = sum.map { Int((Double($0) / Double(b.population) + 0.5).rounded(.down)) }
            return ignored(mean) ? nil : (c: mean, n: b.population)
        }
    }

    private static func parts(_ c: Int) -> [Int] { [c >> 10, c >> 5 & 31, c & 31] }
    private static func color(_ p: [Int]) -> Rgb {
        Rgb(r: Double(p[0] << 3) / 255, g: Double(p[1] << 3) / 255, b: Double(p[2] << 3) / 255)
    }

    /// Palette's default filter: near black, near white, or near the red side of the I line.
    private static func ignored(_ p: [Int]) -> Bool {
        let c = color(p), l = c.lightness
        if l <= 0.05 || l >= 0.95 { return true }
        let saturation = (c.value - min(c.r, c.g, c.b)) / (1 - abs(2 * l - 1))
        return c.hue >= 10 && c.hue <= 37 && saturation <= 0.82
    }
}
