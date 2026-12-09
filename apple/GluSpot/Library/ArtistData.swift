import SwiftUI
import Observation

/// An artist's page: NetEase's profile, hot songs merged with QQ's, albums, MVs and bio, shown as they arrive.
@MainActor @Observable
final class ArtistData {
    let name: String
    var info: ArtistInfo?
    var head: ArtistHead?
    var songs: [Song] = []
    var albums: [Album] = []
    var mvs: [Mv] = []
    /// What the header plays: the first page of MVs; later ones never restart it.
    var reel: [Mv] = []
    var bio = ""
    var loading = true
    var more = true
    var loadingMore = false
    @ObservationIgnored private(set) var id: Int?
    @ObservationIgnored private var next = 0
    @ObservationIgnored private var started: Task<Void, Never>?
    @ObservationIgnored let made = Date()

    init(_ name: String, _ id: Int?) { self.name = name; self.id = id }

    /// The first of a song's artists ("A / B" → "A").
    static func main(_ line: String) -> String { line.split(whereSeparator: { "/,、&".contains($0) }).first.map { String($0).trimmed } ?? "" }

    var names: Set<String> { Set(([name] + (info.map { [$0.name] + $0.alias } ?? [])).map(SourceMatch.norm).filter { !$0.isEmpty }) }

    /// Runs once, whatever becomes of the page that asked.
    func load(_ model: AppModel) { if started == nil { started = Task { await fetch(model) } } }

    private func fetch(_ model: AppModel) async {
        let api = model.api, n = name, key = SourceMatch.norm(n), signedIn = model.signedIn
        async let qqFound = model.qq.search(n)
        if id == nil {
            let found = (try? await api.searchArtists(n)) ?? []
            id = (found.first { SourceMatch.norm($0.name) == key || $0.alias.contains { SourceMatch.norm($0) == key } } ?? found.first)?.id
        }
        func merged(_ hot: [Song], _ qq: [Song], _ names: Set<String>) -> [Song] {
            let theirs = qq.filter { $0.artist.split(whereSeparator: { "/,、&".contains($0) }).contains { names.contains(SourceMatch.norm(Hans.of(String($0)))) } }
            return MoreSearch.merge([(name: "netease", songs: hot), (name: "qq", songs: theirs)], signedIn: signedIn).map(\.song)
        }
        guard let id else {
            songs = merged([], await qqFound, [key])
            loading = false
            more = false
            return
        }
        Task { albums = (try? await api.artistAlbums(id)) ?? [] }
        Task { bio = (try? await api.artistIntro(id)) ?? "" }
        Task { head = try? await api.artistHead(id) }
        // MVs come only from NetEase's own catalogue, and only for someone signed in to it.
        if signedIn.contains("netease") { Task {
            var offset = 0
            while offset < 400, let page = try? await api.artistMvs(id, offset: offset) {
                var seen = Set(mvs.map(\.id))
                mvs += page.mvs.filter { seen.insert($0.id).inserted }
                if offset == 0 { reel = mvs }
                offset += page.mvs.count
                if !page.more || page.mvs.isEmpty { break }
            }
        } }
        let detail = try? await api.artist(id)
        withAnimation(.appleSmooth) {
            info = detail?.info
            songs = detail?.hot ?? []
            loading = false
        }
        let all = merged(detail?.hot ?? [], await qqFound, Set([n, detail?.info.name ?? ""].map(SourceMatch.norm).filter { !$0.isEmpty }))
        let have = Set(all.map(\.id) + (detail?.hot ?? []).map(\.id))
        songs = all + songs.filter { !have.contains($0.id) }
    }

    /// The rest of the artist's songs, a page at a time.
    func loadMore(_ api: NeteaseApi) async {
        guard let id, !loading, !loadingMore, more else { return }
        loadingMore = true
        defer { loadingMore = false }
        guard let page = try? await api.artistSongs(id, offset: next) else { more = false; return }
        var have = Set(songs.map(\.id))
        songs += page.songs.filter { have.insert($0.id).inserted }
        next += page.songs.count
        more = page.more && !page.songs.isEmpty
    }
}
