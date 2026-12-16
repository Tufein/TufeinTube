import Foundation
import os

private let tubeLog = Logger(subsystem: appSubsystem, category: "InnerTube")

// MARK: - Playlist endpoints

extension InnerTubeAPI {

    // MARK: - Testing hook

    /// Internal accessor so unit tests can exercise the playlist parser without a live network.
    func parsePlaylistsForTesting(_ json: [String: Any]) throws -> [PlaylistInfo] {
        try parsePlaylists(from: json)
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
        return try parseVideoGroup(from: data, title: nil)
    }

    // MARK: Playlist editing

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
        return PlaylistInfo(id: id, title: title, videoCount: count, thumbnailURL: thumbURL)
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
