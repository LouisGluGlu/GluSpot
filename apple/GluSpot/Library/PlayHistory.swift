import Foundation
import Observation

/// Every song actually listened to on this phone, newest first, with how many times; and the time
/// heard per platform. Kept in the app's own files; nothing leaves the phone (Android PlayHistory.kt).
@MainActor @Observable
final class PlayHistory {
    struct Entry: Codable, Equatable, Identifiable, Sendable {
        var song: Song, playedAt: Date, count: Int, firstAt: Date
        var id: String { song.id }
    }
    static let limit = 20_000

    private(set) var entries: [Entry] = []
    private(set) var listenMs: [String: Int]
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var unsaved = 0
    @ObservationIgnored private var partial = 0

    init(file: URL = URL.applicationSupportDirectory.appending(path: "play_history.json"), defaults: UserDefaults = .standard) {
        self.file = file
        self.defaults = defaults
        listenMs = defaults.dictionary(forKey: "listenMs") as? [String: Int] ?? [:]
        entries = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    /// One more listen: the song moves to the top and its count goes up.
    func record(_ song: Song, at: Date = Date()) {
        if song.id.isEmpty { return }
        let old = entries.first { $0.song.id == song.id }
        entries.removeAll { $0.song.id == song.id }
        entries.insert(Entry(song: song, playedAt: at, count: (old?.count ?? 0) + 1, firstAt: old?.firstAt ?? at), at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
        let list = entries, file = file
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let d = try? JSONEncoder().encode(list) { try? d.write(to: file, options: .atomic) }
        }
    }

    /// Time really heard. Shown by the second, saved every fifteen.
    func heard(_ ms: Int, _ id: String) {
        partial += ms
        guard partial >= 1000 else { return }
        listenMs[Self.platform(id), default: 0] += partial
        unsaved += partial
        partial = 0
        if unsaved >= 15_000 { unsaved = 0; defaults.set(listenMs, forKey: "listenMs") }
    }

    static func platform(_ id: String) -> String { id.hasPrefix("qq:") ? "qq" : !id.isEmpty && id.allSatisfy(\.isNumber) ? "netease" : "other" }

    /// 再听一次: played more than once, most-played first, beyond the last few.
    var again: [Song] {
        let older = entries.dropFirst(8)
        let often = older.filter { $0.count >= 2 }.sorted { $0.count > $1.count }
        return (often.isEmpty ? Array(older) : often).prefix(20).map(\.song)
    }
}
