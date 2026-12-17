import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - Stub transport
//
// `parseEndCards` is private, so the contract is exercised through the public
// `fetchEndCards(videoId:)` entry point (which posts to `/player` and parses the
// endscreen) with a stubbed URLProtocol session — the same seam TOSEndCardTests
// uses. The suite is `.serialized` and the stub statics are private to this file,
// so parallel test runs cannot leak responses between suites.

private final class ContractEndCardStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var responseBody = Data("{}".utf8)
    nonisolated(unsafe) static var capturedURLs: [String] = []

    static func reset(bodyJSON: String) {
        responseBody = Data(bodyJSON.utf8)
        capturedURLs = []
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.capturedURLs.append(request.url?.absoluteString ?? "")
        guard let url = request.url,
            let response = HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.responseBody)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - Contract tests

@Suite("Parser contract — end cards (/player endscreen)", .serialized)
struct EndCardParserContractTests {

    private func makeAPI() -> InnerTubeAPI {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ContractEndCardStubURLProtocol.self]
        return InnerTubeAPI(authToken: nil, session: URLSession(configuration: config))
    }

    @Test("numeric wire times and every geometry field parse from a VIDEO card")
    func numericTimesFullCard() async throws {
        ContractEndCardStubURLProtocol.reset(
            bodyJSON: """
                {"endscreen": {"endscreenRenderer": {"elements": [
                    {"endscreenElementRenderer": {
                        "id": "ec-num",
                        "style": "VIDEO",
                        "startMs": 1000,
                        "endMs": 5000,
                        "left": 12.5,
                        "top": 33.25,
                        "width": 44.5,
                        "aspectRatio": 1.7778,
                        "title": {"runs": [{"text": "Watch "}, {"text": "Next"}]},
                        "endpoint": {"watchEndpoint": {"videoId": "next-1"}},
                        "image": {"thumbnails": [
                            {"url": "https://example.com/small.jpg"},
                            {"url": "https://example.com/large.jpg"}
                        ]}
                    }}
                ]}}}
                """)
        let cards = try await makeAPI().fetchEndCards(videoId: "contract-vid")
        #expect(ContractEndCardStubURLProtocol.capturedURLs.contains { $0.contains("player") })
        let card = try #require(cards.first)
        #expect(cards.count == 1)
        #expect(card.id == "ec-num")
        #expect(card.style == .video)
        #expect(card.videoId == "next-1")
        #expect(card.title == "Watch Next")
        #expect(card.thumbnailURL?.absoluteString == "https://example.com/large.jpg")
        #expect(card.left == 12.5)
        #expect(card.top == 33.25)
        #expect(card.width == 44.5)
        #expect(card.aspectRatio == 1.7778)
        #expect(card.startMs == 1_000)
        #expect(card.endMs == 5_000)
    }

    @Test("quoted-string startMs/endMs parse to the same integers")
    func stringTimes() async throws {
        ContractEndCardStubURLProtocol.reset(
            bodyJSON: """
                {"endscreen": {"endscreenRenderer": {"elements": [
                    {"endscreenElementRenderer": {
                        "id": "ec-str", "style": "VIDEO",
                        "startMs": "2500", "endMs": "7500",
                        "endpoint": {"watchEndpoint": {"videoId": "next-2"}}
                    }}
                ]}}}
                """)
        let cards = try await makeAPI().fetchEndCards(videoId: "contract-vid")
        let card = try #require(cards.first)
        #expect(card.startMs == 2_500)
        #expect(card.endMs == 7_500)
    }

    @Test("unparsable or missing times default to zero")
    func garbageTimesDefaultZero() async throws {
        ContractEndCardStubURLProtocol.reset(
            bodyJSON: """
                {"endscreen": {"endscreenRenderer": {"elements": [
                    {"endscreenElementRenderer": {
                        "id": "ec-garbage", "style": "VIDEO",
                        "startMs": "abc"
                    }}
                ]}}}
                """)
        let cards = try await makeAPI().fetchEndCards(videoId: "contract-vid")
        let card = try #require(cards.first)
        #expect(card.startMs == 0)
        #expect(card.endMs == 0)
    }

    @Test("styles map known values and send unknown or missing styles to .unknown")
    func styleMapping() async throws {
        ContractEndCardStubURLProtocol.reset(
            bodyJSON: """
                {"endscreen": {"endscreenRenderer": {"elements": [
                    {"endscreenElementRenderer": {"id": "s1", "style": "VIDEO"}},
                    {"endscreenElementRenderer": {"id": "s2", "style": "PLAYLIST"}},
                    {"endscreenElementRenderer": {"id": "s3", "style": "LINK"}},
                    {"endscreenElementRenderer": {"id": "s4", "style": "WHATEVER"}},
                    {"endscreenElementRenderer": {"id": "s5"}}
                ]}}}
                """)
        let cards = try await makeAPI().fetchEndCards(videoId: "contract-vid")
        #expect(cards.map(\.style) == [.video, .playlist, .link, .unknown, .unknown])
    }

    @Test("a response without an endscreen yields no cards instead of failing")
    func missingEndscreenIsEmpty() async throws {
        ContractEndCardStubURLProtocol.reset(bodyJSON: #"{}"#)
        #expect(try await makeAPI().fetchEndCards(videoId: "contract-vid").isEmpty)

        ContractEndCardStubURLProtocol.reset(bodyJSON: #"{"endscreen": {}}"#)
        #expect(try await makeAPI().fetchEndCards(videoId: "contract-vid").isEmpty)
    }

    @Test("elements without endscreenElementRenderer are skipped, valid siblings survive")
    func malformedElementSkipped() async throws {
        ContractEndCardStubURLProtocol.reset(
            bodyJSON: """
                {"endscreen": {"endscreenRenderer": {"elements": [
                    {"someOtherRenderer": {"id": "junk"}},
                    {"endscreenElementRenderer": {"id": "ec-valid", "style": "VIDEO"}}
                ]}}}
                """)
        let cards = try await makeAPI().fetchEndCards(videoId: "contract-vid")
        #expect(cards.map(\.id) == ["ec-valid"])
    }

    @Test("missing geometry falls back to the documented defaults")
    func geometryDefaults() async throws {
        ContractEndCardStubURLProtocol.reset(
            bodyJSON: """
                {"endscreen": {"endscreenRenderer": {"elements": [
                    {"endscreenElementRenderer": {"id": "ec-geo", "style": "VIDEO"}}
                ]}}}
                """)
        let cards = try await makeAPI().fetchEndCards(videoId: "contract-vid")
        let card = try #require(cards.first)
        #expect(card.left == 0)
        #expect(card.top == 0)
        #expect(card.width == 20)
        #expect(card.aspectRatio == 1.7778)
        #expect(card.title.isEmpty)
        #expect(card.thumbnailURL == nil)
    }

    @Test("a card without endpoint has no target and a card without id gets a generated one")
    func missingEndpointAndID() async throws {
        ContractEndCardStubURLProtocol.reset(
            bodyJSON: """
                {"endscreen": {"endscreenRenderer": {"elements": [
                    {"endscreenElementRenderer": {"style": "SUBSCRIBE"}}
                ]}}}
                """)
        let cards = try await makeAPI().fetchEndCards(videoId: "contract-vid")
        let card = try #require(cards.first)
        #expect(card.style == .subscribe)
        #expect(card.videoId == nil)
        #expect(!card.id.isEmpty)
    }
}
