import Foundation

/// Request layer, following Android's NcmClient.kt. Cookies are managed by hand.
actor NcmClient {
    enum Crypto: Sendable { case weapi, eapi }

    private static let domain = "https://music.163.com"
    private static let eapiDomain = "https://interfacepc.music.163.com"
    private static let uaWeapi = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36 Edg/124.0.0.0"
    private static let uaEapi = "NeteaseMusic 9.0.90/5038 (iPhone; iOS 16.2; zh_CN)"

    private let session: URLSession
    private var jar: [String: String]
    private let wnmcid: String
    private let deviceId: String

    init() {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.httpCookieStorage = nil
        c.timeoutIntervalForRequest = 12
        session = URLSession(configuration: c)
        jar = SecureStore.read("netease").flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        func kept(_ key: String, _ make: () -> String) -> String {
            if let v = UserDefaults.standard.string(forKey: key) { return v }
            let v = make()
            UserDefaults.standard.set(v, forKey: key)
            return v
        }
        wnmcid = kept("ncm.wnmcid") {
            String((0..<6).map { _ in "abcdefghijklmnopqrstuvwxyz".randomElement()! }) + ".\(Int(Date().timeIntervalSince1970 * 1000)).01.0"
        }
        deviceId = kept("ncm.deviceId") { NcmCrypto.randomHex(16).uppercased() }
    }

    var loggedIn: Bool { !(jar["MUSIC_U"] ?? "").isEmpty }

    func clearSession() { jar = [:]; SecureStore.delete("netease") }

    /// 网页登录: the session NetEase's own page left behind. Only MUSIC_U (and __csrf, which weapi sends back)
    /// is taken; the phone number and the password never pass through GluSpot.
    func adoptWebSession(_ cookies: [String: String]) {
        guard let u = cookies["MUSIC_U"], !u.isEmpty else { return }
        set("MUSIC_U", u)
        if let c = cookies["__csrf"] { set("__csrf", c) }
        jar["MUSIC_A"] = nil
        save()
    }

    private func save() { if let d = try? JSONEncoder().encode(jar) { SecureStore.write("netease", d) } }

    private func set(_ name: String, _ value: String) {
        if value.isEmpty || value == "deleted" { jar[name] = nil } else { jar[name] = value }
    }

    private static let attributes: Set<String> = ["expires", "max-age", "domain", "path", "secure", "httponly", "samesite"]

    private func merge(response: HTTPURLResponse, body: Json) {
        let before = jar
        if let url = response.url, let fields = response.allHeaderFields as? [String: String] {
            for c in HTTPCookie.cookies(withResponseHeaderFields: fields, for: url) {
                // An already expired cookie is a deletion.
                set(c.name, (c.expiresDate.map { $0 < Date() } ?? false) ? "" : c.value)
            }
        }
        // Login answers carry the session in the body as well.
        let text = body.str("cookie")
        if text.contains("MUSIC_U=") {
            for part in text.components(separatedBy: ";") {
                let kv = part.trimmingCharacters(in: .whitespaces)
                guard let eq = kv.firstIndex(of: "="), eq != kv.startIndex else { continue }
                let name = String(kv[..<eq])
                if Self.attributes.contains(name.lowercased()) { continue }
                set(name, String(kv[kv.index(after: eq)...]))
            }
        }
        if jar != before { save() }
    }

    private func processed(_ crypto: Crypto) -> [String: String] {
        var c = jar
        let nuid = c["_ntes_nuid"] ?? NcmCrypto.randomHex(32)
        c["__remember_me"] = "true"
        c["ntes_kaola_ad"] = "1"
        c["_ntes_nuid"] = nuid
        let defaults = ["_ntes_nnid": "\(nuid),\(Int(Date().timeIntervalSince1970 * 1000))", "WNMCID": wnmcid, "WEVNSM": "1.0.0",
                        "osver": "Microsoft-Windows-10-Professional-build-19045-64bit",
                        "deviceId": deviceId, "os": "pc", "channel": "netease", "appver": "3.1.17.204416"]
        c.merge(defaults) { stored, _ in stored }
        if c["NMTID"] == nil, crypto == .weapi { c["NMTID"] = "00O" + NcmCrypto.randomHex(19) }
        if (c["MUSIC_U"] ?? "").isEmpty { c["MUSIC_A"] = c["MUSIC_A"] ?? "" }
        return c
    }

    /// One request; `uri` starts with /api/. Returns the decoded body.
    func request(_ uri: String, _ payload: Json = [:], _ crypto: Crypto = .eapi, cookies: [String: String] = [:], domain: String? = nil) async throws -> Json {
        let cookie = processed(crypto).merging(cookies) { $1 }
        let csrf = cookie["__csrf"] ?? ""
        var data = payload
        data["e_r"] = false
        let base: String, path: String
        let form: [String: String]
        let headers: [String: String]
        switch crypto {
        case .weapi:
            data["csrf_token"] = csrf
            headers = ["Referer": Self.domain, "User-Agent": Self.uaWeapi, "Cookie": Self.cookieText(cookie)]
            form = NcmCrypto.weapi(JsonText.encode(data))
            base = Self.domain
            path = "/weapi/"
        case .eapi:
            let now = Date().timeIntervalSince1970
            var h: [String: String] = [
                "osver": cookie["osver"] ?? "", "deviceId": cookie["deviceId"] ?? "", "os": cookie["os"] ?? "",
                "appver": cookie["appver"] ?? "", "versioncode": cookie["versioncode"] ?? "140",
                "mobilename": cookie["mobilename"] ?? "", "buildver": cookie["buildver"] ?? String(Int(now)),
                "resolution": cookie["resolution"] ?? "1920x1080", "__csrf": csrf, "channel": cookie["channel"] ?? "",
                "requestId": "\(Int(now * 1000))_" + String(format: "%04d", Int.random(in: 0...999)),
            ]
            for k in ["MUSIC_U", "MUSIC_A", "NMTID"] { if let v = cookie[k] { h[k] = v } }
            data["header"] = h
            headers = ["User-Agent": Self.uaEapi, "Cookie": Self.cookieText(h)]
            form = NcmCrypto.eapi(uri: uri, json: JsonText.encode(data))
            base = domain ?? Self.eapiDomain
            path = "/eapi/"
        }
        return try await post(base + path + String(uri.dropFirst(5)), form, headers, keepCookies: true)
    }

    /// A plain unsigned form POST.
    func plainPost(_ url: String, _ form: [String: String]) async throws -> Json {
        try await post(url, form, ["Referer": "https://music.163.com/", "Origin": "https://music.163.com",
                                   "User-Agent": "Mozilla/5.0"], keepCookies: false)
    }

    private func post(_ url: String, _ form: [String: String], _ headers: [String: String], keepCookies: Bool) async throws -> Json {
        guard let u = URL(string: url) else { throw NcmError(code: "invalid_request", message: "地址无效") }
        var r = URLRequest(url: u)
        r.httpMethod = "POST"
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(form.map { Self.enc($0.key) + "=" + Self.enc($0.value) }.joined(separator: "&").utf8)
        let answer: (Data, URLResponse)
        do { answer = try await session.data(for: r) } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw NcmError(code: "network", message: "网络连接失败")
        }
        guard let json = JsonText.object(answer.0) else {
            throw NcmError(code: "invalid_response", message: "音乐服务返回了无法识别的数据")
        }
        if keepCookies, let http = answer.1 as? HTTPURLResponse { merge(response: http, body: json) }
        return json
    }

    private static let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-*_")
    static func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
    private static func cookieText(_ c: [String: String]) -> String {
        c.map { enc($0.key) + "=" + enc($0.value) }.joined(separator: "; ")
    }
}
