import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - ECO-03 pure intent logic tests
//
// Covers the URL normalization used by OpenChannelIntent / AddToWatchLaterIntent /
// AddToQueueIntent and the shared App Group contract without AppIntents/UIKit.

@Suite("ECO-03 App Intents URL and deep-link logic")
struct ECOIntentsLogicTests {

    @Test("channel URL, @handle and UC id normalize to a channel identifier")
    func channelInputs() {
        #expect(YouTubeChannelLinkHandler.channelID(from: "@RickAstleyYT") == "@RickAstleyYT")
        #expect(YouTubeChannelLinkHandler.channelID(from: "UCuAXFkgsw1L7xaCfnd5JJOw") == "UCuAXFkgsw1L7xaCfnd5JJOw")
        #expect(
            YouTubeChannelLinkHandler.channelID(from: "https://www.youtube.com/@RickAstleyYT")
                == "@RickAstleyYT")
        #expect(
            YouTubeChannelLinkHandler.channelID(from: "https://www.youtube.com/@RickAstleyYT/videos")
                == "@RickAstleyYT")
        #expect(
            YouTubeChannelLinkHandler.channelID(from: "https://www.youtube.com/channel/UCuAXFkgsw1L7xaCfnd5JJOw")
                == "UCuAXFkgsw1L7xaCfnd5JJOw")
        #expect(YouTubeChannelLinkHandler.channelID(from: "https://youtube.com/c/RickAstley") == "@RickAstley")
    }

    @Test("channel parser rejects video, home and non-YouTube URLs")
    func rejectsNonChannelInputs() {
        #expect(YouTubeChannelLinkHandler.channelID(from: "https://www.youtube.com/watch?v=dQw4w9WgXcQ") == nil)
        #expect(YouTubeChannelLinkHandler.channelID(from: "https://www.youtube.com/") == nil)
        #expect(YouTubeChannelLinkHandler.channelID(from: "https://example.com/@handle") == nil)
        #expect(YouTubeChannelLinkHandler.channelID(from: "") == nil)
        #expect(YouTubeChannelLinkHandler.channelID(from: "@") == nil)
    }

    @Test("OpenChannelIntent route round-trips through SmartTubeRoute")
    func channelRouteRoundTrip() throws {
        let channelID = try #require(YouTubeChannelLinkHandler.channelID(from: "https://www.youtube.com/@RickAstleyYT"))
        let route = SmartTubeRoute.channel(id: channelID)
        #expect(SmartTubeRoute(url: route.url) == route)
    }

    @Test("new YouTube URL forms are accepted for Watch Later / Queue intents")
    func newURLFormsAccepted() throws {
        for string in [
            "https://www.youtube.com/live/dQw4w9WgXcQ",
            "https://www.youtube.com/embed/dQw4w9WgXcQ",
            "https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ",
            "https://m.youtube.com/live/dQw4w9WgXcQ",
        ] {
            let url = try #require(URL(string: string))
            #expect(YouTubeLinkHandler.videoID(from: url) == "dQw4w9WgXcQ")
        }
    }

    @Test("watch-later and queue intents share the App Group identifiers AppEntry reads")
    func appGroupContract() {
        #expect(SharedAppGroup.identifier == HomeWidgetStore.appGroup)
        #expect(SharedAppGroup.identifier == "group.com.void.smarttube")
        #expect(SharedAppGroup.PendingKey.videoID == "pendingVideoID")
        #expect(SharedAppGroup.PendingKey.watchLaterVideoID == "pendingWatchLaterVideoID")
        #expect(SharedAppGroup.PendingKey.queueVideoID == "pendingQueueVideoID")
        #expect(SharedAppGroup.PendingKey.rssFeedURL == "pendingRSSFeedURL")
    }

    @Test("empty-state widget route opens the Home section")
    func widgetEmptyStateRoute() throws {
        let route = SmartTubeRoute.section(.home)
        #expect(SmartTubeRoute(url: route.url) == route)
        #expect(route.url.absoluteString == "smarttube://section/home")
    }
}
