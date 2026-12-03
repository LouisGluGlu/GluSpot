import SwiftUI

/// A block's place on the grid, as the layout needs it.
private struct BlockSpan: LayoutValueKey {
    struct Value: Equatable { var w = 1, h = 1, full = false, pulled: CGSize?, column: Int? }
    static let defaultValue = Value()
}

/// Square columns packed like iOS's Control Center (Android BlockGrid.kt).
struct BlockGridLayout: Layout {
    var cols: Int
    var gap: CGFloat = 12

    private func cell(_ width: CGFloat) -> CGFloat { max(1, (width - gap * CGFloat(cols - 1)) / CGFloat(cols)) }
    private func span(_ n: Int, _ cell: CGFloat) -> CGFloat { CGFloat(n) * cell + CGFloat(max(0, n - 1)) * gap }

    private func plan(_ width: CGFloat, _ subviews: Subviews) -> (frames: [CGRect], height: CGFloat) {
        let cell = cell(width)
        var sizes: [CGSize] = []
        let items = subviews.map { v -> BlockPacking.Item in
            let s = v[BlockSpan.self]
            let w = s.full ? cols : min(cols, max(1, s.w)), wide = span(w, cell)
            let tall = s.full ? v.sizeThatFits(ProposedViewSize(width: wide, height: nil)).height : span(s.h, cell)
            sizes.append(s.pulled ?? CGSize(width: wide, height: tall))
            return .init(w: w, height: tall, column: s.column)
        }
        let p = BlockPacking.place(items, cols: cols, gap: gap)
        let frames = zip(p.spots, sizes).map { CGRect(origin: CGPoint(x: CGFloat($0.col) * (cell + gap), y: $0.top), size: $1) }
        return (frames, p.height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 360
        return CGSize(width: width, height: plan(width, subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, f) in zip(subviews, plan(bounds.width, subviews).frames) {
            v.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size))
        }
    }
}

/// Editing a page of blocks: which is carried, which corner is pulled, and where everything is.
@MainActor @Observable
final class BlockEditor {
    var editing = false
    private(set) var dragging: String?
    /// The finger, and where it holds the block, in the screen's coordinates.
    private(set) var pointer = CGPoint.zero
    @ObservationIgnored private(set) var grab = CGPoint.zero
    @ObservationIgnored var frames: [String: CGRect] = [:]
    @ObservationIgnored private var movedAt: CGPoint?
    private(set) var lifted = false
    var resizing: String?
    var pulled = CGSize.zero
    @ObservationIgnored var from = (w: 1, h: 1)
    @ObservationIgnored var onMove: (String, String) -> Void = { _, _ in }

    func start(_ id: String, _ at: CGPoint) {
        guard let f = frames[id] else { return }
        if !editing { withAnimation(.compose(0.7, 300)) { editing = true } }
        grab = CGPoint(x: at.x - f.minX, y: at.y - f.minY)
        pointer = at
        movedAt = nil
        dragging = id
        withAnimation(.compose(0.6, 420)) { lifted = true }
        Haptics.lift()
    }

    func move(_ at: CGPoint) {
        guard dragging != nil else { return }
        pointer = at
        hover()
    }

    /// Onto the block under the finger, once per real move, so blocks of different sizes can't flicker.
    func hover() {
        guard let d = dragging else { return }
        if let m = movedAt, hypot(pointer.x - m.x, pointer.y - m.y) < 28 { return }
        guard let target = frames.first(where: { $0.key != d && $0.value.contains(pointer) })?.key else { return }
        movedAt = pointer
        Haptics.nudge()
        withAnimation(.compose(0.82, 520)) { onMove(d, target) }
    }

    /// The carried copy springs into its slot, then the block itself shows again.
    func drop() {
        guard let d = dragging else { return }
        Haptics.drop()
        withAnimation(.compose(0.72, 380), completionCriteria: .logicallyComplete) {
            lifted = false
            if let f = frames[d] { pointer = CGPoint(x: f.minX + grab.x, y: f.minY + grab.y) }
        } completion: { if !self.lifted { self.dragging = nil } }
    }
}

#if os(iOS)
/// A hold that picks a block up and then follows the finger; scrolling keeps working until it does.
private struct HoldDrag: UIGestureRecognizerRepresentable {
    let hold: Double
    let began: (CGPoint) -> Void
    let moved: (CGPoint) -> Void
    let ended: () -> Void

    /// The card under the finger has a press of its own, which must not keep the hold from being seen.
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let g = UILongPressGestureRecognizer()
        g.minimumPressDuration = hold
        g.delegate = context.coordinator
        return g
    }
    func updateUIGestureRecognizer(_ g: UILongPressGestureRecognizer, context: Context) { g.minimumPressDuration = hold }
    func handleUIGestureRecognizerAction(_ g: UILongPressGestureRecognizer, context: Context) {
        let at = context.converter.location(in: .global)
        switch g.state {
        case .began: began(at)
        case .changed: moved(at)
        case .ended, .cancelled, .failed: ended()
        default: break
        }
    }
}

#else
/// The Mac's hold: the button held still for `hold`, then dragged. While editing it starts at once.
@MainActor private func holdDrag(_ editor: BlockEditor, hold: Double, began: @escaping (CGPoint) -> Void, moved: @escaping (CGPoint) -> Void,
                                 ended: @escaping () -> Void) -> some Gesture {
    LongPressGesture(minimumDuration: hold, maximumDistance: 8)
        .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
        .onChanged { v in
            // A corner being pulled is a resize, not a move: the block stays where it is.
            guard editor.resizing == nil, case .second(true, let d?) = v else { return }
            if editor.dragging == nil { began(d.startLocation) }
            moved(d.location)
        }
        .onEnded { _ in if editor.dragging != nil { ended() } }
}
#endif

struct BlockSpec: Identifiable, Equatable {
    var id: String
    var w: Int, h: Int
    /// As wide as the grid and as tall as its content.
    var full: Bool
}

struct BlockGrid<Content: View, Extra: View>: View {
    @Bindable var editor: BlockEditor
    let specs: [BlockSpec]
    let cols: Int
    let width: CGFloat
    let resize: (String, Int, Int) -> Void
    let remove: (String) -> Void
    @ViewBuilder let extra: (BlockSpec) -> Extra
    @ViewBuilder let content: (BlockSpec) -> Content
    private let gap: CGFloat = 12
    @State private var column: Int?

    private var cell: CGFloat { max(1, (width - gap * CGFloat(cols - 1)) / CGFloat(cols)) }
    private func span(_ n: Int) -> CGFloat { CGFloat(n) * cell + CGFloat(max(0, n - 1)) * gap }

    var body: some View {
        BlockGridLayout(cols: cols, gap: gap) {
            ForEach(specs) { spec in
                let live = editor.resizing == spec.id
                content(spec)
                    .allowsHitTesting(!editor.editing)
                    .overlay { if editor.editing { Color.clear.contentShape(.rect).onTapGesture { Haptics.tick() } } }
                    .overlay(alignment: .topTrailing) { if editor.editing { extra(spec) } }
                    .overlay(alignment: .topLeading) { if editor.editing { removeBadge(spec.id) } }
                    .overlay(alignment: .bottomTrailing) { if editor.editing, !spec.full { handle(spec) } }
                    .scaleEffect(editor.editing && !live ? 0.965 : 1)
                    .opacity(editor.dragging == spec.id ? 0 : 1)
                    #if os(iOS)
                    .gesture(HoldDrag(hold: editor.editing ? 0.22 : 0.45, began: { editor.start(spec.id, $0) }, moved: { editor.move($0) }, ended: { editor.drop() }))
                    #else
                    // Alongside the card's own click, which ignores a release once editing has begun.
                    .simultaneousGesture(holdDrag(editor, hold: editor.editing ? 0.01 : 0.45, began: { editor.start(spec.id, $0) }, moved: { editor.move($0) }, ended: { editor.drop() }),
                                         including: editor.resizing == nil ? .all : .subviews)
                    #endif
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { editor.frames[spec.id] = $0 }
                    .onDisappear { editor.frames[spec.id] = nil }
                    .layoutValue(key: BlockSpan.self, value: .init(w: spec.w, h: spec.h, full: spec.full, pulled: live ? pulledSize(spec) : nil, column: live ? column : nil))
                    .zIndex(live ? 1 : 0)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        // Whatever changes the page (a block added, pinned elsewhere, removed, resized, or the window
        // giving more columns), the others slide into the freed places instead of jumping.
        .animation(.compose(0.82, 420), value: specs)
        .animation(.compose(0.82, 420), value: cols)
    }

    private func pulledSize(_ s: BlockSpec) -> CGSize {
        CGSize(width: min(span(cols) * 1.06, max(span(1) * 0.85, span(min(cols, editor.from.w)) + editor.pulled.width)),
               height: min(span(BlockPacking.tallest) * 1.06, max(span(1) * 0.85, span(editor.from.h) + editor.pulled.height)))
    }

    private func removeBadge(_ id: String) -> some View {
        Button { Haptics.confirm(); withAnimation(.compose(0.82, 520)) { remove(id) } } label: {
            Image(systemName: "minus").font(.system(size: 13, weight: .bold)).foregroundStyle(.black)
                .frame(width: 26, height: 26).background(Color(white: 0.92).opacity(0.94), in: .circle).shadow(radius: 3)
                .padding(8).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .offset(x: -14, y: -14)
        .accessibilityLabel("移除")
        .transition(.scale.combined(with: .opacity))
    }

    /// The curved bar following the block's rounded corner.
    private func handle(_ spec: BlockSpec) -> some View {
        Path { p in p.addArc(center: CGPoint(x: 32, y: 32), radius: 20, startAngle: .degrees(14), endAngle: .degrees(76), clockwise: false) }
            .stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round))
            .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
            .frame(width: 58, height: 58)
            .contentShape(.rect)
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { d in
                    // The block's own carry may have caught the same press first; it lets go here.
                    if editor.dragging == spec.id, editor.resizing != spec.id { editor.drop() }
                    if editor.resizing != spec.id {
                        editor.from = (w: min(cols, spec.w), h: spec.h)
                        if let f = editor.frames[spec.id], let left = editor.frames.values.map(\.minX).min() { column = Int(((f.minX - left) / (cell + gap)).rounded()) }
                        editor.resizing = spec.id
                        Haptics.tick()
                    }
                    editor.pulled = d.translation
                    let now = (w: min(cols, spec.w), h: spec.h)
                    let w = BlockPacking.next(now.w, Double(editor.from.w) + d.translation.width / (cell + gap))
                    let h = BlockPacking.next(now.h, Double(editor.from.h) + d.translation.height / (cell + gap))
                    let to = BlockPacking.nearest(w, h, cols: cols, current: now)
                    if to.w != now.w || to.h != now.h { Haptics.detent(); withAnimation(.compose(0.82, 520)) { resize(spec.id, to.w, to.h) } }
                }
                .onEnded { _ in
                    // The edge springs onto the size it committed to.
                    withAnimation(.compose(0.72, 420)) { editor.resizing = nil; editor.pulled = .zero; column = nil }
                })
            .accessibilityLabel("调整大小")
            .transition(.scale.combined(with: .opacity))
    }
}

/// The carried block, drawn over the page under the finger.
struct CarriedBlock<Content: View>: View {
    let editor: BlockEditor
    @ViewBuilder let content: (String) -> Content

    var body: some View {
        GeometryReader { g in
            if let d = editor.dragging, let f = editor.frames[d] {
                let o = g.frame(in: .global).origin
                content(d)
                    .frame(width: f.width, height: f.height)
                    .scaleEffect(editor.lifted ? 1.03 : 0.965)
                    .shadow(color: .black.opacity(editor.lifted ? 0.35 : 0), radius: 18, y: 10)
                    .offset(x: editor.pointer.x - editor.grab.x - o.x, y: editor.pointer.y - editor.grab.y - o.y)
            }
        }
        .allowsHitTesting(false)
    }
}
