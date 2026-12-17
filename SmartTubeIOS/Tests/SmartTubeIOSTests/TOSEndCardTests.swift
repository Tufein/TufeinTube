#if !os(tvOS)
import Foundation
import Testing

@testable import SmartTubeIOSCore
@testable import SmartTubeIOS

// MARK: - EndCardGating

@Suite("EndCardGating — TOS end-screen gating (YT-04)")
struct EndCardGatingTests {

    private func card(
        id: String = "card",
        style: EndCard.Style = .video,
        videoId: String? = "next-video",
        startMs: Int = 50_000,
        endMs: Int = 60_000
    ) -> EndCard {
        EndCard(
            id: id,
            style: style,
            videoId: videoId,
            title: "Next Up",
            thumbnailURL: nil,
            left: 10,
            top: 20,
            width: 30,
            aspectRatio: 1.778,
            startMs: startMs,
            endMs: endMs)
    }

    @Test("shows video cards inside their start/end window, including boundaries")
    func windowBoundaries() {
        let endCard = card()
        #expect(EndCardGating.visibleCards([endCard], currentTime: 49.9, duration: 60).isEmpty)
        #expect(EndCardGating.visibleCards([endCard], currentTime: 50.0, duration: 60).map(\.id) == ["card"])
        #expect(EndCardGating.visibleCards([endCard], currentTime: 55.0, duration: 60).map(\.id) == ["card"])
        #expect(EndCardGating.visibleCards([endCard], currentTime: 60.0, duration: 60).map(\.id) == ["card"])
        #expect(EndCardGating.visibleCards([endCard], currentTime: 60.1, duration: 60).isEmpty)
        #expect(EndCardGating.shouldShowOverlay(cards: [endCard], currentTime: 55.0, duration: 60))
    }

    @Test("rejects non-video cards, missing targets and malformed windows")
    func cardValidation() {
        let nonVideo = card(id: "playlist", style: .playlist)
        let missingTarget = card(id: "no-target", videoId: nil)
        let emptyTarget = card(id: "empty-target", videoId: "")
        let inverted = card(id: "inverted", startMs: 60_000, endMs: 50_000)
        let valid = card(id: "valid")

        let visible = EndCardGating.visibleCards(
            [nonVideo, missingTarget, emptyTarget, inverted, valid],
            currentTime: 55.0,
            duration: 60)
        #expect(visible.map(\.id) == ["valid"])
    }

    @Test("dismissed, live and unknown-duration playback hide end cards")
    func gatingGuards() {
        let endCard = card()
        #expect(
            EndCardGating.visibleCards([endCard], currentTime: 55, duration: 60, isDismissed: true).isEmpty)
        #expect(
            EndCardGating.visibleCards([endCard], currentTime: 55, duration: 60, isLive: true).isEmpty)
        #expect(EndCardGating.visibleCards([endCard], currentTime: 55, duration: nil).isEmpty)
        #expect(EndCardGating.visibleCards([endCard], currentTime: 55, duration: 0).isEmpty)
        #expect(EndCardGating.visibleCards([endCard], currentTime: 55, duration: -10).isEmpty)
        #expect(EndCardGating.visibleCards([endCard], currentTime: 55, duration: .nan).isEmpty)
        #expect(EndCardGating.visibleCards([endCard], currentTime: .nan, duration: 60).isEmpty)
        #expect(EndCardGating.visibleCards([endCard], currentTime: -1, duration: 60).isEmpty)
    }
}

// MARK: - TOS end-card wiring

private final class EndCardStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var responses: [String: (statusCode: Int, body: Data)] = [:]

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url?.absoluteString ?? ""
        let match = Self.responses.filter { url.contains($0.key) }.max(by: { $0.key.count < $1.key.count })
        let (statusCode, body) = match.map { ($0.value.statusCode, $0.value.body) } ?? (200, Data("{}".utf8))
        guard let requestURL = request.url,
            let httpResponse = HTTPURLResponse(
                url: requestURL, statusCode: statusCode, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("TOS end-card fetch and tap-to-play (YT-04)", .serialized)
@MainActor
struct TOSEndCardWiringTests {

    @Test("fetchEndCards populates vm.endCards from api.fetchEndCards")
    func fetchPopulatesEndCards() async throws {
        let videoId = "endcard-vm-\(UUID().uuidString)"
        let response: [String: Any] = [
            "endscreen": [
                "endscreenRenderer": [
                    "elements": [
                        [
                            "endscreenElementRenderer": [
                                "id": "ec-1",
                                "style": "VIDEO",
                                "title": ["simpleText": "Watch Next"],
                                "left": 10.0,
                                "top": 20.0,
                                "width": 30.0,
                                "aspectRatio": 1.778,
                                "startMs": "1000",
                                "endMs": "5000",
                                "endpoint": ["watchEndpoint": ["videoId": "target-1"]],
                                "image": [
                                    "thumbnails": [["url": "https://example.com/thumb.jpg"]]
                                ],
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let body = try JSONSerialization.data(withJSONObject: response)
        EndCardStubURLProtocol.responses = ["player": (200, body)]
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [EndCardStubURLProtocol.self]
        let api = InnerTubeAPI(authToken: nil, session: URLSession(configuration: config))

        let vm = TOSPlayerViewModel(videoId: videoId, api: api)
        await vm.fetchEndCards()

        #expect(vm.endCards.count == 1)
        #expect(vm.endCards.first?.id == "ec-1")
        #expect(vm.endCards.first?.videoId == "target-1")
        #expect(vm.endCards.first?.title == "Watch Next")
        #expect(vm.endCards.first?.startMs == 1000)
        #expect(vm.endCards.first?.endMs == 5000)
    }

    @Test("playEndCard routes through onPlayNext and dismisses the overlay")
    func tapRoutesToNextVideo() {
        let vm = TOSPlayerViewModel(videoId: "current-video", api: InnerTubeAPI())
        let card = EndCard(
            id: "ec-tap",
            style: .video,
            videoId: "target-video",
            title: "Target Title",
            thumbnailURL: URL(string: "https://example.com/thumb.jpg"),
            left: 0,
            top: 0,
            width: 30,
            aspectRatio: 1.778,
            startMs: 1000,
            endMs: 5000)

        var advancedTo: Video?
        vm.onPlayNext = { advancedTo = $0 }
        vm.playEndCard(card)

        #expect(advancedTo?.id == "target-video")
        #expect(advancedTo?.title == "Target Title")
        #expect(advancedTo?.thumbnailURL?.absoluteString == "https://example.com/thumb.jpg")
        #expect(vm.endCardsDismissed)
    }

    @Test("playEndCard ignores cards without a target or targeting the current video")
    func tapIgnoresInvalidTargets() {
        let vm = TOSPlayerViewModel(videoId: "current-video", api: InnerTubeAPI())
        var advanced = false
        vm.onPlayNext = { _ in advanced = true }

        let noTarget = EndCard(
            id: "none", style: .video, videoId: nil, title: "No Target", thumbnailURL: nil,
            left: 0, top: 0, width: 20, aspectRatio: 1.778, startMs: 0, endMs: 1000)
        let selfTarget = EndCard(
            id: "self", style: .video, videoId: "current-video", title: "Same", thumbnailURL: nil,
            left: 0, top: 0, width: 20, aspectRatio: 1.778, startMs: 0, endMs: 1000)

        vm.playEndCard(noTarget)
        vm.playEndCard(selfTarget)

        #expect(!advanced)
        #expect(!vm.endCardsDismissed)
    }
}
#endif  // !os(tvOS)
