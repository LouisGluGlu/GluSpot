import Foundation
import Security

struct QqCredential: Codable, Equatable, Sendable { var musicid: String, musickey: String, loginType: Int, encryptUin: String }

/// One Android device as QQ sees it, made once and kept (Android QqDevice).
struct QqDevice: Codable, Sendable {
    var display = "QMAPI.\(digits(6)).001"
    var fingerprint = "xiaomi/iarim/sagit:10/eomam.200122.001/\(digits(7)):user/release-keys"
    var procVersion = "Linux 5.4.0-54-generic-\(hex(8)) (android-build@google.com)"
    var imei = Self.makeImei()
    var androidId = hex(16), openUdid = hex(32)
    var qimei = "", qimei36 = "", qimeiAt = Date.distantPast, uid = "", sid = ""

    static func digits(_ n: Int) -> String { String((0..<n).map { _ in "0123456789".randomElement()! }) }
    static func hex(_ n: Int) -> String { String((0..<n).map { _ in "0123456789abcdef".randomElement()! }) }
    private static func makeImei() -> String {
        let body = "86" + digits(12)
        var sum = 0
        for (i, c) in body.reversed().enumerated() {
            var d = c.wholeNumberValue ?? 0
            if i % 2 == 0 { d *= 2; if d > 9 { d -= 9 } }
            sum += d
        }
        return body + String((10 - sum % 10) % 10)
    }
}

enum QqLoginEvent: Sendable { case code(Data), scanned, done(Account), failed(String) }

/// QQ Music with the user's own account (Android QqMusic.kt, after @yakult-green-tea/qq-music-api 3.1.4, MIT).
/// Everything stays on the phone: the session in the keychain, nothing in logs.
actor QqMusic {
    static let liked = "qq:dir:201"
    private static let rejected: Set<Int> = [1000, 104401, 104400]
    private static let secret = "ZdJqM15EeO2zWc08", appKey = "0AND0HD6FE4HY80F", channel = "10003505"
    private static let modulus = "c4231830a2eb5fc2827170641e79d80fec51bda9a22e4b4ab37d1f205a4ae44d928cda25879f66a3429051663312a12"
        + "7faf8a246bdaaf63918417e90d7c95b5908aa6a2d0f852e4a6770294a548ac1c2fe8f1f252fb826f4ac86ab9a00e7ce4"
        + "7d002a56e7c4b51eb889acc60ca6adbc9f72e81f4d31b1dd7464805264530ab1d"
    private static let tiers: [(level: String, prefix: String, ext: String, bitrate: Int)] =
        [("standard", "M500", ".mp3", 128_000), ("exhigh", "M800", ".mp3", 320_000), ("lossless", "F000", ".flac", 999_000)]

    private let session: URLSession
    private var device: QqDevice
    private(set) var credential: QqCredential?
    private var dirs: [String: Int] = [:]

    init() {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.httpCookieStorage = nil
        c.timeoutIntervalForRequest = 15
        session = URLSession(configuration: c)
        credential = SecureStore.read("qq").flatMap { try? JSONDecoder().decode(QqCredential.self, from: $0) }
        device = SecureStore.read("qq.device").flatMap { try? JSONDecoder().decode(QqDevice.self, from: $0) } ?? QqDevice()
    }

    var loggedIn: Bool { credential != nil }
    private func keepDevice() { if let d = try? JSONEncoder().encode(device) { SecureStore.write("qq.device", d) } }
    func logout() { credential = nil; SecureStore.delete("qq") }
    private func error(_ m: String, _ code: Int = 0) -> NcmError { NcmError(code: code == 0 ? "qq" : "qq\(code)", message: m) }

    /// Tencent's edges sometimes drop a handshake; a fresh attempt goes through.
    private func fetch(_ r: URLRequest) async throws -> Data {
        var last: Error?
        for attempt in 1...3 {
            do {
                let (d, resp) = try await session.data(for: r)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw error("QQ 音乐请求失败") }
                return d
            } catch {
                if Task.isCancelled { throw CancellationError() }
                last = error
                try await Task.sleep(for: .milliseconds(300 * attempt))
            }
        }
        throw last is NcmError ? last! : error("网络连接失败")
    }

    private func post(_ url: String, _ body: Json, _ headers: [String: String]) async throws -> Json {
        var r = URLRequest(url: URL(string: url)!)
        r.httpMethod = "POST"
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(JsonText.encode(body).utf8)
        guard let o = JsonText.object(try await fetch(r)) else { throw error("QQ 音乐返回了无法识别的数据") }
        return o
    }

    /// One musicu call; returns req_0.data. `account` false: without the sign-in.
    private func call(_ module: String, _ method: String, _ param: Json, with given: QqCredential? = nil, account: Bool = true, _ overrides: Json = [:]) async throws -> Json {
        let cred = given ?? (account ? credential : nil), d = device
        var comm: Json = ["ct": 11, "cv": 14090008, "v": 14090008, "chid": Self.channel, "tmeAppID": "qqmusic", "QIMEI": d.qimei, "QIMEI36": d.qimei36,
                          "OpenUDID": d.openUdid, "udid": d.openUdid, "OpenUDID2": d.openUdid, "aid": d.androidId, "os_ver": "10", "phonetype": "MI 6",
                          "devicelevel": "29", "newdevicelevel": "29", "rom": d.fingerprint]
        if !d.uid.isEmpty { comm["uid"] = d.uid }
        if !d.sid.isEmpty { comm["sid"] = d.sid }
        var headers = ["User-Agent": "QQMusic 14090008(android 10)"]
        if let cred {
            comm["qq"] = cred.musicid
            comm["authst"] = cred.musickey
            comm["tmeLoginType"] = cred.loginType
            headers["Cookie"] = "uin=\(cred.musicid); qqmusic_uin=\(cred.musicid); qm_keyst=\(cred.musickey); qqmusic_key=\(cred.musickey)"
        }
        comm.merge(overrides) { $1 }
        let o = try await post("https://u.y.qq.com/cgi-bin/musicu.fcg", ["comm": comm, "req_0": ["module": module, "method": method, "param": param] as Json], headers)
        guard let item = o["req_0"] as? Json else { throw error("QQ 音乐没有回应") }
        let code = item.int("code") != 0 ? item.int("code") : o.int("code")
        if Self.rejected.contains(code) { throw error("QQ 音乐登录已失效", code) }
        if code != 0 { throw error("QQ 音乐请求失败（\(code)）", code) }
        return item.obj("data")
    }

    // MARK: device

    private static func rsa(_ data: Data) -> Data? {
        // PKCS#1: SEQUENCE { INTEGER modulus, INTEGER 65537 }
        var m: [UInt8] = [], i = modulus.startIndex
        while i < modulus.endIndex { let j = modulus.index(i, offsetBy: 2); m.append(UInt8(modulus[i..<j], radix: 16) ?? 0); i = j }
        let body = [0x02, 0x81, 0x81, 0x00] + m + [0x02, 0x03, 0x01, 0x00, 0x01]
        let der = Data([0x30, 0x81, UInt8(body.count)] + body)
        let attrs: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        guard let key = SecKeyCreateWithData(der as CFData, attrs as CFDictionary, nil) else { return nil }
        return SecKeyCreateEncryptedData(key, .rsaEncryptionPKCS1, data as CFData, nil) as Data?
    }

    private static func stamp(_ format: String, _ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = format
        return f.string(from: date)
    }

    private func ensureQimei() async throws {
        if !device.qimei.isEmpty, !device.qimei36.isEmpty, Date().timeIntervalSince(device.qimeiAt) < 86400 { return }
        let now = Date(), ts = Int(now.timeIntervalSince1970), crypt = QqDevice.hex(16), nonce = QqDevice.hex(16), d = device
        guard let sealed = Self.rsa(Data(crypt.utf8)) else { throw error("QQ 音乐设备注册失败") }
        let dated: Set<Int> = [1, 2, 13, 14, 17, 18, 21, 22, 25, 26, 29, 30, 33, 34, 37, 38]
        let month = Self.stamp("yyyy-MM", now) + "-01", a = QqDevice.digits(6), b = QqDevice.digits(9)
        let beacon = (1...40).map { k -> String in
            if dated.contains(k) { return "k\(k):\(month)\(a).\(b)" }
            if k == 3 { return "k3:0000000000000000" }
            if k == 4 { return "k4:" + QqDevice.hex(16).replacingOccurrences(of: "0", with: "1") }
            return "k\(k):\(Int.random(in: 0..<10000))"
        }.joined(separator: ";") + ";"
        let reserved: Json = ["harmony": "0", "clone": "0", "containe": "", "oz": "UhYmelwouA+V2nPWbOvLTgN2/m8jwGB+yUB5v9tysQg=", "oo": "Xecjt+9S1+f8Pz2VLSxgpw==",
                              "kelong": "0", "uptimes": Self.stamp("yyyy-MM-dd HH:mm:ss", now.addingTimeInterval(-Double(Int.random(in: 0...14400)))), "multiUser": "0",
                              "bod": "Xiaomi", "dv": "sagit", "firstLevel": "", "manufact": "Xiaomi", "name": "MI 6", "host": "se.infra", "kernel": d.procVersion]
        let payload: Json = ["androidId": d.androidId, "platformId": 1, "appKey": Self.appKey, "appVersion": "14.9.0.8", "beaconIdSrc": beacon, "brand": "Xiaomi",
                             "channelId": Self.channel, "cid": "", "imei": d.imei, "imsi": "", "mac": "", "model": "MI 6", "networkType": "unknown", "oaid": "",
                             "osVersion": "Android 10,level 29", "qimei": "", "qimei36": "", "sdkVersion": "1.2.13.6", "targetSdkVersion": "33", "audit": "", "userId": "{}",
                             "packageId": "com.tencent.qqmusic", "deviceType": "Phone", "sdkName": "", "reserved": JsonText.encode(reserved)]
        let key = sealed.base64EncodedString(), params = NcmCrypto.aes(Data(JsonText.encode(payload).utf8), key: crypt, iv: crypt).base64EncodedString()
        let extra = "{\"appKey\":\"\(Self.appKey)\"}"
        let sign = NcmCrypto.md5Hex(key + params + "\(ts * 1000)" + nonce + Self.secret + extra)
        let o = try await post("https://api.tencentmusic.com/tme/trpc/proxy",
                               ["app": 0, "os": 1, "qimeiParams": ["key": key, "params": params, "time": "\(ts)", "nonce": nonce, "sign": sign, "extra": extra] as Json],
                               ["method": "GetQimei", "service": "trpc.tme_datasvr.qimeiproxy.QimeiProxy", "appid": "qimei_qq_android",
                                "sign": NcmCrypto.md5Hex("qimei_qq_androidpzAuCmaFAaFaHrdakPjLIEqKrGnSOOvH\(ts)"), "user-agent": "QQMusic", "timestamp": "\(ts)"])
        let inner = (o["data"] as? String).flatMap { JsonText.object(Data($0.utf8)) } ?? o.obj("data"), data = inner.obj("data")
        if data.str("q16").isEmpty || data.str("q36").isEmpty { throw error("QQ 音乐设备注册失败") }
        device.qimei = data.str("q16")
        device.qimei36 = data.str("q36")
        device.qimeiAt = now
        keepDevice()
    }

    private func refreshSession() async throws {
        let s = try await call("music.getSession.session", "GetSession", ["uid": device.uid, "vkey": 0, "caller": 0], account: false).obj("session")
        if s.str("uid").isEmpty || s.str("sid").isEmpty { throw error("QQ 音乐会话初始化失败") }
        device.uid = s.str("uid")
        device.sid = s.str("sid")
        keepDevice()
    }

    // MARK: sign-in

    /// One QR sign-in: the code (only once its events are listened for), scanned, then done or failed.
    func login(_ event: @Sendable (QqLoginEvent) async -> Void) async {
        do {
            try await ensureQimei()
            try await refreshSession()
            let qr = try await call("music.login.LoginServer", "CreateQRCode", ["tmeAppID": "qqmusic", "ct": 11, "cv": 14090008], account: false, ["ct": 23, "cv": 0])
            let id = qr.str("qrcodeID"), text = qr.str("qrcode")
            guard !id.isEmpty, let png = Data(base64Encoded: text.split(separator: ",").last.map(String.init) ?? "", options: .ignoreUnknownCharacters), png.count > 8 else {
                throw error("QQ 音乐二维码获取失败")
            }
            var mqtt = QqPush(session)
            defer { mqtt.close() }
            try await mqtt.connect(id)
            try await mqtt.subscribe(id)
            await event(.code(png))
            let deadline = Date().addingTimeInterval(180)
            var reconnects = 0
            while !Task.isCancelled {
                let left = deadline.timeIntervalSinceNow
                if left <= 0 { await event(.failed("二维码已过期")); return }
                let next: (type: String, payload: Json)?
                do { next = try await mqtt.nextPublish(left) } catch {
                    if Task.isCancelled { return }
                    // The broker drops a quiet listener now and then; the code stays valid.
                    reconnects += 1
                    if reconnects > 20 { throw error }
                    mqtt.close()
                    try await Task.sleep(for: .milliseconds(min(3000, 300 * reconnects)))
                    mqtt = QqPush(session)
                    if (try? await mqtt.connect(id)) != nil { try? await mqtt.subscribe(id) }
                    continue
                }
                guard let next else { continue }
                switch next.type {
                case "scanned": await event(.scanned)
                case "cookies", "authorized": await event(.done(try await finish(id, next.payload))); return
                case "canceled": await event(.failed("已在手机上取消")); return
                case "timeout": await event(.failed("二维码已过期")); return
                case "loginFailed": await event(.failed("QQ 音乐拒绝了这次登录")); return
                default: break
                }
            }
        } catch {
            if !Task.isCancelled { await event(.failed((error as? NcmError)?.message ?? "QQ 音乐登录失败")) }
        }
    }

    private func finish(_ qr: String, _ payload: Json) async throws -> Account {
        let c = payload.obj("cookies"), id = c.obj("qqmusic_uin").str("value"), token = c.obj("qqmusic_key").str("value")
        if id.isEmpty || token.isEmpty { throw error("QQ 音乐没有给出登录凭证") }
        var cred = QqCredential(musicid: id, musickey: token, loginType: 6, encryptUin: "")
        if let d = try? await call("music.login.LoginServer", "Login", ["musicid": Int(id) ?? 0, "qrCodeID": qr, "token": token], account: false, ["tmeLoginType": 6]) {
            let mid = d.str("str_musicid").isEmpty || d.str("str_musicid") == "0" ? d.str("musicid") : d.str("str_musicid")
            if !mid.isEmpty, !d.str("musickey").isEmpty { cred = QqCredential(musicid: mid, musickey: d.str("musickey"), loginType: d.int("loginType", 6), encryptUin: d.str("encryptUin")) }
        }
        let account = try await profile(cred)
        credential = cred
        if let d = try? JSONEncoder().encode(cred) { SecureStore.write("qq", d) }
        return account
    }

    private func profile(_ cred: QqCredential) async throws -> Account {
        let d = try await call("music.UserInfo.userInfoServer", "GetLoginUserInfo", [:], with: cred)
        let i = d["info"] is Json ? d.obj("info") : d
        func first(_ k: String...) -> String { k.lazy.map { i.str($0) }.first { !$0.isEmpty } ?? "" }
        let nick = first("nick", "nickname")
        return Account(userId: cred.musicid, nickname: nick.isEmpty ? "QQ 音乐用户" : nick, avatarUrl: Art.https(first("logo", "avatarUrl")))
    }

    /// The signed-in profile; nil (and signed out) when QQ no longer takes the session.
    func account() async -> Account? {
        guard let cred = credential else { return nil }
        do { return try await profile(cred) } catch {
            if let e = error as? NcmError, Self.rejected.contains(where: { e.code == "qq\($0)" }) { logout(); return nil }
            return Account(userId: cred.musicid, nickname: "QQ 音乐", avatarUrl: "")
        }
    }

    // MARK: catalog

    private static func cover(_ p: Json) -> String {
        Art.https(["bigpicUrl", "picUrl", "picurl", "coverUrl", "logo", "albumPicUrl"].lazy.map { p.str($0) }.first { !$0.isEmpty } ?? "")
    }

    func playlists() async throws -> [Playlist] {
        guard let cred = credential else { return [] }
        var out: [Playlist] = []
        for p in try await call("music.musicasset.PlaylistBaseRead", "GetPlaylistByUin", ["uin": cred.musicid]).list("v_playlist") {
            let dir = p.int("dirId", p.int("dirid")), id = dir == 201 ? Self.liked : "qq:tid:" + p.str("tid")
            dirs[id] = dir
            let name = p.str("dirName").isEmpty ? p.str("title") : p.str("dirName")
            out.append(Playlist(id: id, title: dir == 201 ? "我喜欢" : name, artworkUrl: Self.cover(p), trackCount: p.int("songNum", p.int("song_cnt")), owned: true))
        }
        if !cred.encryptUin.isEmpty, let fav = try? await call("music.musicasset.PlaylistFavRead", "CgiGetPlaylistFavInfo", ["uin": cred.encryptUin, "offset": 0, "size": 100]) {
            for p in fav.list("v_list") {
                out.append(Playlist(id: "qq:tid:" + p.str("tid"), title: p.str("name").isEmpty ? p.str("dirName") : p.str("name"),
                                    artworkUrl: Self.cover(p), trackCount: p.int("songnum", p.int("songNum")), owned: false))
            }
        }
        var seen: Set<String> = []
        return out.filter { seen.insert($0.id).inserted }
    }

    func playlistTracks(_ id: String) async throws -> [Song] {
        guard let cred = credential else { throw error("登录 QQ 音乐后才能查看") }
        var songs: [Song] = []
        if id.hasPrefix("qq:dir:") {
            var begin = 0
            while begin < 2000 {
                let d = try await call("music.srfDissInfo.DissInfo", "CgiGetDiss", ["disstid": 0, "dirid": Int(id.dropFirst(7)) ?? 201, "tag": true, "song_begin": begin,
                                       "song_num": 100, "userinfo": true, "orderlist": true, "enc_host_uin": cred.encryptUin])
                let page = d.list("songlist").compactMap(QqSong.song)
                songs += page
                begin += 100
                if page.isEmpty || songs.count >= d.int("total_song_num", .max) { break }
            }
        } else if let tid = Int(id.replacingOccurrences(of: "qq:tid:", with: "")) {
            songs = try await call("music.srfDissInfo.aiDissInfo", "uniform_get_Dissinfo", ["disstid": tid, "userinfo": 1, "tag": 1, "orderlist": 1, "song_begin": 0,
                                   "song_num": 1000, "onlysonglist": 0, "enc_host_uin": ""]).list("songlist").compactMap(QqSong.song)
        }
        return songs
    }

    /// Adds a song to 我喜欢 or takes it out; 80092 means it already was (or wasn't) there.
    func like(_ songId: String, _ on: Bool) async throws {
        guard let n = Int(QqSong.number(songId)) else { throw error("这首歌没有 QQ 音乐编号") }
        do {
            _ = try await call("music.musicasset.PlaylistDetailWrite", on ? "AddSonglist" : "DelSonglist",
                               ["dirId": 201, "tid": 0, "bFmtUtf8": true, "v_songInfo": [["songId": n, "songType": 0] as Json]])
        } catch let e as NcmError where e.code == "qq80092" {}
    }

    private func dir(_ playlistId: String) async throws -> Int {
        if playlistId == Self.liked { return 201 }
        if dirs[playlistId] == nil { _ = try? await playlists() }
        guard let d = dirs[playlistId] else { throw error("找不到这个 QQ 歌单") }
        return d
    }

    /// Songs (numeric ids) into one of the user's playlists or out of it; 80092: already so.
    func setInPlaylist(_ playlistId: String, _ numbers: [String], add: Bool) async throws {
        if numbers.isEmpty { return }
        let d = try await dir(playlistId)
        do {
            _ = try await call("music.musicasset.PlaylistDetailWrite", add ? "AddSonglist" : "DelSonglist",
                               ["dirId": d, "tid": 0, "bFmtUtf8": true, "v_songInfo": numbers.compactMap(Int.init).map { ["songId": $0, "songType": 0] as Json }])
        } catch let e as NcmError where e.code == "qq80092" {}
    }

    /// Deletes one of the user's own playlists (我喜欢 never).
    func deletePlaylist(_ playlistId: String) async throws {
        if playlistId == Self.liked { throw error("「我喜欢」不能删除") }
        _ = try await call("music.musicasset.PlaylistBaseWrite", "DelPlaylist", ["dirId": try await dir(playlistId)])
    }

    /// QQ 漫游: the account's 猜你喜欢 radio. The call is the client's, unconfirmed on Android too.
    func roam() async throws -> [Song] {
        let d = try await call("music.radioProxy.MbTrackRadioSvr", "get_radio_track", ["id": 99, "num": 10, "from": 0, "scene": 0, "song_ids": [Any](), "ext": Json()])
        return (["tracks", "songlist", "data"].lazy.map { d.list($0) }.first { !$0.isEmpty } ?? []).compactMap(QqSong.song)
    }

    /// The client's own search, which needs the device context when nobody is signed in; else the web's.
    func search(_ query: String) async -> [Song] {
        if credential == nil {
            try? await ensureQimei()
            if device.uid.isEmpty { try? await refreshSession() }
        }
        for method in ["DoSearchForQQMusicDesktop", "DoSearchForQQMusicLite", "DoSearchForQQMusicMobile"] {
            if Task.isCancelled { return [] }
            guard let d = try? await call("music.search.SearchCgiService", method, ["query": query, "search_type": 0, "num_per_page": 30, "page_num": 1,
                                                                                    "searchid": QqDevice.hex(16), "highlight": 0, "grp": 1]) else { continue }
            let b = d.obj("body")
            let songs = [b.obj("song").list("list"), b.list("item_song"), b.obj("item_song").list("items")].lazy.map { $0.compactMap(QqSong.song) }.first { !$0.isEmpty }
            if let songs { return songs }
        }
        return await MoreSearch.qq(query)
    }

    /// A playable address at the level asked for, trying lower tiers when refused.
    func stream(_ id: String, level: String) async throws -> AudioStream {
        guard let m = QqSong.mids(id) else { throw error("不是 QQ 音乐的歌曲") }
        let want = ["standard": 0, "higher": 0, "exhigh": 1][level] ?? 2
        for t in Self.tiers[0...want].reversed() {
            guard let d = try? await call("music.vkey.GetVkey", "UrlGetVkey", ["filename": ["\(t.prefix)\(m.mid)\(m.media)\(t.ext)"], "guid": QqDevice.hex(32),
                                          "songmid": [m.mid], "songtype": [0], "uin": credential?.musicid ?? "0", "ctx": 0]) else { continue }
            let purl = d.list("midurlinfo").first?.str("purl") ?? ""
            if purl.isEmpty { continue }
            let sip = (d["sip"] as? [Any] ?? []).compactMap { $0 as? String }.filter { !$0.isEmpty }
            let host = sip.first { !$0.hasPrefix("http://ws") } ?? sip.first ?? "http://sjy6.stream.qqmusic.qq.com/"
            if let url = URL(string: Art.https(host + purl)) { return AudioStream(url: url, level: t.level, bitrate: t.bitrate, type: String(t.ext.dropFirst()), trial: false) }
        }
        throw error(credential == nil ? "登录 QQ 音乐后才能播放" : "QQ 音乐没有这首歌的播放权限")
    }

    /// The same song on QQ, when it has a confident match.
    func twin(_ song: Song) async -> String? {
        var best: String?, top = 2
        for h in await search([song.title, song.artist].filter { !$0.isEmpty }.joined(separator: " ")) where TrackMatch.sameSinger(song.artist, h.artist) && TrackMatch.sameVersion(song.title, h.title) {
            let s = LyricService.score(song, h.title, h.artist, h.durationMs)
            if s > top { best = h.id; top = s }
        }
        return best
    }
}

/// Just enough MQTT 5 over a WebSocket for QQ's QR events (Android's Mqtt).
final class QqPush: @unchecked Sendable {
    private let session: URLSession
    private var socket: URLSessionWebSocketTask?
    private var buffer: [UInt8] = []
    private var pinger: Task<Void, Never>?

    init(_ s: URLSession) { session = s }

    struct Broken: LocalizedError { var errorDescription: String? { "QQ 音乐推送连接断开" } }

    static func varInt(_ v: Int) -> [UInt8] {
        var out: [UInt8] = [], n = v
        repeat { let d = UInt8(n % 128); n /= 128; out.append(n > 0 ? d | 0x80 : d) } while n > 0
        return out
    }
    static func readVarInt(_ b: [UInt8], _ at: Int) throws -> (value: Int, size: Int)? {
        var mul = 1, v = 0
        for i in 0..<4 {
            guard at + i < b.count else { return nil }
            v += Int(b[at + i] & 0x7F) * mul
            if b[at + i] & 0x80 == 0 { return (v, i + 1) }
            mul *= 128
        }
        throw Broken()
    }
    private static func utf8(_ s: String) -> [UInt8] { let d = Array(s.utf8); return [UInt8(d.count >> 8), UInt8(d.count & 255)] + d }
    private static func props(_ auth: String?, _ users: [(String, String)]) -> [UInt8] {
        let d = (auth.map { [0x15] + utf8($0) } ?? []) + users.flatMap { [0x26] + utf8($0.0) + utf8($0.1) }
        return varInt(d.count) + d
    }
    private static func wrap(_ head: UInt8, _ body: [UInt8]) -> [UInt8] { [head] + varInt(body.count) + body }

    static func connectPacket(_ client: String, _ qr: String) -> [UInt8] {
        wrap(0x10, utf8("MQTT") + [5, 2, 0, 45] + props("pass", [("tmeAppID", "qqmusic"), ("business", "management"), ("hashTag", qr),
                                                                  ("clientTag", "management.user"), ("userID", qr)]) + utf8(client))
    }

    /// Properties at `at`: where they end, the server reference, the user properties.
    static func properties(_ b: [UInt8], _ at: Int) throws -> (end: Int, reference: String, users: [String: String]) {
        guard let l = try readVarInt(b, at) else { throw Broken() }
        var c = at + l.size, reference = "", users: [String: String] = [:]
        let end = c + l.value
        guard end <= b.count else { throw Broken() }
        func text() throws -> String {
            guard c + 2 <= end else { throw Broken() }
            let n = Int(b[c]) << 8 | Int(b[c + 1])
            guard c + 2 + n <= end else { throw Broken() }
            defer { c += 2 + n }
            return String(decoding: b[(c + 2)..<(c + 2 + n)], as: UTF8.self)
        }
        while c < end {
            let id = b[c]
            c += 1
            switch id {
            case 0x26: let k = try text(); users[k] = try text()
            case 0x1C: reference = try text()
            case 0x03, 0x08, 0x12, 0x15, 0x1A, 0x1F, 0x09, 0x16: _ = try text()
            case 0x13, 0x21, 0x22, 0x23: c += 2
            case 0x02, 0x11, 0x18, 0x27: c += 4
            case 0x01, 0x17, 0x19, 0x24, 0x25, 0x28, 0x29, 0x2A: c += 1
            case 0x0B: guard let v = try readVarInt(b, c) else { throw Broken() }; c += v.size
            default: throw Broken()
            }
        }
        return (end, reference, users)
    }

    private func send(_ b: [UInt8]) async throws { try await socket?.send(.data(Data(b))) }

    private func next(_ seconds: Double) async throws -> [UInt8] {
        let limit = Date().addingTimeInterval(seconds)
        while true {
            if buffer.count >= 2, let l = try Self.readVarInt(buffer, 1), 1 + l.size + l.value <= buffer.count {
                let p = Array(buffer[0..<(1 + l.size + l.value)])
                buffer.removeFirst(p.count)
                return p
            }
            guard let socket, limit.timeIntervalSinceNow > 0 else { throw Broken() }
            let m = try await withThrowingTaskGroup(of: URLSessionWebSocketTask.Message.self) { g in
                g.addTask { try await socket.receive() }
                g.addTask { try await Task.sleep(for: .seconds(max(0.01, limit.timeIntervalSinceNow))); socket.cancel(); throw Broken() }
                defer { g.cancelAll() }
                guard let r = try await g.next() else { throw Broken() }
                return r
            }
            if case .data(let d) = m { buffer += Array(d) }
        }
    }

    func connect(_ qr: String) async throws {
        var path = "/ws/handshake"
        for redirect in 0...3 {
            socket?.cancel()
            buffer = []
            // The session's timeout also ends a quiet socket: longer here than a code lives.
            var r = URLRequest(url: URL(string: "wss://mu.y.qq.com" + path)!, timeoutInterval: 240)
            r.setValue("mqtt", forHTTPHeaderField: "Sec-WebSocket-Protocol")
            let s = session.webSocketTask(with: r)
            socket = s
            s.resume()
            try await send(Self.connectPacket("\(Int(Date().timeIntervalSince1970 * 1000))\(Int.random(in: 1000...9999))", qr))
            let p = try await next(20)
            guard let l = try Self.readVarInt(p, 1), p.count > 2 + l.size else { throw Broken() }
            let reason = p[2 + l.size]
            if reason == 0 {
                pinger = Task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(30)); try? await s.send(.data(Data([0xC0, 0]))) } }
                return
            }
            let reference = try Self.properties(p, 3 + l.size).reference
            guard reason == 0x9C || reason == 0x9D, !reference.isEmpty, redirect < 3 else { throw Broken() }
            var parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            if parts.last == "" { parts.removeLast() }
            if parts.last?.contains(":") == true { parts[parts.count - 1] = reference } else { parts.append(reference) }
            path = parts.joined(separator: "/")
        }
    }

    func subscribe(_ qr: String) async throws {
        try await send(Self.wrap(0x82, [0, 1] + Self.props(nil, [("authorization", "tmelogin"), ("pubsub", "unicast")]) + Self.utf8("management.qrcode_login/" + qr) + [0]))
        while true {
            let p = try await next(20)
            if p[0] >> 4 == 9 { if (p.last ?? 0xFF) >= 0x80 { throw Broken() }; return }
        }
    }

    /// The next PUBLISH's event and payload; nil for other packets.
    func nextPublish(_ seconds: Double) async throws -> (type: String, payload: Json)? {
        let p = try await next(seconds)
        guard p[0] >> 4 == 3, let l = try Self.readVarInt(p, 1), p.count > 2 + l.size else { return nil }
        var c = 1 + l.size
        c += 2 + (Int(p[c]) << 8 | Int(p[c + 1]))
        if (p[0] >> 1) & 3 > 0 { c += 2 }
        let x = try Self.properties(p, c)
        return (x.users["type"] ?? "", JsonText.object(Data(p[x.end...])) ?? [:])
    }

    func close() { pinger?.cancel(); socket?.cancel(with: .normalClosure, reason: nil); socket = nil }
}
