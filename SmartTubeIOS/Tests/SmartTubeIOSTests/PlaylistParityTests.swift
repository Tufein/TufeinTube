import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - Helpers

private struct PlaylistTestFailure: Error {}

private struct NoOpQueueLoader: QueuedPlaylistLoader {
    // swiftlint:disable:next async_without_await
    func loadQueuedVideos(for playlistId: String) async -> [Video]? { nil }
}

@MainActor
private func waitForPlaylistCondition(
    timeout: TimeInterval = 5,
    _ condition: @MainActor () -> Bool
) async {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline {
        await Task.yield()
    }
}

private func playlistVideo(_ id: String) -> Video {
    Video(id: id, title: "Video \(id)", channelTitle: "Channel", setVideoId: "s\(id)")
}

@MainActor
private func moveCalls(_ mock: MockInnerTubeAPI) -> [MockInnerTubeAPI.Call] {
    mock.calls.filter { $0.method == "movePlaylistVideo" }
}

// MARK: - Playlist reorder

@Suite("PlaylistViewModel arbitrary move and rollback")
@MainActor
struct PlaylistReorderParityTests {

    private func makeLoadedVM(
        playlistId: String = "PLparity123",
        videos: [Video] = ["A", "B", "C", "D"].map(playlistVideo)
    ) async -> (PlaylistViewModel, MockInnerTubeAPI) {
        let mock = MockInnerTubeAPI()
        mock.playlistVideosResult = VideoGroup(title: "Playlist", videos: videos)
        let vm = PlaylistViewModel(api: mock, queueLoader: NoOpQueueLoader())
        vm.load(playlistId: playlistId)
        await waitForPlaylistCondition { vm.videos.count == videos.count && !vm.isLoading }
        return (vm, mock)
    }

    @Test("move to last sends a single ACTION_MOVE_VIDEO_AFTER call")
    func moveToLast() async {
        let (vm, mock) = await makeLoadedVM()
        await vm.moveAsync(from: 0, to: 3)

        #expect(vm.videos.map(\.id) == ["B", "C", "D", "A"])
        #expect(moveCalls(mock).map(\.args) == [["PLparity123", "sA", "sD"]])
        #expect(vm.error == nil)
    }

    @Test("move to middle sends one call and updates regular order")
    func moveToMiddle() async {
        let (vm, mock) = await makeLoadedVM()
        await vm.moveAsync(from: 3, to: 1)

        #expect(vm.videos.map(\.id) == ["A", "D", "B", "C"])
        #expect(moveCalls(mock).map(\.args) == [["PLparity123", "sD", "sA"]])
    }

    @Test("move from second to first swaps by moving the old first after it")
    func moveSecondToFirst() async {
        let (vm, mock) = await makeLoadedVM()
        await vm.moveAsync(from: 1, to: 0)

        #expect(vm.videos.map(\.id) == ["B", "A", "C", "D"])
        #expect(moveCalls(mock).map(\.args) == [["PLparity123", "sA", "sB"]])
    }

    @Test("move to first from deep in the list bubbles the moved entry up")
    func moveDeepEntryToFirst() async {
        let (vm, mock) = await makeLoadedVM()
        await vm.moveAsync(from: 3, to: 0)

        #expect(vm.videos.map(\.id) == ["D", "A", "B", "C"])
        #expect(
            moveCalls(mock).map(\.args) == [
                ["PLparity123", "sD", "sB"],
                ["PLparity123", "sD", "sA"],
                ["PLparity123", "sA", "sD"],
            ])
        #expect(vm.error == nil)
    }

    @Test("move failure rolls back the optimistic order and surfaces the error")
    func moveFailureRollsBack() async {
        let (vm, mock) = await makeLoadedVM()
        mock.errorToThrow = PlaylistTestFailure()
        await vm.moveAsync(from: 1, to: 3)

        #expect(vm.videos.map(\.id) == ["A", "B", "C", "D"])
        #expect(vm.error != nil)

        mock.errorToThrow = PlaylistTestFailure()
        await vm.moveAsync(from: 3, to: 0)
        #expect(vm.videos.map(\.id) == ["A", "B", "C", "D"])
        #expect(vm.error != nil)
    }

    @Test("onMove offsets map to final indices and dispatch optimistically")
    func onMoveOffsetsDispatch() async {
        let (vm, mock) = await makeLoadedVM()
        vm.move(fromOffsets: IndexSet(integer: 1), toOffset: 3)
        await waitForPlaylistCondition { vm.videos.map(\.id) == ["A", "C", "B", "D"] }

        #expect(vm.videos.map(\.id) == ["A", "C", "B", "D"])
        #expect(moveCalls(mock).map(\.args) == [["PLparity123", "sB", "sC"]])
    }

    @Test("Watch Later, Liked and Current Queue reject reorder calls")
    func protectedPlaylistsRejectMove() async {
        for playlistId in ["WL", "LL", CurrentQueueStore.playlistID] {
            let (vm, mock) = await makeLoadedVM(
                playlistId: playlistId, videos: [playlistVideo("A"), playlistVideo("B")])
            #expect(!vm.canReorder)
            mock.calls.removeAll()
            await vm.moveAsync(from: 0, to: 1)
            #expect(moveCalls(mock).isEmpty)
            #expect(vm.videos.map(\.id) == ["A", "B"])
            #expect(vm.error == nil)
        }
    }

    @Test("load adopts PlaylistDetails from the first page response")
    func loadAdoptsDetails() async {
        let expected = PlaylistDetails(
            title: "Remote Playlist",
            description: "A description",
            videoCount: 42,
            thumbnailURL: URL(string: "https://example.com/cover.jpg"),
            ownerName: "Owner",
            viewCountText: "1,234 views"
        )
        let mock = MockInnerTubeAPI()
        mock.playlistVideosResult = VideoGroup(
            title: "Playlist", videos: [playlistVideo("A")], playlistDetails: expected)
        let vm = PlaylistViewModel(api: mock, queueLoader: NoOpQueueLoader())
        vm.load(playlistId: "PLparity123")
        await waitForPlaylistCondition { vm.videos.count == 1 && !vm.isLoading }

        #expect(vm.details == expected)
    }
}

// MARK: - Playlist details parser

@Suite("Playlist header metadata parser")
struct PlaylistDetailsParserTests {

    @Test("legacy playlistHeaderRenderer parses title/description/count/cover/owner/views")
    func legacyPlaylistHeaderParser() async {
        let json: [String: Any] = [
            "header": [
                "playlistHeaderRenderer": [
                    "title": ["simpleText": "My Mix"],
                    "descriptionText": ["simpleText": "A description"],
                    "numVideosText": ["runs": [["text": "12 videos"]]],
                    "ownerText": ["runs": [["text": "Owner Name"]]],
                    "viewCountText": ["simpleText": "1,234 views"],
                    "thumbnail": ["thumbnails": [["url": "https://example.com/cover.jpg"]]],
                ]
            ]
        ]
        let api = InnerTubeAPI()
        let details = await api.parsePlaylistDetailsForTesting(json)
        #expect(details?.title == "My Mix")
        #expect(details?.description == "A description")
        #expect(details?.videoCount == 12)
        #expect(details?.thumbnailURL?.absoluteString == "https://example.com/cover.jpg")
        #expect(details?.ownerName == "Owner Name")
        #expect(details?.viewCountText == "1,234 views")
    }

    @Test("2026 pageHeaderRenderer playlist header parses dynamic title/metadata/hero image")
    func pageHeaderPlaylistParser() async {
        let json: [String: Any] = [
            "header": [
                "pageHeaderRenderer": [
                    "content": [
                        "pageHeaderViewModel": [
                            "title": [
                                "dynamicTextViewModel": ["text": ["content": "Modern Playlist"]]
                            ],
                            "description": [
                                "descriptionPreviewViewModel": [
                                    "description": ["content": "Modern description"]
                                ]
                            ],
                            "metadata": [
                                "contentMetadataViewModel": [
                                    "metadataRows": [
                                        ["metadataParts": [["text": ["content": "Owner Name"]]]],
                                        [
                                            "metadataParts": [
                                                ["text": ["content": "25 videos"]],
                                                ["text": ["content": "5,678 views"]],
                                            ]
                                        ],
                                    ]
                                ]
                            ],
                            "heroImage": [
                                "image": ["sources": [["url": "https://example.com/hero.jpg"]]]
                            ],
                        ]
                    ]
                ]
            ]
        ]
        let api = InnerTubeAPI()
        let details = await api.parsePlaylistDetailsForTesting(json)
        #expect(details?.title == "Modern Playlist")
        #expect(details?.description == "Modern description")
        #expect(details?.videoCount == 25)
        #expect(details?.viewCountText == "5,678 views")
        #expect(details?.thumbnailURL?.absoluteString == "https://example.com/hero.jpg")
    }

    @Test("malformed or empty playlist header returns nil instead of throwing")
    func malformedPlaylistHeaderReturnsNil() async {
        let api = InnerTubeAPI()
        let empty = await api.parsePlaylistDetailsForTesting([:])
        #expect(empty == nil)

        let malformed: [String: Any] = [
            "header": [
                "playlistHeaderRenderer": [
                    "title": 123,
                    "thumbnail": ["thumbnails": "bad"],
                    "numVideosText": ["runs": [["text": "many videos"]]],
                ]
            ]
        ]
        let result = await api.parsePlaylistDetailsForTesting(malformed)
        #expect(result == nil)
    }

    @Test("PlaylistDetails merging prefers incoming non-nil fields")
    func detailsMerging() {
        let base = PlaylistDetails(title: "Old", description: "Keep", videoCount: 3)
        let incoming = PlaylistDetails(title: "New", viewCountText: "10 views")
        let merged = base.merging(incoming)
        #expect(merged.title == "New")
        #expect(merged.description == "Keep")
        #expect(merged.videoCount == 3)
        #expect(merged.viewCountText == "10 views")
    }
}
