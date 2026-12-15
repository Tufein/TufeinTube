import Foundation
import SmartTubeIOSCore
import os

#if canImport(UserNotifications)
import UserNotifications
#endif

private let notificationLog = Logger(subsystem: "com.void.smarttube.app", category: "ChannelNotifications")

public extension Notification.Name {
    /// Posted when the user taps a channel-upload notification. userInfo: ["videoId"].
    static let tufeinOpenVideoFromNotification = Notification.Name("com.tufein.openVideoFromNotification")
}

#if canImport(UserNotifications)
/// Notification center delegate: shows banners in the foreground and forwards taps
/// on upload notifications to the app's deep-link handling (AppEntry).
public final class ChannelNotificationCenterDelegate: NSObject, UNUserNotificationCenterDelegate {
    // Stateless delegate (only reads userInfo and posts a NotificationCenter
    // notification), so sharing one instance across threads is safe; Swift 6
    // requires the opt-out for a non-Sendable NSObject singleton.
    public nonisolated(unsafe) static let shared = ChannelNotificationCenterDelegate()

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let videoId = response.notification.request.content.userInfo["videoId"] as? String, !videoId.isEmpty {
            NotificationCenter.default.post(
                name: .tufeinOpenVideoFromNotification, object: nil, userInfo: ["videoId": videoId])
        }
        completionHandler()
    }
}
#endif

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
        // Opening the app counts as seeing the badge.
        ChannelNotificationSeenStore.resetUnread()
        applyBadgeCount(0)

        let defaults = UserDefaults.standard
        if let last = defaults.object(forKey: lastPollKey) as? Date,
            Date().timeIntervalSince(last) < throttleInterval
        {
            return
        }
        defaults.set(Date(), forKey: lastPollKey)

        let muted = ChannelNotificationSeenStore.mutedChannelIDs()
        for channel in channels.prefix(maxChannelsPerPoll) {
            guard channel.id.hasPrefix("UC"), !muted.contains(channel.id) else { continue }
            await pollChannel(id: channel.id, title: channel.title)
        }
    }

    private static func applyBadgeCount(_ count: Int) {
        #if canImport(UserNotifications)
        Task {
            try? await UNUserNotificationCenter.current().setBadgeCount(count)
        }
        #endif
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
            ChannelNotificationSeenStore.addUnread(min(newIDs.count, maxNotificationsPerChannel))
            applyBadgeCount(ChannelNotificationSeenStore.unreadCount())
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
