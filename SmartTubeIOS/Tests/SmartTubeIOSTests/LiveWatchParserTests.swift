import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - Helpers

private func wrapVideoRenderer(_ renderer: [String: Any], key: String = "videoRenderer") -> [String: Any] {
    [
        "contents": [
            "sectionListRenderer": [
                "contents": [
                    [
                        "itemSectionRenderer": [
                            "contents": [[key: renderer]]
                        ]
                    ]
                ]
            ]
        ]
    ]
}

private func makeVideoRendererDict() -> [String: Any] {
    [
        "videoId": "LIVE_OR_UPCOMING",
        "title": ["simpleText": "Live / Upcoming Video"],
        "ownerText": ["runs": [["text": "Channel"]]],
        "thumbnail": [
            "thumbnails": [["url": "https://i.ytimg.com/vi/LIVE_OR_UPCOMING/hqdefault.jpg"]]
        ],
    ]
}

private func makePlaylistVideoRendererDict() -> [String: Any] {
    [
        "videoId": "PL_LIVE_1",
        "setVideoId": "SET_1",
        "title": ["simpleText": "Playlist Live Video"],
        "shortBylineText": ["runs": [["text": "Channel"]]],
        "thumbnail": [
            "thumbnails": [["url": "https://i.ytimg.com/vi/PL_LIVE_1/hqdefault.jpg", "width": 120, "height": 90]]
        ],
        "thumbnailOverlays": [
            ["thumbnailOverlayTimeStatusRenderer": ["text": ["simpleText": "8:34"], "style": "DEFAULT"]]
        ],
    ]
}

// MARK: - Renderer live / upcoming parsing

@Suite("Live and upcoming renderer parsing")
struct LiveUpcomingRendererTests {

    @Test("playlistVideoRenderer parses a LIVE_NOW badge instead of hardcoding isLive=false")
    func playlistVideoRendererLiveBadge() async throws {
        var renderer = makePlaylistVideoRendererDict()
        renderer["badges"] = [
            ["metadataBadgeRenderer": ["style": "BADGE_STYLE_TYPE_LIVE_NOW", "label": "LIVE"]]
        ]
        let api = InnerTubeAPI()
        let group = try await api.parseVideoGroupForTesting(
            ["items": [["playlistVideoRenderer": renderer]]], title: nil)
        let video = try #require(group.videos.first)
        #expect(video.isLive)
        #expect(!video.isUpcoming)
        #expect(video.setVideoId == "SET_1")
    }

    @Test("playlistVideoRenderer parses legacy LIVE thumbnail overlay style")
    func playlistVideoRendererLiveOverlay() async throws {
        var renderer = makePlaylistVideoRendererDict()
        renderer["thumbnailOverlays"] = [
            ["thumbnailOverlayTimeStatusRenderer": ["text": ["simpleText": "LIVE"], "style": "LIVE"]]
        ]
        let api = InnerTubeAPI()
        let group = try await api.parseVideoGroupForTesting(
            ["items": [["playlistVideoRenderer": renderer]]], title: nil)
        let video = try #require(group.videos.first)
        #expect(video.isLive)
    }

    @Test("playlistVideoRenderer parses upcomingEventData startTime + text")
    func playlistVideoRendererUpcomingEventData() async throws {
        var renderer = makePlaylistVideoRendererDict()
        renderer["upcomingEventData"] = [
            "startTime": "4102444800",
            "upcomingEventText": ["simpleText": "Premieres in 2 days"],
        ]
        let api = InnerTubeAPI()
        let group = try await api.parseVideoGroupForTesting(
            ["items": [["playlistVideoRenderer": renderer]]], title: nil)
        let video = try #require(group.videos.first)
        #expect(video.isUpcoming)
        #expect(!video.isLive)
        #expect(video.publishedAt == Date(timeIntervalSince1970: 4_102_444_800))
        #expect(video.publishedTimeText == "Premieres in 2 days")
    }

    @Test("videoRenderer parses upcomingEventData defensively")
    func videoRendererUpcomingEventData() async throws {
        var renderer = makeVideoRendererDict()
        renderer["upcomingEventData"] = [
            "startTime": "1893456000",
            "isReminderSet": false,
            "upcomingEventText": ["runs": [["text": "Scheduled for "], ["text": "Jan 1, 2030"]]],
        ]
        let api = InnerTubeAPI()
        let group = try await api.parseVideoGroupForTesting(wrapVideoRenderer(renderer), title: nil)
        let video = try #require(group.videos.first)
        #expect(video.isUpcoming)
        #expect(!video.isLive)
        #expect(video.publishedAt == Date(timeIntervalSince1970: 1_893_456_000))
        #expect(video.publishedTimeText == "Scheduled for Jan 1, 2030")
    }

    @Test("videoRenderer parses an UPCOMING/SCHEDULED badge")
    func videoRendererUpcomingBadge() async throws {
        var renderer = makeVideoRendererDict()
        renderer["badges"] = [
            ["metadataBadgeRenderer": ["style": "BADGE_STYLE_TYPE_SCHEDULED", "label": "UPCOMING"]]
        ]
        let api = InnerTubeAPI()
        let group = try await api.parseVideoGroupForTesting(wrapVideoRenderer(renderer), title: nil)
        let video = try #require(group.videos.first)
        #expect(video.isUpcoming)
        #expect(!video.isLive)
    }

    @Test("videoRenderer recognises a premiere text without marking past 'Premiered' videos")
    func videoRendererPremiereText() async throws {
        var upcoming = makeVideoRendererDict()
        upcoming["publishedTimeText"] = ["simpleText": "Premieres in 3 hours"]
        let past = makeVideoRendererDict().merging(
            ["videoId": "PAST_PREMIERE", "publishedTimeText": ["simpleText": "Premiered 2 days ago"]],
            uniquingKeysWith: { _, new in new })
        let api = InnerTubeAPI()
        let upcomingGroup = try await api.parseVideoGroupForTesting(wrapVideoRenderer(upcoming), title: nil)
        let pastGroup = try await api.parseVideoGroupForTesting(wrapVideoRenderer(past), title: nil)
        let upcomingVideo = try #require(upcomingGroup.videos.first)
        let pastVideo = try #require(pastGroup.videos.first)
        #expect(upcomingVideo.isUpcoming)
        #expect(upcomingVideo.publishedTimeText == "Premieres in 3 hours")
        #expect(!pastVideo.isUpcoming)
        #expect(pastVideo.publishedAt != nil)
    }

    @Test("videoRenderer parses LIVE_NOW badge / LIVE overlay and clears upcoming")
    func videoRendererLiveBadge() async throws {
        var renderer = makeVideoRendererDict()
        renderer["badges"] = [
            ["metadataBadgeRenderer": ["style": "BADGE_STYLE_TYPE_LIVE_NOW", "label": "LIVE"]]
        ]
        renderer["upcomingEventData"] = ["startTime": "4102444800"]
        let api = InnerTubeAPI()
        let group = try await api.parseVideoGroupForTesting(wrapVideoRenderer(renderer), title: nil)
        let video = try #require(group.videos.first)
        #expect(video.isLive)
        #expect(!video.isUpcoming)
    }
}

// MARK: - NextInfo live metadata + continuation parsing

@Suite("/next live stream info and live-chat continuation")
struct NextLiveInfoParserTests {

    @Test("videoPrimaryInfoRenderer.viewCount.videoViewCountRenderer isLive + watching text")
    func liveInfoFromPrimaryInfo() async {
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
                                                "shortViewCount": ["runs": [["text": "1.2K watching"]]],
                                                "viewCount": ["runs": [["text": "1,234 watching"]]],
                                                "isLive": true,
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let api = InnerTubeAPI()
        let info = await api.parseLiveStreamInfoForTesting(json)
        #expect(info?.isLive == true)
        #expect(info?.isUpcoming == false)
        #expect(info?.viewerCountText == "1.2K watching")
    }

    @Test("microformat liveBroadcastDetails timestamps are parsed")
    func liveInfoFromMicroformat() async {
        let json: [String: Any] = [
            "microformat": [
                "playerMicroformatRenderer": [
                    "liveBroadcastDetails": [
                        "isLiveNow": true,
                        "startTimestamp": "1700000000",
                        "endTimestamp": "1700003600",
                    ]
                ]
            ]
        ]
        let api = InnerTubeAPI()
        let info = await api.parseLiveStreamInfoForTesting(json)
        #expect(info?.isLive == true)
        #expect(info?.startTimestamp == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(info?.endTimestamp == Date(timeIntervalSince1970: 1_700_003_600))
    }

    @Test("future startTimestamp with isLiveNow=false marks upcoming")
    func liveInfoUpcomingFromFutureStart() async {
        let json: [String: Any] = [
            "liveBroadcastDetails": [
                "isLiveNow": false,
                "startTimestamp": "4102444800",
            ]
        ]
        let api = InnerTubeAPI()
        let info = await api.parseLiveStreamInfoForTesting(json)
        #expect(info?.isUpcoming == true)
        #expect(info?.isLive == false)
        #expect(info?.startTimestamp == Date(timeIntervalSince1970: 4_102_444_800))
    }

    @Test("upcomingEventData also surfaces as LiveStreamInfo")
    func liveInfoUpcomingEventData() async {
        let json: [String: Any] = [
            "upcomingEventData": ["startTime": "4102444800", "upcomingEventText": ["simpleText": "Scheduled"]]
        ]
        let api = InnerTubeAPI()
        let info = await api.parseLiveStreamInfoForTesting(json)
        #expect(info?.isUpcoming == true)
        #expect(info?.startTimestamp == Date(timeIntervalSince1970: 4_102_444_800))
    }

    @Test("regular VOD /next returns nil live info")
    func liveInfoNilForVOD() async {
        let json: [String: Any] = [
            "videoPrimaryInfoRenderer": [
                "viewCount": [
                    "videoViewCountRenderer": [
                        "shortViewCount": ["simpleText": "27K views"],
                        "isLive": false,
                    ]
                ]
            ]
        ]
        let api = InnerTubeAPI()
        let info = await api.parseLiveStreamInfoForTesting(json)
        #expect(info == nil)
    }

    @Test("live-chat continuation is extracted from the live-chat engagement panel")
    func continuationFromLiveChatPanel() async {
        let json: [String: Any] = [
            "engagementPanels": [
                [
                    "engagementPanelSectionListRenderer": [
                        "panelIdentifier": "live-chat",
                        "content": [
                            "liveChatRenderer": [
                                "continuations": [
                                    ["reloadContinuationData": ["continuation": "CHAT_PANEL_TOKEN"]]
                                ]
                            ]
                        ],
                    ]
                ]
            ]
        ]
        let api = InnerTubeAPI()
        let token = await api.parseLiveChatContinuationForTesting(json)
        #expect(token == "CHAT_PANEL_TOKEN")
    }

    @Test("live-chat continuation is extracted from conversationBar / liveChatRenderer")
    func continuationFromConversationBar() async {
        let json: [String: Any] = [
            "conversationBar": [
                "conversationBarRenderer": [
                    "liveChatRenderer": [
                        "continuations": [
                            ["invalidationContinuationData": ["continuation": "CONVO_BAR_TOKEN"]]
                        ]
                    ]
                ]
            ]
        ]
        let api = InnerTubeAPI()
        let token = await api.parseLiveChatContinuationForTesting(json)
        #expect(token == "CONVO_BAR_TOKEN")
    }

    @Test("comments panel continuation is never mistaken for live chat")
    func commentsPanelNotLiveChat() async {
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
        let token = await api.parseLiveChatContinuationForTesting(json)
        #expect(token == nil)
    }

    @Test("NextInfo live fields round-trip and legacy JSON without them still decodes")
    func nextInfoCodableBackwardCompatibility() throws {
        let info = NextInfo(
            relatedVideos: [], likeStatus: .none, chapters: [],
            liveStreamInfo: LiveStreamInfo(isLive: true, viewerCountText: "5 watching"),
            liveChatContinuation: "CHAT_TOKEN"
        )
        let data = try JSONEncoder().encode(info)
        let decoded = try JSONDecoder().decode(NextInfo.self, from: data)
        #expect(decoded.liveStreamInfo?.isLive == true)
        #expect(decoded.liveChatContinuation == "CHAT_TOKEN")

        var raw = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        raw.removeValue(forKey: "liveStreamInfo")
        raw.removeValue(forKey: "liveChatContinuation")
        let legacyData = try JSONSerialization.data(withJSONObject: raw)
        let legacy = try JSONDecoder().decode(NextInfo.self, from: legacyData)
        #expect(legacy.liveStreamInfo == nil)
        #expect(legacy.liveChatContinuation == nil)
    }
}

// MARK: - LiveSeekPolicy

@Suite("LiveSeekPolicy — DVR seek clamping")
struct LiveSeekPolicyTests {

    @Test("clamps absolute seek into the finite DVR window")
    func clampsAbsoluteSeek() {
        #expect(LiveSeekPolicy.clampedSeekTime(-5, duration: 120) == 0)
        #expect(LiveSeekPolicy.clampedSeekTime(45, duration: 120) == 45)
        #expect(LiveSeekPolicy.clampedSeekTime(500, duration: 120) == 120)
    }

    @Test("returns nil when live stream has no finite seekable window")
    func noSeekableWindow() {
        #expect(LiveSeekPolicy.clampedSeekTime(30, duration: nil) == nil)
        #expect(LiveSeekPolicy.clampedSeekTime(30, duration: 0) == nil)
        #expect(LiveSeekPolicy.clampedSeekTime(30, duration: -1) == nil)
        #expect(LiveSeekPolicy.clampedSeekTime(30, duration: .nan) == nil)
        #expect(LiveSeekPolicy.clampedSeekTime(30, duration: .infinity) == nil)
        #expect(!LiveSeekPolicy.hasSeekableWindow(duration: 0.5))
        #expect(LiveSeekPolicy.hasSeekableWindow(duration: 1))
    }

    @Test("relative seeks clamp and reject non-finite input")
    func clampsRelativeSeek() {
        #expect(LiveSeekPolicy.clampedRelativeSeek(currentTime: 10, delta: -25, duration: 120) == 0)
        #expect(LiveSeekPolicy.clampedRelativeSeek(currentTime: 110, delta: 30, duration: 120) == 120)
        #expect(LiveSeekPolicy.clampedRelativeSeek(currentTime: 10, delta: 5, duration: nil) == nil)
        #expect(LiveSeekPolicy.clampedSeekTime(.nan, duration: 120) == nil)
        #expect(LiveSeekPolicy.clampedRelativeSeek(currentTime: .infinity, delta: 5, duration: 120) == nil)
    }
}

// MARK: - WatchPageLiveText

@Suite("WatchPageLiveText — live wording and badges")
struct WatchPageLiveTextTests {

    @Test("live viewer counts use watching, VOD counts use views")
    func viewerCountWording() {
        #expect(
            WatchPageLiveText.viewerCountText(
                count: 1_500, resolvedText: nil, fallbackText: nil, isLive: true) == "1.5K watching")
        #expect(
            WatchPageLiveText.viewerCountText(
                count: 1_500, resolvedText: nil, fallbackText: nil, isLive: false) == "1.5K views")
        #expect(
            WatchPageLiveText.viewerCountText(
                count: 1, resolvedText: nil, fallbackText: nil, isLive: false) == "1 view")
    }

    @Test("resolved text is normalised for live and kept for VOD")
    func resolvedTextNormalisation() {
        #expect(
            WatchPageLiveText.viewerCountText(
                count: nil, resolvedText: "1,234 views", fallbackText: nil, isLive: true) == "1,234 watching")
        #expect(
            WatchPageLiveText.viewerCountText(
                count: nil, resolvedText: "1,234 watching", fallbackText: nil, isLive: true) == "1,234 watching")
        #expect(
            WatchPageLiveText.viewerCountText(
                count: nil, resolvedText: "1.8B views", fallbackText: nil, isLive: false) == "1.8B views")
        #expect(
            WatchPageLiveText.liveWatchingText("preview 5 views") == "preview 5 watching")
    }

    @Test("fallback text and empty inputs behave defensively")
    func fallbackAndEmpty() {
        #expect(
            WatchPageLiveText.viewerCountText(
                count: nil, resolvedText: "  ", fallbackText: "2K watching", isLive: true) == "2K watching")
        #expect(
            WatchPageLiveText.viewerCountText(count: nil, resolvedText: nil, fallbackText: nil, isLive: false) == nil)
        #expect(WatchPageLiveText.liveBadgeText == "LIVE")
        #expect(WatchPageLiveText.upcomingBadgeText == "UPCOMING")
    }
}
