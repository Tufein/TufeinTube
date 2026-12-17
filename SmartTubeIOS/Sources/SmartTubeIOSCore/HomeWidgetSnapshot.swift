import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Home widget snapshot (task #353)
//
// The Home Screen widget never talks to YouTube: auth, BotGuard and the TV client stay in
// the app, and widget timelines run on a tight CPU/memory budget. Instead the app writes
// the first few Home videos plus small JPEG thumbnails into the App Group container each
// time Home loads, and the widget only reads them.
//
// Layout in the App Group container:
//   HomeWidget/snapshot.json   — HomeWidgetSnapshot
//   HomeWidget/<videoId>.jpg   — thumbnails, ~400 px wide
//
// The snapshot format is additive/backward compatible: fields introduced for Continue
// Watching (`continueWatching`, `progress`) and new-upload metadata (`publishedAt`) are
// optional or default to empty when decoding older snapshots.

public struct HomeWidgetSnapshot: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let channelTitle: String
        public let duration: TimeInterval?
        public let isLive: Bool
        /// Upload timestamp when the Home feed supplied one. Optional so snapshots written
        /// before new-upload metadata was added still decode.
        public let publishedAt: Date?
        /// Resume fraction (0...1) for Continue Watching entries; nil for regular Home items.
        public let progress: Double?

        public init(
            id: String,
            title: String,
            channelTitle: String,
            duration: TimeInterval?,
            isLive: Bool,
            publishedAt: Date? = nil,
            progress: Double? = nil
        ) {
            self.id = id
            self.title = title
            self.channelTitle = channelTitle
            self.duration = duration
            self.isLive = isLive
            self.publishedAt = publishedAt
            self.progress = progress.map { min(max($0, 0), 1) }
        }

        /// What tapping the item opens: handled by the app's `onOpenURL` (SmartTubeURLScheme).
        public var watchURL: URL {
            var components = URLComponents()
            components.scheme = "smarttube"
            components.host = "watch"
            components.queryItems = [URLQueryItem(name: "v", value: id)]
            return components.url!
        }

        /// Whether the tile should render a resume progress bar.
        public var isResumable: Bool {
            guard let progress else { return false }
            return progress > 0 && progress < 1
        }

        /// Best-effort "new upload" flag for widgets that want to badge recent uploads.
        public func isNewUpload(now: Date = Date(), within interval: TimeInterval = 7 * 24 * 60 * 60) -> Bool {
            guard let publishedAt else { return false }
            let age = now.timeIntervalSince(publishedAt)
            return age >= 0 && age <= interval
        }
    }

    public let items: [Item]
    public let continueWatching: [Item]
    public let updatedAt: Date

    public init(items: [Item], continueWatching: [Item] = [], updatedAt: Date) {
        self.items = items
        self.continueWatching = continueWatching
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case items, continueWatching, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decode([Item].self, forKey: .items)
        // Snapshots written before Continue Watching support have no key; decode as empty.
        continueWatching = try container.decodeIfPresent([Item].self, forKey: .continueWatching) ?? []
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(items, forKey: .items)
        try container.encode(continueWatching, forKey: .continueWatching)
        try container.encode(updatedAt, forKey: .updatedAt)
    }
}

// MARK: - Pure widget renderer data
//
// The widget views stay thin: this value type decides what is shown (Home items with a
// Continue Watching fallback when Home is empty), drops invalid/duplicate IDs, caps item
// counts and supplies the deep link for the empty/fallback state when no shared App Group
// snapshot exists.

public struct HomeWidgetRenderData: Equatable, Sendable {
    public let homeItems: [HomeWidgetSnapshot.Item]
    public let continueWatching: [HomeWidgetSnapshot.Item]
    /// Deep link opened by the widget's empty/fallback state.
    public let openHomeURL: URL

    public init(snapshot: HomeWidgetSnapshot?) {
        homeItems = HomeWidgetStore.renderableItems(snapshot?.items ?? [], limit: HomeWidgetStore.maxItems)
        continueWatching = HomeWidgetStore.renderableItems(
            snapshot?.continueWatching ?? [], limit: HomeWidgetStore.maxContinueWatchingItems)
        openHomeURL = SmartTubeRoute.section(.home).url
    }

    public static let empty = HomeWidgetRenderData(snapshot: nil)

    public var isEmpty: Bool { homeItems.isEmpty && continueWatching.isEmpty }

    /// First video shown by the small/medium/accessory families; falls back to Continue Watching.
    public var featuredItem: HomeWidgetSnapshot.Item? { homeItems.first ?? continueWatching.first }

    /// Items shown by the large grid and the accessory "Up next" line.
    public var gridItems: [HomeWidgetSnapshot.Item] {
        homeItems.isEmpty ? continueWatching : homeItems
    }

    /// Item shown by the circular accessory family: the first resumable Continue Watching
    /// entry (so the progress ring has a fraction to show), else any Continue Watching
    /// entry, else the featured Home item.
    public var circularItem: HomeWidgetSnapshot.Item? {
        continueWatching.first(where: \.isResumable) ?? continueWatching.first ?? featuredItem
    }
}

public struct HomeWidgetStore: Sendable {
    public static let appGroup = SharedAppGroup.identifier
    /// The widget's `kind`, used by the app to ask WidgetKit for a reload.
    public static let widgetKind = "SmartTubeHomeWidget"
    /// Large widget shows a 2×3 grid.
    public static let maxItems = 6
    /// Maximum Continue Watching entries kept in the snapshot.
    public static let maxContinueWatchingItems = 6
    static let thumbnailWidth: CGFloat = 400

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// The store in the shared App Group container, or nil when the entitlement is missing.
    public static var shared: HomeWidgetStore? {
        guard
            let container = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: appGroup)
        else { return nil }
        return HomeWidgetStore(directory: container.appendingPathComponent("HomeWidget", isDirectory: true))
    }

    var snapshotURL: URL { directory.appendingPathComponent("snapshot.json") }

    public func thumbnailURL(for id: String) -> URL {
        directory.appendingPathComponent("\(id).jpg")
    }

    // MARK: Reading (widget)

    public func load() -> HomeWidgetSnapshot? {
        guard let data = try? Data(contentsOf: snapshotURL) else { return nil }
        return try? JSONDecoder().decode(HomeWidgetSnapshot.self, from: data)
    }

    // MARK: Writing (app)

    /// The videos the widget shows: what the Home page shows, minus Shorts (portrait, and
    /// hidden when the user hides them), upcoming premieres and duplicates.
    public static func widgetVideos(from videos: [Video]) -> [Video] {
        var seen = Set<String>()
        return videos.filter {
            !$0.id.isEmpty && !$0.isShort && !$0.isUpcoming && seen.insert($0.id).inserted
        }
        .prefix(maxItems)
        .map { $0 }
    }

    /// Continue Watching items for the widget: skips empty IDs, Shorts, upcoming premieres,
    /// invalid progress and duplicates, capped at `maxContinueWatchingItems`.
    public static func widgetContinueWatching(
        from items: [ContinueWatchingItem],
        limit: Int = maxContinueWatchingItems
    ) -> [HomeWidgetSnapshot.Item] {
        let cappedLimit = min(max(limit, 0), maxContinueWatchingItems)
        guard cappedLimit > 0 else { return [] }
        var seen = Set<String>()
        return items.filter { item in
            let video = item.video
            return !video.id.isEmpty && !video.isShort && !video.isUpcoming
                && item.watchedFraction > 0 && item.watchedFraction < ContinueWatchingBuilder.nearEndFraction
                && seen.insert(video.id).inserted
        }
        .prefix(cappedLimit)
        .map { item in
            HomeWidgetSnapshot.Item(
                id: item.video.id, title: item.video.title, channelTitle: item.video.channelTitle,
                duration: item.video.duration, isLive: item.video.isLive,
                publishedAt: item.video.publishedAt, progress: item.watchedFraction)
        }
    }

    /// Drops items with missing/whitespace IDs, deduplicates by ID and applies `limit`.
    /// Used by the widget renderer so corrupt snapshots cannot produce duplicate tiles.
    public static func renderableItems(
        _ items: [HomeWidgetSnapshot.Item],
        limit: Int
    ) -> [HomeWidgetSnapshot.Item] {
        let cappedLimit = min(max(limit, 0), max(maxItems, maxContinueWatchingItems))
        guard cappedLimit > 0 else { return [] }
        var seen = Set<String>()
        return items.filter { item in
            guard !item.id.isEmpty else { return false }
            let trimmed = item.id.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed == item.id && seen.insert(item.id).inserted
        }
        .prefix(cappedLimit)
        .map { $0 }
    }

    /// Saves `videos` (already filtered by `widgetVideos`), optional Continue Watching items
    /// and their thumbnails. Returns false when nothing changed, so the caller can skip the
    /// widget reload.
    @discardableResult
    public func save(
        _ videos: [Video],
        continueWatching: [ContinueWatchingItem] = [],
        now: Date = Date(),
        fetch: @Sendable (URL) async throws -> Data = { try await URLSession.shared.data(from: $0).0 }
    ) async throws -> Bool {
        let items = videos.map { video in
            HomeWidgetSnapshot.Item(
                id: video.id, title: video.title, channelTitle: video.channelTitle,
                duration: video.duration, isLive: video.isLive, publishedAt: video.publishedAt)
        }
        let resumeItems = Self.widgetContinueWatching(from: continueWatching)
        let fm = FileManager.default
        if let current = load(), current.items == items, current.continueWatching == resumeItems,
            (items + resumeItems).allSatisfy({ fm.fileExists(atPath: thumbnailURL(for: $0.id).path) })
        {
            return false
        }

        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var pendingVideos = videos
        var seenVideoIDs = Set(videos.map(\.id))
        for item in resumeItems where seenVideoIDs.insert(item.id).inserted {
            if let sourceVideo = continueWatching.first(where: { $0.video.id == item.id })?.video {
                pendingVideos.append(sourceVideo)
            }
        }
        for video in pendingVideos where !fm.fileExists(atPath: thumbnailURL(for: video.id).path) {
            guard let source = video.thumbnailURL,
                let data = try? await fetch(source),
                let jpeg = Self.downscaledJPEG(data, maxWidth: Self.thumbnailWidth)
            else { continue }
            try? jpeg.write(to: thumbnailURL(for: video.id), options: .atomic)
        }

        let snapshot = HomeWidgetSnapshot(items: items, continueWatching: resumeItems, updatedAt: now)
        try JSONEncoder().encode(snapshot).write(to: snapshotURL, options: .atomic)
        removeStaleThumbnails(keeping: Set(items.map(\.id)).union(resumeItems.map(\.id)))
        return true
    }

    /// Removes the snapshot and thumbnails (sign-out).
    public func clear() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func removeStaleThumbnails(keeping ids: Set<String>) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for file in files where file.pathExtension == "jpg" {
            if !ids.contains(file.deletingPathExtension().lastPathComponent) {
                try? fm.removeItem(at: file)
            }
        }
    }

    /// YouTube's 4:3 thumbnails (hqdefault, sddefault) carry the 16:9 frame with black bars
    /// baked in above and below. The widget fills its tiles edge to edge, so keep only the
    /// centre 16:9 band.
    static func cropLetterbox(_ image: CGImage) -> CGImage {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        guard height > 0, abs(width / height - 4.0 / 3.0) < 0.02 else { return image }
        let band = (width * 9 / 16).rounded()
        let rect = CGRect(x: 0, y: ((height - band) / 2).rounded(), width: width, height: band)
        return image.cropping(to: rect) ?? image
    }

    /// Decodes `data` at reduced size and re-encodes it as JPEG. Widgets have a ~30 MB
    /// memory limit, so full-size thumbnails must not reach them.
    public static func downscaledJPEG(_ data: Data, maxWidth: CGFloat) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxWidth,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let image = cropLetterbox(thumbnail)
        let output = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(
            destination, image, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
