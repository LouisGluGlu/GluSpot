import SwiftUI

// The phone's pages that the Mac shares (歌单管理, 导入, 撤回) name a few phone views and modifiers;
// these stand in for them on the Mac.

/// The phone's `Cover`: the Mac's off-main-thread decoded cover.
struct Cover: View {
    let url: String
    var px = 300
    var radius: CGFloat = 10

    var body: some View { CoverImage(url: url, px: px, radius: radius) }
}

extension View {
    /// The phone's floating tab bar insets; the Mac's panes have none.
    func barsPage() -> some View { self }
}

/// Phone keyboard hints: nothing to do with a Mac keyboard.
enum MacTextCaps { case never, words, sentences }
enum MacKeyboard { case URL, `default` }
extension View {
    func textInputAutocapitalization(_ caps: MacTextCaps?) -> some View { self }
    func keyboardType(_ kind: MacKeyboard) -> some View { self }
}
