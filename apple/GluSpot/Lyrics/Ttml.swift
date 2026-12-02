import Foundation

/// TTML lyrics as AMLL publishes them (Android Ttml.kt).
enum Ttml {
    private static let p = Rx(#"<p\b([^>]*)>(.*?)</p>"#, .dotMatchesLineSeparators)
    private static let token = Rx(#"<(/?)span\b([^>]*?)(/?)>|([^<]+)"#, .dotMatchesLineSeparators)
    private static let attr = Rx(#"([\w:.-]+)\s*=\s*"([^"]*)""#)

    private static func attrs(_ s: String) -> [String: String] {
        Dictionary(attr.all(s).map { ($0.groups[1], $0.groups[2]) }, uniquingKeysWith: { $1 })
    }

    static func time(_ value: String?) -> Int? {
        guard let v = value?.trimmed, !v.isEmpty else { return nil }
        if v.hasSuffix("s"), !v.contains(":") { return Double(String(v.dropLast())).map { Int($0 * 1000) } }
        var seconds = 0.0
        for part in v.split(separator: ":") {
            guard let n = Double(String(part)) else { return nil }
            seconds = seconds * 60 + n
        }
        return Int(seconds * 1000)
    }

    private static func unescape(_ t: String) -> String {
        var s = t
        for (from, to) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&apos;", "'"), ("&amp;", "&")] {
            s = s.replacingOccurrences(of: from, with: to)
        }
        return s
    }

    private struct Span { var role: String; var begin: Int?; var end: Int? }

    static func parse(_ text: String) -> [LyricLine] {
        if text.isEmpty { return [] }
        var out: [LyricLine] = []
        for row in p.all(text) {
            let pa = attrs(row.groups[1])
            guard let start = time(pa["begin"]) else { continue }
            var stack: [Span] = [], main: [LyricWord] = [], aside: [LyricWord] = []
            var translation = ""
            for t in token.all(row.groups[2]) {
                let body = t.groups[4]
                if !body.isEmpty {
                    let s = unescape(body)
                    let roles = stack.map(\.role)
                    let timed = stack.last(where: { $0.begin != nil })
                    if roles.contains("x-translation") { translation += s }
                    else if roles.contains("x-roman") { continue }
                    else if roles.contains("x-bg") { add(&aside, s, timed) }
                    else { add(&main, s, timed) }
                } else if t.groups[1] == "/" {
                    _ = stack.popLast()
                } else if t.groups[3] != "/" {
                    let a = attrs(t.groups[2])
                    stack.append(Span(role: a["ttm:role"] ?? "", begin: time(a["begin"]), end: time(a["end"])))
                }
            }
            let joined = main.map(\.text).joined().trimmed
            if joined.isEmpty { continue }
            var asideText = aside.map(\.text).joined().trimmed
            if asideText.hasPrefix("(") { asideText.removeFirst() }
            if asideText.hasSuffix(")") { asideText.removeLast() }
            let asideWords = aside.map { w in
                LyricWord(text: w.text.filter { $0 != "(" && $0 != ")" }, startMs: w.startMs, durationMs: w.durationMs)
            }.filter { !$0.text.trimmed.isEmpty }
            out.append(LyricLine(startMs: start, endMs: time(pa["end"]) ?? start, text: joined,
                                 words: main.filter { !$0.text.trimmed.isEmpty }, translation: translation.trimmed,
                                 aside: asideText.trimmed, asideWords: asideWords,
                                 asideStartMs: aside.first?.startMs ?? -1, asideEndMs: aside.last?.endMs ?? -1))
        }
        return out.sorted { $0.startMs < $1.startMs }
    }

    private static func add(_ into: inout [LyricWord], _ text: String, _ span: Span?) {
        guard let span, let begin = span.begin else {
            // Whitespace between spans belongs to the word before it.
            if !into.isEmpty, text.trimmed.isEmpty { into[into.count - 1].text += " " }
            return
        }
        if into.last?.startMs == begin { into[into.count - 1].text += text }
        else { into.append(LyricWord(text: text, startMs: begin, durationMs: max(0, (span.end ?? begin) - begin))) }
    }
}
