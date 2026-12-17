import Foundation

// MARK: - TokenManager
//
// Actor that owns all Keychain storage for OAuth tokens.
//
// AuthService creates and holds a TokenManager, reading initial token state
// via `initialSnapshot` (nonisolated — safe from synchronous init).
// Consumers that want to react to future token changes subscribe to `updates`.
//
// Since YT-10, AuthService stores multi-account sessions in
// `AccountSessionStore` (per-account Keychain services). TokenManager remains
// the backward-compatible single-account Keychain reader/writer and the
// migration source for legacy `st_*` items under `com.smarttube.auth`.

public actor TokenManager {

    // MARK: - Types

    public enum Update: Sendable {
        case refreshed(token: String?, expiresAt: Date?)
        case signedOut
    }

    public struct Snapshot: Sendable, Equatable {
        public let accessToken: String?
        public let refreshToken: String?
        public let tokenExpiry: Date?
        public let accountName: String?
        public let accountAvatarURL: URL?
        /// YouTube.com SAPISID cookie for WEB_CREATOR SAPISIDHASH auth.
        public let sapisid: String?
        /// Selected Brand Account (nil = primary account).
        public let pageId: String?
        /// Numeric Google Gaia ID from the OIDC id_token `sub` claim.
        public let gaiaId: String?

        public init(
            accessToken: String? = nil,
            refreshToken: String? = nil,
            tokenExpiry: Date? = nil,
            accountName: String? = nil,
            accountAvatarURL: URL? = nil,
            sapisid: String? = nil,
            pageId: String? = nil,
            gaiaId: String? = nil
        ) {
            self.accessToken = accessToken
            self.refreshToken = refreshToken
            self.tokenExpiry = tokenExpiry
            self.accountName = accountName
            self.accountAvatarURL = accountAvatarURL
            self.sapisid = sapisid
            self.pageId = pageId
            self.gaiaId = gaiaId
        }
    }

    public static let defaultKeychainService = "com.smarttube.auth"

    // MARK: - State

    private var accessToken: String?
    private var refreshToken: String?
    private var tokenExpiry: Date?
    private var accountName: String?
    private var accountAvatarURL: URL?
    private var sapisid: String?
    private var pageId: String?
    private var gaiaId: String?

    private let service: String

    // MARK: - Stream

    private var continuation: AsyncStream<Update>.Continuation?

    /// Subscribe to receive future token updates without polling AuthService.
    /// `nonisolated let` — accessible without `await`, safe cross-actor.
    public nonisolated let updates: AsyncStream<Update>

    // MARK: - Initial snapshot

    /// Snapshot of Keychain values at init time.
    /// `nonisolated let` — AuthService.init() reads this without `await`.
    public nonisolated let initialSnapshot: Snapshot

    // MARK: - Init

    public init(keychainService: String = TokenManager.defaultKeychainService) {
        service = keychainService

        var cont: AsyncStream<Update>.Continuation!
        let stream = AsyncStream<Update> { cont = $0 }
        updates = stream
        continuation = cont

        let snap = Snapshot(
            accessToken: Self.kcGet(service: keychainService, key: AuthTokenKey.accessToken),
            refreshToken: Self.kcGet(service: keychainService, key: AuthTokenKey.refreshToken),
            tokenExpiry: {
                guard
                    let rawExpiry = Self.kcGet(service: keychainService, key: AuthTokenKey.tokenExpiry)
                else { return nil }
                return ISO8601DateFormatter().date(from: rawExpiry)
            }(),
            accountName: Self.kcGet(service: keychainService, key: AuthTokenKey.accountName),
            accountAvatarURL: Self.kcGet(service: keychainService, key: AuthTokenKey.avatarURL)
                .flatMap(URL.init(string:)),
            sapisid: Self.kcGet(service: keychainService, key: AuthTokenKey.sapisid),
            pageId: Self.kcGet(service: keychainService, key: AuthTokenKey.pageId),
            gaiaId: Self.kcGet(service: keychainService, key: AuthTokenKey.gaiaId)
        )
        initialSnapshot = snap
        accessToken = snap.accessToken
        refreshToken = snap.refreshToken
        tokenExpiry = snap.tokenExpiry
        accountName = snap.accountName
        accountAvatarURL = snap.accountAvatarURL
        sapisid = snap.sapisid
        pageId = snap.pageId
        gaiaId = snap.gaiaId
    }

    // MARK: - Reads

    public func currentAccessToken() -> String? { accessToken }
    public func currentRefreshToken() -> String? { refreshToken }
    public func currentTokenExpiry() -> Date? { tokenExpiry }
    public func currentAccountName() -> String? { accountName }
    public func currentAvatarURL() -> URL? { accountAvatarURL }
    public func currentPageId() -> String? { pageId }
    public func currentGaiaId() -> String? { gaiaId }
    public func isSignedIn() -> Bool { accessToken != nil }

    // MARK: - Mutations

    public func setToken(
        access: String?,
        refresh: String?,
        expiry: Date?,
        accountName: String?,
        avatarURL: URL?,
        gaiaId: String? = nil
    ) {
        self.accessToken = access
        self.refreshToken = refresh
        self.tokenExpiry = expiry
        self.accountName = accountName
        self.accountAvatarURL = avatarURL
        self.gaiaId = gaiaId
        persistToKeychain()
        continuation?.yield(.refreshed(token: access, expiresAt: expiry))
    }

    /// Persists the SAPISID cookie to Keychain so it survives app restarts and
    /// is available on the next launch without requiring a fresh cookie exchange.
    public func setSAPISID(_ value: String?) {
        sapisid = value
        AuthKeychain.set(service: service, key: AuthTokenKey.sapisid, value: value)
    }

    public func setPageId(_ value: String?) {
        pageId = value
        AuthKeychain.set(service: service, key: AuthTokenKey.pageId, value: value)
    }

    public func setGaiaId(_ value: String?) {
        gaiaId = value
        AuthKeychain.set(service: service, key: AuthTokenKey.gaiaId, value: value)
    }

    public func clearToken() {
        accessToken = nil
        refreshToken = nil
        tokenExpiry = nil
        accountName = nil
        accountAvatarURL = nil
        sapisid = nil
        pageId = nil
        gaiaId = nil
        deleteFromKeychain()
        continuation?.yield(.signedOut)
    }

    // MARK: - Private Keychain I/O

    private func persistToKeychain() {
        let fmt = ISO8601DateFormatter()
        AuthKeychain.set(service: service, key: AuthTokenKey.accessToken, value: accessToken)
        AuthKeychain.set(service: service, key: AuthTokenKey.refreshToken, value: refreshToken)
        AuthKeychain.set(
            service: service, key: AuthTokenKey.tokenExpiry,
            value: tokenExpiry.map { fmt.string(from: $0) })
        AuthKeychain.set(service: service, key: AuthTokenKey.accountName, value: accountName)
        AuthKeychain.set(
            service: service, key: AuthTokenKey.avatarURL,
            value: accountAvatarURL?.absoluteString)
        AuthKeychain.set(service: service, key: AuthTokenKey.gaiaId, value: gaiaId)
    }

    private func deleteFromKeychain() {
        AuthKeychain.deleteAll(service: service)
    }

    // MARK: - Static (nonisolated) Keychain helpers
    // Static methods are nonisolated — safe to call from actor init.

    private static func kcGet(service: String, key: String) -> String? {
        AuthKeychain.get(service: service, key: key)
    }
}
