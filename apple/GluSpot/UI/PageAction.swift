import SwiftUI

extension View {
    /// A page's own buttons: in the navigation bar on the phone; on the Mac, whose window has no toolbar,
    /// in a row along the top of the pane.
    @ViewBuilder func pageActions<B: View>(@ViewBuilder _ buttons: () -> B) -> some View {
        #if os(macOS)
        safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 8) { Spacer(); buttons() }.buttonStyle(.bordered).padding(.horizontal, 20).padding(.vertical, 6)
        }
        #else
        toolbar { buttons() }
        #endif
    }
}
