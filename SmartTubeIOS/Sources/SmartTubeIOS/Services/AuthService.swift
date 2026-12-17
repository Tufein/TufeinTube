import Foundation
import Observation
import SmartTubeIOSCore
import os

#if canImport(WebKit)
import WebKit
#endif

let authLog = CrashlyticsLogger(category: "Auth")

// MARK: - AuthService
//
// Google OAuth 2.0 **Device Authorization Grant** flow (RFC 8628).
//
// Mirrors exactly how the Android SmartTube app authenticates:
//  1. Fetch client_id / client_secret by scraping YouTube's own base.js
//     (see YouTubeClientCredentialsFetcher in SmartTubeIOSCore).
//  2. POST to https://oauth2.googleapis.com/device/code → get user_code +
//     verification_url (youtube.com/activate).
//  3. Show the user_code on-screen so the user can enter it at
//     https://youtube.com/activate on any device.
//  4. Poll https://oauth2.googleapis.com/token every `interval` seconds until
//     the user approves or cancels.
//
// No redirect URI, no registered client ID, no ASWebAuthenticationSession.
//
// YT-10: supports multiple registered Google accounts. Metadata lives in
// AccountSessionStore (UserDefaults, never tokens); each account's tokens live
// in an isolated Keychain service. The observable single-account properties
// below remain backed by the active account for source/behavior compatibility.

@MainActor
@Observable
public final class AuthService {

    // MARK: - Observable state

    public internal(set) var isSignedIn: Bool = false
    public internal(set) var accountName: String?
    public internal(set) var accountAvatarURL: URL?
    /// Every channel of the signed-in account (primary + Brand Accounts), from accounts_list.
    public internal(set) var channels: [YouTubeChannel] = []
    /// Selected Brand Account; nil = primary account. Mirrored into ActiveChannel.shared.
    public internal(set) var activePageId: String?
    public var error: Error?

    // MARK: Multi-account observable state

    /// Persisted registered accounts (metadata only; tokens never live here).
    public internal(set) var accounts: [RegisteredAccount] = []
    /// Stable ID of the active account, or nil when signed out.
    public internal(set) var activeAccountID: String?
    /// Observable session state so refresh failures surface in UI instead of
    /// silently leaving stale tokens around.
    public internal(set) var sessionState: SessionState = .signedOut
    /// Last refresh/session error message (cleared on success/sign-in/switch).
    public internal(set) var sessionErrorMessage: String?
    /// Increments when a device-code sign-in completes. SignInView observes this
    /// instead of `isSignedIn` so adding an account while already signed in still
    /// dismisses on completion.
    public internal(set) var signInCompletionCount: Int = 0

    public enum SessionState: String, Equatable, Sendable {
        case signedOut
        case signedIn
        case reauthRequired
    }

    public enum SignInMode: Equatable, Sendable {
        case signIn
        case addAccount
        case reauth(accountID: String)

        var matchingAccountID: String? {
            if case .reauth(let accountID) = self { return accountID }
            return nil
        }
    }

    public var activeAccount: RegisteredAccount? {
        guard let activeAccountID else { return nil }
        return accounts.first { $0.id == activeAccountID }
    }

    public var requiresReauth: Bool { sessionState == .reauthRequired }

    /// Non-nil while waiting for the user to enter the code at youtube.com/activate.
    /// `internal(set)` so extension files (e.g. AuthService+DeviceFlow) can clear it.
    public internal(set) var pendingActivation: ActivationInfo?

    // MARK: - ActivationInfo

    public struct ActivationInfo: Sendable {
        /// The short code the user types at youtube.com/activate (e.g. "ABCD-1234").
        public let userCode: String
        /// Typically https://yt.be/activate (as used by the Android SmartTube client).
        public let verificationURL: URL
        /// When this activation attempt expires.
        public let expiresAt: Date
    }

    // MARK: - Internal state
    // Properties below are `internal` (no keyword) so extension files in this
    // module can read and write them without going through private accessors.

    public internal(set) var accessToken: String?
    /// YouTube.com SAPISID cookie value obtained via the OAuthLogin/MergeSession flow.
    /// Used by InnerTubeAPI.postWebCreator to compute the SAPISIDHASH Authorization header.
    /// Set asynchronously after TV device sign-in completes; nil when signed out or not yet fetched.
    public internal(set) var sapisid: String?
    /// Numeric Google Account ID (GAIA "sub" claim) extracted from the OpenID Connect id_token
    /// or from tokeninfo when `openid` scope is present. Required by the Chromium-style Multilogin
    /// endpoint (Authorization: MultiBearer {token}:{gaiaId}).
    public internal(set) var gaiaId: String?
    var refreshToken: String?
    var tokenExpiry: Date?
    var pollTask: Task<Void, Never>?

    var credentialsFetcher = YouTubeClientCredentialsFetcher()
    // `openid` scope: required so that the token exchange response includes an id_token whose
    // `sub` claim is the numeric Gaia ID. Google's current Multilogin endpoint uses
    // `Authorization: MultiBearer {token}:{gaiaId}` and requires the numeric Gaia ID.
    // `youtube` scope: accepted by Google's Multilogin endpoint.
    // `gdata` + `youtube-paid-content`: backwards compatibility with existing TV API calls.
    // `accounts.reauth` scope was tested (Decision 15/16) and confirmed NOT grantable by the
    // YouTube TV device-code client — Google returns non-2xx on the /device/code request and
    // sign-in fails entirely. Removed. The Multilogin path remains blocked.
    var scope =
        "openid http://gdata.youtube.com https://www.googleapis.com/auth/youtube-paid-content https://www.googleapis.com/auth/youtube"
    private var tokenRefreshTask: Task<Void, Never>?

    // State persisted across foreground/background transitions so that the
    // poll loop can be restarted without re-requesting a device code.
    var currentDeviceCode: String?
    private var currentInterval: TimeInterval = 5
    var currentCreds: YouTubeClientCredentials?
    private var isSigningIn: Bool = false

    /// Current sign-in intent (plain sign-in, add account, or re-auth target).
    var signInMode: SignInMode = .signIn
    /// Identifies the active device-flow attempt so a cancelled/superseded poll
    /// cannot commit tokens into another account.
    var currentSignInAttemptID: UUID?
    /// Tokens obtained by exchangeDeviceCode, staged until profile fetch + account
    /// upsert complete (keeps the active session untouched while adding an account).
    var pendingSignIn: PendingSignIn?

    struct PendingSignIn: Sendable {
        let accessToken: String
        let refreshToken: String?
        let tokenExpiry: Date?
        let gaiaId: String?
    }

    public let tokenManager: TokenManager
    let accountStore: AccountSessionStore
    let session: URLSession
    /// Injectable so tests can isolate channel-change notifications from the default center.
    let notificationCenter: NotificationCenter

    /// Serializes all persistence operations (Keychain saves/clears, account
    /// metadata updates) so a sign-out cannot race a newer sign-in.
    var persistenceTail: Task<Void, Never>?
    /// Incremented on account switch/sign-out/reauth so in-flight refresh or
    /// cookie/profile work from the previous session cannot write stale state.
    var sessionEpoch: Int = 0

    // MARK: - Static endpoint URLs (known-valid literals)

    static let deviceCodeURL = URL(string: "https://oauth2.googleapis.com/device/code")!
    static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
    static let accountsListURL = URL(string: "https://www.youtube.com/youtubei/v1/account/accounts_list")!

    public init(
        notificationCenter: NotificationCenter = .default,
        keychainService: String = TokenManager.defaultKeychainService,
        defaults: UserDefaults = .standard,
        session: URLSession = .shared
    ) {
        self.notificationCenter = notificationCenter
        self.session = session
        let store = AccountSessionStore(
            keychainService: keychainService, defaults: AccountDefaults(defaults))
        self.accountStore = store
        self.tokenManager = TokenManager(keychainService: keychainService)
        loadFromKeychain()
        // UI-testing override: treat the session as signed-in so the home feed
        // renders its full shelves (including the injected Shorts row) without
        // requiring real keychain credentials.
        if ProcessInfo.processInfo.arguments.contains("--uitesting-signed-in") {
            isSignedIn = true
            if sessionState == .signedOut { sessionState = .signedIn }
        }
        // If already signed in but no account info (e.g. stored before the
        // fetchUserInfo fix), refresh it silently in the background.
        if isSignedIn && accountName == nil {
            Task {
                do { try await fetchUserInfo() } catch {
                    authLog.error("fetchUserInfo on init failed: \(String(describing: error))")
                }
            }
        }
        // UI-testing override: wipe all auth state (in-memory + keychain +
        // cookies) and immediately begin a device-code sign-in. Used by the
        // TOSPlayerIOSUITests one-time setup script — the simulator's prior
        // sign-in cookies were stale server-side, and the test needs a fresh
        // `__Secure-YT_TVFAS` to pass. The test runner reads the userCode from
        // the device log, shows it to the user, the user enters it at
        // youtube.com/activate on a real device, and the sign-in completes.
        if ProcessInfo.processInfo.arguments.contains("--uitesting-trigger-sign-in") {
            Task { @MainActor in
                self.clearAllForTest()
                await self.beginSignIn()
            }
        }
    }

    // MARK: - Public API

    /// Step 1 – request a device code and expose the user_code for display.
    /// Call this when the user taps "Sign in". Pass `mode` to add an account
    /// while signed in or to re-authenticate a specific registered account.
    public func beginSignIn(mode: SignInMode? = nil) async {
        if let mode { signInMode = mode }
        guard !isSigningIn else {
            authLog.notice("beginSignIn() — already in progress, ignoring duplicate call")
            return
        }
        isSigningIn = true
        defer { isSigningIn = false }
        pollTask?.cancel()
        pollTask = nil
        pendingSignIn = nil
        let attemptID = UUID()
        currentSignInAttemptID = attemptID
        error = nil
        pendingActivation = nil
        authLog.notice("beginSignIn() — fetching credentials…")

        let creds = await credentialsFetcher.credentials()
        authLog.notice("Using clientId: \(creds.clientId)")

        do {
            let deviceResponse = try await retryWithBackoff { [self] in
                try await requestDeviceCode(creds: creds)
            }
            authLog.notice(
                "✅ Got device code. userCode=\(deviceResponse.userCode) expiresIn=\(deviceResponse.expiresIn)s interval=\(deviceResponse.interval)s"
            )
            let expiresAt = Date().addingTimeInterval(TimeInterval(deviceResponse.expiresIn))
            let fallbackURL = URL(string: "https://yt.be/activate") ?? URL(string: "https://youtube.com/activate")!
            let verURL = URL(string: deviceResponse.verificationURL) ?? fallbackURL

            pendingActivation = ActivationInfo(
                userCode: deviceResponse.userCode,
                verificationURL: verURL,
                expiresAt: expiresAt
            )

            // Step 2 – start polling in the background
            let interval = max(TimeInterval(deviceResponse.interval), 5)
            currentDeviceCode = deviceResponse.deviceCode
            currentInterval = interval
            currentCreds = creds
            pollTask = Task { [weak self] in
                await self?.pollForToken(
                    deviceCode: deviceResponse.deviceCode,
                    interval: interval,
                    creds: creds,
                    attemptID: attemptID)
            }
        } catch {
            authLog.error("❌ beginSignIn error: \(String(describing: error))")
            if currentSignInAttemptID == attemptID {
                currentSignInAttemptID = nil
                pendingActivation = nil
            }
            self.error = error
        }
    }

    /// Cancel an in-progress activation.
    public func cancelSignIn() {
        pollTask?.cancel()
        pollTask = nil
        pendingActivation = nil
        pendingSignIn = nil
        currentSignInAttemptID = nil
        currentDeviceCode = nil
        currentCreds = nil
        signInMode = .signIn
    }

    /// Call when the app returns to the foreground while a sign-in is in progress.
    public func handleForeground() {
        let allowed: Bool
        switch signInMode {
        case .addAccount, .reauth:
            allowed = true
        case .signIn:
            allowed = !isSignedIn && accessToken == nil
        }
        guard allowed else { return }
        guard let pending = pendingActivation, pending.expiresAt > Date() else { return }
        guard let deviceCode = currentDeviceCode, let creds = currentCreds,
            let attemptID = currentSignInAttemptID
        else { return }
        authLog.notice("handleForeground() — restarting poll immediately")
        pollTask?.cancel()
        let interval = currentInterval
        pollTask = Task { [weak self] in
            await self?.pollForToken(
                deviceCode: deviceCode,
                interval: interval,
                creds: creds,
                pollImmediately: true,
                attemptID: attemptID)
        }
    }

    /// Refreshes the access token now if it has expired or will expire within the next 5 minutes.
    /// Safe to call on every app-active transition. No-op when not signed in.
    public func refreshIfNeeded() async {
        guard isSignedIn, let expiry = tokenExpiry else { return }
        guard expiry.timeIntervalSinceNow < 5 * 60 else { return }
        guard let refresh = refreshToken else { return }
        authLog.notice("refreshIfNeeded() — token expires soon, refreshing")
        let creds = await credentialsFetcher.credentials()
        do {
            try await refreshAccessToken(refreshToken: refresh, creds: creds)
        } catch AuthError.cancelled {
            return
        } catch {
            authLog.error("refreshIfNeeded() failed: \(String(describing: error))")
            if sessionState != .reauthRequired {
                sessionErrorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Multi-account management

    /// Switches the active session to another registered signed-in account.
    /// Cancels in-flight work, clears shared cookies/caches, restores the target's
    /// isolated tokens and per-account Brand Account selection, then posts
    /// `.activeAccountDidChange` so the app syncs API tokens and reloads feeds.
    @discardableResult
    public func switchAccount(to accountID: String) async -> Bool {
        guard accountID != activeAccountID else {
            return isSignedIn && activeAccount?.status == .signedIn
        }
        guard accounts.first(where: { $0.id == accountID })?.status == .signedIn else {
            return false
        }
        cancelSessionTasks()
        pendingActivation = nil
        pendingSignIn = nil
        currentSignInAttemptID = nil
        currentDeviceCode = nil
        currentCreds = nil
        signInMode = .signIn
        sessionEpoch &+= 1
        let previousID = activeAccountID

        clearYouTubeCookies()
        URLCache.shared.removeAllCachedResponses()
        await VideoPreloadCache.shared.evictAuthSensitiveData()

        let snapshot = await enqueuePersistence { [weak self] in
            guard let self else { return nil as AccountSessionSnapshot? }
            return await self.accountStore.selectAccount(accountID: accountID)
        }.value
        guard let snapshot,
            let account = snapshot.accounts.first(where: { $0.id == accountID }),
            let tokens = snapshot.tokensByAccountID[accountID]
        else { return false }

        applyAccountsSnapshot(snapshot, updateActiveID: true)
        applyActiveAccount(account: account, tokens: tokens, channels: [])
        sessionErrorMessage = nil
        error = nil
        if previousID != nil { postAccountDidChange() }
        scheduleProactiveRefresh()
        if sapisid == nil { Task { await self.fetchYouTubeWebCookies() } }
        Task { await self.loadChannelsIfNeeded() }
        return true
    }

    /// Removes one registered account. Removing the active account behaves like
    /// sign-out and falls back to the most-recently-used remaining account.
    public func removeAccount(_ accountID: String) async {
        if accountID == activeAccountID {
            signOut()
            await waitForPendingPersistence()
            return
        }
        let snapshot = await enqueuePersistence { [weak self] in
            guard let self else { return nil as AccountSessionSnapshot? }
            return await self.accountStore.removeAccount(accountID: accountID)
        }.value
        if let snapshot {
            applyAccountsSnapshot(snapshot, updateActiveID: true)
        }
    }

    public func signOut() {
        let removedID = activeAccountID
        cancelSessionTasks()
        pendingActivation = nil
        pendingSignIn = nil
        currentSignInAttemptID = nil
        currentDeviceCode = nil
        currentCreds = nil
        signInMode = .signIn
        sessionEpoch &+= 1

        clearActiveSessionState()
        if let removedID {
            accounts.removeAll { $0.id == removedID }
        }
        activeAccountID = nil
        sessionState = .signedOut
        sessionErrorMessage = nil
        error = nil

        clearYouTubeCookies()
        URLCache.shared.removeAllCachedResponses()
        Task { await VideoPreloadCache.shared.evictAuthSensitiveData() }

        enqueuePersistence { [weak self] in
            guard let self else { return }
            let snapshot: AccountSessionSnapshot
            if let removedID {
                snapshot = await self.accountStore.removeAccount(accountID: removedID)
            } else {
                snapshot = await self.accountStore.snapshot()
            }
            if let nextID = snapshot.activeAccountID, nextID != removedID,
                let account = snapshot.accounts.first(where: { $0.id == nextID }),
                let tokens = snapshot.tokensByAccountID[nextID]
            {
                self.applyAccountsSnapshot(snapshot, updateActiveID: true)
                self.applyActiveAccount(account: account, tokens: tokens, channels: [])
                self.sessionErrorMessage = nil
                self.postAccountDidChange()
                self.scheduleProactiveRefresh()
                if self.sapisid == nil {
                    Task { await self.fetchYouTubeWebCookies() }
                }
                Task { await self.loadChannelsIfNeeded() }
            } else {
                self.applyAccountsSnapshot(snapshot, updateActiveID: true)
            }
        }
    }

    /// Clears the in-memory auth session without touching the keychain.
    /// Used by `--uitesting-sign-out` so UI tests can verify signed-out UI on a
    /// simulator that has real credentials stored in the keychain.
    public func clearSession() {
        cancelSessionTasks()
        pendingActivation = nil
        pendingSignIn = nil
        currentSignInAttemptID = nil
        currentDeviceCode = nil
        currentCreds = nil
        signInMode = .signIn
        sessionEpoch &+= 1
        clearActiveSessionState()
        accounts = []
        activeAccountID = nil
        sessionState = .signedOut
        sessionErrorMessage = nil
        error = nil
    }

    /// Clears EVERYTHING (in-memory + keychain + cookies). Used by the test
    /// setup path that needs to drive a fresh device-code sign-in (the
    /// simulator's stale `__Secure-YT_TVFAS` from an earlier sign-in
    /// wasn't being honored by YouTube's player-config check — see
    /// TOSPlayerIOSUITests' skip message for the full root cause).
    public func clearAllForTest() {
        clearSession()
        clearKeychain()
        // Wipe both cookie stores (URLSession's binarycookies + WKWebView's
        // origin index). Without this, the IFrame would still see stale
        // cookies from the previous sign-in.
        if let cookies = HTTPCookieStorage.shared.cookies {
            for cookie in cookies {
                HTTPCookieStorage.shared.deleteCookie(cookie)
            }
        }
        // WKWebsiteDataStore is only available where WebKit ships (iOS, macOS,
        // visionOS, iPadOS). tvOS has no WebKit framework at all, so skip the
        // WKWebView-side cookie wipe there — the URLSession/HTTPCookieStorage
        // wipe above is the only one that exists.
        #if canImport(WebKit)
        let dataStore = WKWebsiteDataStore.default()
        dataStore.removeData(ofTypes: [WKWebsiteDataTypeCookies], modifiedSince: Date(timeIntervalSince1970: 0)) {
            authLog.notice("[clearAllForTest] WKWebsiteDataStore cookies removed")
        }
        authLog.notice("[clearAllForTest] cleared in-memory + keychain + HTTPCookieStorage + WKWebsiteDataStore")
        #else
        authLog.notice(
            "[clearAllForTest] cleared in-memory + keychain + HTTPCookieStorage (no WebKit on this platform)")
        #endif
    }

    /// Returns a valid access token, refreshing if necessary.
    public func validAccessToken() async throws -> String {
        if sessionState == .reauthRequired { throw AuthError.reauthRequired }
        if let t = accessToken, let exp = tokenExpiry, exp > Date() { return t }
        guard let refresh = refreshToken else { throw AuthError.notSignedIn }
        let creds = await credentialsFetcher.credentials()
        try await retryWithBackoff(maxAttempts: 2) { [self] in
            try await refreshAccessToken(refreshToken: refresh, creds: creds)
        }
        guard let t = accessToken else { throw AuthError.notSignedIn }
        return t
    }

    // MARK: - Proactive token refresh

    /// Schedules a background Task that sleeps until 5 minutes before expiry, then refreshes.
    func scheduleProactiveRefresh() {
        tokenRefreshTask?.cancel()
        let expectedAccountID = activeAccountID
        let expectedEpoch = sessionEpoch
        guard let expiry = tokenExpiry, refreshToken != nil else { return }
        let delay = max(expiry.timeIntervalSinceNow - 5 * 60, 0)
        authLog.notice("scheduleProactiveRefresh() — refreshing in \(Int(delay))s")
        tokenRefreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            guard self.isSignedIn, self.activeAccountID == expectedAccountID,
                self.sessionEpoch == expectedEpoch, let refresh = self.refreshToken
            else { return }
            let creds = await self.credentialsFetcher.credentials()
            do {
                try await self.refreshAccessToken(refreshToken: refresh, creds: creds)
                guard self.activeAccountID == expectedAccountID, self.sessionEpoch == expectedEpoch,
                    self.isSignedIn
                else { return }
                authLog.notice("scheduleProactiveRefresh() — token refreshed ✅")
                self.scheduleProactiveRefresh()
            } catch {
                authLog.error("scheduleProactiveRefresh() failed: \(String(describing: error))")
                if self.activeAccountID == expectedAccountID, self.sessionEpoch == expectedEpoch,
                    self.sessionState != .reauthRequired
                {
                    self.sessionErrorMessage = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Helpers

    func cancelSessionTasks() {
        pollTask?.cancel()
        pollTask = nil
        tokenRefreshTask?.cancel()
        tokenRefreshTask = nil
    }
}
