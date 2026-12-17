import Foundation
import Observation

// MARK: - HiddenVideoStore
//
// Persists videos hidden locally via feed feedback actions ("Not interested",
// "Don't like this video") so they stay hidden across refreshes and launches.
// `blockedChannels` already persists in `AppSettings`; this store covers the
// per-video feedback actions. Main-actor confined like `WatchLaterMembershipStore`
// because it is mutated from SwiftUI card menus and read by `HomeViewModel` /
// `BrowseViewModel` feed filtering.

@MainActor
@Observable
public final class HiddenVideoStore {

    // MARK: - Singleton

    public static let shared = HiddenVideoStore()

    // MARK: - Storage

    static let defaultsKey = "tufein.hiddenVideoIds"

    public private(set) var videoIDs: Set<String>

    private let defaults: UserDefaults

    // MARK: - Init

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.videoIDs = Set(defaults.stringArray(forKey: Self.defaultsKey) ?? [])
    }

    /// Designated initializer for unit testing with an isolated defaults suite.
    public convenience init(suiteName: String) {
        let suiteDefaults = UserDefaults(suiteName: suiteName) ?? .standard
        self.init(defaults: suiteDefaults)
    }

    // MARK: - Public API

    public func contains(_ videoId: String) -> Bool {
        videoIDs.contains(videoId)
    }

    /// Persists a local hide for `videoId`. Idempotent; empty IDs are ignored.
    public func hide(_ videoId: String) {
        guard !videoId.isEmpty, videoIDs.insert(videoId).inserted else { return }
        persist()
    }

    /// Removes a local hide (e.g. for a future "undo" affordance or tests).
    public func unhide(_ videoId: String) {
        guard videoIDs.remove(videoId) != nil else { return }
        persist()
    }

    public func clear() {
        guard !videoIDs.isEmpty else { return }
        videoIDs = []
        defaults.removeObject(forKey: Self.defaultsKey)
    }

    /// Removes any hidden video IDs from `videos`, preserving order.
    public func filter(_ videos: [Video]) -> [Video] {
        guard !videoIDs.isEmpty else { return videos }
        return videos.filter { !videoIDs.contains($0.id) }
    }

    // MARK: - Persistence

    private func persist() {
        defaults.set(Array(videoIDs).sorted(), forKey: Self.defaultsKey)
    }
}
