import SwiftUI

/// Whether the bars are folded, 0 open or 1 folded (Android FoldTracker.kt). A scroll only decides: once a finger
/// has carried the page far enough one way, the bars fold or open whole on a spring, so they never rest half way.
@MainActor @Observable
final class Bars {
    /// 0 or 1 at rest; in between only while the spring runs.
    private(set) var fold: CGFloat = 0
    /// A page is being edited: the bars make way.
    var away = false
    /// 固定底栏 (or 单行紧凑): scrolling leaves the bars open.
    var pinned = false { didSet { if pinned { settle(0) } } }
    @ObservationIgnored private var travelled: CGFloat = 0
    @ObservationIgnored private var heading = 0
    @ObservationIgnored private let reach: CGFloat

    /// `reach`: how far one steady way decides it; a wavering finger never gets there.
    init(reach: CGFloat = 36) { self.reach = reach }

    private var folded: Bool { fold >= 0.5 }

    /// `dy`: how far the page moved on (down the page is positive).
    func scrolled(_ dy: CGFloat, atEnd: Bool) {
        if dy == 0 || pinned { return }
        let way = dy > 0 ? 1 : -1
        if way != heading { heading = way; travelled = 0 }
        travelled += abs(dy)
        // Running into the end of the page does not fold.
        if atEnd, way == 1 { return }
        guard travelled >= reach else { return }
        if way == 1, !folded { settle(1) } else if way == -1, folded { settle(0) }
    }

    /// The scroll came to rest: at either end of the page the bars are open.
    func rest(atTop: Bool, atEnd: Bool) {
        travelled = 0
        if atTop || atEnd { settle(0) }
    }

    func settle(_ to: CGFloat) {
        travelled = 0
        if fold != to { withAnimation(.compose(0.62, 300)) { fold = to } }
    }
}

private struct BarsPage: ViewModifier {
    @Environment(Bars.self) private var bars
    @Environment(Player.self) private var player
    @Environment(AppModel.self) private var model
    private struct Seen: Equatable { var y: CGFloat, atTop: Bool, atEnd: Bool, past: Bool }
    @State private var pulling = false
    @State private var seen = Seen(y: 0, atTop: true, atEnd: false, past: false)

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .containerBackground(.clear, for: .navigation)
            .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: room) }
            .onScrollGeometryChange(for: Seen.self) { g in
                let y = g.contentOffset.y + g.contentInsets.top
                let room = g.contentSize.height + g.contentInsets.top + g.contentInsets.bottom - g.containerSize.height
                return Seen(y: y, atTop: y <= 1, atEnd: room - y <= 24, past: y < -6 || y > max(0, room) + 6)
            } action: { old, new in
                // Pulled against an end: one soft bump.
                if new.past, !old.past, pulling { Haptics.edge() }
                // Pulling past either end is not scrolling.
                if !new.atTop || !old.atTop { bars.scrolled(max(0, new.y) - max(0, old.y), atEnd: new.atEnd) }
                seen = new
            }
            .onScrollPhaseChange { _, phase in
                pulling = phase == .interacting || phase == .decelerating
                if phase == .idle { bars.rest(atTop: seen.atTop, atEnd: seen.atEnd) }
            }
    }
}

private extension BarsPage {
    /// What the bars cover at the bottom of the page.
    var room: CGFloat {
        guard player.current != nil else { return 88 }
        switch model.barLayout { case .split: return 164; case .merged: return 148; case .compact: return 84 }
    }
}

extension View {
    /// A scrolling page under the floating bars.
    func barsPage() -> some View { modifier(BarsPage()) }
}
