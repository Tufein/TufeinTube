import Foundation

// MARK: - DeArrowPresentation
//
// Pure display helpers for community DeArrow titles/thumbnails. Keeps the
// enabled/disabled fallback rules in one place so TOS and AVPlayer surfaces
// render the same values without duplicating URL/title logic.

public enum DeArrowPresentation {

    /// Community title when enabled and non-empty, otherwise the original title.
    public static func displayTitle(
        originalTitle: String,
        deArrowTitle: String?,
        enabled: Bool
    ) -> String {
        guard enabled, let deArrowTitle, !deArrowTitle.isEmpty else { return originalTitle }
        return deArrowTitle
    }

    /// Community thumbnail URL for `timestamp`. Returns nil when disabled or unavailable.
    public static func thumbnailURL(
        videoId: String,
        timestamp: Double?,
        enabled: Bool
    ) -> URL? {
        guard enabled, !videoId.isEmpty, let timestamp, timestamp.isFinite, timestamp >= 0 else { return nil }
        return URL(string: "https://i.ytimg.com/vi/\(videoId)/\(Int(timestamp)).jpg")
    }

    public static func displayTitle(
        originalTitle: String,
        branding: DeArrowService.BrandingInfo?,
        enabled: Bool
    ) -> String {
        displayTitle(originalTitle: originalTitle, deArrowTitle: branding?.title, enabled: enabled)
    }

    public static func thumbnailURL(
        videoId: String,
        branding: DeArrowService.BrandingInfo?,
        enabled: Bool
    ) -> URL? {
        thumbnailURL(videoId: videoId, timestamp: branding?.thumbnailTimestamp, enabled: enabled)
    }

    /// Returns a copy of `video` with cached DeArrow branding fields attached.
    /// No network access — callers pass cache-backed branding or nil.
    public static func applying(
        _ branding: DeArrowService.BrandingInfo?,
        to video: Video
    ) -> Video {
        guard let branding, !branding.isEmpty else { return video }
        var updated = video
        updated.deArrowTitle = branding.title
        updated.deArrowThumbnailTimestamp = branding.thumbnailTimestamp
        return updated
    }
}
