import Foundation

// MARK: - WatchPagePlaylistSelection
//
// Pure selection helpers for the watch-page "Up next in playlist/queue" panel
// (YT-04). Kept in Core so duplicate queue entries, stale playlist indices and
// upcoming-item truncation are unit-tested without a SwiftUI host.

public struct WatchPagePlaylistEntry: Equatable, Sendable, Identifiable {
    /// Index in the playlist/queue backing list (used by tap-to-play).
    public let index: Int
    public let video: Video

    public var id: Int { index }

    public init(index: Int, video: Video) {
        self.index = index
        self.video = video
    }
}

public struct WatchPagePlaylistPanel: Equatable, Sendable {
    /// The currently playing item when it can be resolved in the list.
    public let current: WatchPagePlaylistEntry?
    /// Items after the current one, in playlist/queue order (no wrap-around).
    public let upcoming: [WatchPagePlaylistEntry]
    /// Total number of items in the playlist/queue.
    public let totalCount: Int

    public init(
        current: WatchPagePlaylistEntry?,
        upcoming: [WatchPagePlaylistEntry],
        totalCount: Int
    ) {
        self.current = current
        self.upcoming = upcoming
        self.totalCount = totalCount
    }

    public var isEmpty: Bool { current == nil && upcoming.isEmpty }
}

public enum WatchPagePlaylistSelection {

    public static let defaultUpcomingLimit = 6

    /// True when `playlistId` refers to the local play queue.
    public static func isQueueContext(_ playlistId: String?) -> Bool {
        playlistId == CurrentQueueStore.playlistID
    }

    /// Resolves the current item and up to `upcomingLimit` following items.
    ///
    /// `currentIndex` is authoritative when it points at the matching video ID
    /// (important for queues that can contain the same video twice); otherwise we
    /// fall back to the first matching ID. If the current video is not in the
    /// list (e.g. the queue was cleared while playing) the panel is empty rather
    /// than marking the wrong item as "Now playing".
    public static func panel(
        videos: [Video],
        currentVideoId: String,
        currentIndex: Int?,
        upcomingLimit: Int = defaultUpcomingLimit
    ) -> WatchPagePlaylistPanel {
        let resolvedIndex: Int?
        if let currentIndex, videos.indices.contains(currentIndex), videos[currentIndex].id == currentVideoId {
            resolvedIndex = currentIndex
        } else {
            resolvedIndex = videos.firstIndex(where: { $0.id == currentVideoId })
        }
        guard let index = resolvedIndex else {
            return WatchPagePlaylistPanel(current: nil, upcoming: [], totalCount: videos.count)
        }
        let current = WatchPagePlaylistEntry(index: index, video: videos[index])
        let start = index + 1
        let limit = max(0, upcomingLimit)
        let end = min(videos.count, start + limit)
        let upcoming: [WatchPagePlaylistEntry]
        if start < end {
            upcoming = (start..<end).map { WatchPagePlaylistEntry(index: $0, video: videos[$0]) }
        } else {
            upcoming = []
        }
        return WatchPagePlaylistPanel(current: current, upcoming: upcoming, totalCount: videos.count)
    }
}
