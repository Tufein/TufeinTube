import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - Auth stub URLProtocol (suite is .serialized because the route is static)

private struct AuthStubResponse {
    let status: Int
    let headers: [String: String]
    let data: Data
}

private final class AuthStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> AuthStubResponse)?

    static func reset() {
        handler = nil
    }

    override static func canInit(with request: URLRequest) -> Bool { true }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let stub = handler(request)
        var responseHeaders = ["Content-Type": "application/json"]
        for (key, value) in stub.headers { responseHeaders[key] = value }
        guard
            let response = HTTPURLResponse(
                url: url, statusCode: stub.status, httpVersion: "HTTP/1.1", headerFields: responseHeaders)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: stub.data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class Counter: @unchecked Sendable {
    var count = 0
}

private func base64URL(_ string: String) -> String {
    Data(string.utf8).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

private func jwt(sub: String) -> String {
    let header = base64URL(#"{"alg":"none","typ":"JWT"}"#)
    let payload = base64URL(#"{"sub":"\#(sub)","iss":"https://accounts.google.com"}"#)
    return "\(header).\(payload).signature"
}

private func accountsListJSON(name: String) -> Data {
    let body: [String: Any] = [
        "contents": [
            [
                "accountSectionListRenderer": [
                    "contents": [
                        [
                            "accountItemSectionRenderer": [
                                "contents": [
                                    [
                                        "accountItem": [
                                            "isSelected": true,
                                            "accountName": ["simpleText": name],
                                            "accountPhoto": ["thumbnails": [["url": "//example.com/\(name).png"]]],
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
    ]
    return (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
}

// Touches ActiveChannel.shared, static URLProtocol route, Keychain and cookie
// cleanup, so run serially.
@MainActor
@Suite("Account sessions and auth hardening", .serialized)
struct AccountSessionTests {  // swiftlint:disable:this type_body_length

    private func makeDefaults() -> (suite: String, defaults: UserDefaults) {
        let suite = "test-auth-accounts-\(UUID().uuidString)"
        return (suite, UserDefaults(suiteName: suite) ?? .standard)
    }

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AuthStubURLProtocol.self]
        return URLSession(configuration: config)
    }

    private func tokens(
        prefix: String,
        name: String,
        pageId: String? = nil,
        gaiaId: String? = nil,
        sapisid: String? = nil,
        expiry: Date = Date(timeIntervalSinceNow: 3600)
    ) -> TokenManager.Snapshot {
        TokenManager.Snapshot(
            accessToken: "\(prefix)-access",
            refreshToken: "\(prefix)-refresh",
            tokenExpiry: expiry,
            accountName: name,
            accountAvatarURL: URL(string: "https://example.com/\(prefix).png"),
            sapisid: sapisid ?? "\(prefix)-sapisid",
            pageId: pageId,
            gaiaId: gaiaId
        )
    }

    private func cleanup(
        auth: AuthService?,
        store: AccountSessionStore?,
        defaults: UserDefaults,
        suite: String
    ) async {
        if let auth {
            auth.clearSession()
            await auth.waitForPendingPersistence()
            await auth.accountStore.clearAll()
        }
        if let store {
            await store.clearAll()
        }
        defaults.removePersistentDomain(forName: suite)
        ActiveChannel.shared.set(pageId: nil)
        AuthStubURLProtocol.reset()
    }

    // MARK: - TokenManager Gaia persistence

    @Test("TokenManager persists and clears gaiaId in the Keychain")
    func tokenManagerGaiaRoundTrip() async {
        let service = "test-tm-gaia-\(UUID().uuidString)"
        let tm = TokenManager(keychainService: service)
        await tm.setGaiaId("123456789012345678901")
        #expect(TokenManager(keychainService: service).initialSnapshot.gaiaId == "123456789012345678901")

        await tm.setToken(
            access: "a", refresh: "r", expiry: nil, accountName: "N", avatarURL: nil,
            gaiaId: "999")
        #expect(TokenManager(keychainService: service).initialSnapshot.gaiaId == "999")

        await tm.clearToken()
        let cleared = TokenManager(keychainService: service).initialSnapshot
        #expect(cleared.gaiaId == nil)
        #expect(cleared.accessToken == nil)
        #expect(cleared.refreshToken == nil)
    }

    // MARK: - OAuth id_token parsing

    @Test("OAuth id_token sub is parsed as the Gaia ID")
    func gaiaFromIDToken() {
        let token = jwt(sub: "109876543210987654321")
        #expect(OAuthIdentity.gaiaId(fromIDToken: token) == "109876543210987654321")
        #expect(OAuthIdentity.gaiaId(fromIDToken: "not-a-jwt") == nil)
        let noSub = "eyJhbGciOiJub25lIn0.\(base64URL("{}")).sig"
        #expect(OAuthIdentity.gaiaId(fromIDToken: noSub) == nil)
    }

    // MARK: - Legacy migration

    @Test("Legacy single-account Keychain items migrate into an isolated registered account")
    func legacyMigration() async throws {
        let service = "test-auth-legacy-\(UUID().uuidString)"
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let legacy = TokenManager(keychainService: service)
        await legacy.setToken(
            access: "legacy-access",
            refresh: "legacy-refresh",
            expiry: Date(timeIntervalSinceNow: 3600),
            accountName: "Legacy User",
            avatarURL: URL(string: "https://example.com/legacy.png"),
            gaiaId: "legacy-gaia")
        await legacy.setSAPISID("legacy-sapisid")
        await legacy.setPageId("legacy-page")

        let store = AccountSessionStore(keychainService: service, defaults: AccountDefaults(defaults))
        let snapshot = store.initialSnapshot
        #expect(snapshot.accounts.count == 1)
        let account = try #require(snapshot.accounts.first)
        #expect(snapshot.activeAccountID == account.id)
        #expect(account.gaiaId == "legacy-gaia")
        #expect(account.accountName == "Legacy User")
        #expect(account.activePageId == "legacy-page")
        #expect(account.status == .signedIn)
        let stored = try #require(snapshot.tokensByAccountID[account.id])
        #expect(stored.accessToken == "legacy-access")
        #expect(stored.refreshToken == "legacy-refresh")
        #expect(stored.sapisid == "legacy-sapisid")
        #expect(stored.pageId == "legacy-page")
        #expect(stored.gaiaId == "legacy-gaia")

        // Legacy service keys (including gaiaId/sapisid/pageId) are cleared.
        let legacyAfter = TokenManager(keychainService: service).initialSnapshot
        #expect(legacyAfter.accessToken == nil)
        #expect(legacyAfter.refreshToken == nil)
        #expect(legacyAfter.gaiaId == nil)
        #expect(legacyAfter.sapisid == nil)
        #expect(legacyAfter.pageId == nil)

        // UserDefaults metadata must never contain tokens.
        let metadata = try #require(defaults.data(forKey: AccountSessionStore.defaultsKey))
        let json = String(data: metadata, encoding: .utf8) ?? ""
        #expect(!json.contains("legacy-access"))
        #expect(!json.contains("legacy-refresh"))
        #expect(!json.contains("legacy-sapisid"))

        // A fresh store reloads the same account/tokens from the isolated service.
        let reopened = AccountSessionStore(keychainService: service, defaults: AccountDefaults(defaults))
        #expect(reopened.initialSnapshot.accounts.map(\.id) == [account.id])
        #expect(reopened.initialSnapshot.tokensByAccountID[account.id]?.accessToken == "legacy-access")

        await store.clearAll()
        #expect(
            AccountSessionStore(keychainService: service, defaults: AccountDefaults(defaults))
                .initialSnapshot.accounts.isEmpty)
    }

    // MARK: - Store isolation/upsert

    @Test("Registered accounts isolate tokens per account and upsert by Gaia ID")
    func storeIsolationAndUpsert() async throws {
        let service = "test-auth-store-\(UUID().uuidString)"
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = AccountSessionStore(keychainService: service, defaults: AccountDefaults(defaults))
        let accountA = await store.upsertAccount(
            identity: AccountIdentity(gaiaId: "gaia-a", accountName: "Alice"),
            tokens: tokens(prefix: "a", name: "Alice", pageId: "brandA", gaiaId: "gaia-a"),
            makeActive: true,
            now: Date(timeIntervalSince1970: 100))
        let accountB = await store.upsertAccount(
            identity: AccountIdentity(gaiaId: "gaia-b", accountName: "Bob"),
            tokens: tokens(prefix: "b", name: "Bob", pageId: "brandB", gaiaId: "gaia-b"),
            makeActive: false,
            now: Date(timeIntervalSince1970: 200))
        #expect(accountA.isNew)
        #expect(accountB.isNew)
        var snapshot = await store.snapshot()
        #expect(snapshot.accounts.count == 2)
        #expect(snapshot.activeAccountID == accountA.account.id)
        #expect(snapshot.tokensByAccountID[accountA.account.id]?.accessToken == "a-access")
        #expect(snapshot.tokensByAccountID[accountB.account.id]?.accessToken == "b-access")
        #expect(snapshot.tokensByAccountID[accountA.account.id]?.pageId == "brandA")
        #expect(snapshot.tokensByAccountID[accountB.account.id]?.pageId == "brandB")

        // Re-signing in with the same Gaia ID updates the existing account,
        // preserves its selected Brand Account, and makes it active.
        let upserted = await store.upsertAccount(
            identity: AccountIdentity(gaiaId: "gaia-b", accountName: "Bob Updated"),
            tokens: tokens(prefix: "b2", name: "Bob Updated", pageId: nil, gaiaId: "gaia-b"),
            makeActive: true)
        #expect(!upserted.isNew)
        #expect(upserted.account.id == accountB.account.id)
        snapshot = await store.snapshot()
        #expect(snapshot.accounts.count == 2)
        #expect(snapshot.activeAccountID == accountB.account.id)
        #expect(snapshot.accounts.first { $0.id == accountB.account.id }?.activePageId == "brandB")
        #expect(snapshot.tokensByAccountID[accountB.account.id]?.accessToken == "b2-access")
        #expect(snapshot.tokensByAccountID[accountA.account.id]?.accessToken == "a-access")

        let selectedValue = await store.selectAccount(accountID: accountA.account.id)
        let selected = try #require(selectedValue)
        #expect(selected.activeAccountID == accountA.account.id)

        // Removing one account deletes only its isolated tokens.
        let removed = await store.removeAccount(accountID: accountA.account.id)
        #expect(removed.accounts.map(\.id) == [accountB.account.id])
        #expect(removed.tokensByAccountID[accountA.account.id] == nil)
        let reopened = AccountSessionStore(keychainService: service, defaults: AccountDefaults(defaults))
        #expect(reopened.initialSnapshot.accounts.map(\.id) == [accountB.account.id])
        #expect(reopened.initialSnapshot.tokensByAccountID[accountB.account.id]?.accessToken == "b2-access")
        #expect(reopened.initialSnapshot.tokensByAccountID[accountA.account.id] == nil)

        await store.clearAll()
    }

    // MARK: - AuthService switching

    @Test("Switching accounts restores isolated tokens and per-account page ID, then posts activeAccountDidChange")
    func switchAccountIntegration() async throws {
        let service = "test-auth-switch-\(UUID().uuidString)"
        let (suite, defaults) = makeDefaults()
        let store = AccountSessionStore(keychainService: service, defaults: AccountDefaults(defaults))
        defer {
            defaults.removePersistentDomain(forName: suite)
            AuthStubURLProtocol.reset()
            ActiveChannel.shared.set(pageId: nil)
        }
        let accountA = await store.upsertAccount(
            identity: AccountIdentity(gaiaId: "gaia-a", accountName: "Alice"),
            tokens: tokens(prefix: "a", name: "Alice", pageId: "brandA", gaiaId: "gaia-a"),
            makeActive: true,
            now: Date(timeIntervalSince1970: 100))
        let accountB = await store.upsertAccount(
            identity: AccountIdentity(gaiaId: "gaia-b", accountName: "Bob"),
            tokens: tokens(prefix: "b", name: "Bob", pageId: "brandB", gaiaId: "gaia-b"),
            makeActive: false,
            now: Date(timeIntervalSince1970: 200))
        let center = NotificationCenter()
        let auth = AuthService(
            notificationCenter: center, keychainService: service, defaults: defaults,
            session: makeSession())

        #expect(auth.activeAccountID == accountA.account.id)
        #expect(auth.accessToken == "a-access")
        #expect(auth.accountName == "Alice")
        #expect(auth.activePageId == "brandA")
        #expect(ActiveChannel.shared.pageId == "brandA")
        #expect(auth.accounts.count == 2)
        #expect(auth.sessionState == .signedIn)

        let counter = Counter()
        let token = center.addObserver(
            forName: .activeAccountDidChange, object: nil, queue: nil
        ) { _ in counter.count += 1 }
        defer { center.removeObserver(token) }

        let switched = await auth.switchAccount(to: accountB.account.id)
        #expect(switched)
        #expect(auth.activeAccountID == accountB.account.id)
        #expect(auth.accessToken == "b-access")
        #expect(auth.refreshToken == "b-refresh")
        #expect(auth.accountName == "Bob")
        #expect(auth.activePageId == "brandB")
        #expect(ActiveChannel.shared.pageId == "brandB")
        #expect(auth.accounts.first { $0.id == accountA.account.id }?.status == .signedIn)
        #expect(counter.count == 1)
        #expect(await auth.accountStore.tokens(for: accountA.account.id)?.accessToken == "a-access")
        #expect(await auth.switchAccount(to: "missing") == false)
        await cleanup(auth: auth, store: store, defaults: defaults, suite: suite)
    }

    @Test("Signing out removes the active account and falls back to the next registered account")
    func signOutFallsBack() async throws {
        let service = "test-auth-fallback-\(UUID().uuidString)"
        let (suite, defaults) = makeDefaults()
        let store = AccountSessionStore(keychainService: service, defaults: AccountDefaults(defaults))
        defer {
            defaults.removePersistentDomain(forName: suite)
            AuthStubURLProtocol.reset()
            ActiveChannel.shared.set(pageId: nil)
        }
        let accountA = await store.upsertAccount(
            identity: AccountIdentity(gaiaId: "gaia-a", accountName: "Alice"),
            tokens: tokens(prefix: "a", name: "Alice", pageId: "brandA", gaiaId: "gaia-a"),
            makeActive: true,
            now: Date(timeIntervalSince1970: 100))
        let accountB = await store.upsertAccount(
            identity: AccountIdentity(gaiaId: "gaia-b", accountName: "Bob"),
            tokens: tokens(prefix: "b", name: "Bob", pageId: "brandB", gaiaId: "gaia-b"),
            makeActive: false,
            now: Date(timeIntervalSince1970: 200))
        let center = NotificationCenter()
        let auth = AuthService(
            notificationCenter: center, keychainService: service, defaults: defaults,
            session: makeSession())
        let counter = Counter()
        let token = center.addObserver(
            forName: .activeAccountDidChange, object: nil, queue: nil
        ) { _ in counter.count += 1 }
        defer { center.removeObserver(token) }

        auth.signOut()
        await auth.waitForPendingPersistence()

        #expect(auth.activeAccountID == accountB.account.id)
        #expect(auth.accountName == "Bob")
        #expect(auth.accessToken == "b-access")
        #expect(auth.activePageId == "brandB")
        #expect(ActiveChannel.shared.pageId == "brandB")
        #expect(auth.isSignedIn)
        #expect(auth.accounts.map(\.id) == [accountB.account.id])
        #expect(counter.count == 1)
        let reopened = AccountSessionStore(keychainService: service, defaults: AccountDefaults(defaults))
        #expect(reopened.initialSnapshot.accounts.map(\.id) == [accountB.account.id])
        #expect(reopened.initialSnapshot.activeAccountID == accountB.account.id)
        #expect(reopened.initialSnapshot.tokensByAccountID[accountA.account.id] == nil)
        #expect(reopened.initialSnapshot.tokensByAccountID[accountB.account.id]?.accessToken == "b-access")
        await cleanup(auth: auth, store: store, defaults: defaults, suite: suite)
    }

    @Test("Signing out the only account clears active state and leaves an empty store")
    func signOutSingleAccount() async throws {
        let service = "test-auth-signout-\(UUID().uuidString)"
        let (suite, defaults) = makeDefaults()
        let store = AccountSessionStore(keychainService: service, defaults: AccountDefaults(defaults))
        defer {
            defaults.removePersistentDomain(forName: suite)
            AuthStubURLProtocol.reset()
            ActiveChannel.shared.set(pageId: nil)
        }
        _ = await store.upsertAccount(
            identity: AccountIdentity(gaiaId: "gaia-a", accountName: "Alice"),
            tokens: tokens(prefix: "a", name: "Alice", pageId: "brandA", gaiaId: "gaia-a"),
            makeActive: true)
        let auth = AuthService(
            notificationCenter: NotificationCenter(), keychainService: service, defaults: defaults,
            session: makeSession())
        #expect(auth.isSignedIn)

        auth.signOut()
        #expect(!auth.isSignedIn)
        #expect(auth.activeAccountID == nil)
        #expect(auth.activePageId == nil)
        #expect(auth.accounts.isEmpty)
        #expect(ActiveChannel.shared.pageId == nil)
        #expect(auth.sessionState == .signedOut)
        await auth.waitForPendingPersistence()

        let reopened = AccountSessionStore(keychainService: service, defaults: AccountDefaults(defaults))
        #expect(reopened.initialSnapshot.accounts.isEmpty)
        #expect(reopened.initialSnapshot.activeAccountID == nil)
        let reloaded = AuthService(
            notificationCenter: NotificationCenter(), keychainService: service, defaults: defaults,
            session: makeSession())
        #expect(!reloaded.isSignedIn)
        #expect(reloaded.accounts.isEmpty)
        #expect(reloaded.sessionState == .signedOut)
        await cleanup(auth: auth, store: store, defaults: defaults, suite: suite)
    }

    @Test("Removing a non-active account deletes its tokens without switching the active account")
    func removeNonActiveAccount() async throws {
        let service = "test-auth-remove-\(UUID().uuidString)"
        let (suite, defaults) = makeDefaults()
        let store = AccountSessionStore(keychainService: service, defaults: AccountDefaults(defaults))
        defer {
            defaults.removePersistentDomain(forName: suite)
            AuthStubURLProtocol.reset()
            ActiveChannel.shared.set(pageId: nil)
        }
        let accountA = await store.upsertAccount(
            identity: AccountIdentity(gaiaId: "gaia-a", accountName: "Alice"),
            tokens: tokens(prefix: "a", name: "Alice", pageId: "brandA", gaiaId: "gaia-a"),
            makeActive: true)
        let accountB = await store.upsertAccount(
            identity: AccountIdentity(gaiaId: "gaia-b", accountName: "Bob"),
            tokens: tokens(prefix: "b", name: "Bob", pageId: "brandB", gaiaId: "gaia-b"),
            makeActive: false)
        let auth = AuthService(
            notificationCenter: NotificationCenter(), keychainService: service, defaults: defaults,
            session: makeSession())

        await auth.removeAccount(accountB.account.id)
        #expect(auth.activeAccountID == accountA.account.id)
        #expect(auth.accessToken == "a-access")
        #expect(auth.accounts.map(\.id) == [accountA.account.id])
        let reopened = AccountSessionStore(keychainService: service, defaults: AccountDefaults(defaults))
        #expect(reopened.initialSnapshot.accounts.map(\.id) == [accountA.account.id])
        #expect(reopened.initialSnapshot.tokensByAccountID[accountB.account.id] == nil)
        #expect(reopened.initialSnapshot.tokensByAccountID[accountA.account.id]?.accessToken == "a-access")
        await cleanup(auth: auth, store: store, defaults: defaults, suite: suite)
    }

    // MARK: - Refresh failure surfaces observable re-auth state

    @Test("Permanent refresh failure marks the active account re-auth required and clears its tokens")
    func refreshFailureMarksReauthRequired() async throws {
        let service = "test-auth-reauth-\(UUID().uuidString)"
        let (suite, defaults) = makeDefaults()
        let store = AccountSessionStore(keychainService: service, defaults: AccountDefaults(defaults))
        defer {
            defaults.removePersistentDomain(forName: suite)
            AuthStubURLProtocol.reset()
            ActiveChannel.shared.set(pageId: nil)
        }
        let accountA = await store.upsertAccount(
            identity: AccountIdentity(gaiaId: "gaia-a", accountName: "Alice"),
            tokens: tokens(prefix: "a", name: "Alice", pageId: "brandA", gaiaId: "gaia-a"),
            makeActive: true)
        AuthStubURLProtocol.reset()
        AuthStubURLProtocol.handler = { _ in
            AuthStubResponse(status: 400, headers: [:], data: Data(#"{"error":"invalid_grant"}"#.utf8))
        }
        let auth = AuthService(
            notificationCenter: NotificationCenter(), keychainService: service, defaults: defaults,
            session: makeSession())
        auth.credentialsFetcher = YouTubeClientCredentialsFetcher(
            cached: YouTubeClientCredentials(clientId: "test-client", clientSecret: "test-secret"))

        auth.tokenExpiry = Date(timeIntervalSinceNow: 60)
        await auth.refreshIfNeeded()

        #expect(auth.sessionState == .reauthRequired)
        #expect(auth.requiresReauth)
        #expect(auth.sessionErrorMessage != nil)
        #expect(!auth.isSignedIn)
        #expect(auth.accessToken == nil)
        #expect(auth.refreshToken == nil)
        #expect(auth.sapisid == nil)
        #expect(auth.activeAccountID == accountA.account.id)
        #expect(auth.accounts.first?.status == .reauthRequired)
        await auth.waitForPendingPersistence()

        let reopened = AccountSessionStore(keychainService: service, defaults: AccountDefaults(defaults))
        #expect(reopened.initialSnapshot.accounts.first?.status == .reauthRequired)
        #expect(reopened.initialSnapshot.tokensByAccountID[accountA.account.id]?.accessToken == nil)
        #expect(reopened.initialSnapshot.tokensByAccountID[accountA.account.id]?.refreshToken == nil)

        let reloaded = AuthService(
            notificationCenter: NotificationCenter(), keychainService: service, defaults: defaults,
            session: makeSession())
        #expect(!reloaded.isSignedIn)
        #expect(reloaded.sessionState == .reauthRequired)
        #expect(reloaded.accounts.count == 1)
        #expect(reloaded.accounts.first?.status == .reauthRequired)
        #expect(reloaded.sessionErrorMessage != nil)
        #expect(reloaded.activeAccountID == accountA.account.id)
        reloaded.clearSession()
        await cleanup(auth: auth, store: store, defaults: defaults, suite: suite)
    }

    @Test("Successful refresh persists new tokens and Gaia ID to the isolated account storage")
    func refreshSuccessPersistsTokens() async throws {
        let service = "test-auth-refresh-\(UUID().uuidString)"
        let (suite, defaults) = makeDefaults()
        let store = AccountSessionStore(keychainService: service, defaults: AccountDefaults(defaults))
        defer {
            defaults.removePersistentDomain(forName: suite)
            AuthStubURLProtocol.reset()
            ActiveChannel.shared.set(pageId: nil)
        }
        let accountA = await store.upsertAccount(
            identity: AccountIdentity(gaiaId: "gaia-a", accountName: "Alice"),
            tokens: tokens(prefix: "a", name: "Alice", pageId: "brandA", gaiaId: "gaia-a"),
            makeActive: true)
        let refreshedIDToken = jwt(sub: "gaia-refreshed")
        AuthStubURLProtocol.reset()
        AuthStubURLProtocol.handler = { request in
            if request.url == AuthService.tokenURL {
                let json =
                    #"{"access_token":"refreshed-access","expires_in":3600,"id_token":"\#(refreshedIDToken)"}"#
                return AuthStubResponse(status: 200, headers: [:], data: Data(json.utf8))
            }
            return AuthStubResponse(status: 500, headers: [:], data: Data("{}".utf8))
        }
        let auth = AuthService(
            notificationCenter: NotificationCenter(), keychainService: service, defaults: defaults,
            session: makeSession())
        auth.credentialsFetcher = YouTubeClientCredentialsFetcher(
            cached: YouTubeClientCredentials(clientId: "test-client", clientSecret: "test-secret"))

        auth.tokenExpiry = Date(timeIntervalSinceNow: 60)
        await auth.refreshIfNeeded()

        #expect(auth.sessionState == .signedIn)
        #expect(auth.sessionErrorMessage == nil)
        #expect(auth.accessToken == "refreshed-access")
        #expect(auth.gaiaId == "gaia-refreshed")
        #expect(await auth.saveToKeychainAndWait())
        let reopened = AccountSessionStore(keychainService: service, defaults: AccountDefaults(defaults))
        #expect(reopened.initialSnapshot.tokensByAccountID[accountA.account.id]?.accessToken == "refreshed-access")
        #expect(reopened.initialSnapshot.accounts.first?.gaiaId == "gaia-refreshed")
        await cleanup(auth: auth, store: store, defaults: defaults, suite: suite)
    }

    // MARK: - Add account device flow

    @Test("Adding an account while signed in stages tokens, upserts by Gaia ID and switches on completion")
    func addAccountFlow() async throws {
        let service = "test-auth-add-\(UUID().uuidString)"
        let (suite, defaults) = makeDefaults()
        let store = AccountSessionStore(keychainService: service, defaults: AccountDefaults(defaults))
        defer {
            defaults.removePersistentDomain(forName: suite)
            AuthStubURLProtocol.reset()
            ActiveChannel.shared.set(pageId: nil)
        }
        let accountA = await store.upsertAccount(
            identity: AccountIdentity(gaiaId: "gaia-a", accountName: "Alice"),
            tokens: tokens(prefix: "a", name: "Alice", pageId: "brandA", gaiaId: "gaia-a"),
            makeActive: true)
        let newIDToken = jwt(sub: "gaia-bob")
        AuthStubURLProtocol.reset()
        AuthStubURLProtocol.handler = { request in
            let url = request.url?.absoluteString ?? ""
            if url == AuthService.tokenURL.absoluteString {
                let json =
                    #"{"access_token":"b-access-new","refresh_token":"b-refresh-new","expires_in":3600,"id_token":"\#(newIDToken)"}"#
                return AuthStubResponse(status: 200, headers: [:], data: Data(json.utf8))
            }
            if url == AuthService.accountsListURL.absoluteString {
                return AuthStubResponse(status: 200, headers: [:], data: accountsListJSON(name: "Bob"))
            }
            if url.contains("tokeninfo") {
                return AuthStubResponse(status: 200, headers: [:], data: Data(#"{"sub":"gaia-bob"}"#.utf8))
            }
            if url.contains("OAuthLogin") {
                // Non-redirect response → exercises the Multilogin fallback path via the stub.
                return AuthStubResponse(status: 200, headers: [:], data: Data("{}".utf8))
            }
            if url.contains("multilogin") {
                return AuthStubResponse(
                    status: 200, headers: [:],
                    data: Data(#"{"status":"OK","cookies":[{"name":"SAPISID","value":"b-sapisid-new"}]}"#.utf8))
            }
            return AuthStubResponse(status: 500, headers: [:], data: Data("{}".utf8))
        }
        let center = NotificationCenter()
        let auth = AuthService(
            notificationCenter: center, keychainService: service, defaults: defaults,
            session: makeSession())
        let counter = Counter()
        let token = center.addObserver(
            forName: .activeAccountDidChange, object: nil, queue: nil
        ) { _ in counter.count += 1 }
        defer { center.removeObserver(token) }

        // Staged sign-in must not disturb the active session before completion.
        let attemptID = UUID()
        auth.signInMode = .addAccount
        auth.currentSignInAttemptID = attemptID
        try await auth.exchangeDeviceCode(
            deviceCode: "device-code-b",
            creds: YouTubeClientCredentials(clientId: "c", clientSecret: "s"))
        #expect(auth.activeAccountID == accountA.account.id)
        #expect(auth.accessToken == "a-access")
        let completed = await auth.completeDeviceSignIn(attemptID: attemptID)
        #expect(completed)
        #expect(auth.signInCompletionCount == 1)
        #expect(auth.activeAccountID != accountA.account.id)
        #expect(auth.activeAccountID != nil)
        #expect(auth.accountName == "Bob")
        #expect(auth.accessToken == "b-access-new")
        #expect(auth.gaiaId == "gaia-bob")
        #expect(auth.accounts.count == 2)
        #expect(auth.sessionState == .signedIn)
        #expect(counter.count == 1)
        let aTokens = try #require(await auth.accountStore.tokens(for: accountA.account.id))
        #expect(aTokens.accessToken == "a-access")
        #expect(aTokens.pageId == "brandA")

        // Metadata remains token-free.
        let metadata = try #require(defaults.data(forKey: AccountSessionStore.defaultsKey))
        let json = String(data: metadata, encoding: .utf8) ?? ""
        #expect(!json.contains("b-access-new"))
        #expect(!json.contains("b-refresh-new"))
        await cleanup(auth: auth, store: store, defaults: defaults, suite: suite)
    }
}
