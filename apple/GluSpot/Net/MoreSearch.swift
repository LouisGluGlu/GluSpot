import Foundation

/// QQ song ids and shapes ("qq:<songmid>:<media_mid>:<songid>"), and its search that needs no account.
enum QqSong {
    static func isQq(_ id: String) -> Bool { id.hasPrefix("qq:") }
    private static func parts(_ id: String) -> [String] { id.dropFirst(3).split(separator: ":", omittingEmptySubsequences: false).map(String.init) }

    static func mids(_ id: String) -> (mid: String, media: String)? {
        guard isQq(id), let mid = parts(id).first, !mid.isEmpty else { return nil }
        let media = parts(id).count > 1 ? parts(id)[1] : ""
        return (mid, media.isEmpty ? mid : media)
    }
    static func number(_ id: String) -> String { isQq(id) && parts(id).count > 2 ? parts(id)[2] : "" }

    /// A song from any of the shapes QQ returns.
    static func song(_ raw: Json) -> Song? {
        var o = raw
        if let s = raw["songInfo"] as? Json { o = s } else if let d = raw["data"] as? Json, d["mid"] != nil { o = d }
        func first(_ keys: String...) -> String { keys.lazy.map { o.str($0) }.first { !$0.isEmpty } ?? "" }
        let mid = first("mid", "songmid")
        if mid.isEmpty { return nil }
        let file = o.obj("file").str("media_mid"), media = file.isEmpty ? first("media_mid", "strMediaMid") : file
        let album = o.obj("album"), albumMid = album.str("mid").isEmpty ? o.str("albummid") : album.str("mid")
        let pay = o["pay"] is Json ? o.obj("pay").int("pay_play", -1) : -1
        return Song(id: "qq:\(mid):\(media):\(first("id", "songid"))", title: first("name", "songname", "title"),
                    artist: o.list("singer").map { $0.str("name") }.joined(separator: " / "),
                    album: album.str("name").isEmpty ? o.str("albumname") : album.str("name"),
                    artworkUrl: albumMid.isEmpty ? "" : "https://y.gtimg.cn/music/photo_new/T002R800x800M000\(albumMid).jpg",
                    durationMs: o.int("interval") * 1000, playable: pay == 0 ? true : pay == 1 ? false : nil)
    }
}

/// Searches that need no account: QQ 音乐's web search, Apple Music (iTunes Search, Hong Kong store) and
/// 酷狗 (Android MoreSearch.kt). Apple's and 酷狗's songs ("am:", "kg:") play from a platform that has them.
enum MoreSearch {
    static func isSearchOnly(_ id: String) -> Bool { id.hasPrefix("am:") || id.hasPrefix("kg:") }

    static func get(_ url: String, _ headers: [String: String] = [:]) async -> Data? {
        guard let u = URL(string: url) else { return nil }
        var r = URLRequest(url: u, timeoutInterval: 12)
        r.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) GluSpot", forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return d
    }

    static func qq(_ query: String) async -> [Song] {
        let d = await get("https://c.y.qq.com/soso/fcgi-bin/client_search_cp?p=1&n=30&new_json=1&format=json&cr=1&t=0&w=" + NcmClient.enc(query),
                          ["Referer": "https://y.qq.com/"])
        return d.flatMap(JsonText.object)?.obj("data").obj("song").list("list").compactMap(QqSong.song) ?? []
    }

    static func apple(_ query: String) async -> [Song] {
        let d = await get("https://itunes.apple.com/search?media=music&entity=song&country=hk&limit=25&term=" + NcmClient.enc(query))
        return (d.flatMap(JsonText.object)?.list("results") ?? []).filter { $0.int("trackId") > 0 }.map {
            Song(id: "am:" + $0.str("trackId"), title: Hans.of($0.str("trackName")), artist: Hans.of($0.str("artistName")), album: Hans.of($0.str("collectionName")),
                 artworkUrl: $0.str("artworkUrl100").replacingOccurrences(of: "100x100bb", with: "600x600bb"), durationMs: $0.int("trackTimeMillis"), playable: nil)
        }
    }

    static func kugou(_ query: String) async -> [Song] {
        let d = await get("http://mobilecdn.kugou.com/api/v3/search/song?page=1&pagesize=25&keyword=" + NcmClient.enc(query))
        return (d.flatMap(JsonText.object)?.obj("data").list("info") ?? []).filter { !$0.str("hash").isEmpty }.map {
            Song(id: "kg:" + $0.str("hash"), title: $0.str("songname"), artist: $0.str("singername").replacingOccurrences(of: "、", with: " / "),
                 album: $0.str("album_name"),
                 artworkUrl: Art.https($0.obj("trans_param").str("union_cover").replacingOccurrences(of: "{size}", with: "400")),
                 durationMs: $0.int("duration") * 1000, playable: nil)
        }
    }

    struct Row: Equatable, Sendable { var song: Song, platforms: [String] }
    static let order = ["netease", "qq", "apple", "kugou"]

    /// What makes two songs the same: title without versions, main artist, and the version it names (稻香 and
    /// 稻香(治愈版) are two rows).
    static func key(_ s: Song) -> String {
        SourceMatch.norm(SourceMatch.coreTitle(s.title)) + "|" + SourceMatch.norm(Hans.of(s.artist.split(whereSeparator: { "/,、&".contains($0) }).first.map(String.init) ?? ""))
            + "|" + tags(s.title).sorted().joined(separator: ",")
    }

    private static let edition = Rx(#"[(（\[【]([^)）\]】]*版)[)）\]】]"#)

    /// The version a title names: TrackMatch's version words and every bracketed "…版".
    static func tags(_ title: String) -> Set<String> {
        let t = Hans.of(title)
        return TrackMatch.versions(t).union(edition.all(t).map { SourceMatch.norm($0.groups[1]) })
    }

    /// A singer as written, for telling 周杰伦 from an upload signed "周杰伦.".
    private static func written(_ artist: String) -> String {
        Hans.of(artist).lowercased().split(separator: " ").joined(separator: " ")
    }

    /// Whose copy plays, among the copies whose singer is written as most platforms write it first: a signed-in
    /// platform's that says it will play it, then one that may, then any of them (it plays as the same song
    /// elsewhere); only then the other copies, the same way.
    static func pick(_ by: [String: Song], _ signedIn: Set<String>) -> Song? {
        var votes: [String: Int] = [:]
        for s in by.values { votes[written(s.artist), default: 0] += 1 }
        let most = votes.values.max() ?? 0
        for main in [true, false] {
            let all = order.compactMap { p in by[p].map { (p: p, s: $0) } }.filter { (votes[written($0.s.artist)] == most) == main }
            let mine = all.filter { signedIn.contains($0.p) }.map(\.s)
            if let s = mine.first(where: { $0.playable == true }) ?? mine.first(where: { $0.playable == nil }) ?? all.first?.s { return s }
        }
        return nil
    }

    /// One row per song, from every source's results. A row scores what each platform's place gives it, the way
    /// ArtistCharts.merge joins the singer charts: (N + 1 − rank) / N, so first place is worth 1 on any platform and
    /// a song near the top of several outranks one that tops only one. A song NetEase does not carry (周杰伦's
    /// 一路向北, first on QQ, Apple Music and 酷狗) then leads its covers that top NetEase. Equal scores keep the
    /// order the platforms were taken in turns. A version the query does not ask for (Live, 钢琴, 催泪版…) counts
    /// half for each such word, as TrackMatch marks down versions that differ.
    static func merge(_ lists: [(name: String, songs: [Song])], signedIn: Set<String>, query: String = "") -> [Row] {
        let asked = SourceMatch.norm(Hans.of(query)) + " " + Hans.of(query).lowercased()
        var keys: [String] = [], rows: [String: [(name: String, song: Song)]] = [:], score: [String: Double] = [:]
        for i in 0..<(lists.map(\.songs.count).max() ?? 0) {
            for l in lists where i < l.songs.count {
                let k = key(l.songs[i])
                if rows[k] == nil { keys.append(k); score[k] = 0 }
                if rows[k]?.contains(where: { $0.name == l.name }) == true { continue }
                rows[k, default: []].append((name: l.name, song: l.songs[i]))
                score[k, default: 0] += Double(l.songs.count - i) / Double(l.songs.count)
            }
        }
        func weight(_ k: String) -> Double {
            let extra = tags(rows[k]?.first?.song.title ?? "").filter { !asked.contains($0) }.count
            return (score[k] ?? 0) * pow(0.5, Double(extra))
        }
        let ranked = keys.enumerated().sorted { a, b in
            let x = weight(a.element), y = weight(b.element)
            return x != y ? x > y : a.offset < b.offset
        }.map(\.element)
        return ranked.compactMap { k in
            guard let all = rows[k] else { return nil }
            return pick(Dictionary(all.map { ($0.name, $0.song) }) { a, _ in a }, signedIn).map { Row(song: $0, platforms: all.map(\.name)) }
        }
    }

    /// The singer card's singer: one found by name or alias, but when the query is the leading song's title only
    /// one who sings among the first ten songs (searching 一路向北 is not looking for 星小北, whose alias it is).
    static func singer(_ q: String, _ found: [ArtistInfo], _ rows: [Row]) -> ArtistInfo? {
        let k = SourceMatch.norm(q)
        let named = found.filter { a in
            let n = SourceMatch.norm(a.name)
            return n == k || a.alias.contains { SourceMatch.norm($0) == k } || (a.name.count >= 2 && k.contains(n))
        }
        let titled = rows.first.map { SourceMatch.norm(SourceMatch.coreTitle($0.song.title)) == k } ?? false
        return named.first { a in !titled || rows.prefix(10).contains { LyricService.sameArtist($0.song.artist, a.name) } }
    }
}
