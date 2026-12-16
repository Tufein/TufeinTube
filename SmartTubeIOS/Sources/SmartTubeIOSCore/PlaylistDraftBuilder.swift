import Foundation

// MARK: - PlaylistDraftBuilder
//
// Helpers for building playlist create/add payloads from a list of videos (e.g.
// saving the Current Queue as a playlist). Keeps ordinals stable and removes
// duplicate video IDs while preserving first-seen order.

public enum PlaylistDraftBuilder {
    /// De-duplicates video IDs while preserving first-seen order.
    public static func deduplicatedVideoIds(_ videoIds: [String]) -> [String] {
        var seen = Set<String>()
        return videoIds.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// De-duplicates the IDs of `videos` while preserving first-seen order.
    public static func deduplicatedVideoIds(from videos: [Video]) -> [String] {
        deduplicatedVideoIds(videos.map(\.id))
    }
}

// MARK: - Multi-video playlist add convenience
//
// InnerTubeAPIProtocol cannot be edited by this workstream, so the multi-add
// convenience is exposed as a default implementation. Concrete InnerTubeAPI
// overrides it with a single `browse/edit_playlist` request carrying all actions;
// lightweight test doubles fall back to repeated single-video adds.

public extension InnerTubeAPIProtocol {
    func addToPlaylist(playlistId: String, videoIds: [String]) async throws {
        let uniqueIds = PlaylistDraftBuilder.deduplicatedVideoIds(videoIds)
        guard !uniqueIds.isEmpty else { return }
        if let concrete = self as? InnerTubeAPI {
            try await concrete.addToPlaylist(playlistId: playlistId, videoIds: uniqueIds)
            return
        }
        for videoId in uniqueIds {
            try await addToPlaylist(playlistId: playlistId, videoId: videoId)
        }
    }
}
