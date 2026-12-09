import Foundation

/// How a line is read, unit by unit (Android LyricView.kt). Plain numbers, no views.
struct ReadUnit: Equatable, Sendable {
    var text: String
    var startMs: Int
    var durationMs: Int
    var spaceAfter: Bool

    func progress(_ pos: Int) -> Double {
        if pos >= startMs + durationMs { return 1 }
        return pos <= startMs ? 0 : Double(pos - startMs) / Double(max(1, durationMs))
    }
}

enum Reading {
    static let leadMs = 350
    static let anchor = 0.43
    static let unread = 0.55
    static let otherScale = 0.88
    static let blockGap = 1.75
    static let sparseMsPerUnit = 800.0
    static let sparseGrowth = 0.05
    static let sparseGlow = 0.60
    static let dissolveMs = 1400

    static func smooth(_ v: Double) -> Double {
        let x = min(1, max(0, v))
        return x * x * (3 - 2 * x)
    }

    /// Opacity of a row `distance` rows from the one being read.
    static func alpha(active: Bool, distance: Int) -> Double {
        if active { return 1 }
        if distance <= 1 { return 0.25 }
        if distance >= 3 { return 0.10 }
        return 0.25 + (0.10 - 0.25) * Double(distance - 1) / 2
    }

    static func blur(distance: Int) -> Double { 2.2 * max(0, min(2.5, 1 + 0.85 * Double(distance - 1))) }

    private static let cjk = Rx(#"[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]"#)
    static func isCjk(_ t: String) -> Bool { cjk.matches(t) }

    static func pieces(_ text: String) -> [(text: String, space: Bool)] {
        // Any white space parts words: some lyrics space theirs with no-break spaces (U+00A0), which left a whole
        // line one "word" with its gaps gone (Windows Reading.cs, Android LyricView.kt).
        text.split(whereSeparator: \.isWhitespace).flatMap { token -> [(text: String, space: Bool)] in
            let t = String(token)
            guard isCjk(t) else { return [(text: t, space: true)] }
            let chars = t.unicodeScalars.map { String($0) }
            return chars.enumerated().map { (text: $0.element, space: $0.offset == chars.count - 1) }
        }
    }

    static func units(_ line: LyricLine) -> [ReadUnit] {
        if line.timedWords { return units(line.words) }
        // No word timing: spread evenly over the line.
        let p = pieces(line.text)
        if p.isEmpty { return [] }
        let span = min(300 * p.count + 600, max(400, Int(Double(line.endMs - line.startMs) * 0.85)))
        let each = span / p.count
        return p.enumerated().map { ReadUnit(text: $0.element.text, startMs: line.startMs + $0.offset * each, durationMs: each, spaceAfter: $0.element.space) }
    }

    /// Timed words as units. A gap may come at the end of a word, at the start of the next, as a word of its own,
    /// or as a no-break or ideographic space: any of them puts space after the word before.
    static func units(_ words: [LyricWord]) -> [ReadUnit] {
        var out: [ReadUnit] = []
        for w in words {
            let text = w.text.trimmed
            if w.text.first?.isWhitespace == true, !out.isEmpty { out[out.count - 1].spaceAfter = true }
            if text.isEmpty { continue }
            out.append(ReadUnit(text: text, startMs: w.startMs, durationMs: w.durationMs, spaceAfter: w.text.last?.isWhitespace == true))
        }
        return out
    }

    /// An aside's reading window: its own clock, or the end of its line and the start of the next.
    static func asideWindow(_ line: LyricLine, _ next: LyricLine?) -> (start: Int, end: Int) {
        if line.asideStartMs >= 0, line.asideEndMs > line.asideStartMs { return (line.asideStartMs, line.asideEndMs) }
        let start = line.startMs + Int(Double(line.endMs - line.startMs) * 0.8)
        var end = line.endMs
        if let next, next.endMs > next.startMs {
            let candidate = next.startMs + Int(Double(next.endMs - next.startMs) * 0.25)
            if candidate > start { end = candidate }
        }
        return (start, end)
    }

    /// A separately timed aside keeps its word clock; an inline one is spread over its window.
    static func asideUnits(_ line: LyricLine, _ w: (start: Int, end: Int)) -> [ReadUnit] {
        if line.asideStartMs >= 0, !line.asideWords.isEmpty { return units(line.asideWords) }
        let p = pieces(line.aside), each = Double(w.end - w.start) / Double(max(1, p.count))
        return p.enumerated().map {
            let start = w.start + Int(Double($0.offset) * each)
            return ReadUnit(text: $0.element.text, startMs: start, durationMs: max(1, w.start + Int(Double($0.offset + 1) * each) - start), spaceAfter: $0.element.space)
        }
    }

    static func asideLive(_ line: LyricLine, _ next: LyricLine?, _ pos: Int) -> Bool {
        if line.aside.isEmpty { return false }
        let w = asideWindow(line, next)
        return pos >= w.start - 200 && pos <= w.end + dissolveMs + 200
    }

    /// The rise travels through the sentence as a wave.
    static func lift(_ progress: Double, _ index: Int, _ count: Int) -> Double {
        if progress <= 0 { return 0 }
        if progress >= 1 { return 1 }
        let launch = max(0, index - 1), landing = min(count + 2, index + 4)
        return smooth((progress * Double(count + 2) - Double(launch)) / Double(landing - launch))
    }

    struct GlyphFrame: Equatable { var scale: Double, lift: Double, read: Double, glow: Double }
    private static let wave: [[Double]] = [[0, 0, 0, 0, 0], [1, 0, 0, 0, 0], [2, 1, 0, 0, 0], [2, 2, 1, 0, 0],
                                           [2, 2, 2, 1, 0], [1, 2, 2, 2, 1], [0, 1, 1, 1, 0], [0, 0, 0, 0, 0]]

    static func glyph(_ progress: Double, _ index: Int, _ count: Int) -> GlyphFrame {
        let n = max(1, count), i = min(n - 1, max(0, index)), p = min(1, max(0, progress))
        let at = p * Double(wave.count - 1), left = min(wave.count - 2, Int(at)), blend = smooth(at - Double(left))
        let spatial = n == 1 ? 0 : 4 * Double(i) / Double(n - 1), s = min(3, Int(spatial)), f = spatial - Double(s)
        func level(_ w: [Double]) -> Double { w[s] + (w[s + 1] - w[s]) * f }
        let shine = (level(wave[left]) * (1 - blend) + level(wave[left + 1]) * blend) / 2
        return GlyphFrame(scale: 1 + sparseGrowth * shine, lift: lift(p, i, n), read: min(1, max(0, 2 * p * Double(n) - Double(i))),
                          glow: sparseGlow * shine)
    }

    /// Rows shown: lines, with three-dot rows for the intro and every interlude.
    enum Row: Equatable { case line(Int, LyricLine), gap(LyricGap)
        var startMs: Int { switch self { case .line(_, let l): l.startMs; case .gap(let g): g.startMs } }
    }
    static func rows(_ lines: [LyricLine]) -> [Row] {
        let gaps = Dictionary(grouping: LyricGap.of(lines), by: \.afterLine)
        var out: [Row] = (gaps[-1] ?? []).map { .gap($0) }
        for (i, l) in lines.enumerated() {
            out.append(.line(i, l))
            out += (gaps[i] ?? []).map { .gap($0) }
        }
        return out
    }
}
