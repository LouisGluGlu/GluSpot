import CommonCrypto
import CryptoKit
import Foundation
import Security

/// NetEase request encryption (weapi and eapi). Same vectors as Android's NcmCryptoTest.
enum NcmCrypto {
    private static let iv = "0102030405060708"
    private static let presetKey = "0CoJUm6Qyw8W8jud"
    private static let eapiKey = "e82ckenh8dichen8"
    private static let publicKey = "MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDgtQn2JZ34ZC28NWYpAUd98iZ37BUrX/aKzmFbt7clFSs6sXqHauqKWqdtLkF2KexO40H1YTX8z2lSgBBOAxLsvaklV8k4cBFK9snQXE9/DDaFt6Rr7iVZMldczhC0JNgTz+SHXT6CBHuX3e9SdB1Ua44oncaTWz7OBGLbCiK45wIDAQAB"

    /// SecKey wants PKCS#1, so the 22-byte SubjectPublicKeyInfo prefix of a 1024-bit key is dropped.
    private static let rsaKey: SecKey? = {
        guard let spki = Data(base64Encoded: publicKey), spki.count > 22 else { return nil }
        let attrs: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        return SecKeyCreateWithData(Data(spki.dropFirst(22)) as CFData, attrs as CFDictionary, nil)
    }()

    private static func aes(_ input: Data, key: String, iv: String?) -> Data {
        let keyBytes = Array(key.utf8)
        let ivBytes = iv.map { Array($0.utf8) }
        let bytes = [UInt8](input)
        var out = [UInt8](repeating: 0, count: bytes.count + kCCBlockSizeAES128)
        let capacity = out.count
        var moved = 0
        let options = CCOptions(kCCOptionPKCS7Padding) | (iv == nil ? CCOptions(kCCOptionECBMode) : 0)
        let status = CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), options,
                             keyBytes, keyBytes.count, ivBytes, bytes, bytes.count, &out, capacity, &moved)
        precondition(status == kCCSuccess, "AES failed: \(status)")
        return Data(out.prefix(moved))
    }

    private static func cbcBase64(_ text: String, key: String) -> String {
        aes(Data(text.utf8), key: key, iv: iv).base64EncodedString()
    }

    static func rsaNoPadding(_ text: String) -> String {
        let raw = Data(text.utf8)
        let block = Data(repeating: 0, count: 128 - raw.count) + raw
        guard let key = rsaKey,
              let out = SecKeyCreateEncryptedData(key, .rsaEncryptionRaw, block as CFData, nil) as Data? else { return "" }
        return hex(out)
    }

    static func weapi(_ json: String, secretKey: String = randomKey()) -> [String: String] {
        ["params": cbcBase64(cbcBase64(json, key: presetKey), key: secretKey),
         "encSecKey": rsaNoPadding(String(secretKey.reversed()))]
    }

    static func eapi(uri: String, json: String) -> [String: String] {
        let digest = md5Hex("nobody\(uri)use\(json)md5forencrypt")
        let data = "\(uri)-36cd479b6b5-\(json)-36cd479b6b5-\(digest)"
        return ["params": hex(aes(Data(data.utf8), key: eapiKey, iv: nil)).uppercased()]
    }

    static func randomKey() -> String {
        let base62 = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        return String((0..<16).map { _ in base62.randomElement()! })
    }

    static func randomHex(_ count: Int) -> String { hex(Data((0..<count).map { _ in UInt8.random(in: 0...255) })) }

    /// The service's signature scheme is MD5; it protects nothing here.
    static func md5Hex(_ text: String) -> String { hex(Data(Insecure.MD5.hash(data: Data(text.utf8)))) }

    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
}
