import Foundation
import SwiftUI

/// A roaming style NetEase offers (Android Roaming).
struct RoamMode: Equatable, Identifiable, Sendable {
    var id: String, label: String, mode: String, sub = ""
    static let netease = [
        RoamMode(id: "DEFAULT", label: "默认", mode: "DEFAULT"), RoamMode(id: "FAMILIAR", label: "熟悉", mode: "FAMILIAR"),
        RoamMode(id: "EXPLORE", label: "尝鲜", mode: "EXPLORE"), RoamMode(id: "EXERCISE", label: "运动", mode: "SCENE_RCMD", sub: "EXERCISE"),
        RoamMode(id: "FOCUS", label: "专注", mode: "SCENE_RCMD", sub: "FOCUS"), RoamMode(id: "SLEEP_HELP", label: "助眠", mode: "SCENE_RCMD", sub: "SLEEP_HELP"),
        RoamMode(id: "RELAX", label: "放松", mode: "SCENE_RCMD", sub: "RELAX"), RoamMode(id: "NIGHT_EMO", label: "深夜 emo", mode: "SCENE_RCMD", sub: "NIGHT_EMO"),
    ]
    static func of(_ id: String) -> RoamMode { netease.first { $0.id == id } ?? netease[0] }
}

/// One block of the home page. `account` is "netease:<uid>" or "local".
struct HomeSection: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case daily, fm, recommended, playlist, recent, again, qqRoam, songChart, artistChart }
    var kind: Kind, account: String
    var ref = "", title = "", art = ""
    /// row (covers stacked sideways) or grid (opens downwards).
    var layout = "row"
    var w = 4, h = 2
    var id: String { "\(kind.rawValue):\(account):\(ref)" }
    var list: Bool { [.recommended, .recent, .again].contains(kind) }
    var name: String {
        switch kind {
        case .daily: "每日推荐"
        case .fm: "网易云漫游"
        case .qqRoam: "QQ 音乐漫游"
        case .songChart: "歌曲排行榜"
        case .artistChart: "歌手排行榜"
        case .recommended: "推荐歌单"
        case .recent: "最近播放"
        case .again: "再听一次"
        case .playlist: "歌单 · " + title
        }
    }
}

/// Packing like iOS's Control Center: each block takes the highest free place (leftmost on a tie) for its
/// width, in the page's order.
enum BlockPacking {
    /// Every width the grid has, up to four rows tall; a single column stays at most two tall.
    static let tallest = 4
    static func spans(cols: Int) -> [(w: Int, h: Int)] {
        (1...tallest).flatMap { h in (1...max(1, cols)).compactMap { w in w == 1 && h > 2 ? nil : (w, h) } }
    }
    struct Item { var w: Int, height: Double, column: Int? = nil }

    static func place(_ items: [Item], cols: Int, gap: Double) -> (spots: [(col: Int, top: Double)], height: Double) {
        var sky = [Double](repeating: 0, count: cols)
        var out: [(col: Int, top: Double)] = []
        for i in items {
            let w = min(cols, max(1, i.w))
            var best = (col: 0, top: Double.infinity)
            let pinned = i.column.map { min(cols - w, max(0, $0)) }
            for x in (pinned ?? 0)...(pinned ?? (cols - w)) {
                let top = sky[x..<(x + w)].max() ?? 0
                if top < best.top - 0.5 { best = (col: x, top: top) }
            }
            for c in best.col..<(best.col + w) { sky[c] = best.top + i.height + gap }
            out.append(best)
        }
        return (out, max(0, (sky.max() ?? 0) - gap))
    }

    /// The size a pulled corner has reached: it commits 30 % into the next cell and goes back as easily.
    static func next(_ current: Int, _ pulled: Double) -> Int {
        var n = current
        while pulled > Double(n) + 0.3 { n += 1 }
        while n > 1, pulled < Double(n - 1) + 0.25 { n -= 1 }
        return n
    }

    static func nearest(_ w: Int, _ h: Int, cols: Int, current: (w: Int, h: Int)) -> (w: Int, h: Int) {
        func cost(_ s: (w: Int, h: Int)) -> Int {
            let sw = min(cols, s.w)
            return abs(sw - w) * 10 + abs(s.h - h) * 10 + (sw == current.w && s.h == current.h ? 1 : 0)
        }
        let best = spans(cols: cols).min { cost($0) < cost($1) } ?? current
        return (min(cols, best.w), best.h)
    }
}

/// Where a cover `d` places from the centre of a stack stands: x in cover widths, turn in degrees, scale.
struct StackPose: Equatable {
    var x: Double, turn: Double, scale: Double
    init(_ d: Double) {
        let n = min(1, abs(d)), f = min(9, max(0, abs(d) - 1)), s: Double = d < 0 ? -1 : d > 0 ? 1 : 0
        x = s * (n * 0.56 + 0.30 * f / (1 + 0.12 * f))
        turn = -s * (n * 18 + min(1, f) * 34)
        scale = 1 - 0.14 * n - 0.05 * min(5, f)
    }
}

extension AppModel {
    var accountKey: String { "netease:" + (account?.userId ?? "") }
    var qqKey: String { "qq:" + (qqAccount?.userId ?? "") }

    var defaultSections: [HomeSection] {
        var out: [HomeSection] = []
        if account != nil {
            out = [HomeSection(kind: .daily, account: accountKey), HomeSection(kind: .fm, account: accountKey), HomeSection(kind: .recommended, account: accountKey)]
        }
        if qqAccount != nil { out.append(HomeSection(kind: .qqRoam, account: qqKey, w: 2, h: 2)) }
        return out + [HomeSection(kind: .recent, account: "local"), HomeSection(kind: .again, account: "local")]
    }

    /// Blocks of a signed-out account stay saved but hidden.
    var liveSections: [HomeSection] { sections.filter { $0.account == "local" || $0.account == accountKey || (qqAccount != nil && $0.account == qqKey) } }

    var addableSections: [HomeSection] {
        var seen = Set(sections.map(\.id)), out: [HomeSection] = []
        for s in defaultSections + [HomeSection(kind: .songChart, account: "local"), HomeSection(kind: .artistChart, account: "local")]
            + playlists.map({ HomeSection(kind: .playlist, account: accountKey, ref: $0.id, title: $0.title, art: $0.artworkUrl, w: 2, h: 2) })
            + qqPlaylists.map({ HomeSection(kind: .playlist, account: qqKey, ref: $0.id, title: $0.title, art: $0.artworkUrl, w: 2, h: 2) })
            where seen.insert(s.id).inserted { out.append(s) }
        return out
    }

    /// A signed-in account's own blocks join the page once.
    func adoptSections() {
        let key = "home.adopted." + accountKey + (qqAccount == nil ? "" : "+" + qqKey)
        let fresh = sections.isEmpty || !UserDefaults.standard.bool(forKey: key)
        guard fresh else { return }
        let have = Set(sections.map(\.id))
        let new = defaultSections.filter { !have.contains($0.id) }
        sections = new.filter { $0.account != "local" } + sections + new.filter { $0.account == "local" }
        UserDefaults.standard.set(true, forKey: key)
    }

    func move(_ from: String, onto to: String) {
        guard let i = sections.firstIndex(where: { $0.id == from }), let j = sections.firstIndex(where: { $0.id == to }), i != j else { return }
        let s = sections.remove(at: i)
        sections.insert(s, at: j)
    }

    func change(_ id: String, _ edit: (inout HomeSection) -> Void) {
        if let i = sections.firstIndex(where: { $0.id == id }) { edit(&sections[i]) }
    }

    func pinned(_ playlist: String) -> Bool { sections.contains { $0.kind == .playlist && $0.ref == playlist } }

    func togglePin(_ p: Playlist) {
        if pinned(p.id) { sections.removeAll { $0.kind == .playlist && $0.ref == p.id } }
        else { sections.append(HomeSection(kind: .playlist, account: QqSong.isQq(p.id) ? qqKey : accountKey, ref: p.id, title: p.title, art: p.artworkUrl, w: 2, h: 2)) }
    }

    /// 换一批: other picks for you and what is hot, leaving out what is shown.
    func shuffleRecommended() async {
        if recommendedLoading { return }
        recommendedLoading = true
        defer { recommendedLoading = false }
        var seen = Set(recommended.map(\.id)), pool: [Playlist] = []
        let picks = (try? await api.personalizedPlaylists()) ?? []
        let hot = (try? await api.hotPlaylists(offset: .random(in: 0..<15) * 30)) ?? []
        for p in picks + hot.shuffled() where seen.insert(p.id).inserted { pool.append(p) }
        if !pool.isEmpty { recommended = Array(pool.prefix(30)) }
    }

    func playQqRoam() async {
        do {
            let songs = try await qq.roam()
            if songs.isEmpty { error = "QQ 音乐漫游暂时无法获取歌曲"; return }
            let qq = qq
            player.playRoam(songs) { (try? await qq.roam()) ?? [] }
        } catch { report(error) }
    }

    /// The next roaming songs, fetched ahead: their covers are on the card and a tap plays exactly them.
    func prefetchRoam() async {
        guard account != nil, roamNext.isEmpty || Date().timeIntervalSince(roamAt) > 1800 else { return }
        if let songs = try? await roamBatch(), !songs.isEmpty { roamNext = songs; roamAt = Date() }
    }

    func playRoam() async {
        guard account != nil else { loginOpen = true; return }
        var songs = Date().timeIntervalSince(roamAt) < 1800 ? roamNext : []
        roamNext = []
        do {
            if songs.isEmpty { songs = try await roamBatch() }
            if songs.isEmpty { return }
            player.playRoam(songs) { [weak self] in (try? await self?.roamBatch()) ?? [] }
        } catch { report(error) }
    }
}
