import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - Helpers

/// Wraps a TVHTML5 tileRenderer in the minimal browse envelope parseVideoGroup walks.
private func makeTVTileResponse(_ tile: [String: Any]) -> [String: Any] {
    [
        "contents": [
            "sectionListRenderer": [
                "contents": [
                    [
                        "itemSectionRenderer": [
                            "contents": [["tileRenderer": tile]]
                        ]
                    ]
                ]
            ]
        ]
    ]
}

/// Wraps a WEB lockupViewModel in the minimal browse envelope parseVideoGroup walks.
private func makeLockupResponse(_ lockup: [String: Any]) -> [String: Any] {
    [
        "contents": [
            "sectionListRenderer": [
                "contents": [
                    [
                        "itemSectionRenderer": [
                            "contents": [["lockupViewModel": lockup]]
                        ]
                    ]
                ]
            ]
        ]
    ]
}

private func makeLockup(
    videoId: String, rows: [[String: Any]], image: [String: Any]? = nil
) -> [String: Any] {
    [
        "contentType": "LOCKUP_CONTENT_TYPE_VIDEO",
        "rendererContext": [
            "commandContext": [
                "onTap": [
                    "innertubeCommand": [
                        "watchEndpoint": ["videoId": videoId]
                    ]
                ]
            ]
        ],
        "metadata": [
            "lockupMetadataViewModel": [
                "title": ["content": "Lockup Video"],
                "metadata": [
                    "contentMetadataViewModel": [
                        "metadataRows": rows
                    ]
                ],
            ]
        ],
        "contentImage": [
            "thumbnailViewModel": [
                "image": image ?? ["thumbnails": [["url": "https://i.ytimg.com/vi/\(videoId)/hqdefault.jpg"]]]
            ]
        ],
    ]
}

// MARK: - 2026 TVHTML5 tile metadata

@Suite("2026 TVHTML5 tile metadata — views + upload age on one line")
struct TVTileMetadataTests {

    private func make2026Tile() -> [String: Any] {
        [
            "contentType": "TILE_CONTENT_TYPE_VIDEO",
            "onSelectCommand": ["watchEndpoint": ["videoId": "pXC_PYeB6F8"]],
            "metadata": [
                "tileMetadataRenderer": [
                    "title": ["simpleText": "Live at The O2"],
                    "lines": [
                        [
                            "lineRenderer": [
                                "items": [
                                    ["lineItemRenderer": ["text": ["runs": [["text": "Rick Astley"]]]]],
                                    ["lineItemRenderer": ["text": ["simpleText": " \u{00A0} "]]],
                                    ["lineItemRenderer": ["icon": ["iconType": "PLAY_ARROW_OUTLINED"]]],
                                    [
                                        "lineItemRenderer": [
                                            "text": [
                                                "accessibility": ["accessibilityData": ["label": "131 thousand views"]],
                                                "simpleText": "131K",
                                            ]
                                        ]
                                    ],
                                    ["lineItemRenderer": ["text": ["simpleText": " "]]],
                                    [
                                        "lineItemRenderer": [
                                            "text": [
                                                "accessibility": ["accessibilityData": ["label": "5 months ago"]],
                                                "simpleText": "5mo ago",
                                            ]
                                        ]
                                    ],
                                ]
                            ]
                        ]
                    ],
                ]
            ],
            "header": [
                "tileHeaderRenderer": [
                    "thumbnail": ["thumbnails": [["url": "https://i.ytimg.com/vi/pXC_PYeB6F8/mqdefault.jpg"]]]
                ]
            ],
        ]
    }

    @Test("parseTileRenderer extracts views and compact relative date from line 0")
    func tile2026SingleLine_parsesViewsAndDate() async throws {
        let api = InnerTubeAPI()
        let group = try await api.parseVideoGroupForTesting(makeTVTileResponse(make2026Tile()), title: nil)
        let video = try #require(group.videos.first)
        #expect(video.channelTitle == "Rick Astley")
        #expect(video.viewCount == 131_000)
        #expect(video.publishedTimeText == "5mo ago")
        let publishedAt = try #require(video.publishedAt, "5mo ago should parse to a Date")
        #expect(abs(publishedAt.timeIntervalSinceNow + TimeInterval(5 * 30 * 86_400)) < TimeInterval(2 * 86_400))
        // Locale-aware label (EN "5 months ago" / NL "5 maanden geleden").
        #expect(
            video.relativeUploadLabel?.contains("month") == true
                || video.relativeUploadLabel?.contains("maand") == true)
    }

    @Test("parseTileRenderer still handles the older second-line metadata layout")
    func tileLegacySecondLine_stillParsesViews() async throws {
        let tile: [String: Any] = [
            "contentType": "TILE_CONTENT_TYPE_VIDEO",
            "onSelectCommand": ["watchEndpoint": ["videoId": "legacyvid"]],
            "metadata": [
                "tileMetadataRenderer": [
                    "title": ["simpleText": "Legacy Tile"],
                    "lines": [
                        ["lineRenderer": ["items": [["lineItemRenderer": ["text": ["simpleText": "Channel"]]]]]],
                        [
                            "lineRenderer": [
                                "items": [
                                    ["lineItemRenderer": ["text": ["simpleText": "1.2K views"]]],
                                    ["lineItemRenderer": ["text": ["simpleText": "2 years ago"]]],
                                ]
                            ]
                        ],
                    ],
                ]
            ],
            "header": [
                "tileHeaderRenderer": [
                    "thumbnail": ["thumbnails": [["url": "https://i.ytimg.com/vi/legacyvid/mqdefault.jpg"]]]
                ]
            ],
        ]
        let api = InnerTubeAPI()
        let group = try await api.parseVideoGroupForTesting(makeTVTileResponse(tile), title: nil)
        let video = try #require(group.videos.first)
        #expect(video.viewCount == 1_200)
        #expect(video.publishedTimeText == "2 years ago")
        #expect(video.publishedAt != nil)
    }
}

// MARK: - 2026 WEB lockup metadata

@Suite("2026 WEB lockup metadata — compact dates and single-row channel listings")
struct LockupMetadata2026Tests {

    @Test("parseLockupViewModel reads compact views/date and channel title from two rows")
    func lockupTwoRows_compactMetadata() async throws {
        let rows: [[String: Any]] = [
            ["metadataParts": [["text": ["content": "Rick Astley"]]]],
            [
                "metadataParts": [
                    [
                        "text": ["content": "210M"],
                        "accessibilityLabel": "210 million views",
                        "leadingIcon": ["name": "PLAY_ARROW_OUTLINED"],
                    ],
                    ["text": ["content": "17y ago"], "accessibilityLabel": "17 years ago"],
                ]
            ],
        ]
        let api = InnerTubeAPI()
        let group = try await api.parseVideoGroupForTesting(
            makeLockupResponse(makeLockup(videoId: "yPYZpwSpKmA", rows: rows)), title: nil)
        let video = try #require(group.videos.first)
        #expect(video.channelTitle == "Rick Astley")
        #expect(video.viewCount == 210_000_000)
        #expect(video.publishedTimeText == "17y ago")
        let publishedAt = try #require(video.publishedAt, "17y ago should parse to a Date")
        #expect(abs(publishedAt.timeIntervalSinceNow + TimeInterval(17 * 365 * 86_400)) < TimeInterval(30 * 86_400))
    }

    @Test("parseLockupViewModel handles channel Videos tab single row (views + date, no channel)")
    func lockupSingleRow_channelVideosTab() async throws {
        let rows: [[String: Any]] = [
            [
                "metadataParts": [
                    ["text": ["content": "27K views"]],
                    ["text": ["content": "2 weeks ago"]],
                ]
            ]
        ]
        let api = InnerTubeAPI()
        let group = try await api.parseVideoGroupForTesting(
            makeLockupResponse(makeLockup(videoId: "chanvid", rows: rows)), title: nil)
        let video = try #require(group.videos.first)
        #expect(video.channelTitle == "")
        #expect(video.viewCount == 27_000)
        #expect(video.publishedTimeText == "2 weeks ago")
        #expect(video.publishedAt != nil)
    }

    @Test("parseLockupViewModel keeps working with the legacy '4 months ago' wording")
    func lockupLegacyFullDate() async throws {
        let rows: [[String: Any]] = [
            ["metadataParts": [["text": ["content": "Channel Name"]]]],
            [
                "metadataParts": [
                    ["text": ["content": "1.2M views"]],
                    ["text": ["content": "4 months ago"]],
                ]
            ],
        ]
        let api = InnerTubeAPI()
        let group = try await api.parseVideoGroupForTesting(
            makeLockupResponse(makeLockup(videoId: "legacylock", rows: rows)), title: nil)
        let video = try #require(group.videos.first)
        #expect(video.viewCount == 1_200_000)
        #expect(video.publishedTimeText == "4 months ago")
        #expect(video.publishedAt != nil)
    }

    @Test("parseLockupViewModel reads 2026 thumbnail sources (no legacy thumbnails array)")
    func lockupThumbnailSources2026() async throws {
        let rows: [[String: Any]] = [
            ["metadataParts": [["text": ["content": "Rick Astley"]]]]
        ]
        // Same shape as live /next lockups: contentImage.thumbnailViewModel.image.sources
        // with {url,width,height} and no `thumbnails` key. Larger source listed first
        // to prove we pick by area, not array order.
        let image: [String: Any] = [
            "sources": [
                [
                    "url": "https://i.ytimg.com/vi/yPYZpwSpKmA/hqdefault.jpg?w=336",
                    "width": 336, "height": 188,
                ],
                [
                    "url": "https://i.ytimg.com/vi/yPYZpwSpKmA/hqdefault.jpg?w=168",
                    "width": 168, "height": 94,
                ],
            ]
        ]
        let api = InnerTubeAPI()
        let group = try await api.parseVideoGroupForTesting(
            makeLockupResponse(makeLockup(videoId: "yPYZpwSpKmA", rows: rows, image: image)), title: nil)
        let video = try #require(group.videos.first)
        #expect(video.thumbnailURL?.absoluteString.hasSuffix("w=336") == true)
    }

    @Test("parseLockupViewModel still reads legacy thumbnail thumbnails")
    func lockupThumbnailLegacy() async throws {
        let rows: [[String: Any]] = [
            ["metadataParts": [["text": ["content": "Rick Astley"]]]]
        ]
        let api = InnerTubeAPI()
        let group = try await api.parseVideoGroupForTesting(
            makeLockupResponse(makeLockup(videoId: "legacylock", rows: rows)), title: nil)
        let video = try #require(group.videos.first)
        #expect(video.thumbnailURL?.absoluteString == "https://i.ytimg.com/vi/legacylock/hqdefault.jpg")
    }
}

// MARK: - Channel stats + watch metadata

@Suite("Channel stats and video stats helpers")
struct ChannelStatsTests {

    @Test("Channel.statsLine combines subscribers and video count")
    func channelStatsLine() {
        let channel = Channel(
            id: "UCuAXFkgsw1L7xaCfnd5JJOw",
            title: "Rick Astley",
            subscriberCount: "4.57M subscribers",
            videoCount: "445 videos",
            handle: "@RickAstleyYT"
        )
        #expect(channel.statsLine == "4.57M subscribers · 445 videos")
        #expect(channel.handle == "@RickAstleyYT")
    }

    @Test("Channel.statsLine is nil when no stats are known")
    func channelStatsLineEmpty() {
        let channel = Channel(id: "UCtest", title: "Test")
        #expect(channel.statsLine == nil)
    }

    @Test("Relative upload label falls back to raw API text when date failed to parse")
    func relativeUploadLabelRawFallback() {
        let video = Video(id: "v", title: "T", channelTitle: "C", publishedTimeText: "5mo ago")
        #expect(video.relativeUploadLabel == "5mo ago")
    }

    @Test("Live view count displays as watching")
    func liveViewCountWatching() {
        let video = Video(id: "v", title: "T", channelTitle: "C", viewCount: 1_500, isLive: true)
        #expect(video.formattedViewCount == "1.5K watching")
    }
}

// MARK: - Channel subscription state

@Suite("Channel subscription state parsing")
struct ChannelSubscriptionStateTests {

    @Test("channelRenderer.subscriptionButton.subscribed is parsed")
    func channelRendererSubscriptionButton() {
        let json: [String: Any] = ["subscriptionButton": ["subscribed": true]]
        #expect(channelSubscriptionState(in: json) == true)
    }

    @Test("subscribeButtonRenderer.subscribed is parsed")
    func subscribeButtonRendererSubscribed() {
        let json: [String: Any] = ["subscribeButtonRenderer": ["subscribed": false]]
        #expect(channelSubscriptionState(in: json) == false)
    }

    @Test("subscribeButtonViewModel.subscribeButtonContent.subscribeState.subscribed is parsed")
    func subscribeButtonViewModelState() {
        let json: [String: Any] = [
            "subscribeButtonViewModel": [
                "subscribeButtonContent": [
                    "subscribeState": ["subscribed": true]
                ]
            ]
        ]
        #expect(channelSubscriptionState(in: json) == true)
    }

    @Test("Button titles are used as a fallback")
    func buttonTitleFallback() {
        let subscribed: [String: Any] = [
            "actions": [
                "actionsRows": [
                    ["actions": [["buttonViewModel": ["title": "Subscribed"]]]]
                ]
            ]
        ]
        let subscribe: [String: Any] = [
            "actions": [
                "actionsRows": [
                    ["actions": [["buttonViewModel": ["title": "Subscribe"]]]]
                ]
            ]
        ]
        #expect(channelSubscriptionState(in: subscribed) == true)
        #expect(channelSubscriptionState(in: subscribe) == false)
    }

    @Test("No subscription signal returns nil")
    func noSignal() {
        #expect(channelSubscriptionState(in: ["title": ["simpleText": "A channel"]]) == nil)
    }
}

// MARK: - Comment likes & sorting

@Suite("Comment likes and sort tokens")
struct CommentLikesSortingTests {

    @Test("Comment like/unlike action params match the protobuf encoding")
    func commentActionParamsEncoding() {
        let like = InnerTubeAPI.commentActionParams(
            actionType: 5, undo: false, videoId: "dQw4w9WgXcQ", commentId: "UgzKYksqeQ5gA3t0g0F4AaABAg")
        let unlike = InnerTubeAPI.commentActionParams(
            actionType: 5, undo: true, videoId: "dQw4w9WgXcQ", commentId: "UgzKYksqeQ5gA3t0g0F4AaABAg")
        #expect(like == "CAUQAhoaVWd6S1lrc3FlUTVnQTN0MGcwRjRBYUFCQWcqC2RRdzR3OVdnWGNRMAA4ALoBASA%3D")
        #expect(unlike == "CAUQAhoaVWd6S1lrc3FlUTVnQTN0MGcwRjRBYUFCQWcqC2RRdzR3OVdnWGNRMAA4AboBASA%3D")
        #expect(like != unlike)
    }

    @Test("Comment dislike/unlike action params use type 4")
    func commentDislikeParamsEncoding() {
        let dislike = InnerTubeAPI.commentActionParams(
            actionType: 4, undo: false, videoId: "dQw4w9WgXcQ", commentId: "UgzKYksqeQ5gA3t0g0F4AaABAg")
        let undislike = InnerTubeAPI.commentActionParams(
            actionType: 4, undo: true, videoId: "dQw4w9WgXcQ", commentId: "UgzKYksqeQ5gA3t0g0F4AaABAg")
        #expect(dislike == "CAQQAhoaVWd6S1lrc3FlUTVnQTN0MGcwRjRBYUFCQWcqC2RRdzR3OVdnWGNRMAA4ALoBASA%3D")
        #expect(undislike == "CAQQAhoaVWd6S1lrc3FlUTVnQTN0MGcwRjRBYUFCQWcqC2RRdzR3OVdnWGNRMAA4AboBASA%3D")
    }

    @Test("Top/Newest sort tokens are read from sortFilterSubMenuRenderer")
    func commentSortTokens() async {
        let json: [String: Any] = [
            "engagementPanels": [
                [
                    "engagementPanelSectionListRenderer": [
                        "header": [
                            "engagementPanelTitleHeaderRenderer": [
                                "menu": [
                                    "sortFilterSubMenuRenderer": [
                                        "subMenuItems": [
                                            [
                                                "title": "Top",
                                                "selected": true,
                                                "serviceEndpoint": [
                                                    "continuationCommand": ["token": "top-token"]
                                                ],
                                            ],
                                            [
                                                "title": "Newest",
                                                "selected": false,
                                                "serviceEndpoint": [
                                                    "continuationCommand": ["token": "newest-token"]
                                                ],
                                            ],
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
        let tokens = await api.parseCommentSortTokensForTesting(json)
        #expect(tokens[.top] == "top-token")
        #expect(tokens[.newest] == "newest-token")
        #expect(tokens.count == 2)
    }
}

// MARK: - Posting comments

@Suite("Comment create params")
struct CommentCreateParamsTests {

    @Test("Top-level createCommentParams matches the protobuf encoding")
    func topLevelParams() {
        let params = InnerTubeAPI.createCommentParams(videoId: "dQw4w9WgXcQ", commentId: nil)
        #expect(params == "EgtkUXc0dzlXZ1hjUSoCCABQBw%3D%3D")
    }

    @Test("Reply createCommentParams includes the parent comment id field")
    func replyParams() {
        let params = InnerTubeAPI.createCommentParams(
            videoId: "dQw4w9WgXcQ", commentId: "UgzKYksqeQ5gA3t0g0F4AaABAg")
        #expect(params == "EgtkUXc0dzlXZ1hjUSIaVWd6S1lrc3FlUTVnQTN0MGcwRjRBYUFCQWcqAggAUAc%3D")
    }

    @Test("Server createReplyParams are found under the toolbar surface replyCommand")
    func serverReplyParamsParsing() async {
        let json: [String: Any] = [
            "frameworkUpdates": [
                "entityBatchUpdate": [
                    "mutations": [
                        [
                            "payload": [
                                "engagementToolbarSurfaceEntityPayload": [
                                    "key": "surface-1",
                                    "replyCommand": [
                                        "dialogCommand": [
                                            "createCommentReplyEndpoint": [
                                                "createReplyParams": "server-reply-params"
                                            ]
                                        ]
                                    ],
                                ]
                            ]
                        ]
                    ]
                ]
            ],
            "onResponseReceivedEndpoints": [
                [
                    "reloadContinuationItemsCommand": [
                        "continuationItems": [
                            [
                                "commentThreadRenderer": [
                                    "commentViewModel": [
                                        "commentViewModel": [
                                            "commentId": "comment-1",
                                            "toolbarSurfaceKey": "surface-1",
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ],
        ]
        let api = InnerTubeAPI()
        let params = await api.parseCommentReplyParamsForTesting(json)
        #expect(params["comment-1"] == "server-reply-params")
    }
}

// MARK: - Comment replies

@Suite("Comment replies parsing")
struct CommentRepliesParsingTests {

    @Test("Reply threads map top-level comment IDs to reply continuation tokens")
    func replyTokenMapping() async {
        let json: [String: Any] = [
            "onResponseReceivedEndpoints": [
                [
                    "reloadContinuationItemsCommand": [
                        "continuationItems": [
                            [
                                "commentThreadRenderer": [
                                    "commentViewModel": [
                                        "commentViewModel": ["commentId": "comment-1"]
                                    ],
                                    "replies": [
                                        "commentRepliesRenderer": [
                                            "contents": [
                                                [
                                                    "continuationItemRenderer": [
                                                        "continuationEndpoint": [
                                                            "continuationCommand": ["token": "reply-token-1"]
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
            ]
        ]
        let api = InnerTubeAPI()
        let tokens = await api.parseCommentReplyTokensForTesting(json)
        #expect(tokens["comment-1"] == "reply-token-1")
        #expect(tokens.count == 1)
    }

    @Test("Entity parsing reads toolbar counts, replyLevel and reply tokens")
    func entityRepliesParsing() async throws {
        let json: [String: Any] = [
            "frameworkUpdates": [
                "entityBatchUpdate": [
                    "mutations": [
                        [
                            "payload": [
                                "engagementToolbarStateEntityPayload": [
                                    "key": "ts1",
                                    "likeState": "TOOLBAR_LIKE_STATE_LIKED",
                                ]
                            ]
                        ],
                        [
                            "payload": [
                                "commentEntityPayload": [
                                    "properties": [
                                        "commentId": "comment-1",
                                        "content": ["content": "Top level"],
                                        "publishedTime": "1 day ago",
                                        "replyLevel": 0,
                                        "toolbarStateKey": "ts1",
                                    ],
                                    "author": [
                                        "displayName": "@top",
                                        "avatarThumbnailUrl": "https://example.com/a.jpg",
                                    ],
                                    "toolbar": [
                                        "likeCountLiked": "12",
                                        "likeCountNotliked": "11",
                                        "replyCount": "3",
                                    ],
                                ]
                            ]
                        ],
                        [
                            "payload": [
                                "commentEntityPayload": [
                                    "properties": [
                                        "commentId": "comment-1.r1",
                                        "content": ["content": "A reply"],
                                        "publishedTime": "1 hour ago",
                                        "replyLevel": 1,
                                    ],
                                    "author": ["displayName": "@reply"],
                                    "toolbar": ["likeCountNotliked": "4"],
                                ]
                            ]
                        ],
                    ]
                ]
            ]
        ]
        let api = InnerTubeAPI()
        let comments = await api.parseCommentsForTesting(json, replyTokens: ["comment-1": "reply-token-1"])
        #expect(comments.count == 2)
        let top = try #require(comments.first)
        #expect(top.id == "comment-1")
        #expect(top.likeCount == "12")
        #expect(top.isLiked == true)
        #expect(top.replyCount == 3)
        #expect(top.replyLevel == 0)
        #expect(top.replyToken == "reply-token-1")
        let reply = try #require(comments.last)
        #expect(reply.id == "comment-1.r1")
        #expect(reply.likeCount == "4")
        #expect(reply.replyCount == nil)
        #expect(reply.replyLevel == 1)
        #expect(reply.replyToken == nil)
    }
}

// MARK: - Channel notification seen store

@Suite("Channel notification seen store")
struct ChannelNotificationSeenStoreTests {

    @Test("New IDs are feed order minus seen, baseline/max-capping work")
    func seenStoreBehavior() throws {
        let suite = "seen-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(ChannelNotificationSeenStore.hasBaseline(for: "UC1", defaults: defaults) == false)
        #expect(
            ChannelNotificationSeenStore.newVideoIDs(feedIDs: ["a", "b", "c"], seen: ["b"]) == ["a", "c"])

        ChannelNotificationSeenStore.markSeen(ids: ["a", "b"], for: "UC1", defaults: defaults)
        #expect(ChannelNotificationSeenStore.hasBaseline(for: "UC1", defaults: defaults))
        #expect(ChannelNotificationSeenStore.seenIDs(for: "UC1", defaults: defaults) == ["a", "b"])

        ChannelNotificationSeenStore.markSeen(ids: ["b", "c"], for: "UC1", defaults: defaults)
        #expect(ChannelNotificationSeenStore.seenIDs(for: "UC1", defaults: defaults) == ["a", "b", "c"])
        #expect(
            ChannelNotificationSeenStore.newVideoIDs(feedIDs: ["c", "d"], seen: ["a", "b", "c"]) == ["d"])
    }

    @Test("Per-channel mute and unread counter persist")
    func muteAndUnread() throws {
        let suite = "mute-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(ChannelNotificationSeenStore.isMuted("UC1", defaults: defaults) == false)
        ChannelNotificationSeenStore.setMuted(true, channelId: "UC1", defaults: defaults)
        #expect(ChannelNotificationSeenStore.isMuted("UC1", defaults: defaults))
        ChannelNotificationSeenStore.setMuted(false, channelId: "UC1", defaults: defaults)
        #expect(ChannelNotificationSeenStore.isMuted("UC1", defaults: defaults) == false)

        #expect(ChannelNotificationSeenStore.unreadCount(defaults: defaults) == 0)
        ChannelNotificationSeenStore.addUnread(3, defaults: defaults)
        ChannelNotificationSeenStore.addUnread(2, defaults: defaults)
        #expect(ChannelNotificationSeenStore.unreadCount(defaults: defaults) == 5)
        ChannelNotificationSeenStore.resetUnread(defaults: defaults)
        #expect(ChannelNotificationSeenStore.unreadCount(defaults: defaults) == 0)
    }

    @Test("Channel notification setting defaults off and round-trips")
    func channelNotificationsDefaultOff() throws {
        #expect(AppSettings().channelNotificationsEnabled == false)
        var settings = AppSettings()
        settings.channelNotificationsEnabled = true
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded.channelNotificationsEnabled == true)
    }
}

// MARK: - Channel tabs (Shorts / Live / Playlists)

@Suite("Channel tab parsers")
struct ChannelTabParserTests {

    @Test("shortsLockupViewModel reads 2026 secondRow metadata and stays a Short")
    func shortsSecondRowViewCount() async {
        let lockup: [String: Any] = [
            "onTap": [
                "innertubeCommand": [
                    "reelWatchEndpoint": [
                        "videoId": "short123",
                        "thumbnail": ["thumbnails": [["url": "https://i.ytimg.com/vi/short123/frame0.jpg"]]],
                    ]
                ]
            ],
            "overlayMetadata": [
                "primaryText": ["content": "Swinging Christmas"],
                "secondRow": [
                    "metadataParts": [["text": ["content": "15K views"]]]
                ],
            ],
        ]
        let api = InnerTubeAPI()
        let video = await api.parseShortsLockupViewModel(lockup)
        #expect(video?.id == "short123")
        #expect(video?.title == "Swinging Christmas")
        #expect(video?.viewCount == 15_000)
        #expect(video?.isShort == true)
    }

    @Test("Playlist lockups parse id, title, video count and thumbnail")
    func playlistLockupParsing() async {
        let lockup: [String: Any] = [
            "contentId": "PLtest123",
            "contentType": "LOCKUP_CONTENT_TYPE_PLAYLIST",
            "contentImage": [
                "collectionThumbnailViewModel": [
                    "primaryThumbnail": [
                        "thumbnailViewModel": [
                            "image": ["sources": [["url": "https://i.ytimg.com/vi/vid1/hqdefault.jpg"]]],
                            "overlays": [
                                [
                                    "thumbnailOverlayBadgeViewModel": [
                                        "thumbnailBadges": [
                                            [
                                                "thumbnailBadgeViewModel": ["text": "3 videos"]
                                            ]
                                        ]
                                    ]
                                ]
                            ],
                        ]
                    ]
                ]
            ],
            "metadata": [
                "lockupMetadataViewModel": ["title": ["content": "My Playlist"]]
            ],
        ]
        let json: [String: Any] = [
            "contents": [
                "twoColumnBrowseResultsRenderer": [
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
                                                            "gridRenderer": [
                                                                "items": [["lockupViewModel": lockup]]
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
        ]
        let api = InnerTubeAPI()
        let playlists = await api.parseChannelPlaylistsForTesting(json)
        #expect(playlists.count == 1)
        #expect(playlists.first?.id == "PLtest123")
        #expect(playlists.first?.title == "My Playlist")
        #expect(playlists.first?.videoCount == 3)
        #expect(playlists.first?.thumbnailURL != nil)
    }

    @Test("Selected-tab continuation token is used instead of a header description token")
    func selectedTabContinuationToken() async {
        let json: [String: Any] = [
            "header": [
                "pageHeaderRenderer": [
                    "content": [
                        "pageHeaderViewModel": [
                            "description": [
                                "descriptionPreviewViewModel": [
                                    "rendererContext": [
                                        "commandContext": [
                                            "onTap": [
                                                "innertubeCommand": [
                                                    "showEngagementPanelEndpoint": [
                                                        "engagementPanel": [
                                                            "engagementPanelSectionListRenderer": [
                                                                "content": [
                                                                    "sectionListRenderer": [
                                                                        "contents": [
                                                                            [
                                                                                "itemSectionRenderer": [
                                                                                    "contents": [
                                                                                        [
                                                                                            "continuationItemRenderer": [
                                                                                                "continuationEndpoint": [
                                                                                                    "continuationCommand": [
                                                                                                        "token": "header-token"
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
                    ]
                ]
            ],
            "contents": [
                "twoColumnBrowseResultsRenderer": [
                    "tabs": [
                        [
                            "tabRenderer": [
                                "selected": true,
                                "content": [
                                    "richGridRenderer": [
                                        "contents": [
                                            ["continuationItemRenderer": [
                                                "continuationEndpoint": [
                                                    "continuationCommand": ["token": "tab-token"]
                                                ]
                                            ]]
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
        let token = await api.channelTabNextPageTokenForTesting(json)
        #expect(token == "tab-token")
    }
}

// MARK: - Comments pagination

@Suite("Comments pagination token")
struct CommentsPaginationTests {

    private func continuationItem(_ token: String) -> [String: Any] {
        [
            "continuationItemRenderer": [
                "continuationEndpoint": [
                    "continuationCommand": ["token": token]
                ]
            ]
        ]
    }

    @Test("Last top-level continuation item is used, not a nested reply token")
    func lastTopLevelTokenWins() async {
        let json: [String: Any] = [
            "onResponseReceivedEndpoints": [
                [
                    "reloadContinuationItemsCommand": [
                        "continuationItems": [
                            [
                                "commentThreadRenderer": [
                                    "replies": [
                                        "commentRepliesRenderer": [
                                            "contents": [continuationItem("reply-token")]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ],
                [
                    "reloadContinuationItemsCommand": [
                        "continuationItems": [
                            ["commentThreadRenderer": [String: Any]()],
                            continuationItem("next-page-token"),
                        ]
                    ]
                ],
            ]
        ]
        let api = InnerTubeAPI()
        let token = await api.parseCommentsNextPageTokenForTesting(json)
        #expect(token == "next-page-token")
    }

    @Test("appendContinuationItemsAction is supported")
    func appendActionToken() async {
        let json: [String: Any] = [
            "onResponseReceivedActions": [
                [
                    "appendContinuationItemsAction": [
                        "continuationItems": [
                            ["commentThreadRenderer": [String: Any]()],
                            continuationItem("page-two-token"),
                        ]
                    ]
                ]
            ]
        ]
        let api = InnerTubeAPI()
        let token = await api.parseCommentsNextPageTokenForTesting(json)
        #expect(token == "page-two-token")
    }

    @Test("Reply pages read token from continuationItemRenderer.button.buttonRenderer.command")
    func replyShowMoreToken() async {
        let json: [String: Any] = [
            "onResponseReceivedEndpoints": [
                [
                    "appendContinuationItemsAction": [
                        "continuationItems": [
                            ["commentViewModel": ["commentViewModel": ["commentId": "r1"]]],
                            [
                                "continuationItemRenderer": [
                                    "button": [
                                        "buttonRenderer": [
                                            "command": [
                                                "continuationCommand": ["token": "more-replies-token"]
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
        let api = InnerTubeAPI()
        let token = await api.parseCommentsNextPageTokenForTesting(json)
        #expect(token == "more-replies-token")
    }

    @Test("No continuation item yields nil")
    func noToken() async {
        let api = InnerTubeAPI()
        let token = await api.parseCommentsNextPageTokenForTesting(["contents": [String]()])
        #expect(token == nil)
    }
}

// MARK: - Return YouTube Dislike

@Suite("Return YouTube Dislike")
struct ReturnYouTubeDislikeTests {

    @Test("Vote decodes the live RYD payload and computes ratio fractions")
    func voteDecodingAndFractions() throws {
        let json = """
            {
                "id": "dQw4w9WgXcQ",
                "likes": 19540904,
                "dislikes": 522869,
                "rating": 4.895758589373993,
                "viewCount": 1846800963,
                "deleted": false
            }
            """.data(using: .utf8)!
        let vote = try JSONDecoder().decode(ReturnYouTubeDislikeVote.self, from: json)
        #expect(vote.id == "dQw4w9WgXcQ")
        #expect(vote.likeCount == 19_540_904)
        #expect(vote.dislikeCount == 522_869)
        #expect(vote.totalVotes == 20_063_773)
        #expect(abs(vote.likeFraction - 0.9739) < 0.001)
        #expect(abs(vote.likeFraction + vote.dislikeFraction - 1.0) < 0.000_001)
    }

    @Test("Deleted / empty payloads do not produce a ratio")
    func deletedVoteHasZeroTotal() throws {
        let json = """
            { "deleted": true }
            """.data(using: .utf8)!
        let vote = try JSONDecoder().decode(ReturnYouTubeDislikeVote.self, from: json)
        #expect(vote.deleted == true)
        #expect(vote.totalVotes == 0)
        #expect(vote.likeFraction == 0)
    }

    @Test("New settings default on so RYD, keep-screen-on and description work out of the box")
    func newSettingsDefaults() {
        let settings = AppSettings()
        #expect(settings.returnYouTubeDislikeEnabled)
        #expect(settings.keepScreenOnEnabled)
        #expect(settings.watchPageShowDescription)
    }
}
