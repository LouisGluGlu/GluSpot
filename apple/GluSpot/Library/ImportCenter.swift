import Foundation
import Observation

enum MatchState: String, Codable, CaseIterable {
    case waiting, working, exact, likely, bili, none
    var label: String { ["等待", "匹配中", "已匹配", "相似", "保底音源", "未找到"][Self.allCases.firstIndex(of: self)!] }
}

/// What a song of an imported list could be: a song on a platform, or a Bilibili upload ("kg:bv<BV…>").
struct MatchOption: Equatable, Hashable { var platform: String, song: Song, score: Int }

/// One song of a list being brought in, and what was found for it.
struct MatchRow: Equatable, Identifiable {
    var n: Int, track: ImportedTrack, state = MatchState.waiting, pick: MatchOption? = nil
    var options: [MatchOption] = []
    /// Where it already is on this phone ("" nowhere): a GluSpot playlist's name, or 播放历史.
    var inLibrary = "", skip = false
    var id: Int { n }
    var art: String { track.art.isEmpty ? pick?.song.artworkUrl ?? "" : track.art }
}

/// A list read and being looked at.
@MainActor @Observable
final class ImportSession: Identifiable {
    let list: ImportedList
    let into: String?
    var rows: [MatchRow]
    var done = 0
    /// match, bili, ready, storing, stored.
    var phase = "match"
    var note = ""
    var storedId = ""
    @ObservationIgnored var job: Task<Void, Never>?
    nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
    init(_ list: ImportedList, into: String? = nil) {
        self.list = list
        self.into = into
        rows = list.tracks.enumerated().map { MatchRow(n: $0.offset, track: $0.element) }
    }
    func count(_ s: MatchState...) -> Int { rows.filter { s.contains($0.state) }.count }
}

/// A song of a list that was brought in, as the record keeps it.
struct ImportedRow: Codable, Equatable { var title: String, artist: String, album: String, art: String, state: MatchState, found: String, fresh = false }

/// What an import brought: kept, so it can be brought up to date and looked through.
struct ImportRecord: Codable, Equatable, Identifiable {
    var gsId: String, name: String, platform: String, url: String, at: Int, total: Int, rows: [ImportedRow]
    var sync = true
    /// Songs the last update brought (-1: the first import); `seen`: looked at since.
    var fresh = -1, seen = true
    var id: String { gsId }
    func count(_ s: MatchState) -> Int { rows.filter { $0.state == s }.count }
}

/// 导入歌单: reading lists, finding each song, and storing them as GluSpot playlists (Android ImportCenter).
@MainActor @Observable
final class ImportCenter {
    @ObservationIgnored unowned let model: AppModel
    var sessions: [ImportSession] = []
    var records: [ImportRecord] = []
    /// What is being read now, "" when nothing is.
    var reading = ""
    var errors: [String] = []
    /// off, open (each time the app comes up), every (`hours`), daily (at `at` minutes past midnight).
    var mode = UserDefaults.standard.string(forKey: "import.mode") ?? "off" { didSet { UserDefaults.standard.set(mode, forKey: "import.mode") } }
    var hours = UserDefaults.standard.object(forKey: "import.hours") as? Int ?? 24 { didSet { UserDefaults.standard.set(hours, forKey: "import.hours") } }
    var at = UserDefaults.standard.object(forKey: "import.at") as? Int ?? 480 { didSet { UserDefaults.standard.set(at, forKey: "import.at") } }
    var lastSync = UserDefaults.standard.double(forKey: "import.last") { didSet { UserDefaults.standard.set(lastSync, forKey: "import.last") } }
    var lastResult = UserDefaults.standard.string(forKey: "import.result") ?? "" { didSet { UserDefaults.standard.set(lastResult, forKey: "import.result") } }
    var syncing = false
    var cards: [ShareCardItem] = []
    @ObservationIgnored private let file = URL.applicationSupportDirectory.appending(path: "imports.json")
    @ObservationIgnored private var biliBusy = false

    init(_ model: AppModel) {
        self.model = model
        records = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([ImportRecord].self, from: $0) } ?? []
    }

    private var gs: GsStore { model.gs }
    func alive(_ r: ImportRecord) -> Bool { gs.list(r.gsId)?.alive == true }
    func restorable(_ r: ImportRecord) -> Bool { gs.list(r.gsId).map { !$0.alive } ?? false }

    // MARK: reading

    /// Pasted text: its links are read; without any, it is a list of songs.
    func read(_ text: String) -> ImportSession? {
        errors = []
        let links = PlaylistImport.links(text)
        if links.isEmpty {
            let t = PlaylistImport.text(text)
            if text.contains("://"), t.tracks.count < 2 { errors = ["没有认出歌单链接。支持汽水、网易云、QQ 音乐、酷狗、酷我、Apple Music、Spotify"]; return nil }
            return t.tracks.isEmpty ? nil : start(ImportSession(t))
        }
        Task {
            for u in links {
                reading = PlaylistImport.platform(u) ?? ""
                let began = Date()
                do {
                    let l = try await PlaylistImport.link(u)
                    // Long enough to be seen.
                    try? await Task.sleep(for: .seconds(max(0, 0.9 - Date().timeIntervalSince(began))))
                    Haptics.threshold()
                    start(ImportSession(l))
                }
                catch { errors.append("\(PlaylistImport.platform(u) ?? "")：\(error.localizedDescription)") }
            }
            reading = ""
        }
        return nil
    }

    func readFile(_ name: String, _ text: String) {
        errors = []
        let lists = PlaylistImport.file(name, text).filter { !$0.tracks.isEmpty }
        if lists.isEmpty { errors = ["这个文件里没有认出歌曲"] }
        lists.forEach { _ = start(ImportSession($0)) }
    }

    @discardableResult func start(_ s: ImportSession) -> ImportSession {
        for o in sessions where !s.list.url.isEmpty && o.list.url == s.list.url && o.phase != "storing" { o.job?.cancel() }
        sessions.removeAll { !s.list.url.isEmpty && $0.list.url == s.list.url && $0.phase != "storing" }
        sessions.insert(s, at: 0)
        s.job = Task { await match(s) }
        return s
    }

    func drop(_ s: ImportSession) { s.job?.cancel(); sessions.removeAll { $0 === s } }

    // MARK: matching

    private func library() -> [String: String] {
        var out: [String: String] = [:]
        for e in model.player.history.entries { out[GsSong.key(e.song.title, e.song.artist)] = "播放历史" }
        for p in gs.live { for s in p.liveSongs { out[s.key] = p.name } }
        return out
    }

    private static func state(_ o: MatchOption?) -> MatchState {
        guard let o else { return .none }
        return o.platform == "bili" ? .bili : o.score >= TrackMatch.exact ? .exact : .likely
    }

    private func match(_ s: ImportSession, quiet: Bool = false) async {
        let have = library()
        let known = s.into.flatMap { gs.list($0) }.map { Dictionary($0.songs.map { ($0.key, $0) }) { a, _ in a } } ?? [:]
        let on = Array(model.signedIn).sorted().isEmpty ? ["netease"] : ["netease", "qq"].filter { model.signedIn.contains($0) }
        let api = model.api, qq = model.qq
        // Ten songs or more always get their moment, even when every answer is at hand.
        let pace = !quiet && s.rows.count >= 10 ? min(220, max(12, 2600 / s.rows.count)) : 0
        let tracks = s.rows.map(\.track)
        let knownOf = tracks.map { known[GsSong.key($0.title, $0.artist)] }
        var next = 0
        await withTaskGroup(of: (Int, [MatchOption]).self) { group in
            while next < min(4, tracks.count) {
                let i = next, t = tracks[i], k = knownOf[i]
                s.rows[i].state = .working
                group.addTask { (i, await Self.options(t, k, on, api, qq)) }
                next += 1
            }
            for await (i, options) in group {
                if Task.isCancelled { return }
                if pace > 0 { try? await Task.sleep(for: .milliseconds(pace)) }
                let best = options.first.flatMap { $0.score >= TrackMatch.likely ? $0 : nil }
                let t = tracks[i]
                s.rows[i].options = options
                s.rows[i].pick = best
                s.rows[i].state = Self.state(best)
                s.rows[i].inLibrary = have[GsSong.key(t.title, t.artist)] ?? (t.unsure ? have[GsSong.key(t.artist, t.title)] ?? "" : "")
                s.done += 1
                if next < tracks.count {
                    let j = next, u = tracks[j], k = knownOf[j]
                    s.rows[j].state = .working
                    group.addTask { (j, await Self.options(u, k, on, api, qq)) }
                    next += 1
                }
            }
        }
        if Task.isCancelled { return }
        if !(quiet && s.count(.none) > 40), s.count(.none) > 0 {
            s.phase = "bili"
            var refused = 0
            for i in s.rows.indices where s.rows[i].state == .none && !s.rows[i].track.artist.trimmed.isEmpty {
                if Task.isCancelled { return }
                if refused >= 3 { s.note = "保底音源暂时不可用，剩下的没有查。过几分钟可以点开单首再找"; break }
                s.rows[i].state = .working
                do {
                    let l = try await bili(s.rows[i].track)
                    refused = 0
                    s.rows[i].options += l
                    s.rows[i].pick = l.first
                    s.rows[i].state = l.isEmpty ? .none : .bili
                    try? await Task.sleep(for: .milliseconds(650))
                } catch {
                    refused += 1
                    s.rows[i].state = .none
                    try? await Task.sleep(for: .milliseconds(2500))
                }
            }
        }
        s.phase = "ready"
    }

    /// Candidates on the platforms, surest first.
    nonisolated private static func options(_ t: ImportedTrack, _ known: GsSong?, _ on: [String], _ api: NeteaseApi, _ qq: QqMusic) async -> [MatchOption] {
        func song(_ id: String, _ title: String, _ artist: String, _ album: String, _ art: String, _ ms: Int) -> Song {
            Song(id: id, title: title, artist: artist, album: album, artworkUrl: art, durationMs: ms, playable: nil)
        }
        if let (p, id) = t.ids.first { return [MatchOption(platform: p, song: song(id, t.title, t.artist, t.album, t.art, t.durationMs), score: 100)] }
        if let g = known {
            if let e = g.ids.first(where: { $0.key != "import" }) { return [MatchOption(platform: e.key, song: song(e.value, g.title, g.artist, g.album, g.art, g.durationMs), score: 100)] }
            if let b = g.ids["import"], b.hasPrefix("kg:bv") { return [MatchOption(platform: "bili", song: song(b, g.title, g.artist, "", g.art, g.durationMs), score: 100)] }
        }
        var out: [String: MatchOption] = [:]
        func take(_ p: String, _ songs: [Song]) {
            for x in songs {
                var sc = TrackMatch.score(t.title, t.artist, t.durationMs, x.title, x.artist, x.durationMs)
                // Plain text may be 歌名 - 歌手 or the other way round.
                if t.unsure { sc = max(sc, TrackMatch.score(t.artist, t.title, t.durationMs, x.title, x.artist, x.durationMs)) }
                if sc > 0, sc > (out["\(p):\(x.id)"]?.score ?? -1) { out["\(p):\(x.id)"] = MatchOption(platform: p, song: x, score: sc) }
            }
        }
        func best() -> Int { out.values.map(\.score).max() ?? 0 }
        let full = (t.title + " " + t.artist.replacingOccurrences(of: "/", with: " ")).trimmed
        let short = (TrackMatch.core(t.title) + " " + (t.artist.split(whereSeparator: { "/,、&".contains($0) }).first.map { String($0).trimmed } ?? "")).trimmed
        outer: for p in on {
            for q in Array(Set([full, short])).sorted(by: { $0.count > $1.count }) {
                take(p, p == "qq" ? await qq.search(q) : (try? await api.search(q)) ?? [])
                if best() >= TrackMatch.exact { break outer }
            }
        }
        return Array(out.values.sorted { $0.score > $1.score }.prefix(6))
    }

    /// Uploads on Bilibili that are confidently this song (one search at a time).
    private func bili(_ t: ImportedTrack) async throws -> [MatchOption] {
        while biliBusy { try await Task.sleep(for: .milliseconds(200)) }
        biliBusy = true
        defer { biliBusy = false }
        let s = BiliMatch.Song(title: t.title, artist: t.artist, durationMs: t.durationMs), ms = t.durationMs
        let length = ms <= 0 ? 0 : ms < 600_000 ? 1 : ms < 1_800_000 ? 2 : ms < 3_600_000 ? 3 : 4
        for q in BiliMatch.queries(s).prefix(2) {
            let ranked = BiliMatch.ranked(s, try await model.bili.search(q, length: length)).prefix(4)
            if !ranked.isEmpty {
                return ranked.map { v in
                    MatchOption(platform: "bili", song: Song(id: "kg:bv" + v.bvid, title: v.title, artist: v.author, album: "", artworkUrl: "", durationMs: v.durationMs, playable: nil),
                                score: min(100, max(0, Int(BiliMatch.score(s, v)))))
                }
            }
        }
        return []
    }

    func findOnBili(_ s: ImportSession, _ n: Int) {
        guard s.rows[n].state != .working else { return }
        s.rows[n].state = .working
        Task {
            let l = (try? await bili(s.rows[n].track)) ?? []
            s.rows[n].options = s.rows[n].options.filter { $0.platform != "bili" } + l
            s.rows[n].pick = l.first ?? s.rows[n].pick
            s.rows[n].state = Self.state(s.rows[n].pick)
        }
    }
    func choose(_ s: ImportSession, _ n: Int, _ o: MatchOption?) { s.rows[n].pick = o; s.rows[n].state = Self.state(o); s.rows[n].skip = false }
    func skip(_ s: ImportSession, _ n: Int, _ on: Bool) { s.rows[n].skip = on }

    // MARK: storing

    struct Gone: LocalizedError { var errorDescription: String? { "歌单已被删除，没有更新" } }

    static func platformName(_ p: String) -> String { p == "qq" ? "QQ 音乐" : p == "bili" ? "保底音源" : "网易云" }

    func store(_ s: ImportSession) {
        guard s.phase != "storing", s.phase != "stored" else { return }
        if s.phase != "ready" { s.job?.cancel() }
        s.phase = "storing"
        do { try keep(s, asked: true); s.phase = "stored" }
        catch { errors.append("\(s.list.name)：\(error.localizedDescription)"); drop(s) }
    }

    /// Puts the songs into their list: a new one, or the one this link was imported into.
    func matchQuietly(_ s: ImportSession) async { await match(s, quiet: true) }
    func keepShared(_ s: ImportSession) throws { try keep(s, asked: false) }

    private func keep(_ s: ImportSession, asked: Bool) throws {
        if let into = s.into, gs.list(into)?.alive != true { throw Gone() }
        let now = nowMs(), rows = s.rows.filter { !$0.skip }
        let songs = rows.enumerated().map { i, r -> GsSong in
            let o = r.pick, real = o != nil && o?.platform != "bili"
            // A found song is stored under its platform's own names (text lists may have them swapped).
            let title = real ? o!.song.title : r.track.title, artist = real ? o!.song.artist : r.track.artist, key = GsSong.key(title, artist)
            let ids = real ? [o!.platform: o!.song.id] : o != nil ? ["import": o!.song.id] : ["import": "kg:imp" + String(UInt32(truncatingIfNeeded: key.hashValue), radix: 16)]
            return GsSong(key: key, title: title, artist: artist, album: r.track.album.isEmpty ? (real ? o!.song.album : "") : r.track.album,
                          durationMs: r.track.durationMs > 0 ? r.track.durationMs : o?.song.durationMs ?? 0, art: r.art, ids: ids, addedAt: now - i)
        }
        let same = records.first { !s.list.url.isEmpty && $0.url == s.list.url }?.gsId
        let had = Set(gs.lists.map(\.id))
        let id = [s.into, same].compactMap { $0 }.first { gs.list($0)?.alive == true } ?? gs.create(s.list.name)
        let fresh = !had.contains(id)
        let src = s.list.url.isEmpty ? nil : PlSource(platform: Self.code(s.list.platform), id: s.list.url, name: s.list.name, url: s.list.url,
                                                     art: rows.first { !$0.art.isEmpty }?.art ?? "", count: s.list.total, readAt: now)
        let before = Set(gs.list(id)?.songs.map(\.key) ?? [])
        let put = {
            self.gs.addAll(id, src == nil ? songs : songs.map { var x = $0; x.from = [src!.key]; return x })
            if let src { self.gs.setSource(id, src) }
        }
        // A first import is taken back by its list going; an update the user asked for as one step.
        if fresh { put(); model.undo.push(UndoStep(at: now, kind: "import", label: "导入「\(s.list.name)」", listId: id, made: [id])) }
        else if asked { model.noted("import", id, "更新「\(s.list.name)」") { put() } }
        else { put() }
        let newKeys = Set(songs.map(\.key)).subtracting(before), update = !before.isEmpty
        let record = ImportRecord(gsId: id, name: s.list.name, platform: s.list.platform, url: s.list.url, at: now, total: s.list.total, rows: zip(rows, songs).map { r, g in
            ImportedRow(title: r.track.title, artist: r.track.artist, album: r.track.album, art: r.art, state: r.state == .waiting || r.state == .working ? .none : r.state,
                        found: r.pick.map { "\(Self.platformName($0.platform)) · \($0.song.title) - \($0.song.artist)" } ?? "", fresh: update && newKeys.contains(g.key))
        }, sync: records.first { $0.gsId == id }?.sync ?? true, fresh: update ? newKeys.count : -1, seen: !update || asked)
        save([record] + records.filter { $0.gsId != id && !(!$0.url.isEmpty && $0.url == record.url && !alive($0)) })
        s.storedId = id
    }

    nonisolated static func code(_ name: String) -> String {
        ["网易云音乐": "netease", "QQ 音乐": "qq", "汽水音乐": "soda", "酷狗音乐": "kugou", "酷我音乐": "kuwo", "Apple Music": "apple", "Spotify": "spotify"][name] ?? "file"
    }

    // MARK: updating

    /// Reads one link again, seen as it happens, and brings in what is new (nothing is removed).
    func update(_ r: ImportRecord) -> ImportSession? {
        guard !r.url.isEmpty, alive(r), reading.isEmpty else { return nil }
        let s = ImportSession(ImportedList(name: r.name, platform: r.platform, tracks: [], url: r.url), into: r.gsId)
        reading = r.name
        Task {
            defer { reading = "" }
            do {
                var l = try await PlaylistImport.link(r.url)
                l.name = r.name
                let real = ImportSession(l, into: r.gsId)
                sessions.insert(real, at: 0)
                reading = ""
                await match(real)
                store(real)
            } catch { errors.append("\(r.name)：\(error.localizedDescription)") }
        }
        return s
    }

    /// The scheduled sync: quietly, one link after another.
    func syncNow() async -> Int {
        let due = records.filter { $0.sync && !$0.url.isEmpty && alive($0) }
        if due.isEmpty || syncing || !reading.isEmpty { return -1 }
        syncing = true
        defer { syncing = false }
        var fresh = 0, bad = 0
        for r in due {
            do {
                var l = try await PlaylistImport.link(r.url)
                l.name = r.name
                let s = ImportSession(l, into: r.gsId), before = gs.list(r.gsId)?.songs.count ?? 0
                await match(s, quiet: true)
                try keep(s, asked: false)
                fresh += (gs.list(r.gsId)?.songs.count ?? before) - before
            } catch { if !(error is Gone) { bad += 1 } }
        }
        lastSync = Date().timeIntervalSince1970
        lastResult = "新增 \(fresh) 首" + (bad > 0 ? "，\(bad) 个歌单读取失败" : "")
        return fresh
    }

    /// The app came to the front: a sync that is due runs.
    func opened() async {
        let now = Date().timeIntervalSince1970, since = now - lastSync
        let due: Bool
        switch mode {
        case "open": due = since > 600
        case "every": due = since > Double(hours) * 3600
        case "daily":
            let c = Calendar.current, today = c.startOfDay(for: Date()).addingTimeInterval(Double(at) * 60).timeIntervalSince1970
            due = now >= today && lastSync < today
        default: due = false
        }
        if due { let n = await syncNow(); if n > 0 { model.toast("导入的歌单已同步，新增 \(n) 首") } }
    }

    func setSync(_ r: ImportRecord, _ on: Bool) { save(records.map { var x = $0; if x.gsId == r.gsId { x.sync = on }; return x }) }
    func look(_ r: ImportRecord) { save(records.map { var x = $0; if x.gsId == r.gsId { x.seen = true }; return x }) }
    func forget(_ r: ImportRecord) { save(records.filter { $0.gsId != r.gsId }) }
    func restore(_ r: ImportRecord) { gs.restore(r.gsId); save(records) }

    private func save(_ list: [ImportRecord]) {
        // A record whose playlist is gone gives way to another of the same link (or the same name and songs) whose playlist is here.
        let kept = list.filter { r in alive(r) || !list.contains { o in o != r && alive(o) && ((!r.url.isEmpty && o.url == r.url) ||
            (o.platform == r.platform && o.name == r.name && !r.rows.isEmpty && Double(r.rows.filter { x in o.rows.contains { $0.title == x.title && $0.artist == x.artist } }.count) >= 0.9 * Double(r.rows.count))) } }
        records = kept
        let rows = kept.map { var r = $0; r.rows = Array(r.rows.prefix(1500)); return r }
        if let d = try? JSONEncoder().encode(rows) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: file, options: .atomic)
        }
    }
}
