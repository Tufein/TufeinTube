import Foundation
import SmartTubeIOSCore
import Testing

@Suite("Background notification refresh planner")
struct BackgroundRefreshPlannerTests {

    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    @Test("Disabled, unauthorized and channel-less states skip scheduling")
    func ineligibleStatesSkip() {
        let disabled = BackgroundNotificationRefreshPlanner.plan(
            enabled: false, permissionAuthorized: true, channelCount: 3,
            lastPollAt: nil, now: now)
        #expect(!disabled.shouldSchedule)
        #expect(!disabled.isDue)
        #expect(disabled.earliestBeginDate == nil)
        #expect(disabled.skipReason == .disabled)

        let unauthorized = BackgroundNotificationRefreshPlanner.plan(
            enabled: true, permissionAuthorized: false, channelCount: 3,
            lastPollAt: nil, now: now)
        #expect(!unauthorized.shouldSchedule)
        #expect(unauthorized.skipReason == .notAuthorized)

        let noChannels = BackgroundNotificationRefreshPlanner.plan(
            enabled: true, permissionAuthorized: true, channelCount: 0,
            lastPollAt: nil, now: now)
        #expect(!noChannels.shouldSchedule)
        #expect(noChannels.skipReason == .noChannels)
    }

    @Test("First eligible refresh is due immediately")
    func firstRefreshIsDueNow() {
        let plan = BackgroundNotificationRefreshPlanner.plan(
            enabled: true, permissionAuthorized: true, channelCount: 2,
            lastPollAt: nil, now: now)
        #expect(plan.shouldSchedule)
        #expect(plan.isDue)
        #expect(plan.earliestBeginDate == now)
        #expect(plan.skipReason == nil)
    }

    @Test("Recent foreground poll throttles background refresh until the interval elapses")
    func throttleDefersRefresh() {
        let last = now.addingTimeInterval(-5 * 60)
        let plan = BackgroundNotificationRefreshPlanner.plan(
            enabled: true, permissionAuthorized: true, channelCount: 2,
            lastPollAt: last, now: now, throttleInterval: 15 * 60)
        #expect(plan.shouldSchedule)
        #expect(!plan.isDue)
        #expect(plan.earliestBeginDate == last.addingTimeInterval(15 * 60))
        #expect(plan.skipReason == nil)
    }

    @Test("Refresh becomes due once the throttle interval has elapsed")
    func dueAfterThrottle() {
        let last = now.addingTimeInterval(-20 * 60)
        let plan = BackgroundNotificationRefreshPlanner.plan(
            enabled: true, permissionAuthorized: true, channelCount: 1,
            lastPollAt: last, now: now)
        #expect(plan.shouldSchedule)
        #expect(plan.isDue)
        #expect(plan.earliestBeginDate == now)
        #expect(BackgroundNotificationRefreshPlanner.defaultThrottleInterval == 15 * 60)
    }

    @Test("Persisted channel list dedupes ids and round-trips through a suite")
    func subscribedChannelStoreRoundTrip() {
        let suite = "test-notification-channels-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defer { defaults.removePersistentDomain(forName: suite) }

        ChannelNotificationSubscriptionStore.save(
            [
                ChannelNotificationChannel(id: "UC1", title: "One"),
                ChannelNotificationChannel(id: "UC1", title: "Duplicate"),
                ChannelNotificationChannel(id: "  ", title: "Blank"),
                ChannelNotificationChannel(id: "UC2", title: "  Two  "),
            ],
            defaults: defaults)
        let loaded = ChannelNotificationSubscriptionStore.load(defaults: defaults)
        #expect(
            loaded == [
                ChannelNotificationChannel(id: "UC1", title: "One"),
                ChannelNotificationChannel(id: "UC2", title: "Two"),
            ])

        ChannelNotificationSubscriptionStore.save([], defaults: defaults)
        #expect(ChannelNotificationSubscriptionStore.load(defaults: defaults).isEmpty)
        #expect(defaults.object(forKey: ChannelNotificationSubscriptionStore.defaultsKey) == nil)
    }
}
