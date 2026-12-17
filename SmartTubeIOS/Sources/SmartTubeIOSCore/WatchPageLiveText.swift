import Foundation

// MARK: - WatchPageLiveText
//
// Pure copy helpers used by the watch page title/meta row so live streams never
// show the VOD wording ("1.2K views") and upcoming streams can display their
// scheduled state consistently. Kept in Core so unit tests cover the wording
// without requiring a SwiftUI host.

public enum WatchPageLiveText {

    /// Formats the watch-page viewer line. Live streams use "watching", never
    /// "views"; resolved `/next` text such as "1,234 views" is normalised when a
    /// live signal is known from `LiveStreamInfo` or the feed `Video`.
    public static func viewerCountText(
        count: Int?,
        resolvedText: String?,
        fallbackText: String?,
        isLive: Bool
    ) -> String? {
        if let count {
            if isLive { return "\(Video.compactCount(count)) watching" }
            return "\(Video.compactCount(count)) \(count == 1 ? "view" : "views")"
        }
        if let resolved = resolvedText?.trimmingCharacters(in: .whitespacesAndNewlines), !resolved.isEmpty {
            return isLive ? liveWatchingText(resolved) : resolved
        }
        let fallback = fallbackText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !fallback.isEmpty else { return nil }
        return isLive ? liveWatchingText(fallback) : fallback
    }

    /// Replaces a standalone English "view"/"views" word with "watching".
    /// Non-English text is left untouched (YouTube's own live text is already
    /// localized in that case).
    public static func liveWatchingText(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"\bviews?\b"#, options: [.caseInsensitive]) else {
            return text
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "watching")
    }

    /// "UPCOMING" / "LIVE" badge copy kept in one place for tests and views.
    public static let liveBadgeText = "LIVE"
    public static let upcomingBadgeText = "UPCOMING"
}
