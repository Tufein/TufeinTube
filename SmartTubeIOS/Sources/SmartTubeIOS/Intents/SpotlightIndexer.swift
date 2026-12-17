#if os(iOS)
import CoreSpotlight
import Foundation
import SmartTubeIOSCore
import UniformTypeIdentifiers
import os

private let spotlightLog = Logger(subsystem: appSubsystem, category: "Spotlight")

// MARK: - SpotlightIndexer
//
// Puts recently watched videos, Continue Watching items, Watch Later/queue items and
// subscribed channels into system search (Spotlight). Tapping a result opens the app with a
// CSSearchableItemActionType user activity whose identifier ("video:ID" / "channel:ID" /
// "watchlater:ID" / "queue:ID" / "continue:ID") maps to a SmartTubeRoute.
//
// Indexing is incremental: the ids already indexed are remembered, so a launch only adds
// what is new (and downloads only those thumbnails) and removes what dropped out.

@MainActor
public final class SpotlightIndexer {
    public static let shared = SpotlightIndexer()

    static let historyDomain = "com.void.smarttube.history"
    static let channelsDomain = "com.void.smarttube.channels"
    static let watchLaterDomain = "com.void.smarttube.watchlater"
    static let queueDomain = "com.void.smarttube.queue"
    static let continueWatchingDomain = "com.void.smarttube.continuewatching"
    static let maxHistoryItems = 50
    static let maxChannelItems = 300
    static let maxWatchLaterItems = 100
    static let maxQueueItems = 100
    static let maxContinueWatchingItems = ContinueWatchingBuilder.maxItems

    private let defaults: UserDefaults
    private var continueWatchingTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // MARK: Routing

    /// The route for a tapped Spotlight result, from its unique identifier. The pure
    /// parsing lives in Core (`SpotlightRouteIdentifier`) and is shared with tests.
    nonisolated public static func route(forIdentifier identifier: String) -> SmartTubeRoute? {
        SpotlightRouteIdentifier.route(for: identifier)
    }

    // MARK: Sync

    /// Keeps the newest `maxHistoryItems` watched videos indexed. Empty clears them all
    /// (history cleared or turned off).
    ///
    /// Also drives the Continue Watching domain (see `syncContinueWatchingFromStores`):
    /// AppEntry already calls this on local-history changes, on `historyState` changes and
    /// on sign-out (passing no videos when history is off), so Continue Watching clearing
    /// stays consistent with history sync without new call sites. Incognito plays are never
    /// recorded into `LocalWatchHistoryStore`, so they never reach either domain.
    public func syncHistory(_ videos: [Video]) {
        let top = Array(videos.filter { !$0.isShort }.prefix(Self.maxHistoryItems))
        sync(
            domain: Self.historyDomain, key: "spotlight.indexedHistory",
            items: top.map { video in
                Item(
                    id: "video:\(video.id)", title: video.title, detail: video.channelTitle,
                    thumbnail: video.thumbnailURL, keywords: [video.channelTitle])
            })
        scheduleContinueWatchingSync(historyEnabled: !videos.isEmpty)
    }

    /// Keeps up to `maxContinueWatchingItems` resumable videos indexed under
    /// `continue:ID` identifiers. Pass an empty list to clear (history off/cleared,
    /// sign-out — mirroring `syncHistory`).
    public func syncContinueWatching(_ items: [ContinueWatchingItem]) {
        let top = Array(items.prefix(Self.maxContinueWatchingItems))
        sync(
            domain: Self.continueWatchingDomain, key: "spotlight.indexedContinueWatching",
            items: top.map { item in
                Item(
                    id: SpotlightRouteIdentifier.continueWatchingIdentifier(forVideoID: item.video.id),
                    title: item.video.title, detail: item.video.channelTitle,
                    thumbnail: item.video.thumbnailURL,
                    keywords: [item.video.channelTitle, "Continue Watching"])
            })
    }

    /// Joins the local watch-history entries with saved resume positions (the same
    /// stores behind the Continue Watching shelf) and refreshes its Spotlight entries.
    public func syncContinueWatchingFromStores() async {
        let entries = LocalWatchHistoryStore.shared.entries
        let states = await VideoStateStore.shared.inProgress(limit: Self.maxContinueWatchingItems)
        guard !Task.isCancelled else { return }
        let items = ContinueWatchingBuilder.build(
            entries: entries, states: states, limit: Self.maxContinueWatchingItems)
        syncContinueWatching(items)
    }

    private func scheduleContinueWatchingSync(historyEnabled: Bool) {
        continueWatchingTask?.cancel()
        continueWatchingTask = nil
        guard historyEnabled else {
            syncContinueWatching([])
            return
        }
        continueWatchingTask = Task { [weak self] in
            await self?.syncContinueWatchingFromStores()
        }
    }

    /// Keeps up to `maxWatchLaterItems` Watch Later videos indexed. Pass an empty list on
    /// sign-out.
    public func syncWatchLater(_ videos: [Video]) {
        let top = Array(videos.prefix(Self.maxWatchLaterItems))
        sync(
            domain: Self.watchLaterDomain, key: "spotlight.indexedWatchLater",
            items: top.map { video in
                Item(
                    id: "watchlater:\(video.id)", title: video.title, detail: video.channelTitle,
                    thumbnail: video.thumbnailURL, keywords: [video.channelTitle, "Watch Later"])
            })
    }

    /// Keeps up to `maxQueueItems` Current Queue videos indexed.
    public func syncQueue(_ videos: [Video]) {
        let top = Array(videos.prefix(Self.maxQueueItems))
        sync(
            domain: Self.queueDomain, key: "spotlight.indexedQueue",
            items: top.map { video in
                Item(
                    id: "queue:\(video.id)", title: video.title, detail: video.channelTitle,
                    thumbnail: video.thumbnailURL, keywords: [video.channelTitle, "Queue"])
            })
    }

    /// Reads the Current Queue actor and refreshes its Spotlight entries.
    public func syncCurrentQueue() async {
        let videos = await CurrentQueueStore.shared.videos
        syncQueue(videos)
    }

    /// Keeps the subscribed channels indexed. Pass an empty list on sign-out.
    public func syncChannels(_ channels: [Channel]) {
        sync(
            domain: Self.channelsDomain, key: "spotlight.indexedChannels",
            items: channels.prefix(Self.maxChannelItems).map { channel in
                Item(
                    id: "channel:\(channel.id)", title: channel.title,
                    detail: String(localized: "YouTube channel", bundle: .module), thumbnail: channel.thumbnailURL,
                    keywords: ["channel"])
            })
    }

    private struct Item: Sendable {
        let id: String
        let title: String
        let detail: String
        let thumbnail: URL?
        let keywords: [String]
    }

    private func sync(domain: String, key: String, items: [Item]) {
        let indexed = Set(defaults.stringArray(forKey: key) ?? [])
        let wanted = Set(items.map(\.id))
        let removed = Array(indexed.subtracting(wanted))
        let added = items.filter { !indexed.contains($0.id) }
        guard !removed.isEmpty || !added.isEmpty else { return }
        defaults.set(Array(wanted), forKey: key)

        Task.detached(priority: .utility) {
            // CSSearchableIndex isn't Sendable, so the task takes its own reference.
            let index = CSSearchableIndex.default()
            if !removed.isEmpty {
                try? await index.deleteSearchableItems(withIdentifiers: removed)
            }
            guard !added.isEmpty else { return }
            var searchable: [CSSearchableItem] = []
            for item in added {
                let attributes = CSSearchableItemAttributeSet(contentType: .content)
                attributes.title = item.title
                attributes.contentDescription = item.detail
                attributes.keywords = item.keywords + ["SmartTube", "YouTube"]
                if let url = item.thumbnail,
                    let (data, _) = try? await URLSession.shared.data(from: url),
                    let jpeg = HomeWidgetStore.downscaledJPEG(data, maxWidth: 240)
                {
                    attributes.thumbnailData = jpeg
                }
                searchable.append(
                    CSSearchableItem(uniqueIdentifier: item.id, domainIdentifier: domain, attributeSet: attributes))
            }
            do {
                try await index.indexSearchableItems(searchable)
                spotlightLog.notice("\(domain, privacy: .public): +\(added.count) −\(removed.count)")
            } catch {
                spotlightLog.error("indexing failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
#endif
