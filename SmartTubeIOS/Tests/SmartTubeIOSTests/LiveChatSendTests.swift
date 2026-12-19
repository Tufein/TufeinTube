import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - Fixtures (W12 verified send shape)
//
// Request/response shapes mirror the public sources cited in
// `InnerTubeAPI+LiveChat.swift` (YouTube.js `LiveChat.sendMessage`, Koda
// `LiveChat.sendLiveChatMessage`, masterchat `sendMessage`): send params ride
// in `sendLiveChatMessageEndpoint.params` under the first poll's
// `actionPanel.liveChatMessageInputRenderer.sendButton...` (or deep in the
// `/next` liveChatRenderer), the body is `{context, params, richMessage,
// clientMessageId}`, and acceptance echoes an `addChatItemAction`.

private func makeSendTextRenderer(
    id: String, author: String, text: String, timestampUsec: String = "1700000000000000"
) -> [String: Any] {
    [
        "liveChatTextMessageRenderer": [
            "id": id,
            "authorName": ["simpleText": author],
            "message": ["runs": [["text": text]]],
            "timestampUsec": timestampUsec,
        ]
    ]
}

private func makeSendActionPanel(params: String) -> [String: Any] {
    [
        "liveChatMessageInputRenderer": [
            "sendButton": [
                "buttonRenderer": [
                    "serviceEndpoint": [
                        "sendLiveChatMessageEndpoint": ["params": params]
                    ]
                ]
            ]
        ]
    ]
}

private func makeSendChatPageData(
    messages: [[String: Any]], continuation: String?, sendParams: String? = nil
) throws -> Data {
    var live: [String: Any] = [
        "actions": messages.map { ["addChatItemAction": ["item": $0]] }
    ]
    if let continuation {
        live["continuations"] = [
            ["invalidationContinuationData": ["continuation": continuation]]
        ]
    }
    if let sendParams {
        live["actionPanel"] = makeSendActionPanel(params: sendParams)
    }
    return try JSONSerialization.data(
        withJSONObject: ["continuationContents": ["liveChatContinuation": live]])
}

private func makeSendNextData(token: String, sendParams: String? = nil) throws -> Data {
    var renderer: [String: Any] = [
        "continuations": [
            ["reloadContinuationData": ["continuation": token]]
        ]
    ]
    if let sendParams {
        renderer["actionPanel"] = makeSendActionPanel(params: sendParams)
    }
    let json: [String: Any] = [
        "engagementPanels": [
            [
                "engagementPanelSectionListRenderer": [
                    "panelIdentifier": "live-chat",
                    "content": ["liveChatRenderer": renderer],
                ]
            ]
        ]
    ]
    return try JSONSerialization.data(withJSONObject: json)
}

private func makeSendEchoData(renderer: [String: Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject: [
        "actions": [["addChatItemAction": ["item": renderer]]]
    ])
}

// MARK: - URLProtocol stub (own statics; parallel-safe with the other suites)

private final class LiveChatSendStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var liveChatResponses: [String: (statusCode: Int, body: Data)] = [:]
    nonisolated(unsafe) static var nextResponse: (statusCode: Int, body: Data)?
    nonisolated(unsafe) static var sendResponse: (statusCode: Int, body: Data)?
    nonisolated(unsafe) static var capturedURLs: [String] = []
    nonisolated(unsafe) static var capturedContinuationTokens: [String] = []
    nonisolated(unsafe) static var capturedSendBody: Data?
    nonisolated(unsafe) static var capturedSendAuthorization: String?
    nonisolated(unsafe) static var capturedSendCount = 0

    static func reset() {
        liveChatResponses = [:]
        nextResponse = nil
        sendResponse = nil
        capturedURLs = []
        capturedContinuationTokens = []
        capturedSendBody = nil
        capturedSendAuthorization = nil
        capturedSendCount = 0
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url?.absoluteString ?? ""
        Self.capturedURLs.append(url)
        let bodyData = request.sendTestBodyData()
        if url.contains("live_chat/send_message") {
            Self.capturedSendCount += 1
            Self.capturedSendBody = bodyData
            Self.capturedSendAuthorization = request.value(forHTTPHeaderField: "Authorization")
            let response = Self.sendResponse ?? (200, Data("{}".utf8))
            respond(statusCode: response.0, body: response.1)
            return
        }
        if url.contains("live_chat/get_live_chat"), let bodyData,
            let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
            let token = json["continuation"] as? String
        {
            Self.capturedContinuationTokens.append(token)
            let response = Self.liveChatResponses[token] ?? (200, Data("{}".utf8))
            respond(statusCode: response.0, body: response.1)
            return
        }
        if url.contains("/next"), let next = Self.nextResponse {
            respond(statusCode: next.0, body: next.1)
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

private extension URLRequest {
    func sendTestBodyData() -> Data? {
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

// MARK: - Tests

@Suite("Live chat send (W12)", .serialized)
@MainActor
struct LiveChatSendTests {

    private typealias Stub = LiveChatSendStubURLProtocol

    private func makeAPI() -> InnerTubeAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Stub.self]
        let session = URLSession(configuration: config)
        return InnerTubeAPI(authToken: nil, session: session)
    }

    private func makeSignedInAPI() async -> InnerTubeAPI {
        let api = makeAPI()
        await api.setSAPISID("test-sapisid")
        return api
    }

    /// Polls a condition across yields (never a fixed sleep) with a bounded
    /// budget so a broken send fails the test instead of hanging it.
    private func waitUntil(_ condition: () -> Bool, maxYields: Int = 5_000) async -> Bool {
        for _ in 0..<maxYields {
            if condition() { return true }
            await Task.yield()
        }
        return condition()
    }

    private func capturedSendBodyJSON() throws -> [String: Any] {
        let body = try #require(Stub.capturedSendBody)
        return try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    }

    /// Standard chain: `/next` token NT1 (no renderer params) → first poll
    /// NT1 carries the actionPanel send params; controller loads via T1.
    private func stubStandardChain(echoRenderer: [String: Any]) throws {
        Stub.nextResponse = (200, try makeSendNextData(token: "NT1"))
        Stub.liveChatResponses["NT1"] = (
            200, try makeSendChatPageData(messages: [], continuation: "NT2", sendParams: "PARAMS_FROM_POLL")
        )
        Stub.liveChatResponses["T1"] = (
            200,
            try makeSendChatPageData(
                messages: [
                    makeSendTextRenderer(id: "m1", author: "A", text: "first")
                ],
                continuation: "T2")
        )
        Stub.liveChatResponses["T2"] = (
            200, try makeSendChatPageData(messages: [echoRenderer], continuation: "T3")
        )
        Stub.sendResponse = (200, try makeSendEchoData(renderer: echoRenderer))
    }

    @Test("send posts the verified shape with params replayed from the first poll")
    func apiSendPostsVerifiedShapeFromPollParams() async throws {
        Stub.reset()
        let echo = makeSendTextRenderer(id: "echo1", author: "Me", text: "hello chat")
        try stubStandardChain(echoRenderer: echo)
        let api = await makeSignedInAPI()

        let sent = try await api.sendLiveChatMessage(videoId: "VIDEO_SEND", text: "  hello chat  ")

        #expect(sent.map(\.id) == ["echo1"])
        #expect(sent.first?.text == "hello chat")
        #expect(Stub.capturedSendCount == 1)
        #expect(Stub.capturedSendAuthorization?.hasPrefix("SAPISIDHASH ") == true)
        // Derivation order: /next, then first poll, then send_message.
        let urls = Stub.capturedURLs
        let nextIndex = try #require(urls.firstIndex { $0.contains("/next") })
        let pollIndex = try #require(urls.firstIndex { $0.contains("live_chat/get_live_chat") })
        let sendIndex = try #require(urls.firstIndex { $0.contains("live_chat/send_message") })
        #expect(nextIndex < pollIndex && pollIndex < sendIndex)

        let body = try capturedSendBodyJSON()
        #expect(body["params"] as? String == "PARAMS_FROM_POLL")
        let clientMessageId = body["clientMessageId"] as? String
        #expect(clientMessageId?.isEmpty == false)
        let rich = try #require(body["richMessage"] as? [String: Any])
        let segments = try #require(rich["textSegments"] as? [[String: Any]])
        #expect(segments.first?["text"] as? String == "hello chat")
        let context = try #require(body["context"] as? [String: Any])
        let client = try #require(context["client"] as? [String: Any])
        #expect(client["clientName"] as? String == "WEB")
    }

    @Test("send uses params deep in the /next liveChatRenderer without polling first")
    func apiSendUsesNextRendererParams() async throws {
        Stub.reset()
        Stub.nextResponse = (200, try makeSendNextData(token: "NT1", sendParams: "PARAMS_FROM_NEXT"))
        Stub.sendResponse = (
            200, try makeSendEchoData(renderer: makeSendTextRenderer(id: "e2", author: "Me", text: "hi"))
        )
        let api = await makeSignedInAPI()

        let sent = try await api.sendLiveChatMessage(videoId: "VIDEO_NEXT", text: "hi")

        #expect(sent.map(\.id) == ["e2"])
        #expect(Stub.capturedContinuationTokens.isEmpty)
        let body = try capturedSendBodyJSON()
        #expect(body["params"] as? String == "PARAMS_FROM_NEXT")
    }

    @Test("send without a SAPISID session throws notAuthenticated and posts nothing")
    func apiSendWithoutSAPISIDPostsNothing() async throws {
        Stub.reset()
        Stub.nextResponse = (200, try makeSendNextData(token: "NT1", sendParams: "PARAMS"))
        let api = makeAPI()

        do {
            _ = try await api.sendLiveChatMessage(videoId: "VIDEO_ANON", text: "hi")
            Issue.record("expected notAuthenticated")
        } catch APIError.notAuthenticated {
            // expected
        } catch {
            Issue.record("unexpected error: \(error)")
        }
        #expect(Stub.capturedSendCount == 0)
        #expect(Stub.capturedURLs.isEmpty)
    }

    @Test("send with no sendable input (restricted/not live) throws unavailable and posts nothing")
    func apiSendWithoutParamsPostsNothing() async throws {
        Stub.reset()
        Stub.nextResponse = (200, try makeSendNextData(token: "NT1"))
        Stub.liveChatResponses["NT1"] = (
            200, try makeSendChatPageData(messages: [], continuation: "NT2")
        )
        let api = await makeSignedInAPI()

        do {
            _ = try await api.sendLiveChatMessage(videoId: "VIDEO_RESTRICTED", text: "hi")
            Issue.record("expected unavailable")
        } catch APIError.unavailable(let reason) {
            #expect(reason == "Live chat is unavailable.")
        } catch {
            Issue.record("unexpected error: \(error)")
        }
        #expect(Stub.capturedSendCount == 0)
    }

    @Test("send timeout response throws the timed-out reason")
    func apiSendTimeoutThrows() async throws {
        Stub.reset()
        Stub.nextResponse = (200, try makeSendNextData(token: "NT1", sendParams: "PARAMS"))
        Stub.sendResponse = (200, Data(#"{"timeoutDurationUsec":"3000000","actions":[]}"#.utf8))
        let api = await makeSignedInAPI()

        do {
            _ = try await api.sendLiveChatMessage(videoId: "VIDEO_TIMEOUT", text: "hi")
            Issue.record("expected unavailable timeout")
        } catch APIError.unavailable(let reason) {
            #expect(reason.contains("timed out"))
        } catch {
            Issue.record("unexpected error: \(error)")
        }
        #expect(Stub.capturedSendCount == 1)
    }

    @Test("controller send appends the confirmed echo once; a later poll dedupes it")
    func controllerSendAppendsEchoAndDedupes() async throws {
        Stub.reset()
        let echo = makeSendTextRenderer(id: "m2", author: "Me", text: "second")
        try stubStandardChain(echoRenderer: echo)
        let api = await makeSignedInAPI()
        let controller = LiveChatController()
        await controller.load(videoId: "VIDEO_SEND", continuation: "T1", api: api)
        #expect(controller.state == .loaded)
        #expect(controller.messages.map(\.id) == ["m1"])

        // Whitespace-only is a no-op: no request, no state change.
        #expect(await controller.send(text: "   ", api: api) == false)
        #expect(Stub.capturedSendCount == 0)
        #expect(controller.state == .loaded)

        #expect(await controller.send(text: " second ", api: api) == true)
        #expect(controller.messages.map(\.id) == ["m1", "m2"])
        #expect(controller.state == .loaded)
        #expect(controller.sendErrorMessage == nil)
        #expect(controller.isSendingMessage == false)
        #expect(Stub.capturedSendCount == 1)

        // The poll now hands the same echo back; dedupe absorbs it.
        await controller.refresh(videoId: "VIDEO_SEND", api: api)
        #expect(controller.messages.map(\.id) == ["m1", "m2"])
        #expect(controller.state == .loaded)
    }

    @Test("controller send before any load (not live) is a no-op with no request")
    func controllerSendBeforeLoadNoOps() async {
        Stub.reset()
        let api = await makeSignedInAPI()
        let controller = LiveChatController()

        #expect(await controller.send(text: "hello", api: api) == false)
        #expect(Stub.capturedURLs.isEmpty)
        #expect(controller.state == .idle)
        #expect(controller.messages.isEmpty)
    }

    @Test("controller send rejection lands on failed with the reason, keeps messages, refresh recovers")
    func controllerSendRejectionSurfacesAndRecovers() async throws {
        Stub.reset()
        let echo = makeSendTextRenderer(id: "m2", author: "Me", text: "second")
        try stubStandardChain(echoRenderer: echo)
        let toastJSON: [String: Any] = [
            "actions": [
                [
                    "liveChatAddToToastAction": [
                        "item": [
                            "notificationTextRenderer": [
                                "successResponseText": ["runs": [["text": "Slow down"]]]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        Stub.sendResponse = (200, try JSONSerialization.data(withJSONObject: toastJSON))
        let api = await makeSignedInAPI()
        let controller = LiveChatController()
        await controller.load(videoId: "VIDEO_SEND", continuation: "T1", api: api)
        #expect(controller.messages.map(\.id) == ["m1"])

        #expect(await controller.send(text: "second", api: api) == false)
        #expect(controller.state == .failed)
        #expect(controller.sendErrorMessage == "Slow down")
        #expect(controller.messages.map(\.id) == ["m1"])
        #expect(controller.isSendingMessage == false)

        // Polling/refresh is unaffected by the failed send and recovers state.
        await controller.refresh(videoId: "VIDEO_SEND", api: api)
        #expect(controller.state == .loaded)
        #expect(controller.messages.map(\.id) == ["m1", "m2"])
    }

    @Test("a second send and a refresh during an in-flight send are serialized no-ops")
    func controllerSendSerializesRefreshAndDuplicateSend() async throws {
        Stub.reset()
        let echo = makeSendTextRenderer(id: "m2", author: "Me", text: "inflight")
        try stubStandardChain(echoRenderer: echo)
        let api = await makeSignedInAPI()
        let controller = LiveChatController()
        await controller.load(videoId: "VIDEO_SEND", continuation: "T1", api: api)
        #expect(controller.messages.map(\.id) == ["m1"])

        let first = Task { await controller.send(text: "inflight", api: api) }
        #expect(await waitUntil { controller.isSendingMessage })

        // The duplicate send's guard runs synchronously on the main actor
        // before any suspension, so it still sees the first send in flight.
        #expect(await controller.send(text: "duplicate", api: api) == false)

        // Manual refresh during the send fetches nothing (skipped).
        let tokensBefore = Stub.capturedContinuationTokens
        await controller.refresh(videoId: "VIDEO_SEND", api: api)
        #expect(Stub.capturedContinuationTokens == tokensBefore)

        #expect(await first.value == true)
        #expect(Stub.capturedSendCount == 1)
        let body = try capturedSendBodyJSON()
        let rich = try #require(body["richMessage"] as? [String: Any])
        let segments = try #require(rich["textSegments"] as? [[String: Any]])
        #expect(segments.first?["text"] as? String == "inflight")
        #expect(controller.messages.map(\.id) == ["m1", "m2"])
        #expect(controller.isSendingMessage == false)
    }
}

// MARK: - Parser tests (non-MainActor suite: fixtures cross to the API actor)

@Suite("Live chat send parsing (W12)")
struct LiveChatSendParserTests {

    @Test("send params parser reads the exact actionPanel path and the deep fallback")
    func sendParamsParserPaths() async throws {
        let api = InnerTubeAPI()
        let exactData = try makeSendChatPageData(messages: [], continuation: nil, sendParams: "EXACT")
        let exactJSON = try #require(JSONSerialization.jsonObject(with: exactData) as? [String: Any])
        #expect(await api.parseLiveChatSendParamsForTesting(exactJSON) == "EXACT")

        let deepLive: [String: Any] = [
            "actions": [],
            "someNested": ["sendLiveChatMessageEndpoint": ["params": "DEEP"]],
        ]
        let deepJSON: [String: Any] = [
            "continuationContents": ["liveChatContinuation": deepLive]
        ]
        #expect(await api.parseLiveChatSendParamsForTesting(deepJSON) == "DEEP")
        #expect(await api.parseLiveChatSendParamsForTesting(["unexpected": true]) == nil)
    }

    @Test("send response parser surfaces errorMessage and toast rejection reasons")
    func sendResponseParserRejections() async throws {
        let api = InnerTubeAPI()
        do {
            _ = try await api.parseLiveChatSendResponseForTesting([
                "errorMessage": ["message": ["runs": [["text": "You are banned"]]]]
            ])
            Issue.record("expected unavailable")
        } catch APIError.unavailable(let reason) {
            #expect(reason == "You are banned")
        }
        do {
            _ = try await api.parseLiveChatSendResponseForTesting([
                "actions": [
                    [
                        "liveChatAddToToastAction": [
                            "item": [
                                "notificationTextRenderer": [
                                    "successResponseText": ["runs": [["text": "Error, try again."]]]
                                ]
                            ]
                        ]
                    ]
                ]
            ])
            Issue.record("expected unavailable")
        } catch APIError.unavailable(let reason) {
            #expect(reason == "Error, try again.")
        }
    }
}
