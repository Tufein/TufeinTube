import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - Helpers

private struct ContractFixtureError: Error {}

/// Parses a raw JSON string the way the network layer hands it to the parsers
/// (numbers bridge to NSNumber, strings stay String). Contract tests go through
/// JSONSerialization instead of Swift dictionary literals so the wire types the
/// defensive parsers handle (NSNumber vs String timeouts/timestamps) are locked.
private func contractJSON(_ text: String) throws -> [String: Any] {
    let raw = try JSONSerialization.jsonObject(with: Data(text.utf8))
    guard let dict = raw as? [String: Any] else { throw ContractFixtureError() }
    return dict
}

// MARK: - Live chat poll interval contract (`InnerTubeAPI+LiveChat.swift`)

@Suite("Parser contract — live chat poll interval")
struct LiveChatPollContractTests {

    private func liveChatPage(_ liveFieldsJSON: String) throws -> [String: Any] {
        try contractJSON(
            """
            {"continuationContents": {"liveChatContinuation": {"actions": []\(liveFieldsJSON)}}}
            """)
    }

    @Test("timedContinuationData timeoutMs as a wire number is parsed and kept in range")
    func timedNumericTimeout() async throws {
        let api = InnerTubeAPI()
        let json = try liveChatPage(
            """
            , "continuations": [{"timedContinuationData": {"continuation": "N1", "timeoutMs": 7000}}]
            """)
        let page = try await api.parseLiveChatPageForTesting(json)
        #expect(page.continuation == "N1")
        #expect(page.pollIntervalMs == 7_000)
    }

    @Test("nextContinuationData timeoutMs as a numeric string is parsed")
    func nextStringTimeout() async throws {
        let api = InnerTubeAPI()
        let json = try liveChatPage(
            """
            , "continuations": [{"nextContinuationData": {"continuation": "N1", "timeoutMs": "3000"}}]
            """)
        let page = try await api.parseLiveChatPageForTesting(json)
        #expect(page.pollIntervalMs == 3_000)
    }

    @Test("the `timeout` fallback key is read when `timeoutMs` is absent")
    func timeoutFallbackKey() async throws {
        let api = InnerTubeAPI()
        let numeric = try liveChatPage(
            """
            , "continuations": [{"timedContinuationData": {"continuation": "N1", "timeout": 5000}}]
            """)
        #expect(try await api.parseLiveChatPageForTesting(numeric).pollIntervalMs == 5_000)

        let string = try liveChatPage(
            """
            , "continuations": [{"timedContinuationData": {"continuation": "N1", "timeout": "6000"}}]
            """)
        #expect(try await api.parseLiveChatPageForTesting(string).pollIntervalMs == 6_000)
    }

    @Test("a continuation dict placed directly on liveChatContinuation provides token and poll wait")
    func directContinuationDict() async throws {
        let api = InnerTubeAPI()
        let json = try liveChatPage(
            """
            , "timedContinuationData": {"continuation": "DIRECT1", "timeoutMs": 4000}
            """)
        let page = try await api.parseLiveChatPageForTesting(json)
        #expect(page.continuation == "DIRECT1")
        #expect(page.pollIntervalMs == 4_000)
    }

    @Test("zero, negative and non-numeric timeouts yield nil instead of a clamped guess")
    func unusableTimeoutsAreNil() async throws {
        let api = InnerTubeAPI()
        for fragment in ["0", "-500", "\"soon\""] {
            let json = try liveChatPage(
                """
                , "continuations": [{"timedContinuationData": {"continuation": "N1", "timeoutMs": \(fragment)}}]
                """)
            #expect(try await api.parseLiveChatPageForTesting(json).pollIntervalMs == nil)
        }
    }

    @Test("a garbage timed timeout falls through to a usable nextContinuationData timeout")
    func garbageTimedFallsThroughToNext() async throws {
        let api = InnerTubeAPI()
        let json = try liveChatPage(
            """
            , "continuations": [
                {"timedContinuationData": {"continuation": "N1", "timeoutMs": "soon"}},
                {"nextContinuationData": {"continuation": "N1", "timeoutMs": 3000}}
              ]
            """)
        #expect(try await api.parseLiveChatPageForTesting(json).pollIntervalMs == 3_000)
    }

    @Test("fractional timeouts are rounded and padded numeric strings are trimmed")
    func fractionalAndPaddedTimeouts() async throws {
        let api = InnerTubeAPI()
        let fractional = try liveChatPage(
            """
            , "continuations": [{"timedContinuationData": {"continuation": "N1", "timeoutMs": 2500.6}}]
            """)
        #expect(try await api.parseLiveChatPageForTesting(fractional).pollIntervalMs == 2_501)

        let padded = try liveChatPage(
            """
            , "continuations": [{"timedContinuationData": {"continuation": "N1", "timeoutMs": " 8000 "}}]
            """)
        #expect(try await api.parseLiveChatPageForTesting(padded).pollIntervalMs == 8_000)
    }

    @Test("out-of-range wire timeouts are clamped to the 1s…30s poll bounds")
    func wireTimeoutsClamped() async throws {
        let api = InnerTubeAPI()
        let low = try liveChatPage(
            """
            , "continuations": [{"timedContinuationData": {"continuation": "N1", "timeoutMs": 10}}]
            """)
        #expect(try await api.parseLiveChatPageForTesting(low).pollIntervalMs == 1_000)

        let high = try liveChatPage(
            """
            , "continuations": [{"timedContinuationData": {"continuation": "N1", "timeoutMs": 999999}}]
            """)
        #expect(try await api.parseLiveChatPageForTesting(high).pollIntervalMs == 30_000)
    }

    @Test("a page with no continuations at all parses with nil token and nil poll wait")
    func noContinuationsNilPoll() async throws {
        let api = InnerTubeAPI()
        let page = try await api.parseLiveChatPageForTesting(try liveChatPage(""))
        #expect(page.continuation == nil)
        #expect(page.pollIntervalMs == nil)
        #expect(page.messages.isEmpty)
    }
}

// MARK: - Playlist header contract (`InnerTubeAPI+Playlists.swift`)

@Suite("Parser contract — playlist header")
struct PlaylistHeaderContractTests {

    @Test("legacy playlistHeaderRenderer fills every PlaylistDetails field")
    func legacyHeaderFull() async throws {
        let api = InnerTubeAPI()
        let json = try contractJSON(
            """
            {"header": {"playlistHeaderRenderer": {
                "title": {"runs": [{"text": "My Mix"}]},
                "descriptionText": {"runs": [{"text": "A great mix"}]},
                "numVideosText": {"runs": [{"text": "12 videos"}]},
                "viewCountText": {"runs": [{"text": "1,234 views"}]},
                "ownerText": {"runs": [{"text": "Alice"}]},
                "thumbnail": {"thumbnails": [
                    {"url": "https://i.ytimg.com/small.jpg"},
                    {"url": "//i.ytimg.com/large.jpg"}
                ]}
            }}}
            """)
        let details = try #require(await api.parsePlaylistDetailsForTesting(json))
        #expect(details.title == "My Mix")
        #expect(details.description == "A great mix")
        #expect(details.videoCount == 12)
        #expect(details.viewCountText == "1,234 views")
        #expect(details.ownerName == "Alice")
        // Last thumbnail wins; protocol-relative URLs gain an https: scheme.
        #expect(details.thumbnailURL?.absoluteString == "https://i.ytimg.com/large.jpg")
    }

    @Test("legacy videoCount as a bare wire number is used when no count text exists")
    func legacyDirectVideoCount() async throws {
        let api = InnerTubeAPI()
        let json = try contractJSON(
            """
            {"header": {"playlistHeaderRenderer": {
                "title": {"simpleText": "Direct"},
                "videoCount": 27
            }}}
            """)
        let details = try #require(await api.parsePlaylistDetailsForTesting(json))
        #expect(details.title == "Direct")
        #expect(details.videoCount == 27)
    }

    @Test("legacy stats array supplies the video count when no count field exists")
    func legacyStatsFallback() async throws {
        let api = InnerTubeAPI()
        let json = try contractJSON(
            """
            {"header": {"playlistHeaderRenderer": {
                "title": {"simpleText": "Stats Mix"},
                "stats": [{"runs": [{"text": "99 videos"}]}, {"runs": [{"text": "1,000 views"}]}]
            }}}
            """)
        let details = try #require(await api.parsePlaylistDetailsForTesting(json))
        #expect(details.videoCount == 99)
    }

    @Test("2026 pageHeaderRenderer + pageHeaderViewModel fills every field")
    func pageHeader2026Full() async throws {
        let api = InnerTubeAPI()
        let json = try contractJSON(
            """
            {"header": {"pageHeaderRenderer": {"content": {"pageHeaderViewModel": {
                "title": {"content": "2026 Mix"},
                "description": {"descriptionPreviewViewModel": {
                    "description": {"content": "Fresh description"}
                }},
                "metadata": {"contentMetadataViewModel": {"metadataRows": [
                    {"metadataParts": [
                        {"text": {"content": "42 videos"}},
                        {"text": {"content": "1,234 views"}},
                        {"text": {"content": "Playlist by Alice"}}
                    ]}
                ]}},
                "heroImage": {"sources": [
                    {"url": "https://i.ytimg.com/small.jpg"},
                    {"url": "https://i.ytimg.com/big.jpg"}
                ]}
            }}}}}
            """)
        let details = try #require(await api.parsePlaylistDetailsForTesting(json))
        #expect(details.title == "2026 Mix")
        #expect(details.description == "Fresh description")
        #expect(details.videoCount == 42)
        #expect(details.viewCountText == "1,234 views")
        #expect(details.ownerName == "Playlist by Alice")
        // Last sources entry wins.
        #expect(details.thumbnailURL?.absoluteString == "https://i.ytimg.com/big.jpg")
    }

    @Test("playlistHeaderViewModel reuses the legacy field mapping")
    func playlistHeaderViewModelLegacy() async throws {
        let api = InnerTubeAPI()
        let json = try contractJSON(
            """
            {"header": {"playlistHeaderViewModel": {
                "title": {"runs": [{"text": "VM Mix"}]},
                "numVideosText": {"simpleText": "7 videos"}
            }}}
            """)
        let details = try #require(await api.parsePlaylistDetailsForTesting(json))
        #expect(details.title == "VM Mix")
        #expect(details.videoCount == 7)
    }

    @Test("playlistMetadataRenderer alone contributes title and description")
    func playlistMetadataRendererOnly() async throws {
        let api = InnerTubeAPI()
        let json = try contractJSON(
            """
            {"metadata": {"playlistMetadataRenderer": {
                "title": {"simpleText": "Meta Mix"},
                "description": {"simpleText": "Meta desc"}
            }}}
            """)
        let details = try #require(await api.parsePlaylistDetailsForTesting(json))
        #expect(details.title == "Meta Mix")
        #expect(details.description == "Meta desc")
        #expect(details.videoCount == nil)
        #expect(details.thumbnailURL == nil)
    }

    @Test("no recognisable header yields nil, including a header outside header/metadata")
    func missingHeaderIsNil() async throws {
        let api = InnerTubeAPI()
        #expect(await api.parsePlaylistDetailsForTesting(["foo": 1]) == nil)

        // The parser only descends into `header`/`metadata` keys, so the same
        // renderer buried under `contents` must stay invisible (contract lock).
        let buried = try contractJSON(
            """
            {"contents": {"playlistHeaderRenderer": {"title": {"simpleText": "Buried"}}}}
            """)
        #expect(await api.parsePlaylistDetailsForTesting(buried) == nil)
    }

    @Test("a whitespace-only title with no other fields yields nil overall")
    func whitespaceOnlyIsNil() async throws {
        let api = InnerTubeAPI()
        let json = try contractJSON(
            """
            {"header": {"playlistHeaderRenderer": {"title": {"simpleText": "   "}}}}
            """)
        #expect(await api.parsePlaylistDetailsForTesting(json) == nil)
    }
}

// MARK: - Channel header contract (`InnerTubeAPI+Channel.swift`)

@Suite("Parser contract — channel header banner and links")
struct ChannelHeaderContractTests {

    private func parseChannel(_ jsonText: String, channelId: String) async throws -> Channel {
        let api = InnerTubeAPI()
        let (channel, _) = try await api.parseChannelForTesting(
            try contractJSON(jsonText), channelId: channelId)
        return channel
    }

    @Test("c4TabbedHeaderRenderer banner picks the last thumbnail and fixes protocol-relative URLs")
    func c4BannerLastThumbnail() async throws {
        let channel = try await parseChannel(
            """
            {"header": {"c4TabbedHeaderRenderer": {
                "title": "Banner Channel",
                "banner": {"thumbnails": [
                    {"url": "https://example.com/small.jpg"},
                    {"url": "//example.com/large.jpg"}
                ]}
            }}}
            """,
            channelId: "UCbanner1")
        #expect(channel.bannerURL?.absoluteString == "https://example.com/large.jpg")
    }

    @Test("bannerImage is used when banner is absent")
    func bannerImageFallback() async throws {
        let channel = try await parseChannel(
            """
            {"header": {"c4TabbedHeaderRenderer": {
                "title": "Banner Image Channel",
                "bannerImage": {"thumbnails": [{"url": "https://example.com/bimg.jpg"}]}
            }}}
            """,
            channelId: "UCbanner2")
        #expect(channel.bannerURL?.absoluteString == "https://example.com/bimg.jpg")
    }

    @Test("2026 bannerViewModel with only imageDark still yields a banner")
    func pageHeaderImageDarkOnly() async throws {
        let channel = try await parseChannel(
            """
            {"header": {"pageHeaderRenderer": {"content": {"pageHeaderViewModel": {
                "title": "Dark Channel",
                "banner": {"bannerViewModel": {
                    "imageDark": {"sources": [{"url": "https://example.com/dark.jpg"}]}
                }}
            }}}}}
            """,
            channelId: "UCdark1")
        #expect(channel.bannerURL?.absoluteString == "https://example.com/dark.jpg")
    }

    @Test("legacy channelAboutFullMetadataRenderer links and About fields parse")
    func legacyAboutRenderer() async throws {
        let channel = try await parseChannel(
            """
            {"header": {"c4TabbedHeaderRenderer": {"title": "About Channel"}},
             "channelAboutFullMetadataRenderer": {
                "description": "About this channel",
                "joinedDateText": {"content": "Joined Mar 3, 2015"},
                "viewCountText": {"simpleText": "999 views"},
                "country": "Canada",
                "links": [
                    {"channelExternalLinkViewModel": {
                        "title": {"content": "Website"},
                        "link": {"command": {"urlEndpoint": {"url": "https://example.com"}}}
                    }},
                    {"channelExternalLinkViewModel": {
                        "title": {"content": "Blog"},
                        "url": "https://blog.example.com"
                    }}
                ]
             }}
            """,
            channelId: "UCabout1")
        #expect(channel.description == "About this channel")
        #expect(channel.joinedDateText == "Joined Mar 3, 2015")
        #expect(channel.channelViewCountText == "999 views")
        #expect(channel.country == "Canada")
        #expect(channel.links.map(\.title) == ["Website", "Blog"])
        #expect(channel.links.map(\.url.absoluteString) == ["https://example.com", "https://blog.example.com"])
    }

    @Test("duplicate link URLs are deduplicated and a missing title falls back to the host")
    func linkDedupeAndHostFallback() async throws {
        let channel = try await parseChannel(
            """
            {"header": {"c4TabbedHeaderRenderer": {"title": "Dedupe Channel"}},
             "aboutChannelViewModel": {"links": [
                {"channelExternalLinkViewModel": {
                    "title": {"content": "Website"},
                    "link": {"command": {"urlEndpoint": {"url": "https://example.com"}}}
                }},
                {"channelExternalLinkViewModel": {
                    "title": {"content": "Website again"},
                    "url": "https://example.com"
                }},
                {"channelExternalLinkViewModel": {
                    "link": {"command": {"urlEndpoint": {"url": "https://blog.example.com/post"}}}
                }}
             ]}}
            """,
            channelId: "UCdedupe1")
        #expect(channel.links.count == 2)
        #expect(channel.links.first?.title == "Website")
        #expect(channel.links.last?.title == "blog.example.com")
        #expect(channel.links.last?.url.absoluteString == "https://blog.example.com/post")
    }

    @Test("channelMetadataRenderer description wins over the About teaser")
    func metadataDescriptionPreferred() async throws {
        let channel = try await parseChannel(
            """
            {"header": {"c4TabbedHeaderRenderer": {"title": "Desc Channel"}},
             "metadata": {"channelMetadataRenderer": {
                "externalId": "UCdesc1",
                "title": "Desc Channel",
                "description": "Full description"
             }},
             "aboutChannelViewModel": {"description": "Short teaser"}}
            """,
            channelId: "UCdesc1")
        #expect(channel.description == "Full description")
    }
}

// MARK: - playlistVideoRenderer live/upcoming contract (`InnerTubeAPI+VideoRenderers.swift`)

@Suite("Parser contract — playlistVideoRenderer live/upcoming")
struct PlaylistVideoBadgeContractTests {

    private func contractPlaylistVideo(extraFieldsJSON: String) async throws -> Video {
        let text = """
            {"items": [{"playlistVideoRenderer": {
                "videoId": "CONTRACT_PL_1",
                "setVideoId": "CONTRACT_SET_1",
                "title": {"simpleText": "Contract Video"},
                "shortBylineText": {"runs": [{"text": "Contract Channel"}]},
                "thumbnail": {"thumbnails": [
                    {"url": "https://i.ytimg.com/vi/CONTRACT_PL_1/hqdefault.jpg", "width": 320, "height": 180}
                ]}\(extraFieldsJSON)
            }}]}
            """
        let api = InnerTubeAPI()
        let group = try await api.parseVideoGroupForTesting(try contractJSON(text), title: nil)
        return try #require(group.videos.first)
    }

    @Test("BADGE_STYLE_TYPE_LIVE_NOW alone (no LIVE label) marks the video live")
    func liveNowStyleOnly() async throws {
        let video = try await contractPlaylistVideo(
            extraFieldsJSON:
                """
                , "badges": [{"metadataBadgeRenderer": {"style": "BADGE_STYLE_TYPE_LIVE_NOW", "label": "Live now"}}]
                """)
        #expect(video.isLive)
        #expect(!video.isUpcoming)
        #expect(video.setVideoId == "CONTRACT_SET_1")
        #expect(video.badges == ["Live now"])
    }

    @Test("a bare LIVE label with an unrelated badge style still marks the video live")
    func liveLabelOnly() async throws {
        let video = try await contractPlaylistVideo(
            extraFieldsJSON:
                """
                , "badges": [{"metadataBadgeRenderer": {"style": "BADGE_STYLE_TYPE_SIMPLE", "label": "LIVE"}}]
                """)
        #expect(video.isLive)
    }

    @Test("badge label matching is case-insensitive for LIVE")
    func liveLabelLowercase() async throws {
        let video = try await contractPlaylistVideo(
            extraFieldsJSON:
                """
                , "badges": [{"metadataBadgeRenderer": {"label": "live"}}]
                """)
        #expect(video.isLive)
    }

    @Test("an ordinary badge neither marks live nor upcoming but is preserved")
    func ordinaryBadgePreserved() async throws {
        let video = try await contractPlaylistVideo(
            extraFieldsJSON:
                """
                , "badges": [{"metadataBadgeRenderer": {"style": "BADGE_STYLE_TYPE_SIMPLE", "label": "New"}}]
                """)
        #expect(!video.isLive)
        #expect(!video.isUpcoming)
        #expect(video.badges == ["New"])
    }

    @Test("upcomingEventData with a numeric wire startTime sets the scheduled date")
    func upcomingNumericStartTime() async throws {
        let video = try await contractPlaylistVideo(
            extraFieldsJSON:
                """
                , "upcomingEventData": {"startTime": 4102444800, "upcomingEventText": {"simpleText": "Starts soon"}}
                """)
        #expect(video.isUpcoming)
        #expect(!video.isLive)
        #expect(video.publishedAt == Date(timeIntervalSince1970: 4_102_444_800))
        #expect(video.publishedTimeText == "Starts soon")
    }

    @Test("an empty upcomingEventData object does not mark the video upcoming")
    func emptyUpcomingEventDataIgnored() async throws {
        let video = try await contractPlaylistVideo(
            extraFieldsJSON: """
                , "upcomingEventData": {}
                """)
        #expect(!video.isUpcoming)
        #expect(!video.isLive)
        #expect(video.publishedAt == nil)
    }

    @Test("live wins over upcoming when both signals are present")
    func liveWinsOverUpcoming() async throws {
        let video = try await contractPlaylistVideo(
            extraFieldsJSON:
                """
                , "badges": [{"metadataBadgeRenderer": {"style": "BADGE_STYLE_TYPE_LIVE_NOW", "label": "LIVE"}}]
                  , "upcomingEventData": {"startTime": 4102444800}
                """)
        #expect(video.isLive)
        #expect(!video.isUpcoming)
    }

    @Test("a SCHEDULED badge marks the playlist video upcoming")
    func scheduledBadgeUpcoming() async throws {
        let video = try await contractPlaylistVideo(
            extraFieldsJSON:
                """
                , "badges": [{"metadataBadgeRenderer": {"style": "BADGE_STYLE_TYPE_SCHEDULED", "label": "UPCOMING"}}]
                """)
        #expect(video.isUpcoming)
        #expect(!video.isLive)
    }
}
