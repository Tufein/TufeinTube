import Foundation

// MARK: - SharedAppGroup
//
// Single source of truth for the App Group identifier and the UserDefaults keys
// shared by the app, the Share Extension, the Safari Extension and the widget.
// Keep this value in sync with the `com.apple.security.application-groups`
// entitlements of every target that touches the shared container.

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
