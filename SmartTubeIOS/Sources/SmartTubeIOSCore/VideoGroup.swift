import Foundation

// MARK: - VideoGroup

/// A named collection of videos that maps to an Android `VideoGroup`.
public struct VideoGroup: Identifiable, Sendable {
    public let id: UUID
    public var title: String?
    public var videos: [Video]
    public var nextPageToken: String?
    public var action: Action
    /// How this group should be laid out in the UI.
    /// `.row` renders as a horizontal scrolling shelf (home feed rows);
    /// `.grid` renders as the default adaptive vertical grid.
    public var layout: Layout
    /// Optional playlist header metadata parsed from a playlist `/browse`
    /// response (title/description/count/cover/owner). Nil for non-playlist groups.
    public var playlistDetails: PlaylistDetails?

    public enum Action: Sendable {
        case append
        case replace
        case remove
        case prepend
    }

    public enum Layout: Sendable {
        case grid
        case row
    }

    public init(
        id: UUID = UUID(),
        title: String? = nil,
        videos: [Video] = [],
        nextPageToken: String? = nil,
        action: Action = .replace,
        layout: Layout = .grid,
        playlistDetails: PlaylistDetails? = nil
    ) {
        self.id = id
        self.title = title
        self.videos = videos
        self.nextPageToken = nextPageToken
        self.action = action
        self.layout = layout
        self.playlistDetails = playlistDetails
    }
}

// MARK: - BrowseSection

/// Represents a tab/section shown in the main browse screen (mirrors Android `BrowseSection`).
public struct BrowseSection: Identifiable, Hashable, Sendable {
    public let id: String
    public var title: String
    public var type: SectionType

    public enum SectionType: String, CaseIterable, Codable, Sendable {
        case home = "home"
        case recommended = "recommended"
        case subscriptions = "subscriptions"
        case history = "history"
        case playlists = "playlists"
        case channels = "channels"
        case shorts = "shorts"
        case music = "music"
        case news = "news"
        case gaming = "gaming"
        case live = "live"
        case sports = "sports"
        case watchLater = "watchLater"
        case settings = "settings"

        /// Canonical display title — single source of truth used by defaultSections,
        /// allSections, and any code that needs a localised label for a section type.
        public var defaultTitle: String {
            switch self {
            case .home: return "Home"
            case .recommended: return "Recommended"
            case .subscriptions: return "Subscriptions"
            case .history: return "History"
            case .playlists: return "Playlists"
            case .channels: return "Channels"
            case .shorts: return "Shorts"
            case .music: return "Music"
            case .news: return "News"
            case .gaming: return "Gaming"
            case .live: return "Live"
            case .sports: return "Sports"
            case .watchLater: return "Watch Later"
            case .settings: return "Settings"
            }
        }
    }

    public init(id: String, title: String, type: SectionType) {
        self.id = id
        self.title = title
        self.type = type
    }

    /// Convenience: creates a section whose id and title are derived from the type.
    public init(type: SectionType) {
        self.id = type.rawValue
        self.title = type.defaultTitle
        self.type = type
    }

    public static let defaultSections: [BrowseSection] = [
        BrowseSection(type: .home),
        BrowseSection(type: .subscriptions),
        BrowseSection(type: .history),
        BrowseSection(type: .playlists),
        BrowseSection(type: .channels),
    ]

    /// All known sections including extended categories (music, gaming, etc.).
    public static let allSections: [BrowseSection] =
        defaultSections + [
            BrowseSection(type: .recommended),
            BrowseSection(type: .shorts),
            BrowseSection(type: .music),
            BrowseSection(type: .gaming),
            BrowseSection(type: .news),
            BrowseSection(type: .live),
            BrowseSection(type: .sports),
            BrowseSection(type: .watchLater),
        ]
}

// MARK: - SearchResult

public struct SearchResult: Identifiable, Sendable {
    public let id: UUID
    public var videos: [Video]
    public var query: String
    public var nextPageToken: String?

    public init(id: UUID = UUID(), videos: [Video] = [], query: String, nextPageToken: String? = nil) {
        self.id = id
        self.videos = videos
        self.query = query
        self.nextPageToken = nextPageToken
    }
}

// MARK: - ChannelLink

/// External link shown on a channel's About tab (website, social profile, …).
public struct ChannelLink: Hashable, Codable, Sendable, Identifiable {
    public let title: String
    public let url: URL

    public var id: String { "\(url.absoluteString)|\(title)" }

    public init(title: String, url: URL) {
        self.title = title
        self.url = url
    }
}

// MARK: - Channel

public struct Channel: Identifiable, Hashable, Codable, Sendable {
    public let id: String  // channelId
    public var title: String
    public var description: String?
    public var thumbnailURL: URL?
    public var subscriberCount: String?
    /// Display string from YouTube (e.g. "445 videos"), shown next to the subscriber count.
    public var videoCount: String?
    /// Channel handle including the leading "@" (e.g. "@RickAstleyYT").
    public var handle: String?
    public var isSubscribed: Bool
    /// Optional channel banner image (c4TabbedHeaderRenderer.banner or pageHeaderViewModel.banner).
    public var bannerURL: URL?
    /// External links from the About tab (`aboutChannelViewModel.links`).
    public var links: [ChannelLink]
    /// About-tab "Joined …" metadata.
    public var joinedDateText: String?
    /// About-tab lifetime channel views text (e.g. "123,456,789 views").
    public var channelViewCountText: String?
    /// About-tab country/region string when YouTube provides one.
    public var country: String?

    public init(
        id: String,
        title: String,
        description: String? = nil,
        thumbnailURL: URL? = nil,
        subscriberCount: String? = nil,
        videoCount: String? = nil,
        handle: String? = nil,
        isSubscribed: Bool = false,
        bannerURL: URL? = nil,
        links: [ChannelLink] = [],
        joinedDateText: String? = nil,
        channelViewCountText: String? = nil,
        country: String? = nil
    ) {
        self.id = id
        self.title = title
        self.description = description
        self.thumbnailURL = thumbnailURL
        self.subscriberCount = subscriberCount
        self.videoCount = videoCount
        self.handle = handle
        self.isSubscribed = isSubscribed
        self.bannerURL = bannerURL
        self.links = links
        self.joinedDateText = joinedDateText
        self.channelViewCountText = channelViewCountText
        self.country = country
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, description, thumbnailURL, subscriberCount, videoCount, handle, isSubscribed
        case bannerURL, links, joinedDateText, channelViewCountText, country
    }

    /// Tolerant decoding so older persisted/synced channels missing the optional
    /// banner/links/About keys still decode instead of resetting the whole value.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        thumbnailURL = try container.decodeIfPresent(URL.self, forKey: .thumbnailURL)
        subscriberCount = try container.decodeIfPresent(String.self, forKey: .subscriberCount)
        videoCount = try container.decodeIfPresent(String.self, forKey: .videoCount)
        handle = try container.decodeIfPresent(String.self, forKey: .handle)
        isSubscribed = try container.decodeIfPresent(Bool.self, forKey: .isSubscribed) ?? false
        bannerURL = try container.decodeIfPresent(URL.self, forKey: .bannerURL)
        links = try container.decodeIfPresent([ChannelLink].self, forKey: .links) ?? []
        joinedDateText = try container.decodeIfPresent(String.self, forKey: .joinedDateText)
        channelViewCountText = try container.decodeIfPresent(String.self, forKey: .channelViewCountText)
        country = try container.decodeIfPresent(String.self, forKey: .country)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encodeIfPresent(thumbnailURL, forKey: .thumbnailURL)
        try container.encodeIfPresent(subscriberCount, forKey: .subscriberCount)
        try container.encodeIfPresent(videoCount, forKey: .videoCount)
        try container.encodeIfPresent(handle, forKey: .handle)
        try container.encode(isSubscribed, forKey: .isSubscribed)
        try container.encodeIfPresent(bannerURL, forKey: .bannerURL)
        if !links.isEmpty { try container.encode(links, forKey: .links) }
        try container.encodeIfPresent(joinedDateText, forKey: .joinedDateText)
        try container.encodeIfPresent(channelViewCountText, forKey: .channelViewCountText)
        try container.encodeIfPresent(country, forKey: .country)
    }

    /// "4.57M subscribers · 445 videos" for channel headers and list rows.
    public var statsLine: String? {
        let parts = [subscriberCount, videoCount]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// MARK: - PlaylistDetails

/// Optional header metadata parsed from a playlist `/browse` response.
/// Every field is optional because YouTube has returned several playlist header
/// shapes over time (`playlistHeaderRenderer`, `pageHeaderRenderer`, metadata).
public struct PlaylistDetails: Equatable, Sendable {
    public var title: String?
    public var description: String?
    public var videoCount: Int?
    public var thumbnailURL: URL?
    public var ownerName: String?
    public var viewCountText: String?

    public init(
        title: String? = nil,
        description: String? = nil,
        videoCount: Int? = nil,
        thumbnailURL: URL? = nil,
        ownerName: String? = nil,
        viewCountText: String? = nil
    ) {
        self.title = title
        self.description = description
        self.videoCount = videoCount
        self.thumbnailURL = thumbnailURL
        self.ownerName = ownerName
        self.viewCountText = viewCountText
    }

    /// Merges paged header metadata, preferring non-nil fields from `other`.
    public func merging(_ other: PlaylistDetails) -> PlaylistDetails {
        PlaylistDetails(
            title: other.title ?? title,
            description: other.description ?? description,
            videoCount: other.videoCount ?? videoCount,
            thumbnailURL: other.thumbnailURL ?? thumbnailURL,
            ownerName: other.ownerName ?? ownerName,
            viewCountText: other.viewCountText ?? viewCountText
        )
    }
}

// MARK: - PlaylistInfo

public struct PlaylistInfo: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var title: String
    public var videoCount: Int?
    public var thumbnailURL: URL?
    public var description: String?

    public init(
        id: String,
        title: String,
        videoCount: Int? = nil,
        thumbnailURL: URL? = nil,
        description: String? = nil
    ) {
        self.id = id
        self.title = title
        self.videoCount = videoCount
        self.thumbnailURL = thumbnailURL
        self.description = description
    }
}

// MARK: - VideoFormat

public struct VideoFormat: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var label: String
    public var width: Int
    public var height: Int
    public var fps: Int
    public var mimeType: String
    public var url: URL?
    public var bitrate: Int?
    /// Total payload size in bytes when the player response carried a
    /// usable `contentLength` (V5). `nil` when absent/malformed — callers
    /// (e.g. the download format picker) show no size rather than guessing.
    public var contentLength: Int64?
    /// Approximate stream duration in milliseconds from the payload's
    /// `approxDurationMs`, when present and usable; otherwise `nil`.
    public var approxDurationMs: Int64?

    public init(
        id: UUID = UUID(), label: String, width: Int, height: Int, fps: Int, mimeType: String, url: URL? = nil,
        bitrate: Int? = nil, contentLength: Int64? = nil, approxDurationMs: Int64? = nil
    ) {
        self.id = id
        self.label = label
        self.width = width
        self.height = height
        self.fps = fps
        self.mimeType = mimeType
        self.url = url
        self.bitrate = bitrate
        self.contentLength = contentLength
        self.approxDurationMs = approxDurationMs
    }

    public var qualityLabel: String { "\(height)p\(fps > 30 ? "\(fps)" : "")" }

    /// Short human-readable codec identifier derived from `mimeType`, e.g. "H.264", "VP9", "AV1".
    public var codecShortLabel: String {
        if mimeType.contains("avc1") { return "H.264" }
        if mimeType.contains("vp09") { return "VP9" }
        if mimeType.contains("av01") { return "AV1" }
        if mimeType.contains("hvc1") || mimeType.contains("hev1") { return "HEVC" }
        if mimeType.contains("mp4") { return "mp4" }
        if mimeType.contains("webm") { return "webm" }
        return ""
    }
}

// MARK: - SponsorSegment

/// A SponsorBlock segment within a video.
public struct SponsorSegment: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var start: TimeInterval
    public var end: TimeInterval
    public var category: Category
    /// The SponsorBlock API's own segment identifier (its `"UUID"` field) — an
    /// arbitrary string, not a Swift `UUID`, so it's kept separate from `id` (which
    /// is just a local SwiftUI-identity token, `Identifiable`-generated per fetch).
    /// `nil` for segments not sourced from a live API response (e.g. UI-test-injected
    /// synthetic segments). Required by `SponsorBlockService.reportIncorrect(uuid:)`
    /// (#67) — voting on a segment needs the API's own identifier, not ours.
    public var apiUUID: String?

    public enum Category: String, Codable, CaseIterable, Sendable {
        case sponsor = "sponsor"
        case selfPromo = "selfpromo"
        case interaction = "interaction"
        case intro = "intro"
        case outro = "outro"
        case preview = "preview"
        case filler = "filler"
        case musicOfftopic = "music_offtopic"
        case poiHighlight = "poi_highlight"
    }

    public init(id: UUID = UUID(), start: TimeInterval, end: TimeInterval, category: Category, apiUUID: String? = nil) {
        self.id = id
        self.start = start
        self.end = end
        self.category = category
        self.apiUUID = apiUUID
    }
}
