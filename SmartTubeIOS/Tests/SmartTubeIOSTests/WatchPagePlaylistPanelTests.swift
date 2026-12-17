#if !os(tvOS)
import Foundation
import Testing

@testable import SmartTubeIOSCore
@testable import SmartTubeIOS

// MARK: - WatchPagePlaylistSelection

@Suite("Watch-page playlist/queue selection (YT-04)")
struct WatchPagePlaylistSelectionTests {

    private func makeVideos(_ ids: [String]) -> [Video] {
        ids.enumerated().map { index, id in
            Video(id: id, title: "Video \(index)", channelTitle: "Channel \(index)")
        }
    }

    @Test("resolves current item and truncates upcoming items")
    func currentAndUpcoming() {
        let videos = makeVideos(["a", "b", "c", "d", "e"])
        let panel = WatchPagePlaylistSelection.panel(
            videos: videos, currentVideoId: "b", currentIndex: 1, upcomingLimit: 2)
        #expect(panel.totalCount == 5)
        #expect(panel.current?.index == 1)
        #expect(panel.current?.video.id == "b")
        #expect(panel.upcoming.map(\.index) == [2, 3])
        #expect(panel.upcoming.map(\.video.id) == ["c", "d"])
        #expect(!panel.isEmpty)
    }

    @Test("queue duplicates use the explicit index, not the first matching ID")
    func duplicateQueueIDs() {
        let videos = makeVideos(["a", "b", "b", "c"])
        let panel = WatchPagePlaylistSelection.panel(
            videos: videos, currentVideoId: "b", currentIndex: 2)
        #expect(panel.current?.index == 2)
        #expect(panel.upcoming.map(\.index) == [3])
        #expect(panel.upcoming.first?.video.id == "c")
    }

    @Test("stale index falls back to the first matching video ID")
    func staleIndexFallback() {
        let videos = makeVideos(["a", "b", "c"])
        let stale = WatchPagePlaylistSelection.panel(
            videos: videos, currentVideoId: "b", currentIndex: 99)
        #expect(stale.current?.index == 1)
        #expect(stale.upcoming.map(\.video.id) == ["c"])

        let mismatched = WatchPagePlaylistSelection.panel(
            videos: videos, currentVideoId: "b", currentIndex: 2)
        #expect(mismatched.current?.index == 1)
    }

    @Test("missing current video returns an empty panel")
    func missingCurrent() {
        let videos = makeVideos(["a", "b"])
        let panel = WatchPagePlaylistSelection.panel(
            videos: videos, currentVideoId: "missing", currentIndex: 0)
        #expect(panel.isEmpty)
        #expect(panel.current == nil)
        #expect(panel.upcoming.isEmpty)
        #expect(panel.totalCount == 2)
    }

    @Test("last item has no upcoming entries; zero limit keeps only current")
    func boundaries() {
        let videos = makeVideos(["a", "b"])
        let last = WatchPagePlaylistSelection.panel(
            videos: videos, currentVideoId: "b", currentIndex: 1)
        #expect(last.current?.video.id == "b")
        #expect(last.upcoming.isEmpty)

        let zero = WatchPagePlaylistSelection.panel(
            videos: videos, currentVideoId: "a", currentIndex: 0, upcomingLimit: 0)
        #expect(zero.current?.video.id == "a")
        #expect(zero.upcoming.isEmpty)

        let empty = WatchPagePlaylistSelection.panel(
            videos: [], currentVideoId: "a", currentIndex: 0)
        #expect(empty.isEmpty)
        #expect(empty.totalCount == 0)
    }

    @Test("queue context detection uses the synthetic queue playlist ID")
    func queueContext() {
        #expect(WatchPagePlaylistSelection.isQueueContext(CurrentQueueStore.playlistID))
        #expect(!WatchPagePlaylistSelection.isQueueContext("PL123"))
        #expect(!WatchPagePlaylistSelection.isQueueContext(nil))
    }
}

// MARK: - TOS watch page playlist wiring

private final class PlaylistPanelStubURLProtocol: URLProtocol, @unchecked Sendable {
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

@Suite("TOS watch-page playlist/queue panel wiring (YT-04)", .serialized)
@MainActor
struct TOSPlaylistPanelWiringTests {

    @Test("queue context loads items from the injected queue store")
    func queueContextLoadsInjectedStore() async {
        let store = CurrentQueueStore(suiteName: "test-tos-playlist-\(UUID().uuidString)")
        let first = Video(id: "q-1", title: "One", channelTitle: "Ch")
        let second = Video(id: "q-2", title: "Two", channelTitle: "Ch")
        let third = Video(id: "q-3", title: "Three", channelTitle: "Ch")
        await store.replaceAll(with: [first, second, third])

        let vm = TOSPlayerViewModel(
            videoId: second.id,
            playlistId: CurrentQueueStore.playlistID,
            playlistIndex: 1,
            api: InnerTubeAPI(),
            queueStore: store)
        await vm.fetchPlaylistUpNext()

        #expect(vm.playlistVideos.map(\.id) == ["q-1", "q-2", "q-3"])
        #expect(vm.playlistVideos.allSatisfy { $0.playlistId == CurrentQueueStore.playlistID })
        #expect(vm.playlistVideos.map(\.playlistIndex) == [0, 1, 2])
        #expect(!vm.isLoadingPlaylistVideos)

        let panel = WatchPagePlaylistSelection.panel(
            videos: vm.playlistVideos,
            currentVideoId: vm.videoId,
            currentIndex: vm.playlistIndex)
        #expect(panel.current?.index == 1)
        #expect(panel.upcoming.map(\.video.id) == ["q-3"])
    }

    @Test("tapping a queue row routes through onPlayNext with queue metadata")
    func tapQueueItem() async {
        let store = CurrentQueueStore(suiteName: "test-tos-playlist-tap-\(UUID().uuidString)")
        let first = Video(id: "tap-1", title: "One", channelTitle: "Ch")
        let second = Video(id: "tap-2", title: "Two", channelTitle: "Ch")
        await store.replaceAll(with: [first, second])

        let vm = TOSPlayerViewModel(
            videoId: first.id,
            playlistId: CurrentQueueStore.playlistID,
            playlistIndex: 0,
            api: InnerTubeAPI(),
            queueStore: store)
        await vm.fetchPlaylistUpNext()

        var advancedTo: Video?
        vm.onPlayNext = { advancedTo = $0 }
        vm.playPlaylistItem(at: 1)
        for _ in 0..<200 where advancedTo == nil {
            await Task.yield()
        }

        #expect(advancedTo?.id == second.id)
        #expect(advancedTo?.playlistId == CurrentQueueStore.playlistID)
        #expect(advancedTo?.playlistIndex == 1)
    }

    @Test("non-queue playlist loads and tags videos through fetchPlaylistVideos")
    func youtubePlaylistLoadsAndTaps() async throws {
        let response: [String: Any] = [
            "contents": [
                [
                    "playlistVideoRenderer": [
                        "videoId": "pl-a",
                        "title": ["simpleText": "First"],
                        "shortBylineText": ["runs": [["text": "Channel A"]]],
                    ]
                ],
                [
                    "playlistVideoRenderer": [
                        "videoId": "pl-b",
                        "title": ["simpleText": "Second"],
                        "shortBylineText": ["runs": [["text": "Channel B"]]],
                    ]
                ],
            ]
        ]
        let body = try JSONSerialization.data(withJSONObject: response)
        PlaylistPanelStubURLProtocol.responses = ["browse": (200, body)]

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PlaylistPanelStubURLProtocol.self]
        let api = InnerTubeAPI(authToken: nil, session: URLSession(configuration: config))
        let vm = TOSPlayerViewModel(
            videoId: "pl-b", playlistId: "PLtest123", playlistIndex: 1, api: api)

        await vm.fetchPlaylistUpNext()
        #expect(vm.playlistVideos.map(\.id) == ["pl-a", "pl-b"])
        #expect(vm.playlistVideos.map(\.playlistId) == ["PLtest123", "PLtest123"])
        #expect(vm.playlistVideos.map(\.playlistIndex) == [0, 1])

        var advancedTo: Video?
        vm.onPlayNext = { advancedTo = $0 }
        vm.playPlaylistItem(at: 0)
        #expect(advancedTo?.id == "pl-a")
        #expect(advancedTo?.playlistId == "PLtest123")
        #expect(advancedTo?.playlistIndex == 0)
    }
}
#endif  // !os(tvOS)
