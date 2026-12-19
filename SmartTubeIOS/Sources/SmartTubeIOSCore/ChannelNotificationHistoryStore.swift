import Foundation

// MARK: - ChannelNotificationHistoryEntry

/// One recorded channel-upload notification: the video/channel it pointed at,
/// the display title shown, and when the notification was scheduled. `isRead`
/// flips when the user opens the history entry (or prunes it via `pruneRead`).
public struct ChannelNotificationHistoryEntry: Codable, Hashable, Sendable, Identifiable {
    public let videoId: String
    public let channelId: String
    public let channelTitle: String
    public let title: String
    public let date: Date
    public var isRead: Bool

    public var id: String { videoId }

    public init(
        videoId: String,
        channelId: String,
        channelTitle: String,
        title: String,
        date: Date,
        isRead: Bool = false
    ) {
        self.videoId = videoId
        self.channelId = channelId
        self.channelTitle = channelTitle
        self.title = title
        self.date = date
        self.isRead = isRead
    }
}

// MARK: - ChannelNotificationHistoryStore

/// In-app history of recent upload notifications, most recent first and capped
/// at `maxEntries`. Mirrors `ChannelNotificationSeenStore`: a stateless enum
/// over UserDefaults JSON with an injectable defaults instance, so tests pass
/// an isolated suite and never touch shared state.
public enum ChannelNotificationHistoryStore {

    public static let defaultsKey = "tufein.channelNotifications.history"
    public static let maxEntries = 100

    /// Stored entries, newest first. Corrupt/legacy payloads decode to empty;
    /// blank video IDs are dropped and duplicates keep their first occurrence.
    public static func entries(defaults: UserDefaults = .standard) -> [ChannelNotificationHistoryEntry] {
        guard let data = defaults.data(forKey: defaultsKey),
            let decoded = try? JSONDecoder().decode([ChannelNotificationHistoryEntry].self, from: data)
        else { return [] }
        var seen = Set<String>()
        var cleaned: [ChannelNotificationHistoryEntry] = []
        for entry in decoded {
            let videoId = entry.videoId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !videoId.isEmpty, seen.insert(videoId).inserted else { continue }
            cleaned.append(
                ChannelNotificationHistoryEntry(
                    videoId: videoId,
                    channelId: entry.channelId.trimmingCharacters(in: .whitespacesAndNewlines),
                    channelTitle: entry.channelTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                    title: entry.title.trimmingCharacters(in: .whitespacesAndNewlines),
                    date: entry.date,
                    isRead: entry.isRead
                ))
            if cleaned.count == maxEntries { break }
        }
        return cleaned
    }

    /// Records a scheduled notification. Deduplicated by `videoId`: re-recording
    /// replaces the stored entry (newest date wins the front) while preserving a
    /// read flag already earned. Blank video IDs are ignored.
    public static func record(_ entry: ChannelNotificationHistoryEntry, defaults: UserDefaults = .standard) {
        let videoId = entry.videoId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !videoId.isEmpty else { return }
        let channelId = entry.channelId.trimmingCharacters(in: .whitespacesAndNewlines)
        let channelTitle = entry.channelTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        var cleaned = ChannelNotificationHistoryEntry(
            videoId: videoId,
            channelId: channelId,
            channelTitle: channelTitle.isEmpty ? channelId : channelTitle,
            title: entry.title.trimmingCharacters(in: .whitespacesAndNewlines),
            date: entry.date,
            isRead: entry.isRead
        )
        var all = entries(defaults: defaults)
        if let existingIndex = all.firstIndex(where: { $0.videoId == videoId }) {
            cleaned.isRead = cleaned.isRead || all[existingIndex].isRead
            all.remove(at: existingIndex)
        }
        all.append(cleaned)
        // Stable sort keeps same-instant recordings (one poll scheduling several
        // notifications) in the order they were scheduled.
        all.sort { $0.date > $1.date }
        save(Array(all.prefix(maxEntries)), defaults: defaults)
    }

    /// Convenience for callers that only have the payload fields at hand.
    public static func record(
        videoId: String,
        channelId: String,
        channelTitle: String,
        title: String,
        date: Date,
        defaults: UserDefaults = .standard
    ) {
        record(
            ChannelNotificationHistoryEntry(
                videoId: videoId, channelId: channelId, channelTitle: channelTitle,
                title: title, date: date),
            defaults: defaults)
    }

    /// Marks one entry read. Returns false when no such entry exists.
    @discardableResult
    public static func markRead(videoId: String, defaults: UserDefaults = .standard) -> Bool {
        var all = entries(defaults: defaults)
        guard let index = all.firstIndex(where: { $0.videoId == videoId }), !all[index].isRead else {
            return all.contains { $0.videoId == videoId }
        }
        all[index].isRead = true
        save(all, defaults: defaults)
        return true
    }

    /// Removes every entry that has been marked read.
    public static func pruneRead(defaults: UserDefaults = .standard) {
        save(entries(defaults: defaults).filter { !$0.isRead }, defaults: defaults)
    }

    /// Removes a single entry. Returns false when no such entry exists.
    @discardableResult
    public static func remove(videoId: String, defaults: UserDefaults = .standard) -> Bool {
        let all = entries(defaults: defaults)
        let kept = all.filter { $0.videoId != videoId }
        guard kept.count != all.count else { return false }
        save(kept, defaults: defaults)
        return true
    }

    public static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: defaultsKey)
    }

    private static func save(_ entries: [ChannelNotificationHistoryEntry], defaults: UserDefaults) {
        guard !entries.isEmpty else {
            defaults.removeObject(forKey: defaultsKey)
            return
        }
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: defaultsKey)
        }
    }
}
