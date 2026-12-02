import Foundation
import Security

/// Session cookies live in the keychain, in the default access group only, so re-signing works.
enum SecureStore {
    private static func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "app.gluspot.ios", kSecAttrAccount: account]
    }

    static func read(_ account: String) -> Data? {
        var q = query(account)
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    static func write(_ account: String, _ data: Data) {
        let q = query(account)
        let values: [CFString: Any] = [kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        if SecItemUpdate(q as CFDictionary, values as CFDictionary) == errSecItemNotFound {
            SecItemAdd(q.merging(values) { $1 } as CFDictionary, nil)
        }
    }

    static func delete(_ account: String) { SecItemDelete(query(account) as CFDictionary) }
}
