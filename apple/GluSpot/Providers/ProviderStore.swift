import Foundation
import Observation

/// 自定义音源: the provider scripts the user added, in the order they put them, and 音源智能匹配 — finding a
/// song none of the platforms plays among them (docs/custom-source-provider-6.54.md).
@MainActor @Observable
final class ProviderStore {
    struct Entry: Codable, Equatable, Identifiable {
        var manifest: ProviderManifest
        var sha256: String
        var enabled = true
        /// Where it came from: 粘贴, a file name, or the address it was downloaded from once.
        var origin: String
        var addedAt: Double
        var id: String { manifest.id }
    }

    struct Status: Equatable {
        var failures = 0
        var lastError = ""
        var account: String?
        var paused: Bool { failures >= ProviderStore.pauseAfter }
    }

    /// One candidate a provider found for a song, and how sure the match is.
    struct Option: Equatable, Identifiable, Sendable {
        var provider: String, providerName: String, candidate: SourceMatch.Candidate, score: Double, order: Int
        var id: String { provider + "\t" + candidate.id }
    }

    struct Failure: LocalizedError { var errorDescription: String? }

    nonisolated static let pauseAfter = 5
    static let searchSeconds = 8.0, resolveSeconds = 10.0, loginSeconds = 15.0
    nonisolated static let sourceLimit = 1 << 20

    private(set) var entries: [Entry] = []
    private(set) var status: [String: Status] = [:]
    private(set) var log: [String] = []
    /// 音源智能匹配. Off until the user has read and accepted what it means.
    var smartMatch = UserDefaults.standard.bool(forKey: "sourceMatch") { didSet { UserDefaults.standard.set(smartMatch, forKey: "sourceMatch") } }
    var consented = UserDefaults.standard.bool(forKey: "sourceMatch.consented") { didSet { UserDefaults.standard.set(consented, forKey: "sourceMatch.consented") } }

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var engines: [String: Task<ProviderEngine, Error>] = [:]
    @ObservationIgnored private var found: [String: (at: Date, options: [Option])] = [:]
    @ObservationIgnored private var picks = UserDefaults.standard.dictionary(forKey: "sourceMatch.picks") as? [String: String] ?? [:]

    init(folder: URL = .applicationSupportDirectory.appending(path: "Providers")) {
        self.folder = folder
        entries = (try? Data(contentsOf: folder.appending(path: "providers.json"))).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    var active: [Entry] { entries.filter { $0.enabled && !(status[$0.id]?.paused ?? false) } }

    func entry(_ id: String) -> Entry? { entries.first { $0.id == id } }

    // MARK: adding and changing

    /// The script's manifest, after checking it loads in the sandbox and has search() and resolve().
    func inspect(_ source: String) async throws -> ProviderManifest {
        guard source.utf8.count <= Self.sourceLimit else { throw Failure(errorDescription: "脚本超过 1MB") }
        let m = try ProviderManifest.parse(source)
        let engine = try await Task.detached { try ProviderEngine(source: source, manifest: m, host: ProviderHost(manifest: m, log: { _ in })) }.value
        for f in ["search", "resolve"] where !(await engine.has(f)) { throw Failure(errorDescription: "脚本没有导出 \(f)()") }
        return m
    }

    /// Keeps a script the user confirmed (a new one, or a new version of one they have: its storage stays).
    func save(_ source: String, origin: String) async throws -> Entry {
        let m = try await inspect(source)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(source.utf8).write(to: file(m.id), options: [.atomic, .completeFileProtection])
        let e = Entry(manifest: m, sha256: ProviderManifest.sha256(source), enabled: entry(m.id)?.enabled ?? true, origin: origin, addedAt: Date().timeIntervalSince1970)
        if let i = entries.firstIndex(where: { $0.id == m.id }) { entries[i] = e } else { entries.append(e) }
        forgetRuntime(m.id)
        status[m.id] = nil
        persist()
        note(m.id, "已保存 \(m.version.isEmpty ? "" : "v\(m.version) ")· SHA-256 \(e.sha256.prefix(12))…")
        return e
    }

    /// Removes the script, its storage and its session.
    func remove(_ id: String) {
        entries.removeAll { $0.id == id }
        forgetRuntime(id)
        status[id] = nil
        try? FileManager.default.removeItem(at: file(id))
        ProviderHost.forget(id)
        picks = picks.filter { !$0.value.hasPrefix(id + "\t") }
        UserDefaults.standard.set(picks, forKey: "sourceMatch.picks")
        persist()
    }

    func setEnabled(_ id: String, _ on: Bool) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].enabled = on
        if on { status[id]?.failures = 0 }
        found = [:]
        persist()
    }

    func move(from: IndexSet, to: Int) {
        entries.move(fromOffsets: from, toOffset: to)
        found = [:]
        persist()
    }

    func source(_ id: String) -> String? { (try? Data(contentsOf: file(id))).map { String(decoding: $0, as: UTF8.self) } }

    /// A script from an address, read once (it is never fetched again by itself).
    nonisolated static func download(_ url: URL) async throws -> String {
        guard url.scheme?.lowercased() == "https" else { throw Failure(errorDescription: "只支持 https 地址") }
        let (data, response) = try await URLSession(configuration: .ephemeral).data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure(errorDescription: "下载失败") }
        guard data.count <= sourceLimit else { throw Failure(errorDescription: "脚本超过 1MB") }
        return String(decoding: data, as: UTF8.self)
    }

    func clearLog() { log = [] }

    // MARK: calling

    private func file(_ id: String) -> URL { folder.appending(path: "\(id).js") }

    private func persist() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(entries) { try? d.write(to: folder.appending(path: "providers.json"), options: .atomic) }
    }

    private func forgetRuntime(_ id: String) {
        engines[id]?.cancel()
        engines[id] = nil
        found = found.filter { !$0.value.options.contains { $0.provider == id } }
    }

    private func note(_ id: String, _ line: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        log.append("\(f.string(from: Date())) [\(id)] \(ProviderHost.clean(line))")
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }

    private func engine(_ e: Entry) async throws -> ProviderEngine {
        if let t = engines[e.id] { return try await t.value }
        guard let source = source(e.id) else { throw Failure(errorDescription: "脚本文件不见了") }
        guard ProviderManifest.sha256(source) == e.sha256 else { throw Failure(errorDescription: "脚本文件和保存时不一致，请重新添加") }
        let id = e.id, m = e.manifest
        let t = Task.detached {
            try ProviderEngine(source: source, manifest: m, host: ProviderHost(manifest: m) { [weak self] line in
                Task { @MainActor in self?.note(id, line) }
            })
        }
        engines[id] = t
        do { return try await t.value } catch { engines[id] = nil; throw error }
    }

    /// One call into a provider; five failures in a row pause it until the app is next started.
    func run(_ id: String, _ function: String, _ argument: Any, seconds: Double) async throws -> Any {
        guard let e = entry(id) else { throw Failure(errorDescription: "没有这个音源") }
        if status[id]?.paused == true { throw Failure(errorDescription: "\(e.manifest.name) 连续失败，已暂停") }
        do {
            let engine = try await engine(e)
            let answer = try await engine.call(function, .init(value: argument), seconds: seconds)
            status[id, default: Status()].failures = 0
            return answer.value
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            var s = status[id, default: Status()]
            s.failures += 1
            s.lastError = "\(function)：\(error.localizedDescription)"
            status[id] = s
            note(id, s.lastError)
            if s.paused { note(id, "连续失败 \(Self.pauseAfter) 次，本次运行期间暂停") }
            throw error
        }
    }

    /// `search()`: at most 30 candidates.
    func search(_ id: String, title: String, artist: String, album: String = "", durationMs: Int = 0, keyword: String = "") async throws -> [SourceMatch.Candidate] {
        let q: [String: Any] = ["title": title, "artist": artist, "album": album, "durationMs": durationMs, "keyword": keyword.isEmpty ? "\(title) \(artist)".trimmed : keyword]
        let r = try await run(id, "search", q, seconds: Self.searchSeconds)
        guard let list = r as? [Any] else { throw Failure(errorDescription: "search() 应返回数组") }
        return list.prefix(30).compactMap { ($0 as? [String: Any]).flatMap(Self.candidate) }
    }

    nonisolated static func candidate(_ o: [String: Any]) -> SourceMatch.Candidate? {
        let id = o["id"].map { "\($0)" } ?? ""
        guard !id.isEmpty, let title = o["title"] as? String, !title.isEmpty else { return nil }
        let signals = o["signals"] as? [String: Any] ?? [:]
        return SourceMatch.Candidate(id: id, title: title, artist: o["artist"] as? String ?? "", album: o["album"] as? String ?? "",
                                     durationMs: (o["durationMs"] as? NSNumber)?.intValue ?? 0, plays: (signals["plays"] as? NSNumber)?.intValue ?? 0,
                                     category: signals["category"] as? String ?? "", official: signals["official"] as? Bool ?? false)
    }

    /// `resolve()` at the quality wanted, as something the player can open.
    func resolve(_ id: String, track: String, level: String) async throws -> AudioStream {
        guard let e = entry(id) else { throw Failure(errorDescription: "没有这个音源") }
        let r = try await run(id, "resolve", ["id": track, "quality": Self.providerQuality(level)], seconds: Self.resolveSeconds)
        guard let o = r as? [String: Any] else { throw Failure(errorDescription: "resolve() 应返回对象") }
        return try Self.stream(o, e.manifest)
    }

    nonisolated static func stream(_ o: [String: Any], _ m: ProviderManifest) throws -> AudioStream {
        guard let text = o["url"] as? String, let url = URL(string: text), let scheme = url.scheme?.lowercased() else {
            throw Failure(errorDescription: "resolve() 没有给出地址")
        }
        // https anywhere; http only to an address on the local network the manifest declared.
        guard scheme == "https" || (scheme == "http" && m.allows(url)) else { throw Failure(errorDescription: "播放地址必须是 https") }
        let quality = (o["quality"] as? String).flatMap { ProviderManifest.qualityOrder.contains($0) ? $0 : nil } ?? "standard"
        var headers: [String: String] = [:]
        for (k, v) in o["headers"] as? [String: Any] ?? [:] { headers[k] = "\(v)" }
        var s = AudioStream(url: url, level: quality, bitrate: (o["bitrate"] as? NSNumber)?.intValue ?? 0, type: (o["format"] as? String ?? "").lowercased(), trial: false)
        s.via = m.name
        s.headers = headers
        s.provider = m.id
        return s
    }

    /// The four provider levels, for the eight the 音质 menu offers.
    nonisolated static func providerQuality(_ level: String) -> String {
        switch level {
        case "standard", "higher": "standard"
        case "exhigh": "exhigh"
        case "lossless": "lossless"
        default: "hires"
        }
    }
    nonisolated static func tier(_ quality: String) -> Int { ProviderManifest.qualityOrder.firstIndex(of: quality) ?? 0 }

    func login(_ id: String, _ input: [String: Any]) async throws -> [String: Any] {
        let r = try await run(id, "login", input, seconds: Self.loginSeconds)
        return r as? [String: Any] ?? [:]
    }

    func refreshAccount(_ id: String) async {
        guard entry(id)?.manifest.exports("account") == true else { return }
        let r = try? await run(id, "account", NSNull(), seconds: Self.searchSeconds)
        status[id, default: Status()].account = (r as? [String: Any])?["name"] as? String
    }

    // MARK: 音源智能匹配

    /// Imported songs a provider can play: `ext:<provider>:<track>`, or a prefix a provider claims ("kg:bv").
    func owner(_ songId: String) -> (provider: String, track: String)? {
        if songId.hasPrefix("ext:") {
            let rest = songId.dropFirst(4)
            guard let colon = rest.firstIndex(of: ":") else { return nil }
            return (String(rest[..<colon]), String(rest[rest.index(after: colon)...]))
        }
        guard let e = entries.first(where: { e in e.enabled && e.manifest.claims.contains { songId.hasPrefix($0) } }) else { return nil }
        return (e.id, songId)
    }

    nonisolated static func isImported(_ songId: String) -> Bool { songId.hasPrefix("ext:") || songId.hasPrefix("kg:bv") }

    /// The source for a song imported from a provider.
    func imported(_ song: Song, level: String) async throws -> AudioStream {
        guard let (p, t) = owner(song.id), entry(p) != nil else {
            throw NcmError(code: "provider", message: song.id.hasPrefix("ext:") ? "音源已移除" : "需要添加对应的自定义音源")
        }
        return try await resolve(p, track: t, level: level)
    }

    /// The candidates for a song, searched once in 90 minutes.
    func options(_ song: Song) async -> [Option] {
        if let f = found[song.id], Date().timeIntervalSince(f.at) < 90 * 60 { return f.options }
        let want = SourceMatch.Song(title: song.title, artist: song.artist, durationMs: song.durationMs)
        let list = active.filter { $0.manifest.exports("search") }
        var all: [Option] = []
        await withTaskGroup(of: [Option].self) { group in
            for (order, e) in list.enumerated() {
                group.addTask { @MainActor in
                    guard let found = try? await self.search(e.id, title: song.title, artist: song.artist, album: song.album, durationMs: song.durationMs) else { return [] }
                    return SourceMatch.ranked(want, found).prefix(3).map { Option(provider: e.id, providerName: e.manifest.name, candidate: $0.candidate, score: $0.score, order: order) }
                }
            }
            for await o in group { all += o }
        }
        all.sort { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
        if !Task.isCancelled { found[song.id] = (Date(), all) }
        return all
    }

    /// The best source the providers have for a song none of the platforms plays in full, or nil.
    func match(_ song: Song, level: String) async -> AudioStream? {
        guard smartMatch, consented, !active.isEmpty, !song.title.isEmpty else { return nil }
        let options = await options(song)
        guard !options.isEmpty, !Task.isCancelled else { return nil }
        // The one the user picked from the menu for this song, while it is still found.
        if let chosen = picks[song.id], let o = options.first(where: { $0.id == chosen }),
           let s = try? await resolve(o.provider, track: o.candidate.id, level: level) { return s }
        let wanted = Self.tier(Self.providerQuality(level))
        var offers: [(SourceMatch.Offer, AudioStream)] = []
        await withTaskGroup(of: (SourceMatch.Offer, AudioStream)?.self) { group in
            for o in options.prefix(3) {
                group.addTask { @MainActor in
                    guard let s = try? await self.resolve(o.provider, track: o.candidate.id, level: level) else { return nil }
                    return (SourceMatch.Offer(quality: Self.tier(s.level), score: o.score, order: o.order), s)
                }
            }
            for await x in group { if let x { offers.append(x) } }
        }
        return offers.min { SourceMatch.prefer($0.0, $1.0, wanted: wanted) }?.1
    }

    /// The candidates the player's source menu lists for the song playing, and which one is playing.
    func choices(_ songId: String) -> [Option] { found[songId]?.options ?? [] }
    func picked(_ songId: String) -> String? { picks[songId] }

    func pick(_ songId: String, _ option: Option) {
        picks[songId] = option.id
        if picks.count > 500 { picks.removeValue(forKey: picks.keys.first { $0 != songId } ?? "") }
        UserDefaults.standard.set(picks, forKey: "sourceMatch.picks")
    }

    /// A provider's answer for the 测试 box: its candidates and the scores they would get.
    func test(_ id: String, title: String, artist: String) async throws -> [(candidate: SourceMatch.Candidate, score: Double)] {
        let found = try await search(id, title: title, artist: artist, keyword: "\(title) \(artist)".trimmed)
        let want = SourceMatch.Song(title: title, artist: artist, durationMs: 0)
        return found.map { (candidate: $0, score: SourceMatch.score(want, $0)) }
    }
}

extension ProviderManifest {
    func exports(_ function: String) -> Bool { capabilities.isEmpty ? ["search", "resolve"].contains(function) : capabilities.contains(function) }
}
