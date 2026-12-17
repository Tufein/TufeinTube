import Foundation

// MARK: - ChannelNotificationChannel

/// Lightweight channel identity persisted for background notification polling.
public struct ChannelNotificationChannel: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public var title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

// MARK: - ChannelNotificationSubscriptionStore

/// Persists the subscribed/followed channel list used when a background refresh
/// runs without a loaded BrowseViewModel. Metadata only (id + title) — no tokens.
public enum ChannelNotificationSubscriptionStore {

    public static let defaultsKey = "tufein.channelNotifications.subscribedChannels"

    public static func save(
        _ channels: [ChannelNotificationChannel],
        defaults: UserDefaults = .standard
    ) {
        var seen = Set<String>()
        let cleaned: [ChannelNotificationChannel] = channels.compactMap { channel in
            let id = channel.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, seen.insert(id).inserted else { return nil }
            let title = channel.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return ChannelNotificationChannel(id: id, title: title.isEmpty ? id : title)
        }
        if cleaned.isEmpty {
            defaults.removeObject(forKey: defaultsKey)
            return
        }
        if let data = try? JSONEncoder().encode(cleaned) {
            defaults.set(data, forKey: defaultsKey)
        }
    }

    public static func load(defaults: UserDefaults = .standard) -> [ChannelNotificationChannel] {
        guard let data = defaults.data(forKey: defaultsKey),
            let decoded = try? JSONDecoder().decode([ChannelNotificationChannel].self, from: data)
        else { return [] }
        return decoded
    }
}

// MARK: - BackgroundNotificationRefreshPlan

/// Result of the pure background-refresh planner. `shouldSchedule` is true when
/// the feature is enabled, permission is authorized and channels exist; when
/// `isDue` is false (inside the foreground throttle window) the caller should
/// still schedule a request at `earliestBeginDate` instead of polling now.
public struct BackgroundNotificationRefreshPlan: Equatable, Sendable {
    public enum SkipReason: String, Equatable, Sendable {
        case disabled
        case notAuthorized
        case noChannels
    }

    public let shouldSchedule: Bool
    public let isDue: Bool
    public let earliestBeginDate: Date?
    public let skipReason: SkipReason?

    public init(
        shouldSchedule: Bool,
        isDue: Bool,
        earliestBeginDate: Date?,
        skipReason: SkipReason?
    ) {
        self.shouldSchedule = shouldSchedule
        self.isDue = isDue
        self.earliestBeginDate = earliestBeginDate
        self.skipReason = skipReason
    }
}

// MARK: - BackgroundNotificationRefreshPlanner

/// Pure planner for background channel-upload refresh eligibility.
public enum BackgroundNotificationRefreshPlanner {

    public static let defaultThrottleInterval: TimeInterval = 15 * 60

    public static func plan(
        enabled: Bool,
        permissionAuthorized: Bool,
        channelCount: Int,
        lastPollAt: Date?,
        now: Date,
        throttleInterval: TimeInterval = defaultThrottleInterval
    ) -> BackgroundNotificationRefreshPlan {
        guard enabled else {
            return BackgroundNotificationRefreshPlan(
                shouldSchedule: false, isDue: false, earliestBeginDate: nil,
                skipReason: .disabled)
        }
        guard permissionAuthorized else {
            return BackgroundNotificationRefreshPlan(
                shouldSchedule: false, isDue: false, earliestBeginDate: nil,
                skipReason: .notAuthorized)
        }
        guard channelCount > 0 else {
            return BackgroundNotificationRefreshPlan(
                shouldSchedule: false, isDue: false, earliestBeginDate: nil,
                skipReason: .noChannels)
        }
        let interval = max(throttleInterval, 0)
        let nextAllowed = lastPollAt.map { $0.addingTimeInterval(interval) } ?? now
        let earliest = max(now, nextAllowed)
        return BackgroundNotificationRefreshPlan(
            shouldSchedule: true,
            isDue: nextAllowed <= now,
            earliestBeginDate: earliest,
            skipReason: nil
        )
    }
}
