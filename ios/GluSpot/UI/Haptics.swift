import CoreHaptics
import UIKit

/// The app's touch feedback (Android Haptics.kt), each event made of the same parts: a tick or a click
/// (short, sharp), a low tick (short, dull), a thud (deep, dying away) and a quick rise (a swell).
/// 震感: 0 none, 1 light, 2 strong.
@MainActor
enum Haptics {
    static var level = UserDefaults.standard.object(forKey: "haptics") as? Int ?? 1 {
        didSet { UserDefaults.standard.set(level, forKey: "haptics") }
    }

    private enum Part { case tick, lowTick, click, thud, rise }
    private static var engine: CHHapticEngine?
    private static var players: [String: CHHapticPatternPlayer] = [:]
    private static var last = Date.distantPast
    private static let able = CHHapticEngine.capabilitiesForHardware().supportsHaptics

    /// Selection (tabs, picking in a list): a light, dry tap.
    static func tick() { play("tick", 70, [(.tick, 0.5, 0)]) }
    /// Play and pause: short and firm.
    static func confirm() { play("confirm", 60, [(.click, 0.9, 0)]) }
    /// A switch flipping: firm, then a lighter echo.
    static func toggle() { play("toggle", 60, [(.click, 0.8, 0), (.tick, 0.4, 50)]) }
    /// A swipe crossed its threshold: two pulses rising.
    static func threshold() { play("threshold", 120, [(.rise, 0.6, 0), (.click, 1, 20)]) }
    /// The player landing open or closed: a swell that settles.
    static func land() { play("land", 150, [(.thud, 0.55, 0)]) }
    /// A block picked up.
    static func lift() { play("lift", 120, [(.rise, 0.45, 0), (.click, 0.55, 10)]) }
    /// The carried block passed another and they swapped: barely there.
    static func nudge() { play("nudge", 60, [(.lowTick, 0.7, 0)]) }
    /// The corner handle clicked to the next size.
    static func detent() { play("detent", 60, [(.tick, 0.9, 0)]) }
    /// A block set down.
    static func drop() { play("drop", 120, [(.thud, 0.4, 0)]) }
    /// A list hit its top or bottom: two faint taps, like a soft bounce.
    static func edge() { play("edge", 250, [(.lowTick, 0.8, 0), (.lowTick, 0.5, 60)]) }

    /// `gap` keeps quick repeats from smearing into a buzz. Parts: what, how strong, and the pause before it (ms).
    private static func play(_ name: String, _ gap: Double, _ parts: [(Part, Float, Double)]) {
        let now = Date()
        guard level > 0, able, now.timeIntervalSince(last) * 1000 >= gap else { return }
        last = now
        let key = "\(name)\(level)"
        do {
            let engine = try running()
            if players[key] == nil { players[key] = try engine.makePlayer(with: CHHapticPattern(events: events(parts), parameters: [])) }
            try players[key]?.start(atTime: CHHapticTimeImmediate)
        } catch {
            // The engine was taken away (a call, the background): the next event starts another.
            Self.engine = nil
            players = [:]
        }
    }

    private static func running() throws -> CHHapticEngine {
        if let engine { return engine }
        let e = try CHHapticEngine()
        e.playsHapticsOnly = true
        e.isAutoShutdownEnabled = true
        e.resetHandler = { Task { @MainActor in engine = nil; players = [:] } }
        try e.start()
        engine = e
        return e
    }

    private static func events(_ parts: [(Part, Float, Double)]) -> [CHHapticEvent] {
        let strong = level >= 2
        var at = 0.0, out: [CHHapticEvent] = []
        func event(_ type: CHHapticEvent.EventType, _ intensity: Float, _ sharpness: Float, _ duration: Double = 0, _ more: [CHHapticEventParameter] = []) {
            out.append(CHHapticEvent(eventType: type, parameters: [.init(parameterID: .hapticIntensity, value: min(1, intensity)),
                                                                   .init(parameterID: .hapticSharpness, value: sharpness)] + more, relativeTime: at, duration: duration))
        }
        for (part, scale, pause) in parts {
            at += pause / 1000
            // 重度: ticks become clicks, and everything is stronger.
            let s = strong ? min(1, scale * 1.4 + 0.2) : scale
            switch strong && (part == .tick || part == .lowTick) ? .click : part {
            case .tick: event(.hapticTransient, s, 0.75); at += 0.008
            case .lowTick: event(.hapticTransient, s * 0.6, 0.2); at += 0.01
            case .click: event(.hapticTransient, s, 0.55); at += 0.012
            case .thud:
                event(.hapticTransient, s * 0.8, 0.1)
                event(.hapticContinuous, s * 0.55, 0.1, 0.06, [.init(parameterID: .decayTime, value: 0.12), .init(parameterID: .sustained, value: 0)])
                at += 0.15
            case .rise:
                event(.hapticContinuous, s * 0.5, 0.35, 0.05, [.init(parameterID: .attackTime, value: 0.05), .init(parameterID: .releaseTime, value: 0.01)])
                at += 0.05
            }
        }
        return out
    }
}

