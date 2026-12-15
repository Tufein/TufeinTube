import Foundation
import SmartTubeIOSCore
import os

#if canImport(UserNotifications)
import UserNotifications
#endif

private let notificationLog = Logger(subsystem: "com.void.smarttube.app", category: "ChannelNotifications")

// MARK: - ChannelNotificationService

/// Foreground-only upload notifications: while the app is active, polls the public
/// RSS feeds of subscribed/followed channels and posts a local notification for
/// videos that were not seen in a previous poll. No background fetch/push involved.
public enum ChannelNotificationService {

    private static let lastPollKey = "tufein.channelNotifications.lastPollAt"
    private static let throttleInterval: TimeInterval = 15 * 60
    private static let maxChannelsPerPoll = 25
    private static let maxNotificationsPerChannel = 3

    /// Asks for notification permission when the user enables the feature.
    public static func requestAuthorizationIfNeeded() async {
        #if canImport(UserNotifications)
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        notificationLog.notice("notification authorization granted=\(granted, privacy: .public)")
        #endif
    }

    /// Polls `channels` (id + title) once, throttled to `throttleInterval`.
    /// The first poll per channel only establishes the seen-baseline (no notifications).
    public static func pollIfNeeded(channels: [(id: String, title: String)], enabled: Bool) async {
        guard enabled, !channels.isEmpty else { return }
        let defaults = UserDefaults.standard
        if let last = defaults.object(forKey: lastPollKey) as? Date,
            Date().timeIntervalSince(last) < throttleInterval
        {
            return
        }
        defaults.set(Date(), forKey: lastPollKey)

        for channel in channels.prefix(maxChannelsPerPoll) {
            guard channel.id.hasPrefix("UC") else { continue }
            await pollChannel(id: channel.id, title: channel.title)
        }
    }

    private static func pollChannel(id: String, title: String) async {
        guard let url = URL(string: "https://www.youtube.com/feeds/videos.xml?channel_id=\(id)") else { return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        guard let (data, _) = try? await URLSession.shared.data(for: request) else { return }
        let result = parseYouTubeRSS(data, channelId: id)
        let feedIDs = result.videos.map(\.id)
        guard !feedIDs.isEmpty else { return }

        let channelTitle = result.channelName ?? title
        if !ChannelNotificationSeenStore.hasBaseline(for: id) {
            ChannelNotificationSeenStore.markSeen(ids: feedIDs, for: id)
            return
        }
        let seen = ChannelNotificationSeenStore.seenIDs(for: id)
        let newIDs = ChannelNotificationSeenStore.newVideoIDs(feedIDs: feedIDs, seen: seen)
        if !newIDs.isEmpty {
            let byID = Dictionary(uniqueKeysWithValues: result.videos.map { ($0.id, $0) })
            for (index, videoID) in newIDs.prefix(maxNotificationsPerChannel).enumerated() {
                let video = byID[videoID]
                postNotification(
                    identifier: "channel-upload-\(videoID)",
                    title: channelTitle,
                    body: video?.title ?? String(localized: "New video", bundle: .module),
                    videoID: videoID,
                    index: index
                )
            }
            notificationLog.notice(
                "channel \(id, privacy: .public) → \(newIDs.count, privacy: .public) new upload(s)"
            )
        }
        ChannelNotificationSeenStore.markSeen(ids: feedIDs, for: id)
    }

    private static func postNotification(
        identifier: String, title: String, body: String, videoID: String, index: Int
    ) {
        #if canImport(UserNotifications)
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["videoId": videoID]
        // Short stagger so multiple new uploads from one poll don't collide.
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(1 + index), repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        UNUserNotificationCenter.current().add(request)
        #endif
    }
}
