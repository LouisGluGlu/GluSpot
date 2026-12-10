import Foundation

struct ArtistInfo: Hashable, Sendable { var id: Int, name: String, avatar: String, alias: [String], songCount: Int, albumCount: Int }
/// An album, as an artist's page lists it.
struct Album: Hashable, Identifiable, Sendable { var id: Int, name: String, artworkUrl: String, publishTime: Int, size: Int }
/// The wide banner photo and what they do (歌手、作词、作曲…).
struct ArtistHead: Sendable { var cover: String, roles: [String] }
/// A music video: its 16:9 still and length.
struct Mv: Hashable, Identifiable, Sendable { var id: Int, name: String, still: String, durationMs: Int }
/// One place on a platform's artist chart.
struct ChartArtist: Sendable { var id: Int, name: String, avatar: String, rank: Int, lastRank: Int }

/// Artists, albums and MVs (Android NeteaseApi.kt).
extension NeteaseApi {
    private static func info(_ a: Json) -> ArtistInfo {
        ArtistInfo(id: a.int("id"), name: a.str("name"), avatar: Art.https(a.str("picUrl").isEmpty ? a.str("img1v1Url") : a.str("picUrl")),
                   alias: (a["alias"] as? [Any] ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty }, songCount: a.int("musicSize"), albumCount: a.int("albumSize"))
    }

    func searchArtists(_ query: String, limit: Int = 5) async throws -> [ArtistInfo] {
        try ok(await client.request("/api/cloudsearch/pc", ["s": query, "type": 100, "limit": limit, "offset": 0])).obj("result").list("artists").map(Self.info)
    }

    /// The artist and their 50 hot songs.
    func artist(_ id: Int) async throws -> (info: ArtistInfo, hot: [Song]) {
        let b = try ok(await client.request("/api/v1/artist/\(id)", [:], .weapi))
        return (Self.info(b.obj("artist")), b.list("hotSongs").map(Self.song))
    }

    func artistAlbums(_ id: Int) async throws -> [Album] {
        try ok(await client.request("/api/artist/albums/\(id)", ["limit": 30, "offset": 0, "total": true], .weapi)).list("hotAlbums").map {
            Album(id: $0.int("id"), name: $0.str("name"), artworkUrl: Art.https($0.str("picUrl")), publishTime: $0.int("publishTime"), size: $0.int("size"))
        }
    }

    /// The short bio, then its sections.
    func artistIntro(_ id: Int) async throws -> String {
        let b = try ok(await client.request("/api/artist/introduction", ["id": id], .weapi))
        let parts = [b.str("briefDesc")] + b.list("introduction").map { ($0.str("ti").isEmpty ? "" : "【\($0.str("ti"))】\n") + $0.str("txt") }
        return parts.filter { !$0.trimmed.isEmpty }.joined(separator: "\n\n")
    }

    /// 1 华语, 2 欧美, 3 韩国, 4 日本.
    func artistChart(_ region: Int) async throws -> [ChartArtist] {
        try ok(await client.request("/api/toplist/artist", ["type": region, "limit": 100, "offset": 0, "total": true], .weapi)).obj("list").list("artists")
            .enumerated().map { i, a in
                ChartArtist(id: a.int("id"), name: a.str("name"), avatar: Art.https(a.str("picUrl").isEmpty ? a.str("img1v1Url") : a.str("picUrl")),
                            rank: i + 1, lastRank: a.int("lastRank", -1) + 1)
            }
    }

    func artistHead(_ id: Int) async throws -> ArtistHead {
        let d = try ok(await client.request("/api/artist/head/info/get", ["id": id])).obj("data"), a = d.obj("artist")
        let roles = d.obj("identify").str("imageDesc").split(whereSeparator: { "、,，".contains($0) }).map { String($0).trimmed }.filter { !$0.isEmpty }
        return ArtistHead(cover: Art.https(a.str("cover").isEmpty ? a.str("avatar") : a.str("cover")), roles: roles)
    }

    /// Every song, most played first.
    func artistSongs(_ id: Int, offset: Int) async throws -> (songs: [Song], more: Bool) {
        let b = try ok(await client.request("/api/v1/artist/songs", ["id": id, "private_cloud": "true", "work_type": 1, "order": "hot", "offset": offset, "limit": 100]))
        return (b.list("songs").map(Self.song), b["more"] as? Bool ?? false)
    }

    func artistMvs(_ id: Int, offset: Int) async throws -> (mvs: [Mv], more: Bool) {
        let b = try ok(await client.request("/api/artist/mvs", ["artistId": id, "limit": 50, "offset": offset, "total": true], .weapi))
        return (b.list("mvs").map {
            Mv(id: $0.int("id"), name: $0.str("name"), still: Art.https($0.str("imgurl16v9").isEmpty ? $0.str("imgurl") : $0.str("imgurl16v9")), durationMs: $0.int("duration"))
        }, b["hasMore"] as? Bool ?? false)
    }

    /// An MP4 at most 1080 high; the address expires.
    func mvUrl(_ id: Int) async -> URL? {
        let b = try? ok(await client.request("/api/song/enhance/play/mv/url", ["id": id, "r": 1080], .weapi))
        return (b?.obj("data").str("url")).flatMap { $0.isEmpty ? nil : URL(string: Art.https($0)) }
    }

    func album(_ id: Int) async throws -> [Song] {
        let b = try ok(await client.request("/api/v1/album/\(id)", [:], .weapi)), art = Art.https(b.obj("album").str("picUrl"))
        return b.list("songs").map { var s = Self.song($0); if s.artworkUrl.isEmpty { s.artworkUrl = art }; return s }
    }
}

/// Which MVs are the songs' own videos, going by their names, and whose they are.
enum MvMatch {
    private static let not = ["live", "现场", "演唱会", "直播", "采访", "访谈", "面对面", "花絮", "幕后", "制作特辑", "特辑", "预告", "彩排", "饭拍", "舞台", "vlog",
                              "祝福", "reaction", "综艺", "节目", "电台", "dance practice", "练习室", "cover", "片段", "teaser", "behind"]
    static func own(_ mv: Mv) -> Bool { let n = mv.name.lowercased(); return !not.contains { n.contains($0) } }
    private static func key(_ t: String) -> String { SourceMatch.norm(SourceMatch.coreTitle(t)) }

    static func of(_ title: String, _ mvs: [Mv]) -> Mv? {
        let k = key(title)
        if k.isEmpty { return nil }
        let all = mvs.filter(own)
        return all.first { key($0.name) == k } ?? all.first { let n = key($0.name); return n.count >= 2 && (n.hasPrefix(k) || k.hasPrefix(n)) }
    }

    static func song(_ mv: Mv, _ songs: [Song]) -> Song? {
        let k = key(mv.name)
        if k.isEmpty { return nil }
        return songs.first { key($0.title) == k } ?? songs.first { let t = key($0.title); return t.count >= 2 && (k.hasPrefix(t) || t.hasPrefix(k)) }
    }

    /// Where its most striking five seconds start: the song's chorus, later by as much as the MV is clearly
    /// longer (many open with a story); the middle without one.
    static func start(_ mv: Mv, songMs: Int, chorus: Int?) -> Int {
        let middle = max(0, mv.durationMs / 2 - 2500)
        guard let chorus else { return middle }
        let extra = mv.durationMs - songMs, at = extra > 6000 ? chorus + extra : chorus
        return at + 5000 > mv.durationMs || at < 0 ? middle : at
    }

    static func highlight(_ mv: Mv, _ songs: [Song], _ api: NeteaseApi) async -> Int {
        guard let song = song(mv, songs) else { return start(mv, songMs: 0, chorus: nil) }
        async let mark = LyricService.isNetease(song.id) ? api.chorusStartMs(song.id) : nil
        let words = await LyricService(api: api).load(song).lyrics
        let section = SeaClimax.lyricSection(words.lines.map { .init(ms: $0.startMs, text: $0.text) }, durationMs: song.durationMs)
        return start(mv, songMs: song.durationMs, chorus: SeaClimax.choose(await mark, section, durationMs: song.durationMs))
    }
}

/// An artist across the charts: their place on each, and a combined score.
struct MergedArtist: Identifiable, Sendable { var name: String, avatar: String, neteaseId: Int?, ranks: [String: Int], trend: Int?, score: Double
    var id: String { name }
}
struct ChartSong: Identifiable, Sendable { var song: Song, ranks: [String: Int], score: Double
    var id: String { song.id }
}

/// GluSpot's charts: NetEase, QQ 音乐 and 酷狗 joined. Each gives (N + 1 − rank) / N, so first place is
/// worth 1 wherever it is.
enum Charts {
    struct Def: Identifiable, Sendable { var id: String, label: String, netease: Int?, qq: Int?, kugou: Int? }
    static let songs = [
        Def(id: "hot", label: "热歌榜", netease: 3778678, qq: 26, kugou: 8888), Def(id: "rising", label: "飙升榜", netease: 19723756, qq: 62, kugou: 6666),
        Def(id: "new", label: "新歌榜", netease: 3779629, qq: 27, kugou: nil), Def(id: "cn", label: "华语榜", netease: nil, qq: 5, kugou: 31308),
        Def(id: "west", label: "欧美榜", netease: 2809513713, qq: 3, kugou: 31310), Def(id: "kr", label: "韩语榜", netease: 745956260, qq: 16, kugou: 31311),
        Def(id: "jp", label: "日语榜", netease: 5059644681, qq: 17, kugou: 31312),
    ]
    static let regions = ["华语", "欧美", "韩国", "日本"]
    static func of(_ id: String) -> Def { songs.first { $0.id == id } ?? songs[0] }

    static func key(_ name: String) -> String {
        SourceMatch.norm(Hans.of(name.components(separatedBy: " (")[0].components(separatedBy: "（")[0]))
    }

    static func merge(_ charts: [(name: String, list: [ChartArtist])]) -> [MergedArtist] {
        var keys: [String] = [], rows: [String: [String: ChartArtist]] = [:]
        for c in charts { for a in c.list {
            let k = key(a.name)
            if k.isEmpty { continue }
            if rows[k] == nil { keys.append(k); rows[k] = [:] }
            if rows[k]?[c.name] == nil { rows[k]?[c.name] = a }
        } }
        let sizes = Dictionary(charts.map { ($0.name, max(1, $0.list.count)) }) { a, _ in a }
        let out = keys.compactMap { k -> MergedArtist? in
            guard let by = rows[k], let first = by["netease"] ?? by["qq"] ?? by["kugou"] else { return nil }
            let ne = by["netease"]
            let avatar = [by["qq"], ne, by["kugou"]].compactMap { $0?.avatar }.first { !$0.isEmpty } ?? ""
            return MergedArtist(name: Hans.of(first.name.components(separatedBy: " (")[0]), avatar: avatar, neteaseId: ne?.id, ranks: by.mapValues(\.rank),
                                trend: ne.map { $0.lastRank <= 0 ? 0 : $0.lastRank - $0.rank },
                                score: by.reduce(0) { $0 + Double((sizes[$1.key] ?? 1) + 1 - $1.value.rank) / Double(sizes[$1.key] ?? 1) })
        }
        return stable(out) { $0.score }
    }

    static func merge(_ charts: [(name: String, songs: [Song])], signedIn: Set<String>) -> [ChartSong] {
        var keys: [String] = [], rows: [String: [String: (song: Song, rank: Int)]] = [:]
        let charts = charts.filter { !$0.songs.isEmpty }
        for c in charts { for (i, s) in c.songs.enumerated() {
            let k = MoreSearch.key(s)
            if rows[k] == nil { keys.append(k); rows[k] = [:] }
            if rows[k]?[c.name] == nil { rows[k]?[c.name] = (song: s, rank: i + 1) }
        } }
        let sizes = Dictionary(charts.map { ($0.name, $0.songs.count) }) { a, _ in a }
        let out = keys.compactMap { k -> ChartSong? in
            guard let by = rows[k], let pick = MoreSearch.pick(by.mapValues(\.song), signedIn) else { return nil }
            return ChartSong(song: pick, ranks: by.mapValues(\.rank), score: by.reduce(0) { $0 + Double((sizes[$1.key] ?? 1) + 1 - $1.value.rank) / Double(sizes[$1.key] ?? 1) })
        }
        return Array(stable(out) { $0.score }.prefix(100))
    }

    /// Highest first; equals keep their order.
    private static func stable<T>(_ list: [T], _ by: (T) -> Double) -> [T] {
        list.enumerated().sorted { by($0.element) != by($1.element) ? by($0.element) > by($1.element) : $0.offset < $1.offset }.map(\.element)
    }
}

extension MoreSearch {
    private static func musicu(_ module: String, _ method: String, _ param: Json) async -> Json? {
        var r = URLRequest(url: URL(string: "https://u.y.qq.com/cgi-bin/musicu.fcg")!, timeoutInterval: 12)
        r.httpMethod = "POST"
        for (k, v) in ["User-Agent": "Mozilla/5.0", "Referer": "https://y.qq.com/", "Content-Type": "application/json"] { r.setValue(v, forHTTPHeaderField: k) }
        r.httpBody = Data(JsonText.encode(["comm": ["ct": 24, "cv": 0] as Json, "s": ["module": module, "method": method, "param": param] as Json]).utf8)
        guard let (d, _) = try? await URLSession.shared.data(for: r) else { return nil }
        return JsonText.object(d)?.obj("s").obj("data")
    }

    /// QQ's singers, hottest first; 华语 is 港台 and 内地 (areas 0 and 1) out of every region's list.
    static func qqSingers(_ region: Int) async -> [ChartArtist] {
        let area = [2: 5, 3: 3, 4: 4][region] ?? -100
        var all: [Json] = []
        for page in 0..<(region == 1 ? 3 : 2) {
            all += await musicu("music.musichallSinger.SingerList", "GetSingerListIndex",
                                ["area": area, "sex": -100, "genre": -100, "index": -100, "sin": page * 80, "cur_page": page + 1])?.list("singerlist") ?? []
        }
        return all.filter { region != 1 || (0...1).contains($0.int("area_id")) }.prefix(100).enumerated().map { i, a in
            ChartArtist(id: 0, name: a.str("singer_name"), avatar: Art.https(a.str("singer_pic")), rank: i + 1, lastRank: 0)
        }
    }

    /// A QQ 音乐 巅峰榜 (its top 100).
    static func qqTop(_ id: Int) async -> [Song] {
        await musicu("musicToplist.ToplistInfoServer", "GetDetail", ["topid": id, "offset": 0, "num": 100])?.list("songInfoList").compactMap(QqSong.song) ?? []
    }

    /// A 酷狗 chart; entries are "singer - title".
    static func kugouTop(_ id: Int) async -> [Song] {
        let d = await get("http://mobilecdn.kugou.com/api/v3/rank/song?rankid=\(id)&page=1&pagesize=100&version=9108&plat=0")
        return (d.flatMap(JsonText.object)?.obj("data").list("info") ?? []).filter { !$0.str("hash").isEmpty }.map {
            let parts = $0.str("filename").components(separatedBy: " - ")
            let singer = parts.count > 1 ? parts[0] : $0.list("authors").first?.str("author_name") ?? ""
            let title = $0.str("songname").isEmpty ? parts.dropFirst().joined(separator: " - ") : $0.str("songname")
            let art = $0.str("album_sizable_cover").isEmpty ? $0.obj("trans_param").str("union_cover") : $0.str("album_sizable_cover")
            return Song(id: "kg:" + $0.str("hash"), title: title, artist: singer.replacingOccurrences(of: "、", with: " / "), album: $0.str("remark"),
                        artworkUrl: Art.https(art.replacingOccurrences(of: "{size}", with: "400")), durationMs: $0.int("duration") * 1000, playable: nil)
        }
    }

    static func kugouSingers(_ region: Int) async -> [ChartArtist] {
        let type = [2: 2, 3: 3, 4: 5][region] ?? 1
        let d = await get("http://mobilecdn.kugou.com/api/v5/singer/list?version=9108&showtype=1&plat=0&sextype=0&sort=1&pagesize=100&type=\(type)&page=1&musician=0")
        return (d.flatMap(JsonText.object)?.obj("data").list("info") ?? []).enumerated().map { i, a in
            ChartArtist(id: 0, name: a.str("singername"), avatar: Art.https(a.str("imgurl").replacingOccurrences(of: "{size}", with: "400")), rank: i + 1, lastRank: 0)
        }
    }
}
