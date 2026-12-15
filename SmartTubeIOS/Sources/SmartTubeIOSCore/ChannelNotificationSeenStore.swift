import Foundation

// MARK: - ChannelNotificationSeenStore

/// Remembers which video IDs have already been seen per channel, so foreground
/// upload polls only notify about genuinely new uploads. Stored as JSON string
/// arrays in UserDefaults (most recent last, capped).
public enum ChannelNotificationSeenStore {

    private static let keyPrefix = "tufein.channelNotifications.seen."
    private static let maxStoredPerChannel = 100

    private static func key(for channelId: String) -> String { keyPrefix + channelId }

    /// IDs of feed entries that are not in `seen`, preserving feed order.
    public static func newVideoIDs(feedIDs: [String], seen: Set<String>) -> [String] {
        feedIDs.filter { !seen.contains($0) }
    }

    public static func hasBaseline(for channelId: String, defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key(for: channelId)) != nil
    }

    public static func seenIDs(for channelId: String, defaults: UserDefaults = .standard) -> Set<String> {
        guard let data = defaults.data(forKey: key(for: channelId)),
            let ids = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return Set(ids)
    }

    public static func markSeen(ids: [String], for channelId: String, defaults: UserDefaults = .standard) {
        guard !ids.isEmpty else { return }
        var combined = seenIDs(for: channelId, defaults: defaults)
        // Keep insertion order stable enough for capping: existing order is lost in a
        // Set, so recompute from the stored array.
        var ordered: [String] = []
        if let data = defaults.data(forKey: key(for: channelId)),
            let stored = try? JSONDecoder().decode([String].self, from: data)
        {
            ordered = stored
        }
        for id in ids where !combined.contains(id) {
            combined.insert(id)
            ordered.append(id)
        }
        if ordered.count > maxStoredPerChannel {
            ordered = Array(ordered.suffix(maxStoredPerChannel))
        }
        if let data = try? JSONEncoder().encode(ordered) {
            defaults.set(data, forKey: key(for: channelId))
        }
    }
}
