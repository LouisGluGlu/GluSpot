import Foundation

struct DjVoice: Identifiable, Hashable, Sendable { var id: String, name: String, isDefault: Bool, sample: URL? }

/// 私人 DJ's introductions: they play as songs of their own ("dj:<id>"), from the address that came with them.
enum Dj {
    static let prefix = "dj:"
    static func isVoice(_ id: String) -> Bool { id.hasPrefix(prefix) }
    private static let lock = NSLock()
    private nonisolated(unsafe) static var urls: [String: URL] = [:]
    static func url(_ id: String) -> URL? { lock.withLock { urls[id] } }
    static func keep(_ id: String, _ u: URL) { lock.withLock { urls[id] = u } }

    /// One batch in the service's own order. An introduction is kept only when it names the song right after it.
    static func batch(_ resources: [Json]) -> [Song] {
        var songs: [String: Song] = [:], out: [Song] = []
        for r in resources where r.str("type") == "song" {
            let v = r.obj("value")
            if v["songData"] is Json { songs[v.str("songId")] = NeteaseApi.song(v.obj("songData")) }
        }
        for (i, r) in resources.enumerated() {
            let v = r.obj("value")
            if r.str("type") == "song" { if let s = songs[v.str("songId")] { out.append(s) } }
            guard r.str("type") == "audio", let after = resources.dropFirst(i + 1).first(where: { $0.str("type") == "song" })?.obj("value").str("songId"), let next = songs[after] else { continue }
            for a in v.list("audioList") {
                let ids = (a["introductionRelatedSongIds"] as? [Any] ?? []).map { "\($0)" }
                guard ids.contains(after), let url = URL(string: Art.https(a.str("audioUrl"))), !a.str("audioUrl").isEmpty else { continue }
                let label = String(a.str("textType").prefix(24)).trimmed, id = prefix + a.str("audioId")
                keep(id, url)
                out.append(Song(id: id, title: "私人DJ · " + (label.isEmpty ? "语音" : label), artist: "私人DJ", album: next.title, artworkUrl: next.artworkUrl,
                                durationMs: Int(a.double("duration") * 1000), playable: true))
            }
        }
        return out
    }
}

extension NeteaseApi {
    /// The official 9.6.05 Android client's profile on interface3, only for these two calls.
    private func dj(_ uri: String, _ data: Json) async throws -> Json {
        try ok(await client.request(uri, data, .eapi, cookies: ["os": "android", "appver": "9.6.05", "versioncode": "9006005"], domain: "https://interface3.music.163.com"))
    }

    func djVoices() async throws -> [DjVoice] {
        try await dj("/api/aidj/audio/timbre/get", [:]).obj("data").list("timbreOptionsInfos")
            // Mode-bound celebrity voices do not belong to default personal FM.
            .filter { $0.str("bindingMode").isEmpty }
            .compactMap {
                let key = $0.str("timbreKey")
                guard (1...128).contains(key.count), key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }) else { return nil }
                return DjVoice(id: key, name: $0.str("name").trimmed, isDefault: $0["defaultAudio"] as? Bool ?? false, sample: $0.str("playUrl").isEmpty ? nil : URL(string: Art.https($0.str("playUrl"))))
            }
    }

    func personalDj(_ voice: String) async throws -> [Song] {
        let ext: Json = ["noAidjToAidj": false, "lastRequestTimestamp": Int(Date().timeIntervalSince1970 * 1000), "listenedTs": false, "manualedTimbre": true]
        return Dj.batch(try await dj("/api/aidj/content/rcmd/info", ["extInfo": JsonText.encode(ext), "timbreKey": voice]).obj("data").list("aiDjResources"))
    }

    /// A song's moving cover; nil when the service could not be asked, "" when it has none.
    func dynamicCover(_ id: String) async -> String? {
        guard let n = Int(id), let b = try? await client.request("/api/songplay/dynamic-cover", ["songId": n]), b.int("code") == 200 else { return nil }
        let d = b.obj("data")
        return Art.https(d.str("videoPlayUrl").isEmpty ? d.str("url") : d.str("videoPlayUrl"))
    }
}
