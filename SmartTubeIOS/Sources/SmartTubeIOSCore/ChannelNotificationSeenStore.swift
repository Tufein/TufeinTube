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

    // MARK: Per-channel mute

    private static let mutedKey = "tufein.channelNotifications.muted"

    public static func mutedChannelIDs(defaults: UserDefaults = .standard) -> Set<String> {
        guard let data = defaults.data(forKey: mutedKey),
            let ids = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return Set(ids)
    }

    public static func isMuted(_ channelId: String, defaults: UserDefaults = .standard) -> Bool {
        mutedChannelIDs(defaults: defaults).contains(channelId)
    }

    public static func setMuted(_ muted: Bool, channelId: String, defaults: UserDefaults = .standard) {
        var ids = mutedChannelIDs(defaults: defaults)
        if muted { ids.insert(channelId) } else { ids.remove(channelId) }
        if let data = try? JSONEncoder().encode(Array(ids).sorted()) {
            defaults.set(data, forKey: mutedKey)
        }
    }

    // MARK: Unread badge count

    private static let unreadKey = "tufein.channelNotifications.unreadCount"

    public static func unreadCount(defaults: UserDefaults = .standard) -> Int {
        defaults.integer(forKey: unreadKey)
    }

    public static func addUnread(_ increment: Int, defaults: UserDefaults = .standard) {
        defaults.set(unreadCount(defaults: defaults) + max(0, increment), forKey: unreadKey)
    }

    public static func resetUnread(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: unreadKey)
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
