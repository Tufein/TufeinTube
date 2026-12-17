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

    // MARK: - Smart queue: Start Radio / Play Next (S1)

    /// Starts a radio mix from `seed` using already-fetched `related` videos.
    ///
    /// Replaces the injected queue store with the deterministic radio queue
    /// (`RadioQueueBuilder.queue`: seed first, then the radio items), then
    /// advances playback to the first radio item through `onPlayNext` — the
    /// same handoff queue navigation uses — so subsequent end-of-video
    /// advancement continues through the queue. The seed stays at queue
    /// index 0, so the watch-page panel and history reflect it as the
    /// previous item. When already in a queue context the panel data is
    /// refreshed in place; a YouTube-playlist panel is left untouched (the
    /// advancing `onPlayNext` replaces this vm anyway).
    ///
    /// - Returns: the number of radio items queued after the seed, or `0`
    ///   when no related video was eligible (queue left unchanged).
    @discardableResult
    func startRadio(seed: Video, related: [Video]) async -> Int {
        let radio = RadioQueueBuilder.radioQueue(seed: seed, related: related)
        guard !radio.isEmpty else {
            tosPlaylistLog.notice(
                "[radio] no eligible related videos for seed id=\(seed.id, privacy: .public) — queue unchanged")
            return 0
        }
        let queue = RadioQueueBuilder.queue(seed: seed, related: related)
        await queueStore.replaceAll(with: queue)

        if playlistId == CurrentQueueStore.playlistID {
            playlistVideos = queue.enumerated().map { index, video -> Video in
                var copy = video
                copy.playlistId = CurrentQueueStore.playlistID
                copy.playlistIndex = index
                return copy
            }
        }

        tosPlaylistLog.notice(
            "[radio] started from seed id=\(seed.id, privacy: .public) — \(radio.count) item(s) queued")
        if let first = await queueStore.videoAt(index: queue.firstIndex(where: { $0.id == radio[0].id }) ?? 0) {
            tosPlaylistLog.notice(
                "[radio] advancing to first radio item id=\(first.id, privacy: .public) index=\(first.playlistIndex ?? -1)"
            )
            onPlayNext?(first)
        }
        return radio.count
    }

    /// Inserts `video` into the queue immediately after `afterVideoId`
    /// ("Play Next"), mirroring the context-menu queue actions elsewhere:
    /// when the anchor is not in the queue the video is appended at the end
    /// (position 0 for an empty queue). `CurrentQueueStore.insertNext` is a
    /// no-op for videos already queued.
    func insertNextInQueue(_ video: Video, afterVideoId: String) async {
        let videos = await queueStore.videos
        let afterIndex = videos.firstIndex(where: { $0.id == afterVideoId }) ?? videos.count - 1
        await queueStore.insertNext(video, afterIndex: afterIndex)
    }
}
#endif  // !os(tvOS)
