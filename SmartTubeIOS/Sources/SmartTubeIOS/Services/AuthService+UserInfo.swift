import Foundation
import SmartTubeIOSCore

extension AuthService {

    // MARK: - Account profile parsing

    struct AccountProfile: Sendable {
        let channels: [YouTubeChannel]
        let accountName: String?
        let avatarURL: URL?
        let hasAccountItem: Bool
        let topLevelKeys: [String]

        static let empty = AccountProfile(
            channels: [], accountName: nil, avatarURL: nil, hasAccountItem: false, topLevelKeys: [])
    }

    /// Fetches `accounts_list` with the supplied token and parses profile/channels
    /// without touching the active session. Used both by fetchUserInfo (active
    /// account) and by device-code completion (staged token).
    func fetchAccountProfile(token: String) async throws -> AccountProfile {
        authLog.notice("fetchUserInfo() — token len=\(token.count), calling InnerTube accounts_list API")
        // Android methodology: POST to www.youtube.com/youtubei/v1/account/accounts_list
        // with TV client context + accountReadMask. Mirrors AuthApi.java @POST accounts_list
        // and AuthApiHelper.getAccountsListQuery() which uses PostDataHelper.createQueryTV().
        var req = URLRequest(url: Self.accountsListURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = [
            "context": [
                "client": [
                    "hl": "en",
                    "gl": "US",
                    "clientName": InnerTubeClients.TV.name,
                    "clientVersion": InnerTubeClients.TV.version,
                ]
            ],
            "accountReadMask": [
                "returnOwner": true,
                "returnBrandAccounts": true,
                "returnPersonaAccounts": false,
            ],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: req)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        authLog.notice("fetchUserInfo() — HTTP \(statusCode) bytes=\(data.count)")
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            authLog.error("fetchUserInfo() — JSON parse failed")
            return .empty
        }
        let channels = YouTubeChannel.list(fromAccountsList: json)
        authLog.notice("fetchUserInfo() — channels=\(channels.count)")
        guard let item = extractAccountItem(from: json) else {
            authLog.error("fetchUserInfo() — could not find accountItem; top-level keys=\(Array(json.keys))")
            return AccountProfile(
                channels: channels,
                accountName: nil,
                avatarURL: nil,
                hasAccountItem: false,
                topLevelKeys: Array(json.keys)
            )
        }
        var name: String?
        if let nameDict = item["accountName"] as? [String: Any] {
            name =
                (nameDict["runs"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined()
                ?? nameDict["simpleText"] as? String
        }
        authLog.notice("fetchUserInfo() — accountName present=\(name != nil)")
        var avatar: URL?
        if let photoDict = item["accountPhoto"] as? [String: Any],
            let thumbnails = photoDict["thumbnails"] as? [[String: Any]],
            let last = thumbnails.last,
            let urlStr = last["url"] as? String
        {
            avatar = URL(string: urlStr.hasPrefix("//") ? "https:\(urlStr)" : urlStr)
            authLog.notice("fetchUserInfo() — avatarURL present=\(avatar != nil)")
        }
        return AccountProfile(
            channels: channels,
            accountName: name,
            avatarURL: avatar,
            hasAccountItem: true,
            topLevelKeys: Array(json.keys)
        )
    }

    // MARK: - User info (active account)

    func fetchUserInfo() async throws {
        let expectedAccountID = activeAccountID
        let expectedEpoch = sessionEpoch
        authLog.notice("fetchUserInfo() — calling validAccessToken()")
        let token = try await validAccessToken()
        let profile = try await fetchAccountProfile(token: token)
        guard activeAccountID == expectedAccountID, sessionEpoch == expectedEpoch else { return }
        applyChannels(profile.channels)
        authLog.notice("fetchUserInfo() — channels=\(self.channels.count)")
        guard profile.hasAccountItem else {
            authLog.error("fetchUserInfo() — could not find accountItem; top-level keys=\(profile.topLevelKeys)")
            return
        }
        if let name = profile.accountName {
            accountName = name
        }
        authLog.notice("fetchUserInfo() — accountName present=\(self.accountName != nil)")
        if let avatar = profile.avatarURL {
            accountAvatarURL = avatar
        }
        if let channel = activeChannel, !channel.isPrimary {
            accountName = channel.name
            accountAvatarURL = channel.avatarURL
        }
        await saveToKeychainAndWait()
    }

    /// Walk Android's AccountsList JSON path:
    /// contents[0].accountSectionListRenderer.contents[0].accountItemSectionRenderer.contents[].accountItem
    /// Returns the first account with isSelected==true, or the first available account.
    func extractAccountItem(from json: [String: Any]) -> [String: Any]? {
        guard let contents = json["contents"] as? [[String: Any]],
            let firstSection = contents.first,
            let sectionListRenderer = firstSection["accountSectionListRenderer"] as? [String: Any],
            let sectionContents = sectionListRenderer["contents"] as? [[String: Any]],
            let firstItemSection = sectionContents.first,
            let itemSectionRenderer = firstItemSection["accountItemSectionRenderer"] as? [String: Any],
            let items = itemSectionRenderer["contents"] as? [[String: Any]]
        else { return nil }
        return items.compactMap { $0["accountItem"] as? [String: Any] }
            .first(where: { $0["isSelected"] as? Bool == true })
            ?? items.compactMap { $0["accountItem"] as? [String: Any] }.first
    }
}
