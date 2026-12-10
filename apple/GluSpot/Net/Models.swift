import Foundation

struct Song: Identifiable, Hashable, Sendable, Codable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var artworkUrl: String
    var durationMs: Int
    /// Whether the platform says it will play for this account (nil: not known).
    var playable: Bool?
}

struct Playlist: Identifiable, Hashable, Sendable, Codable {
    var id: String
    var title: String
    var artworkUrl: String
    var trackCount: Int
    var owned: Bool
}

struct Account: Hashable, Sendable { var userId: String; var nickname: String; var avatarUrl: String }

struct AudioStream: Sendable { var url: URL; var level: String; var bitrate: Int; var type: String; var trial: Bool
    /// Non-empty when another platform played the song in place of its own.
    var via = ""
    /// What the address's server wants with every request (a 自定义音源's).
    var headers: [String: String] = [:]
    /// The 自定义音源 that found it ("" for the platforms).
    var provider = ""
    /// The container a provider named, for servers that send no useful Content-Type.
    var mime: String? {
        guard !provider.isEmpty else { return nil }
        switch type {
        case "mp4", "m4a", "m4s", "aac", "alac": return "audio/mp4"
        case "mp3": return "audio/mpeg"
        case "flac": return "audio/flac"
        case "wav": return "audio/wav"
        default: return nil
        }
    }
}

enum QrState: Sendable { case waiting, scanned, confirmed, expired }

/// Raw lyric texts from one source; Lyrics.parse picks the richest timing.
struct LyricSource: Sendable { var yrc = "", lrc = "", translation = "", ttml = "", qrc = "" }

struct NcmError: LocalizedError, Sendable {
    var code: String
    var message: String
    var errorDescription: String? { message }
}

enum Quality {
    static let levels: [(key: String, label: String)] = [
        ("standard", "标准"), ("higher", "较高"), ("exhigh", "极高"), ("lossless", "无损"), ("hires", "Hi-Res"),
        ("jyeffect", "高清环绕声"), ("sky", "沉浸环绕声"), ("jymaster", "超清母带"),
    ]
    static func label(_ key: String) -> String { levels.first { $0.key == key }?.label ?? key }
    static func bitrate(_ key: String) -> Int { ["standard": 128_000, "higher": 192_000, "exhigh": 320_000][key] ?? 999_000 }
}

enum Art {
    /// A cover at about `px` square; NetEase's image server takes ?param=WxH, others get the url as it is.
    static func sized(_ url: String, _ px: Int) -> URL? {
        guard !url.isEmpty else { return nil }
        return URL(string: url.contains("music.126.net") && !url.contains("?") ? "\(url)?param=\(px)y\(px)" : url)
    }
    static func https(_ url: String) -> String {
        if url == "null" { return "" }
        return url.hasPrefix("http://") ? "https://" + url.dropFirst(7) : url
    }
}
