import Foundation
import SmartTubeIOSCore

extension AuthService {

    // MARK: - Device Code request

    struct DeviceCodeResponse: Sendable {
        let deviceCode: String
        let userCode: String
        let verificationURL: String
        let expiresIn: Int
        let interval: Int
    }

    func requestDeviceCode(creds: YouTubeClientCredentials) async throws -> DeviceCodeResponse {
        var req = URLRequest(url: Self.deviceCodeURL)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = formEncode([
            "client_id": creds.clientId,
            "client_secret": creds.clientSecret,
            "scope": scope,
        ])

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AuthError.deviceCodeRequestFailed
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let deviceCode = json["device_code"] as? String,
            let userCode = json["user_code"] as? String,
            let verURL = json["verification_url"] as? String,
            let expiresIn = json["expires_in"] as? Int
        else { throw AuthError.deviceCodeRequestFailed }

        return DeviceCodeResponse(
            deviceCode: deviceCode,
            userCode: userCode,
            verificationURL: verURL,
            expiresIn: expiresIn,
            interval: json["interval"] as? Int ?? 5
        )
    }

    // MARK: - Polling

    func pollForToken(
        deviceCode: String,
        interval: TimeInterval,
        creds: YouTubeClientCredentials,
        pollImmediately: Bool = false,
        attemptID: UUID? = nil
    ) async {
        let attempt = attemptID ?? currentSignInAttemptID
        authLog.notice("Starting poll loop (interval \(Int(interval))s, immediate=\(pollImmediately))")
        var skipInitialSleep = pollImmediately
        while !Task.isCancelled {
            if skipInitialSleep {
                skipInitialSleep = false
            } else {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
            guard !Task.isCancelled else { return }
            guard let attempt, currentSignInAttemptID == attempt else { return }

            do {
                try await exchangeDeviceCode(deviceCode: deviceCode, creds: creds)
                guard !Task.isCancelled, currentSignInAttemptID == attempt else { return }
                authLog.notice("✅ Token exchanged — fetching user info")
                let completed = await completeDeviceSignIn(attemptID: attempt)
                if completed {
                    pendingActivation = nil
                    pollTask = nil
                    return
                }
                if Task.isCancelled || currentSignInAttemptID != attempt {
                    return
                }
                return
            } catch AuthError.authorizationPending {
                authLog.debug("Polling… (authorization_pending)")
                continue
            } catch AuthError.slowDown {
                authLog.notice("slow_down received — waiting extra 5s")
                try? await Task.sleep(nanoseconds: UInt64(5 * 1_000_000_000))
                continue
            } catch let urlError as URLError {
                if Task.isCancelled || urlError.code == .cancelled { return }
                authLog.notice("Network error during poll (transient, retrying): \(urlError.localizedDescription)")
                continue
            } catch {
                authLog.error("❌ Poll error: \(String(describing: error))")
                if Task.isCancelled || currentSignInAttemptID != attempt { return }
                self.error = error
                pendingActivation = nil
                pendingSignIn = nil
                currentSignInAttemptID = nil
                pollTask = nil
                return
            }
        }
        authLog.notice("Poll loop cancelled")
    }

    /// Exchanges the device code for tokens and stages them in `pendingSignIn`.
    /// Staging keeps the active account untouched until profile fetch + account
    /// upsert complete (essential when adding an account while already signed in).
    func exchangeDeviceCode(deviceCode: String, creds: YouTubeClientCredentials) async throws {
        var req = URLRequest(url: Self.tokenURL)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = formEncode([
            "code": deviceCode,
            "client_id": creds.clientId,
            "client_secret": creds.clientSecret,
            "grant_type": "http://oauth.net/grant_type/device/1.0",
        ])

        let (data, response) = try await session.data(for: req)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AuthError.tokenExchangeFailed
        }

        // RFC 8628 §3.5 error codes
        if let oauthError = json["error"] as? String {
            switch oauthError {
            case "authorization_pending": throw AuthError.authorizationPending
            case "slow_down": throw AuthError.slowDown
            case "access_denied": throw AuthError.cancelled
            case "expired_token": throw AuthError.deviceCodeExpired
            default: throw AuthError.tokenExchangeFailed
            }
        }

        guard (200..<300).contains(statusCode) else { throw AuthError.tokenExchangeFailed }
        guard let access = json["access_token"] as? String, !access.isEmpty else {
            throw AuthError.tokenExchangeFailed
        }
        let expiry: Date? = (json["expires_in"] as? TimeInterval).map {
            Date().addingTimeInterval($0 - 60)
        }
        let gaiaId = (json["id_token"] as? String).flatMap { OAuthIdentity.gaiaId(fromIDToken: $0) }
        pendingSignIn = PendingSignIn(
            accessToken: access,
            refreshToken: json["refresh_token"] as? String,
            tokenExpiry: expiry,
            gaiaId: gaiaId
        )
    }

    // MARK: - Completion / account upsert

    /// Finishes a device-code sign-in: fetches profile/channels with the staged
    /// token, upserts the account (by Gaia ID or new ID, or the explicit re-auth
    /// target), activates it, and commits the observable state.
    @discardableResult
    func completeDeviceSignIn(attemptID: UUID) async -> Bool {
        guard let pending = pendingSignIn, currentSignInAttemptID == attemptID else { return false }
        let mode = signInMode

        let profile: AccountProfile
        do {
            profile = try await fetchAccountProfile(token: pending.accessToken)
        } catch {
            authLog.error("fetchUserInfo() after token exchange failed: \(String(describing: error))")
            profile = .empty
        }
        guard !Task.isCancelled, currentSignInAttemptID == attemptID, signInMode == mode else {
            return false
        }

        let identity = AccountIdentity(
            gaiaId: pending.gaiaId,
            accountName: profile.accountName,
            avatarURL: profile.avatarURL
        )
        let tokens = TokenManager.Snapshot(
            accessToken: pending.accessToken,
            refreshToken: pending.refreshToken,
            tokenExpiry: pending.tokenExpiry,
            accountName: profile.accountName,
            accountAvatarURL: profile.avatarURL,
            sapisid: nil,
            pageId: nil,
            gaiaId: pending.gaiaId
        )
        let matchingID = mode.matchingAccountID
        let result = await enqueuePersistence { [weak self] in
            guard let self, self.currentSignInAttemptID == attemptID else {
                return nil as AccountUpsertResult?
            }
            return await self.accountStore.upsertAccount(
                identity: identity,
                tokens: tokens,
                matchingAccountID: matchingID,
                makeActive: true
            )
        }.value
        guard let result, currentSignInAttemptID == attemptID else { return false }

        let previousActiveID = activeAccountID
        pendingSignIn = nil
        currentSignInAttemptID = nil
        signInMode = .signIn
        sessionEpoch &+= 1

        applyAccountsSnapshot(result.snapshot, updateActiveID: true)
        applyActiveAccount(account: result.account, tokens: result.tokens, channels: profile.channels)
        if let pageId = activePageId, let channel = channels.first(where: { $0.pageId == pageId }),
            !channel.isPrimary
        {
            accountName = channel.name
            accountAvatarURL = channel.avatarURL
        }
        sessionErrorMessage = nil
        error = nil
        pollTask = nil
        pendingActivation = nil
        currentDeviceCode = nil
        currentCreds = nil
        signInCompletionCount += 1
        authLog.notice("✅ Signed in as \(self.accountName ?? "unknown")")
        await saveToKeychainAndWait()
        if let previousActiveID, previousActiveID != result.account.id {
            postAccountDidChange()
        }
        scheduleProactiveRefresh()
        // Fetch YouTube.com SAPISID cookie for WEB_CREATOR SAPISIDHASH auth.
        // Best-effort: runs in background, failure doesn't block sign-in.
        Task { await self.fetchYouTubeWebCookies() }
        return true
    }
}
