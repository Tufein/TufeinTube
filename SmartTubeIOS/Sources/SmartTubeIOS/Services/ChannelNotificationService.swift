import Foundation
import SmartTubeIOSCore
import os

#if canImport(UserNotifications)
import UserNotifications
#endif

private let notificationLog = Logger(subsystem: appSubsystem, category: "ChannelNotifications")

public extension Notification.Name {
    /// Posted when the user taps a channel-upload notification. userInfo: ["videoId", "channelId"].
    static let tufeinOpenVideoFromNotification = Notification.Name("com.tufein.openVideoFromNotification")
}

// MARK: - Permission status

/// Cross-platform mirror of `UNAuthorizationStatus` so permission checks can be
/// unit-tested through the service's injected center seam.
public enum ChannelNotificationPermissionStatus: Sendable, Equatable {
    case notDetermined
    case denied
    case authorized
    case provisional
    case ephemeral
    case unknown

    public var isAuthorized: Bool {
        self == .authorized || self == .provisional || self == .ephemeral
    }
}

// MARK: - Notification payload + tap

struct ChannelNotificationPayload: Sendable, Equatable {
    let identifier: String
    let title: String
    let body: String
    let videoID: String
    let channelID: String
    let index: Int
}

struct ChannelNotificationTap: Sendable, Equatable {
    let videoID: String?
    let channelID: String?
    let requestIdentifier: String?

    init?(
        userInfo: [AnyHashable: Any],
        threadIdentifier: String? = nil,
        requestIdentifier: String? = nil
    ) {
        func clean(_ value: Any?) -> String? {
            guard let string = value as? String else { return nil }
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        let videoID = clean(userInfo["videoId"])
        let channelFromInfo = clean(userInfo["channelId"])
        let channelFromThread = clean(threadIdentifier)
        guard videoID != nil || channelFromInfo != nil || channelFromThread != nil else { return nil }
        self.videoID = videoID
        self.channelID = channelFromInfo ?? channelFromThread
        self.requestIdentifier = clean(requestIdentifier)
    }
}

// MARK: - Injectable dependencies

struct ChannelNotificationDependencies {
    var defaults: UserDefaults
    var session: URLSession
    var now: () -> Date
    var postNotification: (ChannelNotificationPayload) -> Void
    var applyBadge: (Int) -> Void
    var clearDelivered: (_ channelID: String?, _ requestIdentifier: String?) async -> Void
    var permissionStatus: () async -> ChannelNotificationPermissionStatus
    var requestAuthorization: () async -> Bool
    /// Records one scheduled notification in the in-app history. Throwing so a
    /// recording failure can be logged and swallowed without breaking scheduling.
    /// No-op by default so manually built dependencies (tests) never touch the
    /// shared store unless they inject a recorder; `.live` records to `.standard`.
    var recordNotificationHistory: (ChannelNotificationHistoryEntry) throws -> Void = { _ in }
}

extension ChannelNotificationDependencies {
    static var live: ChannelNotificationDependencies {
        ChannelNotificationDependencies(
            defaults: .standard,
            session: .shared,
            now: { Date() },
            postNotification: { payload in ChannelNotificationService.scheduleNotification(payload) },
            applyBadge: { count in ChannelNotificationService.applyBadgeCount(count) },
            clearDelivered: { channelID, requestIdentifier in
                await ChannelNotificationService.clearDeliveredNotifications(
                    channelID: channelID, requestIdentifier: requestIdentifier)
            },
            permissionStatus: {
                await ChannelNotificationService.currentPermissionStatus()
            },
            requestAuthorization: {
                await ChannelNotificationService.requestSystemAuthorization()
            },
            recordNotificationHistory: { entry in
                ChannelNotificationHistoryStore.record(entry, defaults: .standard)
            }
        )
    }
}

#if canImport(UserNotifications) && !os(tvOS)
/// Notification center delegate: shows banners in the foreground, routes taps to the
/// app's deep-link handling, stores the pending video ID for cold-start delivery and
/// clears the notification thread/badge when a notification is tapped.
public final class ChannelNotificationCenterDelegate: NSObject, UNUserNotificationCenterDelegate {
    // Stateless delegate apart from the service's persisted pending key, so sharing one
    // instance across threads is safe; Swift 6 requires the opt-out for a non-Sendable
    // NSObject singleton.
    nonisolated(unsafe) public static let shared = ChannelNotificationCenterDelegate()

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
        let request = response.notification.request
        let content = request.content
        if let tap = ChannelNotificationTap(
            userInfo: content.userInfo,
            threadIdentifier: content.threadIdentifier,
            requestIdentifier: request.identifier
        ) {
            // Persist first so a cold-start tap whose NotificationCenter event arrives
            // before SwiftUI subscribes is still consumed by AppEntry's pending-video path.
            ChannelNotificationService.recordPendingTap(
                tap,
                appGroupDefaults: SharedAppGroup.defaults,
                fallbackDefaults: .standard)
            ChannelNotificationService.postOpenVideoNotification(for: tap)
            Task {
                await ChannelNotificationService.completeNotificationTap(tap, dependencies: .live)
            }
        }
        completionHandler()
    }
}
#endif

// MARK: - ChannelNotificationService

/// Foreground upload notifications: polls the public RSS feeds of subscribed/followed
/// channels and posts a local notification for videos that were not seen in a previous
/// poll. No background fetch/push involved in this service (BGTask is a follow-up).
public enum ChannelNotificationService {

    static let lastPollKey = "tufein.channelNotifications.lastPollAt"
    static let roundRobinCursorKey = "tufein.channelNotifications.roundRobinCursor"
    static let throttleInterval: TimeInterval = BackgroundNotificationRefreshPlanner.defaultThrottleInterval
    /// Identifier registered in Info.plist (BGTaskSchedulerPermittedIdentifiers) and
    /// registered by AppDelegate at launch.
    public static let backgroundRefreshTaskIdentifier = "com.tufein.tube.app.notifications.refresh"
    static let maxNotificationsPerChannel = 3
    static let appGroupID = "group.com.void.smarttube"
    static let pendingVideoIDKey = "pendingVideoID"

    /// Asks for notification permission when the user enables the feature.
    public static func requestAuthorizationIfNeeded() async {
        await requestAuthorizationIfNeeded(dependencies: .live)
    }

    static func requestAuthorizationIfNeeded(dependencies: ChannelNotificationDependencies) async {
        let granted = await dependencies.requestAuthorization()
        notificationLog.notice("notification authorization granted=\(granted, privacy: .public)")
    }

    /// Current notification permission status. Useful for Settings/onboarding flows
    /// that need to check before re-requesting authorization.
    public static func authorizationStatus() async -> ChannelNotificationPermissionStatus {
        await authorizationStatus(dependencies: .live)
    }

    static func authorizationStatus(
        dependencies: ChannelNotificationDependencies
    ) async -> ChannelNotificationPermissionStatus {
        await dependencies.permissionStatus()
    }

    /// Convenience check used by permission-flow helpers.
    public static func isAuthorized() async -> Bool {
        await authorizationStatus().isAuthorized
    }

    static func isAuthorized(dependencies: ChannelNotificationDependencies) async -> Bool {
        await authorizationStatus(dependencies: dependencies).isAuthorized
    }

    /// Polls `channels` (id + title), throttled to `throttleInterval`.
    /// The first poll per channel only establishes the seen-baseline (no notifications).
    /// `resetUnreadBeforePoll` is true for foreground polls (opening the app counts as
    /// seeing the badge) and false for background refresh polls, which must preserve
    /// any unread count/badge the user has not tapped yet.
    public static func pollIfNeeded(
        channels: [(id: String, title: String)],
        enabled: Bool,
        resetUnreadBeforePoll: Bool = true
    ) async {
        await pollIfNeeded(
            channels: channels,
            enabled: enabled,
            resetUnreadBeforePoll: resetUnreadBeforePoll,
            dependencies: .live)
    }

    static func pollIfNeeded(
        channels: [(id: String, title: String)],
        enabled: Bool,
        resetUnreadBeforePoll: Bool = true,
        dependencies: ChannelNotificationDependencies
    ) async {
        guard enabled, !channels.isEmpty else { return }
        if resetUnreadBeforePoll {
            // Opening the app counts as seeing the badge.
            ChannelNotificationSeenStore.resetUnread(defaults: dependencies.defaults)
            dependencies.applyBadge(0)
        }

        let startedAt = dependencies.now()
        if let last = dependencies.defaults.object(forKey: lastPollKey) as? Date,
            startedAt.timeIntervalSince(last) < throttleInterval
        {
            return
        }

        let muted = ChannelNotificationSeenStore.mutedChannelIDs(defaults: dependencies.defaults)
        var seenIDs = Set<String>()
        var eligible: [(id: String, title: String)] = []
        for channel in channels {
            guard channel.id.hasPrefix("UC"), !muted.contains(channel.id),
                seenIDs.insert(channel.id).inserted
            else { continue }
            eligible.append(channel)
        }
        guard !eligible.isEmpty else { return }

        // Round-robin: start at the persisted cursor so every channel gets polled even
        // when the input list order changes between polls, then process all eligible
        // channels (no prefix(25) truncation).
        let cursor = dependencies.defaults.integer(forKey: roundRobinCursorKey)
        let start = ((cursor % eligible.count) + eligible.count) % eligible.count
        let ordered = (0..<eligible.count).map { eligible[(start + $0) % eligible.count] }

        var attempted = false
        for channel in ordered {
            let didAttempt = await pollChannel(id: channel.id, title: channel.title, dependencies: dependencies)
            attempted = attempted || didAttempt
        }

        // Only advance the throttle timestamp after a poll attempt; a throttled or
        // skipped poll (disabled, empty, all muted) must not block the next attempt.
        if attempted {
            dependencies.defaults.set(dependencies.now(), forKey: lastPollKey)
            dependencies.defaults.set((start + 1) % eligible.count, forKey: roundRobinCursorKey)
        }
    }

    private static func pollChannel(
        id: String,
        title: String,
        dependencies: ChannelNotificationDependencies
    ) async -> Bool {
        guard let url = URL(string: "https://www.youtube.com/feeds/videos.xml?channel_id=\(id)") else {
            return false
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let data: Data
        do {
            (data, _) = try await dependencies.session.data(for: request)
        } catch {
            notificationLog.notice(
                "channel \(id, privacy: .public) poll failed: \(error.localizedDescription, privacy: .public)")
            return true
        }

        let result = parseYouTubeRSS(data, channelId: id)
        let feedIDs = result.videos.map(\.id)
        guard !feedIDs.isEmpty else { return true }

        let channelTitle = result.channelName ?? title
        if !ChannelNotificationSeenStore.hasBaseline(for: id, defaults: dependencies.defaults) {
            ChannelNotificationSeenStore.markSeen(ids: feedIDs, for: id, defaults: dependencies.defaults)
            return true
        }
        let seen = ChannelNotificationSeenStore.seenIDs(for: id, defaults: dependencies.defaults)
        let newIDs = ChannelNotificationSeenStore.newVideoIDs(feedIDs: feedIDs, seen: seen)
        if !newIDs.isEmpty {
            let byID = Dictionary(
                result.videos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let capped = Array(newIDs.prefix(maxNotificationsPerChannel))
            var historyEntries: [ChannelNotificationHistoryEntry] = []
            for (index, videoID) in capped.enumerated() {
                let video = byID[videoID]
                let body = video?.title ?? String(localized: "New video", bundle: .module)
                dependencies.postNotification(
                    ChannelNotificationPayload(
                        identifier: "channel-upload-\(videoID)",
                        title: channelTitle,
                        body: body,
                        videoID: videoID,
                        channelID: id,
                        index: index
                    )
                )
                historyEntries.append(
                    ChannelNotificationHistoryEntry(
                        videoId: videoID,
                        channelId: id,
                        channelTitle: channelTitle,
                        title: body,
                        date: dependencies.now()
                    ))
            }
            // Best-effort: history recording runs after scheduling and a failure
            // is logged, never allowed to break the notification/badge flow.
            for entry in historyEntries {
                do {
                    try dependencies.recordNotificationHistory(entry)
                } catch {
                    notificationLog.error(
                        "failed to record notification history for video \(entry.videoId, privacy: .public): \(error.localizedDescription, privacy: .public)"
                    )
                }
            }
            ChannelNotificationSeenStore.addUnread(capped.count, defaults: dependencies.defaults)
            dependencies.applyBadge(ChannelNotificationSeenStore.unreadCount(defaults: dependencies.defaults))
            notificationLog.notice(
                "channel \(id, privacy: .public) → \(newIDs.count, privacy: .public) new upload(s)"
            )
        }
        ChannelNotificationSeenStore.markSeen(ids: feedIDs, for: id, defaults: dependencies.defaults)
        return true
    }

    // MARK: - Background refresh

    /// Computes whether background channel-upload refresh is eligible and when the
    /// next BGAppRefreshTask should run. Uses the live permission status and
    /// persisted subscribed-channel list.
    public static func backgroundRefreshPlan(
        enabled: Bool,
        now: Date = Date(),
        defaults: UserDefaults = .standard
    ) async -> BackgroundNotificationRefreshPlan {
        await backgroundRefreshPlan(
            enabled: enabled, now: now, defaults: defaults, dependencies: .live)
    }

    static func backgroundRefreshPlan(
        enabled: Bool,
        now: Date,
        defaults: UserDefaults,
        dependencies: ChannelNotificationDependencies
    ) async -> BackgroundNotificationRefreshPlan {
        let status = await dependencies.permissionStatus()
        let channels = ChannelNotificationSubscriptionStore.load(defaults: defaults)
        let lastPoll = defaults.object(forKey: lastPollKey) as? Date
        return BackgroundNotificationRefreshPlanner.plan(
            enabled: enabled,
            permissionAuthorized: status.isAuthorized,
            channelCount: channels.count,
            lastPollAt: lastPoll,
            now: now,
            throttleInterval: throttleInterval
        )
    }

    /// Runs one BGAppRefresh cycle using persisted channels and returns the plan for
    /// the *next* refresh. Background polls never reset unread/badge state.
    @discardableResult
    public static func runBackgroundRefresh(
        enabled: Bool,
        now: Date = Date(),
        defaults: UserDefaults = .standard
    ) async -> BackgroundNotificationRefreshPlan {
        var deps = ChannelNotificationDependencies.live
        deps.defaults = defaults
        deps.now = { now }
        return await runBackgroundRefresh(
            enabled: enabled, now: now, defaults: defaults, dependencies: deps)
    }

    static func runBackgroundRefresh(
        enabled: Bool,
        now: Date,
        defaults: UserDefaults,
        dependencies: ChannelNotificationDependencies
    ) async -> BackgroundNotificationRefreshPlan {
        let status = await dependencies.permissionStatus()
        let channels = ChannelNotificationSubscriptionStore.load(defaults: defaults)
        let lastPoll = defaults.object(forKey: lastPollKey) as? Date
        let plan = BackgroundNotificationRefreshPlanner.plan(
            enabled: enabled,
            permissionAuthorized: status.isAuthorized,
            channelCount: channels.count,
            lastPollAt: lastPoll,
            now: now,
            throttleInterval: throttleInterval
        )
        guard plan.shouldSchedule, plan.isDue else { return plan }
        await pollIfNeeded(
            channels: channels.map { (id: $0.id, title: $0.title) },
            enabled: true,
            resetUnreadBeforePoll: false,
            dependencies: dependencies
        )
        let updatedLast = dependencies.defaults.object(forKey: lastPollKey) as? Date ?? lastPoll
        return BackgroundNotificationRefreshPlanner.plan(
            enabled: enabled,
            permissionAuthorized: status.isAuthorized,
            channelCount: channels.count,
            lastPollAt: updatedLast,
            now: dependencies.now(),
            throttleInterval: throttleInterval
        )
    }

    // MARK: - Tap handling

    static func recordPendingTap(
        _ tap: ChannelNotificationTap,
        appGroupDefaults: UserDefaults?,
        fallbackDefaults: UserDefaults? = nil
    ) {
        guard let videoID = tap.videoID, !videoID.isEmpty else { return }
        if appGroupDefaults != nil {
            SharedAppGroup.storePendingValue(
                videoID,
                forKey: pendingVideoIDKey,
                appGroupDefaults: appGroupDefaults,
                fallbackDefaults: fallbackDefaults ?? .standard)
        } else if let fallbackDefaults {
            SharedAppGroup.storePendingValue(
                videoID,
                forKey: pendingVideoIDKey,
                appGroupDefaults: nil,
                fallbackDefaults: fallbackDefaults)
        }
    }

    static func postOpenVideoNotification(
        for tap: ChannelNotificationTap,
        center: NotificationCenter = .default
    ) {
        guard let videoID = tap.videoID, !videoID.isEmpty else { return }
        var userInfo: [AnyHashable: Any] = ["videoId": videoID]
        if let channelID = tap.channelID, !channelID.isEmpty {
            userInfo["channelId"] = channelID
        }
        center.post(name: .tufeinOpenVideoFromNotification, object: nil, userInfo: userInfo)
    }

    static func completeNotificationTap(
        _ tap: ChannelNotificationTap,
        dependencies: ChannelNotificationDependencies
    ) async {
        ChannelNotificationSeenStore.resetUnread(defaults: dependencies.defaults)
        dependencies.applyBadge(0)
        await dependencies.clearDelivered(tap.channelID, tap.requestIdentifier)
    }

    /// Handles a notification tap's userInfo end-to-end. Kept internal + injectable so
    /// unit tests can verify unread/badge/delivered cleanup without UserNotifications.
    static func handleTap(
        userInfo: [AnyHashable: Any],
        threadIdentifier: String? = nil,
        requestIdentifier: String? = nil,
        dependencies: ChannelNotificationDependencies,
        appGroupDefaults: UserDefaults? = nil,
        fallbackDefaults: UserDefaults? = nil,
        notificationCenter: NotificationCenter = .default
    ) async -> ChannelNotificationTap? {
        guard
            let tap = ChannelNotificationTap(
                userInfo: userInfo, threadIdentifier: threadIdentifier, requestIdentifier: requestIdentifier)
        else { return nil }
        recordPendingTap(
            tap, appGroupDefaults: appGroupDefaults, fallbackDefaults: fallbackDefaults)
        postOpenVideoNotification(for: tap, center: notificationCenter)
        await completeNotificationTap(tap, dependencies: dependencies)
        return tap
    }

    // MARK: - System center helpers

    static func scheduleNotification(_ payload: ChannelNotificationPayload) {
        #if canImport(UserNotifications) && !os(tvOS)
        let request = UNNotificationRequest(
            identifier: payload.identifier,
            content: notificationContent(for: payload),
            trigger: UNTimeIntervalNotificationTrigger(
                timeInterval: TimeInterval(1 + payload.index), repeats: false)
        )
        UNUserNotificationCenter.current().add(request)
        #endif
    }

    #if canImport(UserNotifications) && !os(tvOS)
    static func notificationContent(for payload: ChannelNotificationPayload) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = payload.title
        content.body = payload.body
        content.sound = .default
        content.threadIdentifier = payload.channelID
        content.userInfo = ["videoId": payload.videoID, "channelId": payload.channelID]
        return content
    }
    #endif

    static func applyBadgeCount(_ count: Int) {
        #if canImport(UserNotifications) && !os(tvOS)
        Task {
            try? await UNUserNotificationCenter.current().setBadgeCount(count)
        }
        #endif
    }

    static func clearDeliveredNotifications(channelID: String?, requestIdentifier: String?) async {
        #if canImport(UserNotifications) && !os(tvOS)
        let center = UNUserNotificationCenter.current()
        var identifiers = Set<String>()
        if let requestIdentifier, !requestIdentifier.isEmpty {
            identifiers.insert(requestIdentifier)
        }
        if let channelID, !channelID.isEmpty {
            let delivered = await center.deliveredNotifications()
            for notification in delivered {
                let content = notification.request.content
                if content.threadIdentifier == channelID
                    || (content.userInfo["channelId"] as? String) == channelID
                {
                    identifiers.insert(notification.request.identifier)
                }
            }
        }
        if !identifiers.isEmpty {
            center.removeDeliveredNotifications(withIdentifiers: Array(identifiers))
        }
        #endif
    }

    static func currentPermissionStatus() async -> ChannelNotificationPermissionStatus {
        #if canImport(UserNotifications) && !os(tvOS)
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return Self.permissionStatus(from: settings.authorizationStatus)
        #else
        return .notDetermined
        #endif
    }

    #if canImport(UserNotifications) && !os(tvOS)
    /// Pure mapping from UNAuthorizationStatus to the cross-platform enum (testable).
    static func permissionStatus(
        from status: UNAuthorizationStatus
    ) -> ChannelNotificationPermissionStatus {
        switch status {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .authorized: return .authorized
        case .provisional: return .provisional
        case .ephemeral: return .ephemeral
        @unknown default: return .unknown
        }
    }
    #endif

    static func requestSystemAuthorization() async -> Bool {
        #if canImport(UserNotifications) && !os(tvOS)
        let center = UNUserNotificationCenter.current()
        return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        #else
        return false
        #endif
    }
}
