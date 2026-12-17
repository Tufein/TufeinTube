import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - Fixtures

private func makeTextChatRenderer(
    id: String, author: String, text: String, timestampUsec: String
) -> [String: Any] {
    [
        "liveChatTextMessageRenderer": [
            "id": id,
            "authorName": ["simpleText": author],
            "message": ["runs": [["text": text]]],
            "timestampUsec": timestampUsec,
            "authorPhoto": [
                "thumbnails": [["url": "https://example.com/avatar.jpg", "width": 48, "height": 48]]
            ],
        ]
    ]
}

private func makePaidChatRenderer(
    id: String, author: String, text: String, amount: String, timestampUsec: String
) -> [String: Any] {
    [
        "liveChatPaidRenderer": [
            "id": id,
            "authorName": ["runs": [["text": author]]],
            "message": ["simpleText": text],
            "purchaseAmountText": ["simpleText": amount],
            "timestampUsec": timestampUsec,
        ]
    ]
}

private func makeLiveChatResponse(
    messages: [[String: Any]], continuation: String?, includeUnknown: Bool = false,
    pollTimeoutMs: Int? = nil
) throws -> Data {
    var actions: [[String: Any]] = messages.map {
        ["addChatItemAction": ["item": $0]]
    }
    if includeUnknown {
        actions.append([
            "addChatItemAction": [
                "item": ["liveChatViewerEngagementMessageRenderer": ["id": "ignored", "message": ["simpleText": "hi"]]]
            ]
        ])
    }
    var live: [String: Any] = ["actions": actions]
    if let continuation, let pollTimeoutMs {
        live["continuations"] = [
            ["timedContinuationData": ["continuation": continuation, "timeoutMs": pollTimeoutMs]]
        ]
    } else if let continuation {
        live["continuations"] = [
            ["invalidationContinuationData": ["continuation": continuation]]
        ]
    }
    return try JSONSerialization.data(
        withJSONObject: ["continuationContents": ["liveChatContinuation": live]])
}

private func makeNextWithLiveChat(liveChatToken: String) throws -> Data {
    let json: [String: Any] = [
        "engagementPanels": [
            [
                "engagementPanelSectionListRenderer": [
                    "panelIdentifier": "live-chat",
                    "content": [
                        "liveChatRenderer": [
                            "continuations": [
                                ["reloadContinuationData": ["continuation": liveChatToken]]
                            ]
                        ]
                    ],
                ]
            ]
        ]
    ]
    return try JSONSerialization.data(withJSONObject: json)
}

private func makeNextWithLiveInfoAndChat(liveChatToken: String) throws -> Data {
    let json: [String: Any] = [
        "contents": [
            "twoColumnWatchNextResults": [
                "results": [
                    "results": [
                        "contents": [
                            [
                                "videoPrimaryInfoRenderer": [
                                    "viewCount": [
                                        "videoViewCountRenderer": [
                                            "shortViewCount": ["runs": [["text": "42 watching"]]],
                                            "isLive": true,
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ],
        "engagementPanels": [
            [
                "engagementPanelSectionListRenderer": [
                    "panelIdentifier": "live-chat",
                    "content": [
                        "liveChatRenderer": [
                            "continuations": [
                                ["reloadContinuationData": ["continuation": liveChatToken]]
                            ]
                        ]
                    ],
                ]
            ]
        ],
    ]
    return try JSONSerialization.data(withJSONObject: json)
}

private extension URLRequest {
    func liveChatBodyData() -> Data? {
        if let body = httpBody { return body }
        guard let stream = httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: bufferSize)
            if read > 0 { data.append(buffer, count: read) } else { break }
        }
        return data
    }
}

// MARK: - Poll interval parsing (YT-07)

@Suite("Live chat poll interval parsing")
struct LiveChatPollIntervalParsingTests {

    private func makePageJSON(continuations: [[String: Any]]?) -> [String: Any] {
        var live: [String: Any] = ["actions": []]
        if let continuations { live["continuations"] = continuations }
        return ["continuationContents": ["liveChatContinuation": live]]
    }

    @Test("timedContinuationData timeoutMs is parsed")
    func parsesTimedTimeoutMs() async throws {
        let api = InnerTubeAPI()
        let json = makePageJSON(continuations: [
            ["timedContinuationData": ["continuation": "N1", "timeoutMs": 7_000]]
        ])
        let page = try await api.parseLiveChatPageForTesting(json)
        #expect(page.continuation == "N1")
        #expect(page.pollIntervalMs == 7_000)
    }

    @Test("timedContinuationData timeoutMs as a numeric string is parsed")
    func parsesStringTimeoutMs() async throws {
        let api = InnerTubeAPI()
        let json = makePageJSON(continuations: [
            ["timedContinuationData": ["continuation": "N1", "timeoutMs": "9000"]]
        ])
        let page = try await api.parseLiveChatPageForTesting(json)
        #expect(page.pollIntervalMs == 9_000)
    }

    @Test("nextContinuationData timeoutMs is used when no timed entry exists")
    func parsesNextContinuationTimeoutMs() async throws {
        let api = InnerTubeAPI()
        let json = makePageJSON(continuations: [
            ["nextContinuationData": ["continuation": "N1", "timeoutMs": 3_000]]
        ])
        let page = try await api.parseLiveChatPageForTesting(json)
        #expect(page.pollIntervalMs == 3_000)
    }

    @Test("timed timeout is preferred over next timeout")
    func timedPreferredOverNext() async throws {
        let api = InnerTubeAPI()
        let json = makePageJSON(continuations: [
            ["nextContinuationData": ["continuation": "N1", "timeoutMs": 3_000]],
            ["timedContinuationData": ["continuation": "N1", "timeoutMs": 7_000]],
        ])
        let page = try await api.parseLiveChatPageForTesting(json)
        #expect(page.pollIntervalMs == 7_000)
    }

    @Test("absent timeout yields nil so callers use their default interval")
    func absentTimeoutIsNil() async throws {
        let api = InnerTubeAPI()
        let json = makePageJSON(continuations: [
            ["invalidationContinuationData": ["continuation": "N1"]]
        ])
        let page = try await api.parseLiveChatPageForTesting(json)
        #expect(page.pollIntervalMs == nil)
    }

    @Test("out-of-range server timeouts are clamped in the parsed page")
    func parsedTimeoutClamped() async throws {
        let api = InnerTubeAPI()
        let low = makePageJSON(continuations: [
            ["timedContinuationData": ["continuation": "N1", "timeoutMs": 10]]
        ])
        #expect(try await api.parseLiveChatPageForTesting(low).pollIntervalMs == 1_000)
        let high = makePageJSON(continuations: [
            ["timedContinuationData": ["continuation": "N1", "timeoutMs": 999_999]]
        ])
        #expect(try await api.parseLiveChatPageForTesting(high).pollIntervalMs == 30_000)
    }

    @Test("LiveChatPage.clampedPollIntervalMs bounds values and preserves nil")
    func clampHelper() {
        #expect(LiveChatPage.clampedPollIntervalMs(nil) == nil)
        #expect(LiveChatPage.clampedPollIntervalMs(0) == 1_000)
        #expect(LiveChatPage.clampedPollIntervalMs(999) == 1_000)
        #expect(LiveChatPage.clampedPollIntervalMs(1_000) == 1_000)
        #expect(LiveChatPage.clampedPollIntervalMs(5_000) == 5_000)
        #expect(LiveChatPage.clampedPollIntervalMs(30_000) == 30_000)
        #expect(LiveChatPage.clampedPollIntervalMs(30_001) == 30_000)
        // The model init clamps too, so direct constructions are safe.
        #expect(LiveChatPage(messages: [], continuation: nil, pollIntervalMs: 1).pollIntervalMs == 1_000)
        #expect(LiveChatPage(messages: [], continuation: nil).pollIntervalMs == nil)
    }

    @Test("exponential backoff doubles per failure, clamps base, and caps")
    func backoffPolicy() {
        typealias Backoff = LiveChatController.PollBackoff
        // Success cadence / first failure: the (clamped) base interval.
        #expect(Backoff.delayMs(failureCount: 0, baseMs: 5_000) == 5_000)
        #expect(Backoff.delayMs(failureCount: 1, baseMs: 5_000) == 5_000)
        #expect(Backoff.delayMs(failureCount: 2, baseMs: 5_000) == 10_000)
        #expect(Backoff.delayMs(failureCount: 3, baseMs: 5_000) == 20_000)
        #expect(Backoff.delayMs(failureCount: 4, baseMs: 5_000) == 40_000)
        #expect(Backoff.delayMs(failureCount: 5, baseMs: 5_000) == 60_000)
        #expect(Backoff.delayMs(failureCount: 12, baseMs: 5_000) == 60_000)
        // Base clamped into the poll bounds before doubling.
        #expect(Backoff.delayMs(failureCount: 1, baseMs: 10) == 1_000)
        #expect(Backoff.delayMs(failureCount: 1, baseMs: 999_999) == 30_000)
        #expect(Backoff.delayMs(failureCount: 2, baseMs: 999_999) == 60_000)
    }
}

// MARK: - Polling controller behaviour (YT-07)
//
// `.serialized` only serializes within a suite, so under `--parallel` this
// suite runs concurrently with `LiveChatServiceTests`. It therefore uses its
// own URLProtocol stub (own statics) instead of sharing `LiveChatStubURLProtocol`.

private final class LiveChatPollingStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var liveChatResponses: [String: (statusCode: Int, body: Data)] = [:]
    nonisolated(unsafe) static var capturedContinuationTokens: [String] = []

    static func reset() {
        liveChatResponses = [:]
        capturedContinuationTokens = []
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url?.absoluteString ?? ""
        let bodyData = request.liveChatBodyData()
        if url.contains("live_chat/get_live_chat"), let bodyData,
            let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
            let token = json["continuation"] as? String
        {
            Self.capturedContinuationTokens.append(token)
            let response = Self.liveChatResponses[token] ?? (200, Data("{}".utf8))
            respond(statusCode: response.0, body: response.1)
            return
        }
        respond(statusCode: 200, body: Data("{}".utf8))
    }

    private func respond(statusCode: Int, body: Data) {
        guard let url = request.url,
            let response = HTTPURLResponse(
                url: url, statusCode: statusCode, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("Live chat polling", .serialized)
@MainActor
struct LiveChatPollingTests {
    /// Routes this suite's stub references to the polling-specific stub above.
    private typealias LiveChatStubURLProtocol = LiveChatPollingStubURLProtocol

    private func makeAPI() -> InnerTubeAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LiveChatStubURLProtocol.self]
        let session = URLSession(configuration: config)
        return InnerTubeAPI(authToken: nil, session: session)
    }

    /// Polls a condition across yields (never a fixed sleep) with a bounded
    /// budget so a broken loop fails the test instead of hanging it.
    private func waitUntil(_ condition: () -> Bool, maxYields: Int = 5_000) async -> Bool {
        for _ in 0..<maxYields {
            if condition() { return true }
            await Task.yield()
        }
        return condition()
    }

    private func stubChain() throws {
        LiveChatStubURLProtocol.liveChatResponses["PT1"] = (
            200,
            try makeLiveChatResponse(
                messages: [
                    makeTextChatRenderer(id: "a", author: "A", text: "one", timestampUsec: "1700000000000000")
                ],
                continuation: "PT2", pollTimeoutMs: 7_000)
        )
        LiveChatStubURLProtocol.liveChatResponses["PT2"] = (
            200,
            try makeLiveChatResponse(
                messages: [
                    makeTextChatRenderer(id: "b", author: "B", text: "two", timestampUsec: "1700000001000000")
                ],
                continuation: "PT3", pollTimeoutMs: 9_000)
        )
        LiveChatStubURLProtocol.liveChatResponses["PT3"] = (
            200,
            try makeLiveChatResponse(
                messages: [
                    makeTextChatRenderer(id: "c", author: "C", text: "three", timestampUsec: "1700000002000000")
                ],
                continuation: "PT4")
        )
        LiveChatStubURLProtocol.liveChatResponses["PT4"] = (
            200,
            try makeLiveChatResponse(
                messages: [
                    makeTextChatRenderer(id: "d", author: "D", text: "four", timestampUsec: "1700000003000000")
                ],
                continuation: "PT4")
        )
    }

    @Test("polling sleeps the server interval, then fetches the next page, repeat")
    func pollingCadenceAndIntervalPropagation() async throws {
        LiveChatStubURLProtocol.reset()
        try stubChain()
        let api = makeAPI()
        let controller = LiveChatController()
        var sleeps: [Duration] = []
        controller.sleep = { [weak controller] duration in
            sleeps.append(duration)
            if sleeps.count >= 2 { controller?.stopPolling() }
        }

        controller.startPolling(videoId: "VPOLL", continuation: "PT1", api: api)
        #expect(await waitUntil { !controller.isPolling })

        // First wait honours PT1's 7s, second honours PT2's 9s.
        #expect(sleeps == [.milliseconds(7_000), .milliseconds(9_000)])
        #expect(LiveChatStubURLProtocol.capturedContinuationTokens == ["PT1", "PT2"])
        #expect(controller.messages.map(\.id) == ["a", "b"])
        #expect(controller.pollIntervalMs == 9_000)
        #expect(controller.state == .loaded)
    }

    @Test("polling backs off exponentially on consecutive failures and keeps messages")
    func pollingFailureBackoff() async throws {
        LiveChatStubURLProtocol.reset()
        LiveChatStubURLProtocol.liveChatResponses["FT1"] = (
            200,
            try makeLiveChatResponse(
                messages: [
                    makeTextChatRenderer(id: "a", author: "A", text: "one", timestampUsec: "1700000000000000")
                ],
                continuation: "FTBAD")
        )
        LiveChatStubURLProtocol.liveChatResponses["FTBAD"] = (
            200, Data(#"{"error":{"code":400,"message":"chat disabled"}}"#.utf8)
        )
        let api = makeAPI()
        let controller = LiveChatController()
        var sleeps: [Duration] = []
        controller.sleep = { [weak controller] duration in
            sleeps.append(duration)
            if sleeps.count >= 3 { controller?.stopPolling() }
        }

        controller.startPolling(videoId: "VFAIL", continuation: "FT1", api: api)
        #expect(await waitUntil { !controller.isPolling })

        // Default 5s cadence, then backoff(1)=5s, backoff(2)=10s; stop in 3rd sleep.
        #expect(sleeps == [.milliseconds(5_000), .milliseconds(5_000), .milliseconds(10_000)])
        #expect(LiveChatStubURLProtocol.capturedContinuationTokens == ["FT1", "FTBAD", "FTBAD"])
        #expect(controller.messages.map(\.id) == ["a"])
        #expect(controller.state == .failed)
    }

    @Test("manual refresh during a polling sleep fetches immediately without overlap or duplicates")
    func manualRefreshDuringPollSleep() async throws {
        LiveChatStubURLProtocol.reset()
        try stubChain()
        let api = makeAPI()
        let controller = LiveChatController()
        var sleeps: [Duration] = []
        controller.sleep = { [weak controller] duration in
            sleeps.append(duration)
            if sleeps.count == 1 {
                // Simulates the Refresh button while the loop is sleeping:
                // must fetch PT2 right away; the loop then continues with PT3.
                await controller?.refresh(videoId: "VMAN", api: api)
            }
            if sleeps.count >= 2 { controller?.stopPolling() }
        }

        controller.startPolling(videoId: "VMAN", continuation: "PT1", api: api)
        #expect(await waitUntil { !controller.isPolling })

        #expect(LiveChatStubURLProtocol.capturedContinuationTokens == ["PT1", "PT2", "PT3"])
        #expect(controller.messages.map(\.id) == ["a", "b", "c"])
        #expect(sleeps.count == 2)
    }

    @Test("startPolling is idempotent for the same video and never overlaps requests")
    func startPollingIdempotent() async throws {
        LiveChatStubURLProtocol.reset()
        try stubChain()
        let api = makeAPI()
        let controller = LiveChatController()
        var sleeps: [Duration] = []
        controller.sleep = { [weak controller] duration in
            sleeps.append(duration)
            if sleeps.count >= 2 { controller?.stopPolling() }
        }

        controller.startPolling(videoId: "VIDEM", continuation: "PT1", api: api)
        controller.startPolling(videoId: "VIDEM", continuation: "PT1", api: api)
        controller.startPolling(videoId: "VIDEM", continuation: "PT1", api: api)
        #expect(await waitUntil { !controller.isPolling })

        // Exactly one PT1 fetch: the extra starts were no-ops.
        #expect(LiveChatStubURLProtocol.capturedContinuationTokens == ["PT1", "PT2"])
    }

    @Test("stopPolling cancels the loop so no further pages are fetched")
    func stopPollingStopsLoop() async throws {
        LiveChatStubURLProtocol.reset()
        try stubChain()
        let api = makeAPI()
        let controller = LiveChatController()
        // Real clock sleep via the default seam: the loop parks for 7s after
        // the first page; stopPolling must cancel that sleep promptly.
        controller.startPolling(videoId: "VSTOP", continuation: "PT1", api: api)
        #expect(await waitUntil { LiveChatStubURLProtocol.capturedContinuationTokens == ["PT1"] })

        controller.stopPolling()
        #expect(!controller.isPolling)

        // Give the cancelled loop every chance to (incorrectly) fetch PT2.
        for _ in 0..<200 { await Task.yield() }
        #expect(LiveChatStubURLProtocol.capturedContinuationTokens == ["PT1"])
    }
}
