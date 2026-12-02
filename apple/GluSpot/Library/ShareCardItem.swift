import SwiftUI
import Observation

/// A playlist link arriving: a card of glass over whatever page is up (Android ShareCard). iOS can't put
/// GluSpot in the share sheet without an extension (which a free signing strips), so it comes from the
/// clipboard: on opening the app, a link there is noticed without reading it, and the system's paste button
/// on the card brings it in (no question about the clipboard). The card swings in, fills as it is read and,
/// taken, matches itself behind a ring and flies into 歌单.
@MainActor @Observable
final class ShareCardItem: Identifiable {
    let id = UUID()
    var url = ""
    var platform = ""
    /// ask (a link is on the clipboard), read, ready, busy, done, fail.
    var state = "ask"
    var list: ImportedList?
    var session: ImportSession?
    var error = ""
    /// Already imported: taking it brings it up to date.
    var known: ImportRecord?
    var fresh = 0
}
