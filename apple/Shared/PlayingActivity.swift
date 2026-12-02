import ActivityKit
import AppIntents
import Foundation

/// The playing song on the lock screen and in the Dynamic Island (Android's player widget and island card).
/// Everything comes from the app with each update: no App Group, no shared files.
struct PlayingAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var artist: String
        /// The line being sung ("" when there are no lyrics or 显示歌词 is off).
        var line: String
        var playing: Bool
        /// The song's colour, 0xRRGGBB.
        var tint: Int
        /// A small cover (JPEG, a couple of KB: the whole state must stay under 4 KB).
        var cover: Data?
        /// Where the song started, as if played without a stop, and how long it is: the bar runs by itself.
        var start: Date
        var durationMs: Int
        /// While paused: how far it is.
        var positionMs: Int
    }
}

/// What the activity's buttons do; the app sets it (the intents run in the app's process).
enum PlayingControl {
    @MainActor static var run: ((String) -> Void)?
}

struct TogglePlayIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "播放 / 暂停"
    init() {}
    @MainActor func perform() async throws -> some IntentResult { PlayingControl.run?("toggle"); return .result() }
}

struct NextSongIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "下一首"
    init() {}
    @MainActor func perform() async throws -> some IntentResult { PlayingControl.run?("next"); return .result() }
}

struct PreviousSongIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "上一首"
    init() {}
    @MainActor func perform() async throws -> some IntentResult { PlayingControl.run?("previous"); return .result() }
}
