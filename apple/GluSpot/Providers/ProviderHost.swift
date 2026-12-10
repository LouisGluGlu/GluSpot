import CommonCrypto
import CryptoKit
import Foundation
import Security

/// What a 自定义音源 script may ask of GluSpot (`ctx` in the script): fetch from its declared hosts, its own
/// storage, crypto, a log. Nothing else: no files, no other provider's data, no platform cookies.
final class ProviderHost: @unchecked Sendable {
    let manifest: ProviderManifest
    weak var engine: ProviderEngine?
    private let lock = NSLock()
    private var stop = false
    private var kept: [String: Any]?
    private let note: @Sendable (String) -> Void

    static let storageLimit = 64 << 10
    static let responseLimit = 8 << 20

    init(manifest: ProviderManifest, log: @escaping @Sendable (String) -> Void) {
        self.manifest = manifest
        note = log
    }

    /// Set when the song the call is for is no longer wanted.
    var cancelled: Bool {
        get { lock.withLock { stop } }
        set { lock.withLock { stop = newValue } }
    }

    /// One host call (third_party/gluspot-engine): runs on the engine's thread, so it must not wait.
    func answer(_ kind: String, _ json: String, _ request: Int64) -> String? {
        let value = (try? JSONSerialization.jsonObject(with: Data(json.utf8), options: [.fragmentsAllowed])) ?? NSNull()
        switch kind {
        case "log":
            note(Self.clean(value as? String ?? json))
            return nil
        case "cancelled":
            return cancelled ? "true" : "false"
        case "storage.get":
            return Self.json(storage()[value as? String ?? ""] ?? NSNull())
        case "storage.set":
            guard let o = value as? [String: Any], let key = o["key"] as? String else { return Self.failure("storage.set 需要 key") }
            return store(key, o["value"] ?? NSNull())
        case "crypto":
            do { return Self.json(try ProviderCrypto.run(value as? [String: Any] ?? [:])) } catch { return Self.failure(error.localizedDescription) }
        case "fetch":
            guard request > 0 else { return nil }
            let request = request
            Task.detached { [weak self] in
                guard let self else { return }
                let (ok, text) = await self.fetch(value)
                await self.engine?.settle(request, ok: ok, text)
            }
            return nil
        default:
            return Self.failure("不支持的调用：\(kind)")
        }
    }

    // MARK: storage

    private var account: String { "provider.\(manifest.id)" }

    private func storage() -> [String: Any] {
        lock.withLock {
            if let kept { return kept }
            let read = SecureStore.read(account).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            kept = read
            return read
        }
    }

    private func store(_ key: String, _ value: Any) -> String? {
        var all = storage()
        if value is NSNull { all[key] = nil } else { all[key] = value }
        guard let data = try? JSONSerialization.data(withJSONObject: all) else { return Self.failure("storage 只能存 JSON 值") }
        guard data.count <= Self.storageLimit else { return Self.failure("storage 超过 64KB") }
        lock.withLock { kept = all }
        SecureStore.write(account, data)
        return nil
    }

    /// Removes what this provider kept (its session too).
    static func forget(_ id: String) { SecureStore.delete("provider.\(id)") }

    // MARK: fetch

    private final class Redirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let manifest: ProviderManifest
        init(_ m: ProviderManifest) { manifest = m }
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            // Never on to a host the manifest did not declare: the 3xx comes back to the script instead.
            completionHandler(request.url.map(manifest.allows) == true ? request : nil)
        }
    }

    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.httpCookieStorage = nil
        c.urlCache = nil
        c.timeoutIntervalForRequest = 10
        return URLSession(configuration: c, delegate: Redirects(manifest), delegateQueue: nil)
    }()

    func fetch(_ value: Any) async -> (Bool, String) {
        guard let o = value as? [String: Any], let text = o["url"] as? String, let url = URL(string: text) else { return (false, "fetch 需要 url") }
        guard manifest.allows(url) else { return (false, "清单没有声明这个地址：\(url.scheme ?? "")://\(url.host ?? "")") }
        var r = URLRequest(url: url)
        r.httpMethod = (o["method"] as? String)?.uppercased() ?? "GET"
        for (k, v) in o["headers"] as? [String: Any] ?? [:] { r.setValue("\(v)", forHTTPHeaderField: k) }
        if let body = o["body"], !(body is NSNull) {
            if let s = body as? String { r.httpBody = Data(s.utf8) } else if let d = try? JSONSerialization.data(withJSONObject: body) {
                r.httpBody = d
                if r.value(forHTTPHeaderField: "Content-Type") == nil { r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
            }
        }
        let kind = o["responseType"] as? String ?? "json"
        do {
            let (bytes, response) = try await session.bytes(for: r)
            guard let http = response as? HTTPURLResponse else { return (false, "没有 HTTP 响应") }
            if http.expectedContentLength > Self.responseLimit { return (false, "响应超过 8MB") }
            var data = Data()
            for try await b in bytes {
                data.append(b)
                if data.count > Self.responseLimit { return (false, "响应超过 8MB") }
                if cancelled { return (false, "已取消") }
            }
            var headers: [String: String] = [:]
            for (k, v) in http.allHeaderFields { headers["\(k)".lowercased()] = "\(v)" }
            let body: Any
            switch kind {
            case "bytes": body = data.base64EncodedString()
            case "text": body = String(decoding: data, as: UTF8.self)
            default:
                if data.isEmpty { body = NSNull() } else {
                    guard let j = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
                        return (false, "响应不是 JSON（HTTP \(http.statusCode)）")
                    }
                    body = j
                }
            }
            if (300..<400).contains(http.statusCode), let to = headers["location"] {
                note("重定向被拦下：\(Self.clean(to))")
            }
            let answer: [String: Any] = ["status": http.statusCode, "url": http.url?.absoluteString ?? text, "headers": headers, "body": body]
            return (true, Self.json(answer))
        } catch {
            return (false, (error as? URLError)?.code == .timedOut ? "请求超时" : "网络错误：\(error.localizedDescription)")
        }
    }

    // MARK: helpers

    static func json(_ v: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed])).flatMap { String(data: $0, encoding: .utf8) } ?? "null"
    }

    static func failure(_ message: String) -> String { json(["__gs_error": message]) }

    private static let query = try! NSRegularExpression(pattern: #"(https?://[^\s?#"']+)\?[^\s#"']*"#)

    /// Addresses lose their query strings (tokens live there) before anything reaches the log.
    static func clean(_ s: String) -> String {
        let line = String(s.prefix(500))
        return query.stringByReplacingMatches(in: line, range: NSRange(line.startIndex..., in: line), withTemplate: "$1?…")
    }
}

/// `ctx.crypto`: digests, HMAC, AES, RSA public-key encryption, base64 and random bytes.
enum ProviderCrypto {
    struct Bad: LocalizedError { var errorDescription: String? }

    static func run(_ o: [String: Any]) throws -> Any {
        func str(_ k: String) -> String { o[k] as? String ?? "" }
        switch str("op") {
        case "digest":
            let d = Data(str("data").utf8)
            let out: Data
            switch str("alg") {
            case "md5": out = Data(Insecure.MD5.hash(data: d))
            case "sha1": out = Data(Insecure.SHA1.hash(data: d))
            case "sha256": out = Data(SHA256.hash(data: d))
            default: throw Bad(errorDescription: "不支持的摘要算法")
            }
            return encode(out, str("encoding"))
        case "hmac":
            let key = SymmetricKey(data: Data(str("key").utf8)), d = Data(str("data").utf8)
            let out: Data
            switch str("alg") {
            case "md5": out = Data(HMAC<Insecure.MD5>.authenticationCode(for: d, using: key))
            case "sha1": out = Data(HMAC<Insecure.SHA1>.authenticationCode(for: d, using: key))
            case "sha256": out = Data(HMAC<SHA256>.authenticationCode(for: d, using: key))
            default: throw Bad(errorDescription: "不支持的 HMAC 算法")
            }
            return encode(out, str("encoding"))
        case "aes": return try aes(o)
        case "rsa": return try rsa(o)
        case "base64Encode": return Data(str("data").utf8).base64EncodedString()
        case "base64Decode":
            guard let d = Data(base64Encoded: str("data")) else { throw Bad(errorDescription: "不是有效的 base64") }
            return String(decoding: d, as: UTF8.self)
        case "randomHex":
            let n = min(1024, max(1, o["bytes"] as? Int ?? 16))
            var b = [UInt8](repeating: 0, count: n)
            _ = SecRandomCopyBytes(kSecRandomDefault, n, &b)
            return b.map { String(format: "%02x", $0) }.joined()
        default: throw Bad(errorDescription: "不支持的 crypto 操作")
        }
    }

    static func decode(_ s: String, _ encoding: String?) throws -> Data {
        switch encoding ?? "utf8" {
        case "hex":
            var d = Data(), chars = Array(s)
            guard chars.count % 2 == 0 else { throw Bad(errorDescription: "十六进制长度不对") }
            for i in stride(from: 0, to: chars.count, by: 2) {
                guard let b = UInt8(String(chars[i...i + 1]), radix: 16) else { throw Bad(errorDescription: "不是十六进制") }
                d.append(b)
            }
            return d
        case "base64":
            guard let d = Data(base64Encoded: s) else { throw Bad(errorDescription: "不是有效的 base64") }
            return d
        default: return Data(s.utf8)
        }
    }

    static func encode(_ d: Data, _ encoding: String?) -> String {
        switch encoding ?? "hex" {
        case "base64": return d.base64EncodedString()
        case "utf8": return String(decoding: d, as: UTF8.self)
        default: return d.map { String(format: "%02x", $0) }.joined()
        }
    }

    /// { mode: "cbc" | "ecb" | "gcm", decrypt?, key, iv?, data, keyEncoding?, ivEncoding?, dataEncoding?, outputEncoding? }
    private static func aes(_ o: [String: Any]) throws -> String {
        func str(_ k: String) -> String { o[k] as? String ?? "" }
        let decrypt = o["decrypt"] as? Bool ?? false
        let key = try decode(str("key"), o["keyEncoding"] as? String), data = try decode(str("data"), o["dataEncoding"] as? String ?? (decrypt ? "base64" : "utf8"))
        let output = o["outputEncoding"] as? String ?? (decrypt ? "utf8" : "base64")
        guard [16, 24, 32].contains(key.count) else { throw Bad(errorDescription: "AES 密钥长度应为 16、24 或 32 字节") }
        switch str("mode") {
        case "gcm":
            let k = SymmetricKey(data: key)
            if decrypt {
                let iv = try decode(str("iv"), o["ivEncoding"] as? String)
                let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: iv), ciphertext: data.dropLast(16), tag: data.suffix(16))
                return encode(try AES.GCM.open(box, using: k), output)
            }
            let nonce = str("iv").isEmpty ? AES.GCM.Nonce() : try AES.GCM.Nonce(data: decode(str("iv"), o["ivEncoding"] as? String))
            let box = try AES.GCM.seal(data, using: k, nonce: nonce)
            return encode(box.ciphertext + box.tag, output)
        case "cbc", "ecb":
            let ecb = str("mode") == "ecb"
            let iv = ecb ? Data(count: 16) : try decode(str("iv"), o["ivEncoding"] as? String)
            guard iv.count == 16 else { throw Bad(errorDescription: "AES-CBC 的 iv 应为 16 字节") }
            var out = Data(count: data.count + 16)
            var moved = 0
            let status = out.withUnsafeMutableBytes { o in data.withUnsafeBytes { d in key.withUnsafeBytes { k in iv.withUnsafeBytes { v in
                CCCrypt(CCOperation(decrypt ? kCCDecrypt : kCCEncrypt), CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionPKCS7Padding | (ecb ? kCCOptionECBMode : 0)), k.baseAddress, key.count,
                        ecb ? nil : v.baseAddress, d.baseAddress, data.count, o.baseAddress, o.count, &moved)
            } } } }
            guard status == kCCSuccess else { throw Bad(errorDescription: "AES 运算失败（\(status)）") }
            return encode(out.prefix(moved), output)
        default: throw Bad(errorDescription: "AES 只支持 cbc、ecb、gcm")
        }
    }

    /// { publicKey: PEM (SubjectPublicKeyInfo or PKCS#1), data, dataEncoding?, padding: "pkcs1" | "none", outputEncoding? }
    private static func rsa(_ o: [String: Any]) throws -> String {
        let pem = (o["publicKey"] as? String ?? "").components(separatedBy: .newlines).filter { !$0.hasPrefix("-----") }.joined()
        guard var der = Data(base64Encoded: pem) else { throw Bad(errorDescription: "公钥不是 PEM") }
        // SubjectPublicKeyInfo wraps the PKCS#1 key Security wants: skip to the BIT STRING's contents.
        if let unwrapped = pkcs1(der) { der = unwrapped }
        let attrs: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        guard let key = SecKeyCreateWithData(der as CFData, attrs as CFDictionary, nil) else { throw Bad(errorDescription: "无法读取 RSA 公钥") }
        var data = try decode(o["data"] as? String ?? "", o["dataEncoding"] as? String)
        let raw = (o["padding"] as? String) == "none"
        if raw {
            let size = SecKeyGetBlockSize(key)
            guard data.count <= size else { throw Bad(errorDescription: "数据比密钥长") }
            data = Data(count: size - data.count) + data
        }
        var error: Unmanaged<CFError>?
        guard let out = SecKeyCreateEncryptedData(key, raw ? .rsaEncryptionRaw : .rsaEncryptionPKCS1, data as CFData, &error) as Data? else {
            throw Bad(errorDescription: "RSA 加密失败")
        }
        return encode(out, o["outputEncoding"] as? String)
    }

    /// The RSAPublicKey inside a SubjectPublicKeyInfo, or nil when `d` is not one.
    private static func pkcs1(_ d: Data) -> Data? {
        let b = [UInt8](d)
        var i = 0
        func length() -> Int? {
            guard i < b.count else { return nil }
            var n = Int(b[i]); i += 1
            if n & 0x80 != 0 {
                let count = n & 0x7f
                guard count <= 4, i + count <= b.count else { return nil }
                n = 0
                for _ in 0..<count { n = n << 8 | Int(b[i]); i += 1 }
            }
            return n
        }
        guard b.first == 0x30 else { return nil }
        i = 1
        guard length() != nil, i < b.count, b[i] == 0x30 else { return nil }
        i += 1
        guard let algo = length() else { return nil }
        i += algo
        guard i < b.count, b[i] == 0x03 else { return nil }
        i += 1
        guard let bits = length(), i + bits <= b.count, bits > 1 else { return nil }
        return Data(b[(i + 1)..<(i + bits)])
    }
}
