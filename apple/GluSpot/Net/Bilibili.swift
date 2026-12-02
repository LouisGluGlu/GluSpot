import Foundation

struct BiliAccount: Equatable, Sendable { var name: String, face: String, vip: Bool }

/// One audio track a video offers: Hi-Res FLAC, Dolby, or AAC.
struct BiliStream: Equatable, Identifiable, Sendable {
    var id: Int, label: String, codec: String, bandwidth: Int, url: String
    /// Lossless, then Dolby, then bitrate.
    var rank: Int {
        let c = codec.lowercased()
        return (c.contains("flac") ? 3_000_000 : c.contains("ec-3") || c.contains("ac-3") ? 2_000_000 : 0) + bandwidth
    }
}

/// The upload a song plays from, and its tracks.
struct BiliAudio: Equatable, Sendable { var bvid: String, stream: BiliStream, streams: [BiliStream] }

/// Bilibili's web API, as a guest or signed in (Android Bilibili.kt). Used only where a song has no better source.
actor Bilibili {
    static let agent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    /// What the audio servers want with every request.
    static let streamHeaders = ["User-Agent": agent, "Referer": "https://www.bilibili.com/"]
    private static let order = [46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, 27, 43, 5, 49, 33, 9, 42, 19, 29, 28,
        14, 39, 12, 38, 41, 13, 37, 48, 7, 16, 24, 55, 40, 61, 26, 17, 0, 1, 60, 51, 30, 4, 22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36, 20, 34, 44, 52]

    private let session: URLSession
    private var guest: [String: String] = [:]
    private var login: [String: String]
    private var mixinKey = "", mixinAt = Date.distantPast

    init() {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.httpCookieStorage = nil
        c.timeoutIntervalForRequest = 15
        session = URLSession(configuration: c)
        login = SecureStore.read("bilibili").flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }

    var loggedIn: Bool { !(login["SESSDATA"] ?? "").isEmpty }
    func logout() { login = [:]; mixinKey = ""; SecureStore.delete("bilibili") }

    private func error(_ m: String) -> NcmError { NcmError(code: "bili", message: m) }

    private static func cookies(_ r: URLResponse) -> [String: String] {
        guard let h = r as? HTTPURLResponse, let u = h.url, let f = h.allHeaderFields as? [String: String] else { return [:] }
        return Dictionary(HTTPCookie.cookies(withResponseHeaderFields: f, for: u).map { ($0.name, $0.value) }, uniquingKeysWith: { $1 })
    }

    static func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.~*")) ?? ""
    }
    static func mixin(_ raw: String) -> String {
        let c = Array(raw)
        return String(order.filter { $0 < c.count }.map { c[$0] }.prefix(32))
    }
    private static let tags = Rx("<[^>]+>")
    static func clean(_ s: String) -> String {
        [("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">")].reduce(tags.replace(s, "")) { $0.replacingOccurrences(of: $1.0, with: $1.1) }.trimmed
    }
    static func clockMs(_ s: String) -> Int { s.split(separator: ":").compactMap { Int(String($0).trimmed) }.reduce(0) { $0 * 60 + $1 } * 1000 }

    private func get(_ url: String, _ params: [String: String] = [:], ok: Set<Int> = [0]) async throws -> Json {
        let q = params.sorted { $0.key < $1.key }.map { Self.enc($0.key) + "=" + Self.enc($0.value) }.joined(separator: "&")
        guard let u = URL(string: q.isEmpty ? url : url + "?" + q) else { throw error("地址无效") }
        let site = url.contains("/search/") ? "https://search.bilibili.com/" : "https://www.bilibili.com/"
        var r = URLRequest(url: u)
        r.setValue(Self.agent, forHTTPHeaderField: "User-Agent")
        r.setValue(site, forHTTPHeaderField: "Referer")
        r.setValue(String(site.dropLast()), forHTTPHeaderField: "Origin")
        let all = guest.merging(login) { $1 }
        if !all.isEmpty { r.setValue(all.map { "\($0.key)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie") }
        let (d, resp) = try await session.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200, let o = JsonText.object(d) else { throw error("B 站请求失败") }
        if !ok.contains(o.int("code")) { throw error("B 站请求失败（\(o.int("code"))）") }
        return o
    }

    private func ensure() async throws {
        if guest["buvid3"] != nil, !mixinKey.isEmpty, Date().timeIntervalSince(mixinAt) < 6 * 3600 { return }
        var home = URLRequest(url: URL(string: "https://www.bilibili.com/")!)
        home.setValue(Self.agent, forHTTPHeaderField: "User-Agent")
        if let (_, r) = try? await session.data(for: home) { guest.merge(Self.cookies(r)) { $1 } }
        if let spi = try? await get("https://api.bilibili.com/x/frontend/finger/spi").obj("data") {
            if !spi.str("b_3").isEmpty { guest["buvid3"] = spi.str("b_3") }
            if !spi.str("b_4").isEmpty { guest["buvid4"] = spi.str("b_4") }
        }
        // A guest gets -101 (not signed in) here, with the signing key all the same.
        let img = try await get("https://api.bilibili.com/x/web-interface/nav", ok: [0, -101]).obj("data").obj("wbi_img")
        func name(_ u: String) -> String { String((u.split(separator: "/").last ?? "").split(separator: ".").first ?? "") }
        mixinKey = Self.mixin(name(img.str("img_url")) + name(img.str("sub_url")))
        if mixinKey.count < 32 { throw error("B 站没有给签名密钥") }
        mixinAt = Date()
    }

    private func signed(_ params: [String: String]) -> [String: String] {
        var all = params
        all["wts"] = String(Int(Date().timeIntervalSince1970))
        all = all.mapValues { $0.filter { !"!'()*".contains($0) } }
        let q = all.sorted { $0.key < $1.key }.map { Self.enc($0.key) + "=" + Self.enc($0.value) }.joined(separator: "&")
        all["w_rid"] = NcmCrypto.md5Hex(q + mixinKey)
        return all
    }

    func search(_ keyword: String, length: Int = 0) async throws -> [BiliMatch.Video] {
        try await ensure()
        var p = ["search_type": "video", "keyword": keyword, "page": "1"]
        if length > 0 { p["duration"] = String(length) }
        let data = try await get("https://api.bilibili.com/x/web-interface/wbi/search/type", signed(p)).obj("data")
        if data["result"] == nil, data["v_voucher"] != nil {
            // Risk control: the next search starts afresh.
            guest = [:]
            mixinKey = ""
            throw error("B 站暂时拒绝了搜索")
        }
        return data.list("result").filter { !$0.str("bvid").isEmpty }.map {
            .init(bvid: $0.str("bvid"), title: Self.clean($0.str("title")), author: $0.str("author"), durationMs: Self.clockMs($0.str("duration")),
                  plays: $0.int("play"), category: $0.str("typename"))
        }
    }

    /// The best audio of the part of a video that is the song.
    func audio(_ bvid: String, title: String, durationMs: Int, prefer: Int = 0) async throws -> BiliAudio {
        try await ensure()
        let view = try await get("https://api.bilibili.com/x/web-interface/view", ["bvid": bvid]).obj("data")
        let pages = view.list("pages").map { BiliMatch.Part(cid: $0.int("cid"), name: $0.str("part"), durationMs: $0.int("duration") * 1000) }
        let part = pages.isEmpty ? nil : BiliMatch.part(pages, videoTitle: view.str("title"), title: title, durationMs: durationMs)
        guard let cid = part ?? (view.int("cid") > 0 && pages.count <= 1 ? view.int("cid") : nil) else { throw error("B 站视频里没有这首") }
        let dash = try await get("https://api.bilibili.com/x/player/wbi/playurl",
                                 signed(["bvid": bvid, "cid": String(cid), "fnval": "4048", "fnver": "0", "fourk": "1"])).obj("data").obj("dash")
        func track(_ o: Json, _ label: String?) -> BiliStream? {
            let url = o.str("baseUrl").isEmpty ? o.str("base_url") : o.str("baseUrl"), id = o.int("id")
            let named = [30280: "AAC 192K", 30232: "AAC 132K", 30216: "AAC 64K"][id] ?? "AAC \(o.int("bandwidth") / 1000)K"
            return url.isEmpty ? nil : BiliStream(id: id, label: label ?? named, codec: o.str("codecs"), bandwidth: o.int("bandwidth"), url: Art.https(url))
        }
        var streams = [track(dash.obj("flac").obj("audio"), "Hi-Res 无损")].compactMap { $0 }
        streams += dash.obj("dolby").list("audio").compactMap { track($0, "杜比全景声") }
        streams += dash.list("audio").compactMap { track($0, nil) }
        streams.sort { $0.rank > $1.rank }
        guard let pick = streams.first(where: { $0.id == prefer }) ?? streams.first else { throw error("B 站没有给音频") }
        return BiliAudio(bvid: bvid, stream: pick, streams: streams)
    }

    private var found: [String: (audio: BiliAudio, at: Date)] = [:]
    private var picked: [String: Int] = [:]

    func choice(_ songId: String) -> BiliAudio? { found[songId]?.audio }
    /// A track chosen in the player for a song.
    func pick(_ songId: String, _ track: Int) {
        picked[songId] = track
        if var f = found[songId], let s = f.audio.streams.first(where: { $0.id == track }) { f.audio.stream = s; found[songId] = f }
    }

    /// The confident upload for a song: up to three searches, the best three asked for audio, the best one kept.
    func match(_ song: Song) async throws -> BiliAudio {
        if let f = found[song.id], Date().timeIntervalSince(f.at) < 5400 { return f.audio }
        let s = BiliMatch.Song(title: song.title, artist: song.artist, durationMs: song.durationMs)
        let length = song.durationMs <= 0 ? 0 : song.durationMs < 600_000 ? 1 : song.durationMs < 1_800_000 ? 2 : song.durationMs < 3_600_000 ? 3 : 4
        var seen: [BiliMatch.Video] = [], ranked: [BiliMatch.Video] = [], last: Error?
        for q in BiliMatch.queries(s) {
            do {
                var hits = try await search(q, length: length)
                if hits.isEmpty, length > 0 { hits = try await search(q) }
                seen += hits
            } catch { last = error }
            ranked = BiliMatch.ranked(s, seen)
            if ranked.count >= 3 { break }
        }
        var best: BiliAudio?
        for v in ranked.prefix(3) {
            guard let a = try? await audio(v.bvid, title: song.title, durationMs: song.durationMs, prefer: picked[song.id] ?? 0) else { continue }
            if a.stream.rank > (best?.stream.rank ?? -1) { best = a }
        }
        guard let best else { throw last ?? error("B 站没有找到这首歌") }
        found[song.id] = (audio: best, at: Date())
        return best
    }

    // MARK: sign-in

    func qrStart() async throws -> (url: String, key: String) {
        let d = try await get("https://passport.bilibili.com/x/passport-login/web/qrcode/generate").obj("data")
        if d.str("url").isEmpty { throw error("B 站没有给二维码") }
        return (d.str("url"), d.str("qrcode_key"))
    }

    func qrPoll(_ key: String) async throws -> QrState {
        var r = URLRequest(url: URL(string: "https://passport.bilibili.com/x/passport-login/web/qrcode/poll?qrcode_key=" + Self.enc(key))!)
        for (k, v) in Self.streamHeaders { r.setValue(v, forHTTPHeaderField: k) }
        let (body, resp) = try await session.data(for: r)
        let d = JsonText.object(body)?.obj("data") ?? [:]
        guard d["code"] != nil else { return .waiting }
        switch d.int("code") {
        case 0:
            var got = Self.cookies(resp)
            // Older answers carry the cookies only in the returned address.
            let items = URLComponents(string: d.str("url"))?.queryItems ?? []
            for n in ["SESSDATA", "bili_jct", "DedeUserID", "DedeUserID__ckMd5", "sid"] where got[n] == nil {
                if let v = items.first(where: { $0.name == n })?.value { got[n] = v.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? v }
            }
            login = got
            mixinKey = ""
            if let data = try? JSONEncoder().encode(got) { SecureStore.write("bilibili", data) }
            return .confirmed
        case 86090: return .scanned
        case 86038: return .expired
        default: return .waiting
        }
    }

    func account() async -> BiliAccount? {
        guard loggedIn, let d = try? await get("https://api.bilibili.com/x/web-interface/nav", ok: [0, -101]).obj("data"), d.int("isLogin") == 1 else { return nil }
        return BiliAccount(name: d.str("uname"), face: Art.https(d.str("face")), vip: d.int("vipStatus") == 1)
    }
}
