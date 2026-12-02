import SwiftUI
import Observation

/// What 排行榜 shows, and what it has read (kept while the app runs).
@MainActor @Observable
final class ChartsData {
    var kind = "songs"
    var song = "hot"
    var region = 1
    var sort = "all"
    private(set) var songs: [String: [ChartSong]] = [:]
    private(set) var artists: [Int: [MergedArtist]] = [:]
    @ObservationIgnored private var asked: Set<String> = []

    func load(_ model: AppModel) async { if kind == "songs" { await loadSongs(model, song) } else { await loadArtists(model, region) } }

    func loadSongs(_ model: AppModel, _ id: String) async {
        guard songs[id] == nil, asked.insert(id).inserted else { return }
        defer { asked.remove(id) }
        let def = Charts.of(id), api = model.api
        @Sendable func netease() async -> [Song] { guard let x = def.netease else { return [] }; return Array(((try? await api.playlistTracks("\(x)")) ?? []).prefix(100)) }
        @Sendable func qq() async -> [Song] { guard let x = def.qq else { return [] }; return await MoreSearch.qqTop(x) }
        @Sendable func kugou() async -> [Song] { guard let x = def.kugou else { return [] }; return await MoreSearch.kugouTop(x) }
        async let n = netease()
        async let q = qq()
        async let k = kugou()
        let lists = await [(name: "netease", songs: n), (name: "qq", songs: q), (name: "kugou", songs: k)]
        songs[id] = Charts.merge(lists, signedIn: model.signedIn)
    }

    func loadArtists(_ model: AppModel, _ r: Int) async {
        guard artists[r] == nil, asked.insert("\(r)").inserted else { return }
        defer { asked.remove("\(r)") }
        let api = model.api
        async let n = (try? await api.artistChart(r)) ?? []
        async let q = MoreSearch.qqSingers(r)
        async let k = MoreSearch.kugouSingers(r)
        let lists = await [(name: "netease", list: n), (name: "qq", list: q), (name: "kugou", list: k)]
        artists[r] = Charts.merge(lists.filter { !$0.list.isEmpty })
    }

    var shownSongs: [ChartSong]? { songs[song].map { l in sort == "all" ? l : l.filter { $0.ranks[sort] != nil }.sorted { ($0.ranks[sort] ?? 0) < ($1.ranks[sort] ?? 0) } } }
    var shownArtists: [MergedArtist]? {
        artists[region].map { l in Array((sort == "all" ? l : l.filter { $0.ranks[sort] != nil }.sorted { ($0.ranks[sort] ?? 0) < ($1.ranks[sort] ?? 0) }).prefix(100)) }
    }
}
