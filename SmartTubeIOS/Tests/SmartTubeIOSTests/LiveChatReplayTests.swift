import Foundation
import Testing

@testable import SmartTubeIOSCore

// W17 VOD chat-replay tests. Shapes follow the verified sources documented in
// `InnerTubeAPI+LiveChat.swift` (YouTube.js `LiveChat`/`LiveChatContinuation`/
// `ReplayChatItemAction`; yt-dlp `youtube_live_chat.py`): the `/next`
// `liveChatRenderer` carries `isReplay` + a `reloadContinuationData` token,
// and replay pages wrap items in `replayChatItemAction` with the next token
// under `liveChatReplayContinuationData`.

// MARK: - Fixtures

private func makeReplayTextItem(id: String, author: String, text: String, timestampUsec: String) -> [String: Any] {
    [
        "addChatItemAction": [
            "item": [
                "liveChatTextMessageRenderer": [
                    "id": id,
                    "authorName": ["simpleText": author],
                    "message": ["runs": [["text": text]]],
                    "timestampUsec": timestampUsec,
                ]
            ]
        ]
    ]
}

private func makeReplayPaidItem(
    id: String, author: String, text: String, amount: String, timestampUsec: String
) -> [String: Any] {
    [
        "addChatItemAction": [
            "item": [
                "liveChatPaidRenderer": [
                    "id": id,
                    "authorName": ["runs": [["text": author]]],
                    "message": ["simpleText": text],
                    "purchaseAmountText": ["simpleText": amount],
                    "timestampUsec": timestampUsec,
                ]
            ]
        ]
    ]
}

/// One replay page: each item wrapped in `replayChatItemAction` with its own
/// `videoOffsetTimeMsec`, next token under `liveChatReplayContinuationData`.
private func makeReplayChatResponse(
    items: [(item: [String: Any], offsetMs: String?)],
    continuation: String?
) throws -> Data {
    let actions: [[String: Any]] = items.map { entry in
        var replay: [String: Any] = ["actions": [entry.item]]
        if let offsetMs = entry.offsetMs {
            replay["videoOffsetTimeMsec"] = offsetMs
        }
        return ["replayChatItemAction": replay]
    }
    var live: [String: Any] = ["actions": actions]
    if let continuation {
        live["continuations"] = [
            ["liveChatReplayContinuationData": ["continuation": continuation]]
        ]
    }
    return try JSONSerialization.data(
        withJSONObject: ["continuationContents": ["liveChatContinuation": live]])
}

private func makeNextWithChat(token: String?, isReplay: Bool?) throws -> Data {
    var renderer: [String: Any] = ["continuations": [["reloadContinuationData": ["continuation": token ?? ""]]]]
    if let isReplay {
        renderer["isReplay"] = isReplay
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

// MARK: - URLProtocol stub

private final class LiveChatReplayStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var replayResponses: [String: (statusCode: Int, body: Data)] = [:]
    nonisolated(unsafe) static var nextResponse: (statusCode: Int, body: Data)?
    nonisolated(unsafe) static var capturedReplayTokens: [String] = []
    nonisolated(unsafe) static var capturedURLs: [String] = []
    nonisolated(unsafe) static var capturedNextBody: Data?

    static func reset() {
        replayResponses = [:]
        nextResponse = nil
        capturedReplayTokens = []
        capturedURLs = []
        capturedNextBody = nil
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url?.absoluteString ?? ""
        Self.capturedURLs.append(url)
        let bodyData = request.replayBodyData()
        // Check the replay endpoint first: its name contains `get_live_chat`.
        if url.contains("live_chat/get_live_chat_replay"), let bodyData,
            let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
            let token = json["continuation"] as? String
        {
            Self.capturedReplayTokens.append(token)
            let response = Self.replayResponses[token] ?? (200, Data("{}".utf8))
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
    func replayBodyData() -> Data? {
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

// MARK: - Tests: /next continuation info

@Suite("Live chat replay /next continuation info")
struct LiveChatReplayInfoTests {

    @Test("replay renderer yields token with isReplay == true")
    func replayInfoFromPanel() async throws {
        let data = try makeNextWithChat(token: "REPLAY_TOKEN", isReplay: true)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let api = InnerTubeAPI()
        let info = await api.parseLiveChatContinuationInfoForTesting(json)
        #expect(info?.token == "REPLAY_TOKEN")
        #expect(info?.isReplay == true)
    }

    @Test("live renderer (no isReplay flag) yields token with isReplay == false; existing parser agrees")
    func liveInfoFromPanel() async throws {
        let data = try makeNextWithChat(token: "LIVE_TOKEN", isReplay: nil)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let api = InnerTubeAPI()
        let info = await api.parseLiveChatContinuationInfoForTesting(json)
        #expect(info?.token == "LIVE_TOKEN")
        #expect(info?.isReplay == false)
        // Fresh dictionary for the second send (Swift 6 region isolation).
        let json2 = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(await api.parseLiveChatContinuationForTesting(json2) == "LIVE_TOKEN")
    }

    @Test("comments panel yields no info (never mistaken for chat replay)")
    func commentsPanelYieldsNil() async {
        let json: [String: Any] = [
            "engagementPanels": [
                [
                    "engagementPanelSectionListRenderer": [
                        "panelIdentifier": "engagement-panel-comments-section",
                        "header": [
                            "engagementPanelTitleHeaderRenderer": ["title": ["simpleText": "Comments"]]
                        ],
                        "content": [
                            "continuationItemRenderer": [
                                "continuationEndpoint": [
                                    "continuationCommand": ["token": "COMMENTS_TOKEN"]
                                ]
                            ]
                        ],
                    ]
                ]
            ]
        ]
        let api = InnerTubeAPI()
        #expect(await api.parseLiveChatContinuationInfoForTesting(json) == nil)
    }
}

// MARK: - Tests: section mode selection

@Suite("LiveChatSectionMode selection")
struct LiveChatSectionModeTests {

    @Test("live video with token selects live (replay flag irrelevant)")
    func liveSelection() {
        #expect(LiveChatSectionMode.resolve(isLive: true, isReplay: false, continuation: "T") == .live)
        #expect(LiveChatSectionMode.resolve(isLive: true, isReplay: true, continuation: "T") == .live)
    }

    @Test("non-live video selects replay only when flagged isReplay")
    func replaySelection() {
        #expect(LiveChatSectionMode.resolve(isLive: false, isReplay: true, continuation: "T") == .replay)
        #expect(LiveChatSectionMode.resolve(isLive: false, isReplay: false, continuation: "T") == .unavailable)
    }

    @Test("missing/blank token is unavailable in every state")
    func noTokenUnavailable() {
        #expect(LiveChatSectionMode.resolve(isLive: true, isReplay: false, continuation: nil) == .unavailable)
        #expect(LiveChatSectionMode.resolve(isLive: false, isReplay: true, continuation: nil) == .unavailable)
        #expect(LiveChatSectionMode.resolve(isLive: false, isReplay: true, continuation: "  ") == .unavailable)
    }
}

// MARK: - Tests: replay page parsing

@Suite("Live chat replay response parsing")
struct LiveChatReplayParserTests {

    @Test("replayChatItemAction unwraps nested items, stamps video offset, reads replay continuation")
    func parsesReplayPage() async throws {
        let data = try makeReplayChatResponse(
            items: [
                (
                    item: makeReplayTextItem(
                        id: "r1", author: "Alice", text: "from the start", timestampUsec: "1700000000000000"),
                    offsetMs: "61000"
                ),
                (
                    item: makeReplayPaidItem(
                        id: "r2", author: "Bob", text: "highlight", amount: "$4.99",
                        timestampUsec: "1700000061000000"),
                    offsetMs: "122000"
                ),
            ],
            continuation: "REPLAY_NEXT")
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let api = InnerTubeAPI()
        let page = try await api.parseLiveChatPageForTesting(json)
        #expect(page.messages.map(\.id) == ["r1", "r2"])
        #expect(page.continuation == "REPLAY_NEXT")
        #expect(page.messages[0].author == "Alice")
        #expect(page.messages[0].text == "from the start")
        #expect(page.messages[0].videoOffsetMs == 61_000)
        #expect(page.messages[1].isPaid)
        #expect(page.messages[1].paidAmountText == "$4.99")
        #expect(page.messages[1].videoOffsetMs == 122_000)
    }

    @Test("replay item without videoOffsetTimeMsec parses with nil offset")
    func replayItemWithoutOffset() async throws {
        let data = try makeReplayChatResponse(
            items: [
                (
                    item: makeReplayTextItem(
                        id: "r1", author: "Alice", text: "hi", timestampUsec: "1700000000000000"),
                    offsetMs: nil
                )
            ],
            continuation: nil)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let api = InnerTubeAPI()
        let page = try await api.parseLiveChatPageForTesting(json)
        #expect(page.messages.count == 1)
        #expect(page.messages[0].videoOffsetMs == nil)
        #expect(page.continuation == nil)
    }

    @Test("live addChatItemAction messages keep nil video offset (live parsing unchanged)")
    func liveMessagesHaveNoOffset() async throws {
        let json: [String: Any] = [
            "continuationContents": [
                "liveChatContinuation": [
                    "actions": [
                        makeReplayTextItem(id: "l1", author: "A", text: "live", timestampUsec: "1700000000000000")
                    ],
                    "continuations": [["invalidationContinuationData": ["continuation": "LIVE_NEXT"]]],
                ]
            ]
        ]
        let api = InnerTubeAPI()
        let page = try await api.parseLiveChatPageForTesting(json)
        #expect(page.messages.map(\.id) == ["l1"])
        #expect(page.messages[0].videoOffsetMs == nil)
        #expect(page.continuation == "LIVE_NEXT")
    }
}

// MARK: - Tests: replay service (request shape)

@Suite("Live chat replay service", .serialized)
struct LiveChatReplayServiceTests {

    private func makeAPI() -> InnerTubeAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LiveChatReplayStubURLProtocol.self]
        let session = URLSession(configuration: config)
        return InnerTubeAPI(authToken: nil, session: session)
    }

    private typealias Stub = LiveChatReplayStubURLProtocol

    @Test("fetchLiveChatReplayPage posts continuation to get_live_chat_replay (not get_live_chat)")
    func replayPageRequestShape() async throws {
        Stub.reset()
        let data = try makeReplayChatResponse(
            items: [
                (
                    item: makeReplayTextItem(
                        id: "s1", author: "Srv", text: "replay hi", timestampUsec: "1700000000000000"),
                    offsetMs: "5000"
                )
            ],
            continuation: "SRV_REPLAY_NEXT")
        Stub.replayResponses["RTOKEN_1"] = (200, data)
        let api = makeAPI()
        let page = try await api.fetchLiveChatReplayPage(continuation: " RTOKEN_1 ")
        #expect(page.messages.map(\.id) == ["s1"])
        #expect(page.messages[0].videoOffsetMs == 5000)
        #expect(page.continuation == "SRV_REPLAY_NEXT")
        #expect(Stub.capturedReplayTokens == ["RTOKEN_1"])
        #expect(
            Stub.capturedURLs.contains {
                $0.contains("live_chat/get_live_chat_replay") && !$0.contains("live_chat/get_live_chat?")
                    && !$0.hasSuffix("live_chat/get_live_chat")
            })
    }

    @Test("fetchLiveChatReplayContinuation returns token only for isReplay panels")
    func replayContinuationSelection() async throws {
        let api = makeAPI()

        Stub.reset()
        Stub.nextResponse = (200, try makeNextWithChat(token: "REPLAY_TOK", isReplay: true))
        #expect(try await api.fetchLiveChatReplayContinuation(videoId: "VOD_1") == "REPLAY_TOK")
        let nextBody = try #require(Stub.capturedNextBody)
        let json = try #require(JSONSerialization.jsonObject(with: nextBody) as? [String: Any])
        #expect(json["videoId"] as? String == "VOD_1")

        Stub.reset()
        Stub.nextResponse = (200, try makeNextWithChat(token: "LIVE_TOK", isReplay: nil))
        #expect(try await api.fetchLiveChatReplayContinuation(videoId: "LIVE_1") == nil)

        Stub.reset()
        Stub.nextResponse = (200, Data(#"{"engagementPanels":[]}"#.utf8))
        #expect(try await api.fetchLiveChatReplayContinuation(videoId: "PLAIN_VOD") == nil)
    }

    @Test("fetchLiveChatReplayPage(videoId:) pages from /next token; live video yields nil without a replay request")
    func replayPageByVideoId() async throws {
        let api = makeAPI()

        Stub.reset()
        Stub.nextResponse = (200, try makeNextWithChat(token: "VOD_TOK", isReplay: true))
        Stub.replayResponses["VOD_TOK"] = (
            200,
            try makeReplayChatResponse(
                items: [
                    (
                        item: makeReplayTextItem(
                            id: "v1", author: "A", text: "first", timestampUsec: "1700000000000000"),
                        offsetMs: "0"
                    )
                ],
                continuation: "VOD_NEXT")
        )
        let page = try await api.fetchLiveChatReplayPage(videoId: "VOD_9")
        #expect(page?.messages.map(\.id) == ["v1"])
        #expect(page?.messages.first?.videoOffsetMs == 0)
        #expect(page?.continuation == "VOD_NEXT")
        #expect(Stub.capturedReplayTokens == ["VOD_TOK"])

        Stub.reset()
        Stub.nextResponse = (200, try makeNextWithChat(token: "LIVE_TOK", isReplay: false))
        #expect(try await api.fetchLiveChatReplayPage(videoId: "LIVE_9") == nil)
        #expect(Stub.capturedReplayTokens.isEmpty)
    }

    @Test("empty replay continuation fails without issuing a request")
    func emptyReplayContinuation() async throws {
        Stub.reset()
        let api = makeAPI()
        await #expect(throws: APIError.self) {
            _ = try await api.fetchLiveChatReplayPage(continuation: "   ")
        }
        #expect(Stub.capturedReplayTokens.isEmpty)
        #expect(Stub.capturedURLs.isEmpty)
    }
}
