import Foundation

/// The NetEase operations used so far; endpoints and crypto follow Android's NeteaseApi.kt.
struct NeteaseApi: Sendable {
    let client: NcmClient

    private func ok(_ body: Json) throws -> Json {
        let code = body.int("code", -1)
        if [301, 401, 403].contains(code) { throw NcmError(code: "auth_required", message: "登录已失效，请重新扫码登录") }
        if code != 200 {
            let m = body.str("message")
            throw NcmError(code: "invalid_response", message: m.isEmpty ? "音乐服务请求失败（\(code)）" : m)
        }
        return body
    }

    // MARK: sign-in

    func qrKey() async throws -> String {
        let key = try ok(await client.request("/api/login/qrcode/unikey", ["type": 3])).str("unikey")
        if key.isEmpty { throw NcmError(code: "invalid_response", message: "没有拿到登录二维码") }
        return key
    }

    func qrUrl(_ key: String) -> String { "https://music.163.com/login?codekey=\(key)" }

    func qrCheck(_ key: String) async throws -> QrState {
        let body = try await client.request("/api/login/qrcode/client/login", ["key": key, "type": 3])
        switch body.int("code") {
        case 800: return .expired
        case 801: return .waiting
        case 802: return .scanned
        case 803: return .confirmed
        default: throw NcmError(code: "invalid_response", message: "登录服务异常，请刷新二维码")
        }
    }

    func account() async throws -> Account? {
        let body = try await client.request("/api/w/nuser/account/get", [:], .weapi)
        let p = body.obj("profile")
        guard body.int("code") == 200, p.int("userId") > 0 else { return nil }
        return Account(userId: p.str("userId"), nickname: p.str("nickname"), avatarUrl: Art.https(p.str("avatarUrl")))
    }

    // MARK: library

    func playlists(userId: String) async throws -> [Playlist] {
        let body = try ok(await client.request("/api/user/playlist", ["uid": userId, "limit": 100, "offset": 0, "includeVideo": true], .weapi))
        return body.list("playlist").map {
            Playlist(id: $0.str("id"), title: $0.str("name"), artworkUrl: Art.https($0.str("coverImgUrl")),
                     trackCount: $0.int("trackCount"), owned: $0.obj("creator").str("userId") == userId)
        }
    }

    func playlistTracks(_ id: String) async throws -> [Song] {
        let detail = try ok(await client.request("/api/v6/playlist/detail", ["id": id, "n": 100_000, "s": 8]))
        let ids = detail.obj("playlist").list("trackIds").prefix(1000).map { $0.int("id") }
        var out: [Song] = []
        for start in stride(from: 0, to: ids.count, by: 500) {
            let chunk = ids[start..<min(start + 500, ids.count)]
            let c = "[" + chunk.map { "{\"id\":\($0)}" }.joined(separator: ",") + "]"
            out += try ok(await client.request("/api/v3/song/detail", ["c": c])).list("songs").map { Self.song($0) }
        }
        return out
    }

    func dailySongs() async throws -> [Song] {
        try ok(await client.request("/api/v3/discovery/recommend/songs", [:], .weapi))
            .obj("data").list("dailySongs").map { Self.song($0) }
    }

    /// The signed-in user's daily playlists, topped up with the general picks when there are few.
    func recommendedPlaylists() async throws -> [Playlist] {
        let body = try? ok(await client.request("/api/v1/discovery/recommend/resource", [:], .weapi))
        var out = (body?.list("recommend") ?? []).map {
            Playlist(id: $0.str("id"), title: $0.str("name"), artworkUrl: Art.https($0.str("picUrl")),
                     trackCount: $0.int("trackcount", $0.int("trackCount")), owned: false)
        }
        if out.count >= 30 { return Array(out.prefix(30)) }
        if out.isEmpty { return try await personalizedPlaylists() }
        for p in (try? await personalizedPlaylists()) ?? [] where !out.contains(where: { $0.id == p.id }) { out.append(p) }
        return Array(out.prefix(30))
    }

    func hotPlaylists(offset: Int) async throws -> [Playlist] {
        let body = try ok(await client.request("/api/playlist/list", ["cat": "全部", "order": "hot", "limit": 30, "offset": offset, "total": true], .weapi))
        return body.list("playlists").map {
            Playlist(id: $0.str("id"), title: $0.str("name"), artworkUrl: Art.https($0.str("coverImgUrl")), trackCount: $0.int("trackCount"), owned: false)
        }
    }

    /// 私人漫游 in one of NetEase's styles; a style the service does not answer falls back to the default.
    func personalFm(_ mode: RoamMode) async throws -> [Song] {
        if mode.mode != "DEFAULT" {
            var data: Json = ["mode": mode.mode, "limit": 3]
            if !mode.sub.isEmpty { data["subMode"] = mode.sub }
            let songs = (try? ok(await client.request("/api/v1/radio/get", data, .weapi)))?.list("data").map { Self.song($0) } ?? []
            if !songs.isEmpty { return songs }
        }
        return try ok(await client.request("/api/v1/radio/get", [:], .weapi)).list("data").map { Self.song($0) }
    }

    func personalizedPlaylists() async throws -> [Playlist] {
        let body = try ok(await client.request("/api/personalized/playlist", ["limit": 30, "total": true, "n": 1000], .weapi))
        return body.list("result").map {
            Playlist(id: $0.str("id"), title: $0.str("name"), artworkUrl: Art.https($0.str("picUrl")),
                     trackCount: $0.int("trackCount"), owned: false)
        }
    }

    func search(_ query: String) async throws -> [Song] {
        let body = try ok(await client.request("/api/cloudsearch/pc", ["s": query, "type": 1, "limit": 30, "offset": 0, "total": true]))
        return body.obj("result").list("songs").map { Self.song($0) }
    }

    func likedIds(userId: String) async throws -> Set<String> {
        let body = try ok(await client.request("/api/song/like/get", ["uid": userId]))
        return Set((body["ids"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.stringValue })
    }

    func like(_ id: String, _ on: Bool) async throws {
        _ = try ok(await client.request("/api/radio/like", ["alg": "itembased", "trackId": id, "like": on, "time": "3"], .weapi))
    }

    // MARK: playing

    /// The level request over weapi, then eapi, then the older bitrate request.
    func stream(_ id: String, level: String) async throws -> AudioStream {
        for crypto in [NcmClient.Crypto.weapi, .eapi] {
            let body = try? await client.request("/api/song/enhance/player/url/v1",
                                                 ["ids": "[\(id)]", "level": level, "encodeType": "flac"], crypto)
            if let s = Self.streamRow(body?.list("data").first, asked: level) { return s }
        }
        let body = try? await client.request("/api/song/enhance/player/url", ["ids": "[\"\(id)\"]", "br": Quality.bitrate(level)])
        if var s = Self.streamRow(body?.list("data").first, asked: level) {
            if s.type.lowercased() == "flac" { s.level = "lossless" }
            else { s.level = s.bitrate >= 320_000 ? "exhigh" : s.bitrate >= 192_000 ? "higher" : "standard" }
            return s
        }
        throw NcmError(code: "not_playable", message: "平台未授权可播放地址")
    }

    private static func streamRow(_ row: Json?, asked: String) -> AudioStream? {
        guard let row, let url = URL(string: Art.https(row.str("url"))), url.scheme != nil else { return nil }
        let level = row.str("level")
        return AudioStream(url: url, level: level.isEmpty ? asked : level, bitrate: row.int("br"),
                           type: row.str("type"), trial: row.present("freeTrialInfo"))
    }

    func lyrics(_ id: String) async throws -> LyricSource {
        func text(_ o: Json?, _ key: String) -> String { o?.obj(key).str("lyric") ?? "" }
        let newer = try? await client.request("/api/song/lyric/v1", [
            "id": id, "cp": false, "tv": 0, "lv": 0, "rv": 0, "kv": 0, "yv": 0, "ytv": 0, "yrv": 0])
        var older: Json?
        if text(newer, "lrc").isEmpty || text(newer, "tlyric").isEmpty {
            older = try? await client.request("/api/song/lyric", ["id": id, "tv": -1, "lv": -1, "rv": -1, "kv": -1, "_nmclfl": 1])
        }
        func merged(_ key: String) -> String { let t = text(newer, key); return t.isEmpty ? text(older, key) : t }
        let word = merged("ytlrc")
        return LyricSource(yrc: merged("yrc"), lrc: merged("lrc"), translation: word.isEmpty ? merged("tlyric") : word)
    }

    /// NetEase's own chorus start (ms), or nil.
    func chorusStartMs(_ id: String) async -> Int? {
        let body = try? await client.plainPost("https://music.163.com/api/song/chorus", ["ids": "[\(id)]"])
        let start = body?.list("chorus").first?.int("startTime", -1) ?? -1
        return start > 0 ? start : nil
    }

    static func song(_ o: Json) -> Song {
        let artists = o["ar"] is [Any] ? o.list("ar") : o.list("artists")
        let album = o["al"] is Json ? o.obj("al") : o.obj("album")
        let p = o["privilege"] as? Json
        return Song(id: o.str("id"), title: o.str("name"), artist: artists.map { $0.str("name") }.joined(separator: " / "),
                    album: album.str("name"), artworkUrl: Art.https(album.str("picUrl")),
                    durationMs: o.present("dt") ? o.int("dt") : o.int("duration"),
                    playable: p.map { $0.int("st") >= 0 && $0.int("pl") > 0 })
    }
}
