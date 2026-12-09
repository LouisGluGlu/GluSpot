import SwiftUI

/// A page opened over the tab: pushed by value.
/// A page that can be opened: every push goes through one typed path, so two panes can show where you came
/// from and what you opened (Android two panes).
enum Route: Hashable {
    case artist(String, Int?), album(Album), charts(String), wall, gs(String), imports
    /// A platform's playlist (or the GluSpot list that follows it); `page` its own page whatever follows it.
    case playlist(Playlist), page(Playlist)
    case daily, history, accounts, appIcons, providers
    case session(ObjectIdentifier), record(String)
}

/// How a page moves on (Android two panes): in portrait the tab's path; in landscape, from the left pane
/// what is opened replaces the right one, and from the right pane it moves that page to the left.
struct Nav {
    var push: (Route) -> Void
    /// Opens `r` in this page's place.
    var replace: (Route) -> Void
    var pop: () -> Void
}

extension EnvironmentValues {
    @Entry var nav: Nav? = nil
}
