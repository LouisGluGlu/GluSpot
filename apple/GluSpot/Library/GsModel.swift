import Foundation

/// GluSpot's own playlists on the app: every platform playlist is one, read when it is first needed, and
/// changes go back to the platforms where the user allowed it (Android AppViewModel, 平台歌单 → 本地).
extension AppModel {
    static let gsPrefix = "gs:"
    var gsLists: [GsPlaylist] { gs.live.filter { $0.id != GsStore.favorites || !$0.liveSongs.isEmpty } }
    func listName(_ id: String) -> String { gs.list(id)?.name ?? "" }

    func toast(_ t: String) { error = t }

    /// Every playlist of the signed-in accounts is one here.
    func mirrorPlatforms() {
        let ne = playlists.enumerated().map { i, p in (PlSource(platform: "netease", id: p.id, name: p.title, art: p.artworkUrl, count: p.trackCount), p.owned ? i == 0 : nil) }
        let q = qqPlaylists.map { p in (PlSource(platform: "qq", id: p.id, name: p.title, art: p.artworkUrl, count: p.trackCount), p.owned ? p.id == QqMusic.liked : nil) }
        sync.owned = Dictionary((ne + q).compactMap { s, liked in liked.map { (s.key, $0) } }) { a, _ in a }
        gs.mirror((ne + q).map(\.0))
    }

    /// Reads the account sources of a list; the new songs' keys.
    @discardableResult func pullSources(_ id: String) async -> [String] {
        guard let l = gs.list(id) else { return [] }
        var added: [String] = []
        for src in l.sources where src.url.isEmpty {
            if src.platform == "netease" ? account == nil : src.platform == "qq" ? qqAccount == nil : true { continue }
            guard let songs = try? await (src.platform == "qq" ? qq.playlistTracks(src.id) : api.playlistTracks(src.id)) else { continue }
            // Nothing at all is more likely a refusal than an emptied playlist.
            if songs.isEmpty, src.count > 0 { continue }
            added += gs.pull(id, src, songs.map { GsSong.of($0) }, drop: sync.allowed(src.platform, .pullRemove)).added
        }
        return added
    }

    /// GluSpot songs as playable songs: a known id as is, else searched on a signed-in platform and remembered.
    func resolve(_ id: String) async -> [Song] {
        guard let list = gs.list(id) else { return [] }
        let platforms = (account == nil ? [] : ["netease"]) + (qqAccount == nil ? [] : ["qq"])
        var found: [String: [String: String]] = [:], out: [Song] = []
        let lyrics = LyricService(api: api)
        for s in list.liveSongs {
            var id = platforms.lazy.compactMap { s.ids[$0] }.first
            if id == nil, s.ids["import"] == nil {
                let probe = Song(id: "", title: s.title, artist: s.artist, album: s.album, artworkUrl: "", durationMs: s.durationMs, playable: nil)
                for p in platforms where id == nil {
                    id = p == "netease" ? await lyrics.neteaseTwin(probe) : await qq.twin(probe)
                    if let id { found[s.key] = [p: id] }
                }
            }
            if let i = id ?? s.ids.values.first { out.append(Song(id: i, title: s.title, artist: s.artist, album: s.album, artworkUrl: s.art, durationMs: s.durationMs, playable: nil)) }
        }
        gs.rememberIds(found)
        return out
    }

    /// Runs a change so that it can be taken back (撤回).
    @discardableResult func noted<T>(_ kind: String, _ id: String, _ label: String, _ change: () -> T) -> T { gs.recorded(undo, kind, id, label, change) }

    /// Takes back the newest `n` changes.
    @discardableResult func takeBack(_ n: Int = 1) -> [UndoStep] {
        var out: [UndoStep] = []
        let had = Set(gsLists.map(\.id))
        for _ in 0..<n { guard let st = undo.pop() else { break }; if let o = st.order { plOrder = o } else { gs.revert(st) }; out.append(st) }
        // The lists that came back keep their place empty until the page has flown them in.
        let back = gsLists.map(\.id).filter { !had.contains($0) }
        if !back.isEmpty {
            let r = Returning(ids: back)
            returning = r
            // Nobody to fly them (the page was gone): they just show.
            Task { try? await Task.sleep(for: .seconds(5)); if returning?.id == r.id { returning = nil } }
        }
        return out
    }

    /// Songs added here go to the platforms the list comes from, where allowed.
    func follow(_ listId: String, _ songs: [GsSong], add: Bool) {
        guard let l = gs.list(listId), !songs.isEmpty else { return }
        let f: Follow = add ? .add : .remove
        if sync.targets(l, f).isEmpty { return }
        Task { toast(PlatformSync.say(await sync.songs(l, songs, add: add, f), add ? "已同步添加" : "已同步移除")) }
    }

    @discardableResult func createGs(_ name: String) -> String { noted("create", "", "新建「\(name)」") { gs.create(name) } }

    func renameGs(_ id: String, _ name: String) {
        guard let l = gs.list(id) else { return }
        noted("rename", id, "「\(l.name)」改名为「\(name)」") { gs.rename(id, name) }
        Task {
            let r = await sync.rename(l, name)
            if !r.isEmpty { toast(r.allSatisfy { $0.error.isEmpty } ? "平台上的歌单也已改名" : PlatformSync.say(r, "改名")) }
        }
    }

    /// The platform playlists that may go along with a list (asked about each time).
    func deletableSources(_ id: String) -> [PlSource] { gs.list(id).map { sync.targets($0, .delete) } ?? [] }
    func deleteGs(_ id: String) { noted("delete", id, "删除「\(listName(id))」") { gs.delete(id) } }
    func deleteOnPlatforms(_ sources: [PlSource]) {
        Task {
            var r: [PlatformSync.Outcome] = []
            for s in sources { r.append(await sync.delete(s)) }
            toast(r.map { "\(PlatformSync.name($0.source.platform))「\($0.source.name)」" + ($0.error.isEmpty ? "已删除" : "没有删除：\($0.error)") }.joined(separator: "\n"))
            await refresh()
        }
    }

    func mergeTargets(_ id: String) -> [PlSource] { gs.list(id).map { sync.targets($0, .merge) } ?? [] }

    /// Pours one list into another (both read first), and the new songs into the target's platform playlists where 跟随合并 is on.
    func mergeLists(_ a: String, into b: String, remove: Bool) async {
        guard let target = gs.list(b) else { return }
        for id in [a, b] where gs.list(id)?.sources.contains(where: { $0.url.isEmpty && $0.readAt == 0 }) == true { await pullSources(id) }
        let m = noted("merge", b, "把「\(listName(a))」并入「\(target.name)」") { gs.merge(a, into: b, remove: remove) }
        toast("已并入「\(target.name)」，新增 \(m.added.count) 首" + (m.same > 0 ? "，\(m.same) 首相同已合为一首" : ""))
        if !m.added.isEmpty, !sync.targets(target, .merge).isEmpty {
            let r = await sync.songs(target, m.added, add: true, .merge)
            syncReport = (PlatformSync.say(r, "已添加"), r.flatMap { o in o.missing.map { "\(PlatformSync.name(o.source.platform))：\($0)" } })
        }
    }

    /// A platform playlist out of a merged list: as it is now, else as last read. `split`: taken out of it.
    func restorePlatform(_ listId: String, _ src: PlSource, split: Bool) async -> String {
        guard let l = gs.list(listId) else { return "" }
        var read: [GsSong]?
        if src.url.isEmpty, src.platform == "qq" ? qqAccount != nil : account != nil {
            read = (try? await (src.platform == "qq" ? qq.playlistTracks(src.id) : api.playlistTracks(src.id)))?.map { GsSong.of($0) }
            if read?.isEmpty == true { read = nil }
        }
        let songs = read ?? l.songs.filter { $0.from.contains(src.key) }
        if songs.isEmpty { return "读不到「\(src.name)」，本地也没有它的记录" }
        let how = read == nil ? "（平台读不到，按上次的记录）" : ""
        if split {
            let r = noted("split", listId, "从「\(l.name)」拆出「\(src.name)」") { gs.splitOff(listId, src, songs) }
            return "已拆出「\(listName(r.id))」\(songs.count) 首\(how)，「\(l.name)」移出 \(r.taken) 首" + (r.shared > 0 ? "，\(r.shared) 首别处也有，保留" : "")
        }
        let id = noted("restore", "", "恢复了「\(src.name)」") { gs.restoreAsNew(src, songs) }
        return "已新增「\(listName(id))」\(songs.count) 首\(how)"
    }

    // MARK: 加入歌单

    struct Target: Identifiable, Hashable { var key: String, platform: String, name: String, playlistId: String; var id: String { key } }

    /// Every playlist of the user's own on a platform (我喜欢 first).
    func targets(_ platform: String) -> [Target] {
        switch platform {
        case "gluspot": return gs.live.map { Target(key: "gs:\($0.id)", platform: platform, name: $0.name, playlistId: $0.id) }
        case "netease":
            guard account != nil else { return [] }
            let own = playlists.filter(\.owned)
            return [Target(key: "netease:liked", platform: platform, name: "我喜欢的音乐", playlistId: own.first?.id ?? "")] + own.dropFirst().map { Target(key: "netease:\($0.id)", platform: platform, name: $0.title, playlistId: $0.id) }
        case "qq":
            guard qqAccount != nil else { return [] }
            return qqPlaylists.filter(\.owned).map { Target(key: "qq:\($0.id)", platform: platform, name: $0.title, playlistId: $0.id) }.sorted { a, _ in a.playlistId == QqMusic.liked }
        default: return []
        }
    }

    /// Adds songs to a playlist on any platform (songs from another platform are matched by title, artist and length).
    func add(_ songs: [Song], to t: Target) async {
        let songs = songs.filter { !Dj.isVoice($0.id) }
        if songs.isEmpty { return }
        if t.platform == "gluspot" {
            let new = songs.filter { !gs.contains(t.playlistId, $0) }, now = nowMs()
            noted("add", t.playlistId, "加入「\(t.name)」\(new.count) 首") { gs.addAll(t.playlistId, new.enumerated().map { GsSong.of($0.element, at: now - $0.offset) }, revive: true) }
            follow(t.playlistId, new.map { GsSong.of($0) }, add: true)
            toast("已加入「\(t.name)」\(songs.count) 首")
            return
        }
        var ids: [String] = []
        for s in songs {
            if let i = await sync.id(on: t.platform, GsSong.of(s)), !ids.contains(i) { ids.append(i) }
        }
        do {
            if t.key == "netease:liked" { for i in ids { try await api.like(i, true) } }
            else if t.platform == "netease" { try await api.setInPlaylist(t.playlistId, ids, add: true) }
            else { try await qq.setInPlaylist(t.playlistId, ids, add: true) }
        } catch { toast("没有加进「\(t.name)」：" + error.localizedDescription); return }
        // The list here that comes from it gets them too.
        let key = "\(t.platform):\(t.key == "netease:liked" ? t.playlistId : t.playlistId)"
        if let l = gs.live.first(where: { $0.sources.contains { $0.key == key } }) {
            let now = nowMs()
            gs.addAll(l.id, songs.enumerated().map { var g = GsSong.of($0.element, at: now - $0.offset); g.from = [key]; return g }, revive: true)
        }
        let missing = songs.count - ids.count
        toast("已加入「\(t.name)」\(ids.count) 首" + (missing > 0 ? "，\(missing) 首在\(t.platform == "qq" ? "QQ 音乐" : "网易云")找不到" : ""))
    }

    /// Takes songs out of a GluSpot list (and its platforms where 跟随移除 is on).
    func remove(_ songs: [Song], from id: String) {
        guard let l = gs.list(id) else { return }
        let gone = songs.compactMap { x in l.songs.first { $0.key == GsSong.key(x.title, x.artist) } }
        noted("remove", id, "从「\(l.name)」删除 \(songs.count) 首") { for s in songs { gs.remove(id, GsSong.key(s.title, s.artist)) } }
        follow(id, gone, add: false)
        toast("已删除 \(songs.count) 首")
    }

    func syncWebDav() async {
        if syncing { return }
        syncing = true
        syncStatus = await WebDav.sync(gs)
        syncing = false
    }
}
