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
}
