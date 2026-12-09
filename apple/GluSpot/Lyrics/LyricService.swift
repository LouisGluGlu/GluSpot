import Foundation

enum LyricOrigin: String, CaseIterable, Identifiable, Sendable {
    case netease, qq, lrclib, amll
    var id: String { rawValue }
    var label: String { ["netease": "网易云", "qq": "QQ 音乐", "lrclib": "LRCLIB", "amll": "AMLL"][rawValue] ?? "" }
}

/// Lyrics and covers from more than one place (Android Sources.kt), with the user's choice per song.
struct LyricService: Sendable {
    let api: NeteaseApi

    // MARK: remembered choices
    static func lyricChoice(_ id: String) -> LyricOrigin? { UserDefaults.standard.string(forKey: "lyric_" + id).flatMap(LyricOrigin.init) }
    static func setLyricChoice(_ id: String, _ o: LyricOrigin?) { UserDefaults.standard.set(o?.rawValue, forKey: "lyric_" + id) }
    static func coverChoice(_ id: String) -> String? { UserDefaults.standard.string(forKey: "cover_" + id) }
    static func setCoverChoice(_ id: String, _ url: String?) { UserDefaults.standard.set(url, forKey: "cover_" + id) }

    static func isNetease(_ id: String) -> Bool { !id.isEmpty && id.allSatisfy(\.isNumber) }

    /// The user's choice, or word timing wherever it is, then the first source's lines.
    func load(_ song: Song) async -> (lyrics: Lyrics, origin: LyricOrigin?) {
        if let o = Self.lyricChoice(song.id) { return (await lyrics(o, song) ?? .empty, o) }
        // A QQ song's own QRC first; otherwise NetEase, AMLL (by NetEase's id), QQ, LRCLIB.
        let order: [LyricOrigin] = QqSong.isQq(song.id) ? [.qq, .lrclib] : Self.isNetease(song.id) ? [.netease, .amll, .qq, .lrclib] : [.qq, .lrclib]
        var lines: (lyrics: Lyrics, origin: LyricOrigin?) = (.empty, nil)
        for o in order {
            if Task.isCancelled { break }
            // LRCLIB has lines only: no use once there are some.
            if o == .lrclib, !lines.lyrics.lines.isEmpty { continue }
            guard let l = await lyrics(o, song) else { continue }
            if l.wordTimed { return (l, o) }
            if lines.lyrics.lines.isEmpty { lines = (l, o) }
        }
        return lines
    }

    /// One source's lyrics, or nil when it has none for this song.
    func lyrics(_ o: LyricOrigin, _ song: Song) async -> Lyrics? {
        let raw: LyricSource?
        switch o {
        case .netease: raw = Self.isNetease(song.id) ? try? await api.lyrics(song.id) : nil
        case .qq: raw = await qq(song)
        case .lrclib: raw = await lrclib(song)
        case .amll: raw = Self.isNetease(song.id) ? await amll(song) : nil
        }
        guard let raw else { return nil }
        let l = Lyrics.parse(raw)
        return l.lines.isEmpty ? nil : l
    }

    private func get(_ url: String, _ headers: [String: String] = [:]) async -> Data? {
        await MoreSearch.get(url, ["User-Agent": "GluSpot-iOS (lyrics and artwork lookup)"].merging(headers) { $1 })
    }

    /// Accepted only when the database echoes the same NetEase id.
    private func amll(_ song: Song) async -> LyricSource? {
        guard let d = await get("https://api.amll.dev/v1/lyrics/get?ncmMusicId=\(song.id)"), let o = JsonText.object(d),
              o.int("status") == 200 else { return nil }
        let data = o.obj("data")
        let ids = (data["ncmMusicIds"] as? [Any] ?? []).map { "\($0)" }
        guard data.str("format") == "ttml", ids.contains(song.id) else { return nil }
        return LyricSource(ttml: data.str("lyrics"))
    }

    // MARK: QQ

    private func qqHit(_ song: Song) async -> (mid: String, id: String, albumMid: String)? {
        if let own = QqSong.mids(song.id) { return (own.mid, QqSong.number(song.id), "") }
        let q = [song.title, song.artist].filter { !$0.isEmpty }.joined(separator: " ")
        guard !q.isEmpty, let d = await get("https://c.y.qq.com/soso/fcgi-bin/client_search_cp?p=1&n=8&w=\(NcmClient.enc(q))&format=json",
                                            ["Referer": "https://y.qq.com/portal/search.html", "Origin": "https://y.qq.com"]),
              let o = JsonText.object(d) else { return nil }
        func fit(_ c: Json) -> Int {
            Self.score(song, c.str("songname"), c.list("singer").map { $0.str("name") }.joined(separator: " "), c.int("interval") * 1000)
        }
        var best: Json?, top = 1
        for c in o.obj("data").obj("song").list("list") where fit(c) > top { best = c; top = fit(c) }
        return best.map { ($0.str("songmid"), $0.str("songid"), $0.str("albummid")) }
    }

    private static func decoded(_ value: String) -> String {
        let v = value.trimmed
        if v.isEmpty || v.contains("[") || v.contains("\n") { return v }
        return Data(base64Encoded: v).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    private func qq(_ song: Song) async -> LyricSource? {
        guard let hit = await qqHit(song) else { return nil }
        let d = await get("https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg?songmid=\(hit.mid)&format=json&nobase64=1&platform=yqq.json&needNewCode=0",
                          ["Referer": "https://y.qq.com/portal/player.html", "Origin": "https://y.qq.com"])
        let o = d.flatMap(JsonText.object) ?? [:]
        var out = LyricSource(lrc: Self.decoded(o.str("lyric")), translation: Self.decoded(o.str("trans")))
        if let number = Int(hit.id) {
            func b64(_ s: String) -> String { Data(s.utf8).base64EncodedString() }
            let param: Json = ["songID": number, "crypt": 1, "qrc": 1, "qrc_t": 0, "lrc_t": 0, "trans": 1, "trans_t": 0, "roma": 1, "roma_t": 0,
                               "ct": 19, "cv": 2111, "type": 0, "interval": song.durationMs / 1000,
                               "songName": b64(song.title), "singerName": b64(song.artist), "albumName": b64(song.album)]
            let body: Json = ["comm": ["ct": 11, "cv": "1003006", "v": "1003006", "tmeAppID": "qqmusiclight", "uid": "0"] as Json,
                              "request": ["module": "music.musichallSong.PlayLyricInfo", "method": "GetPlayLyricInfo", "param": param] as Json]
            var r = URLRequest(url: URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg")!, timeoutInterval: 8)
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = Data(JsonText.encode(body).utf8)
            if let (data, _) = try? await URLSession.shared.data(for: r), let a = JsonText.object(data)?.obj("request").obj("data") {
                out.qrc = (try? Qrc.decrypt(a.str("lyric"))) ?? ""
                if !a.str("trans").isEmpty, let t = try? Qrc.decrypt(a.str("trans")) { out.translation = t }
            }
        }
        return out.lrc.trimmed.isEmpty && out.qrc.trimmed.isEmpty ? nil : out
    }

    // MARK: LRCLIB

    private func lrclib(_ song: Song) async -> LyricSource? {
        let headers = ["Referer": "https://lrclib.net/", "Origin": "https://lrclib.net"]
        func fit(_ o: Json) -> Int { Self.score(song, o.str("trackName"), o.str("artistName"), Int(o.double("duration") * 1000)) }
        var url = "https://lrclib.net/api/get?track_name=\(NcmClient.enc(song.title))&artist_name=\(NcmClient.enc(song.artist))"
        if !song.album.isEmpty { url += "&album_name=" + NcmClient.enc(song.album) }
        if song.durationMs > 0 { url += "&duration=\(song.durationMs / 1000)" }
        var hit = await get(url, headers).flatMap(JsonText.object).flatMap { fit($0) >= 2 ? $0 : nil }
        if hit == nil, let d = await get("https://lrclib.net/api/search?q=" + NcmClient.enc(song.title + " " + song.artist), headers),
           let list = (try? JSONSerialization.jsonObject(with: d)) as? [Any] {
            var top = 1
            for case let o as Json in list where fit(o) > top { hit = o; top = fit(o) }
        }
        let synced = hit?.str("syncedLyrics") ?? ""
        return synced.trimmed.isEmpty ? nil : LyricSource(lrc: synced)
    }

    // MARK: matching

    private static let aside = Rx(#"[(\[（【].*?[)\]）】]"#), other = Rx(#"[^\p{L}\p{N}]"#)
    private static func norm(_ s: String) -> String { other.replace(aside.replace(s.precomposedStringWithCompatibilityMapping.lowercased(), ""), "") }

    /// 0...4: title (2, or 1 when one holds the other), artist, and length within 3 s or 2 %.
    static func score(_ song: Song, _ title: String, _ artist: String, _ ms: Int) -> Int {
        let t1 = norm(song.title), t2 = norm(title), a1 = norm(song.artist), a2 = norm(artist)
        var s = 0
        if !t1.isEmpty, t1 == t2 { s += 2 } else if !t1.isEmpty, !t2.isEmpty, t1.contains(t2) || t2.contains(t1) { s += 1 }
        if !a1.isEmpty, !a2.isEmpty, a1.contains(a2) || a2.contains(a1) { s += 1 }
        if song.durationMs > 0, ms > 0, abs(song.durationMs - ms) <= max(3000, song.durationMs / 50) { s += 1 }
        return s
    }

    static func sameArtist(_ a: String, _ b: String) -> Bool {
        if a.trimmed.isEmpty || b.trimmed.isEmpty { return true }
        func names(_ s: String) -> [String] { Hans.of(s).split(whereSeparator: { "/,，、&;".contains($0) }).map { norm(String($0)) }.filter { !$0.isEmpty } }
        let y = names(b)
        return names(a).contains { p in y.contains { p == $0 || p.contains($0) || $0.contains(p) } }
    }

    /// The same song on NetEase, when it has a confident match (title, artist, length).
    func neteaseTwin(_ song: Song) async -> String? {
        let hits = (try? await api.search([song.title, song.artist].filter { !$0.isEmpty }.joined(separator: " "))) ?? []
        var best: String?, top = 2
        // Stricter than sameArtist: a fan account (田馥甄的小迷妹) or another version (稻香(治愈版)) is not it.
        for h in hits.prefix(10) where TrackMatch.sameSinger(song.artist, h.artist) && TrackMatch.sameVersion(song.title, h.title) {
            let s = Self.score(song, h.title, h.artist, h.durationMs)
            if s > top { best = h.id; top = s }
        }
        return best
    }

    // MARK: covers

    /// Cover candidates by source; the first is the song's own.
    func covers(_ song: Song, own: String) async -> [(label: String, url: String)] {
        async let hit = qqHit(song)
        async let brainz = musicBrainz(song)
        var out = own.isEmpty ? [] : [(label: QqSong.isQq(song.id) ? "QQ 音乐" : "原封面", url: own)]
        if let m = await hit?.albumMid, !m.isEmpty { out.append((label: "QQ 音乐", url: "https://y.gtimg.cn/music/photo_new/T002R800x800M000\(m).jpg")) }
        if let u = await brainz { out.append((label: "MusicBrainz", url: u)) }
        return out
    }

    private func musicBrainz(_ song: Song) async -> String? {
        let q = NcmClient.enc("recording:\"\(song.title)\" AND artist:\"\(song.artist)\"")
        guard let d = await get("https://musicbrainz.org/ws/2/recording/?query=\(q)&fmt=json&limit=5"), let o = JsonText.object(d) else { return nil }
        for r in o.list("recordings") {
            let credit = r.list("artist-credit").map { $0.str("name") }.joined(separator: " ")
            if Self.score(song, r.str("title"), credit, r.int("length")) < 2 { continue }
            for release in r.list("releases") {
                let group = release.obj("release-group").str("id")
                if !group.isEmpty { return "https://coverartarchive.org/release-group/\(group)/front-1200" }
            }
        }
        return nil
    }
}

/// Where a song's sound comes from (Android PlaybackService): its own platform, else the same song on one
/// the user is signed in to, else (when 补全音源 is on) the best-matching Bilibili upload.
struct Streams: Sendable {
    let api: NeteaseApi
    let qq: QqMusic
    let bili: Bilibili

    func stream(_ song: Song, level: String) async throws -> AudioStream {
        if Dj.isVoice(song.id) {
            guard let u = Dj.url(song.id) else { throw NcmError(code: "dj", message: "这段语音已经过期") }
            return AudioStream(url: u, level: "standard", bitrate: 0, type: "mp3", trial: false)
        }
        // Imported with a Bilibili upload as its source: that upload, whatever 补全音源 is set to.
        if song.id.hasPrefix("kg:bv") {
            let a = try await bili.audio(String(song.id.dropFirst(5)), title: song.title, durationMs: song.durationMs)
            guard let url = URL(string: a.stream.url) else { throw NcmError(code: "bili", message: "B 站音源无法播放") }
            return AudioStream(url: url, level: "bili", bitrate: a.stream.bandwidth, type: a.stream.label, trial: false, headers: Bilibili.streamHeaders)
        }
        var own: AudioStream?, refused: Error?
        do { own = try await platform(song, level) } catch { refused = error }
        if let own, !own.trial { return own }
        try Task.checkCancellation()
        if UserDefaults.standard.bool(forKey: "biliFallback"), !song.title.isEmpty, let a = try? await bili.match(song), let url = URL(string: a.stream.url) {
            return AudioStream(url: url, level: "bili", bitrate: a.stream.bandwidth, type: a.stream.label, trial: false, headers: Bilibili.streamHeaders)
        }
        if let own { return own }
        throw refused ?? NcmError(code: "not_playable", message: "没有找到可播放的音源")
    }

    private func platform(_ song: Song, _ level: String) async throws -> AudioStream {
        let lyrics = LyricService(api: api)
        func onNetease() async -> AudioStream? {
            guard let twin = await lyrics.neteaseTwin(song), var s = try? await api.stream(twin, level: level) else { return nil }
            s.via = "网易云"
            return s
        }
        func onQq() async -> AudioStream? {
            guard await qq.loggedIn, let twin = await qq.twin(song), var s = try? await qq.stream(twin, level: level) else { return nil }
            s.via = "QQ 音乐"
            return s
        }
        if LyricService.isNetease(song.id) {
            var own: AudioStream?, refused: Error?
            do { own = try await api.stream(song.id, level: level) } catch { refused = error }
            if let own, !own.trial { return own }
            if let s = await onQq() { return s }
            if let own { return own }
            throw refused ?? CancellationError()
        }
        if QqSong.isQq(song.id) {
            var refused: Error = NcmError(code: "qq", message: "没有登录 QQ 音乐")
            if await qq.loggedIn { do { return try await qq.stream(song.id, level: level) } catch { refused = error } }
            if let s = await onNetease() { return s }
            throw refused
        }
        let n = await onNetease()
        if let n, !n.trial { return n }
        if let s = await onQq() { return s }
        if let n { return n }
        throw NcmError(code: "not_playable", message: "网易云和 QQ 音乐都没有找到这首歌")
    }
}
