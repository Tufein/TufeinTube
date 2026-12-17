import Foundation
import SmartTubeIOSCore

extension AuthService {

    // MARK: - Token refresh

    func refreshAccessToken(refreshToken: String, creds: YouTubeClientCredentials) async throws {
        let expectedAccountID = activeAccountID
        let expectedEpoch = sessionEpoch
        var req = URLRequest(url: Self.tokenURL)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = formEncode([
            "refresh_token": refreshToken,
            "client_id": creds.clientId,
            "client_secret": creds.clientSecret,
            "grant_type": "refresh_token",
        ])

        let (data, response) = try await session.data(for: req)
        // Drop the response if the user switched accounts or signed out while the
        // refresh request was in flight.
        guard activeAccountID == expectedAccountID, sessionEpoch == expectedEpoch else {
            throw AuthError.cancelled
        }
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0

        // Detect permanent refresh-token failures (revoked, expired, invalid credentials).
        // Google returns HTTP 400/401 with {"error":"invalid_grant"} or "invalid_client".
        // These are unrecoverable: keep the registered account so the user can sign in
        // again, clear its tokens, and surface the re-auth state in the UI.
        if (statusCode == 400 || statusCode == 401),
            let errJson = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let oauthError = errJson["error"] as? String,
            ["invalid_grant", "invalid_client", "unauthorized_client"].contains(oauthError)
        {
            authLog.error("refreshAccessToken: permanent failure (\(oauthError)) — re-auth required")
            if let accountID = expectedAccountID {
                await markRequiresReauth(accountID: accountID, expectedEpoch: expectedEpoch)
            } else {
                sessionState = .reauthRequired
                sessionErrorMessage = AuthError.reauthRequired.localizedDescription
                clearActiveSessionState()
            }
            throw AuthError.reauthRequired
        }

        guard (200..<300).contains(statusCode),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw AuthError.tokenExchangeFailed }

        accessToken = json["access_token"] as? String
        if let exp = json["expires_in"] as? TimeInterval {
            tokenExpiry = Date().addingTimeInterval(exp - 60)
        }
        if let idToken = json["id_token"] as? String,
            let gid = OAuthIdentity.gaiaId(fromIDToken: idToken)
        {
            gaiaId = gid
        }
        isSignedIn = accessToken != nil
        if isSignedIn {
            sessionState = .signedIn
            sessionErrorMessage = nil
        }
        await saveToKeychainAndWait()
        scheduleProactiveRefresh()
    }

    /// Marks the active account as re-authentication required and clears its tokens
    /// both in memory and in the isolated Keychain service.
    func markRequiresReauth(accountID: String, expectedEpoch: Int) async {
        guard activeAccountID == accountID, sessionEpoch == expectedEpoch else { return }
        cancelSessionTasks()
        accessToken = nil
        refreshToken = nil
        tokenExpiry = nil
        sapisid = nil
        gaiaId = nil
        isSignedIn = false
        resetChannels()
        sessionState = .reauthRequired
        sessionErrorMessage = AuthError.reauthRequired.localizedDescription
        if let account = accounts.first(where: { $0.id == accountID }) {
            accountName = account.accountName
            accountAvatarURL = account.avatarURL
        }
        sessionEpoch &+= 1

        clearYouTubeCookies()
        URLCache.shared.removeAllCachedResponses()
        Task { await VideoPreloadCache.shared.evictAuthSensitiveData() }

        let snapshot = await enqueuePersistence { [weak self] in
            guard let self else { return nil as AccountSessionSnapshot? }
            return await self.accountStore.markRequiresReauth(accountID: accountID)
        }.value
        if let snapshot {
            applyAccountsSnapshot(snapshot, updateActiveID: true)
        }
    }
}
