#if !os(tvOS)
import Foundation
import os
import SmartTubeIOSCore

private let tosPlaylistLog = Logger(subsystem: appSubsystem, category: "TOSPlayer")

// MARK: - Playlist / queue up-next panel (YT-04)
//
// Supplies the compact "Up next in playlist/queue" panel on TOSWatchPageView.
// Queue playback reads the injected `CurrentQueueStore` directly so item taps
// stay consistent with queue tagging (`videoAt(index:)`). YouTube playlist
// playback fetches the first playlist page with the same API/parsing path as
// PlaylistView; this VM is per-video, so the fetched page lives for the session.

extension TOSPlayerViewModel {

    /// Loads the playlist/queue items used by the watch-page panel.
    /// - Parameter force: re-fetch even when items are already loaded (pull-to-refresh).
    func fetchPlaylistUpNext(force: Bool = false) async {
        guard let playlistId, !playlistId.isEmpty else {
            playlistVideos = []
            return
        }
        if !force && (!playlistVideos.isEmpty || isLoadingPlaylistVideos) { return }
        isLoadingPlaylistVideos = true
        defer { isLoadingPlaylistVideos = false }

        if playlistId == CurrentQueueStore.playlistID {
            let raw = await queueStore.videos
            guard !Task.isCancelled else { return }
            let tagged = raw.enumerated().map { index, video -> Video in
                var copy = video
                copy.playlistId = CurrentQueueStore.playlistID
                copy.playlistIndex = index
                return copy
            }
            playlistVideos = tagged
            tosPlaylistLog.notice("[playlist] queue context — \(tagged.count) item(s)")
            return
        }

        do {
            let group = try await api.fetchPlaylistVideos(playlistId: playlistId, continuationToken: nil)
            guard !Task.isCancelled else { return }
            let tagged = group.videos.enumerated().map { index, video -> Video in
                var copy = video
                copy.playlistId = playlistId
                copy.playlistIndex = index
                return copy
            }
            playlistVideos = tagged
            tosPlaylistLog.notice(
                "[playlist] \(playlistId, privacy: .public) — \(tagged.count) item(s)")
        } catch {
            guard !Task.isCancelled else { return }
            tosPlaylistLog.error(
                "[playlist] fetch failed for \(playlistId, privacy: .public): \(error.localizedDescription)")
        }
    }

    /// Tap-to-play handler for a panel row. Queue items resolve through the queue
    /// store so they arrive tagged with the synthetic playlist ID; YouTube
    /// playlist rows already carry `playlistId`/`playlistIndex`. Both route
    /// through `onPlayNext`, wired by `TOSPlayerStateStore.play(video:api:)`.
    func playPlaylistItem(at index: Int) {
        guard index >= 0 else { return }
        if playlistId == CurrentQueueStore.playlistID {
            let queue = queueStore
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard let video = await queue.videoAt(index: index) else { return }
                tosPlaylistLog.notice(
                    "[playlist] tap queue index=\(index) id=\(video.id, privacy: .public)")
                self.onPlayNext?(video)
            }
            return
        }
        guard playlistVideos.indices.contains(index) else { return }
        var video = playlistVideos[index]
        if let playlistId { video.playlistId = playlistId }
        video.playlistIndex = index
        tosPlaylistLog.notice(
            "[playlist] tap playlist index=\(index) id=\(video.id, privacy: .public)")
        onPlayNext?(video)
    }
}
#endif  // !os(tvOS)
