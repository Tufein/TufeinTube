import Foundation

// MARK: - SmartTubeURLScheme (#84)
//
// Parses the app's own `smarttube://` URL scheme, used by the Share Extension
// (`smarttube://video/VIDEO_ID`) and by hand-built links from Shortcuts/browser address
// bars using YouTube's own watch-URL query param shape (`smarttube://watch?v=VIDEO_ID`).
// Pulled out of AppEntry.swift's handleOpenURL (a different module, not covered by
// `swift test`) so this parsing has real unit coverage.

public enum SmartTubeURLScheme {
    /// Returns the video ID encoded in `url`, or `nil` if `url` isn't a recognized
    /// `smarttube://` video link.
    public static func videoID(from url: URL) -> String? {
        guard url.scheme?.lowercased() == "smarttube" else { return nil }
        let videoID: String?
        switch url.host?.lowercased() {
        case "video":
            videoID = url.pathComponents.filter { $0 != "/" }.first
        case "watch":
            videoID =
                URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "v" })?.value
        default:
            videoID = nil
        }
        guard let videoID, !videoID.isEmpty else { return nil }
        return videoID
    }
}

// MARK: - Routes (App Intents, Spotlight, Share Extension)
//
// Everything Siri / Shortcuts / Spotlight / the Share Extension can ask the app to do, as
// `smarttube://` URLs so the app has a single entry point (AppEntry.handleOpenURL) for all
// of them:
//   smarttube://video/ID, smarttube://watch?v=ID   play a video
//   smarttube://search?q=TEXT                      search
//   smarttube://section/TYPE                       open a Home section (BrowseSection.SectionType)
//   smarttube://play/watchlater                    play the first Watch Later video
//   smarttube://play/continue                      resume the last watched video
//   smarttube://channel/ID                         open a channel
//   smarttube://watchlater/add?v=ID                add a video to Watch Later
//   smarttube://queue/add?v=ID                     append a video to the Current Queue
//   smarttube://rss/add?url=URL                    add a YouTube RSS feed
//
// The action routes carry their payload in the URL so the Share Extension and App Intents
// keep working when the optional App Group container is unavailable.

public enum SmartTubeRoute: Equatable, Sendable {
    case video(id: String)
    case search(query: String)
    case section(BrowseSection.SectionType)
    case playWatchLater
    case continueWatching
    case channel(id: String)
    case addToWatchLater(id: String)
    case addToQueue(id: String)
    case addRSSFeed(url: URL)

    public init?(url: URL) {
        if let id = SmartTubeURLScheme.videoID(from: url) {
            self = .video(id: id)
            return
        }
        guard url.scheme?.lowercased() == "smarttube" else { return nil }
        let first = url.pathComponents.first { $0 != "/" }
        switch url.host?.lowercased() {
        case "search":
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "q" }?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let query, !query.isEmpty else { return nil }
            self = .search(query: query)
        case "section":
            guard let raw = first, let type = BrowseSection.SectionType(rawValue: raw) else { return nil }
            self = .section(type)
        case "play":
            switch first?.lowercased() {
            case "watchlater": self = .playWatchLater
            case "continue": self = .continueWatching
            default: return nil
            }
        case "channel":
            guard let id = first, !id.isEmpty else { return nil }
            self = .channel(id: id)
        case "watchlater":
            guard first?.lowercased() == "add",
                let id = Self.validatedVideoID(Self.queryValue(named: "v", in: url))
            else { return nil }
            self = .addToWatchLater(id: id)
        case "queue":
            guard first?.lowercased() == "add",
                let id = Self.validatedVideoID(Self.queryValue(named: "v", in: url))
            else { return nil }
            self = .addToQueue(id: id)
        case "rss":
            guard first?.lowercased() == "add",
                let feedURL = Self.validatedRSSFeedURL(Self.queryValue(named: "url", in: url))
            else { return nil }
            self = .addRSSFeed(url: feedURL)
        default:
            return nil
        }
    }

    public var url: URL {
        var components = URLComponents()
        components.scheme = "smarttube"
        switch self {
        case .video(let id):
            components.host = "video"
            components.path = "/\(id)"
        case .search(let query):
            components.host = "search"
            components.queryItems = [URLQueryItem(name: "q", value: query)]
        case .section(let type):
            components.host = "section"
            components.path = "/\(type.rawValue)"
        case .playWatchLater:
            components.host = "play"
            components.path = "/watchlater"
        case .continueWatching:
            components.host = "play"
            components.path = "/continue"
        case .channel(let id):
            components.host = "channel"
            components.path = "/\(id)"
        case .addToWatchLater(let id):
            components.host = "watchlater"
            components.path = "/add"
            components.queryItems = [URLQueryItem(name: "v", value: id)]
        case .addToQueue(let id):
            components.host = "queue"
            components.path = "/add"
            components.queryItems = [URLQueryItem(name: "v", value: id)]
        case .addRSSFeed(let url):
            components.host = "rss"
            components.path = "/add"
            components.queryItems = [URLQueryItem(name: "url", value: url.absoluteString)]
        }
        return components.url!
    }

    // MARK: - Query validation

    private static func queryValue(named name: String, in url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == name })?.value
    }

    private static func validatedVideoID(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 128 else { return nil }
        let disallowed = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        guard trimmed.unicodeScalars.allSatisfy({ !disallowed.contains($0) }) else { return nil }
        return trimmed
    }

    /// Accepts only absolute http(s) feed URLs with a host, so a custom-scheme link cannot
    /// inject `file:`/`javascript:` or malformed values into the RSS feed store.
    private static func validatedRSSFeedURL(_ raw: String?) -> URL? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 4096,
            let url = URL(string: trimmed),
            let scheme = url.scheme?.lowercased(),
            scheme == "https" || scheme == "http",
            let host = url.host, !host.isEmpty
        else { return nil }
        return url
    }
}

// MARK: - Spotlight item identifiers
//
// Spotlight results are indexed under unique identifiers (`video:ID`, `channel:ID`,
// `watchlater:ID`, `queue:ID`, `continue:ID`) that map back to a SmartTubeRoute when tapped.

public enum SpotlightRouteIdentifier {
    /// Identifier for a Continue Watching result. Tapping it plays that specific video
    /// (resuming from its saved position) via the `.video` route — deliberately not the
    /// parameter-less `.continueWatching` route, which would always resume only the most
    /// recently watched video regardless of which result was tapped.
    public static func continueWatchingIdentifier(forVideoID videoID: String) -> String {
        "continue:\(videoID)"
    }

    public static func route(for identifier: String) -> SmartTubeRoute? {
        let parts = identifier.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, !parts[1].isEmpty else { return nil }
        let value = parts[1]
        let disallowed = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        guard value.unicodeScalars.allSatisfy({ !disallowed.contains($0) }) else { return nil }
        switch parts[0] {
        case "video", "watchlater", "queue", "continue": return .video(id: value)
        case "channel": return .channel(id: value)
        default: return nil
        }
    }
}
