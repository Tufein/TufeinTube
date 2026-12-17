import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

@Suite("Pending notification tap fallback")
struct PendingNotificationFallbackTests {

    private func makeDefaults() -> (suite: String, defaults: UserDefaults) {
        let suite = "test-pending-notification-\(UUID().uuidString)"
        return (suite, UserDefaults(suiteName: suite) ?? .standard)
    }

    @Test("Standard UserDefaults fallback is consumed once when the App Group container is nil")
    func fallbackConsumedOnce() {
        let (suite, fallback) = makeDefaults()
        defer { fallback.removePersistentDomain(forName: suite) }
        let key = SharedAppGroup.PendingKey.videoID

        SharedAppGroup.storePendingValue(
            "vidFallback", forKey: key, appGroupDefaults: nil, fallbackDefaults: fallback)
        #expect(fallback.string(forKey: key) == "vidFallback")

        let first = SharedAppGroup.consumePendingValue(
            forKey: key, appGroupDefaults: nil, fallbackDefaults: fallback)
        #expect(first == "vidFallback")
        #expect(fallback.string(forKey: key) == nil)
        #expect(
            SharedAppGroup.consumePendingValue(
                forKey: key, appGroupDefaults: nil, fallbackDefaults: fallback) == nil)
    }

    @Test("Consuming prefers the App Group value and clears both stores to avoid double-open")
    func consumesGroupAndClearsBoth() {
        let (groupSuite, group) = makeDefaults()
        let (fallbackSuite, fallback) = makeDefaults()
        defer {
            group.removePersistentDomain(forName: groupSuite)
            fallback.removePersistentDomain(forName: fallbackSuite)
        }
        let key = SharedAppGroup.PendingKey.videoID
        SharedAppGroup.storePendingValue(
            "vidGroup", forKey: key, appGroupDefaults: group, fallbackDefaults: fallback)
        SharedAppGroup.storePendingValue(
            "vidStaleFallback", forKey: key, appGroupDefaults: nil, fallbackDefaults: fallback)

        let consumed = SharedAppGroup.consumePendingValue(
            forKey: key, appGroupDefaults: group, fallbackDefaults: fallback)
        #expect(consumed == "vidGroup")
        #expect(group.string(forKey: key) == nil)
        #expect(fallback.string(forKey: key) == nil)
        #expect(
            SharedAppGroup.consumePendingValue(
                forKey: key, appGroupDefaults: group, fallbackDefaults: fallback) == nil)
    }

    @Test("Notification tap records pending video in the fallback store when App Group is unavailable")
    func recordPendingTapFallsBack() throws {
        let (fallbackSuite, fallback) = makeDefaults()
        defer { fallback.removePersistentDomain(forName: fallbackSuite) }
        let tap = try #require(
            ChannelNotificationTap(
                userInfo: ["videoId": "vidTap", "channelId": "UC1"],
                threadIdentifier: "UC1",
                requestIdentifier: "channel-upload-vidTap"))

        ChannelNotificationService.recordPendingTap(
            tap, appGroupDefaults: nil, fallbackDefaults: fallback)
        #expect(fallback.string(forKey: ChannelNotificationService.pendingVideoIDKey) == "vidTap")

        let consumed = SharedAppGroup.consumePendingValue(
            forKey: ChannelNotificationService.pendingVideoIDKey,
            appGroupDefaults: nil,
            fallbackDefaults: fallback)
        #expect(consumed == "vidTap")
        #expect(fallback.string(forKey: ChannelNotificationService.pendingVideoIDKey) == nil)
    }
}
