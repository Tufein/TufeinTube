import Foundation

// MARK: - Continue watching
//
// Joins the on-device watch history (recency/order + display metadata) with
// VideoStateStore (saved playback positions) into a short, max-10 shelf.

public struct ContinueWatchingItem: Identifiable, Equatable, Sendable {
    public let video: Video
    public let watchedAt: Date
    public let position: TimeInterval
    public let watchedFraction: Double
    public let updatedAt: Date

    public var id: String { video.id }

    public init(
        video: Video,
        watchedAt: Date,
        position: TimeInterval,
        watchedFraction: Double,
        updatedAt: Date
    ) {
        self.video = video
        self.watchedAt = watchedAt
        self.position = position
        self.watchedFraction = watchedFraction
        self.updatedAt = updatedAt
    }
}

public enum ContinueWatchingBuilder {
    public static let maxItems = 10
    /// Saved positions must be beyond the first second to count as resumable —
    /// matches the TOS resume threshold.
    public static let minimumPosition: TimeInterval = 1
    public static let nearEndFraction = 0.95

    public static func build(
        entries: [LocalWatchHistoryEntry],
        states: [VideoStateStore.ProgressEntry],
        limit: Int = maxItems
    ) -> [ContinueWatchingItem] {
        guard limit > 0 else { return [] }
        var stateById: [String: VideoStateStore.ProgressEntry] = [:]
        for state in states where stateById[state.videoId] == nil {
            stateById[state.videoId] = state
        }
        var items: [ContinueWatchingItem] = []
        items.reserveCapacity(min(limit, entries.count))
        for entry in entries {
            guard let state = stateById[entry.video.id] else { continue }
            guard state.position > minimumPosition,
                state.watchedFraction > 0,
                state.watchedFraction < nearEndFraction
            else { continue }
            items.append(
                ContinueWatchingItem(
                    video: entry.video,
                    watchedAt: entry.watchedAt,
                    position: state.position,
                    watchedFraction: state.watchedFraction,
                    updatedAt: state.timestamp
                ))
            if items.count >= limit { break }
        }
        return items
    }
}

public extension Notification.Name {
    /// Posted whenever local watch history changes (record, per-item remove, clear).
    /// userInfo: "action" ("record" / "remove" / "clear") and optional "videoId".
    static let localWatchHistoryDidChange = Notification.Name("com.smarttube.localWatchHistoryDidChange")
    /// Posted when saved playback progress changes so the Continue watching shelf can refresh.
    static let videoProgressDidChange = Notification.Name("com.smarttube.videoProgressDidChange")
    /// Posted when playlists are created, renamed, deleted, or added to.
    static let playlistsDidChange = Notification.Name("com.smarttube.playlistsDidChange")
}
