import SwiftUI

/// Pieces left to right, wrapping at the width.
struct WordFlow: Layout {
    var gap: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, at) in zip(subviews, place(bounds.width, subviews).points) {
            v.place(at: CGPoint(x: bounds.minX + at.x, y: bounds.minY + at.y), anchor: .topLeading, proposal: .unspecified)
        }
    }

    private func place(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, high: CGFloat = 0, widest: CGFloat = 0
        var points: [CGPoint] = []
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width + 0.5 { x = 0; y += high + gap; high = 0 }
            points.append(CGPoint(x: x, y: y))
            x += s.width + gap
            high = max(high, s.height)
            widest = max(widest, x - gap)
        }
        return (CGSize(width: widest, height: y + high), points)
    }
}
