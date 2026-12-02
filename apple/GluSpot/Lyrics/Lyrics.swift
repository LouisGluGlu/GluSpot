import Foundation

struct LyricWord: Equatable, Sendable {
    var text: String
    var startMs: Int
    var durationMs: Int
    var endMs: Int { startMs + durationMs }
}

struct LyricLine: Equatable, Sendable {
    var startMs: Int
    var endMs: Int
    var text: String
    var words: [LyricWord]
    var translation = ""
    /// The bracketed backing vocal sung under this line, without brackets.
    var aside = ""
    var asideWords: [LyricWord] = []
    var asideStartMs = -1
    var asideEndMs = -1
    var timedWords: Bool { !words.isEmpty }
}

/// Bracketed asides move to their own row (Android Lyrics.kt, Asides).
enum Asides {
    private static let open: Set<Character> = ["(", "（"], close: Set<Character> = [")", "）"]
    private static let gaps = Rx(" {2,}")

    static func mask(_ text: [Character]) -> [Bool] {
        var inside = [Bool](repeating: false, count: text.count)
        var depth = 0, start = -1
        for (i, c) in text.enumerated() {
            if open.contains(c) {
                if depth == 0 { start = i }
                depth += 1
            } else if close.contains(c), depth > 0 {
                depth -= 1
                if depth == 0, start >= 0 {
                    if !String(text[(start + 1)..<i]).trimmed.isEmpty { for k in start...i { inside[k] = true } }
                    start = -1
                }
            }
        }
        return inside
    }

    private static func strip(_ s: String) -> String { s.filter { !open.contains($0) && !close.contains($0) } }

    static func split(_ line: LyricLine) -> LyricLine {
        guard line.text.contains(where: { open.contains($0) }) else { return line }
        var out = line
        if line.words.isEmpty {
            let chars = Array(line.text), inside = mask(chars)
            guard inside.contains(true) else { return line }
            out.text = gaps.replace(String(chars.indices.filter { !inside[$0] }.map { chars[$0] }), " ").trimmed
            out.aside = strip(String(chars.indices.filter { inside[$0] }.map { chars[$0] })).trimmed
            if out.text.isEmpty { out.asideStartMs = line.startMs; out.asideEndMs = line.endMs }
            return out
        }
        // A word may straddle a bracket; its time is shared by visible characters.
        let wordChars = line.words.map { Array($0.text) }
        let inside = mask(wordChars.flatMap { $0 })
        guard inside.contains(true) else { return line }
        var main: [LyricWord] = [], aside: [LyricWord] = []
        var offset = 0
        for (w, chars) in zip(line.words, wordChars) {
            var runs: [(aside: Bool, text: String)] = []
            for (k, c) in chars.enumerated() {
                let a = inside[offset + k]
                if runs.last?.aside != a { runs.append((aside: a, text: "")) }
                runs[runs.count - 1].text.append(c)
            }
            offset += chars.count
            let weights = runs.map { r in r.text.filter { !$0.isWhitespace && !open.contains($0) && !close.contains($0) }.count }
            let total = max(1, weights.reduce(0, +))
            var start = w.startMs
            for (i, run) in runs.enumerated() {
                let duration = w.durationMs * weights[i] / total
                let t = run.aside ? strip(run.text) : run.text
                if !t.trimmed.isEmpty {
                    let word = LyricWord(text: t, startMs: start, durationMs: duration)
                    if run.aside { aside.append(word) } else { main.append(word) }
                } else if !run.aside, !t.isEmpty, !main.isEmpty {
                    main[main.count - 1].text += t
                }
                start += duration
            }
        }
        if aside.isEmpty { return line }
        out.aside = join(aside)
        out.asideWords = aside
        out.text = join(main)
        out.words = main
        if main.isEmpty { out.asideStartMs = line.startMs; out.asideEndMs = line.endMs }
        return out
    }

    private static func ideographic(_ c: Character) -> Bool { c.unicodeScalars.first?.properties.isIdeographic ?? false }
    private static func wordy(_ c: Character) -> Bool { (c.isLetter || c.isNumber) && !ideographic(c) }

    private static func join(_ words: [LyricWord]) -> String {
        var s = ""
        for w in words {
            if let a = s.last, let b = w.text.first, wordy(a), wordy(b) { s += " " }
            s += w.text
        }
        return gaps.replace(s, " ").trimmed
    }

    /// A standalone bracketed row joins the sung row before it, keeping its own timing.
    static func attach(_ lines: [LyricLine]) -> [LyricLine] {
        var out: [LyricLine] = []
        for line in lines {
            let standalone = line.text.trimmed.isEmpty && !line.aside.trimmed.isEmpty
            if standalone, var p = out.last, !p.text.trimmed.isEmpty {
                let start = line.asideStartMs >= 0 ? line.asideStartMs : line.startMs
                let end = line.asideEndMs >= 0 ? line.asideEndMs : line.endMs
                p.aside = [p.aside, line.aside].filter { !$0.isEmpty }.joined(separator: " ")
                p.asideWords += line.asideWords
                if p.asideStartMs < 0 { p.asideStartMs = start }
                p.asideEndMs = end
                p.endMs = max(p.endMs, end)
                out[out.count - 1] = p
            } else if standalone {
                out.append(LyricLine(startMs: line.startMs, endMs: line.endMs, text: "(\(line.aside))", words: [],
                                     translation: line.translation))
            } else {
                out.append(line)
            }
        }
        return out
    }
}

/// A stretch with no singing, shown as three dots; afterLine is -1 for the intro.
struct LyricGap: Equatable, Sendable {
    var startMs: Int, endMs: Int, afterLine: Int
    func progress(_ pos: Int) -> Double { min(1, max(0, Double(pos - startMs) / Double(max(1, endMs - startMs)))) }

    static func of(_ lines: [LyricLine]) -> [LyricGap] {
        guard let first = lines.first else { return [] }
        var gaps: [LyricGap] = []
        if first.startMs >= 5000 { gaps.append(LyricGap(startMs: 0, endMs: first.startMs, afterLine: -1)) }
        var sustained = Int.min
        for i in 0..<(lines.count - 1) {
            guard let end = measuredEnd(lines[i]) else { break }
            sustained = max(sustained, end, lines[i].startMs)
            let next = lines[i + 1].startMs
            if next == lines[i].startMs { continue }
            if next - sustained > 3000 { gaps.append(LyricGap(startMs: sustained, endMs: next, afterLine: i)) }
        }
        return gaps
    }

    private static func measuredEnd(_ line: LyricLine) -> Int? {
        func end(_ w: [LyricWord]) -> Int? { w.filter { !$0.text.trimmed.isEmpty }.map(\.endMs).max() }
        guard line.timedWords, let main = end(line.words) else { return nil }
        if line.aside.isEmpty { return main }
        let own = line.asideStartMs >= 0 && line.asideEndMs > line.asideStartMs ? line.asideEndMs : nil
        guard let a = end(line.asideWords) ?? own else { return nil }
        return max(main, a)
    }
}

struct Lyrics: Equatable, Sendable {
    var lines: [LyricLine] = []
    static let empty = Lyrics()
    var wordTimed: Bool { lines.contains { $0.timedWords } }

    /// The line playing at `pos`, or -1 before the first.
    func index(at pos: Int) -> Int {
        var lo = 0, hi = lines.count - 1, found = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lines[mid].startMs <= pos { found = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return found
    }

    private static let timedLine = Rx(#"^\[(\d+),(\d+)\](.*)$"#)
    // A word's text runs to the next timing tag, so sung brackets survive.
    private static let yrcWord = Rx(#"\((\d+),(\d+),\d+\)((?:(?!\(\d+,\d+,\d+\)).)*)"#)
    private static let lrcTime = Rx(#"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)
    private static let staff = Rx(#"^([^:：=\n]{1,24})[:：=]\s*(\S.*)$"#)
    private static let sentence = Rx("^(?:我|你|他|她|它|我们|你们|他们|她们).+|(?:鼓起|勇气|记得|记住|想起|告诉|因为|所以|如果|但是|曾经|永远|说道|说过|说着|说$)")
    private static let punctuation = Rx(#"[，。！？；…!?;{}\[\]()（）]"#)
    private static let credit = Rx(#"^\s*(作词|作曲|编曲|制作人|混音|母带|和声|录音|监制|出品|Lyricist|Composer|Arranger|Producer)\s*[:：]"#, .caseInsensitive)
    private static let pronouns: Set<String> = ["我", "你", "他", "她", "它", "我们", "你们", "他们", "她们", "咱", "咱们"]
    private static let oddSpaces = Rx("[\\u2000-\\u200A\\u202F\\u205F]")

    static func isCredit(_ text: String) -> Bool {
        guard let m = staff.first(text.trimmed) else { return credit.matches(text) }
        let label = m.groups[1].trimmed
        if label.isEmpty || punctuation.matches(label) || sentence.matches(label) || pronouns.contains(label) { return false }
        return label.split(whereSeparator: \.isWhitespace).count <= 4
    }

    static func withoutCredits(_ lines: [LyricLine]) -> [LyricLine] {
        func titleRow(_ i: Int) -> Bool { i < 2 && lines[i].text.contains(" - ") && !lines[i].timedWords }
        var start = 0, end = lines.count
        while start < lines.count, isCredit(lines[start].text) || titleRow(start) { start += 1 }
        while end > start, isCredit(lines[end - 1].text) { end -= 1 }
        return Array(lines[start..<end])
    }

    /// Richest timing first: TTML, yrc, QRC, then line LRC.
    static func parse(_ raw: LyricSource) -> Lyrics {
        let ttml = Ttml.parse(oddSpaces.replace(raw.ttml, " "))
        if ttml.contains(where: \.timedWords) { return Lyrics(lines: ttml) }
        let yrc = parseYrc(oddSpaces.replace(raw.yrc, " "))
        let qrc = yrc.contains(where: \.timedWords) ? [] : parseQrc(oddSpaces.replace(raw.qrc, " "))
        var base = yrc.contains(where: \.timedWords) ? yrc : qrc.contains(where: \.timedWords) ? qrc : parseLrc(oddSpaces.replace(raw.lrc, " "))
        let translations = parseLrc(oddSpaces.replace(raw.translation, " "))
        for i in base.indices {
            let at = base[i].startMs
            if let best = translations.min(by: { abs($0.startMs - at) < abs($1.startMs - at) }), abs(best.startMs - at) <= 1200 {
                base[i].translation = best.text
            }
        }
        return Lyrics(lines: withoutCredits(Asides.attach(base.map { Asides.split($0) })))
    }

    private static let qrcContent = Rx(#"<Lyric_1\b[^>]*\bLyricContent\s*=\s*(["'])(.*?)\1"#, [.caseInsensitive, .dotMatchesLineSeparators])
    private static let qrcUnit = Rx(#"\(\s*(\d+)\s*,\s*(\d+)\s*\)"#)

    /// QQ QRC: "[start,dur]word(start,dur)word(start,dur)…" inside LyricContent.
    static func parseQrc(_ text: String) -> [LyricLine] {
        if text.isEmpty { return [] }
        var content = text
        if let m = qrcContent.first(text) {
            content = [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&amp;", "&")]
                .reduce(m.groups[2]) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        }
        var out: [LyricLine] = []
        for raw in content.components(separatedBy: .newlines) {
            guard let m = timedLine.first(raw.trimmed), let start = Int(m.groups[1]), let duration = Int(m.groups[2]) else { continue }
            let body = m.groups[3] as NSString
            var words: [LyricWord] = [], cursor = 0
            for u in qrcUnit.all(body as String) {
                let part = body.substring(with: NSRange(location: cursor, length: u.range.location - cursor))
                cursor = NSMaxRange(u.range)
                if !part.isEmpty, let s = Int(u.groups[1]), let d = Int(u.groups[2]) { words.append(LyricWord(text: part, startMs: s, durationMs: d)) }
            }
            let joined = words.map(\.text).joined().trimmed
            if !joined.isEmpty { out.append(LyricLine(startMs: start, endMs: start + duration, text: joined, words: words)) }
        }
        return out.sorted { $0.startMs < $1.startMs }
    }

    static func parseYrc(_ text: String) -> [LyricLine] {
        var out: [LyricLine] = []
        for raw in text.components(separatedBy: .newlines) {
            guard let m = timedLine.first(raw.trimmed), let start = Int(m.groups[1]), let duration = Int(m.groups[2]) else { continue }
            let words = yrcWord.all(m.groups[3]).compactMap { w -> LyricWord? in
                guard !w.groups[3].isEmpty, let s = Int(w.groups[1]), let d = Int(w.groups[2]) else { return nil }
                return LyricWord(text: w.groups[3], startMs: s, durationMs: d)
            }
            let joined = words.map(\.text).joined().trimmed
            if !joined.isEmpty { out.append(LyricLine(startMs: start, endMs: start + duration, text: joined, words: words)) }
        }
        return out.sorted { $0.startMs < $1.startMs }
    }

    static func parseLrc(_ text: String) -> [LyricLine] {
        var stamped: [(ms: Int, text: String)] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmed
            if line.hasPrefix("{") { continue }
            let times = lrcTime.all(line)
            guard let last = times.last else { continue }
            let body = (line as NSString).substring(from: NSMaxRange(last.range)).trimmed
            for t in times {
                let frac = t.groups[3]
                let ms = frac.isEmpty ? 0 : (Int(frac.padding(toLength: 3, withPad: "0", startingAt: 0)) ?? 0)
                stamped.append((ms: (Int(t.groups[1]) ?? 0) * 60_000 + (Int(t.groups[2]) ?? 0) * 1000 + ms, text: body))
            }
        }
        stamped.sort { $0.ms < $1.ms }
        return stamped.indices.compactMap { i -> LyricLine? in
            if stamped[i].text.isEmpty { return nil }
            let end = i + 1 < stamped.count ? stamped[i + 1].ms : stamped[i].ms + 5000
            return LyricLine(startMs: stamped[i].ms, endMs: end, text: stamped[i].text, words: [])
        }
    }
}
