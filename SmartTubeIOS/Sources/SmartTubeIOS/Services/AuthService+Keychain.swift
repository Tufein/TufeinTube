import Foundation
import SmartTubeIOSCore

extension AuthService {

    // MARK: - Serialized persistence

    /// Runs `body` after all previously enqueued persistence operations. All
    /// account/token mutations go through this chain so a synchronous sign-out
    /// cannot race a newer sign-in's Keychain write (or vice versa).
    @discardableResult
    func enqueuePersistence<T: Sendable>(
        _ body: @escaping @MainActor () async -> T
    ) -> Task<T, Never> {
        let previous = persistenceTail
        let task = Task { @MainActor in
            _ = await previous?.value
            return await body()
        }
        persistenceTail = Task { @MainActor in
            _ = await task.value
        }
        return task
    }

    /// Awaits all currently queued persistence operations (used by switch/sign-out
    /// and tests to observe the settled state).
    func waitForPendingPersistence() async {
        if let tail = persistenceTail {
            await tail.value
        }
    }

    func currentTokenSnapshot() -> TokenManager.Snapshot {
        TokenManager.Snapshot(
            accessToken: accessToken,
            refreshToken: refreshToken,
            tokenExpiry: tokenExpiry,
            accountName: accountName,
            accountAvatarURL: accountAvatarURL,
            sapisid: sapisid,
            pageId: activePageId,
            gaiaId: gaiaId
        )
    }

    func applyAccountsSnapshot(_ snapshot: AccountSessionSnapshot, updateActiveID: Bool) {
        accounts = snapshot.accounts
        if updateActiveID { activeAccountID = snapshot.activeAccountID }
    }

    /// Applies an account's isolated token snapshot and metadata to the observable
    /// single-account properties (existing consumers remain backed by active account).
    func applyActiveAccount(
        account: RegisteredAccount,
        tokens: TokenManager.Snapshot,
        channels newChannels: [YouTubeChannel] = []
    ) {
        activeAccountID = account.id
        if let index = accounts.firstIndex(where: { $0.id == account.id }) {
            accounts[index] = account
        } else {
            accounts.append(account)
        }

        let hasTokens = tokens.accessToken != nil || tokens.refreshToken != nil
        let signedIn = hasTokens && account.status == .signedIn

        accessToken = signedIn ? tokens.accessToken : nil
        refreshToken = signedIn ? tokens.refreshToken : nil
        tokenExpiry = signedIn ? tokens.tokenExpiry : nil
        sapisid = signedIn ? tokens.sapisid : nil
        gaiaId = signedIn ? (tokens.gaiaId ?? account.gaiaId) : nil
        accountName = account.accountName
        accountAvatarURL = account.avatarURL
        activePageId = signedIn ? account.activePageId : nil
        ActiveChannel.shared.set(pageId: activePageId)
        channels = newChannels

        // If the stored access token has already expired, clear it so that
        // view observers (e.g. HomeView.task(id: auth.accessToken)) don't fire
        // API requests with a stale token. Proactive refresh will obtain a
        // fresh token and set accessToken once it succeeds.
        if signedIn, let expiry = tokenExpiry, expiry <= Date() {
            accessToken = nil
        }

        isSignedIn = signedIn
        sessionState = signedIn ? .signedIn : (account.status == .reauthRequired ? .reauthRequired : .signedOut)
    }

    func clearActiveSessionState() {
        accessToken = nil
        sapisid = nil
        refreshToken = nil
        tokenExpiry = nil
        gaiaId = nil
        accountName = nil
        accountAvatarURL = nil
        resetChannels()
        isSignedIn = false
    }

    func postAccountDidChange() {
        notificationCenter.post(name: .activeAccountDidChange, object: nil)
    }

    // MARK: - Persistence (delegates to AccountSessionStore)

    /// Captures the active session immediately and enqueues a serialized save.
    func saveToKeychain() {
        guard let accountID = activeAccountID,
            let account = accounts.first(where: { $0.id == accountID }),
            account.status == .signedIn
        else { return }
        let tokens = currentTokenSnapshot()
        let epoch = sessionEpoch
        enqueuePersistence { [weak self] in
            guard let self, self.sessionEpoch == epoch else { return }
            guard let snapshot = await self.accountStore.saveSession(accountID: accountID, tokens: tokens)
            else { return }
            if self.activeAccountID == accountID { self.accounts = snapshot.accounts }
        }
    }

    /// Awaits the serialized save (token refresh/profile/cookie flows that must
    /// not return before the Keychain write has completed).
    @discardableResult
    func saveToKeychainAndWait() async -> Bool {
        guard let accountID = activeAccountID,
            let account = accounts.first(where: { $0.id == accountID }),
            account.status == .signedIn
        else { return false }
        let tokens = currentTokenSnapshot()
        let epoch = sessionEpoch
        return await enqueuePersistence { [weak self] in
            guard let self, self.sessionEpoch == epoch else { return false }
            guard let snapshot = await self.accountStore.saveSession(accountID: accountID, tokens: tokens)
            else { return false }
            if self.activeAccountID == accountID { self.accounts = snapshot.accounts }
            return true
        }.value
    }

    /// Persists discovered SAPISID/Gaia ID for the account that initiated the
    /// cookie exchange (dropped if the active account changed in flight).
    func persistActiveCookies(
        accountID: String,
        sapisid: String?,
        gaiaId: String?,
        epoch: Int
    ) async {
        guard activeAccountID == accountID, sessionEpoch == epoch else { return }
        let snapshot = await enqueuePersistence { [weak self] in
            guard let self, self.activeAccountID == accountID, self.sessionEpoch == epoch else {
                return nil as AccountSessionSnapshot?
            }
            return await self.accountStore.updateCookies(
                accountID: accountID, sapisid: sapisid, gaiaId: gaiaId)
        }.value
        if let snapshot, activeAccountID == accountID {
            accounts = snapshot.accounts
        }
    }

    func loadFromKeychain() {
        let snapshot = accountStore.initialSnapshot
        accounts = snapshot.accounts
        activeAccountID = snapshot.activeAccountID
        if let account = snapshot.activeAccount, let tokens = snapshot.activeTokens {
            applyActiveAccount(account: account, tokens: tokens, channels: [])
            if account.status == .reauthRequired {
                sessionErrorMessage = AuthError.reauthRequired.localizedDescription
            }
        } else {
            isSignedIn = false
            sessionState = .signedOut
            activePageId = nil
            ActiveChannel.shared.set(pageId: nil)
        }
        // Backward compatibility: schedule proactive refresh after loading a
        // valid refresh token (also handles access tokens expired while closed).
        if isSignedIn { scheduleProactiveRefresh() }
        // If signed in but no SAPISID, attempt to obtain it in the background.
        // Trigger even when accessToken is nil (expired) — fetchYouTubeWebCookies
        // calls validAccessToken() which refreshes the token if needed before
        // making any API requests (OAuthLogin → Multilogin).
        if isSignedIn && sapisid == nil {
            Task { await self.fetchYouTubeWebCookies() }
        }
    }

    func clearKeychain() {
        enqueuePersistence { [weak self] in
            await self?.accountStore.clearAll()
        }
    }
}
