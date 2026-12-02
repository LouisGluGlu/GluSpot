import Foundation

extension NeteaseApi {
    func playlistTrackIds(_ id: String) async throws -> Set<String> {
        Set(try ok(await client.request("/api/v6/playlist/detail", ["id": id, "n": 100_000, "s": 8])).obj("playlist").list("trackIds").map { "\($0.int("id"))" })
    }

    func setInPlaylist(_ id: String, _ songs: [String], add: Bool) async throws {
        if songs.isEmpty { return }
        func send(_ ids: [String]) async throws -> Json {
            try await client.request("/api/playlist/manipulate/tracks", ["op": add ? "add" : "del", "pid": id, "trackIds": "[" + ids.joined(separator: ",") + "]", "imme": "true"])
        }
        let first = try await send(songs)
        _ = try ok(first.int("code") == 512 ? await send(songs + songs) : first)
    }

    func renamePlaylist(_ id: String, _ name: String) async throws { _ = try ok(await client.request("/api/playlist/update/name", ["id": id, "name": name])) }
    func deletePlaylist(_ id: String) async throws { _ = try ok(await client.request("/api/playlist/remove", ["ids": "[\(id)]"], .weapi)) }
}

/// What may be done to a platform's own playlist when the one here changes (Android PlatformSync.kt).
enum Follow: String, CaseIterable {
    case add, remove, merge, rename, delete, pullRemove
    var label: String { ["跟随添加", "跟随移除", "跟随合并", "跟随改名", "允许删除平台歌单", "平台移除的歌，这里也移除"][Self.allCases.firstIndex(of: self)!] }
}

/// Changes here taken back to the platforms. Off until the user turns it on, platform by platform; only the
/// signed-in user's own playlists are written to, and a platform only gets songs it has itself.
@MainActor
final class PlatformSync {
    /// The user's own playlists (PlSource.key), true for 我喜欢 (never renamed or deleted).
    var owned: [String: Bool] = [:]
    private let defaults = UserDefaults.standard
    let api: NeteaseApi
    let qq: QqMusic
    init(api: NeteaseApi, qq: QqMusic) { self.api = api; self.qq = qq }

    /// What a platform's interfaces allow (nil: allowed, else why not).
    static func blocked(_ platform: String, _ f: Follow) -> String? {
        if platform == "netease" || f == .pullRemove { return nil }
        if platform == "qq" { return f == .rename ? "QQ 音乐改名要连同整套资料一起提交，没有验证过，暂不开放" : nil }
        return "只能读取公开歌单，没有可用的写入接口"
    }
    func allowed(_ p: String, _ f: Follow) -> Bool { Self.blocked(p, f) == nil && defaults.bool(forKey: "sync.\(p).\(f.rawValue)") }
    func allow(_ p: String, _ f: Follow, _ on: Bool) { defaults.set(on, forKey: "sync.\(p).\(f.rawValue)") }

    /// 0 只读, 1 同步歌曲 (added, removed, merged), 2 完全同步 (names, deletions, removals there too).
    func level(_ p: String) -> Int {
        if allowed(p, .delete) || allowed(p, .pullRemove) || allowed(p, .rename) { return 2 }
        return allowed(p, .add) || allowed(p, .remove) || allowed(p, .merge) ? 1 : 0
    }
    func setLevel(_ p: String, _ n: Int) {
        for f in Follow.allCases where Self.blocked(p, f) == nil { allow(p, f, n >= ([.add, .remove, .merge].contains(f) ? 1 : 2)) }
    }

    func targets(_ list: GsPlaylist, _ f: Follow) -> [PlSource] {
        list.sources.filter { owned[$0.key] != nil && allowed($0.platform, f) && !(owned[$0.key] == true && (f == .rename || f == .delete)) }
    }

    struct Outcome { var source: PlSource, done: Int, missing: [String], error = "" }

    /// A song's id for the write calls of `platform`; nil when the platform doesn't have it.
    func id(on platform: String, _ s: GsSong) async -> String? {
        if let id = s.ids[platform] { return platform == "qq" ? (QqSong.number(id).isEmpty ? nil : QqSong.number(id)) : id }
        let song = Song(id: "", title: s.title, artist: s.artist, album: s.album, artworkUrl: "", durationMs: s.durationMs, playable: nil)
        if platform == "qq" { return await qq.twin(song).map(QqSong.number).flatMap { $0.isEmpty ? nil : $0 } }
        return await LyricService(api: api).neteaseTwin(song)
    }

    private func present(_ src: PlSource) async throws -> Set<String> {
        src.platform == "qq" ? Set(try await qq.playlistTracks(src.id).map { QqSong.number($0.id) }) : try await api.playlistTrackIds(src.id)
    }

    /// Adds songs to (or takes them out of) the platform playlists `list` comes from, where `f` is allowed.
    func songs(_ list: GsPlaylist, _ songs: [GsSong], add: Bool, _ f: Follow) async -> [Outcome] {
        var out: [Outcome] = []
        for src in targets(list, f) {
            var found: [(GsSong, String?)] = []
            for s in songs { found.append((s, await id(on: src.platform, s))) }
            let missing = found.filter { $0.1 == nil }.map(\.0.title)
            do {
                let have = try await present(src)
                var seen: Set<String> = []
                let ids = found.compactMap(\.1).filter { seen.insert($0).inserted && have.contains($0) != add }
                // Oldest first, so the platform ends up in the same order as here.
                for part in stride(from: 0, to: ids.count, by: 100).map({ Array(ids.reversed()[$0..<min($0 + 100, ids.count)]) }) {
                    if src.platform == "qq" { try await qq.setInPlaylist(src.id, part, add: add) }
                    else if owned[src.key] == true, part.count <= 20 { for i in part { try await api.like(i, add) } }
                    else { try await api.setInPlaylist(src.id, part, add: add) }
                }
                out.append(Outcome(source: src, done: ids.count, missing: add ? missing : []))
            } catch { out.append(Outcome(source: src, done: 0, missing: missing, error: error.localizedDescription)) }
        }
        return out
    }

    func rename(_ list: GsPlaylist, _ name: String) async -> [Outcome] {
        var out: [Outcome] = []
        for src in targets(list, .rename) {
            do { try await api.renamePlaylist(src.id, name); out.append(Outcome(source: src, done: 1, missing: [])) }
            catch { out.append(Outcome(source: src, done: 0, missing: [], error: error.localizedDescription)) }
        }
        return out
    }

    /// Deletes the platform's own playlist; asked for each time, cannot be undone here.
    func delete(_ src: PlSource) async -> Outcome {
        guard owned[src.key] == false, allowed(src.platform, .delete) else { return Outcome(source: src, done: 0, missing: [], error: "没有权限") }
        do {
            if src.platform == "qq" { try await qq.deletePlaylist(src.id) } else { try await api.deletePlaylist(src.id) }
            return Outcome(source: src, done: 1, missing: [])
        } catch { return Outcome(source: src, done: 0, missing: [], error: error.localizedDescription) }
    }

    static func name(_ p: String) -> String {
        ["netease": "网易云音乐", "qq": "QQ 音乐", "soda": "汽水音乐", "kugou": "酷狗音乐", "kuwo": "酷我音乐", "apple": "Apple Music", "spotify": "Spotify", "file": "文件"][p] ?? "本地"
    }

    static func say(_ list: [Outcome], _ verb: String) -> String {
        list.map { o in
            "\(name(o.source.platform))「\(o.source.name)」：" + (!o.error.isEmpty ? "失败，\(o.error)"
                : !o.missing.isEmpty ? "\(verb) \(o.done) 首，\(o.missing.count) 首该平台无音源（\(o.missing.prefix(3).joined(separator: "、"))\(o.missing.count > 3 ? "…" : "")）"
                : "\(verb) \(o.done) 首")
        }.joined(separator: "\n")
    }
}

/// GluSpot playlists on the user's own WebDAV (e.g. 坚果云): <address>/GluSpot/playlists.json. A sync
/// downloads it, merges it with the phone's copy (nothing either side has is lost) and uploads the result.
/// The password stays in the keychain.
@MainActor
enum WebDav {
    static var address: String { get { UserDefaults.standard.string(forKey: "webdav.address") ?? "" } set { UserDefaults.standard.set(newValue.trimmed, forKey: "webdav.address") } }
    static var user: String { get { UserDefaults.standard.string(forKey: "webdav.user") ?? "" } set { UserDefaults.standard.set(newValue.trimmed, forKey: "webdav.user") } }
    static var password: String {
        get { SecureStore.read("webdav").map { String(decoding: $0, as: UTF8.self) } ?? "" }
        set { if newValue.isEmpty { SecureStore.delete("webdav") } else { SecureStore.write("webdav", Data(newValue.utf8)) } }
    }
    static var configured: Bool { address.hasPrefix("https://") || address.hasPrefix("http://") }
    static var last: String { get { UserDefaults.standard.string(forKey: "webdav.last") ?? "" } set { UserDefaults.standard.set(newValue, forKey: "webdav.last") } }

    private struct Failed: LocalizedError { var errorDescription: String? }

    static func sync(_ store: GsStore) async -> String {
        guard configured, let folder = URL(string: address.hasSuffix("/") ? address : address + "/")?.appending(path: "GluSpot/") else { last = "未设置 WebDAV"; return last }
        let file = folder.appending(path: "playlists.json")
        let auth = "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
        func request(_ url: URL, _ method: String, _ body: Data? = nil) async throws -> (Data, Int) {
            var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
            r.httpMethod = method
            r.setValue(auth, forHTTPHeaderField: "Authorization")
            if let body { r.httpBody = body; r.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type") }
            let (d, resp) = try await URLSession.shared.data(for: r)
            return (d, (resp as? HTTPURLResponse)?.statusCode ?? 0)
        }
        do {
            let (d, code) = try await request(file, "GET")
            var remote: [GsPlaylist] = []
            switch code {
            case 200: remote = GsDocument.fromJson(String(decoding: d, as: UTF8.self))
            case 404:
                // First sync: make the folder (405: it is already there).
                let m = try await request(folder, "MKCOL").1
                if ![201, 405].contains(m), !(200..<300).contains(m) { throw Failed(errorDescription: "无法创建 GluSpot 文件夹（\(m)）") }
            case 401, 403: throw Failed(errorDescription: "账号或应用密码不对（\(code)）")
            default: throw Failed(errorDescription: "WebDAV 读取失败（\(code)）")
            }
            let merged = GsDocument.merge(store.lists, remote)
            store.replaceAll(merged)
            let put = try await request(file, "PUT", Data(GsDocument.toJson(merged).utf8)).1
            if !(200..<300).contains(put) { throw Failed(errorDescription: "WebDAV 写入失败（\(put)）") }
            let alive = merged.filter(\.alive)
            last = "已同步 · \(alive.count) 个歌单 · \(alive.reduce(0) { $0 + $1.liveSongs.count }) 首 · " + Date().formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        } catch { last = "同步失败：" + error.localizedDescription }
        return last
    }
}
