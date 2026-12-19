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

    // MARK: - Local overrides (V2)
    //
    // Precedence, highest first:
    //   1. the user's per-video local override (`DeArrowLocalOverride`) — always
    //      applied when it carries a non-empty value, regardless of `enabled`,
    //      because it is an explicit on-device choice, not community data;
    //   2. the community DeArrow title/thumbnail — only when `enabled`;
    //   3. the original video title/thumbnail.
    //
    // These overloads are additive: the signatures above keep their exact
    // pre-V2 behaviour for inputs without a local override. Surfaces that do
    // not call these overloads (e.g. the TOS watch page / player chrome)
    // therefore stay community-only by design.

    /// The normalized local-override title, or `nil` when there is none.
    public static func localTitle(from override: DeArrowLocalOverride?) -> String? {
        DeArrowLocalOverride.normalizedTitle(override?.title)
    }

    /// The normalized local-override thumbnail URL, or `nil` when there is none.
    public static func thumbnailURL(override: DeArrowLocalOverride?) -> URL? {
        DeArrowLocalOverride.normalizedThumbnailURL(override?.thumbnailURL)
    }

    /// Local override title wins over community (when enabled), then original.
    public static func displayTitle(
        originalTitle: String,
        deArrowTitle: String?,
        localOverride: DeArrowLocalOverride?,
        enabled: Bool
    ) -> String {
        if let localTitle = localTitle(from: localOverride) { return localTitle }
        return displayTitle(originalTitle: originalTitle, deArrowTitle: deArrowTitle, enabled: enabled)
    }

    public static func displayTitle(
        originalTitle: String,
        branding: DeArrowService.BrandingInfo?,
        localOverride: DeArrowLocalOverride?,
        enabled: Bool
    ) -> String {
        displayTitle(
            originalTitle: originalTitle, deArrowTitle: branding?.title,
            localOverride: localOverride, enabled: enabled)
    }

    /// Local override thumbnail URL wins over the community timestamp URL
    /// (when enabled); `nil` when neither applies, so callers fall back to
    /// the video's own thumbnail chain.
    public static func thumbnailURL(
        videoId: String,
        timestamp: Double?,
        enabled: Bool,
        localOverride: DeArrowLocalOverride?
    ) -> URL? {
        if let localURL = thumbnailURL(override: localOverride) { return localURL }
        return thumbnailURL(videoId: videoId, timestamp: timestamp, enabled: enabled)
    }

    public static func thumbnailURL(
        videoId: String,
        branding: DeArrowService.BrandingInfo?,
        enabled: Bool,
        localOverride: DeArrowLocalOverride?
    ) -> URL? {
        thumbnailURL(
            videoId: videoId, timestamp: branding?.thumbnailTimestamp, enabled: enabled,
            localOverride: localOverride)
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
