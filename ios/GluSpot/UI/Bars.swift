import SwiftUI

/// How far the bars are folded, 0 open to 1 folded, led by the page's scrolling (Android FoldTracker.kt).
@MainActor @Observable
final class Bars {
    private(set) var fold: CGFloat = 0
    /// A page is being edited: the bars make way.
    var away = false
    @ObservationIgnored private var travelled: CGFloat = 0
    @ObservationIgnored private var leading = false
    @ObservationIgnored private var heading = 0
    @ObservationIgnored private let slop: CGFloat = 14
    @ObservationIgnored private let range: CGFloat

    init(range: CGFloat = 110) { self.range = range }

    /// `dy`: how far the page moved on (down the page is positive).
    func scrolled(_ dy: CGFloat, atEnd: Bool) {
        if dy == 0 { return }
        let way = dy > 0 ? 1 : -1
        if way != heading { heading = way; travelled = 0; leading = false }
        travelled += abs(dy)
        if !leading { if travelled >= slop { leading = true }; return }
        if atEnd, way == 1 { return }
        fold = min(1, max(0, fold + CGFloat(way) * abs(dy) / range))
    }

    func rest(atTop: Bool, atEnd: Bool) { settle(atTop || atEnd || fold < 0.45 ? 0 : 1) }

    func settle(_ to: CGFloat) {
        travelled = 0
        leading = false
        if fold != to { withAnimation(.compose(0.62, 300)) { fold = to } }
    }
}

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

/// 震感: 0 none, 1 light, 2 strong.
@MainActor
enum Haptics {
    static var level = UserDefaults.standard.object(forKey: "haptics") as? Int ?? 1 {
        didSet { UserDefaults.standard.set(level, forKey: "haptics") }
    }
    private static func play(_ style: UIImpactFeedbackGenerator.FeedbackStyle, _ strength: CGFloat) {
        if level > 0 { UIImpactFeedbackGenerator(style: style).impactOccurred(intensity: min(1, strength * (level == 2 ? 1.5 : 1))) }
    }
    static func tick() { play(.light, 0.8) }
    static func confirm() { play(.medium, 0.7) }
    static func threshold() { play(.rigid, 1) }
    static func land() { play(.soft, 0.7) }
}

private struct BarsPage: ViewModifier {
    @Environment(Bars.self) private var bars
    @Environment(Player.self) private var player
    private struct Seen: Equatable { var y: CGFloat, atTop: Bool, atEnd: Bool }
    @State private var seen = Seen(y: 0, atTop: true, atEnd: false)

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .containerBackground(.clear, for: .navigation)
            .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: player.current == nil ? 88 : 164) }
            .onScrollGeometryChange(for: Seen.self) { g in
                let y = g.contentOffset.y + g.contentInsets.top
                let room = g.contentSize.height + g.contentInsets.top + g.contentInsets.bottom - g.containerSize.height
                return Seen(y: y, atTop: y <= 1, atEnd: room - y <= 24)
            } action: { old, new in
                // Pulling past either end is not scrolling.
                if !new.atTop || !old.atTop { bars.scrolled(max(0, new.y) - max(0, old.y), atEnd: new.atEnd) }
                seen = new
            }
            .onScrollPhaseChange { _, phase in if phase == .idle { bars.rest(atTop: seen.atTop, atEnd: seen.atEnd) } }
    }
}

extension View {
    /// A scrolling page under the floating bars.
    func barsPage() -> some View { modifier(BarsPage()) }
}
