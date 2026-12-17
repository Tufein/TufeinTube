import Foundation
import Security

// MARK: - AuthTokenKey
//
// Keychain account names for the OAuth session. Kept stable so legacy
// single-account Keychain items remain readable during migration.

enum AuthTokenKey {
    static let accessToken = "st_access_token"
    static let refreshToken = "st_refresh_token"
    static let tokenExpiry = "st_token_expiry"
    static let accountName = "st_account_name"
    static let avatarURL = "st_avatar_url"
    static let sapisid = "st_sapisid"
    static let pageId = "st_page_id"
    static let gaiaId = "st_gaia_id"

    static let all: [String] = [
        accessToken, refreshToken, tokenExpiry, accountName,
        avatarURL, sapisid, pageId, gaiaId,
    ]
}

// MARK: - AuthKeychain
//
// Synchronous Keychain primitives shared by TokenManager (legacy single-account
// service) and AccountSessionStore (per-account services). Synchronous I/O lets
// actor initializers read the persisted session without an async hop.

enum AuthKeychain {

    static func get(service: String, key: String) -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
            let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(service: String, key: String, value: String?) {
        let deleteQuery: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
        ]
        SecItemDelete(deleteQuery as CFDictionary)
        guard let value, let data = value.data(using: .utf8) else { return }
        let addQuery: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock,
        ]
        SecItemAdd(addQuery as CFDictionary, nil)
    }

    static func delete(service: String, key: String) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key,
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func deleteAll(service: String) {
        for key in AuthTokenKey.all {
            delete(service: service, key: key)
        }
    }
}
