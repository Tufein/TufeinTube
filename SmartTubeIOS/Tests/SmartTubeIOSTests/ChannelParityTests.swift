import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - Helpers

private struct ChannelTestFailure: Error {}

@MainActor
private func waitForChannelCondition(
    timeout: TimeInterval = 5,
    _ condition: @MainActor () -> Bool
) async {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline {
        await Task.yield()
    }
}

private func makeChannelVideo(_ id: String, isShort: Bool = false) -> Video {
    Video(id: id, title: "Video \(id)", channelTitle: "Test Channel", channelId: "UCchannel", isShort: isShort)
}

private func legacyChannelHeaderFixture() -> [String: Any] {
    [
        "c4TabbedHeaderRenderer": [
            "title": "Legacy Channel",
            "avatar": ["thumbnails": [["url": "https://example.com/avatar.jpg"]]],
            "banner": ["thumbnails": [["url": "//example.com/banner.jpg"]]],
            "subscriberCountText": ["simpleText": "1.2M subscribers"],
            "videosCountText": ["simpleText": "42 videos"],
        ]
    ]
}

private func legacyChannelLinksFixture() -> [[String: Any]] {
    [
        [
            "channelExternalLinkViewModel": [
                "title": ["content": "Website"],
                "link": [
                    "content": "example.com",
                    "command": [
                        "commandExecutorCommand": [
                            "commands": [
                                ["urlEndpoint": ["url": "https://example.com"]]
                            ]
                        ]
                    ],
                ],
            ]
        ],
        [
            "channelExternalLinkViewModel": [
                "title": ["content": "Instagram"],
                "link": [
                    "content": "instagram.com/example",
                    "command": [
                        "urlEndpoint": ["baseUrl": "https://instagram.com/example"]
                    ],
                ],
            ]
        ],
        [
            "channelExternalLinkViewModel": [
                "title": ["content": "Broken"],
                "link": ["content": "not a url"],
            ]
        ],
    ]
}

private func legacyChannelContentFixture() -> [String: Any] {
    [
        "singleColumnBrowseResultsRenderer": [
            "tabs": [
                [
                    "tabRenderer": [
                        "selected": true,
                        "content": [
                            "sectionListRenderer": [
                                "contents": [
                                    [
                                        "itemSectionRenderer": [
                                            "contents": [
                                                [
                                                    "aboutChannelViewModel": [
                                                        "description": "About description",
                                                        "country": "Netherlands",
                                                        "viewCountText": "12,345,678 views",
                                                        "joinedDateText": [
                                                            "content": "Joined Jul 4, 2010",
                                                            "label": "Joined",
                                                        ],
                                                        "links": legacyChannelLinksFixture(),
                                                    ]
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ],
                    ]
                ]
            ]
        ]
    ]
}

// MARK: - In-channel search matching

@Suite("ChannelContentFilter")
struct ChannelContentFilterTests {

    private let videos = [
        Video(
            id: "v1", title: "Swift Concurrency Explained", channelTitle: "Dev Channel",
            description: "Actors and tasks"),
        Video(
            id: "v2", title: "Café Recipes", channelTitle: "Cooking Channel",
            description: "Crème brûlée tutorial"),
        Video(id: "v3", title: "Unrelated Upload", channelTitle: "Café Recipes"),
    ]

    @Test("empty or whitespace query returns the full list")
    func emptyQueryReturnsAll() {
        #expect(ChannelContentFilter.filterVideos(videos, query: "").map(\.id) == ["v1", "v2", "v3"])
        #expect(ChannelContentFilter.filterVideos(videos, query: "   \n").map(\.id) == ["v1", "v2", "v3"])
    }

    @Test("matches title, channel and description case/diacritic-insensitively")
    func matchesAcrossFields() {
        #expect(ChannelContentFilter.filterVideos(videos, query: "swift").map(\.id) == ["v1"])
        #expect(ChannelContentFilter.filterVideos(videos, query: "dev channel").map(\.id) == ["v1"])
        #expect(ChannelContentFilter.filterVideos(videos, query: "creme brulee").map(\.id) == ["v2"])
        #expect(ChannelContentFilter.filterVideos(videos, query: "cafe").map(\.id) == ["v2", "v3"])
        #expect(ChannelContentFilter.filterVideos(videos, query: "actors").map(\.id) == ["v1"])
    }

    @Test("multi-token queries require every token to match")
    func multiTokenRequiresAllTokens() {
        #expect(ChannelContentFilter.filterVideos(videos, query: "swift concurrency").map(\.id) == ["v1"])
        #expect(ChannelContentFilter.filterVideos(videos, query: "swift cooking").isEmpty)
        #expect(ChannelContentFilter.filterVideos(videos, query: "no-such-term").isEmpty)
    }

    @Test("playlists match title and description, with empty query returning all")
    func playlistMatching() {
        let playlists = [
            PlaylistInfo(id: "p1", title: "Swift Talks", description: "iOS conference sessions"),
            PlaylistInfo(id: "p2", title: "Music Mix", description: "Focus playlists"),
        ]
        #expect(ChannelContentFilter.filterPlaylists(playlists, query: "").map(\.id) == ["p1", "p2"])
        #expect(ChannelContentFilter.filterPlaylists(playlists, query: "swift").map(\.id) == ["p1"])
        #expect(ChannelContentFilter.filterPlaylists(playlists, query: "conference").map(\.id) == ["p1"])
        #expect(ChannelContentFilter.filterPlaylists(playlists, query: "music focus").map(\.id) == ["p2"])
        #expect(ChannelContentFilter.filterPlaylists(playlists, query: "missing").isEmpty)
    }

    @Test("matches helpers return true for blank query and false for non-matches")
    func matchesHelpers() {
        #expect(ChannelContentFilter.matches(video: videos[0], query: " "))
        #expect(!ChannelContentFilter.matches(video: videos[0], query: "cooking"))
        #expect(ChannelContentFilter.matches(playlist: PlaylistInfo(id: "p", title: "Focus"), query: "focus"))
        #expect(!ChannelContentFilter.matches(playlist: PlaylistInfo(id: "p", title: "Focus"), query: "swift"))
    }
}

// MARK: - Channel parser extras

@Suite("Channel banner, links and About metadata parsing")
struct ChannelParserExtrasTests {

    @Test("legacy c4TabbedHeaderRenderer banner + aboutChannelViewModel links/metadata parse")
    func legacyBannerLinksAndAbout() async throws {
        let json: [String: Any] = [
            "header": legacyChannelHeaderFixture(),
            "metadata": [
                "channelMetadataRenderer": [
                    "externalId": "UClegacy123",
                    "title": "Legacy Channel",
                ]
            ],
            "contents": legacyChannelContentFixture(),
        ]

        let api = InnerTubeAPI()
        let (channel, _) = try await api.parseChannelForTesting(json, channelId: "UClegacy123")

        #expect(channel.id == "UClegacy123")
        #expect(channel.title == "Legacy Channel")
        #expect(channel.description == "About description")
        #expect(channel.bannerURL?.absoluteString == "https://example.com/banner.jpg")
        #expect(channel.links.count == 2)
        #expect(channel.links.first?.title == "Website")
        #expect(channel.links.first?.url.absoluteString == "https://example.com")
        #expect(channel.links.last?.title == "Instagram")
        #expect(channel.links.last?.url.absoluteString == "https://instagram.com/example")
        #expect(channel.joinedDateText == "Joined Jul 4, 2010")
        #expect(channel.channelViewCountText == "12,345,678 views")
        #expect(channel.country == "Netherlands")
        #expect(channel.statsLine == "1.2M subscribers · 42 videos")
    }

    @Test("2026 pageHeaderRenderer bannerViewModel + metadata rows parse tolerantly")
    func modernPageHeaderBanner() async throws {
        let json: [String: Any] = [
            "header": [
                "pageHeaderRenderer": [
                    "content": [
                        "pageHeaderViewModel": [
                            "title": [
                                "dynamicTextViewModel": ["text": ["content": "Modern Channel"]]
                            ],
                            "metadata": [
                                "contentMetadataViewModel": [
                                    "metadataRows": [
                                        ["metadataParts": [["text": ["content": "@modern"]]]],
                                        [
                                            "metadataParts": [
                                                ["text": ["content": "2.5M subscribers"]],
                                                ["text": ["content": "120 videos"]],
                                            ]
                                        ],
                                    ]
                                ]
                            ],
                            "banner": [
                                "bannerViewModel": [
                                    "image": ["sources": [["url": "https://example.com/page-banner.jpg"]]],
                                    "imageDark": ["sources": [["url": "https://example.com/dark-banner.jpg"]]],
                                ]
                            ],
                        ]
                    ]
                ]
            ],
            "metadata": [
                "channelMetadataRenderer": [
                    "externalId": "UCmodern123",
                    "title": "Modern Channel",
                ]
            ],
        ]

        let api = InnerTubeAPI()
        let (channel, _) = try await api.parseChannelForTesting(json, channelId: "UCmodern123")
        #expect(channel.id == "UCmodern123")
        #expect(channel.title == "Modern Channel")
        #expect(channel.handle == "@modern")
        #expect(channel.subscriberCount == "2.5M subscribers")
        #expect(channel.videoCount == "120 videos")
        #expect(channel.bannerURL?.absoluteString == "https://example.com/page-banner.jpg")
        #expect(channel.links.isEmpty)
        #expect(channel.joinedDateText == nil)
    }

    @Test("malformed optional banner/link fields are ignored without failing parse")
    func malformedExtrasAreTolerated() async throws {
        let json: [String: Any] = [
            "header": [
                "c4TabbedHeaderRenderer": [
                    "title": "Broken Extras",
                    "banner": ["thumbnails": "not-an-array"],
                ]
            ],
            "metadata": [
                "channelMetadataRenderer": ["externalId": "UCbroken", "title": "Broken Extras"]
            ],
            "aboutChannelViewModel": [
                "country": ["unexpected": true],
                "links": [
                    ["channelExternalLinkViewModel": ["title": ["content": "Bad"], "link": "wrong"]],
                    ["channelExternalLinkViewModel": ["link": ["command": ["urlEndpoint": ["url": 123]]]]],
                ],
            ],
        ]
        let api = InnerTubeAPI()
        let (channel, _) = try await api.parseChannelForTesting(json, channelId: "UCbroken")
        #expect(channel.id == "UCbroken")
        #expect(channel.bannerURL == nil)
        #expect(channel.links.isEmpty)
        #expect(channel.country == nil)
    }

    @Test("Channel Codable tolerates missing optional keys and round-trips new metadata")
    func channelCodableMigration() throws {
        let legacyJSON = Data(#"{"id":"UC1","title":"Old Channel"}"#.utf8)
        let legacy = try JSONDecoder().decode(Channel.self, from: legacyJSON)
        #expect(legacy.id == "UC1")
        #expect(legacy.links.isEmpty)
        #expect(legacy.bannerURL == nil)
        #expect(!legacy.isSubscribed)

        let link = ChannelLink(title: "Site", url: URL(string: "https://example.com") ?? URL(fileURLWithPath: "/"))
        let original = Channel(
            id: "UC2",
            title: "New",
            bannerURL: URL(string: "https://example.com/banner.jpg"),
            links: [link],
            joinedDateText: "Joined 2020",
            channelViewCountText: "99 views",
            country: "NL"
        )
        let decoded = try JSONDecoder().decode(Channel.self, from: JSONEncoder().encode(original))
        #expect(decoded == original)
        #expect(decoded.links.first?.url.absoluteString == "https://example.com")
    }
}

// MARK: - Channel tabs pagination & errors

@Suite("ChannelViewModel tabs: errors and Playlists pagination")
@MainActor
struct ChannelViewModelParityTests {

    private func makeLoadedVM(mock: MockInnerTubeAPI) async -> ChannelViewModel {
        mock.channelResult = (
            Channel(id: "UCchannel", title: "Test Channel"),
            VideoGroup(title: "Home", videos: [])
        )
        mock.channelVideosResult = VideoGroup(title: "Videos", videos: [makeChannelVideo("v1")])
        let vm = ChannelViewModel(api: mock)
        await vm.loadAsync(channelId: "UCchannel")
        return vm
    }

    @Test("Playlists tab pages with continuation token, dedupes and clears token at end")
    func playlistsPagination() async throws {
        let mock = MockInnerTubeAPI()
        let vm = await makeLoadedVM(mock: mock)
        mock.channelPlaylistsResult = (
            playlists: [PlaylistInfo(id: "PL1", title: "First", videoCount: 2)],
            nextPageToken: "page2"
        )
        vm.loadPlaylistsTabIfNeeded()
        await waitForChannelCondition { vm.hasLoadedPlaylists && !vm.isLoadingPlaylists }

        #expect(vm.playlists.map(\.id) == ["PL1"])
        #expect(vm.hasMorePlaylists)

        mock.channelPlaylistsResult = (
            playlists: [PlaylistInfo(id: "PL1", title: "Duplicate"), PlaylistInfo(id: "PL2", title: "Second")],
            nextPageToken: nil
        )
        await vm.loadMorePlaylistsAsync()

        #expect(vm.playlists.map(\.id) == ["PL1", "PL2"])
        #expect(!vm.hasMorePlaylists)
        #expect(!vm.playlistsLoadMoreFailed)
        #expect(
            mock.calls.contains {
                $0.method == "fetchChannelPlaylists" && $0.args == ["UCchannel", "page2"]
            })
    }

    @Test("Playlists load-more failure preserves list + token and retry appends")
    func playlistsLoadMoreFailurePreserves() async throws {
        let mock = MockInnerTubeAPI()
        let vm = await makeLoadedVM(mock: mock)
        mock.channelPlaylistsResult = (
            playlists: [PlaylistInfo(id: "PL1", title: "First")],
            nextPageToken: "page2"
        )
        vm.loadPlaylistsTabIfNeeded()
        await waitForChannelCondition { vm.hasLoadedPlaylists && !vm.isLoadingPlaylists }

        mock.channelPlaylistsError = ChannelTestFailure()
        await vm.loadMorePlaylistsAsync()
        #expect(vm.playlistsLoadMoreFailed)
        #expect(vm.playlists.map(\.id) == ["PL1"])
        #expect(vm.hasMorePlaylists)

        mock.channelPlaylistsError = nil
        mock.channelPlaylistsResult = (
            playlists: [PlaylistInfo(id: "PL2", title: "Second")],
            nextPageToken: nil
        )
        await vm.loadMorePlaylistsAsync()
        #expect(!vm.playlistsLoadMoreFailed)
        #expect(vm.playlists.map(\.id) == ["PL1", "PL2"])
        #expect(!vm.hasMorePlaylists)
    }

    @Test("Shorts, Live and Playlists tab failures set explicit failure flags")
    func tabFailureFlags() async throws {
        let mock = MockInnerTubeAPI()
        let vm = await makeLoadedVM(mock: mock)
        mock.channelShortsError = ChannelTestFailure()
        mock.channelLiveError = ChannelTestFailure()
        mock.channelPlaylistsError = ChannelTestFailure()

        vm.loadShortsTabIfNeeded()
        await waitForChannelCondition { vm.shortsLoadFailed && !vm.isLoadingShortsTab }
        #expect(vm.shortsLoadFailed)
        #expect(!vm.hasLoadedShortsTab)

        vm.loadLiveTabIfNeeded()
        await waitForChannelCondition { vm.liveLoadFailed && !vm.isLoadingLive }
        #expect(vm.liveLoadFailed)
        #expect(!vm.hasLoadedLive)

        vm.loadPlaylistsTabIfNeeded()
        await waitForChannelCondition { vm.playlistsLoadFailed && !vm.isLoadingPlaylists }
        #expect(vm.playlistsLoadFailed)
        #expect(!vm.hasLoadedPlaylists)
    }

    @Test("channel notification mute preference survives a fresh defaults instance")
    func notificationMutePersistence() throws {
        let suite = "channel-mute-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(!ChannelNotificationSeenStore.isMuted("UC1", defaults: defaults))
        ChannelNotificationSeenStore.setMuted(true, channelId: "UC1", defaults: defaults)

        let relaunched = try #require(UserDefaults(suiteName: suite))
        #expect(ChannelNotificationSeenStore.isMuted("UC1", defaults: relaunched))
        #expect(!ChannelNotificationSeenStore.isMuted("UC2", defaults: relaunched))

        ChannelNotificationSeenStore.setMuted(false, channelId: "UC1", defaults: relaunched)
        #expect(!ChannelNotificationSeenStore.isMuted("UC1", defaults: defaults))
    }
}
