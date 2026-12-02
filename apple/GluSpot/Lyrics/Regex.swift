import Foundation

/// NSRegularExpression with Kotlin-like results.
struct Rx: @unchecked Sendable {
    let re: NSRegularExpression
    init(_ pattern: String, _ options: NSRegularExpression.Options = []) {
        re = try! NSRegularExpression(pattern: pattern, options: options)
    }
    struct Match { let groups: [String]; let range: NSRange }
    func all(_ text: String) -> [Match] {
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            Match(groups: (0..<m.numberOfRanges).map { i in
                let r = m.range(at: i)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }, range: m.range)
        }
    }
    func first(_ text: String) -> Match? { all(text).first }
    func matches(_ text: String) -> Bool { first(text) != nil }
    func replace(_ text: String, _ with: String) -> String {
        re.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: with)
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
