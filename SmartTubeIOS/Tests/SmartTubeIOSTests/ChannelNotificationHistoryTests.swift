import Foundation
import SmartTubeIOSCore
import Testing

@testable import SmartTubeIOS

// MARK: - ChannelNotificationHistoryStoreTests

@Suite("Channel notification history store")
struct ChannelNotificationHistoryStoreTests {

    private func makeDefaults() -> (suite: String, defaults: UserDefaults) {
        let suite = "test-notification-history-\(UUID().uuidString)"
        return (suite, UserDefaults(suiteName: suite) ?? .standard)
    }

    private func entry(
        _ videoId: String,
        at seconds: TimeInterval,
        title: String? = nil
    ) -> ChannelNotificationHistoryEntry {
        ChannelNotificationHistoryEntry(
            videoId: videoId,
            channelId: "UC1",
            channelTitle: "Channel One",
            title: title ?? "Title \(videoId)",
            date: Date(timeIntervalSince1970: seconds)
        )
    }

    @Test("records newest first and persists across a fresh defaults instance")
    func newestFirstAndPersistenceRoundTrip() {
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        ChannelNotificationHistoryStore.record(entry("a", at: 1_700_000_100), defaults: defaults)
        ChannelNotificationHistoryStore.record(entry("b", at: 1_700_000_200), defaults: defaults)

        #expect(ChannelNotificationHistoryStore.entries(defaults: defaults).map(\.videoId) == ["b", "a"])

        // A fresh UserDefaults over the same suite must decode the same entries.
        let reloaded = UserDefaults(suiteName: suite) ?? .standard
        let persisted = ChannelNotificationHistoryStore.entries(defaults: reloaded)
        #expect(persisted.map(\.videoId) == ["b", "a"])
        #expect(persisted.first?.channelId == "UC1")
        #expect(persisted.first?.channelTitle == "Channel One")
        #expect(persisted.first?.title == "Title b")
        #expect(persisted.first?.date == Date(timeIntervalSince1970: 1_700_000_200))
        #expect(persisted.first?.isRead == false)
    }

    @Test("dedupes by videoId, refreshes fields and preserves the read flag")
    func dedupeByVideoId() {
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        ChannelNotificationHistoryStore.record(entry("a", at: 100, title: "Old A"), defaults: defaults)
        ChannelNotificationHistoryStore.record(entry("b", at: 200), defaults: defaults)
        #expect(ChannelNotificationHistoryStore.markRead(videoId: "a", defaults: defaults))

        ChannelNotificationHistoryStore.record(entry("a", at: 300, title: "New A"), defaults: defaults)

        let entries = ChannelNotificationHistoryStore.entries(defaults: defaults)
        #expect(entries.map(\.videoId) == ["a", "b"])
        #expect(entries.first?.title == "New A")
        #expect(entries.first?.isRead == true)
    }

    @Test("caps at maxEntries, evicting the oldest")
    func capsAtMaxEntries() {
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let base = Date(timeIntervalSince1970: 1_700_000_000)
        for index in 0..<(ChannelNotificationHistoryStore.maxEntries + 5) {
            ChannelNotificationHistoryStore.record(
                videoId: "v\(index)", channelId: "UC1", channelTitle: "Channel One",
                title: "Title \(index)", date: base.addingTimeInterval(TimeInterval(index)),
                defaults: defaults)
        }

        let entries = ChannelNotificationHistoryStore.entries(defaults: defaults)
        #expect(entries.count == ChannelNotificationHistoryStore.maxEntries)
        #expect(entries.first?.videoId == "v\(ChannelNotificationHistoryStore.maxEntries + 4)")
        #expect(entries.last?.videoId == "v5")
        #expect(!entries.contains { $0.videoId == "v0" })
    }

    @Test("clear removes everything, including the persisted payload")
    func clearEmptiesStore() {
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        ChannelNotificationHistoryStore.record(entry("a", at: 100), defaults: defaults)
        ChannelNotificationHistoryStore.clear(defaults: defaults)

        #expect(ChannelNotificationHistoryStore.entries(defaults: defaults).isEmpty)
        let reloaded = UserDefaults(suiteName: suite) ?? .standard
        #expect(ChannelNotificationHistoryStore.entries(defaults: reloaded).isEmpty)
    }

    @Test("remove deletes one entry and reports whether it existed")
    func removeSingleEntry() {
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        ChannelNotificationHistoryStore.record(entry("a", at: 100), defaults: defaults)
        ChannelNotificationHistoryStore.record(entry("b", at: 200), defaults: defaults)

        #expect(ChannelNotificationHistoryStore.remove(videoId: "a", defaults: defaults))
        #expect(!ChannelNotificationHistoryStore.remove(videoId: "a", defaults: defaults))
        #expect(ChannelNotificationHistoryStore.entries(defaults: defaults).map(\.videoId) == ["b"])
    }

    @Test("markRead flips one entry and pruneRead drops read entries")
    func markReadAndPrune() {
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        ChannelNotificationHistoryStore.record(entry("a", at: 100), defaults: defaults)
        ChannelNotificationHistoryStore.record(entry("b", at: 200), defaults: defaults)

        #expect(!ChannelNotificationHistoryStore.markRead(videoId: "missing", defaults: defaults))
        #expect(ChannelNotificationHistoryStore.markRead(videoId: "b", defaults: defaults))
        #expect(ChannelNotificationHistoryStore.entries(defaults: defaults).first?.isRead == true)

        ChannelNotificationHistoryStore.pruneRead(defaults: defaults)
        #expect(ChannelNotificationHistoryStore.entries(defaults: defaults).map(\.videoId) == ["a"])
    }

    @Test("blank video IDs are ignored and fields are trimmed with channel fallback")
    func trimsAndIgnoresBlankVideoId() {
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        ChannelNotificationHistoryStore.record(
            videoId: "  ", channelId: "UC1", channelTitle: "Channel One", title: "Blank",
            date: Date(timeIntervalSince1970: 100), defaults: defaults)
        ChannelNotificationHistoryStore.record(
            videoId: " v1 ", channelId: " UC9 ", channelTitle: "  ", title: " Title v1 ",
            date: Date(timeIntervalSince1970: 200), defaults: defaults)

        let entries = ChannelNotificationHistoryStore.entries(defaults: defaults)
        #expect(entries.map(\.videoId) == ["v1"])
        #expect(entries.first?.channelId == "UC9")
        #expect(entries.first?.channelTitle == "UC9")
        #expect(entries.first?.title == "Title v1")
    }
}

// MARK: - Service recording (serialized: stub URLProtocol holds static state)

private final class NotificationHistoryStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var responses: [String: Data] = [:]

    static func reset() {
        responses = [:]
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

private struct NotificationHistoryRecordingError: Error {}

private final class NotificationHistoryCapture: @unchecked Sendable {
    var posted: [ChannelNotificationPayload] = []
    var badges: [Int] = []
}

@Suite("Channel notification history recording", .serialized)
struct ChannelNotificationHistoryRecordingTests {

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
        config.protocolClasses = [NotificationHistoryStubURLProtocol.self]
        return URLSession(configuration: config)
    }

    private func makeDefaults() -> (suite: String, defaults: UserDefaults) {
        let suite = "test-notification-history-recording-\(UUID().uuidString)"
        return (suite, UserDefaults(suiteName: suite) ?? .standard)
    }

    @Test("scheduled notifications are recorded; the baseline poll records nothing")
    func recordsScheduledNotificationsOnly() async {
        NotificationHistoryStubURLProtocol.reset()
        NotificationHistoryStubURLProtocol.responses["UC1"] = makeRSS(
            channelName: "Channel One", videoIDs: ["v2", "v1"])
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let capture = NotificationHistoryCapture()
        var clock = Date(timeIntervalSince1970: 1_700_000_000)
        var deps = ChannelNotificationDependencies(
            defaults: defaults,
            session: makeSession(),
            now: { clock },
            postNotification: { capture.posted.append($0) },
            applyBadge: { _ in },
            clearDelivered: { _, _ in },
            permissionStatus: { .notDetermined },
            requestAuthorization: { false }
        )
        deps.recordNotificationHistory = { entry in
            ChannelNotificationHistoryStore.record(entry, defaults: defaults)
        }

        // Baseline poll establishes seen IDs without notifying or recording.
        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "Channel One")], enabled: true, dependencies: deps)
        #expect(capture.posted.isEmpty)
        #expect(ChannelNotificationHistoryStore.entries(defaults: defaults).isEmpty)

        // Five new uploads: the cap schedules (and records) only three.
        NotificationHistoryStubURLProtocol.responses["UC1"] = makeRSS(
            channelName: "Channel One", videoIDs: ["v9", "v8", "v7", "v6", "v5"])
        clock = clock.addingTimeInterval(20 * 60)
        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "Channel One")], enabled: true, dependencies: deps)

        #expect(capture.posted.map(\.videoID) == ["v9", "v8", "v7"])
        let history = ChannelNotificationHistoryStore.entries(defaults: defaults)
        #expect(history.map(\.videoId) == ["v9", "v8", "v7"])
        #expect(history.allSatisfy { $0.channelId == "UC1" && $0.channelTitle == "Channel One" })
        #expect(history.first?.title == "Title v9")
        #expect(history.first?.date == clock)
        #expect(history.allSatisfy { !$0.isRead })

        // A later poll with the same feed must not re-record.
        clock = clock.addingTimeInterval(20 * 60)
        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "Channel One")], enabled: true, dependencies: deps)
        #expect(ChannelNotificationHistoryStore.entries(defaults: defaults).map(\.videoId) == ["v9", "v8", "v7"])
    }

    @Test("a throwing history recorder does not break scheduling or the badge")
    func recordingFailureIsBestEffort() async {
        NotificationHistoryStubURLProtocol.reset()
        NotificationHistoryStubURLProtocol.responses["UC1"] = makeRSS(
            channelName: "Channel One", videoIDs: ["v1"])
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let capture = NotificationHistoryCapture()
        var clock = Date(timeIntervalSince1970: 1_700_000_000)
        var deps = ChannelNotificationDependencies(
            defaults: defaults,
            session: makeSession(),
            now: { clock },
            postNotification: { capture.posted.append($0) },
            applyBadge: { capture.badges.append($0) },
            clearDelivered: { _, _ in },
            permissionStatus: { .notDetermined },
            requestAuthorization: { false }
        )
        deps.recordNotificationHistory = { _ in throw NotificationHistoryRecordingError() }

        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "Channel One")], enabled: true, dependencies: deps)

        NotificationHistoryStubURLProtocol.responses["UC1"] = makeRSS(
            channelName: "Channel One", videoIDs: ["v3", "v2", "v1"])
        clock = clock.addingTimeInterval(20 * 60)
        await ChannelNotificationService.pollIfNeeded(
            channels: [("UC1", "Channel One")], enabled: true, dependencies: deps)

        #expect(capture.posted.map(\.videoID) == ["v3", "v2"])
        #expect(capture.badges.last == 2)
        #expect(ChannelNotificationSeenStore.unreadCount(defaults: defaults) == 2)
        #expect(ChannelNotificationHistoryStore.entries(defaults: defaults).isEmpty)
    }
}
