import AppKit

// The shared iOS code names UIKit's image, colour and font types. On the Mac the AppKit
// equivalents stand in, so that code compiles unchanged for both targets.
typealias UIImage = NSImage
typealias UIColor = NSColor
typealias UIFont = NSFont

extension NSImage {
    /// UIImage.cgImage: the best representation at the image's own size.
    var cgImage: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }
}
