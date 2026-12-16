import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - HistoryRecordingPolicyTests (VX-01)

@Suite("HistoryRecordingPolicy", .serialized)
struct HistoryRecordingPolicyTests {

    @Test("default settings allow recording")
    func defaultAllows() {
        let settings = AppSettings()
        #expect(HistoryRecordingPolicy.allowsRecording(settings: settings))
        #expect(!HistoryRecordingPolicy.isSuppressed(settings: settings))
        #expect(!settings.isHistoryRecordingSuppressed)
    }

    @Test("global incognito suppresses all history writes")
    func globalIncognitoSuppresses() {
        var settings = AppSettings()
        settings.incognitoModeEnabled = true
        #expect(HistoryRecordingPolicy.isSuppressed(settings: settings))
        #expect(!HistoryRecordingPolicy.allowsRecording(settings: settings))
        #expect(!HistoryRecordingPolicy.allowsLocalHistory(settings: settings))
        #expect(settings.isHistoryRecordingSuppressed)
    }

    @Test("disabled history suppresses writes")
    func disabledHistorySuppresses() {
        var settings = AppSettings()
        settings.historyState = .disabled
        #expect(HistoryRecordingPolicy.isSuppressed(settings: settings))
        #expect(!HistoryRecordingPolicy.allowsRecording(settings: settings))
    }

    @Test("per-video incognito suppresses only that context")
    func perVideoIncognito() {
        let settings = AppSettings()
        #expect(HistoryRecordingPolicy.allowsRecording(settings: settings))
        #expect(HistoryRecordingPolicy.isSuppressed(settings: settings, perVideoIncognito: true))
        #expect(!HistoryRecordingPolicy.allowsRecording(settings: settings, perVideoIncognito: true))
        #expect(!settings.allowsHistoryRecording(perVideoIncognito: true))
    }
}

// MARK: - WatchtimeTracker suppression

private final class SuppressionCountingURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var urls: [URL] = []

    static func reset() {
        lock.withLock { urls = [] }
    }

    static func count() -> Int {
        lock.withLock { urls.count }
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        Self.lock.withLock { Self.urls.append(url) }
        guard
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
@Suite("WatchtimeTracker suppression (VX-01)", .serialized)
struct WatchtimeTrackerSuppressionTests {

    private func makeTracker() -> WatchtimeTracker {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SuppressionCountingURLProtocol.self]
        let api = InnerTubeAPI(authToken: "fake-token", session: URLSession(configuration: config))
        let tracker = WatchtimeTracker(api: api)
        _ = tracker.transition(
            to: "suppressed-\(UUID().uuidString)", cpn: "cpn", flushPosition: 0, flushDuration: 0)
        let bound = URL(string: "https://s.youtube.com/api/stats/watchtime?ei=E&vm=V&of=O")!
        tracker.setTrackingURLs(PlaybackTrackingURLs(playbackURL: bound, watchtimeURL: bound))
        return tracker
    }

    @Test("suppressed tracker sends no watchtime pings and no seek pings")
    func suppressedTrackerDoesNotReport() async {
        SuppressionCountingURLProtocol.reset()
        let tracker = makeTracker()
        tracker.setHistorySuppressed(true)

        await tracker.checkpoint(position: 10, duration: 1000)
        await tracker.checkpointIfDue(position: 990, duration: 1000)
        await tracker.recordSeek(to: 5, from: 10, duration: 1000)

        #expect(SuppressionCountingURLProtocol.count() == 0)
    }

    @Test("suppressed transition drops old session without flushing")
    func suppressedTransitionDoesNotFlush() async {
        SuppressionCountingURLProtocol.reset()
        let tracker = makeTracker()
        await tracker.checkpoint(position: 10, duration: 1000)
        let before = SuppressionCountingURLProtocol.count()
        #expect(before > 0)

        tracker.setHistorySuppressed(true)
        let flush = tracker.transition(
            to: "next-\(UUID().uuidString)", cpn: "cpn2", flushPosition: 500, flushDuration: 1000)
        await flush()

        #expect(SuppressionCountingURLProtocol.count() == before)
    }

    @Test("reset drops session so later checkpoint is a no-op")
    func resetDropsSession() async {
        SuppressionCountingURLProtocol.reset()
        let tracker = makeTracker()
        tracker.reset()
        await tracker.checkpoint(position: 10, duration: 1000)
        #expect(SuppressionCountingURLProtocol.count() == 0)
    }
}
