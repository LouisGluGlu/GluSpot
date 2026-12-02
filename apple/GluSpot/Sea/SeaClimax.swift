import Foundation

/// Where the colour change lands: the first full chorus (Android SeaClimax.kt).
enum SeaClimax {
    static let agreeMs = 3000
    struct Line: Equatable { var ms: Int; var text: String }
    struct Section: Equatable { var pickMs: Int, headMs: Int, endMs: Int, unbroken: Bool }

    private static let credit = Rx(#"^\s*(?:produced|written|composed|arranged|mixed|mastered|engineered|assistant|recorded|photography|lyrics?|music|vocals?|programming|作词|作曲|编曲|制作|混音|母带|录音|和声|监制|出品|发行|词|曲)\b|\bby\b.*\b(?:at|and)\b|[:：]"#, .caseInsensitive)
    private static let brackets = Rx(#"[(\[（【「『].*?[)\]）】」』]"#)
    private static let word = Rx(#"[\p{L}\p{N}]+"#)
    private static let fillerRun = Rx("^(?:la|na|oh|da|woo|hey)+$")
    private static let filler = Set("oh ooh oooh ah ahh yeah yea la na hey woo woah whoa uh huh mm mmm hmm ha baby da ay eh ohh yeh ya".components(separatedBy: " "))

    static func normal(_ text: String) -> String {
        let folded = text.precomposedStringWithCompatibilityMapping.lowercased()
        let words = word.all(brackets.replace(folded, " ")).map { $0.groups[0] }
        return words.allSatisfy { filler.contains($0) || fillerRun.matches($0) } ? "" : words.joined()
    }

    static func lyricLines(_ lines: [Line]) -> [Line] {
        lines.filter { !credit.matches($0.text) }.map { Line(ms: $0.ms, text: normal($0.text)) }
            .filter { $0.text.count >= 2 }.sorted { $0.ms < $1.ms }
    }

    private static func bigrams(_ t: String) -> Set<String> {
        let c = Array(t)
        return c.count < 2 ? [t] : Set((0..<(c.count - 1)).map { String(c[$0...($0 + 1)]) })
    }

    static func alike(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let lo = min(a.count, b.count), hi = max(a.count, b.count)
        if lo < 4 || Double(hi) > 1.6 * Double(lo) { return false }
        let x = bigrams(a), y = bigrams(b)
        return 2.0 * Double(x.intersection(y).count) / Double(x.count + y.count) >= 0.72
    }

    /// Groups of repeated line blocks, each a list of line ranges.
    static func repeatedBlocks(_ texts: [String]) -> [[Range<Int>]] {
        let n = texts.count
        if n < 4 { return [] }
        let none = [Bool](repeating: false, count: n + 2)
        var same = [[Bool]](repeating: none, count: n + 2)
        var run = [[Bool]](repeating: none, count: n)
        var starts = run
        for i in 0..<n {
            for j in 0..<n where j > i && alike(texts[i], texts[j]) {
                same[i + 1][j + 1] = true
                same[j + 1][i + 1] = true
            }
        }
        for i in 0..<n { for j in 0..<n { run[i][j] = same[i + 1][j + 1] && (same[i][j] || same[i + 2][j + 2]) } }
        for i in 0..<n { for j in 0..<n { starts[i][j] = run[i][j] && !(i > 0 && j > 0 && run[i - 1][j - 1]) } }
        var blocks: [Range<Int>] = []
        var first = -1
        for i in 0...n {
            let repeated = i < n && run[i].contains(true)
            let boundary = !repeated || (first >= 0 && starts[i].contains(true))
            if first >= 0, boundary { blocks.append(first..<i); first = -1 }
            if repeated, first < 0 { first = i }
        }
        var owner = [Int](repeating: -1, count: n)
        for (b, r) in blocks.enumerated() { for k in r { owner[k] = b } }
        var parent = Array(blocks.indices)
        func root(_ x: Int) -> Int {
            var b = x
            while parent[b] != b { b = parent[b] }
            return b
        }
        for i in 0..<n {
            for j in 0..<n where run[i][j] && owner[i] >= 0 && owner[j] >= 0 {
                let a = root(owner[i]), b = root(owner[j])
                parent[a] = b
            }
        }
        var order: [Int] = []
        var groups: [Int: [Range<Int>]] = [:]
        for (b, r) in blocks.enumerated() {
            let key = root(b)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(r)
        }
        var out: [[Range<Int>]] = []
        for key in order {
            // Blocks were found in order, so each group's members already are.
            var merged: [Range<Int>] = []
            for m in groups[key] ?? [] {
                guard let last = merged.last else { merged.append(m); continue }
                let touching = m.lowerBound == last.upperBound
                let repeats = last.contains { r in m.contains { c in run[r][c] } }
                if m.lowerBound < last.upperBound || (touching && !repeats) {
                    merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, m.upperBound)
                } else { merged.append(m) }
            }
            if merged.count >= 2 { out.append(merged) }
        }
        return out
    }

    private struct Block { var lo: Int, hi: Int, group: Int }
    private struct Pair: Hashable { var a: Int, b: Int }

    static func lyricSection(_ lines: [Line], durationMs: Int) -> Section? {
        let sung = lyricLines(lines)
        var blocks: [Block] = []
        for (g, ranges) in repeatedBlocks(sung.map(\.text)).enumerated() {
            for r in ranges { blocks.append(Block(lo: r.lowerBound, hi: r.upperBound, group: g)) }
        }
        blocks.sort { ($0.lo, $0.hi, $0.group) < ($1.lo, $1.hi, $1.group) }
        var count: [Int: Int] = [:], follow: [Pair: Int] = [:]
        for b in blocks { count[b.group, default: 0] += 1 }
        for (a, b) in zip(blocks, blocks.dropFirst()) where a.group != b.group && b.lo - a.hi <= 1 {
            follow[Pair(a: a.group, b: b.group), default: 0] += 1
        }
        var linked: Set<Pair> = []
        for (pair, times) in follow where times >= 2 && Double(times) >= 0.75 * Double(count[pair.a] ?? 0) { linked.insert(pair) }
        var occurrences: [[Block]] = []
        for b in blocks {
            if let cur = occurrences.last, let end = cur.last, b.lo - end.hi <= 1,
               linked.contains(Pair(a: end.group, b: b.group)), !cur.contains(where: { $0.group == b.group }) {
                occurrences[occurrences.count - 1].append(b)
            } else { occurrences.append([b]) }
        }
        var order: [Int] = []
        var sections: [Int: [[Block]]] = [:]
        for o in occurrences {
            if sections[o[0].group] == nil { order.append(o[0].group) }
            sections[o[0].group, default: []].append(o)
        }
        let latest = durationMs > 0 ? Int(Double(durationMs) * 0.75) : Int.max
        var best: [Block]?, bestCover = 0
        for key in order {
            let section = sections[key] ?? []
            if section.count < 2 { continue }
            var inside = [Bool](repeating: false, count: sung.count)
            for o in section { for k in o[0].lo..<o[o.count - 1].hi { inside[k] = true } }
            var cover = inside.filter { $0 }.count
            let found = section.first { o in
                let lo = o[0].lo, at = sung[lo].ms
                return (0..<lo).filter { !inside[$0] }.count >= 4 && at >= 12_000 && at <= latest
            }
            guard let found, cover >= 4 else { continue }
            if durationMs > 0, Double(sung[found[0].lo].ms) > 0.6 * Double(durationMs) { cover /= 3 }
            if cover > bestCover { best = found; bestCover = cover }
        }
        guard let chosen = best else { return nil }
        let core = chosen.first(where: { (count[$0.group] ?? 0) >= 3 }) ?? chosen[0]
        return Section(pickMs: sung[core.lo].ms, headMs: sung[chosen[0].lo].ms,
                       endMs: sung[chosen[chosen.count - 1].hi - 1].ms, unbroken: chosen.count == 1)
    }

    static func choose(_ neteaseMs: Int?, _ section: Section?, durationMs: Int) -> Int? {
        var netease = neteaseMs
        if let n = netease, durationMs > 0, n < Int(Double(durationMs) * 0.05) || n > Int(Double(durationMs) * 0.75) { netease = nil }
        guard let s = section else { return netease }
        if let n = netease, n >= s.headMs - agreeMs, n <= s.pickMs + agreeMs { return n }
        return s.pickMs
    }
}
