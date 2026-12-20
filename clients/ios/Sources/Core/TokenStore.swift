import Foundation
import Security

enum TokenStore {
    private static let key = "server_api_token"
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Bundle.main.bundleIdentifier!,
         kSecAttrAccount as String: key]
    }

    static func read() -> String {
        var lookup = query
        lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &result)
        if status == errSecSuccess, let bytes = result as? Data {
            return String(decoding: bytes, as: UTF8.self)
        }
        guard status == errSecItemNotFound,
              let previous = UserDefaults.standard.string(forKey: key) else { return "" }
        _ = save(previous)
        return previous
    }

    static func save(_ value: String) -> Bool {
        var status: OSStatus
        if value.isEmpty {
            status = SecItemDelete(query as CFDictionary)
            if status == errSecItemNotFound { status = errSecSuccess }
        } else {
            let attrs: [String: Any] = [
                kSecValueData as String: Data(value.utf8),
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            ]
            status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
            if status == errSecItemNotFound {
                status = SecItemAdd(query.merging(attrs) { _, new in new } as CFDictionary, nil)
            }
        }
        if status == errSecSuccess { UserDefaults.standard.removeObject(forKey: key) }
        return status == errSecSuccess
    }
}
