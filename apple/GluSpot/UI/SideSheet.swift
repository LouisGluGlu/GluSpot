import SwiftUI

/// Android GlassSheet in landscape: a panel at the right that slides in sideways, so the page stays in view
/// beside it; tapping beside it or dragging its grabber to the right closes it. Portrait keeps the system sheet.
extension View {
    func sideSheet<C: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> C) -> some View {
        modifier(SideSheet(item: Binding(get: { isPresented.wrappedValue ? Flag() : nil }, set: { isPresented.wrappedValue = $0 != nil }),
                           panel: { _ in content() }))
    }

    func sideSheet<T: Identifiable, C: View>(item: Binding<T?>, @ViewBuilder content: @escaping (T) -> C) -> some View {
        modifier(SideSheet(item: item, panel: content))
    }
}

private struct Flag: Identifiable { var id: Int { 0 } }

private struct SideSheet<Item: Identifiable, Panel: View>: ViewModifier {
    @Binding var item: Item?
    let panel: (Item) -> Panel
    @Environment(\.verticalSizeClass) private var vClass
    /// What the landscape panel shows; set without animation, as the panel brings itself in.
    @State private var shown: Item?

    func body(content: Content) -> some View {
        #if os(macOS)
        // The Mac has room for a sheet everywhere.
        content.sheet(item: $item) { panel($0) }
        #else
        let side = vClass == .compact
        content
            .sheet(item: Binding(get: { side ? nil : item }, set: { item = $0 })) { panel($0) }
            .fullScreenCover(item: Binding(get: { shown }, set: { v in shown = v; if v == nil { item = nil } })) { v in
                SidePanel(done: { quietly { shown = nil; item = nil } }) { panel(v) }
                    .presentationBackground(.clear)
            }
            .onChange(of: item?.id, initial: true) { _, _ in
                guard side || item == nil else { return }
                if (shown == nil) != (item == nil) { quietly { shown = item } }
            }
        #endif
    }

    private func quietly(_ change: () -> Void) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t, change)
    }
}

private struct SidePanel<P: View>: View {
    let done: () -> Void
    @ViewBuilder let panel: () -> P
    /// 1: off to the right, 0: in place.
    @State private var drop: CGFloat = 1
    @State private var drag: CGFloat = 0
    @State private var leaving = false

    var body: some View {
        GeometryReader { g in
            let w = min(400, g.size.width * 0.48)
            ZStack(alignment: .trailing) {
                Color.black.opacity(0.22 * (1 - drop)).padding(-200).contentShape(.rect).onTapGesture { leave() }
                panel()
                    .frame(width: w)
                    .frame(maxHeight: .infinity)
                    .background(.thickMaterial)
                    .clipShape(.rect(cornerRadius: 34, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 24)
                    .padding(10)
                    // The grabber, on the panel's open side, takes the drag that closes it (so rows inside
                    // never see it).
                    .overlay(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.7)).frame(width: 5, height: 38)
                            .frame(width: 26).frame(maxHeight: .infinity).contentShape(.rect)
                            .offset(x: -13)
                            .gesture(DragGesture(minimumDistance: 4)
                                .onChanged { drag = max(0, $0.translation.width) }
                                .onEnded { _ in if drag > 90 { leave() } else { withAnimation(.appleBouncy) { drag = 0 } } })
                            .accessibilityLabel("关闭").accessibilityAddTraits(.isButton).accessibilityAction { leave() }
                    }
                    .offset(x: drop * (w + 80) + drag)
            }
        }
        .onAppear { withAnimation(.appleSheet) { drop = 0 } }
    }

    private func leave() {
        guard !leaving else { return }
        leaving = true
        Haptics.tick()
        withAnimation(.spring(duration: 0.3), completionCriteria: .logicallyComplete) { drop = 1 } completion: { done() }
    }
}
