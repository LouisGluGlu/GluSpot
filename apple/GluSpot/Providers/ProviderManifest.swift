import CryptoKit
import Foundation

/// The JSON head of a 自定义音源 script (docs/providers/README.md):
/// `/* @gluspot-provider { "apiVersion": 1, "id": …, "hosts": [ … ], … } */`.
struct ProviderManifest: Codable, Equatable, Sendable {
    var apiVersion: Int
    var id: String
    var name: String
    var version: String
    var author: String
    var description: String
    var hosts: [String]
    var capabilities: [String]
    var login: String
    var qualities: [String]
    /// Imported track ids this provider can play, by prefix ("kg:bv").
    var claims: [String]
    /// What the 登录 form asks for when `login` is "form".
    var loginFields: [Field] = []

    struct Field: Codable, Equatable, Sendable { var key: String, label: String, secret = false }

    struct Invalid: LocalizedError { var errorDescription: String? }

    static let qualityOrder = ["standard", "exhigh", "lossless", "hires"]

    static func parse(_ source: String) throws -> ProviderManifest {
        guard let start = source.range(of: "@gluspot-provider"), let end = source.range(of: "*/", range: start.upperBound..<source.endIndex) else {
            throw Invalid(errorDescription: "脚本开头没有 @gluspot-provider 清单")
        }
        let head = uncommented(String(source[start.upperBound..<end.lowerBound]))
        guard let data = head.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Invalid(errorDescription: "清单不是有效的 JSON")
        }
        func text(_ k: String) -> String { (o[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        func list(_ k: String) -> [String] { (o[k] as? [Any])?.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } ?? [] }
        let m = ProviderManifest(apiVersion: o["apiVersion"] as? Int ?? 0, id: text("id"), name: text("name"), version: text("version"),
                                 author: text("author"), description: text("description"), hosts: list("hosts").map { $0.lowercased() },
                                 capabilities: list("capabilities"), login: text("login").isEmpty ? "none" : text("login"),
                                 qualities: list("qualities").filter { qualityOrder.contains($0) }, claims: list("claims"),
                                 loginFields: ((o["loginFields"] as? [Any]) ?? []).compactMap { f in
                                     guard let f = f as? [String: Any], let key = f["key"] as? String, !key.isEmpty else { return nil }
                                     return Field(key: key, label: f["label"] as? String ?? key, secret: f["secret"] as? Bool ?? false)
                                 })
        guard m.apiVersion == 1 else { throw Invalid(errorDescription: "只支持 apiVersion 1") }
        guard m.id.range(of: #"^[a-z0-9][a-z0-9-]{0,39}$"#, options: .regularExpression) != nil else {
            throw Invalid(errorDescription: "id 只能用小写字母、数字和连字符，最长 40 个字符")
        }
        guard !m.name.isEmpty else { throw Invalid(errorDescription: "清单缺少 name") }
        guard !m.hosts.isEmpty else { throw Invalid(errorDescription: "清单的 hosts 不能为空") }
        for h in m.hosts where Host(h) == nil { throw Invalid(errorDescription: "hosts 里的「\(h)」不是主机名或「主机:端口」") }
        guard ["none", "form", "qr"].contains(m.login) else { throw Invalid(errorDescription: "login 只能是 none、form 或 qr") }
        var out = m
        if m.login == "form", m.loginFields.isEmpty {
            out.loginFields = [Field(key: "username", label: "账号"), Field(key: "password", label: "密码", secret: true)]
        }
        return out
    }

    static func sha256(_ source: String) -> String {
        SHA256.hash(data: Data(source.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// JSON with // comments taken out (strings left alone), as the documented example has them.
    static func uncommented(_ s: String) -> String {
        var out = "", i = s.startIndex, inString = false
        while i < s.endIndex {
            let c = s[i], next = s.index(after: i)
            if inString {
                out.append(c)
                if c == "\\", next < s.endIndex { out.append(s[next]); i = s.index(after: next); continue }
                if c == "\"" { inString = false }
                i = next
            } else if c == "\"" {
                inString = true; out.append(c); i = next
            } else if c == "/", next < s.endIndex, s[next] == "/" {
                i = s[next...].firstIndex(of: "\n") ?? s.endIndex
            } else {
                out.append(c); i = next
            }
        }
        return out
    }

    /// One `hosts` entry: a name, optionally with a port.
    struct Host: Equatable {
        var name: String
        var port: Int?

        init?(_ entry: String) {
            let parts = entry.split(separator: ":", omittingEmptySubsequences: false)
            guard (1...2).contains(parts.count), let n = parts.first, !n.isEmpty,
                  n.range(of: #"^[a-z0-9.-]+$"#, options: .regularExpression) != nil else { return nil }
            name = String(n)
            if parts.count == 2 { guard let p = Int(parts[1]), (1...65535).contains(p) else { return nil }; port = p }
        }
    }

    /// Whether the script may ask for this address: a declared host (and port, if one was declared), over
    /// https, or over http only for a declared address on the local network.
    func allows(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), let name = url.host?.lowercased() else { return false }
        let port = url.port
        let declared = hosts.compactMap(Host.init).contains { $0.name == name && ($0.port == nil || $0.port == port) }
        guard declared else { return false }
        if scheme == "https" { return true }
        return scheme == "http" && Self.isLocal(name)
    }

    /// 10/8, 172.16/12, 192.168/16, 127/8 and names ending in .local.
    static func isLocal(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".local") { return true }
        let p = host.split(separator: ".").compactMap { Int($0) }
        guard p.count == 4, host.split(separator: ".").count == 4, p.allSatisfy({ (0...255).contains($0) }) else { return false }
        return p[0] == 10 || p[0] == 127 || (p[0] == 172 && (16...31).contains(p[1])) || (p[0] == 192 && p[1] == 168)
    }
}
