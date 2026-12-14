import Foundation
import Security

/// The Keychain home of the signed-in accounts.
///
/// BDUSS opens every request and STOKEN signs the writes, so the account list is a
/// credential: it used to sit in UserDefaults, which a Finder or iCloud backup copies in
/// clear text and which no passcode protects. It lives here instead, as one generic
/// password item per service. `AfterFirstUnlockThisDeviceOnly` is the accessibility the
/// background sign-in task needs (it runs with the screen off) while still keeping the
/// item off another device and out of an encrypted backup.
enum KeychainStore {
    /// The service the session archive is filed under; tests pass their own.
    static let defaultService = "oolong.sessions"

    /// Writes one item, replacing an existing one. Returns whether the Keychain kept it.
    @discardableResult
    static func set(_ data: Data, account: String, service: String = defaultService) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let values: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let update = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if update == errSecSuccess { return true }
        // Nothing there yet: add it. Any other failure (no entitlement, a device that has
        // not been unlocked since boot) comes back as a plain false; the caller keeps the
        // in-memory copy either way.
        guard update == errSecItemNotFound else { return false }
        var add = query
        for (key, value) in values { add[key] = value }
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    /// Reads one item, or nil when it is missing or cannot be read.
    static func data(account: String, service: String = defaultService) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    /// Deletes one item; a missing item is not an error.
    static func remove(account: String, service: String = defaultService) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        _ = SecItemDelete(query as CFDictionary)
    }
}
