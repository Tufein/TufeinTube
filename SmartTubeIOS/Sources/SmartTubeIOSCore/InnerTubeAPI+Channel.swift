import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Channel extras model

/// Tolerant About-tab metadata extracted from channel responses.
private struct ChannelAboutMetadata {
    var description: String?
    var links: [ChannelLink] = []
    var joinedDateText: String?
    var viewCountText: String?
    var country: String?
}

// MARK: - Channel endpoints

extension InnerTubeAPI {

    /// Testing hooks so unit tests can exercise the channel-tab parsers without network.
    func parseChannelForTesting(
        _ json: [String: Any], channelId: String
    ) throws -> (channel: Channel, videos: VideoGroup) {
        try parseChannel(from: json, channelId: channelId)
    }

    func parseChannelPlaylistsForTesting(_ json: [String: Any]) -> [PlaylistInfo] {
        parseChannelPlaylists(from: json)
    }

    func channelTabNextPageTokenForTesting(_ json: [String: Any]) -> String? {
        channelTabNextPageToken(from: json)
    }

    public func fetchChannel(channelId: String) async throws -> (channel: Channel, videos: VideoGroup) {
        // @handle strings are not valid browseIds — resolve to the real UC… channel ID first.
        let resolvedId: String
        if channelId.hasPrefix("@") {
            tubeLog.notice("fetchChannel resolving handle \(channelId, privacy: .public)")
            resolvedId = try await resolveChannelHandle(channelId)
            tubeLog.notice("fetchChannel resolved \(channelId, privacy: .public) → \(resolvedId, privacy: .public)")
        } else {
            resolvedId = channelId
        }
        var body = makeBody(client: webClientContext)
        body["browseId"] = resolvedId
        tubeLog.notice("fetchChannel browseId=\(resolvedId, privacy: .public)")
        let data = try await post(endpoint: "browse", body: body)
        return try parseChannel(from: data, channelId: resolvedId)
    }

    /// Lightweight channel thumbnail fetch.
    /// Requests the About tab (params `EgVhYm91dA==`) which returns only channel
    /// metadata (no video grid), making the response much smaller than a full channel page.
    /// Used by BrowseViewModel.enrichChannelAvatars() to patch avatar URLs into the
    /// channel list after the initial fast tile-based load.
    public func fetchChannelThumbnailURL(channelId: String) async throws -> URL? {
        let resolvedId: String
        if channelId.hasPrefix("@") {
            resolvedId = try await resolveChannelHandle(channelId)
        } else {
            resolvedId = channelId
        }
        var body = makeBody(client: webClientContext)
        body["browseId"] = resolvedId
        body["params"] = "EgVhYm91dA=="  // About tab — header only, no video grid
        let data = try await post(endpoint: "browse", body: body)
        let (channel, _) = try parseChannel(from: data, channelId: resolvedId)
        return channel.thumbnailURL
    }

    public func fetchChannelVideos(channelId: String, continuationToken: String? = nil) async throws -> VideoGroup {
        try await fetchChannelTabVideos(
            channelId: channelId,
            params: "EgZ2aWRlb3PyBgQKAjoA",  // "Videos" tab parameter
            continuationToken: continuationToken,
            title: nil
        )
    }

    /// Fetches the channel's dedicated Shorts tab (49 Shorts on a full first page).
    public func fetchChannelShorts(channelId: String, continuationToken: String? = nil) async throws -> VideoGroup {
        try await fetchChannelTabVideos(
            channelId: channelId,
            params: "EgZzaG9ydHPyBgUKA5oBAA==",  // "Shorts" tab parameter (decoded)
            continuationToken: continuationToken,
            title: "Shorts"
        )
    }

    /// Fetches the channel's Live tab (live now plus past streams).
    public func fetchChannelLive(channelId: String, continuationToken: String? = nil) async throws -> VideoGroup {
        try await fetchChannelTabVideos(
            channelId: channelId,
            params: "EgdzdHJlYW1z8gYECgJ6AA==",  // "Live" tab parameter (decoded)
            continuationToken: continuationToken,
            title: "Live"
        )
    }

    /// Fetches one video-bearing channel tab. The next-page token is taken from the
    /// SELECTED tab's content only: the channel header also contains continuation
    /// tokens for its "and N more links" engagement panel, and the generic parser
    /// would otherwise mistake those for the next page of videos.
    private func fetchChannelTabVideos(
        channelId: String,
        params: String,
        continuationToken: String?,
        title: String?
    ) async throws -> VideoGroup {
        var body = makeBody(client: webClientContext, continuationToken: continuationToken)
        if continuationToken == nil {
            body["browseId"] = channelId
            body["params"] = params
        }
        tubeLog.notice(
            "fetchChannelTab browseId=\(channelId, privacy: .public) title=\(title ?? "Videos", privacy: .public) hasContinuation=\(continuationToken != nil, privacy: .public)"
        )
        let data = try await post(endpoint: "browse", body: body)
        let group = try parseVideoGroup(from: data, title: title)
        let tabToken = channelTabNextPageToken(from: data)
        return VideoGroup(title: group.title ?? title, videos: group.videos, nextPageToken: tabToken)
    }

    /// Fetches the channel's Playlists tab.
    public func fetchChannelPlaylists(
        channelId: String,
        continuationToken: String? = nil
    ) async throws -> (playlists: [PlaylistInfo], nextPageToken: String?) {
        var body = makeBody(client: webClientContext, continuationToken: continuationToken)
        if continuationToken == nil {
            body["browseId"] = channelId
            body["params"] = "EglwbGF5bGlzdHPyBgoKCEIGCgIQaCIA"  // "Playlists" tab parameter
        }
        tubeLog.notice(
            "fetchChannelPlaylists browseId=\(channelId, privacy: .public) hasContinuation=\(continuationToken != nil, privacy: .public)"
        )
        let data = try await post(endpoint: "browse", body: body)
        let playlists = parseChannelPlaylists(from: data)
        let nextToken = channelTabNextPageToken(from: data)
        tubeLog.notice(
            "fetchChannelPlaylists → \(playlists.count, privacy: .public) playlists, more=\(nextToken != nil, privacy: .public)"
        )
        return (playlists, nextToken)
    }

    // MARK: - Private channel helpers

    /// Resolves a YouTube `@handle` to the canonical `UC…` channel ID using the
    /// InnerTube `navigation/resolve_url` endpoint.
    ///
    /// Some channels (e.g. ones still on a legacy custom-URL slug rather than a
    /// true `@handle` — confirmed live for `@nieuwsuur`, which redirects to
    /// `/Nieuwsuur`) make `resolve_url` return a `urlEndpoint` instead of a
    /// `browseEndpoint`, with no `browseId` anywhere in the response. The old
    /// fallback ("pass the handle through unchanged, /browse accepts @handle as
    /// browseId") does NOT hold for these — confirmed live: `/browse` with
    /// `browseId: "@nieuwsuur"` returns HTTP 400 — which is GitHub issue #79.
    ///
    /// So when `resolve_url` doesn't yield a `browseId`, fall back to searching
    /// for the handle and matching a `channelRenderer` result's
    /// `canonicalBaseUrl` against it — this is how the real channel ID
    /// (`UCExcZNwh_3Mwm4fF4VSiu2w` for `@nieuwsuur`) was found and verified live.
    private func resolveChannelHandle(_ handle: String) async throws -> String {
        let handleURL = "https://www.youtube.com/\(handle)"
        var body = makeBody(client: webClientContext)
        body["url"] = handleURL
        tubeLog.notice("resolveChannelHandle url=\(handleURL, privacy: .public)")
        do {
            let data = try await post(endpoint: "navigation/resolve_url", body: body)
            // Standard shape: { "endpoint": { "browseEndpoint": { "browseId": "UCxxx" } } }
            let endpoint = data["endpoint"] as? [String: Any]
            if let browseId = (endpoint?["browseEndpoint"] as? [String: Any])?["browseId"] as? String,
                !browseId.isEmpty
            {
                tubeLog.notice(
                    "resolveChannelHandle resolved \(handle, privacy: .public) → \(browseId, privacy: .public)")
                return browseId
            }
            // Some channels return a urlEndpoint instead of browseEndpoint — fall through.
            let topKeys = data.keys.joined(separator: ", ")
            tubeLog.warning(
                "resolveChannelHandle: unexpected response keys=[\(topKeys, privacy: .public)] — trying search fallback"
            )
        } catch {
            // resolve_url threw (e.g. HTTP error, consent wall in EU) — fall through.
            tubeLog.warning(
                "resolveChannelHandle: resolve_url threw \(error, privacy: .public) — trying search fallback")
        }
        if let found = try await searchForChannelHandle(handle) {
            tubeLog.notice(
                "resolveChannelHandle: search fallback resolved \(handle, privacy: .public) → \(found, privacy: .public)"
            )
            return found
        }
        // Last resort: pass the handle through unchanged. YouTube's /browse
        // endpoint accepts @handle as a browseId for most (but not all) channels.
        tubeLog.warning("resolveChannelHandle: search fallback found no match — falling back to handle-as-browseId")
        return handle
    }

    /// Searches for `handle` (e.g. "@nieuwsuur") and returns the `UC…` channel ID
    /// of the first `channelRenderer` result whose `canonicalBaseUrl` matches it.
    private func searchForChannelHandle(_ handle: String) async throws -> String? {
        let query = handle.hasPrefix("@") ? String(handle.dropFirst()) : handle
        var body = makeBody(client: webClientContext)
        body["query"] = query
        body["params"] = "EgIQAg%3D%3D"  // search filter: channels only
        let data = try await post(endpoint: "search", body: body)
        let targetPath = "/" + handle.lowercased()

        var found: String? = nil
        func walk(_ obj: Any, depth: Int = 0) {
            guard found == nil, depth < 50 else { return }
            if let dict = obj as? [String: Any] {
                if let renderer = dict["channelRenderer"] as? [String: Any],
                    let channelId = renderer["channelId"] as? String, !channelId.isEmpty
                {
                    let runs = ((renderer["longBylineText"] as? [String: Any])?["runs"] as? [[String: Any]]) ?? []
                    let canonicalBaseUrl = runs.first
                        .flatMap { ($0["navigationEndpoint"] as? [String: Any]) }
                        .flatMap { ($0["browseEndpoint"] as? [String: Any]) }
                        .flatMap { $0["canonicalBaseUrl"] as? String }
                    if canonicalBaseUrl?.lowercased() == targetPath {
                        found = channelId
                        return
                    }
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }
        walk(data)
        return found
    }

    private func parseChannel(from json: [String: Any], channelId: String) throws -> (Channel, VideoGroup) {
        let headerDict = json["header"] as? [String: Any]
        tubeLog.notice(
            "parseChannel header keys=[\((headerDict?.keys.joined(separator: ",")) ?? "nil", privacy: .public)]")
        let header =
            headerDict?["c4TabbedHeaderRenderer"] as? [String: Any]
            ?? headerDict?["pageHeaderRenderer"] as? [String: Any]
        let title =
            header.flatMap { $0["title"] as? String }
            ?? (header?["pageTitle"] as? String)
            ?? {
                // pageHeaderRenderer uses content.pageHeaderViewModel.title,
                // which can be a plain string or a text/dynamicTextViewModel object.
                guard
                    let content = (header?["content"] as? [String: Any])?["pageHeaderViewModel"]
                        as? [String: Any]
                else { return nil }
                guard let titleValue = content["title"] else { return nil }
                if let string = titleValue as? String { return string }
                guard let titleDict = titleValue as? [String: Any] else { return nil }
                if let content = titleDict["content"] as? String, !content.isEmpty { return content }
                if let text = extractText(titleDict), !text.isEmpty { return text }
                if let dynamic = titleDict["dynamicTextViewModel"] as? [String: Any] {
                    if let textDict = dynamic["text"] as? [String: Any] {
                        if let content = textDict["content"] as? String, !content.isEmpty { return content }
                        if let text = extractText(textDict), !text.isEmpty { return text }
                    }
                    if let content = dynamic["content"] as? String, !content.isEmpty { return content }
                }
                return nil
            }()
            ?? ""
        tubeLog.notice(
            "parseChannel header=\(header != nil ? "found" : "nil", privacy: .public) title='\(title, privacy: .public)'"
        )
        let pageHeaderVM = (header?["content"] as? [String: Any])?["pageHeaderViewModel"] as? [String: Any]
        let headerDescription =
            header
            .flatMap { $0["description"] as? [String: Any] }
            .flatMap { extractText($0) }
        // 2026 WEB pageHeaderRenderer:
        // content.pageHeaderViewModel.description.descriptionPreviewViewModel.description.content
        let pageHeaderDescription =
            pageHeaderVM
            .flatMap { $0["description"] as? [String: Any] }
            .flatMap { $0["descriptionPreviewViewModel"] as? [String: Any] }
            .flatMap { $0["description"] as? [String: Any] }
            .flatMap { $0["content"] as? String }
        // Prefer the full channel description from metadata.channelMetadataRenderer
        // (shown on the About tab); the pageHeader preview can be truncated.
        let metadataDict = json["metadata"] as? [String: Any]
        let channelMetadata = metadataDict?["channelMetadataRenderer"] as? [String: Any]
        let metadataDescription = channelMetadata?["description"] as? String
        let aboutMetadata = extractChannelAboutMetadata(from: json)
        let descriptionCandidates: [String?] = [
            metadataDescription, headerDescription, pageHeaderDescription, aboutMetadata.description,
        ]
        var description: String? = nil
        for candidate in descriptionCandidates {
            if let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                description = trimmed
                break
            }
        }
        // avatar: c4TabbedHeaderRenderer uses avatar.thumbnails, pageHeaderRenderer uses banner or content avatar
        let thumbURL: URL? = {
            // c4TabbedHeaderRenderer path
            let avatarDict = header?["avatar"] as? [String: Any]
            let avatarThumbs = avatarDict?["thumbnails"] as? [[String: Any]]
            if let last = avatarThumbs?.last,
                let urlString = last["url"] as? String,
                let url = URL(string: urlString)
            {
                return url
            }
            // pageHeaderViewModel path: content.pageHeaderViewModel.image.decoratedAvatarViewModel.avatar.avatarViewModel.image.sources
            let headerContent = header?["content"] as? [String: Any]
            let hvm = headerContent?["pageHeaderViewModel"] as? [String: Any]
            let imageDict = hvm?["image"] as? [String: Any]
            let decorated = imageDict?["decoratedAvatarViewModel"] as? [String: Any]
            let avatarHolder = decorated?["avatar"] as? [String: Any]
            let avatarVM = avatarHolder?["avatarViewModel"] as? [String: Any]
            let avatarImage = avatarVM?["image"] as? [String: Any]
            let sources = avatarImage?["sources"] as? [[String: Any]]
            if let last = sources?.last,
                let urlString = last["url"] as? String,
                let url = URL(string: urlString)
            {
                return url
            }
            // metadata fallback: json.metadata.channelMetadataRenderer.avatar.thumbnails
            let metadataDict2 = json["metadata"] as? [String: Any]
            let channelMeta = metadataDict2?["channelMetadataRenderer"] as? [String: Any]
            let metaAvatar = channelMeta?["avatar"] as? [String: Any]
            let metaThumbs = metaAvatar?["thumbnails"] as? [[String: Any]]
            if let last = metaThumbs?.last,
                let urlString = last["url"] as? String,
                let url = URL(string: urlString)
            {
                return url
            }
            return nil
        }()
        // Channel statistics (like YouTube): subscribers, video count, handle.
        // c4TabbedHeaderRenderer exposes subscriberCountText / videosCountText at the
        // header root; 2026 pageHeaderRenderer puts them in pageHeaderViewModel metadata
        // rows (row 0 "@handle", row 1 "4.57M subscribers", "445 videos"), so classify
        // each part by its text instead of relying on fixed positions.
        var subscribers = header.flatMap { $0["subscriberCountText"] as? [String: Any] }.flatMap { extractText($0) }
        var videoCount = header.flatMap { $0["videosCountText"] as? [String: Any] }.flatMap { extractText($0) }
        var handle: String? = nil
        let metadataContent =
            (pageHeaderVM?["metadata"] as? [String: Any])?["contentMetadataViewModel"]
            as? [String: Any]
        if let rows = metadataContent?["metadataRows"] as? [[String: Any]] {
            for row in rows {
                guard let parts = row["metadataParts"] as? [[String: Any]] else { continue }
                for part in parts {
                    guard let text = part["text"] as? [String: Any] else { continue }
                    let raw = (text["content"] as? String ?? extractText(text) ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !raw.isEmpty else { continue }
                    let lower = raw.lowercased()
                    if raw.hasPrefix("@") {
                        if handle == nil { handle = raw }
                    } else if lower.contains("subscriber") {
                        if subscribers == nil || subscribers?.isEmpty == true { subscribers = raw }
                    } else if lower.contains("video") {
                        if videoCount == nil || videoCount?.isEmpty == true { videoCount = raw }
                    }
                }
            }
        }

        // Prefer the canonical UC… channelId from channelMetadataRenderer.externalId over
        // the browseId parameter — when a @handle is passed as browseId the parameter is
        // the handle string, not the UC… ID. Using externalId ensures the stored Channel.id
        // is always the stable UC-format identifier regardless of the browse path used (#185).
        let resolvedChannelId: String = {
            if let meta = (json["metadata"] as? [String: Any])?["channelMetadataRenderer"] as? [String: Any],
                let extId = meta["externalId"] as? String, extId.hasPrefix("UC")
            {
                if extId != channelId {
                    tubeLog.notice(
                        "parseChannel: externalId=\(extId, privacy: .public) replaces browseId=\(channelId, privacy: .public)"
                    )
                }
                return extId
            }
            return channelId
        }()

        let isSubscribed = channelSubscriptionState(in: header ?? [:]) ?? false
        let bannerURL = extractChannelBannerURL(header: header, pageHeaderViewModel: pageHeaderVM)
        let channel = Channel(
            id: resolvedChannelId,
            title: title,
            description: description,
            thumbnailURL: thumbURL,
            subscriberCount: subscribers,
            videoCount: videoCount,
            handle: handle,
            isSubscribed: isSubscribed,
            bannerURL: bannerURL,
            links: aboutMetadata.links,
            joinedDateText: aboutMetadata.joinedDateText,
            channelViewCountText: aboutMetadata.viewCountText,
            country: aboutMetadata.country
        )
        let videoGroup = try parseVideoGroup(from: json, title: title)
        return (channel, videoGroup)
    }

    // MARK: - Channel banner & About extras

    /// Defensively extracts a banner image URL from either the legacy
    /// `c4TabbedHeaderRenderer.banner` shape or the 2026
    /// `pageHeaderViewModel.banner.bannerViewModel.image(.imageDark).sources` shape.
    private func extractChannelBannerURL(
        header: [String: Any]?,
        pageHeaderViewModel: [String: Any]?
    ) -> URL? {
        func normalizedURL(_ raw: Any?) -> URL? {
            guard let raw = raw as? String else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return URL(string: trimmed.hasPrefix("//") ? "https:\(trimmed)" : trimmed)
        }

        func urlFromImageDict(_ dict: [String: Any], depth: Int = 0) -> URL? {
            guard depth < 6 else { return nil }
            if let thumbs = dict["thumbnails"] as? [[String: Any]],
                let raw = thumbs.last?["url"], let url = normalizedURL(raw)
            {
                return url
            }
            if let sources = dict["sources"] as? [[String: Any]],
                let raw = sources.last?["url"], let url = normalizedURL(raw)
            {
                return url
            }
            for key in ["image", "imageDark", "thumbnail"] {
                if let nested = dict[key] as? [String: Any],
                    let url = urlFromImageDict(nested, depth: depth + 1)
                {
                    return url
                }
            }
            return nil
        }

        let bannerCandidates: [Any?] = [
            header?["banner"], header?["bannerImage"],
            pageHeaderViewModel?["banner"], pageHeaderViewModel?["bannerImage"],
        ]
        for candidate in bannerCandidates {
            guard let dict = candidate as? [String: Any] else { continue }
            if let url = urlFromImageDict(dict) { return url }
            if let viewModel = dict["bannerViewModel"] as? [String: Any],
                let url = urlFromImageDict(viewModel)
            {
                return url
            }
            if let viewModel = dict["imageBannerViewModel"] as? [String: Any],
                let url = urlFromImageDict(viewModel)
            {
                return url
            }
        }
        return nil
    }

    /// Defensively extracts optional About-tab metadata (links, joined date, total
    /// views, country, description) from any known renderer position in a channel
    /// response. Missing or malformed values are simply skipped.
    private func extractChannelAboutMetadata(from json: [String: Any]) -> ChannelAboutMetadata {
        var result = ChannelAboutMetadata()
        var seenLinkURLs = Set<String>()

        func cleaned(_ value: String?) -> String? {
            guard let value else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        func normalizedURL(_ raw: String?) -> URL? {
            guard let raw = cleaned(raw) else { return nil }
            return URL(string: raw.hasPrefix("//") ? "https:\(raw)" : raw)
        }

        func textValue(_ value: Any?, depth: Int = 0) -> String? {
            guard depth < 6, let value else { return nil }
            if let string = value as? String { return cleaned(string) }
            guard let dict = value as? [String: Any] else { return nil }
            if let content = dict["content"] as? String { return cleaned(content) }
            if let text = cleaned(extractText(dict)) { return text }
            for key in ["text", "dynamicTextViewModel", "title"] {
                if let nested = dict[key], let text = textValue(nested, depth: depth + 1) {
                    return text
                }
            }
            return nil
        }

        func urlFromLinkDict(_ obj: Any) -> URL? {
            var primary: URL?
            var fallback: URL?
            func walk(_ value: Any, depth: Int = 0) {
                guard depth < 20 else { return }
                if let dict = value as? [String: Any] {
                    if let endpoint = dict["urlEndpoint"] as? [String: Any] {
                        if primary == nil, let url = normalizedURL(endpoint["url"] as? String) {
                            primary = url
                        }
                        if fallback == nil, let url = normalizedURL(endpoint["baseUrl"] as? String) {
                            fallback = url
                        }
                    }
                    for (key, child) in dict where key != "urlEndpoint" {
                        walk(child, depth: depth + 1)
                    }
                } else if let array = value as? [Any] {
                    for item in array { walk(item, depth: depth + 1) }
                }
            }
            walk(obj)
            return primary ?? fallback
        }

        func addLink(from item: [String: Any]) {
            let viewModel = (item["channelExternalLinkViewModel"] as? [String: Any]) ?? item
            let title = textValue(viewModel["title"]) ?? ""
            let linkDict = viewModel["link"] as? [String: Any]
            var url = linkDict.flatMap { urlFromLinkDict($0) }
            if url == nil, let direct = normalizedURL(viewModel["url"] as? String) {
                url = direct
            }
            if url == nil, let linkContent = linkDict?["content"] as? String,
                linkContent.lowercased().hasPrefix("http")
            {
                url = normalizedURL(linkContent)
            }
            guard let url else { return }
            let key = url.absoluteString.lowercased()
            guard seenLinkURLs.insert(key).inserted else { return }
            let displayTitle = title.isEmpty ? (url.host ?? url.absoluteString) : title
            result.links.append(ChannelLink(title: displayTitle, url: url))
        }

        func parseAboutRenderer(_ renderer: [String: Any]) {
            if result.description == nil {
                result.description = textValue(renderer["description"])
            }
            if result.joinedDateText == nil {
                result.joinedDateText = textValue(renderer["joinedDateText"])
            }
            if result.viewCountText == nil {
                result.viewCountText = textValue(renderer["viewCountText"])
            }
            if result.country == nil {
                result.country = textValue(renderer["country"])
            }
            if let links = renderer["links"] as? [[String: Any]] {
                for item in links { addLink(from: item) }
            }
        }

        func walk(_ obj: Any, depth: Int = 0) {
            guard depth < 50 else { return }
            if let dict = obj as? [String: Any] {
                if let about = dict["aboutChannelViewModel"] as? [String: Any] {
                    parseAboutRenderer(about)
                }
                if let legacy = dict["channelAboutFullMetadataRenderer"] as? [String: Any] {
                    parseAboutRenderer(legacy)
                }
                if let external = dict["channelExternalLinkViewModel"] as? [String: Any] {
                    addLink(from: ["channelExternalLinkViewModel": external])
                }
                if let links = dict["links"] as? [[String: Any]] {
                    for item in links where item["channelExternalLinkViewModel"] != nil {
                        addLink(from: item)
                    }
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let array = obj as? [Any] {
                for item in array { walk(item, depth: depth + 1) }
            }
        }

        walk(json)
        return result
    }

    // MARK: – Guide channels parser (/guide endpoint)
    //
    // The TV guide sidebar returns guideEntryRenderer items inside
    // guideSubscriptionsSectionRenderer which carry:
    //   navigationEndpoint.browseEndpoint.browseId  → channel ID
    //   formattedTitle / title                       → channel name
    //   thumbnail.thumbnails                         → avatar URL
    func parseGuideChannels(from json: [String: Any]) -> [Channel] {
        var channels: [Channel] = []
        var seen = Set<String>()
        var firstEntryDumped = false

        func walk(_ obj: Any, depth: Int = 0) {
            guard depth < 50 else {
                tubeLog.warning("parseGuideChannels: walk depth limit (50) reached — skipping subtree")
                return
            }
            if let dict = obj as? [String: Any] {
                if let entry = dict["guideEntryRenderer"] as? [String: Any] {
                    let browseEndpoint =
                        (entry["navigationEndpoint"] as? [String: Any])?["browseEndpoint"] as? [String: Any]
                    let channelId = browseEndpoint?["browseId"] as? String

                    // Dump the first entry that has a browseId (channel entry) regardless of thumbnail
                    if !firstEntryDumped, let channelId, !channelId.isEmpty {
                        firstEntryDumped = true
                        let allKeys = entry.keys.sorted()
                        tubeLog.notice("guideEntryRenderer (channel) keys: \(allKeys, privacy: .public)")
                        if let data = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]),
                            let str = String(data: data, encoding: .utf8)
                        {
                            tubeLog.notice(
                                "guideEntryRenderer (channel) JSON: \(String(str.prefix(1500)), privacy: .public)")
                        }
                    }

                    guard let channelId, !channelId.isEmpty else { return }

                    let title =
                        (entry["formattedTitle"] as? [String: Any]).flatMap { extractText($0) }
                        ?? entry["title"] as? String
                        ?? ""

                    // Try several known thumbnail paths in the TV guide
                    let thumbURL: URL? = {
                        // Standard path
                        let thumbnailDict = entry["thumbnail"] as? [String: Any]
                        let standardThumbs = thumbnailDict?["thumbnails"] as? [[String: Any]]
                        if let last = standardThumbs?.last,
                            let urlString = last["url"] as? String,
                            let url = URL(string: urlString)
                        {
                            return url
                        }
                        // thumbnailDetails path
                        let detailsDict = entry["thumbnailDetails"] as? [String: Any]
                        let detailThumbs = detailsDict?["thumbnails"] as? [[String: Any]]
                        if let last = detailThumbs?.last,
                            let urlString = last["url"] as? String,
                            let url = URL(string: urlString)
                        {
                            return url
                        }
                        // Icon path
                        if let iconDict = entry["icon"] as? [String: Any],
                            let thumbs = iconDict["thumbnails"] as? [[String: Any]],
                            let urlStr = thumbs.last?["url"] as? String,
                            let url = URL(string: urlStr)
                        {
                            return url
                        }
                        return nil
                    }()

                    // Only add channel-looking browseIds (UC... or @handle) — skip Home/Trending/etc.
                    guard channelId.hasPrefix("UC") || channelId.hasPrefix("@") else { return }

                    let channel = Channel(id: channelId, title: title, thumbnailURL: thumbURL)
                    if seen.insert(channelId).inserted {
                        channels.append(channel)
                    }
                    return
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }

        walk(json)
        let withThumbs = channels.filter { $0.thumbnailURL != nil }.count
        // Sort alphabetically so the list is stable and predictable regardless of
        // the order YouTube's guide API returns entries. Matches LocalSubscriptionStore.
        channels.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        tubeLog.notice(
            "parseGuideChannels → \(channels.count, privacy: .public) channels, \(withThumbs, privacy: .public) with thumbnail"
        )
        return channels
    }

    // MARK: – Channel renderer parser (TV/WEB client subscriptions "Channels" tab)
    //
    // Handles channelRenderer, gridChannelRenderer, compactChannelRenderer, and
    // TVHTML5 tileRenderer with TILE_CONTENT_TYPE_CHANNEL.

    /// Parses one WEB channel renderer (`channelRenderer`, `gridChannelRenderer`, or
    /// `compactChannelRenderer`) into a `Channel`.
    /// Shared by the subscriptions channel parser and Search 2.0 result parsing.
    func parseChannelRenderer(_ renderer: [String: Any]) -> Channel? {
        // channelId: direct "channelId" key, or from navigationEndpoint.browseEndpoint.browseId
        let channelId: String? =
            renderer["channelId"] as? String
            ?? (renderer["navigationEndpoint"] as? [String: Any])
            .flatMap { ($0["browseEndpoint"] as? [String: Any])?["browseId"] as? String }
        guard let channelId, !channelId.isEmpty else { return nil }

        let title =
            (renderer["title"] as? [String: Any]).flatMap { extractText($0) }
            ?? renderer["title"] as? String
            ?? ""

        // Avatars: channelRenderer uses "thumbnail"; gridChannelRenderer may use
        // "thumbnail" or "channelThumbnailSupportedRenderers.channelThumbnailRenderer.thumbnail"
        let primaryThumb = (renderer["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        let ctsr =
            (renderer["channelThumbnailSupportedRenderers"] as? [String: Any])?["channelThumbnailRenderer"]
            as? [String: Any]
        let secondaryThumb = (ctsr?["thumbnail"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        let thumbSources: [[String: Any]]? = primaryThumb ?? secondaryThumb
        let thumbURL = thumbSources?.last.flatMap { $0["url"] as? String }.flatMap { URL(string: $0) }

        // 2026 search channelRenderer swapped the labels: subscriberCountText holds the
        // "@handle" and videoCountText holds "4.57M subscribers"; older responses put
        // the subscriber count in subscriberCountText and "445 videos" in videoCountText.
        // Classify by content so both shapes populate the right fields.
        var handle: String?
        var subscriberCount: String?
        var videoCount: String?
        for rawText in [
            (renderer["subscriberCountText"] as? [String: Any]).flatMap { extractText($0) },
            (renderer["videoCountText"] as? [String: Any]).flatMap { extractText($0) },
        ] {
            guard let raw = rawText?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
                continue
            }
            let lower = raw.lowercased()
            if raw.hasPrefix("@") {
                handle = raw
            } else if lower.contains("subscriber") {
                subscriberCount = raw
            } else if lower.contains("video") {
                videoCount = raw
            } else if subscriberCount == nil {
                subscriberCount = raw
            }
        }
        let description = (renderer["descriptionSnippet"] as? [String: Any]).flatMap { extractText($0) }

        return Channel(
            id: channelId,
            title: title,
            description: description,
            thumbnailURL: thumbURL,
            subscriberCount: subscriberCount,
            videoCount: videoCount,
            handle: handle,
            isSubscribed: channelSubscriptionState(in: renderer) ?? false
        )
    }

    private func parseChannelRenderers(from json: [String: Any]) -> [Channel] {
        var channels: [Channel] = []
        var seen = Set<String>()
        // Collect all distinct renderer key names encountered for diagnostics
        var encounteredRendererKeys = Set<String>()

        func extractChannelFromTile(_ tile: [String: Any]) -> Channel? {
            guard (tile["contentType"] as? String) == "TILE_CONTENT_TYPE_CHANNEL" else { return nil }
            let onSelectCommand = tile["onSelectCommand"] as? [String: Any]
            let channelId: String? =
                (onSelectCommand?["browseEndpoint"] as? [String: Any])?["browseId"] as? String
                ?? (onSelectCommand?["innertubeCommand"] as? [String: Any])
                .flatMap { ($0["browseEndpoint"] as? [String: Any])?["browseId"] as? String }
            guard let channelId, !channelId.isEmpty else { return nil }
            let tileMetadata = (tile["metadata"] as? [String: Any])?["tileMetadataRenderer"] as? [String: Any]
            let title = (tileMetadata?["title"] as? [String: Any]).flatMap { extractText($0) } ?? ""
            let tileHeader = (tile["header"] as? [String: Any])?["tileHeaderRenderer"] as? [String: Any]
            let tileThumbnail = tileHeader?["thumbnail"] as? [String: Any]
            let tileThumbs = tileThumbnail?["thumbnails"] as? [[String: Any]]
            let thumbURL: URL? = {
                guard let last = tileThumbs?.last, let urlString = last["url"] as? String else { return nil }
                return URL(string: urlString)
            }()
            return Channel(id: channelId, title: title, thumbnailURL: thumbURL)
        }

        var avatarLockupDumped = false
        var notificationDumped = false

        func walk(_ obj: Any, depth: Int = 0) {
            guard depth < 50 else {
                tubeLog.warning("parseChannelRenderers: walk depth limit (50) reached — skipping subtree")
                return
            }
            if let dict = obj as? [String: Any] {
                // Track all "xxxRenderer" keys at this level for diagnostics
                for k in dict.keys where k.hasSuffix("Renderer") || k.hasSuffix("ViewModel") {
                    encounteredRendererKeys.insert(k)
                }
                // Dump the first avatarLockupRenderer that actually has a navigationEndpoint (i.e. is a channel, not a sort header)
                if !avatarLockupDumped, let lockup = dict["avatarLockupRenderer"] as? [String: Any],
                    lockup["navigationEndpoint"] != nil
                {
                    avatarLockupDumped = true
                    if let data = try? JSONSerialization.data(withJSONObject: lockup, options: [.sortedKeys]),
                        let str = String(data: data, encoding: .utf8)
                    {
                        tubeLog.notice(
                            "avatarLockupRenderer (with nav) JSON: \(String(str.prefix(2000)), privacy: .public)")
                    }
                }
                // Dump the first notificationMultiActionRenderer (these appear per-channel)
                if !notificationDumped, let notif = dict["notificationMultiActionRenderer"] as? [String: Any] {
                    notificationDumped = true
                    if let data = try? JSONSerialization.data(withJSONObject: notif, options: [.sortedKeys]),
                        let str = String(data: data, encoding: .utf8)
                    {
                        tubeLog.notice(
                            "notificationMultiActionRenderer JSON: \(String(str.prefix(2000)), privacy: .public)")
                    }
                }
                // TVHTML5 channel tile
                if let tile = dict["tileRenderer"] as? [String: Any],
                    let channel = extractChannelFromTile(tile)
                {
                    if seen.insert(channel.id).inserted { channels.append(channel) }
                    return
                }
                // WEB channelRenderer / gridChannelRenderer / compactChannelRenderer
                let rendererKeys = ["channelRenderer", "gridChannelRenderer", "compactChannelRenderer"]
                if let key = rendererKeys.first(where: { dict[$0] is [String: Any] }),
                    let renderer = dict[key] as? [String: Any],
                    let channel = parseChannelRenderer(renderer)
                {
                    if seen.insert(channel.id).inserted { channels.append(channel) }
                    return
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }

        walk(json)
        let withThumbs = channels.filter { $0.thumbnailURL != nil }.count
        let rendererSample = Array(encounteredRendererKeys.sorted().prefix(12))
        tubeLog.notice(
            "parseChannelRenderers → \(channels.count, privacy: .public) channels, \(withThumbs, privacy: .public) with thumbnail | renderer keys seen: \(rendererSample, privacy: .public)"
        )
        return channels
    }

    // MARK: – Subscribed channels parser (TVHTML5 fallback)
    //
    // Extracts unique Channel objects from a TVHTML5 FEsubscriptions response.
    // Each video tileRenderer carries the channelId and channel name in its metadata;
    // thumbnail URLs and subscriber counts are not present and remain nil.
    func parseSubscribedChannels(from json: [String: Any]) -> [Channel] {
        var channels: [Channel] = []
        var seen = Set<String>()

        func channelFromTile(_ tile: [String: Any]) -> Channel? {
            guard (tile["contentType"] as? String) == "TILE_CONTENT_TYPE_VIDEO" else { return nil }
            let onSelectCommand = tile["onSelectCommand"] as? [String: Any]
            let navigationEndpoint = tile["navigationEndpoint"] as? [String: Any]
            let watchEndpoint: [String: Any]? = {
                if let ep = onSelectCommand?["watchEndpoint"] as? [String: Any] { return ep }
                if let inner = onSelectCommand?["innertubeCommand"] as? [String: Any],
                    let ep = inner["watchEndpoint"] as? [String: Any]
                {
                    return ep
                }
                if let ep = navigationEndpoint?["watchEndpoint"] as? [String: Any] { return ep }
                return nil
            }()
            let channelId: String? =
                watchEndpoint?["channelId"] as? String
                ?? (onSelectCommand?["browseEndpoint"] as? [String: Any])?["browseId"] as? String
                ?? {
                    guard
                        let showMenu = (tile["onLongPressCommand"] as? [String: Any])?["showMenuCommand"]
                            as? [String: Any],
                        let subtitleText = (showMenu["subtitle"] as? [String: Any])?["simpleText"] as? String,
                        let atIndex = subtitleText.firstIndex(of: "@")
                    else { return nil }
                    return subtitleText[atIndex...]
                        .components(separatedBy: .whitespacesAndNewlines)
                        .first
                        .map { String($0) }
                }()
            guard let channelId, !channelId.isEmpty else { return nil }

            let tileMetadata = (tile["metadata"] as? [String: Any])?["tileMetadataRenderer"] as? [String: Any]
            let channelTitle: String = {
                guard let lines = tileMetadata?["lines"] as? [[String: Any]],
                    let firstLine = lines.first,
                    let lineRenderer = firstLine["lineRenderer"] as? [String: Any],
                    let items = lineRenderer["items"] as? [[String: Any]],
                    let firstItem = items.first,
                    let lineItemRenderer = firstItem["lineItemRenderer"] as? [String: Any],
                    let text = lineItemRenderer["text"] as? [String: Any]
                else { return "" }
                // For collab videos the author line contains multiple runs (e.g.
                // "Inequality Media and Robert Reich"). Pick only the run whose
                // browseId matches channelId so the subscribed channel name is
                // shown instead of the joined collab string (#118).
                return extractText(text, matchingChannelId: channelId) ?? ""
            }()
            return Channel(id: channelId, title: channelTitle)
        }

        var tileDumped = false
        func walk(_ obj: Any, depth: Int = 0) {
            guard depth < 50 else {
                tubeLog.warning("parseSubscribedChannels: walk depth limit (50) reached — skipping subtree")
                return
            }
            if let dict = obj as? [String: Any] {
                if let tile = dict["tileRenderer"] as? [String: Any] {
                    // Dump the first tile to reveal its full structure
                    if !tileDumped {
                        tileDumped = true
                        if let data = try? JSONSerialization.data(withJSONObject: tile, options: [.sortedKeys]),
                            let str = String(data: data, encoding: .utf8)
                        {
                            tubeLog.notice(
                                "parseSubscribedChannels first tileRenderer JSON: \(String(str.prefix(2000)), privacy: .public)"
                            )
                        }
                    }
                    if let channel = channelFromTile(tile) {
                        if seen.insert(channel.id).inserted {
                            channels.append(channel)
                        }
                    }
                    return
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }

        walk(json)
        // Sort alphabetically so the channel list is stable. Matches LocalSubscriptionStore.
        channels.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        tubeLog.notice("parseSubscribedChannels → \(channels.count, privacy: .public) unique channels")
        return channels
    }

    // MARK: – Channel tabs (Shorts/Live/Playlists helpers)

    /// Selected tab's content dictionary from a WEB channel browse response.
    private func selectedChannelTabContent(from json: [String: Any]) -> [String: Any]? {
        let contents = json["contents"] as? [String: Any]
        let twoColumn = contents?["twoColumnBrowseResultsRenderer"] as? [String: Any]
        let tabs = twoColumn?["tabs"] as? [[String: Any]] ?? []
        for tab in tabs {
            guard let renderer = tab["tabRenderer"] as? [String: Any],
                (renderer["selected"] as? Bool) == true
            else { continue }
            return renderer["content"] as? [String: Any]
        }
        return nil
    }

    /// Next-page token for the SELECTED tab only. Header/description engagement
    /// panels also carry continuation tokens ("and N more links"); those must never
    /// be mistaken for the next page of videos/playlists.
    private func channelTabNextPageToken(from json: [String: Any]) -> String? {
        guard let content = selectedChannelTabContent(from: json) else { return nil }
        func token(from continuationItem: [String: Any]) -> String? {
            guard let endpoint = continuationItem["continuationEndpoint"] as? [String: Any],
                let command = endpoint["continuationCommand"] as? [String: Any],
                let token = command["token"] as? String,
                !token.isEmpty
            else { return nil }
            return token
        }
        if let richGrid = content["richGridRenderer"] as? [String: Any] {
            let items = richGrid["contents"] as? [[String: Any]] ?? []
            if let last = items.last,
                let cont = last["continuationItemRenderer"] as? [String: Any],
                let t = token(from: cont)
            {
                return t
            }
        }
        if let grid = content["gridRenderer"] as? [String: Any] {
            if let continuations = grid["continuations"] as? [[String: Any]],
                let t = continuations.first
                    .flatMap({ $0["nextContinuationData"] as? [String: Any] })
                    .flatMap({ $0["continuation"] as? String }),
                !t.isEmpty
            {
                return t
            }
            let items = grid["items"] as? [[String: Any]] ?? []
            if let last = items.last,
                let cont = last["continuationItemRenderer"] as? [String: Any],
                let t = token(from: cont)
            {
                return t
            }
        }
        return nil
    }

    /// Parses one `lockupViewModel` playlist renderer into a `PlaylistInfo`.
    /// Shared by the channel Playlists tab and Search 2.0 result parsing.
    func parsePlaylistLockup(_ lockup: [String: Any]) -> PlaylistInfo? {
        guard (lockup["contentType"] as? String) == "LOCKUP_CONTENT_TYPE_PLAYLIST" else { return nil }
        var playlistId = lockup["contentId"] as? String
        if playlistId == nil,
            let context = lockup["rendererContext"] as? [String: Any],
            let commandContext = context["commandContext"] as? [String: Any],
            let onTap = commandContext["onTap"] as? [String: Any],
            let command = onTap["innertubeCommand"] as? [String: Any],
            let browse = command["browseEndpoint"] as? [String: Any]
        {
            playlistId = browse["browseId"] as? String
        }
        guard var id = playlistId, !id.isEmpty else { return nil }
        if id.hasPrefix("VL"), id.count > 2 { id.removeFirst(2) }
        let meta = (lockup["metadata"] as? [String: Any])?["lockupMetadataViewModel"] as? [String: Any]
        let title: String = {
            guard let titleDict = meta?["title"] as? [String: Any] else { return "" }
            return titleDict["content"] as? String ?? extractText(titleDict) ?? ""
        }()
        let imageDict = lockup["contentImage"] as? [String: Any]
        let collection = imageDict?["collectionThumbnailViewModel"] as? [String: Any]
        let primary = collection?["primaryThumbnail"] as? [String: Any]
        let thumbVM =
            (primary?["thumbnailViewModel"] as? [String: Any])
            ?? (imageDict?["thumbnailViewModel"] as? [String: Any])
        let sources = (thumbVM?["image"] as? [String: Any])?["sources"] as? [[String: Any]]
        let thumbs = (thumbVM?["image"] as? [String: Any])?["thumbnails"] as? [[String: Any]]
        let rawThumb = (sources?.last?["url"] as? String) ?? (thumbs?.last?["url"] as? String)
        let thumbURL = rawThumb.flatMap { URL(string: $0) }
        var videoCount: Int?
        if let overlays = thumbVM?["overlays"] as? [[String: Any]] {
            outer: for overlay in overlays {
                let badgeVM = overlay["thumbnailOverlayBadgeViewModel"] as? [String: Any]
                let badges = badgeVM?["thumbnailBadges"] as? [[String: Any]] ?? []
                for badge in badges {
                    guard let text = (badge["thumbnailBadgeViewModel"] as? [String: Any])?["text"] as? String,
                        let count = extractNumber(text)
                    else { continue }
                    videoCount = count
                    break outer
                }
            }
        }
        return PlaylistInfo(id: id, title: title, videoCount: videoCount, thumbnailURL: thumbURL)
    }

    private func parseChannelPlaylists(from json: [String: Any]) -> [PlaylistInfo] {
        var playlists: [PlaylistInfo] = []
        var seen = Set<String>()

        func add(_ info: PlaylistInfo) {
            if seen.insert(info.id).inserted { playlists.append(info) }
        }

        func walk(_ obj: Any, depth: Int) {
            guard depth < 30 else { return }
            if let dict = obj as? [String: Any] {
                if let lockup = dict["lockupViewModel"] as? [String: Any] {
                    if let playlist = parsePlaylistLockup(lockup) { add(playlist) }
                    return
                }
                if let renderer = dict["gridPlaylistRenderer"] as? [String: Any] {
                    if let playlist = parsePlaylistRenderer(renderer) { add(playlist) }
                    return
                }
                if let renderer = dict["playlistRenderer"] as? [String: Any] {
                    if let playlist = parsePlaylistRenderer(renderer) { add(playlist) }
                    return
                }
                if let renderer = dict["compactPlaylistRenderer"] as? [String: Any] {
                    if let playlist = parsePlaylistRenderer(renderer) { add(playlist) }
                    return
                }
                for value in dict.values { walk(value, depth: depth + 1) }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item, depth: depth + 1) }
            }
        }

        if let tabContent = selectedChannelTabContent(from: json) {
            walk(tabContent, depth: 0)
        }
        return playlists
    }
}

// MARK: – Channel subscription state

/// Best-effort current subscription state from a channel header or channelRenderer.
/// Handles the 2026 `subscriptionButton.subscribed` field (verified live in WEB search
/// channelRenderer JSON), the older `subscribeButtonRenderer.subscribed`, the
/// `subscribeButtonViewModel.subscribeButtonContent.subscribeState.subscribed` shape,
/// and finally the visible button title ("Subscribed" / "Subscribe").
/// Returns nil when the response carries no subscription signal at all.
func channelSubscriptionState(in json: [String: Any]) -> Bool? {
    var result: Bool? = nil

    func text(of value: Any?) -> String? {
        guard let dict = value as? [String: Any] else { return nil }
        if let simple = dict["simpleText"] as? String { return simple }
        if let runs = dict["runs"] as? [[String: Any]] {
            return runs.compactMap { $0["text"] as? String }.joined()
        }
        return nil
    }

    func walk(_ obj: Any, depth: Int) {
        guard result == nil, depth < 40 else { return }
        if let dict = obj as? [String: Any] {
            if let subscriptionButton = dict["subscriptionButton"] as? [String: Any],
                let subscribed = subscriptionButton["subscribed"] as? Bool
            {
                result = subscribed
                return
            }
            if let renderer = dict["subscribeButtonRenderer"] as? [String: Any],
                let subscribed = renderer["subscribed"] as? Bool
            {
                result = subscribed
                return
            }
            if let viewModel = dict["subscribeButtonViewModel"] as? [String: Any] {
                if let content = viewModel["subscribeButtonContent"] as? [String: Any],
                    let state = content["subscribeState"] as? [String: Any],
                    let subscribed = state["subscribed"] as? Bool
                {
                    result = subscribed
                    return
                }
                if let buttonText = text(of: viewModel["buttonText"]),
                    buttonText.lowercased().contains("subscribed")
                {
                    result = true
                    return
                }
            }
            if let button = dict["buttonViewModel"] as? [String: Any],
                let title = button["title"] as? String
            {
                let lower = title.lowercased()
                if lower.contains("subscribed") {
                    result = true
                    return
                }
                if lower == "subscribe" {
                    result = false
                    return
                }
            }
            if let button = dict["buttonRenderer"] as? [String: Any],
                let label = text(of: button["text"])
            {
                let lower = label.lowercased()
                if lower.contains("subscribed") {
                    result = true
                    return
                }
                if lower == "subscribe" {
                    result = false
                    return
                }
            }
            for value in dict.values { walk(value, depth: depth + 1) }
        } else if let arr = obj as? [Any] {
            for item in arr { walk(item, depth: depth + 1) }
        }
    }

    walk(json, depth: 0)
    return result
}
