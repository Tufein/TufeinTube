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
    messages: [[String: Any]], continuation: String?, includeUnknown: Bool = false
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
    if let continuation {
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

// MARK: - URLProtocol stub

private final class LiveChatStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var liveChatResponses: [String: (statusCode: Int, body: Data)] = [:]
    nonisolated(unsafe) static var nextResponse: (statusCode: Int, body: Data)?
    nonisolated(unsafe) static var capturedContinuationTokens: [String] = []
    nonisolated(unsafe) static var capturedURLs: [String] = []
    nonisolated(unsafe) static var capturedNextBody: Data?

    static func reset() {
        liveChatResponses = [:]
        nextResponse = nil
        capturedContinuationTokens = []
        capturedURLs = []
        capturedNextBody = nil
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url?.absoluteString ?? ""
        Self.capturedURLs.append(url)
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
        if url.contains("/next") {
            Self.capturedNextBody = bodyData
            if let next = Self.nextResponse {
                respond(statusCode: next.0, body: next.1)
                return
            }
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

// MARK: - Tests

@Suite("Live chat response parsing")
struct LiveChatParserTests {

    @Test("parser reads text + paid renderers defensively and skips unknown renderers")
    func parsesTextAndPaidMessages() async throws {
        let messages = [
            makeTextChatRenderer(id: "m1", author: "Alice", text: "Hello world", timestampUsec: "1700000000000000"),
            makePaidChatRenderer(
                id: "m2", author: "Bob", text: "Nice stream", amount: "$4.99",
                timestampUsec: "1700000005000000"),
        ]
        let data = try makeLiveChatResponse(messages: messages, continuation: "NEXT_TOKEN", includeUnknown: true)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let api = InnerTubeAPI()
        let page = try await api.parseLiveChatPageForTesting(json)
        #expect(page.messages.count == 2)
        #expect(page.continuation == "NEXT_TOKEN")
        let first = page.messages[0]
        #expect(first.id == "m1")
        #expect(first.author == "Alice")
        #expect(first.text == "Hello world")
        #expect(first.timestamp == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(!first.isPaid)
        #expect(first.authorAvatarURL?.absoluteString == "https://example.com/avatar.jpg")
        let second = page.messages[1]
        #expect(second.id == "m2")
        #expect(second.author == "Bob")
        #expect(second.text == "Nice stream")
        #expect(second.isPaid)
        #expect(second.paidAmountText == "$4.99")
        #expect(second.timestamp == Date(timeIntervalSince1970: 1_700_000_005))
    }

    @Test("missing liveChatContinuation throws graceful unavailable error")
    func missingContinuationThrows() async {
        let api = InnerTubeAPI()
        await #expect(throws: APIError.self) {
            try await api.parseLiveChatPageForTesting(["unexpected": true])
        }
    }
}

@Suite("Live chat service and controller", .serialized)
@MainActor
struct LiveChatServiceTests {

    private func makeAPI() -> InnerTubeAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LiveChatStubURLProtocol.self]
        let session = URLSession(configuration: config)
        return InnerTubeAPI(authToken: nil, session: session)
    }

    @Test("fetchLiveChatPage posts continuation to get_live_chat and parses response")
    func serviceFetchParseResponse() async throws {
        LiveChatStubURLProtocol.reset()
        let data = try makeLiveChatResponse(
            messages: [
                makeTextChatRenderer(id: "srv1", author: "Srv", text: "Hi", timestampUsec: "1700000000000000")
            ],
            continuation: "SRV_NEXT")
        LiveChatStubURLProtocol.liveChatResponses["TOKEN_1"] = (200, data)
        let api = makeAPI()
        let page = try await api.fetchLiveChatPage(continuation: " TOKEN_1 ")
        #expect(page.messages.map(\.id) == ["srv1"])
        #expect(page.continuation == "SRV_NEXT")
        #expect(LiveChatStubURLProtocol.capturedContinuationTokens == ["TOKEN_1"])
        #expect(
            LiveChatStubURLProtocol.capturedURLs.contains {
                $0.contains("live_chat/get_live_chat")
            })
    }

    @Test("fetchLiveChatContinuation extracts token from /next live chat panel")
    func fetchContinuationFromNext() async throws {
        LiveChatStubURLProtocol.reset()
        LiveChatStubURLProtocol.nextResponse = (200, try makeNextWithLiveChat(liveChatToken: "PANEL_TOKEN"))
        let api = makeAPI()
        let token = try await api.fetchLiveChatContinuation(videoId: "VIDEO_1")
        #expect(token == "PANEL_TOKEN")
        let nextBody = try #require(LiveChatStubURLProtocol.capturedNextBody)
        let json = try #require(JSONSerialization.jsonObject(with: nextBody) as? [String: Any])
        #expect(json["videoId"] as? String == "VIDEO_1")
    }

    @Test("controller load then manual refresh uses next token and deduplicates messages")
    func controllerLoadAndRefresh() async throws {
        LiveChatStubURLProtocol.reset()
        LiveChatStubURLProtocol.liveChatResponses["T1"] = (
            200,
            try makeLiveChatResponse(
                messages: [
                    makeTextChatRenderer(id: "a", author: "A", text: "one", timestampUsec: "1700000000000000"),
                    makeTextChatRenderer(id: "b", author: "B", text: "two", timestampUsec: "1700000001000000"),
                ],
                continuation: "T2")
        )
        LiveChatStubURLProtocol.liveChatResponses["T2"] = (
            200,
            try makeLiveChatResponse(
                messages: [
                    makeTextChatRenderer(id: "b", author: "B", text: "two", timestampUsec: "1700000001000000"),
                    makeTextChatRenderer(id: "c", author: "C", text: "three", timestampUsec: "1700000002000000"),
                ],
                continuation: "T3")
        )
        let api = makeAPI()
        let controller = LiveChatController()
        #expect(controller.state == .idle)
        await controller.load(videoId: "VIDEO_1", continuation: "T1", api: api)
        #expect(controller.state == .loaded)
        #expect(controller.messages.map(\.id) == ["a", "b"])
        #expect(controller.continuation == "T2")
        #expect(LiveChatStubURLProtocol.capturedContinuationTokens == ["T1"])

        await controller.refresh(videoId: "VIDEO_1", api: api)
        #expect(controller.state == .loaded)
        #expect(controller.messages.map(\.id) == ["a", "b", "c"])
        #expect(controller.continuation == "T3")
        #expect(LiveChatStubURLProtocol.capturedContinuationTokens == ["T1", "T2"])
    }

    @Test("controller surfaces failed state and can retry after API recovers")
    func controllerFailureThenRetry() async throws {
        LiveChatStubURLProtocol.reset()
        LiveChatStubURLProtocol.liveChatResponses["T_BAD"] = (
            200, Data(#"{"error":{"code":400,"message":"chat disabled"}}"#.utf8)
        )
        let api = makeAPI()
        let controller = LiveChatController()
        await controller.load(videoId: "VIDEO_ERR", continuation: "T_BAD", api: api)
        #expect(controller.state == .failed)
        #expect(controller.messages.isEmpty)
        #expect(controller.hasError)

        LiveChatStubURLProtocol.liveChatResponses["T_BAD"] = (
            200,
            try makeLiveChatResponse(
                messages: [
                    makeTextChatRenderer(id: "ok", author: "A", text: "recovered", timestampUsec: "1700000000000000")
                ],
                continuation: nil)
        )
        await controller.refresh(videoId: "VIDEO_ERR", api: api)
        #expect(controller.state == .loaded)
        #expect(controller.messages.map(\.id) == ["ok"])
    }

    @Test("empty continuation fails gracefully without issuing a request")
    func controllerEmptyContinuation() async {
        LiveChatStubURLProtocol.reset()
        let api = makeAPI()
        let controller = LiveChatController()
        await controller.load(videoId: "VIDEO_EMPTY", continuation: "   ", api: api)
        #expect(controller.state == .failed)
        #expect(controller.messages.isEmpty)
        #expect(LiveChatStubURLProtocol.capturedContinuationTokens.isEmpty)
    }

    #if !os(tvOS)
    @Test("fetchRelatedVideos stores live info and live-chat continuation on the view model")
    func viewModelAppliesLiveNextMetadata() async throws {
        LiveChatStubURLProtocol.reset()
        LiveChatStubURLProtocol.nextResponse = (200, try makeNextWithLiveInfoAndChat(liveChatToken: "VM_CHAT_TOKEN"))
        let api = makeAPI()
        let vm = TOSPlayerViewModel(videoId: "LIVE_\(UUID().uuidString)", api: api)
        await vm.fetchRelatedVideos()
        #expect(vm.liveStreamInfo?.isLive == true)
        #expect(vm.liveStreamInfo?.viewerCountText == "42 watching")
        #expect(vm.liveChatContinuation == "VM_CHAT_TOKEN")
    }
    #endif
}
