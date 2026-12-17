import Foundation
import SmartTubeIOSCore
import Testing

@testable import SmartTubeIOS

#if canImport(UserNotifications)
import UserNotifications
#endif

// MARK: - RSS stub URLProtocol

private final class ChannelNotificationStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var responses: [String: Data] = [:]
    nonisolated(unsafe) static var failingChannelIDs: Set<String> = []
    nonisolated(unsafe) static var requestedChannelIDs: [String] = []

    static func reset() {
        responses = [:]
        failingChannelIDs = []
        requestedChannelIDs = []
    }

    override static func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "www.youtube.com"
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let channelID = components.queryItems?.first(where: { $0.name == "channel_id" })?.value
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        Self.requestedChannelIDs.append(channelID)
        if Self.failingChannelIDs.contains(channelID) {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let data = Self.responses[channelID] ?? Data()
        guard
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/atom+xml"])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - Test capture/dependencies

private struct ClearedNotification: Equatable {
    let channelID: String?
    let requestIdentifier: String?
}

private final class ChannelNotificationCapture: @unchecked Sendable {
    var posted: [ChannelNotificationPayload] = []
    var badges: [Int] = []
    var cleared: [ClearedNotification] = []
    var permissionStatus: ChannelNotificationPermissionStatus = .notDetermined
    var authorizationGranted = false
    var notificationUserInfo: [AnyHashable: Any]?
}

private func makeRSS(channelName: String, videoIDs: [String]) -> Data {
    let entries = videoIDs.map { id in
        "<entry><yt:videoId>\(id)</yt:videoId><title>Title \(id)</title><author><name>\(channelName)</name></author></entry>"
    }.joined()
    let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns:yt="http://www.youtube.com/xml/schemas/2015" xmlns="http://www.w3.org/2005/Atom">
          <author><name>\(channelName)</name></author>
          \(entries)
        </feed>
        """
    return Data(xml.utf8)
}

private func makeSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [ChannelNotificationStubURLProtocol.self]
    return URLSession(configuration: config)
}

private func makeDefaults() -> (suite: String, defaults: UserDefaults) {
    let suite = "test-notifications-\(UUID().uuidString)"
    return (suite, UserDefaults(suiteName: suite) ?? .standard)
}

private func makeDependencies(
    defaults: UserDefaults,
    session: URLSession,
    now: @escaping () -> Date,
    capture: ChannelNotificationCapture
) -> ChannelNotificationDependencies {
    ChannelNotificationDependencies(
        defaults: defaults,
        session: session,
        now: now,
        postNotification: { capture.posted.append($0) },
        applyBadge: { capture.badges.append($0) },
        clearDelivered: { channelID, requestIdentifier in
            capture.cleared.append(
                ClearedNotification(channelID: channelID, requestIdentifier: requestIdentifier))
        },
        permissionStatus: { capture.permissionStatus },
        requestAuthorization: { capture.authorizationGranted }
    )
}

// MARK: - ChannelNotificationServiceTests

@Suite("Channel notifications 2.0", .serialized)
struct ChannelNotificationServiceTests {

    @Test("First poll establishes the baseline without notifying and advances the throttle timestamp")
    func firstPollEstablishesBaseline() async {
        ChannelNotificationStubURLProtocol.reset()
        ChannelNotificationStubURLProtocol.responses["UC1"] = makeRSS(
            channelName: "Channel One", videoIDs: ["v2", "v1"])
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let capture = ChannelNotificationCapture()
        let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)
        let deps = makeDependencies(defaults: defaults, session: makeSession(), now: { fixedNow }, capture: capture)

        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "Channel One")], enabled: true, dependencies: deps)

        #expect(ChannelNotificationStubURLProtocol.requestedChannelIDs == ["UC1"])
        #expect(capture.posted.isEmpty)
        #expect(ChannelNotificationSeenStore.seenIDs(for: "UC1", defaults: defaults) == ["v2", "v1"])
        #expect(defaults.object(forKey: ChannelNotificationService.lastPollKey) as? Date == fixedNow)
        #expect(ChannelNotificationSeenStore.unreadCount(defaults: defaults) == 0)
        #expect(capture.badges == [0])
    }

    @Test("New uploads post at most three notifications per channel per poll and do not duplicate later")
    func maxThreePerChannelAndNoDuplicates() async {
        ChannelNotificationStubURLProtocol.reset()
        ChannelNotificationStubURLProtocol.responses["UC1"] = makeRSS(
            channelName: "Channel One", videoIDs: ["v2", "v1"])
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let capture = ChannelNotificationCapture()
        var clock = Date(timeIntervalSince1970: 1_700_000_000)
        let deps = makeDependencies(defaults: defaults, session: makeSession(), now: { clock }, capture: capture)

        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "Channel One")], enabled: true, dependencies: deps)
        #expect(capture.posted.isEmpty)

        // Five new uploads since the baseline.
        ChannelNotificationStubURLProtocol.responses["UC1"] = makeRSS(
            channelName: "Channel One", videoIDs: ["v9", "v8", "v7", "v6", "v5", "v4", "v3"])
        clock = clock.addingTimeInterval(20 * 60)
        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "Channel One")], enabled: true, dependencies: deps)

        #expect(capture.posted.count == 3)
        #expect(capture.posted.map(\.videoID) == ["v9", "v8", "v7"])
        #expect(capture.posted.allSatisfy { $0.channelID == "UC1" })
        #expect(
            capture.posted.map(\.identifier) == [
                "channel-upload-v9", "channel-upload-v8", "channel-upload-v7",
            ])
        #expect(ChannelNotificationSeenStore.unreadCount(defaults: defaults) == 3)
        #expect(capture.badges.last == 3)
        // All feed IDs, including the two that exceeded the cap, were marked seen.
        #expect(
            ChannelNotificationSeenStore.seenIDs(for: "UC1", defaults: defaults).isSuperset(of: [
                "v9", "v8", "v7", "v6", "v5", "v4", "v3",
            ]))

        // A later poll with the same feed must not re-notify or add unread.
        clock = clock.addingTimeInterval(20 * 60)
        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "Channel One")], enabled: true, dependencies: deps)
        #expect(capture.posted.count == 3)
        #expect(ChannelNotificationSeenStore.unreadCount(defaults: defaults) == 0)
        #expect(capture.badges.last == 0)
    }

    @Test("Muted channels are skipped while other channels are polled")
    func mutedChannelsAreSkipped() async {
        ChannelNotificationStubURLProtocol.reset()
        ChannelNotificationStubURLProtocol.responses["UC1"] = makeRSS(channelName: "One", videoIDs: ["a1"])
        ChannelNotificationStubURLProtocol.responses["UC2"] = makeRSS(channelName: "Two", videoIDs: ["b1"])
        ChannelNotificationStubURLProtocol.responses["UC3"] = makeRSS(channelName: "Three", videoIDs: ["c1"])
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        ChannelNotificationSeenStore.setMuted(true, channelId: "UC2", defaults: defaults)
        let capture = ChannelNotificationCapture()
        let deps = makeDependencies(
            defaults: defaults, session: makeSession(), now: { Date(timeIntervalSince1970: 1_700_000_000) },
            capture: capture)

        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "One"), ("UC2", "Two"), ("UC3", "Three")], enabled: true, dependencies: deps)

        #expect(ChannelNotificationStubURLProtocol.requestedChannelIDs == ["UC1", "UC3"])
        #expect(ChannelNotificationSeenStore.hasBaseline(for: "UC1", defaults: defaults))
        #expect(!ChannelNotificationSeenStore.hasBaseline(for: "UC2", defaults: defaults))
        #expect(ChannelNotificationSeenStore.hasBaseline(for: "UC3", defaults: defaults))
    }

    @Test("All channels beyond 25 are polled and channel order rotates round-robin")
    func allChannelsPolledRoundRobin() async {
        ChannelNotificationStubURLProtocol.reset()
        let channels: [(id: String, title: String)] = (1...30).map { index in
            let id = "UC\(String(format: "%02d", index))"
            ChannelNotificationStubURLProtocol.responses[id] = makeRSS(
                channelName: "Channel \(index)", videoIDs: ["v\(index)"])
            return (id, "Channel \(index)")
        }
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let capture = ChannelNotificationCapture()
        let deps = makeDependencies(
            defaults: defaults, session: makeSession(), now: { Date(timeIntervalSince1970: 1_700_000_000) },
            capture: capture)

        await ChannelNotificationService.pollIfNeeded(channels: channels, enabled: true, dependencies: deps)

        #expect(ChannelNotificationStubURLProtocol.requestedChannelIDs.count == 30)
        #expect(Set(ChannelNotificationStubURLProtocol.requestedChannelIDs) == Set(channels.map(\.id)))
        #expect(ChannelNotificationStubURLProtocol.requestedChannelIDs.first == "UC01")

        // Seed the cursor to the third channel; next poll starts there and wraps.
        ChannelNotificationStubURLProtocol.requestedChannelIDs = []
        defaults.set(2, forKey: ChannelNotificationService.roundRobinCursorKey)
        let deps2 = makeDependencies(
            defaults: defaults, session: makeSession(),
            now: { Date(timeIntervalSince1970: 1_700_000_000).addingTimeInterval(20 * 60) }, capture: capture)

        await ChannelNotificationService.pollIfNeeded(
            channels: Array(channels.prefix(3)), enabled: true, dependencies: deps2)
        #expect(ChannelNotificationStubURLProtocol.requestedChannelIDs == ["UC03", "UC01", "UC02"])
        #expect(defaults.integer(forKey: ChannelNotificationService.roundRobinCursorKey) == 0)
    }

    @Test("Throttle skips polls within 15 minutes and resumes after the interval")
    func throttleSkipsWithinInterval() async {
        ChannelNotificationStubURLProtocol.reset()
        ChannelNotificationStubURLProtocol.responses["UC1"] = makeRSS(channelName: "One", videoIDs: ["v1"])
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let capture = ChannelNotificationCapture()
        var clock = Date(timeIntervalSince1970: 1_700_000_000)
        let deps = makeDependencies(defaults: defaults, session: makeSession(), now: { clock }, capture: capture)

        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "One")], enabled: true, dependencies: deps)
        #expect(ChannelNotificationStubURLProtocol.requestedChannelIDs == ["UC1"])

        ChannelNotificationStubURLProtocol.requestedChannelIDs = []
        clock = clock.addingTimeInterval(5 * 60)
        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "One")], enabled: true, dependencies: deps)
        #expect(ChannelNotificationStubURLProtocol.requestedChannelIDs.isEmpty)

        clock = clock.addingTimeInterval(11 * 60)
        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "One")], enabled: true, dependencies: deps)
        #expect(ChannelNotificationStubURLProtocol.requestedChannelIDs == ["UC1"])
    }

    @Test("Throttle timestamp is not recorded when disabled, empty or all channels are muted")
    func throttleTimestampOnlyAfterAttempt() async {
        ChannelNotificationStubURLProtocol.reset()
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let capture = ChannelNotificationCapture()
        let deps = makeDependencies(
            defaults: defaults, session: makeSession(), now: { Date(timeIntervalSince1970: 1_700_000_000) },
            capture: capture)

        await ChannelNotificationService.pollIfNeeded(channels: [("UC1", "One")], enabled: false, dependencies: deps)
        #expect(defaults.object(forKey: ChannelNotificationService.lastPollKey) == nil)

        await ChannelNotificationService.pollIfNeeded(channels: [], enabled: true, dependencies: deps)
        #expect(defaults.object(forKey: ChannelNotificationService.lastPollKey) == nil)

        ChannelNotificationSeenStore.setMuted(true, channelId: "UC1", defaults: defaults)
        await ChannelNotificationService.pollIfNeeded(channels: [("UC1", "One")], enabled: true, dependencies: deps)
        #expect(defaults.object(forKey: ChannelNotificationService.lastPollKey) == nil)
        #expect(ChannelNotificationStubURLProtocol.requestedChannelIDs.isEmpty)
    }

    @Test("Failed network poll attempt still advances the throttle timestamp")
    func failedAttemptAdvancesTimestamp() async {
        ChannelNotificationStubURLProtocol.reset()
        ChannelNotificationStubURLProtocol.failingChannelIDs = ["UC1"]
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let capture = ChannelNotificationCapture()
        let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)
        let deps = makeDependencies(
            defaults: defaults, session: makeSession(), now: { fixedNow }, capture: capture)

        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "One")], enabled: true, dependencies: deps)

        #expect(ChannelNotificationStubURLProtocol.requestedChannelIDs == ["UC1"])
        #expect(defaults.object(forKey: ChannelNotificationService.lastPollKey) as? Date == fixedNow)
        #expect(capture.posted.isEmpty)
    }

    @Test("Unread count and badge accumulate across channels and reset on the next poll")
    func unreadAccumulatesAcrossChannels() async {
        ChannelNotificationStubURLProtocol.reset()
        ChannelNotificationStubURLProtocol.responses["UC1"] = makeRSS(channelName: "One", videoIDs: ["a1"])
        ChannelNotificationStubURLProtocol.responses["UC2"] = makeRSS(channelName: "Two", videoIDs: ["b1"])
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let capture = ChannelNotificationCapture()
        var clock = Date(timeIntervalSince1970: 1_700_000_000)
        let deps = makeDependencies(defaults: defaults, session: makeSession(), now: { clock }, capture: capture)

        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "One"), ("UC2", "Two")], enabled: true, dependencies: deps)
        #expect(capture.posted.isEmpty)

        ChannelNotificationStubURLProtocol.responses["UC1"] = makeRSS(
            channelName: "One", videoIDs: ["a3", "a2", "a1"])
        ChannelNotificationStubURLProtocol.responses["UC2"] = makeRSS(
            channelName: "Two", videoIDs: ["b2", "b1"])
        clock = clock.addingTimeInterval(20 * 60)
        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "One"), ("UC2", "Two")], enabled: true, dependencies: deps)

        #expect(capture.posted.count == 3)
        #expect(ChannelNotificationSeenStore.unreadCount(defaults: defaults) == 3)
        #expect(capture.badges.last == 3)

        // Next poll (even throttled) clears the badge and unread count.
        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "One"), ("UC2", "Two")], enabled: true, dependencies: deps)
        #expect(ChannelNotificationSeenStore.unreadCount(defaults: defaults) == 0)
        #expect(capture.badges.last == 0)
    }

    @Test("Tapping a notification clears unread/badge, removes delivered for the thread and records the pending video")
    func tapClearsStateAndRecordsPendingVideo() async {
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let (appGroupSuite, appGroupDefaults) = makeDefaults()
        defer { appGroupDefaults.removePersistentDomain(forName: appGroupSuite) }
        ChannelNotificationSeenStore.addUnread(4, defaults: defaults)
        let capture = ChannelNotificationCapture()
        let deps = makeDependencies(
            defaults: defaults, session: makeSession(), now: { Date(timeIntervalSince1970: 1_700_000_000) },
            capture: capture)
        let notificationCenter = NotificationCenter()
        let observer = notificationCenter.addObserver(
            forName: .tufeinOpenVideoFromNotification, object: nil, queue: nil
        ) { note in
            capture.notificationUserInfo = note.userInfo
        }
        defer { notificationCenter.removeObserver(observer) }

        let tap = await ChannelNotificationService.handleTap(
            userInfo: ["videoId": "vid1", "channelId": "UC1"],
            threadIdentifier: "UC1",
            requestIdentifier: "channel-upload-vid1",
            dependencies: deps,
            appGroupDefaults: appGroupDefaults,
            notificationCenter: notificationCenter
        )

        #expect(tap?.videoID == "vid1")
        #expect(tap?.channelID == "UC1")
        #expect(ChannelNotificationSeenStore.unreadCount(defaults: defaults) == 0)
        #expect(capture.badges == [0])
        #expect(
            capture.cleared == [
                ClearedNotification(channelID: "UC1", requestIdentifier: "channel-upload-vid1")
            ])
        #expect(appGroupDefaults.string(forKey: ChannelNotificationService.pendingVideoIDKey) == "vid1")
        #expect(capture.notificationUserInfo?["videoId"] as? String == "vid1")
        #expect(capture.notificationUserInfo?["channelId"] as? String == "UC1")
    }

    @Test("Tap falls back to the notification thread identifier when channelId is absent from userInfo")
    func tapFallsBackToThreadIdentifier() async {
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let capture = ChannelNotificationCapture()
        let deps = makeDependencies(
            defaults: defaults, session: makeSession(), now: { Date(timeIntervalSince1970: 1_700_000_000) },
            capture: capture)

        let tap = await ChannelNotificationService.handleTap(
            userInfo: ["videoId": "vid2"],
            threadIdentifier: "UC2",
            requestIdentifier: "channel-upload-vid2",
            dependencies: deps,
            notificationCenter: NotificationCenter()
        )

        #expect(tap?.videoID == "vid2")
        #expect(tap?.channelID == "UC2")
        #expect(capture.cleared == [ClearedNotification(channelID: "UC2", requestIdentifier: "channel-upload-vid2")])
    }

    @Test("Permission helper reflects the injected center status")
    func permissionStatusHelper() async {
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let capture = ChannelNotificationCapture()
        let deps = makeDependencies(
            defaults: defaults, session: makeSession(), now: { Date(timeIntervalSince1970: 1_700_000_000) },
            capture: capture)

        capture.permissionStatus = .authorized
        #expect(await ChannelNotificationService.authorizationStatus(dependencies: deps) == .authorized)
        #expect(await ChannelNotificationService.isAuthorized(dependencies: deps))

        capture.permissionStatus = .provisional
        #expect(await ChannelNotificationService.isAuthorized(dependencies: deps))

        capture.permissionStatus = .denied
        #expect(await ChannelNotificationService.authorizationStatus(dependencies: deps) == .denied)
        #expect(!(await ChannelNotificationService.isAuthorized(dependencies: deps)))

        capture.authorizationGranted = true
        await ChannelNotificationService.requestAuthorizationIfNeeded(dependencies: deps)
        #expect(capture.authorizationGranted)
    }

    #if canImport(UserNotifications)
    @Test("Scheduled notification content uses channelId as threadIdentifier and includes deep-link userInfo")
    func notificationContentUsesThreadIdentifier() {
        let payload = ChannelNotificationPayload(
            identifier: "channel-upload-vid9",
            title: "Channel One",
            body: "Title vid9",
            videoID: "vid9",
            channelID: "UC1",
            index: 1
        )
        let content = ChannelNotificationService.notificationContent(for: payload)
        #expect(content.threadIdentifier == "UC1")
        #expect(content.userInfo["videoId"] as? String == "vid9")
        #expect(content.userInfo["channelId"] as? String == "UC1")
        #expect(content.title == "Channel One")
        #expect(content.body == "Title vid9")
    }

    @Test("UNAuthorizationStatus maps to cross-platform permission status")
    func permissionStatusMapping() {
        #expect(ChannelNotificationService.permissionStatus(from: .notDetermined) == .notDetermined)
        #expect(ChannelNotificationService.permissionStatus(from: .denied) == .denied)
        #expect(ChannelNotificationService.permissionStatus(from: .authorized) == .authorized)
        #expect(ChannelNotificationService.permissionStatus(from: .provisional) == .provisional)
        #expect(ChannelNotificationService.permissionStatus(from: .authorized).isAuthorized)
        #expect(ChannelNotificationService.permissionStatus(from: .provisional).isAuthorized)
        #expect(!ChannelNotificationService.permissionStatus(from: .denied).isAuthorized)
        #expect(!ChannelNotificationService.permissionStatus(from: .notDetermined).isAuthorized)
        #if os(iOS)
        #expect(ChannelNotificationService.permissionStatus(from: .ephemeral) == .ephemeral)
        #expect(ChannelNotificationService.permissionStatus(from: .ephemeral).isAuthorized)
        #endif
    }
    #endif

    // MARK: - Background refresh (YT-09)

    @Test("Background poll preserves unread/badge while foreground poll still resets them")
    func backgroundPollPreservesUnreadAndBadge() async {
        ChannelNotificationStubURLProtocol.reset()
        ChannelNotificationStubURLProtocol.responses["UC1"] = makeRSS(channelName: "One", videoIDs: ["v1"])
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let capture = ChannelNotificationCapture()
        var clock = Date(timeIntervalSince1970: 1_700_000_000)
        let deps = makeDependencies(defaults: defaults, session: makeSession(), now: { clock }, capture: capture)

        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "One")], enabled: true, dependencies: deps)
        #expect(ChannelNotificationSeenStore.unreadCount(defaults: defaults) == 0)
        #expect(capture.badges == [0])

        ChannelNotificationStubURLProtocol.responses["UC1"] = makeRSS(
            channelName: "One", videoIDs: ["v3", "v2", "v1"])
        clock = clock.addingTimeInterval(20 * 60)
        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "One")], enabled: true, resetUnreadBeforePoll: false,
            dependencies: deps)
        #expect(capture.posted.map(\.videoID) == ["v3", "v2"])
        #expect(ChannelNotificationSeenStore.unreadCount(defaults: defaults) == 2)
        #expect(capture.badges == [0, 2])

        // Throttled background poll must not clear unread/badge.
        clock = clock.addingTimeInterval(5 * 60)
        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "One")], enabled: true, resetUnreadBeforePoll: false,
            dependencies: deps)
        #expect(ChannelNotificationSeenStore.unreadCount(defaults: defaults) == 2)
        #expect(capture.badges == [0, 2])

        // Non-throttled background poll with no new uploads also preserves them.
        clock = clock.addingTimeInterval(20 * 60)
        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "One")], enabled: true, resetUnreadBeforePoll: false,
            dependencies: deps)
        #expect(ChannelNotificationSeenStore.unreadCount(defaults: defaults) == 2)
        #expect(capture.badges == [0, 2])

        // Foreground poll still clears unread/badge (existing behavior).
        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "One")], enabled: true, dependencies: deps)
        #expect(ChannelNotificationSeenStore.unreadCount(defaults: defaults) == 0)
        #expect(capture.badges == [0, 2, 0])
    }

    @Test("Background refresh reads persisted channels, polls once due and returns the next schedule")
    func backgroundRunUsesPersistedChannels() async {
        ChannelNotificationStubURLProtocol.reset()
        ChannelNotificationStubURLProtocol.responses["UC1"] = makeRSS(channelName: "One", videoIDs: ["v1"])
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        ChannelNotificationSubscriptionStore.save(
            [ChannelNotificationChannel(id: "UC1", title: "One")], defaults: defaults)
        let capture = ChannelNotificationCapture()
        capture.permissionStatus = .authorized
        var clock = Date(timeIntervalSince1970: 1_700_000_000)
        let deps = makeDependencies(
            defaults: defaults, session: makeSession(), now: { clock }, capture: capture)

        let first = await ChannelNotificationService.runBackgroundRefresh(
            enabled: true, now: clock, defaults: defaults, dependencies: deps)
        #expect(first.shouldSchedule)
        // Returned plan is for the *next* refresh after this poll advanced lastPoll.
        #expect(!first.isDue)
        #expect(first.earliestBeginDate == clock.addingTimeInterval(ChannelNotificationService.throttleInterval))
        #expect(ChannelNotificationStubURLProtocol.requestedChannelIDs == ["UC1"])
        #expect(ChannelNotificationSeenStore.unreadCount(defaults: defaults) == 0)
        #expect(capture.badges.isEmpty)
        #expect(defaults.object(forKey: ChannelNotificationService.lastPollKey) as? Date == clock)

        ChannelNotificationStubURLProtocol.responses["UC1"] = makeRSS(
            channelName: "One", videoIDs: ["v2", "v1"])
        clock = clock.addingTimeInterval(20 * 60)
        let second = await ChannelNotificationService.runBackgroundRefresh(
            enabled: true, now: clock, defaults: defaults, dependencies: deps)
        #expect(second.shouldSchedule)
        #expect(!second.isDue)
        #expect(second.earliestBeginDate == clock.addingTimeInterval(ChannelNotificationService.throttleInterval))
        #expect(capture.posted.map(\.videoID) == ["v2"])
        #expect(ChannelNotificationSeenStore.unreadCount(defaults: defaults) == 1)
        #expect(capture.badges == [1])

        // Disabled, unauthorized and channel-less states skip polling.
        ChannelNotificationStubURLProtocol.requestedChannelIDs = []
        capture.permissionStatus = .denied
        let denied = await ChannelNotificationService.runBackgroundRefresh(
            enabled: true, now: clock.addingTimeInterval(3600), defaults: defaults, dependencies: deps)
        #expect(!denied.shouldSchedule)
        #expect(denied.skipReason == .notAuthorized)
        #expect(ChannelNotificationStubURLProtocol.requestedChannelIDs.isEmpty)

        capture.permissionStatus = .authorized
        let disabled = await ChannelNotificationService.runBackgroundRefresh(
            enabled: false, now: clock.addingTimeInterval(3600), defaults: defaults, dependencies: deps)
        #expect(disabled.skipReason == .disabled)
        #expect(ChannelNotificationStubURLProtocol.requestedChannelIDs.isEmpty)

        ChannelNotificationSubscriptionStore.save([], defaults: defaults)
        let empty = await ChannelNotificationService.runBackgroundRefresh(
            enabled: true, now: clock.addingTimeInterval(3600), defaults: defaults, dependencies: deps)
        #expect(empty.skipReason == .noChannels)
    }
}
