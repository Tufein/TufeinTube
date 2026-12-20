import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - Trending parser fixture (V3)
//
// The FEtrending browse response shape: a feedTabbedHeaderRenderer plus
// twoColumnBrowseResultsRenderer → tabRenderer → richGridRenderer whose
// contents are richItemRenderer → videoRenderer items (the exact path
// NewPipeExtractor's YoutubeTrendingExtractor parses, and the same
// renderer types as the existing `videoRendererStillParsed` fixture),
// followed by a continuationItemRenderer. No live network — the payload
// is fed straight to the shared flat parser fetchTrending uses.

/// One `richItemRenderer` → `videoRenderer` grid entry, shaped like the
/// existing `videoRendererStillParsed` fixture's items.
private func trendingRichItem(
    id: String, title: String, channel: String, length: String, views: String
) -> [String: Any] {
    [
        "richItemRenderer": [
            "content": [
                "videoRenderer": [
                    "videoId": id,
                    "title": ["runs": [["text": title]]],
                    "ownerText": ["runs": [["text": channel]]],
                    "thumbnail": [
                        "thumbnails": [
                            ["url": "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"]
                        ]
                    ],
                    "lengthText": ["simpleText": length],
                    "viewCountText": ["simpleText": views],
                ]
            ]
        ]
    ]
}

@Suite("Trending — FEtrending payload parsing")
struct TrendingParserTests {

    @Test("richGridRenderer trending payload parses videos, metadata and continuation")
    func trendingPayloadParses() async throws {
        let trendingResponse: [String: Any] = [
            "header": [
                "feedTabbedHeaderRenderer": [
                    "title": ["runs": [["text": "Trending"]]]
                ]
            ],
            "contents": [
                "twoColumnBrowseResultsRenderer": [
                    "tabs": [
                        [
                            "tabRenderer": [
                                "selected": true,
                                "endpoint": [
                                    "browseEndpoint": ["browseId": "FEtrending"]
                                ],
                                "content": [
                                    "richGridRenderer": [
                                        "contents": [
                                            trendingRichItem(
                                                id: "trend000001", title: "Trending One",
                                                channel: "Channel One", length: "3:21", views: "1.2M views"),
                                            trendingRichItem(
                                                id: "trend000002", title: "Trending Two",
                                                channel: "Channel Two", length: "12:05", views: "864K views"),
                                            [
                                                "richItemRenderer": [
                                                    "content": [
                                                        "continuationItemRenderer": [
                                                            "continuationEndpoint": [
                                                                "continuationCommand": ["token": "TREND_CONT_TOKEN"]
                                                            ]
                                                        ]
                                                    ]
                                                ]
                                            ],
                                        ]
                                    ]
                                ],
                            ]
                        ]
                    ]
                ]
            ],
        ]

        let api = InnerTubeAPI()
        let group = try await api.parseVideoGroupForTesting(trendingResponse, title: "Trending")

        #expect(group.title == "Trending")
        #expect(group.videos.map(\.id) == ["trend000001", "trend000002"])
        #expect(group.videos.map(\.title) == ["Trending One", "Trending Two"])
        #expect(group.videos.map(\.channelTitle) == ["Channel One", "Channel Two"])
        #expect(group.videos.first?.duration == 201)  // 3:21
        #expect(group.videos.last?.duration == 725)  // 12:05
        #expect(group.nextPageToken == "TREND_CONT_TOKEN")
    }

    @Test("empty richGridRenderer contents parse to an empty group with no token")
    func emptyTrendingPayloadParses() async throws {
        let emptyResponse: [String: Any] = [
            "contents": [
                "twoColumnBrowseResultsRenderer": [
                    "tabs": [
                        [
                            "tabRenderer": [
                                "content": [
                                    "richGridRenderer": ["contents": []]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]

        let api = InnerTubeAPI()
        let group = try await api.parseVideoGroupForTesting(emptyResponse, title: "Trending")
        #expect(group.videos.isEmpty)
        #expect(group.nextPageToken == nil)
    }
}

// MARK: - TrendingViewModel mapping

private struct TrendingStubError: Error {}

/// Deterministic fetch stub: replays queued pages in call order and
/// records every continuation token it was called with.
private actor TrendingFetchStub {
    private var pages: [Result<VideoGroup, Error>]
    private(set) var tokens: [String?] = []

    init(pages: [Result<VideoGroup, Error>]) {
        self.pages = pages
    }

    func fetch(_ token: String?) throws -> VideoGroup {
        tokens.append(token)
        guard !pages.isEmpty else { throw TrendingStubError() }
        return try pages.removeFirst().get()
    }
}

private func trendingVideo(_ id: String) -> Video {
    Video(id: id, title: "Video \(id)", channelTitle: "Channel \(id)")
}

@Suite("TrendingViewModel — shelf/list mapping and pagination")
@MainActor
struct TrendingViewModelTests {

    @Test("first page maps videos in API order, deduped, with its token")
    func firstPageMapping() async throws {
        let stub = TrendingFetchStub(pages: [
            .success(
                VideoGroup(
                    title: "Trending",
                    videos: [trendingVideo("a"), trendingVideo("b"), trendingVideo("a")],
                    nextPageToken: "page2"))
        ])
        let vm = TrendingViewModel(fetch: { token in try await stub.fetch(token) })

        await vm.loadIfNeeded()

        #expect(vm.videos.map(\.id) == ["a", "b"])
        #expect(vm.nextPageToken == "page2")
        #expect(vm.error == nil)
        #expect(await stub.tokens == [nil])
    }

    @Test("loadIfNeeded does not refetch once content is present")
    func loadIfNeededSkipsWhenLoaded() async throws {
        let stub = TrendingFetchStub(pages: [
            .success(VideoGroup(title: "Trending", videos: [trendingVideo("a")], nextPageToken: nil))
        ])
        let vm = TrendingViewModel(fetch: { token in try await stub.fetch(token) })

        await vm.loadIfNeeded()
        await vm.loadIfNeeded()

        #expect(vm.videos.map(\.id) == ["a"])
        #expect(await stub.tokens == [nil])
    }

    @Test("loadMore appends the next page, dedupes overlap, updates token")
    func loadMoreAppendsAndUpdatesToken() async throws {
        let stub = TrendingFetchStub(pages: [
            .success(
                VideoGroup(title: "Trending", videos: [trendingVideo("a"), trendingVideo("b")], nextPageToken: "page2")),
            .success(
                VideoGroup(title: "Trending", videos: [trendingVideo("b"), trendingVideo("c")], nextPageToken: "page3")),
        ])
        let vm = TrendingViewModel(fetch: { token in try await stub.fetch(token) })

        await vm.loadIfNeeded()
        await vm.loadMore()

        #expect(vm.videos.map(\.id) == ["a", "b", "c"])
        #expect(vm.nextPageToken == "page3")
        #expect(await stub.tokens == [nil, "page2"])
    }

    @Test("loadMore is a no-op once pages are exhausted")
    func loadMoreStopsAtLastPage() async throws {
        let stub = TrendingFetchStub(pages: [
            .success(VideoGroup(title: "Trending", videos: [trendingVideo("a")], nextPageToken: nil))
        ])
        let vm = TrendingViewModel(fetch: { token in try await stub.fetch(token) })

        await vm.loadIfNeeded()
        await vm.loadMore()
        vm.loadMoreIfNeeded(lastVideoID: "a")

        #expect(vm.videos.map(\.id) == ["a"])
        #expect(await stub.tokens == [nil])
    }

    @Test("loadMoreIfNeeded ignores triggers that are not the last video")
    func loadMoreTriggerGuard() async throws {
        let stub = TrendingFetchStub(pages: [
            .success(
                VideoGroup(title: "Trending", videos: [trendingVideo("a"), trendingVideo("b")], nextPageToken: "page2"))
        ])
        let vm = TrendingViewModel(fetch: { token in try await stub.fetch(token) })

        await vm.loadIfNeeded()
        vm.loadMoreIfNeeded(lastVideoID: "a")  // not the last loaded video

        #expect(vm.videos.map(\.id) == ["a", "b"])
        #expect(await stub.tokens == [nil])
    }

    @Test("failed first load surfaces the error with no videos (shelf stays hidden)")
    func loadFailure() async throws {
        let stub = TrendingFetchStub(pages: [.failure(TrendingStubError())])
        let vm = TrendingViewModel(fetch: { token in try await stub.fetch(token) })

        await vm.loadIfNeeded()

        #expect(vm.videos.isEmpty)
        #expect(vm.error != nil)
        #expect(vm.nextPageToken == nil)
    }

    @Test("refresh replaces videos with the fresh first page")
    func refreshReplaces() async throws {
        let stub = TrendingFetchStub(pages: [
            .success(VideoGroup(title: "Trending", videos: [trendingVideo("a")], nextPageToken: "page2")),
            .success(VideoGroup(title: "Trending", videos: [trendingVideo("z")], nextPageToken: nil)),
        ])
        let vm = TrendingViewModel(fetch: { token in try await stub.fetch(token) })

        await vm.loadIfNeeded()
        await vm.refresh()

        #expect(vm.videos.map(\.id) == ["z"])
        #expect(vm.nextPageToken == nil)
        #expect(await stub.tokens == [nil, nil])
    }

    @Test("failed refresh keeps the videos already on screen")
    func failedRefreshKeepsContent() async throws {
        let stub = TrendingFetchStub(pages: [
            .success(VideoGroup(title: "Trending", videos: [trendingVideo("a")], nextPageToken: nil)),
            .failure(TrendingStubError()),
        ])
        let vm = TrendingViewModel(fetch: { token in try await stub.fetch(token) })

        await vm.loadIfNeeded()
        await vm.refresh()

        #expect(vm.videos.map(\.id) == ["a"])
        #expect(vm.error != nil)
    }
}
