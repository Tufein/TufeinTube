import Foundation

// MARK: - ContentFilterPolicy
//
// VX-02: pure value type that decides whether a video should be hidden from
// feeds/related lists. Shared by Home, Browse, Search, Library, Channel,
// Playlist, RSS, Shorts shelves and the TOS watch page's related list.
//
// Rules:
//   - Blocked channels (`blockedChannels`, populated by "Don't Recommend
//     Channel") are always hidden, matched by channelId and — as a fallback for
//     surfaces that omit channelId, such as RSS entries — by normalised channel
//     title. This makes the existing context-menu action stick across refreshes.
//   - Safe mode hides live streams (`isLive`); it is a dedicated toggle and is
//     never gated by the keyword-filter master switch.
//   - Keyword filters are active only while `contentFiltersEnabled` is on.
//     Keywords are matched case- and diacritic-insensitively against title,
//     channel title and description; whitespace-only keywords are ignored.

public struct ContentFilterPolicy: Sendable, Equatable {
    public let keywords: [String]
    public let blockedChannelIds: Set<String>
    public let blockedChannelTitles: Set<String>
    public let safeModeEnabled: Bool
    public let contentFiltersEnabled: Bool

    public init(
        contentFiltersEnabled: Bool,
        blockedKeywords: [String],
        blockedChannels: [String: String],
        safeModeEnabled: Bool
    ) {
        self.contentFiltersEnabled = contentFiltersEnabled
        self.keywords = blockedKeywords.compactMap { keyword in
            let normalized = Self.normalize(keyword)
            return normalized.isEmpty ? nil : normalized
        }
        self.blockedChannelIds = Set(blockedChannels.keys.filter { !$0.isEmpty })
        self.blockedChannelTitles = Set(
            blockedChannels.values.compactMap { title in
                let normalized = Self.normalize(title)
                return normalized.isEmpty ? nil : normalized
            })
        self.safeModeEnabled = safeModeEnabled
    }

    public init(settings: AppSettings) {
        self.init(
            contentFiltersEnabled: settings.contentFiltersEnabled,
            blockedKeywords: settings.blockedKeywords,
            blockedChannels: settings.blockedChannels,
            safeModeEnabled: settings.safeModeEnabled)
    }

    public static let inactive = ContentFilterPolicy(
        contentFiltersEnabled: false,
        blockedKeywords: [],
        blockedChannels: [:],
        safeModeEnabled: false
    )

    /// True when at least one filter rule can hide something.
    public var hasActiveRules: Bool {
        !keywords.isEmpty || !blockedChannelIds.isEmpty || !blockedChannelTitles.isEmpty || safeModeEnabled
    }

    /// True when `video` should be hidden under this policy.
    public func shouldHide(_ video: Video) -> Bool {
        if let channelId = video.channelId, !channelId.isEmpty, blockedChannelIds.contains(channelId) {
            return true
        }
        if !blockedChannelTitles.isEmpty {
            let normalizedChannel = Self.normalize(video.channelTitle)
            if !normalizedChannel.isEmpty, blockedChannelTitles.contains(normalizedChannel) {
                return true
            }
        }
        if safeModeEnabled, video.isLive {
            return true
        }
        guard contentFiltersEnabled, !keywords.isEmpty else { return false }
        return matchesKeyword(in: video)
    }

    public func filter(_ videos: [Video]) -> [Video] {
        guard hasActiveRules else { return videos }
        return videos.filter { !shouldHide($0) }
    }

    /// Case- and diacritic-insensitive substring match across title, channel
    /// title and description. Inactive when `contentFiltersEnabled` is off.
    public func matchesKeyword(in video: Video) -> Bool {
        guard contentFiltersEnabled, !keywords.isEmpty else { return false }
        let haystack = [
            Self.normalize(video.title),
            Self.normalize(video.channelTitle),
            Self.normalize(video.description ?? ""),
        ].joined(separator: "\n")
        return keywords.contains { haystack.contains($0) }
    }

    /// Normalises text for keyword comparison: lowercased, diacritic/width
    /// folded, whitespace collapsed and trimmed.
    public static func normalize(_ text: String) -> String {
        let folded = text.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX"))
        return
            folded
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
