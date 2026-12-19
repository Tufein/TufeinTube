import Foundation
import Observation
import os

private let playlistLog = ViewModelLogger(category: "Playlist")

// MARK: - QueuedPlaylistLoader
//
// Seam that decouples PlaylistViewModel from CurrentQueueStore's concrete type.
// The default adapter (`CurrentQueuePlaylistLoader`) delegates to the store;
// tests inject a mock that returns controlled video arrays.

public protocol QueuedPlaylistLoader: Sendable {
    /// Returns the current play-queue videos tagged with playlist metadata,
    /// or `nil` if the given playlist ID is not the play queue.
    func loadQueuedVideos(for playlistId: String) async -> [Video]?
}

public struct CurrentQueuePlaylistLoader: QueuedPlaylistLoader {
    public init() {}
    public func loadQueuedVideos(for playlistId: String) async -> [Video]? {
        guard playlistId == CurrentQueueStore.playlistID else { return nil }
        let videos = await CurrentQueueStore.shared.videos
        return videos.enumerated().map { index, v in
            var copy = v
            copy.playlistId = CurrentQueueStore.playlistID
            copy.playlistIndex = index
            return copy
        }
    }
}

// MARK: - PlaylistViewModel
//
// Fetches and paginates the videos inside a single playlist.
// Mirrors the Android `PlaylistPresenter`.

@MainActor
@Observable
public final class PlaylistViewModel {
    public private(set) var videos: [Video] = []
    public private(set) var isLoading = false
    public var error: Error?
    /// Optional header metadata (title/description/count/cover) parsed from the
    /// playlist browse response when the API provides it.
    public private(set) var details: PlaylistDetails?

    private var playlistId: String = ""
    private var nextPageToken: String?
    private var fetchTask: Task<Void, Never>?
    private let api: any InnerTubeAPIProtocol
    private let queueLoader: any QueuedPlaylistLoader
    private var hideObserverTasks: [Task<Void, Never>] = []

    public init(
        api: any InnerTubeAPIProtocol = InnerTubeAPI(),
        queueLoader: any QueuedPlaylistLoader = CurrentQueuePlaylistLoader()
    ) {
        self.api = api
        self.queueLoader = queueLoader
        observeFeedHideNotifications()
    }

    public func load(playlistId: String, refresh: Bool = false) {
        // ── Queue short-circuit ────────────────────────────────────────────────
        // Delegates to `queueLoader` so this ViewModel is not coupled to
        // CurrentQueueStore's concrete type or magic playlist ID.
        fetchTask?.cancel()
        fetchTask = Task {
            if let queuedVideos = await self.queueLoader.loadQueuedVideos(for: playlistId) {
                self.error = nil
                self.details = nil
                self.videos = queuedVideos
                return
            }
            // ── Existing API path ──────────────────────────────────────────────────
            // If the same playlist is already loaded and no refresh was requested,
            // do nothing — this preserves scroll position when navigating back.
            if !refresh && self.playlistId == playlistId && !self.videos.isEmpty {
                return
            }
            if refresh || self.playlistId != playlistId {
                self.playlistId = playlistId
                self.videos = []
                self.nextPageToken = nil
                self.details = nil
            }
            await self.fetch()
        }
    }

    // MARK: - Reordering

    /// True when this playlist can be reordered by the signed-in user.
    /// System playlists (Watch Later, Liked) and the local play queue are protected.
    public var canReorder: Bool {
        !playlistId.isEmpty && playlistId != "WL" && playlistId != "LL"
            && playlistId != CurrentQueueStore.playlistID
    }

    public func moveUp(at index: Int) {
        Task { await moveUpAsync(at: index) }
    }

    public func moveDown(at index: Int) {
        Task { await moveDownAsync(at: index) }
    }

    /// Moves the video at `source` to `destination` (final-array indices).
    /// Optimistically reorders the visible list, then sends `ACTION_MOVE_VIDEO_AFTER`;
    /// rolls back the local list and surfaces `error` on failure.
    public func move(from source: Int, to destination: Int) {
        Task { await moveAsync(from: source, to: destination) }
    }

    /// SwiftUI `.onMove` entry point. Uses pre-removal destination semantics like
    /// `Array.move(fromOffsets:toOffset:)`.
    public func move(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        guard let source = offsets.first, offsets.count == 1 else { return }
        let finalDestination = destination > source ? destination - 1 : destination
        move(from: source, to: finalDestination)
    }

    func moveUpAsync(at index: Int) async {
        guard index > 0 else { return }
        await moveAsync(from: index, to: index - 1)
    }

    func moveDownAsync(at index: Int) async {
        guard index + 1 < videos.count else { return }
        await moveAsync(from: index, to: index + 1)
    }

    /// General reorder compatible with `Array.move(fromOffsets:toOffset:)` final indices.
    /// A single `ACTION_MOVE_VIDEO_AFTER` call handles every destination except the
    /// front; moving to the front bubbles the entry via `move after` calls, ending
    /// with the previous first entry moved after it (same technique the old
    /// `moveUp(index: 1)` path used).
    func moveAsync(from source: Int, to destination: Int) async {
        guard videos.indices.contains(source), videos.indices.contains(destination), source != destination,
            canReorder
        else { return }
        guard let movedSetVideoId = videos[source].setVideoId, !movedSetVideoId.isEmpty else { return }

        let original = videos
        var reordered = original
        let moved = reordered.remove(at: source)
        reordered.insert(moved, at: destination)

        if destination == 0 {
            guard let firstSetVideoId = original.first?.setVideoId, !firstSetVideoId.isEmpty else { return }
            videos = reordered
            error = nil
            if source >= 2 {
                for predecessorIndex in stride(from: source - 2, through: 0, by: -1) {
                    guard let predecessorSetVideoId = original[predecessorIndex].setVideoId,
                        !predecessorSetVideoId.isEmpty
                    else {
                        videos = original
                        return
                    }
                    do {
                        try await api.movePlaylistVideo(
                            playlistId: playlistId,
                            setVideoId: movedSetVideoId,
                            predecessorSetVideoId: predecessorSetVideoId
                        )
                    } catch {
                        videos = original
                        self.error = error
                        playlistLog.notice("moveVideo failed — reverted: \(error.localizedDescription)")
                        return
                    }
                }
            }
            playlistLog.notice(
                "moveVideo playlist=\(self.playlistId) moved=\(movedSetVideoId) to=first")
            do {
                try await api.movePlaylistVideo(
                    playlistId: playlistId,
                    setVideoId: firstSetVideoId,
                    predecessorSetVideoId: movedSetVideoId
                )
            } catch {
                videos = original
                self.error = error
                playlistLog.notice("moveVideo failed — reverted: \(error.localizedDescription)")
            }
            return
        }

        guard let predecessorSetVideoId = reordered[destination - 1].setVideoId,
            !predecessorSetVideoId.isEmpty
        else { return }

        videos = reordered
        error = nil
        playlistLog.notice(
            "moveVideo playlist=\(self.playlistId) moved=\(movedSetVideoId) after=\(predecessorSetVideoId) to=\(destination)"
        )
        do {
            try await api.movePlaylistVideo(
                playlistId: playlistId,
                setVideoId: movedSetVideoId,
                predecessorSetVideoId: predecessorSetVideoId
            )
        } catch {
            videos = original
            self.error = error
            playlistLog.notice("moveVideo failed — reverted: \(error.localizedDescription)")
        }
    }

    public func loadMoreIfNeeded(lastVideo: Video) {
        guard let last = videos.last, last.id == lastVideo.id,
            nextPageToken != nil, !isLoading
        else { return }
        fetchTask = Task { await fetch() }
    }

    private func fetch() async {
        isLoading = true
        error = nil
        defer { isLoading = false }
        playlistLog.notice("fetchPlaylistVideos id=\(self.playlistId) page=\(self.nextPageToken ?? "first")")
        do {
            let group = try await retryWithBackoff(label: "PlaylistVM") {
                try await api.fetchPlaylistVideos(playlistId: self.playlistId, continuationToken: self.nextPageToken)
            }
            if !Task.isCancelled {
                // Tag each video with the playlistId and its position so the player
                // can navigate next/prev in the correct order. The offset accounts for
                // previously-loaded pages so indices are monotonically increasing.
                let offset = videos.count
                let tagged = group.videos.enumerated().map { (idx, v) -> Video in
                    var copy = v
                    copy.playlistId = playlistId
                    copy.playlistIndex = offset + idx
                    return copy
                }
                videos.append(contentsOf: tagged)
                nextPageToken = group.nextPageToken
                if let incoming = group.playlistDetails {
                    details = (details ?? PlaylistDetails()).merging(incoming)
                }
                playlistLog.notice("fetchPlaylistVideos → \(tagged.count) videos (total \(self.videos.count))")
            }
        } catch {
            if !Task.isCancelled {
                playlistLog.error("fetchPlaylistVideos error: \(String(describing: error))")
                self.error = error
            }
        }
    }

    // MARK: - Feed hide handling

    private func observeFeedHideNotifications() {
        hideObserverTasks.append(
            Task { [weak self] in
                for await videoId in NotificationCenter.default.sendableNotifications(
                    named: .hideVideoFromFeed,
                    payload: { $0.userInfo?["videoId"] as? String }
                ) {
                    guard let self, let videoId else { continue }
                    self.videos.removeAll { $0.id == videoId }
                }
            })
        hideObserverTasks.append(
            Task { [weak self] in
                // #157: a video removed from Watch Later leaves the open Watch Later playlist.
                for await change in NotificationCenter.default.sendableNotifications(
                    named: .watchLaterDidChange,
                    payload: { note in
                        (
                            videoId: note.userInfo?["videoId"] as? String,
                            added: note.userInfo?["added"] as? Bool ?? false
                        )
                    }
                ) {
                    guard let self, self.playlistId == "WL", change.added == false,
                        let videoId = change.videoId
                    else { continue }
                    self.videos.removeAll { $0.id == videoId }
                }
            })
        hideObserverTasks.append(
            Task { [weak self] in
                for await channelId in NotificationCenter.default.sendableNotifications(
                    named: .hideChannelFromFeed,
                    payload: { $0.userInfo?["channelId"] as? String }
                ) {
                    guard let self, let channelId else { continue }
                    self.videos.removeAll { $0.channelId == channelId }
                }
            })
    }
}
