import AppKit

/// The iOS touch feedback's names, felt on a Force Touch trackpad where macOS offers it.
/// 震感 0 turns it off, as on iOS.
@MainActor
enum Haptics {
    static var level = UserDefaults.standard.object(forKey: "haptics") as? Int ?? 1 {
        didSet { UserDefaults.standard.set(level, forKey: "haptics") }
    }

    private static func feel(_ p: NSHapticFeedbackManager.FeedbackPattern) {
        guard level > 0 else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(p, performanceTime: .now)
    }

    static func tick() { feel(.alignment) }
    static func confirm() { feel(.generic) }
    static func toggle() { feel(.generic) }
    static func threshold() { feel(.levelChange) }
    static func land() {}
    static func lift() { feel(.generic) }
    static func nudge() { feel(.alignment) }
    static func detent() { feel(.alignment) }
    static func drop() { feel(.generic) }
    static func edge() { feel(.levelChange) }
}
