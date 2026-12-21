import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Playlist endpoints

/// Who can see a playlist. Raw values are YouTube's own vocabulary, sent
/// verbatim as `playlistPrivacy` in `ACTION_SET_PLAYLIST_PRIVACY`
/// (`browse/edit_playlist`).
public enum PlaylistPrivacy: String, CaseIterable, Identifiable, Sendable {
    case publicAccess = "PUBLIC"
    case unlisted = "UNLISTED"
    case privateAccess = "PRIVATE"

    public var id: String { rawValue }

    /// English label for UI. The string catalog is frozen this wave, so
    /// views render it verbatim instead of as a localizable key.
    public var title: String {
        switch self {
        case .publicAccess: return "Public"
        case .unlisted: return "Unlisted"
        case .privateAccess: return "Private"
        }
    }
}

extension InnerTubeAPI {

    // MARK: - Testing hook

    /// Internal accessor so unit tests can exercise the playlist parser without a live network.
    func parsePlaylistsForTesting(_ json: [String: Any]) throws -> [PlaylistInfo] {
        try parsePlaylists(from: json)
    }

    /// Internal accessor so unit tests can exercise the playlist header parser without a live network.
    func parsePlaylistDetailsForTesting(_ json: [String: Any]) -> PlaylistDetails? {
        parsePlaylistDetails(from: json)
    }

    /// Internal accessor so unit tests can exercise the privacy parser without a live network.
    func parsePlaylistPrivacyForTesting(_ json: [String: Any]) -> PlaylistPrivacy? {
        parsePlaylistPrivacy(from: json)
    }

    // MARK: - Public endpoints

    public func fetchUserPlaylists() async throws -> [PlaylistInfo] {
        var body = makeBody(client: tvClientContext)
        body["browseId"] = "FElibrary"
        let data = try await postTV(endpoint: "browse", body: body)
        // Log the second-level structure so it's easy to diagnose mismatches
        // if the live response shape differs from the mock.
        let contentsKeys = (data["contents"] as? [String: Any])?.keys.map { $0 } ?? []
        tubeLog.notice("fetchUserPlaylists FElibrary contents keys: \(contentsKeys, privacy: .public)")
        var playlists = try parsePlaylists(from: data)
        // Watch Later (id "WL") is a special system playlist. On the TVHTML5 FElibrary
        // response it appears as a specialCollectionRenderer / video-item shelf rather
        // than a gridPlaylistRenderer, so parsePlaylists never picks it up. Prepend it
        // explicitly — it is always available for authenticated users and always uses
        // the fixed browse ID VLWL (handled correctly by fetchPlaylistVideos).
        if !playlists.contains(where: { $0.id == "WL" }) {
            playlists.insert(PlaylistInfo(id: "WL", title: "Watch Later"), at: 0)
        }
        // Liked videos (id "LL") is the other special system playlist. It likewise may
        // be omitted from the grid renderers; surface it so Library can show a dedicated
        // Liked section (read-only: reorder/delete are disabled for system playlists).
        if !playlists.contains(where: { $0.id == "LL" }) {
            let insertIndex = (playlists.firstIndex(where: { $0.id == "WL" }).map { $0 + 1 }) ?? 0
            playlists.insert(
                PlaylistInfo(id: "LL", title: "Liked videos"),
                at: min(insertIndex, playlists.count))
        }
        return playlists
    }

    public func fetchPlaylistVideos(playlistId: String, continuationToken: String? = nil) async throws -> VideoGroup {
        let isAuth = authToken != nil
        var body = makeBody(
            client: isAuth ? tvClientContext : webClientContext,
            continuationToken: continuationToken)
        if continuationToken == nil {
            body["browseId"] = "VL\(playlistId)"
        }
        let data =
            isAuth
            ? try await postTV(endpoint: "browse", body: body)
            : try await post(endpoint: "browse", body: body)
        var group = try parseVideoGroup(from: data, title: nil)
        group.playlistDetails = parsePlaylistDetails(from: data)
        return group
    }

    // MARK: - Playlist header metadata parser

    /// Defensively extracts optional playlist header metadata (title/description/
    /// video count/cover/owner/views) from both the legacy `playlistHeaderRenderer`
    /// shape and the 2026 `pageHeaderRenderer` + `pageHeaderViewModel` shape.
    /// Returns nil when the response carries no recognizable playlist header.
    func parsePlaylistDetails(from json: [String: Any]) -> PlaylistDetails? {
        func cleaned(_ value: String?) -> String? {
            guard let value else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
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

        func normalizedURL(_ raw: Any?) -> URL? {
            guard let raw = raw as? String else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return URL(string: trimmed.hasPrefix("//") ? "https:\(trimmed)" : trimmed)
        }

        func firstImageURL(in dict: [String: Any], keys: [String], depth: Int = 0) -> URL? {
            guard depth < 8 else { return nil }
            if let thumbs = dict["thumbnails"] as? [[String: Any]],
                let url = normalizedURL(thumbs.last?["url"])
            {
                return url
            }
            if let sources = dict["sources"] as? [[String: Any]],
                let url = normalizedURL(sources.last?["url"])
            {
                return url
            }
            for key in keys {
                if let nested = dict[key] as? [String: Any],
                    let url = firstImageURL(in: nested, keys: keys, depth: depth + 1)
                {
                    return url
                }
            }
            return nil
        }

        func countValue(_ value: Any?) -> Int? {
            if let int = value as? Int { return int }
            if let text = textValue(value) { return extractNumber(text) }
            if let array = value as? [[String: Any]] {
                for item in array {
                    if let count = countValue(item) { return count }
                }
            }
            return nil
        }

        func parseLegacyHeader(_ renderer: [String: Any], into details: inout PlaylistDetails) {
            if details.title == nil { details.title = textValue(renderer["title"]) }
            if details.description == nil {
                details.description = textValue(renderer["descriptionText"]) ?? textValue(renderer["description"])
            }
            if details.videoCount == nil {
                details.videoCount =
                    countValue(renderer["numVideosText"])
                    ?? countValue(renderer["videoCountText"])
                    ?? (renderer["videoCount"] as? Int)
            }
            if details.thumbnailURL == nil {
                let keys = ["thumbnail", "heroImage", "backgroundImage", "contentImage", "banner", "image"]
                details.thumbnailURL = firstImageURL(in: renderer, keys: keys)
            }
            if details.ownerName == nil { details.ownerName = textValue(renderer["ownerText"]) }
            if details.viewCountText == nil { details.viewCountText = textValue(renderer["viewCountText"]) }
            if details.videoCount == nil, let stats = renderer["stats"] as? [[String: Any]] {
                for stat in stats {
                    if let text = textValue(stat), text.lowercased().contains("video"),
                        let count = extractNumber(text)
                    {
                        details.videoCount = count
                        break
                    }
                }
            }
        }

        func parsePageHeaderViewModel(_ viewModel: [String: Any], into details: inout PlaylistDetails) {
            if details.title == nil { details.title = textValue(viewModel["title"]) }
            if details.description == nil {
                details.description =
                    ((viewModel["description"] as? [String: Any])?["descriptionPreviewViewModel"]
                    as? [String: Any])?["description"]
                    .flatMap { textValue($0) }
            }
            let metadataContent =
                (viewModel["metadata"] as? [String: Any])?["contentMetadataViewModel"] as? [String: Any]
            if let rows = metadataContent?["metadataRows"] as? [[String: Any]] {
                for row in rows {
                    guard let parts = row["metadataParts"] as? [[String: Any]] else { continue }
                    for part in parts {
                        guard let raw = textValue(part["text"]) else { continue }
                        let lower = raw.lowercased()
                        if details.videoCount == nil, lower.contains("video"), let count = extractNumber(raw) {
                            details.videoCount = count
                        } else if details.viewCountText == nil, lower.contains("view"),
                            raw.rangeOfCharacter(from: .decimalDigits) != nil
                        {
                            details.viewCountText = raw
                        } else if details.ownerName == nil, lower.contains("playlist") {
                            details.ownerName = raw
                        }
                    }
                }
            }
            if details.thumbnailURL == nil {
                let keys = ["heroImage", "backgroundImage", "banner", "thumbnail", "contentImage", "image"]
                details.thumbnailURL = firstImageURL(in: viewModel, keys: keys)
            }
        }

        var details = PlaylistDetails()
        func walk(_ obj: Any, depth: Int = 0) {
            guard depth < 12 else { return }
            if let dict = obj as? [String: Any] {
                if let renderer = dict["playlistHeaderRenderer"] as? [String: Any] {
                    parseLegacyHeader(renderer, into: &details)
                }
                if let renderer = dict["playlistHeaderViewModel"] as? [String: Any] {
                    parseLegacyHeader(renderer, into: &details)
                }
                if let renderer = dict["playlistMetadataRenderer"] as? [String: Any] {
                    if details.title == nil { details.title = textValue(renderer["title"]) }
                    if details.description == nil { details.description = textValue(renderer["description"]) }
                }
                if let pageHeader = dict["pageHeaderRenderer"] as? [String: Any],
                    let content = pageHeader["content"] as? [String: Any],
                    let viewModel = content["pageHeaderViewModel"] as? [String: Any]
                {
                    parsePageHeaderViewModel(viewModel, into: &details)
                }
                for (key, value) in dict where key == "header" || key == "metadata" {
                    walk(value, depth: depth + 1)
                }
            }
        }

        walk(json)
        let hasAnyValue =
            details.title != nil || details.description != nil || details.videoCount != nil
            || details.thumbnailURL != nil || details.ownerName != nil || details.viewCountText != nil
        return hasAnyValue ? details : nil
    }

    // MARK: Playlist editing
    //
    // Verified send shapes (public source evidence, swept again 2026-12-21):
    // - Description: YouTube.js `PlaylistManager.setDescription` sends
    //   `browse/edit_playlist` with `ACTION_SET_PLAYLIST_DESCRIPTION` +
    //   `playlistDescription` (see `setPlaylistDescription` below).
    // - Privacy: `browse/edit_playlist` with `ACTION_SET_PLAYLIST_PRIVACY` +
    //   `playlistPrivacy` ∈ PUBLIC/UNLISTED/PRIVATE. Independent sources:
    //   ytmusicapi `PlaylistsMixin.edit_playlist` (ytmusicapi/mixins/
    //   playlists.py), limusic `playlist_edit_details` (crates/innertube/src/
    //   endpoints.rs) and youtui `EditPlaylistQuery` (ytmapi-rs/src/query/
    //   playlist/edit.rs). The current value is the edit header's `privacy`
    //   field (`musicPlaylistEditHeaderRenderer.privacy`, also
    //   `playlistHeaderRenderer.privacy`; YouTube.js `MusicPlaylistEditHeader`
    //   and `PlaylistHeader`, ytmusicapi `get_playlist`). Implemented as
    //   `setPlaylistPrivacy`/`fetchPlaylistPrivacy` below. This supersedes the
    //   V3 "no static action" finding: V3 checked YouTube.js' PlaylistManager,
    //   whose five-action vocabulary omits privacy; the YT-Music client
    //   libraries carry the action.
    // - Cover/thumbnail: still blocked, upload-based. limusic
    //   `playlist_set_cover` (crates/innertube/src/endpoints.rs) shows a
    //   resumable image upload followed by `ACTION_SET_CUSTOM_THUMBNAIL`
    //   (`addedCustomThumbnail.playlistScottyEncryptedBlobId`); no non-upload
    //   set-cover endpoint exists. Unblock = image-upload transport + the
    //   exact `imageKey` from a real capture.

    /// Creates a private playlist, optionally seeded with videos, and returns its id.
    /// Requires authentication. Request shape mirrors YouTube.js CreatePlaylistServiceEndpoint:
    /// `playlist/create` with `title`, `privacyStatus`, `videoIds` (and optional `description`).
    public func createPlaylist(title: String, videoIds: [String]) async throws -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var body = makeBody(client: tvClientContext)
        body["title"] = trimmed
        body["privacyStatus"] = "PRIVATE"
        body["videoIds"] = videoIds
        let data = try await postTV(endpoint: "playlist/create", body: body)
        let playlistId = data["playlistId"] as? String
        tubeLog.notice(
            "createPlaylist title='\(trimmed, privacy: .public)' → id=\(playlistId ?? "nil", privacy: .public)"
        )
        return playlistId
    }

    /// Deletes a user playlist (requires authentication).
    /// Mirrors YouTube.js DeletePlaylistEndpoint → `playlist/delete` with `playlistId`.
    public func deletePlaylist(playlistId: String) async throws {
        guard playlistId != "WL", playlistId != "LL" else { return }
        var body = makeBody(client: tvClientContext)
        body["playlistId"] = playlistId
        _ = try await postTV(endpoint: "playlist/delete", body: body)
        tubeLog.notice("deletePlaylist playlistId=\(playlistId, privacy: .public)")
    }

    /// Renames a user playlist (requires authentication).
    /// Uses `browse/edit_playlist` with `ACTION_SET_PLAYLIST_NAME` + `playlistName`
    /// (same action shape as YouTube.js PlaylistManager.setName).
    public func renamePlaylist(playlistId: String, name: String) async throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var body = makeBody(client: tvClientContext)
        body["playlistId"] = playlistId
        body["actions"] = [
            [
                "action": "ACTION_SET_PLAYLIST_NAME",
                "playlistName": trimmed,
            ]
        ]
        _ = try await postTV(endpoint: "browse/edit_playlist", body: body)
        tubeLog.notice("renamePlaylist playlistId=\(playlistId, privacy: .public)")
    }

    /// Sets (or clears, with an empty string) the description of a user playlist
    /// (requires authentication).
    /// Uses `browse/edit_playlist` with `ACTION_SET_PLAYLIST_DESCRIPTION` +
    /// `playlistDescription` (same action shape as YouTube.js
    /// PlaylistManager.setDescription).
    public func setPlaylistDescription(playlistId: String, description: String) async throws {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        var body = makeBody(client: tvClientContext)
        body["playlistId"] = playlistId
        body["actions"] = [
            [
                "action": "ACTION_SET_PLAYLIST_DESCRIPTION",
                "playlistDescription": trimmed,
            ]
        ]
        _ = try await postTV(endpoint: "browse/edit_playlist", body: body)
        tubeLog.notice("setPlaylistDescription playlistId=\(playlistId, privacy: .public)")
    }

    /// Sets a user playlist's visibility (requires authentication).
    /// Uses `browse/edit_playlist` with `ACTION_SET_PLAYLIST_PRIVACY` +
    /// `playlistPrivacy` (ytmusicapi `PlaylistsMixin.edit_playlist`, limusic
    /// `playlist_edit_details`, youtui `EditPlaylistQuery`). Same
    /// client/context/headers as rename/description.
    public func setPlaylistPrivacy(playlistId: String, privacy: PlaylistPrivacy) async throws {
        var body = makeBody(client: tvClientContext)
        body["playlistId"] = playlistId
        body["actions"] = [
            [
                "action": "ACTION_SET_PLAYLIST_PRIVACY",
                "playlistPrivacy": privacy.rawValue,
            ]
        ]
        _ = try await postTV(endpoint: "browse/edit_playlist", body: body)
        tubeLog.notice(
            "setPlaylistPrivacy playlistId=\(playlistId, privacy: .public) privacy=\(privacy.rawValue, privacy: .public)"
        )
    }

    /// Reads a playlist's current visibility from its edit header
    /// (`musicPlaylistEditHeaderRenderer.privacy` or
    /// `playlistHeaderRenderer.privacy`; see `parsePlaylistPrivacy`).
    /// Returns nil when the header carries no known privacy value.
    public func fetchPlaylistPrivacy(playlistId: String) async throws -> PlaylistPrivacy? {
        var body = makeBody(client: tvClientContext)
        body["browseId"] = playlistId.hasPrefix("VL") ? playlistId : "VL\(playlistId)"
        let data = try await postTV(endpoint: "browse", body: body)
        let privacy = parsePlaylistPrivacy(from: data)
        tubeLog.notice(
            "fetchPlaylistPrivacy playlistId=\(playlistId, privacy: .public) → \(privacy?.rawValue ?? "nil", privacy: .public)"
        )
        return privacy
    }

    /// Moves a playlist entry directly after another entry (requires authentication).
    /// Uses `browse/edit_playlist` with `ACTION_MOVE_VIDEO_AFTER`:
    /// `setVideoId` is the entry to move, `movedSetVideoIdPredecessor` is the entry
    /// it should follow (same shape as YouTube.js PlaylistManager.moveVideo).
    public func movePlaylistVideo(
        playlistId: String, setVideoId: String, predecessorSetVideoId: String
    ) async throws {
        var body = makeBody(client: tvClientContext)
        body["playlistId"] = playlistId
        body["actions"] = [
            [
                "action": "ACTION_MOVE_VIDEO_AFTER",
                "setVideoId": setVideoId,
                "movedSetVideoIdPredecessor": predecessorSetVideoId,
            ]
        ]
        _ = try await postTV(endpoint: "browse/edit_playlist", body: body)
        tubeLog.notice("movePlaylistVideo playlistId=\(playlistId, privacy: .public)")
    }

    // MARK: - Private playlist parser

    /// Extracts a playlist's visibility from a `/browse` response. YouTube
    /// exposes it on the edit header: `musicPlaylistEditHeaderRenderer.privacy`
    /// (ytmusicapi `get_playlist`) or `playlistHeaderRenderer.privacy`
    /// (YouTube.js `PlaylistHeader`). Only known YouTube values are accepted;
    /// any other `privacy`-named field elsewhere in the tree is ignored because
    /// the walk only reads those two header renderers.
    func parsePlaylistPrivacy(from json: [String: Any]) -> PlaylistPrivacy? {
        let headerKeys = [
            "musicPlaylistEditHeaderRenderer", "playlistHeaderRenderer", "playlistHeaderViewModel",
        ]
        func privacyValue(_ header: [String: Any]) -> PlaylistPrivacy? {
            for key in ["privacy", "privacyStatus"] {
                if let raw = header[key] as? String,
                    let value = PlaylistPrivacy(rawValue: raw.uppercased())
                {
                    return value
                }
            }
            return nil
        }
        func walk(_ obj: Any, depth: Int) -> PlaylistPrivacy? {
            guard depth < 16 else { return nil }
            if let dict = obj as? [String: Any] {
                for key in headerKeys {
                    if let header = dict[key] as? [String: Any], let value = privacyValue(header) {
                        return value
                    }
                }
                for value in dict.values {
                    if let found = walk(value, depth: depth + 1) { return found }
                }
            } else if let array = obj as? [Any] {
                for item in array {
                    if let found = walk(item, depth: depth + 1) { return found }
                }
            }
            return nil
        }
        return walk(json, depth: 0)
    }

    /// Parses a WEB/TV playlist renderer (`playlistRenderer`, `gridPlaylistRenderer`,
    /// `compactPlaylistRenderer`) into a `PlaylistInfo`.
    /// Shared by the library playlist parser, channel Playlists tab and Search 2.0.
    func parsePlaylistRenderer(_ renderer: [String: Any]) -> PlaylistInfo? {
        var rawId = renderer["playlistId"] as? String
        if rawId == nil {
            if let navigationEndpoint = renderer["navigationEndpoint"] as? [String: Any],
                let browseEndpoint = navigationEndpoint["browseEndpoint"] as? [String: Any],
                let browseId = browseEndpoint["browseId"] as? String
            {
                rawId = browseId
            }
        }
        guard var id = rawId, !id.isEmpty else { return nil }
        if id.hasPrefix("VL"), id.count > 2 { id.removeFirst(2) }
        let title =
            (renderer["title"] as? [String: Any]).flatMap { extractText($0) }
            ?? renderer["title"] as? String
            ?? ""
        // Thumbnails may be at renderer["thumbnails"][0]["thumbnails"] (WEB)
        // or renderer["thumbnail"]["thumbnails"] (TV grid).
        let thumbSources: [[String: Any]]? =
            ((renderer["thumbnails"] as? [[String: Any]])?.first?["thumbnails"] as? [[String: Any]])
            ?? (renderer["thumbnail"] as? [String: Any]).flatMap { $0["thumbnails"] as? [[String: Any]] }
        let thumbURL = thumbSources?.last.flatMap { $0["url"] as? String }.flatMap { URL(string: $0) }
        // Video count may be a plain string/int or in a text object.
        let count: Int? =
            (renderer["videoCount"] as? String).flatMap { Int($0) }
            ?? (renderer["videoCount"] as? Int)
            ?? (renderer["videoCountText"] as? [String: Any]).flatMap { extractText($0) }.flatMap {
                extractNumber($0)
            }
            ?? (renderer["videoCountShortText"] as? [String: Any]).flatMap { extractText($0) }.flatMap {
                extractNumber($0)
            }
        let description =
            (renderer["descriptionText"] as? [String: Any]).flatMap { extractText($0) }
            ?? (renderer["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedDescription = description?.isEmpty == true ? nil : description
        return PlaylistInfo(
            id: id, title: title, videoCount: count, thumbnailURL: thumbURL, description: normalizedDescription)
    }

    private func parsePlaylists(from json: [String: Any]) throws -> [PlaylistInfo] {
        var playlists: [PlaylistInfo] = []

        // Extracts a PlaylistInfo from a TVHTML5 tileRenderer.
        // Playlist tiles carry a browseId prefixed with "VL" in onSelectCommand;
        // video tiles use watchEndpoint instead, so we filter by the "VL" prefix.
        func extractPlaylistFromTile(_ tile: [String: Any]) -> PlaylistInfo? {
            func findBrowseId(_ cmd: [String: Any]) -> String? {
                if let ep = cmd["browseEndpoint"] as? [String: Any],
                    let bid = ep["browseId"] as? String
                {
                    return bid
                }
                for v in cmd.values {
                    if let nested = v as? [String: Any], let bid = findBrowseId(nested) { return bid }
                }
                return nil
            }
            guard let cmd = tile["onSelectCommand"] as? [String: Any],
                let rawId = findBrowseId(cmd),
                rawId.hasPrefix("VL")
            else { return nil }
            let id = String(rawId.dropFirst(2))

            let metadata = (tile["metadata"] as? [String: Any])?["tileMetadataRenderer"] as? [String: Any]
            guard let titleRaw = metadata?["title"],
                let title = (titleRaw as? [String: Any]).flatMap({ extractText($0) }) ?? (titleRaw as? String)
            else { return nil }

            let thumbSources =
                // tileHeaderRenderer.thumbnail.thumbnails
                ((tile["header"] as? [String: Any])?["tileHeaderRenderer"] as? [String: Any])
                .flatMap { $0["thumbnail"] as? [String: Any] }
                .flatMap { $0["thumbnails"] as? [[String: Any]] }
                // direct tile.thumbnail.thumbnails
                ?? (tile["thumbnail"] as? [String: Any]).flatMap { $0["thumbnails"] as? [[String: Any]] }
                // tile.thumbnails[0].thumbnails (WEB-style)
                ?? (tile["thumbnails"] as? [[String: Any]])?.first.flatMap { $0["thumbnails"] as? [[String: Any]] }
            let thumbURL = thumbSources?.last.flatMap { $0["url"] as? String }.flatMap { URL(string: $0) }

            return PlaylistInfo(id: id, title: title, videoCount: nil, thumbnailURL: thumbURL)
        }

        // Extracts a PlaylistInfo from a specialCollectionRenderer (used by TVHTML5
        // for system playlists like Watch Later "WL" and Liked Videos "LL").
        func extractSpecialCollection(from renderer: [String: Any]) -> PlaylistInfo? {
            guard let id = renderer["collectionId"] as? String else { return nil }
            let title = (renderer["title"] as? [String: Any]).flatMap({ extractText($0) }) ?? id
            let thumbDict = renderer["thumbnail"] as? [String: Any]
            let thumbSources: [[String: Any]]? =
                // direct thumbnails array (standard playlist shape)
                thumbDict.flatMap { $0["thumbnails"] as? [[String: Any]] }
                // collectionThumbnailRenderer.details[0].thumbnails
                ?? (thumbDict?["collectionThumbnailRenderer"] as? [String: Any])
                .flatMap { $0["details"] as? [[String: Any]] }
                .flatMap { $0.first?["thumbnails"] as? [[String: Any]] }
                // thumbnailRenderer.thumbnails
                ?? (renderer["thumbnailRenderer"] as? [String: Any])
                .flatMap { $0["thumbnails"] as? [[String: Any]] }
                // header.specialCollectionHeaderRenderer.thumbnail.thumbnails
                ?? ((renderer["header"] as? [String: Any])?["specialCollectionHeaderRenderer"] as? [String: Any])
                .flatMap { $0["thumbnail"] as? [String: Any] }
                .flatMap { $0["thumbnails"] as? [[String: Any]] }
            let thumbURL = thumbSources?.last.flatMap { $0["url"] as? String }.flatMap { URL(string: $0) }
            tubeLog.notice(
                "specialCollectionRenderer id=\(id, privacy: .public) keys=\(renderer.keys.sorted().joined(separator: ","), privacy: .public) thumbURL=\(thumbURL?.absoluteString ?? "nil", privacy: .public)"
            )
            let count: Int? =
                (renderer["videoCountText"] as? [String: Any]).flatMap { extractText($0) }.flatMap { extractNumber($0) }
                ?? (renderer["totalCountText"] as? [String: Any]).flatMap { extractText($0) }.flatMap {
                    extractNumber($0)
                }
                ?? (renderer["videoCount"] as? String).flatMap { Int($0) }
            return PlaylistInfo(id: id, title: title, videoCount: count, thumbnailURL: thumbURL)
        }

        func walk(_ obj: Any) {
            if let dict = obj as? [String: Any] {
                let rendererKeys = ["playlistRenderer", "gridPlaylistRenderer", "compactPlaylistRenderer"]
                if let key = rendererKeys.first(where: { dict[$0] is [String: Any] }),
                    let renderer = dict[key] as? [String: Any],
                    let info = parsePlaylistRenderer(renderer)
                {
                    playlists.append(info)
                } else if let tile = dict["tileRenderer"] as? [String: Any],
                    let info = extractPlaylistFromTile(tile)
                {
                    playlists.append(info)
                } else if let renderer = dict["specialCollectionRenderer"] as? [String: Any],
                    let info = extractSpecialCollection(from: renderer)
                {
                    playlists.append(info)
                } else {
                    for value in dict.values { walk(value) }
                }
            } else if let arr = obj as? [Any] {
                for item in arr { walk(item) }
            }
        }

        walk(json)
        tubeLog.notice("parsePlaylists → \(playlists.count, privacy: .public) playlists")
        return playlists
    }
}
