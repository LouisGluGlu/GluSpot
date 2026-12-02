import Foundation
import Observation

func nowMs() -> Int { Int(Date().timeIntervalSince1970 * 1000) }

/// One song in a GluSpot playlist: what it is, plus the ids it has on the platforms it was met on
/// (Android GluSpotPlaylists.kt). Playing it picks a signed-in platform.
struct GsSong: Codable, Equatable, Hashable, Sendable {
    var key: String, title: String, artist: String, album: String, durationMs: Int, art: String
    /// platform ("netease", "qq") → that platform's song id.
    var ids: [String: String]
    var addedAt: Int
    /// When it was removed (0: never). It is in the playlist while addedAt > deletedAt.
    var deletedAt = 0
    /// The sources (PlSource.key) that hold it, as of the last time each was read.
    var from: Set<String> = []
    var alive: Bool { addedAt > deletedAt }

    private static let brackets = Rx(#"[(\[（【].*?[)\]）】]"#), other = Rx(#"[^\p{L}\p{N}]"#)
    /// The identity across platforms and devices: normalised title and first artist.
    static func key(_ title: String, _ artist: String) -> String {
        func norm(_ s: String) -> String { other.replace(brackets.replace(s.precomposedStringWithCompatibilityMapping.lowercased(), ""), "") }
        return norm(title) + "|" + norm(artist.split(whereSeparator: { "/,、&".contains($0) }).first.map(String.init) ?? "")
    }
    static func platform(_ id: String) -> String { QqSong.isQq(id) ? "qq" : "netease" }
    static func of(_ s: Song, at: Int = nowMs()) -> GsSong {
        GsSong(key: key(s.title, s.artist), title: s.title, artist: s.artist, album: s.album, durationMs: s.durationMs, art: s.artworkUrl, ids: [platform(s.id): s.id], addedAt: at)
    }
}

/// Where a playlist comes from: one playlist on a platform (the user's account there), or a public link.
struct PlSource: Codable, Equatable, Hashable, Sendable {
    var platform: String, id: String, name: String, url = "", art = "", count = 0
    /// When its songs were last read (0: never).
    var readAt = 0
    var key: String { "\(platform):\(id)" }
}

/// One playlist poured into another: kept, so it stays known what a playlist is made of.
struct PlMerge: Codable, Equatable, Hashable, Sendable { var at: Int, name: String, platforms: [String], songs: Int, same: Int }

struct GsPlaylist: Codable, Equatable, Identifiable, Sendable {
    var id: String, name: String, createdAt: Int
    /// When the name last changed (the newer name wins a merge).
    var updatedAt: Int
    var songs: [GsSong]
    var deletedAt = 0
    var sources: [PlSource] = []
    var merges: [PlMerge] = []

    var platforms: [String] { var seen = Set<String>(); return sources.map(\.platform).filter { seen.insert($0).inserted } }
    /// The picture it has from its sources: the first account playlist's, else the only link's.
    var sourceArt: String { (sources.first { $0.url.isEmpty && !$0.art.isEmpty } ?? (sources.count == 1 ? sources[0] : nil))?.art ?? "" }
    /// What is here, or, before its songs were ever read, what the platform says.
    var count: Int { songs.isEmpty && sources.contains { $0.readAt == 0 } ? sources.reduce(0) { $0 + $1.count } : songs.filter(\.alive).count }
    var alive: Bool { deletedAt == 0 || updatedAt > deletedAt }
    /// Newest first; equals keep their order.
    var liveSongs: [GsSong] { songs.enumerated().filter { $0.element.alive }.sorted { $0.element.addedAt != $1.element.addedAt ? $0.element.addedAt > $1.element.addedAt : $0.offset < $1.offset }.map(\.element) }
}

/// The document's JSON form (the same as Android's, so a WebDAV file is shared) and the merge two copies go through.
enum GsDocument {
    static func toJson(_ lists: [GsPlaylist]) -> String {
        JsonText.encode(["app": "GluSpot", "version": 1, "playlists": lists.map { p -> Json in
            ["id": p.id, "name": p.name, "createdAt": p.createdAt, "updatedAt": p.updatedAt, "deletedAt": p.deletedAt,
             "sources": p.sources.map { ["p": $0.platform, "id": $0.id, "name": $0.name, "url": $0.url, "art": $0.art, "n": $0.count, "read": $0.readAt] as Json },
             "merges": p.merges.map { ["at": $0.at, "name": $0.name, "p": $0.platforms, "n": $0.songs, "same": $0.same] as Json },
             "songs": p.songs.map { s -> Json in
                 var o: Json = ["key": s.key, "title": s.title, "artist": s.artist, "album": s.album, "durationMs": s.durationMs, "art": s.art, "ids": s.ids,
                                "addedAt": s.addedAt, "deletedAt": s.deletedAt]
                 if !s.from.isEmpty { o["from"] = s.from.sorted() }
                 return o
             }]
        }])
    }

    static func fromJson(_ text: String) -> [GsPlaylist] {
        guard let root = JsonText.object(Data(text.utf8)) else { return [] }
        func strings(_ v: Any?) -> [String] { (v as? [Any] ?? []).map { "\($0)" } }
        return root.list("playlists").compactMap { p in
            guard !p.str("id").isEmpty else { return nil }
            return GsPlaylist(id: p.str("id"), name: p.str("name"), createdAt: p.int("createdAt"), updatedAt: p.int("updatedAt"),
                              songs: p.list("songs").compactMap { s in
                                  guard !s.str("key").isEmpty else { return nil }
                                  return GsSong(key: s.str("key"), title: s.str("title"), artist: s.str("artist"), album: s.str("album"), durationMs: s.int("durationMs"),
                                                art: s.str("art"), ids: s.obj("ids").mapValues { "\($0)" }, addedAt: s.int("addedAt"), deletedAt: s.int("deletedAt"), from: Set(strings(s["from"])))
                              }, deletedAt: p.int("deletedAt"),
                              sources: p.list("sources").map { PlSource(platform: $0.str("p"), id: $0.str("id"), name: $0.str("name"), url: $0.str("url"), art: $0.str("art"), count: $0.int("n"), readAt: $0.int("read")) },
                              merges: p.list("merges").map { PlMerge(at: $0.int("at"), name: $0.str("name"), platforms: strings($0["p"]), songs: $0.int("n"), same: $0.int("same")) })
        }
    }

    /// Two copies become one: everything either side has is kept; the later add or removal wins, the later
    /// name wins, and platform ids found on either side are all kept.
    static func merge(_ a: [GsPlaylist], _ b: [GsPlaylist]) -> [GsPlaylist] {
        var order: [String] = [], by: [String: GsPlaylist] = [:]
        for p in a + b {
            guard let other = by[p.id] else { order.append(p.id); by[p.id] = p; continue }
            var newer = p.updatedAt >= other.updatedAt ? p : other
            var keys: [String] = [], songs: [String: GsSong] = [:]
            for s in other.songs + p.songs {
                guard let o = songs[s.key] else { keys.append(s.key); songs[s.key] = s; continue }
                var base = s.addedAt >= o.addedAt ? s : o
                base.addedAt = max(s.addedAt, o.addedAt)
                base.deletedAt = max(s.deletedAt, o.deletedAt)
                base.ids = o.ids.merging(s.ids) { $1 }
                base.from = o.from.union(s.from)
                songs[s.key] = base
            }
            var srcKeys: [String] = [], src: [String: PlSource] = [:]
            for x in other.sources + p.sources {
                if let o = src[x.key] { if x.readAt > o.readAt { src[x.key] = x } } else { srcKeys.append(x.key); src[x.key] = x }
            }
            var merges: [PlMerge] = []
            for m in other.merges + p.merges where !merges.contains(m) { merges.append(m) }
            newer.createdAt = min(p.createdAt, other.createdAt)
            newer.deletedAt = max(p.deletedAt, other.deletedAt)
            newer.songs = keys.compactMap { songs[$0] }
            newer.sources = srcKeys.compactMap { src[$0] }
            newer.merges = merges.enumerated().sorted { $0.element.at != $1.element.at ? $0.element.at < $1.element.at : $0.offset < $1.offset }.map(\.element)
            by[p.id] = newer
        }
        return order.compactMap { by[$0] }
    }
}

/// What taking one change back needs: of the playlist that changed, the songs that came in and those
/// altered, as they were; lists made or deleted with it are only named.
struct UndoStep: Codable, Equatable, Sendable {
    var at: Int, kind: String, label: String, listId: String
    var added: [String] = []
    var before: [GsSong] = []
    var name: String?
    var sources: [PlSource]?
    var merges: [PlMerge]?
    var deleted: [String] = []
    var made: [String] = []
    /// The tiles' order before it, for a change of order.
    var order: [String]?
}

/// The last few changes to the playlists (1 to 5, as the user sets), newest first.
@MainActor @Observable
final class UndoLog {
    static let most = 5
    private(set) var steps: [UndoStep] = []
    private var kept = 5
    var limit: Int {
        get { kept }
        set { kept = min(Self.most, max(1, newValue)); set(steps) }
    }
    @ObservationIgnored private let file: URL
    private struct Saved: Codable { var limit: Int, steps: [UndoStep] }

    init(file: URL) {
        self.file = file
        if let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Saved.self, from: d) { steps = s.steps; kept = min(Self.most, max(1, s.limit)) }
    }
    func push(_ s: UndoStep) { set([s] + steps) }
    func pop() -> UndoStep? { guard let s = steps.first else { return nil }; set(Array(steps.dropFirst())); return s }
    private func set(_ l: [UndoStep]) {
        steps = Array(l.prefix(kept))
        if let d = try? JSONEncoder().encode(Saved(limit: kept, steps: steps)) { try? d.write(to: file, options: .atomic) }
    }
}

/// GluSpot's own playlists, kept in one file on the phone. "收藏" always exists.
@MainActor @Observable
final class GsStore {
    static let favorites = "favorites"
    static func mirrorId(_ s: PlSource) -> String { "src:" + s.key }

    private(set) var lists: [GsPlaylist] = []
    /// After every change made here (the WebDAV sync uploads from it).
    @ObservationIgnored var changed: (() -> Void)?
    @ObservationIgnored private let file: URL
    @ObservationIgnored private var writing = false

    init(file: URL) {
        self.file = file
        let loaded = (try? String(contentsOf: file, encoding: .utf8)).map(GsDocument.fromJson) ?? []
        lists = loaded.contains { $0.id == Self.favorites } ? loaded : [GsPlaylist(id: Self.favorites, name: "收藏", createdAt: 0, updatedAt: 0, songs: [])] + loaded
    }

    var live: [GsPlaylist] { lists.filter(\.alive) }
    func list(_ id: String) -> GsPlaylist? { lists.first { $0.id == id } }

    func replaceAll(_ l: [GsPlaylist], notify: Bool = false) {
        lists = l
        store()
        if notify { changed?() }
    }

    /// Written off the main thread, always the latest; a crash mid-write leaves the old file.
    private func store() {
        if writing { return }
        writing = true
        Task { @MainActor in
            writing = false
            let text = GsDocument.toJson(lists), file = file
            await Task.detached(priority: .utility) {
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? Data(text.utf8).write(to: file, options: .atomic)
            }.value
        }
    }

    private func edit(_ id: String, _ change: (inout GsPlaylist) -> Void) {
        replaceAll(lists.map { p in var q = p; if p.id == id { change(&q) }; return q }, notify: true)
    }

    private func freshId(_ prefix: String) -> String {
        var n = nowMs()
        while lists.contains(where: { $0.id == "\(prefix)\(n)" }) { n += 1 }
        return "\(prefix)\(n)"
    }

    @discardableResult func create(_ name: String) -> String {
        let now = nowMs(), id = freshId("p")
        replaceAll(lists + [GsPlaylist(id: id, name: name.trimmed.isEmpty ? "新歌单" : name, createdAt: now, updatedAt: now, songs: [])], notify: true)
        return id
    }

    func rename(_ id: String, _ name: String) { edit(id) { $0.name = name; $0.updatedAt = nowMs() } }
    func delete(_ id: String) { edit(id) { $0.deletedAt = nowMs() } }
    /// Adds a source to a list (or refreshes what is known of it).
    func setSource(_ id: String, _ source: PlSource) {
        guard let p = list(id) else { return }
        let old = p.sources.first { $0.key == source.key }
        if old == source { return }
        var s = source
        s.readAt = max(source.readAt, old?.readAt ?? 0)
        edit(id) { $0.sources = $0.sources.filter { $0.key != source.key } + [s] }
    }

    /// Undoes a delete (a later change of the list wins over the delete).
    func restore(_ id: String) { edit(id) { $0.deletedAt = 0; $0.updatedAt = nowMs() } }

    /// Each of a platform's playlists is here: one list each, unless a list (deleted ones too: they stay
    /// deleted) already comes from it. Names follow the platform while the list has that one source and
    /// was not renamed here.
    func mirror(_ sources: [PlSource]) {
        let now = nowMs()
        var l = lists, changed = false
        for (i, src) in sources.enumerated() {
            guard let h = l.firstIndex(where: { $0.sources.contains { $0.key == src.key } }) else {
                l.append(GsPlaylist(id: Self.mirrorId(src), name: src.name, createdAt: now - i, updatedAt: 1, songs: [], sources: [src]))
                changed = true
                continue
            }
            let holder = l[h], old = holder.sources.first { $0.key == src.key }!
            var fresh = src
            fresh.readAt = old.readAt
            if fresh != old {
                if holder.sources.count == 1, holder.name == old.name { l[h].name = src.name }
                l[h].sources = holder.sources.map { $0.key == src.key ? fresh : $0 }
                changed = true
            }
        }
        if changed { replaceAll(l, notify: true) }
    }

    struct Pulled: Equatable { var added: [String], gone: Int }

    /// The song already there: the same by name, or the same one on a platform.
    private func match(_ by: [String: GsSong], _ s: GsSong) -> GsSong? {
        if let x = by[s.key] { return x }
        let ids = s.ids.filter { $0.key != "import" }
        if ids.isEmpty { return nil }
        return by.values.first { o in ids.contains { o.ids[$0.key] == $0.value } }
    }

    /// A source's songs as they are now, put into its list: new ones on top in its order; ones removed here
    /// stay removed. `drop`: songs only this source had and no longer has go too.
    @discardableResult func pull(_ id: String, _ source: PlSource, _ songs: [GsSong], drop: Bool) -> Pulled {
        var added: [String] = [], gone = 0
        let now = nowMs()
        edit(id) { p in
            var keys = p.songs.map(\.key), by = Dictionary(p.songs.map { ($0.key, $0) }) { a, _ in a }
            var seen: Set<String> = []
            for (i, s) in songs.enumerated() {
                let key = match(by, s)?.key ?? s.key
                guard seen.insert(key).inserted else { continue }
                if var old = by[key] {
                    old.ids.merge(s.ids) { $1 }
                    old.from.insert(source.key)
                    if old.art.isEmpty { old.art = s.art }
                    by[key] = old
                } else {
                    added.append(s.key)
                    var n = s
                    n.addedAt = now - i
                    n.deletedAt = 0
                    n.from = [source.key]
                    by[key] = n
                    keys.append(key)
                }
            }
            for k in keys { guard var s = by[k], s.from.contains(source.key), !seen.contains(k) else { continue }
                s.from.remove(source.key)
                if drop, s.from.isEmpty, s.alive { gone += 1; s.deletedAt = max(now, s.addedAt) }
                by[k] = s
            }
            p.songs = keys.compactMap { by[$0] }
            p.sources = p.sources.map { var x = $0; if x.key == source.key { x.readAt = now; x.count = songs.count }; return x }
        }
        return Pulled(added: added, gone: gone)
    }

    struct Merged { var added: [GsSong], same: Int }

    /// Pours `from` into `into`: every song once (by name or by its id on a platform), the sources of both,
    /// and a note of what was poured in.
    @discardableResult func merge(_ from: String, into: String, remove: Bool) -> Merged {
        guard let a = list(from) else { return Merged(added: [], same: 0) }
        let now = nowMs()
        var added: [GsSong] = [], same = 0
        edit(into) { p in
            var keys = p.songs.map(\.key), by = Dictionary(p.songs.map { ($0.key, $0) }) { a, _ in a }, byId: [String: String] = [:]
            for o in p.songs { for (pf, i) in o.ids where pf != "import" { byId["\(pf):\(i)"] = o.key } }
            for (i, s) in a.liveSongs.enumerated() {
                let key = by[s.key] != nil ? s.key : s.ids.lazy.compactMap { byId["\($0.key):\($0.value)"] }.first ?? s.key
                if let old = by[key] {
                    var n = old
                    if !old.alive {
                        n.ids.merge(s.ids) { $1 }
                        n.addedAt = now - i
                        n.from.formUnion(s.from)
                        added.append(n)
                    } else {
                        same += 1
                        n.ids = s.ids.merging(old.ids) { $1 }
                        n.from.formUnion(s.from)
                        if n.art.isEmpty { n.art = s.art }
                    }
                    by[key] = n
                } else {
                    var n = s
                    n.addedAt = now - i
                    n.deletedAt = 0
                    by[key] = n
                    keys.append(key)
                    added.append(n)
                    for (pf, id) in s.ids where pf != "import" { byId["\(pf):\(id)"] = key }
                }
            }
            p.songs = keys.compactMap { by[$0] }
            p.sources += a.sources.filter { x in !p.sources.contains { $0.key == x.key } }
            p.merges += a.merges + [PlMerge(at: now, name: a.name, platforms: a.platforms, songs: a.liveSongs.count, same: same)]
        }
        if remove { delete(from) }
        return Merged(added: added, same: same)
    }

    /// Runs a change and notes what taking it back needs, seen from the one list `id` it changes.
    @discardableResult func recorded<T>(_ log: UndoLog, _ kind: String, _ id: String, _ label: String, _ change: () -> T) -> T {
        let was = lists
        let result = change()
        let now = lists
        let a = was.first { $0.id == id }, b = now.first { $0.id == id }
        let made = now.filter { n in !was.contains { $0.id == n.id } }.map(\.id)
        let deleted = was.filter { w in w.alive && now.first { $0.id == w.id }?.alive == false }.map(\.id)
        let old = Set(a?.songs.map(\.key) ?? [])
        let added = made.contains(id) ? [] : (b?.songs ?? []).filter { !old.contains($0.key) }.map(\.key)
        let before = (a?.songs ?? []).filter { s in b?.songs.first { $0.key == s.key }.map { $0 != s } ?? false }
        let step = UndoStep(at: nowMs(), kind: kind, label: label, listId: id, added: added, before: before, name: a?.name == b?.name ? nil : a?.name,
                            sources: a?.sources == b?.sources ? nil : a?.sources, merges: a?.merges == b?.merges ? nil : a?.merges, deleted: deleted, made: made)
        if !added.isEmpty || !before.isEmpty || !made.isEmpty || !deleted.isEmpty || step.name != nil || step.sources != nil { log.push(step) }
        return result
    }

    /// Takes a change back. Songs that came in are taken out; altered ones are as they were.
    func revert(_ step: UndoStep) {
        let now = nowMs()
        let lost: Set<String> = step.sources.map { old in Set((list(step.listId)?.sources ?? []).map(\.key).filter { k in !old.contains { $0.key == k } }) } ?? []
        let before = Dictionary(step.before.map { ($0.key, $0) }) { a, _ in a }, out = Set(step.added)
        replaceAll(lists.map { p in
            var q = p
            if p.id == step.listId, !step.made.contains(p.id) {
                if let n = step.name { q.name = n; q.updatedAt = now }
                if let s = step.sources { q.sources = s }
                if let m = step.merges { q.merges = m }
                q.songs = q.songs.map { s in
                    if let b = before[s.key] { return b }
                    // What came in with it, and what was read since from a source that goes with it.
                    if out.contains(s.key) || (!s.from.isEmpty && s.from.isSubset(of: lost)) { var x = s; x.deletedAt = max(now, s.addedAt); x.from = []; return x }
                    return s
                }
            }
            if step.deleted.contains(p.id) { q.deletedAt = 0; q.updatedAt = now }
            if step.made.contains(p.id) { q.deletedAt = now + 1 }
            return q
        }, notify: true)
    }

    /// 已删除, without what is here again (a living list with all its sources, or the same by name and
    /// nine in ten songs); of alike deleted ones only the last stays.
    func trash(_ all: [GsPlaylist]? = nil) -> [GsPlaylist] {
        let all = all ?? lists
        func songs(_ l: GsPlaylist) -> Set<String> { Set(l.songs.filter { $0.addedAt > $0.deletedAt || $0.deletedAt >= l.deletedAt }.map(\.key)) }
        func stem(_ s: String) -> Substring { var x = Substring(s); while x.last?.isNumber == true { x = x.dropLast() }; return x }
        func same(_ a: GsPlaylist, _ b: GsPlaylist) -> Bool {
            if !a.sources.isEmpty, Set(a.sources.map(\.key)).isSubset(of: Set(b.sources.map(\.key))) { return true }
            if stem(a.name) != stem(b.name) { return false }
            let x = songs(a), y = songs(b)
            if x.isEmpty || y.isEmpty { return x.isEmpty && y.isEmpty && a.name == b.name }
            let lo = Double(min(x.count, y.count)), hi = Double(max(x.count, y.count))
            return Double(x.intersection(y).count) >= 0.9 * lo && lo >= 0.8 * hi
        }
        let here = all.filter(\.alive)
        var out: [GsPlaylist] = []
        for l in all.filter({ !$0.alive }).sorted(by: { $0.deletedAt > $1.deletedAt }) where !here.contains(where: { same(l, $0) }) && !out.contains(where: { same(l, $0) || same($0, l) }) { out.append(l) }
        return out
    }

    /// A name not in use: the name itself, else with 1, 2, 3… after it.
    func freeName(_ name: String) -> String {
        let used = Set(live.map(\.name))
        if !used.contains(name) { return name }
        var n = 1
        while used.contains("\(name)\(n)") { n += 1 }
        return "\(name)\(n)"
    }

    /// A source's playlist as a list of its own beside the others.
    @discardableResult func restoreAsNew(_ src: PlSource, _ songs: [GsSong]) -> String {
        let now = nowMs(), id = freshId("r")
        var seen: Set<String> = [], s = src
        s.readAt = now
        s.count = songs.count
        let these = songs.filter { seen.insert($0.key).inserted }.enumerated().map { i, x in var y = x; y.addedAt = now - i; y.deletedAt = 0; y.from = [src.key]; return y }
        replaceAll(lists + [GsPlaylist(id: id, name: freeName(src.name), createdAt: now, updatedAt: now, songs: these, sources: [s])], notify: true)
        return id
    }

    struct SplitOff { var id: String, taken: Int, shared: Int }

    /// Takes a source out of a merged list again: the songs only it brought leave, and its playlist is there
    /// again (the one merged away when still kept, else a new one).
    func splitOff(_ listId: String, _ src: PlSource, _ songs: [GsSong]) -> SplitOff {
        let now = nowMs(), keys = Set(songs.map(\.key))
        let ids = Set(songs.flatMap { s in s.ids.filter { $0.key != "import" }.map { "\($0.key):\($0.value)" } })
        func inSource(_ s: GsSong) -> Bool { s.from.contains(src.key) || keys.contains(s.key) || s.ids.contains { ids.contains("\($0.key):\($0.value)") } }
        guard let merged = list(listId) else { return SplitOff(id: "", taken: 0, shared: 0) }
        let others = Set(merged.sources.filter { $0.key != src.key }.map(\.key))
        var taken = 0, shared = 0
        edit(listId) { p in
            p.songs = p.songs.map { s in
                guard s.alive, inSource(s) else { return s }
                var x = s
                if !s.from.isDisjoint(with: others) || (s.from.isEmpty && src.url.isEmpty) { shared += 1; x.from.remove(src.key) }
                else { taken += 1; x.deletedAt = max(now, s.addedAt); x.from = [] }
                return x
            }
            p.sources.removeAll { $0.key == src.key }
            p.merges.removeAll { $0.name == src.name }
        }
        if let kept = lists.first(where: { $0.id != listId && !$0.alive && $0.sources.count == 1 && $0.sources[0].key == src.key }) {
            restore(kept.id)
            pull(kept.id, kept.sources[0], songs, drop: false)
            return SplitOff(id: kept.id, taken: taken, shared: shared)
        }
        return SplitOff(id: restoreAsNew(src, songs), taken: taken, shared: shared)
    }

    func contains(_ id: String, _ song: Song) -> Bool { list(id)?.songs.contains { $0.key == GsSong.key(song.title, song.artist) && $0.alive } ?? false }

    func add(_ id: String, _ song: Song) {
        edit(id) { p in
            let fresh = GsSong.of(song)
            var merged = fresh
            if let old = p.songs.first(where: { $0.key == fresh.key }) { merged = old; merged.addedAt = fresh.addedAt; merged.ids.merge(fresh.ids) { $1 } }
            p.songs = p.songs.filter { $0.key != fresh.key } + [merged]
        }
    }

    /// Songs on top, in their order. Songs already there keep their place and gain ids; removed ones stay
    /// removed unless `revive`. How many were new.
    @discardableResult func addAll(_ id: String, _ songs: [GsSong], revive: Bool = false) -> Int {
        var fresh = 0
        edit(id) { p in
            var keys = p.songs.map(\.key), by = Dictionary(p.songs.map { ($0.key, $0) }) { a, _ in a }
            for s in songs {
                guard var old = by[s.key] else { fresh += 1; by[s.key] = s; keys.append(s.key); continue }
                old.ids.merge(s.ids) { $1 }
                if revive, !old.alive { old.addedAt = s.addedAt } else { old.from.formUnion(s.from) }
                by[s.key] = old
            }
            p.songs = keys.compactMap { by[$0] }
        }
        return fresh
    }

    func remove(_ id: String, _ key: String) { edit(id) { p in p.songs = p.songs.map { var s = $0; if s.key == key { s.deletedAt = nowMs() }; return s } } }

    /// Remembers ids found while matching, so the next play needs no search.
    func rememberIds(_ found: [String: [String: String]]) {
        if found.isEmpty { return }
        replaceAll(lists.map { p in var q = p; q.songs = q.songs.map { s in var x = s; if let f = found[s.key] { x.ids.merge(f) { $1 } }; return x }; return q }, notify: true)
    }
}
