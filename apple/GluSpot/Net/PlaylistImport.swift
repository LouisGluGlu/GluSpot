import Foundation

/// A song as its source names it. `ids`: what it already is on a platform GluSpot plays from.
struct ImportedTrack: Equatable, Sendable {
    var title: String, artist: String, album = "", durationMs = 0, art = ""
    var ids: [String: String] = [:]
    /// From plain text: which half is the artist isn't known.
    var unsure = false
}

/// A playlist read from a share link, a file or text. `total`: how many its source says it has.
struct ImportedList: Sendable {
    var name: String, platform: String, tracks: [ImportedTrack]
    var total: Int
    var url = ""
    init(name: String, platform: String, tracks: [ImportedTrack], total: Int? = nil, url: String = "") {
        self.name = name; self.platform = platform; self.tracks = tracks; self.total = total ?? tracks.count; self.url = url
    }
}

/// Reads playlists of other services from the page anyone with the share link can open, or from a file
/// (CSV, M3U, TXT) — no account of that service and no audio, only what the songs are called (Android
/// PlaylistImport.kt).
enum PlaylistImport {
    private static let agent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    struct Failed: LocalizedError { var errorDescription: String? }

    private static func open(_ url: String, referer: String? = nil) async throws -> (url: String, body: String) {
        guard let u = URL(string: url) else { throw Failed(errorDescription: "链接无效") }
        var r = URLRequest(url: u, timeoutInterval: 20)
        r.setValue(agent, forHTTPHeaderField: "User-Agent")
        r.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        if let referer { r.setValue(referer, forHTTPHeaderField: "Referer") }
        let (d, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if !(200..<300).contains(code) { throw Failed(errorDescription: "网页打不开（\(code)）") }
        return (resp.url?.absoluteString ?? url, String(decoding: d, as: UTF8.self))
    }

    private static func json(_ s: String) -> Json { JsonText.object(Data(s.utf8)) ?? [:] }

    /// Reads one share link.
    static func link(_ url: String) async throws -> ImportedList {
        guard let first = platform(url) else { throw Failed(errorDescription: "不认识这个链接") }
        let real = isShort(url) ? try await open(url).url : url
        let list: ImportedList
        switch platform(real) ?? first {
        case "汽水音乐": list = try await soda(real)
        case "网易云音乐": list = try await netease(real)
        case "QQ 音乐": list = try await qq(real)
        case "酷狗音乐": list = try await kugou(real)
        case "酷我音乐": list = try await kuwo(real)
        case "Apple Music": list = try await apple(real)
        default: list = try await spotify(real)
        }
        if list.tracks.isEmpty { throw Failed(errorDescription: "没有读到歌曲：歌单可能是私密的、空的，或链接已失效") }
        var out = list
        out.url = url
        return out
    }

    private static func id(_ url: String, _ patterns: String...) throws -> String {
        let s = url.removingPercentEncoding ?? url
        for p in patterns { if let m = Rx(p).all(s).first, m.groups.count > 1 { return m.groups[1] } }
        throw Failed(errorDescription: "链接里没有歌单编号，请复制歌单的分享链接（不是单曲或歌手的）")
    }

    // 汽水音乐: the share page lists the first songs, the page's own list call the rest.
    private static func soda(_ url: String) async throws -> ImportedList {
        let pid = try id(url, #"[?&]playlist_id=(\d+)"#)
        func art(_ o: Json) -> String {
            let u = o.obj("url_cover"), host = (u["urls"] as? [Any])?.first as? String ?? "", uri = u.str("uri")
            return host.isEmpty || uri.isEmpty ? "" : "\(host)\(uri)~\(u.str("template_prefix"))-crop-center:400:400.jpg"
        }
        func track(_ m: Json) -> ImportedTrack? {
            let e = m.obj("entity"), t = e.obj("track_wrapper")["track"] is Json ? e.obj("track_wrapper").obj("track") : e.obj("track")
            if t.str("name").isEmpty { return nil }
            return ImportedTrack(title: t.str("name"), artist: t.list("artists").map { $0.str("name") }.joined(separator: " / "), album: t.obj("album").str("name"),
                                 durationMs: t.int("duration"), art: art(t.obj("album")))
        }
        let body = try await open("https://music.douyin.com/qishui/share/playlist?playlist_id=\(pid)").body
        guard let mark = body.range(of: "_ROUTER_DATA"), let start = body[mark.upperBound...].firstIndex(of: "{") else { throw Failed(errorDescription: "汽水的分享页没有返回歌单") }
        let page = firstObject(String(body[start...])).obj("loaderData").obj("playlist_page")
        let info = page.obj("playlistInfo"), total = info.int("count_tracks"), shown = page.list("medias")
        var keys: [String] = [], out: [String: ImportedTrack] = [:]
        for m in shown { if let t = track(m), out[m.str("id")] == nil { keys.append(m.str("id")); out[m.str("id")] = t } }
        if shown.count < total {
            var cursor = "0"
            for _ in 0..<40 {
                guard let d = try? json(await open("https://beta-luna.douyin.com/luna/playlist/detail?playlist_id=\(pid)&cursor=\(cursor)&count=100").body) else { break }
                for m in d.list("media_resources") { if let t = track(m), out[m.str("id")] == nil { keys.append(m.str("id")); out[m.str("id")] = t } }
                let next = d.str("next_cursor")
                if !(d["has_more"] as? Bool ?? false) || next.isEmpty || next == cursor { break }
                cursor = next
            }
        }
        return ImportedList(name: info.str("title").isEmpty ? "汽水歌单" : info.str("title"), platform: "汽水音乐", tracks: keys.compactMap { out[$0] }, total: max(total, keys.count))
    }

    /// The first whole JSON object at the start of `s` (the page goes on after it).
    static func firstObject(_ s: String) -> Json {
        var depth = 0, quoted = false, escaped = false
        for (i, c) in s.unicodeScalars.enumerated() {
            if quoted { if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { quoted = false }; continue }
            if c == "\"" { quoted = true } else if c == "{" { depth += 1 } else if c == "}" {
                depth -= 1
                if depth == 0 { return json(String(String.UnicodeScalarView(s.unicodeScalars.prefix(i + 1)))) }
            }
        }
        return [:]
    }

    private static func netease(_ url: String) async throws -> ImportedList {
        let pid = try id(url, #"playlist[^\d]*?[?&/]id=(\d+)"#, #"playlist/(\d+)"#, #"[?&]id=(\d+)"#)
        let p = json(try await open("https://music.163.com/api/v6/playlist/detail?id=\(pid)&n=100000", referer: "https://music.163.com/").body).obj("playlist")
        if p.isEmpty { throw Failed(errorDescription: "这个网易云歌单读不到，可能是私密的") }
        let ids = p.list("trackIds").map { $0.int("id") }
        var songs: [Json] = []
        for start in stride(from: 0, to: ids.count, by: 300) {
            let c = "[" + ids[start..<min(start + 300, ids.count)].map { "{\"id\":\($0)}" }.joined(separator: ",") + "]"
            songs += json(try await open("https://music.163.com/api/v3/song/detail?c=" + NcmClient.enc(c), referer: "https://music.163.com/").body).list("songs")
        }
        return ImportedList(name: p.str("name"), platform: "网易云音乐", tracks: songs.map { s in
            ImportedTrack(title: s.str("name"), artist: s.list("ar").map { $0.str("name") }.joined(separator: " / "), album: s.obj("al").str("name"), durationMs: s.int("dt"),
                          art: Art.https(s.obj("al").str("picUrl")), ids: ["netease": s.str("id")])
        }, total: ids.count)
    }

    private static func qq(_ url: String) async throws -> ImportedList {
        let pid = try id(url, #"playlist/(\d+)"#, #"playsquare/(\d+)"#, #"[?&](?:id|disstid|tid)=(\d+)"#)
        guard let c = json(try await open("https://c.y.qq.com/qzone/fcg-bin/fcg_ucc_getcdinfo_byids_cp.fcg?type=1&json=1&utf8=1&onlysong=0&format=json&disstid=\(pid)",
                                          referer: "https://y.qq.com/").body).list("cdlist").first else { throw Failed(errorDescription: "这个 QQ 音乐歌单读不到，可能是私密的") }
        return ImportedList(name: c.str("dissname"), platform: "QQ 音乐", tracks: c.list("songlist").map { s in
            let mid = s.str("songmid"), media = s.str("strMediaMid"), album = s.str("albummid")
            return ImportedTrack(title: s.str("songname"), artist: s.list("singer").map { $0.str("name") }.joined(separator: " / "), album: s.str("albumname"),
                                 durationMs: s.int("interval") * 1000, art: album.isEmpty ? "" : "https://y.gtimg.cn/music/photo_new/T002R500x500M000\(album).jpg",
                                 ids: mid.isEmpty || media.isEmpty ? [:] : ["qq": "qq:\(mid):\(media):\(s.str("songid"))"])
        }, total: c.int("songnum"))
    }

    private static func kugou(_ url: String) async throws -> ImportedList {
        let pid = try id(url, #"special/single/(\d+)"#, #"plist/list/(\d+)"#, #"[?&]specialid=(\d+)"#)
        var out: [ImportedTrack] = [], total = 0
        for n in 1...20 {
            let d = json(try await open("http://mobilecdn.kugou.com/api/v3/special/song?specialid=\(pid)&page=\(n)&pagesize=100&version=9108&area_code=1&plat=0").body).obj("data")
            let page = d.list("info")
            total = d.int("total")
            for s in page {
                let f = s.str("filename"), parts = f.components(separatedBy: " - ")
                out.append(ImportedTrack(title: (parts.count > 1 ? parts.dropFirst().joined(separator: " - ") : f).trimmed,
                                         artist: (parts.count > 1 ? parts[0] : "").trimmed.replacingOccurrences(of: "、", with: " / "), durationMs: s.int("duration") * 1000))
            }
            if page.isEmpty || out.count >= total { break }
        }
        return ImportedList(name: "酷狗歌单", platform: "酷狗音乐", tracks: out, total: total)
    }

    private static func kuwo(_ url: String) async throws -> ImportedList {
        let pid = try id(url, #"playlist_detail/(\d+)"#, #"playlist/(\d+)"#, #"[?&](?:pid|id)=(\d+)"#)
        var out: [ImportedTrack] = [], name = "", total = 0
        for n in 1...20 {
            let d = json(try await open("https://m.kuwo.cn/newh5app/wapi/api/www/playlist/playListInfo?pid=\(pid)&pn=\(n)&rn=100").body).obj("data")
            if d.isEmpty { break }
            name = d.str("name"); total = d.int("total")
            let page = d.list("musicList")
            out += page.map { ImportedTrack(title: $0.str("name"), artist: $0.str("artist").replacingOccurrences(of: "&", with: " / "), album: $0.str("album"), durationMs: $0.int("duration") * 1000, art: $0.str("pic")) }
            if page.isEmpty || out.count >= total { break }
        }
        return ImportedList(name: name.isEmpty ? "酷我歌单" : name, platform: "酷我音乐", tracks: out, total: total)
    }

    private static func apple(_ url: String) async throws -> ImportedList {
        let body = try await open(url).body
        guard let m = Rx(#"id="serialized-server-data">(.*?)</script>"#, .dotMatchesLineSeparators).all(body).first, m.groups.count > 1 else {
            throw Failed(errorDescription: "Apple Music 的分享页没有返回歌单")
        }
        let any = try? JSONSerialization.jsonObject(with: Data(m.groups[1].utf8))
        let root = any as? [Any] ?? (any as? Json)?["data"] as? [Any] ?? []
        let sections = ((root.first as? Json)?.obj("data").list("sections")) ?? []
        let head = sections.first { $0.str("itemKind") == "containerDetailHeaderLockup" }?.list("items").first ?? [:]
        let tracks = sections.filter { $0.str("itemKind") == "trackLockup" }.flatMap { $0.list("items") }.map { i -> ImportedTrack in
            let art = i.obj("artwork"), u = (art["dictionary"] is Json ? art.obj("dictionary") : art).str("url")
            return ImportedTrack(title: Hans.of(i.str("title")), artist: Hans.of(i.str("artistName")), album: Hans.of(i.list("tertiaryLinks").first?.str("title") ?? ""),
                                 durationMs: i.int("duration"),
                                 art: u.replacingOccurrences(of: "{w}", with: "400").replacingOccurrences(of: "{h}", with: "400").replacingOccurrences(of: "{f}", with: "jpg").replacingOccurrences(of: "{c}", with: "bb"))
        }
        return ImportedList(name: head.str("title").isEmpty ? "Apple Music 歌单" : head.str("title"), platform: "Apple Music", tracks: tracks, total: max(head.int("trackCount"), tracks.count))
    }

    private static func spotify(_ url: String) async throws -> ImportedList {
        guard let m = Rx(#"(playlist|album)/([A-Za-z0-9]+)"#).all(url).first else { throw Failed(errorDescription: "链接里没有歌单编号") }
        let body = try await open("https://open.spotify.com/embed/\(m.groups[1])/\(m.groups[2])").body
        guard let j = Rx(#"id="__NEXT_DATA__"[^>]*>(.*?)</script>"#, .dotMatchesLineSeparators).all(body).first else { throw Failed(errorDescription: "Spotify 的分享页没有返回歌单，可能是私密的") }
        let e = json(j.groups[1]).obj("props").obj("pageProps").obj("state").obj("data").obj("entity")
        if e.isEmpty { throw Failed(errorDescription: "Spotify 的分享页没有返回歌单，可能是私密的") }
        return ImportedList(name: e.str("name"), platform: "Spotify", tracks: e.list("trackList").map {
            ImportedTrack(title: Hans.of($0.str("title")), artist: Hans.of($0.str("subtitle").replacingOccurrences(of: "\u{00a0}", with: " ").replacingOccurrences(of: ", ", with: " / ")),
                          durationMs: $0.int("duration"))
        })
    }

    private static let hosts: [(String, [String])] = [
        ("汽水音乐", ["qishui.douyin.com", "music.douyin.com"]), ("网易云音乐", ["music.163.com", "163cn.tv"]), ("QQ 音乐", ["y.qq.com"]), ("酷狗音乐", ["kugou.com"]),
        ("酷我音乐", ["kuwo.cn"]), ("Apple Music", ["music.apple.com"]), ("Spotify", ["open.spotify.com", "spotify.link"]),
    ]

    static func platform(_ url: String) -> String? {
        guard let host = URLComponents(string: url)?.host?.lowercased(), url.hasPrefix("http") else { return nil }
        return hosts.first { $0.1.contains { host == $0 || host.hasSuffix("." + $0) } }?.0
    }

    private static func isShort(_ url: String) -> Bool {
        guard let c = URLComponents(string: url), let h = c.host else { return false }
        return ["qishui.douyin.com", "163cn.tv", "spotify.link", "t.kuwo.cn"].contains(h) || Rx(#"^c\d*\.y\.qq\.com$"#).matches(h) || Rx(#"^t\d*\.kugou\.com$"#).matches(h)
            || (h == "m.kugou.com" && !c.percentEncodedPath.contains("playlist") && !c.percentEncodedPath.contains("plist"))
    }

    /// The links of known services in pasted text (share sentences and all).
    static func links(_ text: String) -> [String] {
        var seen: Set<String> = []
        return Rx(#"https?://[A-Za-z0-9._~:/?#@!$&'*+,;=%\-]+"#).all(text).map { m -> String in
            var s = m.groups[0]
            while let c = s.last, ",.;!?'".contains(c) { s.removeLast() }
            return s
        }.filter { platform($0) != nil && seen.insert($0).inserted }
    }

    // MARK: files and text

    private static func csvRows(_ text: String) -> [[String]] {
        let head = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let sep = [",", ";", "\t"].map(Character.init).max { a, b in head.filter { $0 == a }.count < head.filter { $0 == b }.count } ?? ","
        var rows: [[String]] = [], row: [String] = [], cell = "", quoted = false
        let chars = Array(text.unicodeScalars).map(Character.init)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if quoted, c == "\"", i + 1 < chars.count, chars[i + 1] == "\"" { cell.append("\""); i += 1 }
            else if c == "\"", quoted || cell.isEmpty { quoted.toggle() }
            else if !quoted, c == sep { row.append(cell); cell = "" }
            else if !quoted, c == "\n" || c == "\r" { if !cell.isEmpty || !row.isEmpty { row.append(cell); rows.append(row); row = [] }; cell = "" }
            else { cell.append(c) }
            i += 1
        }
        if !cell.isEmpty || !row.isEmpty { row.append(cell); rows.append(row) }
        return rows
    }

    /// A CSV (Soundiiz, TuneMyMusic, Exportify…), M3U or plain list; a CSV naming several playlists gives each.
    static func file(_ name: String, _ raw: String) -> [ImportedList] {
        let text = raw.hasPrefix("\u{FEFF}") ? String(raw.dropFirst()) : raw
        let base = { let b = (name as NSString).deletingPathExtension; return b.trimmed.isEmpty ? "导入的歌单" : b }()
        let lower = name.lowercased()
        if text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#EXTM3U") || lower.hasSuffix(".m3u") || lower.hasSuffix(".m3u8") {
            let tracks = text.components(separatedBy: .newlines).filter { $0.hasPrefix("#EXTINF:") }.map { l -> ImportedTrack in
                let info = l.components(separatedBy: ",").dropFirst().joined(separator: ",").trimmed
                let head = l.dropFirst(8).components(separatedBy: ",")[0].trimmed.components(separatedBy: " ")[0]
                let ms = max(0, Int((Double(head) ?? 0) * 1000))
                if let r = info.range(of: " - ") { return ImportedTrack(title: String(info[r.upperBound...]).trimmed, artist: String(info[..<r.lowerBound]).trimmed, durationMs: ms) }
                return ImportedTrack(title: info, artist: "", durationMs: ms)
            }.filter { !$0.title.isEmpty }
            return [ImportedList(name: base, platform: "文件", tracks: tracks)]
        }
        let rows = csvRows(text)
        let head = rows.first?.map { $0.trimmed.lowercased() } ?? []
        func col(_ names: String...) -> Int { names.lazy.compactMap { n in head.firstIndex(of: n) }.first ?? -1 }
        let t = col("track name", "title", "track", "song", "song name", "name", "歌名", "歌曲", "歌曲名", "标题")
        let a = col("artist name(s)", "artist name", "artist", "artists", "歌手", "艺术家", "演唱者")
        if t < 0 || head.count < 2 { return [self.text(text, name: base)] }
        let al = col("album name", "album", "专辑"), d = col("duration (ms)", "track duration (ms)", "duration_ms", "duration", "时长"), pl = col("playlist name", "playlist", "歌单")
        func at(_ r: [String], _ i: Int) -> String { i >= 0 && i < r.count ? r[i].trimmed : "" }
        func ms(_ s: String) -> Int {
            if s.contains(":") { return s.split(separator: ":").reduce(0) { $0 * 60 + (Int(String($1).trimmed) ?? 0) } * 1000 }
            let v = Double(s.trimmed) ?? 0
            return Int((1...10_000).contains(v) ? v * 1000 : v)
        }
        let artistSep = Rx(#"\s*[;,]\s*"#)
        var order: [String] = [], groups: [String: [ImportedTrack]] = [:]
        for r in rows.dropFirst() {
            let title = at(r, t)
            if title.isEmpty { continue }
            let p = at(r, pl)
            if groups[p] == nil { order.append(p) }
            groups[p, default: []].append(ImportedTrack(title: title, artist: artistSep.replace(at(r, a), " / "), album: at(r, al), durationMs: d >= 0 && d < r.count ? ms(r[d]) : 0))
        }
        return order.map { ImportedList(name: $0.isEmpty ? base : $0, platform: "文件", tracks: groups[$0] ?? []) }
    }

    /// One song per line: "歌名 - 歌手" (either way round; numbers in front are dropped).
    static func text(_ text: String, name: String = "导入的歌单") -> ImportedList {
        let number = Rx(#"^\d{1,4}[.、)）\s]+(?=\S)"#), split = Rx(#"\s+[-–—]\s+|\t|——"#)
        let tracks = text.components(separatedBy: .newlines).map(\.trimmed).filter { !$0.isEmpty && !$0.contains("://") }.compactMap { line -> ImportedTrack? in
            let l = number.replace(line, "")
            if let m = split.all(l).first, let r = Range(m.range, in: l) {
                let a = String(l[..<r.lowerBound]).trimmed, b = String(l[r.upperBound...]).trimmed
                if !a.isEmpty, !b.isEmpty { return ImportedTrack(title: a, artist: b, unsure: true) }
            }
            return l.isEmpty ? nil : ImportedTrack(title: l, artist: "")
        }
        return ImportedList(name: name, platform: "文本", tracks: tracks)
    }
}
