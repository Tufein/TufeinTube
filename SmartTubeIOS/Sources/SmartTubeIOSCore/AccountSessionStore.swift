import Foundation

// MARK: - AccountStatus

/// Persisted session status of a registered account.
public enum AccountStatus: String, Codable, Hashable, Sendable {
    /// Tokens are present and the account can be switched to.
    case signedIn
    /// Google rejected the refresh token (or re-auth failed). Tokens are cleared
    /// but the account metadata stays so the user can sign in again.
    case reauthRequired
}

// MARK: - RegisteredAccount

/// Persisted metadata for one signed-in Google account. Tokens are never stored
/// here — they live in the Keychain service derived from the account ID.
public struct RegisteredAccount: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public var gaiaId: String?
    public var accountName: String?
    public var avatarURL: URL?
    /// Selected Brand Account for this account (nil = primary channel).
    public var activePageId: String?
    public var status: AccountStatus
    public let addedAt: Date
    public var lastUsedAt: Date?

    public init(
        id: String = UUID().uuidString,
        gaiaId: String? = nil,
        accountName: String? = nil,
        avatarURL: URL? = nil,
        activePageId: String? = nil,
        status: AccountStatus = .signedIn,
        addedAt: Date = Date(),
        lastUsedAt: Date? = nil
    ) {
        self.id = id
        self.gaiaId = gaiaId
        self.accountName = accountName
        self.avatarURL = avatarURL
        self.activePageId = activePageId
        self.status = status
        self.addedAt = addedAt
        self.lastUsedAt = lastUsedAt
    }

    public var isSignedIn: Bool { status == .signedIn }
}

// MARK: - AccountIdentity

/// Identity returned by a completed sign-in flow (id_token `sub` + accounts_list).
public struct AccountIdentity: Sendable, Equatable {
    public var gaiaId: String?
    public var accountName: String?
    public var avatarURL: URL?

    public init(gaiaId: String? = nil, accountName: String? = nil, avatarURL: URL? = nil) {
        self.gaiaId = gaiaId
        self.accountName = accountName
        self.avatarURL = avatarURL
    }
}

// MARK: - AccountSessionSnapshot

/// Immutable view of all registered accounts plus their per-account token snapshots.
public struct AccountSessionSnapshot: Sendable, Equatable {
    public let accounts: [RegisteredAccount]
    public let activeAccountID: String?
    public let tokensByAccountID: [String: TokenManager.Snapshot]

    public init(
        accounts: [RegisteredAccount],
        activeAccountID: String?,
        tokensByAccountID: [String: TokenManager.Snapshot]
    ) {
        self.accounts = accounts
        self.activeAccountID = activeAccountID
        self.tokensByAccountID = tokensByAccountID
    }

    public var activeAccount: RegisteredAccount? {
        guard let activeAccountID else { return nil }
        return accounts.first { $0.id == activeAccountID }
    }

    public var activeTokens: TokenManager.Snapshot? {
        guard let activeAccountID else { return nil }
        return tokensByAccountID[activeAccountID]
    }
}

// MARK: - AccountUpsertResult

public struct AccountUpsertResult: Sendable, Equatable {
    public let account: RegisteredAccount
    public let tokens: TokenManager.Snapshot
    public let snapshot: AccountSessionSnapshot
    public let isNew: Bool

    public init(
        account: RegisteredAccount,
        tokens: TokenManager.Snapshot,
        snapshot: AccountSessionSnapshot,
        isNew: Bool
    ) {
        self.account = account
        self.tokens = tokens
        self.snapshot = snapshot
        self.isNew = isNew
    }
}

// MARK: - AccountDefaults

/// Sendable wrapper around UserDefaults (documented thread-safe) so suites can
/// be injected across the AccountSessionStore actor boundary under Swift 6.
public struct AccountDefaults: @unchecked Sendable {
    public let userDefaults: UserDefaults

    public init(_ userDefaults: UserDefaults) {
        self.userDefaults = userDefaults
    }
}

// MARK: - AccountSessionStore
//
// Persists registered-account metadata (JSON in UserDefaults — never tokens)
// and stores each account's tokens in an isolated Keychain service derived from
// its stable ID: "<baseService>.account.<id>".
//
// Legacy single-account items stored directly under `<baseService>` (service
// "com.smarttube.auth", keys "st_*") are migrated once into a registered
// account, then removed so the old token cannot linger or leak into another
// account. All reads/writes are synchronous Keychain calls inside the actor;
// the nonisolated `initialSnapshot` lets @MainActor AuthService load its state
// synchronously at init.

public actor AccountSessionStore {

    public static let defaultsKey = "tufein.accounts.registered.v1"

    private struct Envelope: Codable, Equatable {
        var accounts: [RegisteredAccount]
        var activeAccountID: String?
    }

    private let keychainService: String
    private let defaults: UserDefaults
    private var envelope: Envelope
    private var tokensByAccountID: [String: TokenManager.Snapshot]

    /// Snapshot computed at initialization (including legacy migration).
    nonisolated public let initialSnapshot: AccountSessionSnapshot

    // MARK: - Init

    public init(
        keychainService: String = TokenManager.defaultKeychainService,
        defaults configuredDefaults: AccountDefaults = AccountDefaults(.standard)
    ) {
        let defaults = configuredDefaults.userDefaults
        self.keychainService = keychainService
        self.defaults = defaults

        let persisted: Envelope? = {
            guard let data = defaults.data(forKey: Self.defaultsKey) else { return nil }
            return try? JSONDecoder().decode(Envelope.self, from: data)
        }()

        if var loaded = persisted {
            var normalized = loaded
            if let active = normalized.activeAccountID,
                !normalized.accounts.contains(where: { $0.id == active })
            {
                normalized.activeAccountID = normalized.accounts.first?.id
            }
            var tokens: [String: TokenManager.Snapshot] = [:]
            for account in normalized.accounts {
                tokens[account.id] = Self.loadTokens(
                    service: Self.accountKeychainService(base: keychainService, accountID: account.id))
            }
            envelope = normalized
            tokensByAccountID = tokens
            initialSnapshot = AccountSessionSnapshot(
                accounts: normalized.accounts,
                activeAccountID: normalized.activeAccountID,
                tokensByAccountID: tokens
            )
            if normalized != loaded {
                loaded = normalized
                Self.persistEnvelope(loaded, defaults: defaults)
            }
        } else {
            let legacy = Self.loadTokens(service: keychainService)
            if legacy.accessToken != nil || legacy.refreshToken != nil {
                let now = Date()
                let id = UUID().uuidString
                let account = RegisteredAccount(
                    id: id,
                    gaiaId: Self.nonEmpty(legacy.gaiaId),
                    accountName: legacy.accountName,
                    avatarURL: legacy.accountAvatarURL,
                    activePageId: legacy.pageId,
                    status: .signedIn,
                    addedAt: now,
                    lastUsedAt: now
                )
                let stored = TokenManager.Snapshot(
                    accessToken: legacy.accessToken,
                    refreshToken: legacy.refreshToken,
                    tokenExpiry: legacy.tokenExpiry,
                    accountName: account.accountName,
                    accountAvatarURL: account.avatarURL,
                    sapisid: legacy.sapisid,
                    pageId: account.activePageId,
                    gaiaId: account.gaiaId
                )
                let derived = Self.accountKeychainService(base: keychainService, accountID: id)
                Self.saveTokens(stored, service: derived)
                AuthKeychain.deleteAll(service: keychainService)
                let migrated = Envelope(accounts: [account], activeAccountID: id)
                Self.persistEnvelope(migrated, defaults: defaults)
                envelope = migrated
                tokensByAccountID = [id: stored]
                initialSnapshot = AccountSessionSnapshot(
                    accounts: [account],
                    activeAccountID: id,
                    tokensByAccountID: [id: stored]
                )
            } else {
                let empty = Envelope(accounts: [], activeAccountID: nil)
                envelope = empty
                tokensByAccountID = [:]
                initialSnapshot = AccountSessionSnapshot(
                    accounts: [], activeAccountID: nil, tokensByAccountID: [:])
            }
        }
    }

    // MARK: - Keychain service naming

    /// Keychain service holding one account's tokens. The legacy single-account
    /// service (`baseService` itself) remains the migration source and default.
    public static func accountKeychainService(
        base: String = TokenManager.defaultKeychainService,
        accountID: String
    ) -> String {
        "\(base).account.\(accountID)"
    }

    // MARK: - Reads

    public func snapshot() -> AccountSessionSnapshot {
        makeSnapshot()
    }

    public func tokens(for accountID: String) -> TokenManager.Snapshot? {
        tokensByAccountID[accountID]
    }

    // MARK: - Mutations

    /// Inserts a newly signed-in account or updates the existing account with the
    /// same Gaia ID (or the explicit re-auth target). Returns the stored account
    /// and its per-account token snapshot.
    public func upsertAccount(
        identity: AccountIdentity,
        tokens: TokenManager.Snapshot,
        matchingAccountID: String? = nil,
        makeActive: Bool = true,
        now: Date = Date()
    ) -> AccountUpsertResult {
        let cleanedGaia = Self.nonEmpty(identity.gaiaId) ?? Self.nonEmpty(tokens.gaiaId)
        var matchIndex: Int?

        if let matchingAccountID,
            let index = envelope.accounts.firstIndex(where: { $0.id == matchingAccountID })
        {
            let existingGaia = Self.nonEmpty(envelope.accounts[index].gaiaId)
            // Do not overwrite a re-auth target with a different Google identity.
            if existingGaia == nil || cleanedGaia == nil || existingGaia == cleanedGaia {
                matchIndex = index
            }
        }
        if matchIndex == nil, let cleanedGaia,
            let index = envelope.accounts.firstIndex(where: {
                Self.nonEmpty($0.gaiaId) == cleanedGaia
            })
        {
            matchIndex = index
        }

        let accountID: String
        var account: RegisteredAccount
        let isNew: Bool

        if let index = matchIndex {
            var existing = envelope.accounts[index]
            if let cleanedGaia { existing.gaiaId = cleanedGaia }
            if let name = Self.nonEmpty(identity.accountName) {
                existing.accountName = name
            }
            if let avatar = identity.avatarURL { existing.avatarURL = avatar }
            if let pageId = tokens.pageId { existing.activePageId = pageId }
            existing.status = .signedIn
            existing.lastUsedAt = now
            account = existing
            accountID = existing.id
            envelope.accounts[index] = account
            isNew = false
        } else {
            let newID = matchingAccountID ?? UUID().uuidString
            account = RegisteredAccount(
                id: newID,
                gaiaId: cleanedGaia,
                accountName: Self.nonEmpty(identity.accountName),
                avatarURL: identity.avatarURL,
                activePageId: tokens.pageId,
                status: .signedIn,
                addedAt: now,
                lastUsedAt: now
            )
            accountID = newID
            envelope.accounts.append(account)
            isNew = true
        }

        let stored = TokenManager.Snapshot(
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken,
            tokenExpiry: tokens.tokenExpiry,
            accountName: account.accountName,
            accountAvatarURL: account.avatarURL,
            sapisid: tokens.sapisid,
            pageId: account.activePageId,
            gaiaId: account.gaiaId
        )
        tokensByAccountID[accountID] = stored
        Self.saveTokens(
            stored,
            service: Self.accountKeychainService(base: keychainService, accountID: accountID))
        if makeActive { envelope.activeAccountID = accountID }
        Self.persistEnvelope(envelope, defaults: defaults)

        return AccountUpsertResult(
            account: account,
            tokens: stored,
            snapshot: makeSnapshot(),
            isNew: isNew
        )
    }

    /// Saves a full session snapshot for an already-registered account. Used by
    /// token refresh, profile refresh, Brand Account selection and cookie updates.
    public func saveSession(
        accountID: String,
        tokens: TokenManager.Snapshot,
        status: AccountStatus = .signedIn
    ) -> AccountSessionSnapshot? {
        guard let index = envelope.accounts.firstIndex(where: { $0.id == accountID }) else {
            return nil
        }
        var account = envelope.accounts[index]
        account.accountName = tokens.accountName
        account.avatarURL = tokens.accountAvatarURL
        account.activePageId = tokens.pageId
        account.gaiaId = Self.nonEmpty(tokens.gaiaId) ?? account.gaiaId
        account.status = status
        envelope.accounts[index] = account

        let stored = TokenManager.Snapshot(
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken,
            tokenExpiry: tokens.tokenExpiry,
            accountName: account.accountName,
            accountAvatarURL: account.avatarURL,
            sapisid: tokens.sapisid,
            pageId: account.activePageId,
            gaiaId: account.gaiaId
        )
        tokensByAccountID[accountID] = stored
        Self.saveTokens(
            stored,
            service: Self.accountKeychainService(base: keychainService, accountID: accountID))
        Self.persistEnvelope(envelope, defaults: defaults)
        return makeSnapshot()
    }

    /// Updates only the selected Brand Account (page ID) for an account.
    public func setPageID(accountID: String, pageID: String?) -> AccountSessionSnapshot? {
        guard let index = envelope.accounts.firstIndex(where: { $0.id == accountID }) else {
            return nil
        }
        var account = envelope.accounts[index]
        account.activePageId = pageID
        envelope.accounts[index] = account

        let existing = tokensByAccountID[accountID] ?? TokenManager.Snapshot()
        let stored = TokenManager.Snapshot(
            accessToken: existing.accessToken,
            refreshToken: existing.refreshToken,
            tokenExpiry: existing.tokenExpiry,
            accountName: account.accountName,
            accountAvatarURL: account.avatarURL,
            sapisid: existing.sapisid,
            pageId: pageID,
            gaiaId: account.gaiaId
        )
        tokensByAccountID[accountID] = stored
        Self.saveTokens(
            stored,
            service: Self.accountKeychainService(base: keychainService, accountID: accountID))
        Self.persistEnvelope(envelope, defaults: defaults)
        return makeSnapshot()
    }

    /// Persists a newly discovered Gaia ID / SAPISID for the active account.
    public func updateCookies(
        accountID: String,
        sapisid: String?,
        gaiaId: String?
    ) -> AccountSessionSnapshot? {
        guard let index = envelope.accounts.firstIndex(where: { $0.id == accountID }) else {
            return nil
        }
        var account = envelope.accounts[index]
        if let cleanedGaia = Self.nonEmpty(gaiaId) {
            account.gaiaId = cleanedGaia
        }
        envelope.accounts[index] = account

        let existing = tokensByAccountID[accountID] ?? TokenManager.Snapshot()
        let stored = TokenManager.Snapshot(
            accessToken: existing.accessToken,
            refreshToken: existing.refreshToken,
            tokenExpiry: existing.tokenExpiry,
            accountName: account.accountName,
            accountAvatarURL: account.avatarURL,
            sapisid: sapisid,
            pageId: account.activePageId,
            gaiaId: account.gaiaId
        )
        tokensByAccountID[accountID] = stored
        Self.saveTokens(
            stored,
            service: Self.accountKeychainService(base: keychainService, accountID: accountID))
        Self.persistEnvelope(envelope, defaults: defaults)
        return makeSnapshot()
    }

    /// Marks an account as needing re-authentication: clears its Keychain tokens
    /// but keeps the account metadata so the UI can offer "Sign In Again".
    public func markRequiresReauth(
        accountID: String,
        now: Date = Date()
    ) -> AccountSessionSnapshot? {
        guard let index = envelope.accounts.firstIndex(where: { $0.id == accountID }) else {
            return nil
        }
        var account = envelope.accounts[index]
        account.status = .reauthRequired
        account.lastUsedAt = now
        envelope.accounts[index] = account

        tokensByAccountID[accountID] = TokenManager.Snapshot()
        AuthKeychain.deleteAll(
            service: Self.accountKeychainService(base: keychainService, accountID: accountID))
        Self.persistEnvelope(envelope, defaults: defaults)
        return makeSnapshot()
    }

    /// Activates an already-registered signed-in account if it still has tokens.
    public func selectAccount(
        accountID: String,
        now: Date = Date()
    ) -> AccountSessionSnapshot? {
        guard let index = envelope.accounts.firstIndex(where: { $0.id == accountID }),
            envelope.accounts[index].status == .signedIn,
            let tokens = tokensByAccountID[accountID],
            tokens.accessToken != nil || tokens.refreshToken != nil
        else { return nil }
        envelope.accounts[index].lastUsedAt = now
        envelope.activeAccountID = accountID
        Self.persistEnvelope(envelope, defaults: defaults)
        return makeSnapshot()
    }

    /// Removes an account's metadata and its isolated Keychain service. When the
    /// active account is removed, the most-recently-used remaining signed-in
    /// account becomes active (nil when none remain).
    public func removeAccount(
        accountID: String,
        now: Date = Date()
    ) -> AccountSessionSnapshot {
        guard let index = envelope.accounts.firstIndex(where: { $0.id == accountID }) else {
            return makeSnapshot()
        }
        envelope.accounts.remove(at: index)
        tokensByAccountID.removeValue(forKey: accountID)
        AuthKeychain.deleteAll(
            service: Self.accountKeychainService(base: keychainService, accountID: accountID))

        if envelope.activeAccountID == accountID {
            let candidates = envelope.accounts.filter { account in
                account.status == .signedIn
                    && ((tokensByAccountID[account.id]?.accessToken != nil)
                        || (tokensByAccountID[account.id]?.refreshToken != nil))
            }
            let fallback = candidates.max { lhs, rhs in
                (lhs.lastUsedAt ?? lhs.addedAt) < (rhs.lastUsedAt ?? rhs.addedAt)
            }
            if let fallback, let fallbackIndex = envelope.accounts.firstIndex(where: { $0.id == fallback.id }) {
                envelope.accounts[fallbackIndex].lastUsedAt = now
                envelope.activeAccountID = fallback.id
            } else {
                envelope.activeAccountID = nil
            }
        }
        Self.persistEnvelope(envelope, defaults: defaults)
        return makeSnapshot()
    }

    /// Deletes every registered account, token Keychain service and legacy item.
    public func clearAll() {
        for account in envelope.accounts {
            AuthKeychain.deleteAll(
                service: Self.accountKeychainService(base: keychainService, accountID: account.id))
        }
        AuthKeychain.deleteAll(service: keychainService)
        envelope = Envelope(accounts: [], activeAccountID: nil)
        tokensByAccountID = [:]
        defaults.removeObject(forKey: Self.defaultsKey)
        defaults.synchronize()
    }

    // MARK: - Private snapshot helpers

    private func makeSnapshot() -> AccountSessionSnapshot {
        AccountSessionSnapshot(
            accounts: envelope.accounts,
            activeAccountID: envelope.activeAccountID,
            tokensByAccountID: tokensByAccountID
        )
    }

    // MARK: - Private static persistence

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmed.isEmpty
        else { return nil }
        return trimmed
    }

    private static func loadTokens(service: String) -> TokenManager.Snapshot {
        let expiry: Date? = {
            guard let raw = AuthKeychain.get(service: service, key: AuthTokenKey.tokenExpiry)
            else { return nil }
            return ISO8601DateFormatter().date(from: raw)
        }()
        return TokenManager.Snapshot(
            accessToken: AuthKeychain.get(service: service, key: AuthTokenKey.accessToken),
            refreshToken: AuthKeychain.get(service: service, key: AuthTokenKey.refreshToken),
            tokenExpiry: expiry,
            accountName: AuthKeychain.get(service: service, key: AuthTokenKey.accountName),
            accountAvatarURL: AuthKeychain.get(service: service, key: AuthTokenKey.avatarURL)
                .flatMap(URL.init(string:)),
            sapisid: AuthKeychain.get(service: service, key: AuthTokenKey.sapisid),
            pageId: AuthKeychain.get(service: service, key: AuthTokenKey.pageId),
            gaiaId: AuthKeychain.get(service: service, key: AuthTokenKey.gaiaId)
        )
    }

    private static func saveTokens(_ snapshot: TokenManager.Snapshot, service: String) {
        let formatter = ISO8601DateFormatter()
        AuthKeychain.set(service: service, key: AuthTokenKey.accessToken, value: snapshot.accessToken)
        AuthKeychain.set(service: service, key: AuthTokenKey.refreshToken, value: snapshot.refreshToken)
        AuthKeychain.set(
            service: service, key: AuthTokenKey.tokenExpiry,
            value: snapshot.tokenExpiry.map { formatter.string(from: $0) })
        AuthKeychain.set(service: service, key: AuthTokenKey.accountName, value: snapshot.accountName)
        AuthKeychain.set(
            service: service, key: AuthTokenKey.avatarURL,
            value: snapshot.accountAvatarURL?.absoluteString)
        AuthKeychain.set(service: service, key: AuthTokenKey.sapisid, value: snapshot.sapisid)
        AuthKeychain.set(service: service, key: AuthTokenKey.pageId, value: snapshot.pageId)
        AuthKeychain.set(service: service, key: AuthTokenKey.gaiaId, value: snapshot.gaiaId)
    }

    private static func persistEnvelope(_ envelope: Envelope, defaults: UserDefaults) {
        if envelope.accounts.isEmpty {
            defaults.removeObject(forKey: Self.defaultsKey)
            defaults.synchronize()
            return
        }
        if let data = try? JSONEncoder().encode(envelope) {
            defaults.set(data, forKey: Self.defaultsKey)
            defaults.synchronize()
        }
    }
}
