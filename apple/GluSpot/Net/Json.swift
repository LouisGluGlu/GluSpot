import Foundation

typealias Json = [String: Any]

/// Forgiving readers: a missing or differently typed field reads as empty (as org.json's opt*).
extension Dictionary where Key == String, Value == Any {
    func obj(_ key: String) -> Json { self[key] as? Json ?? [:] }
    func list(_ key: String) -> [Json] { (self[key] as? [Any])?.compactMap { $0 as? Json } ?? [] }
    func int(_ key: String, _ fallback: Int = 0) -> Int {
        if let n = self[key] as? NSNumber { return n.intValue }
        if let s = self[key] as? String { return Int(s) ?? fallback }
        return fallback
    }
    func double(_ key: String) -> Double { (self[key] as? NSNumber)?.doubleValue ?? 0 }
    func str(_ key: String) -> String {
        if let s = self[key] as? String { return s }
        if let n = self[key] as? NSNumber { return n.stringValue }
        return ""
    }
    func present(_ key: String) -> Bool { self[key] != nil && !(self[key] is NSNull) }
}

enum JsonText {
    static func encode(_ value: Json) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes]) else { return "{}" }
        return String(decoding: d, as: UTF8.self)
    }
    static func object(_ data: Data) -> Json? { (try? JSONSerialization.jsonObject(with: data)) as? Json }
}
