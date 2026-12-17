import Foundation

// MARK: - SharedAppGroup
//
// Single source of truth for the App Group identifier and the UserDefaults keys
// shared by the app, the Share Extension, the Safari Extension and the widget.
// Note: the `com.apple.security.application-groups` entitlement is intentionally
// NOT enabled in this fork's Personal Team configuration (those provisioning
// profiles lack the App Groups capability and device builds must stay green).
// Callers therefore treat the shared container as optional and fall back to
// URL schemes / in-app state when `defaults` is nil.

public enum SharedAppGroup {
    public static let identifier = "group.com.void.smarttube"

    public enum PendingKey {
        public static let videoID = "pendingVideoID"
        public static let watchLaterVideoID = "pendingWatchLaterVideoID"
        public static let queueVideoID = "pendingQueueVideoID"
        public static let rssFeedURL = "pendingRSSFeedURL"
    }

    /// Shared UserDefaults in the App Group container, or nil when the entitlement is missing.
    public static var defaults: UserDefaults? {
        UserDefaults(suiteName: identifier)
    }

    /// Stores a pending value in the App Group container when available, otherwise
    /// in the provided fallback defaults (normally `.standard`).
    public static func storePendingValue(
        _ value: String,
        forKey key: String,
        appGroupDefaults: UserDefaults? = SharedAppGroup.defaults,
        fallbackDefaults: UserDefaults = .standard
    ) {
        let defaults = appGroupDefaults ?? fallbackDefaults
        defaults.set(value, forKey: key)
        defaults.synchronize()
    }

    /// Consumes a pending value, removing the key from both the App Group container
    /// and the fallback store before returning it so a cold-start tap cannot be
    /// replayed / double-opened. Prefers the App Group value when both exist.
    public static func consumePendingValue(
        forKey key: String,
        appGroupDefaults: UserDefaults? = SharedAppGroup.defaults,
        fallbackDefaults: UserDefaults = .standard
    ) -> String? {
        func clean(_ raw: String?) -> String? {
            guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                !trimmed.isEmpty
            else { return nil }
            return trimmed
        }
        let groupValue = clean(appGroupDefaults?.string(forKey: key))
        let fallbackValue = clean(fallbackDefaults.string(forKey: key))
        appGroupDefaults?.removeObject(forKey: key)
        appGroupDefaults?.synchronize()
        fallbackDefaults.removeObject(forKey: key)
        fallbackDefaults.synchronize()
        return groupValue ?? fallbackValue
    }

    /// Clears a pending value from both stores (e.g. after opening the video).
    public static func clearPendingValue(
        forKey key: String,
        appGroupDefaults: UserDefaults? = SharedAppGroup.defaults,
        fallbackDefaults: UserDefaults = .standard
    ) {
        appGroupDefaults?.removeObject(forKey: key)
        appGroupDefaults?.synchronize()
        fallbackDefaults.removeObject(forKey: key)
        fallbackDefaults.synchronize()
    }
}
