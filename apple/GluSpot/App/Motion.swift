import SwiftUI

extension Animation {
    /// Compose's spring(dampingRatio, stiffness).
    static func compose(_ ratio: Double, _ stiffness: Double) -> Animation {
        .interpolatingSpring(mass: 1, stiffness: stiffness, damping: 2 * ratio * stiffness.squareRoot())
    }
    static let appleSmooth = Animation.spring(response: 0.5, dampingFraction: 1)
    static let appleSnappy = Animation.spring(response: 0.4, dampingFraction: 0.85)
    static let appleBouncy = Animation.spring(response: 0.5, dampingFraction: 0.7)
    static let appleSheet = Animation.spring(response: 0.45, dampingFraction: 0.88)
}
