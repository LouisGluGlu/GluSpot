import Foundation

/// Traditional to Simplified Chinese.
enum Hans {
    static func of(_ s: String) -> String { s.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? s }
}

/// Names compared across platforms, and which 自定义音源 candidate is the song (generalised from Android
/// SourceMatch.kt: same title, artist, length and version rules, same 70 point bar).
enum SourceMatch {
    static let accept = 70.0
    struct Song: Equatable, Sendable { var title: String, artist: String, durationMs: Int }
    /// One search answer. `artist` may be a real artist line or, for upload sites, the uploader; `plays`,
    /// `category` and `official` are the provider's `signals`.
    struct Candidate: Equatable, Sendable {
        var id: String, title: String, artist: String, album = "", durationMs: Int, plays = 0, category = "", official = false
    }

    private static let otherVersions = ["翻唱", "cover", "伴奏", "纯音乐", "钢琴", "吉他", "教程", "教学", "弹唱", "live", "现场", "演唱会", "remix", "混音",
        "dj", "加速", "降速", "慢速", "0.8x", "1.2x", "1.5x", "片段", "reaction", "循环", "小时", "改编", "鬼畜", "卡拉ok",
        "ktv", "女声版", "男声版", "8d", "抖音版", "乐器", "口琴", "古筝", "二胡", "唢呐", "八音盒", "nightcore"]
    private static let good = ["hi-res", "hires", "无损", "官方", "音频", "高音质", "mv"]
    private static let brackets = Rx(#"[(（\[【].*?[)）\]】]"#)

    private static func folded(_ s: String) -> String { s.precomposedStringWithCompatibilityMapping.lowercased() }
    /// NFKC, lower case, letters and digits only (Chinese kept).
    static func norm(_ s: String) -> String { folded(s).filter { $0.isLetter || $0.isNumber } }

    /// The title without (feat. …), (Live) and the like.
    static func coreTitle(_ title: String) -> String {
        let t = brackets.replace(title, "").trimmed
        return t.isEmpty ? title : t
    }

    static func names(_ line: String) -> [String] {
        line.split(whereSeparator: { "/,，、&;".contains($0) }).map { norm(String($0)) }.filter { !$0.isEmpty }
    }

    /// Characters of `a` found in `b` in order, as a share of `a`.
    static func overlap(_ a: String, _ b: String) -> Double {
        if a.isEmpty || b.isEmpty { return 0 }
        let x = Array(a), y = Array(b)
        var dp = [Int](repeating: 0, count: y.count + 1)
        for c in x {
            var prev = 0
            for j in y.indices {
                let t = dp[j + 1]
                dp[j + 1] = c == y[j] ? prev + 1 : max(dp[j + 1], dp[j])
                prev = t
            }
        }
        return Double(dp[y.count]) / Double(x.count)
    }

    static func score(_ song: Song, _ v: Candidate) -> Double {
        let title = norm(coreTitle(song.title)), vt = norm(v.title), author = norm(Hans.of(v.artist))
        var s = 0.0
        if !title.isEmpty, vt.contains(title) || norm(Hans.of(v.title)).contains(title) { s += 40 } else {
            let o = overlap(title, vt)
            if o < 0.6 { return -.infinity }
            s += 30 * o
        }
        // A known artist must show up, or a cover with the same name and length would pass.
        let who = names(Hans.of(song.artist)), hans = norm(Hans.of(v.title)), theirs = Set(names(Hans.of(v.artist)))
        let seen = who.contains { vt.contains($0) || hans.contains($0) || author.contains($0) }
        if !who.isEmpty, !seen { return -.infinity }
        if seen { s += 25 }
        if who.contains(author) || who.contains(where: theirs.contains) { s += 10 }
        if song.durationMs > 0, v.durationMs > 0 {
            let d = Double(abs(song.durationMs - v.durationMs)) / 1000
            s += d <= 8 ? 25 : d <= 20 ? 15 : d <= 45 ? 5 : Double(v.durationMs) > Double(song.durationMs) * 2.2 ? 0 : -35
        }
        let raw = folded(v.title), own = folded(song.title)
        s -= min(60, 25 * Double(otherVersions.filter { raw.contains($0) && !own.contains($0) }.count))
        if v.category.contains("音乐") || v.category.lowercased().contains("mv") || v.category.contains("演奏") { s += 5 }
        s += min(9, 3 * Double(good.filter { raw.contains($0) }.count + (v.official ? 1 : 0)))
        return s + min(10, 2 * log10(Double(max(0, v.plays)) + 1))
    }

    /// The confident candidates, best first.
    static func ranked(_ song: Song, _ candidates: [Candidate]) -> [(candidate: Candidate, score: Double)] {
        var seen: Set<String> = []
        return candidates.filter { seen.insert($0.id).inserted }.map { (candidate: $0, score: score(song, $0)) }.filter { $0.score >= accept }
            .sorted { $0.score > $1.score }
    }
    static func best(_ song: Song, _ candidates: [Candidate]) -> Candidate? { ranked(song, candidates).first?.candidate }

    /// Which resolved source plays: the quality asked for (or the best below it when none reach it), then
    /// the match score, then the order the user gave the providers.
    struct Offer: Equatable, Sendable { var quality: Int, score: Double, order: Int }
    static func prefer(_ a: Offer, _ b: Offer, wanted: Int) -> Bool {
        let ra = a.quality >= wanted, rb = b.quality >= wanted
        if ra != rb { return ra }
        if !ra, a.quality != b.quality { return a.quality > b.quality }
        if a.score != b.score { return a.score > b.score }
        return a.order < b.order
    }
}

/// How sure it is that two descriptions are the same recording, 0...100 (Android TrackMatch.kt; the shape of
/// the score follows spotDL's matcher, MIT).
enum TrackMatch {
    static let exact = 86, likely = 72
    private static let words = ["live", "现场", "remix", "cover", "翻唱", "翻自", "伴奏", "instrumental", "acoustic", "demo", "karaoke", "8d",
        "加速", "降速", "slowed", "sped up", "reverb", "dj", "钢琴", "piano", "吉他", "八音盒", "铃声", "片段", "男声", "女声", "粤语", "国语"]
    private static let feat = Rx(#"\s+(feat|ft)\.?\s.*$"#, .caseInsensitive), dash = Rx(#"\s+[-–—]\s+.*$"#), paren = Rx(#"[(（].*?[)）]"#)

    private static func clean(_ s: String) -> String { SourceMatch.norm(Hans.of(s)) }

    static func core(_ title: String) -> String {
        let t = dash.replace(feat.replace(SourceMatch.coreTitle(title), ""), "").trimmed
        return t.isEmpty ? title : t
    }

    static func ratio(_ a: String, _ b: String) -> Int {
        if a == b { return 100 }
        if a.isEmpty || b.isEmpty { return 0 }
        let x = Array(a), y = Array(b)
        var prev = Array(0...y.count)
        for i in 1...x.count {
            var cur = [i] + [Int](repeating: 0, count: y.count)
            for j in 1...y.count { cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1)) }
            prev = cur
        }
        return 100 - 100 * prev[y.count] / max(x.count, y.count)
    }

    static func names(_ line: String) -> [String] {
        Hans.of(line).split(whereSeparator: { "/,，、&;".contains($0) }).map { SourceMatch.norm(paren.replace(String($0), "")) }.filter { !$0.isEmpty }
    }

    /// The same singer, for playing a song as its copy on another platform: one name the same, or one holding the
    /// other with nothing Chinese besides (G.E.M.邓紫棋 and 邓紫棋, not 田馥甄的小迷妹 and 田馥甄).
    static func sameSinger(_ a: String, _ b: String) -> Bool {
        if a.trimmed.isEmpty || b.trimmed.isEmpty { return true }
        func holds(_ p: String, _ q: String) -> Bool {
            q.count >= 2 && p.contains(q) && !p.replacingOccurrences(of: q, with: "").unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) }
        }
        let y = names(b)
        return names(a).contains { p in y.contains { p == $0 || holds(p, $0) || holds($0, p) } }
    }

    /// The same version: the same version words and "…版" (稻香 is not 稻香(治愈版), 晴天 not 晴天 (Live)).
    static func sameVersion(_ title: String, _ title2: String) -> Bool { MoreSearch.tags(title) == MoreSearch.tags(title2) }

    static func versions(_ title: String) -> Set<String> {
        let t = title.lowercased()
        return Set(words.filter { v in
            guard v.allSatisfy({ ("a"..."z").contains($0) || $0 == " " }) else { return t.contains(v) }
            return Rx("(?<![a-z])" + NSRegularExpression.escapedPattern(for: v) + "(?![a-z])").matches(t)
        })
    }

    static func score(_ title: String, _ artist: String, _ ms: Int, _ t2: String, _ a2: String, _ ms2: Int) -> Int {
        let name = max(ratio(clean(title), clean(t2)), ratio(clean(core(title)), clean(core(t2))) - 2)
        let other = 18 * versions(Hans.of(title)).symmetricDifference(versions(Hans.of(t2))).count
        let x = names(artist), y = names(a2)
        func pair(_ p: String, _ q: String) -> Int {
            p == q ? 100 : min(p.count, q.count) >= 2 && (p.contains(q) || q.contains(p)) ? 92 : ratio(p, q)
        }
        let who = x.isEmpty || y.isEmpty ? 78 : x.flatMap { p in y.map { pair(p, $0) } }.max() ?? 0
        if name < 60 || who < 60 { return 0 }
        let time = ms <= 0 || ms2 <= 0 ? 82 : 100 * exp(-0.1 * max(0, Double(abs(ms - ms2)) / 1000 - 3))
        if time < 20 { return 0 }
        return min(100, max(0, Int(0.45 * Double(name) + 0.35 * Double(who) + 0.20 * time) - other))
    }
}
