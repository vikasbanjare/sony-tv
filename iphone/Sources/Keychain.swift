import Foundation
import Security

// The TV's pre-shared key is kept in the iPhone's Keychain, not in plain settings.
enum Keychain {
    private static let service = "TVRemote"
    private static let account = "psk"

    private static func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    // account: "psk" (the TV's key, the default) or another secret, such as "spotify".
    static func load(_ account: String = account) -> String {
        var query = base(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    static func save(_ value: String, _ account: String = account) {
        SecItemDelete(base(account) as CFDictionary)
        guard !value.isEmpty else { return }
        var item = base(account)
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }
}
