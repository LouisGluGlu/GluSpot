// Makes the alternate app icons: swift tools/make-icons.swift <AppIcon icon.png> <out dir> tools/icon-colours.txt
// (colours from Android IconPalette.kt and AppIcons.kt: key, hex, 1 for the dark wordmark).
import AppKit
import CoreGraphics

let args = CommandLine.arguments
let src = NSImage(contentsOfFile: args[1])!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let out = args[2]
let W = 1024
var px = [UInt8](repeating: 0, count: W * W * 4)
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: &px, width: W, height: W, bitsPerComponent: 8, bytesPerRow: W * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(src, in: CGRect(x: 0, y: 0, width: W, height: W))
func mx(_ i: Int) -> Int { Int(max(px[i * 4], px[i * 4 + 1], px[i * 4 + 2])) }
// Outside the art: dark pixels reached from the corners.
var outside = [Bool](repeating: false, count: W * W)
var stack = [0, W - 1, W * (W - 1), W * W - 1]
while let i = stack.popLast() {
    if outside[i] || mx(i) > 60 { continue }
    outside[i] = true
    let x = i % W, y = i / W
    if x > 0 { stack.append(i - 1) }; if x < W - 1 { stack.append(i + 1) }
    if y > 0 { stack.append(i - W) }; if y < W - 1 { stack.append(i + W) }
}
// Foreground with alpha: inside opaque; at the edge, as bright as it is.
var fg = [Double](repeating: 0, count: W * W * 4), fgDark = fg
for i in 0..<(W * W) {
    let r = Double(px[i * 4]) / 255, g = Double(px[i * 4 + 1]) / 255, b = Double(px[i * 4 + 2]) / 255
    // Black is the old background, wherever it is (letters' counters too); the pupils are dark brown, kept.
    // Edges: the colour went towards black as it faded, so the brightest channel tells how much is there.
    let m = max(r, g, b)
    var a = 1.0
    if outside[i] || m < 0.14 { a = min(1, m / 0.9) }
    if !outside[i], m >= 0.14 { a = 1 }
    if a < 0.04 { continue }
    let ur = min(1, r / a), ug = min(1, g / a), ub = min(1, b / a)
    fg[i * 4] = ur; fg[i * 4 + 1] = ug; fg[i * 4 + 2] = ub; fg[i * 4 + 3] = a
    // The wordmark: white and colourless; on light colours it is dark.
    let hi = max(ur, ug, ub), lo = min(ur, ug, ub)
    let y = i / W
    let word = hi > 0.75 && (hi - lo) < 0.06 && y > 455
    fgDark[i * 4] = word ? 0.08 : ur; fgDark[i * 4 + 1] = word ? 0.08 : ug; fgDark[i * 4 + 2] = word ? 0.09 : ub; fgDark[i * 4 + 3] = a
}
// The art fills the icon's middle: the source draws it inside a rounded square of its own.
func render(_ hex: UInt32, dark: Bool, _ path: String) {
    var o = [UInt8](repeating: 255, count: W * W * 4)
    let br = Double((hex >> 16) & 255) / 255, bg = Double((hex >> 8) & 255) / 255, bb = Double(hex & 255) / 255
    let f = dark ? fgDark : fg
    let scale = 1.18, c = Double(W) / 2
    for y in 0..<W { for x in 0..<W {
        // Sample the art scaled up about the middle.
        let sx = Int((Double(x) - c) / scale + c), sy = Int((Double(y) - c) / scale + c - 40)
        var r = br, g = bg, b = bb
        if sx >= 0, sx < W, sy >= 0, sy < W {
            let j = (sy * W + sx) * 4, a = f[j + 3]
            r = f[j] * a + br * (1 - a); g = f[j + 1] * a + bg * (1 - a); b = f[j + 2] * a + bb * (1 - a)
        }
        let k = (y * W + x) * 4
        o[k] = UInt8(r * 255); o[k + 1] = UInt8(g * 255); o[k + 2] = UInt8(b * 255); o[k + 3] = 255
    } }
    let octx = CGContext(data: &o, width: W, height: W, bitsPerComponent: 8, bytesPerRow: W * 4, space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let rep = NSBitmapImageRep(cgImage: octx.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
// The art alone, as the icons place it, for previews drawn in the app.
func foreground(dark: Bool, _ path: String) {
    let n = 512, f = dark ? fgDark : fg
    var o = [UInt8](repeating: 0, count: n * n * 4)
    let scale = 1.18 * Double(n) / Double(W), c = Double(W) / 2
    for y in 0..<n { for x in 0..<n {
        let sx = Int((Double(x) - Double(n) / 2) / scale + c), sy = Int((Double(y) - Double(n) / 2) / scale + c - 40)
        guard sx >= 0, sx < W, sy >= 0, sy < W else { continue }
        let j = (sy * W + sx) * 4, a = f[j + 3], k = (y * n + x) * 4
        o[k] = UInt8(f[j] * a * 255); o[k + 1] = UInt8(f[j + 1] * a * 255); o[k + 2] = UInt8(f[j + 2] * a * 255); o[k + 3] = UInt8(a * 255)
    } }
    let octx = CGContext(data: &o, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    try! NSBitmapImageRep(cgImage: octx.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
foreground(dark: false, out + "/fg_light.png")
foreground(dark: true, out + "/fg_dark.png")
// key hex dark
for line in try! String(contentsOfFile: args[3], encoding: .utf8).split(separator: "\n") {
    let p = line.split(separator: " ")
    render(UInt32(p[1], radix: 16)!, dark: p[2] == "1", out + "/" + p[0] + ".png")
}
