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
        #expect(HomeWidgetRenderData.empty.openHomeURL == route.url)
    }

    @Test("watch-later and queue action routes round-trip from intent payloads")
    func actionRouteRoundTrip() throws {
        for videoID in ["dQw4w9WgXcQ", "abc123"] {
            let watchLater = SmartTubeRoute.addToWatchLater(id: videoID)
            #expect(SmartTubeRoute(url: watchLater.url) == .addToWatchLater(id: videoID))
            let queue = SmartTubeRoute.addToQueue(id: videoID)
            #expect(SmartTubeRoute(url: queue.url) == .addToQueue(id: videoID))
        }
        let feedURL = try #require(
            URL(string: "https://www.youtube.com/feeds/videos.xml?channel_id=UCuAXFkgsw1L7xaCfnd5JJOw"))
        let rss = SmartTubeRoute.addRSSFeed(url: feedURL)
        #expect(SmartTubeRoute(url: rss.url) == .addRSSFeed(url: feedURL))
    }

    @Test("Spotlight identifiers map to SmartTube routes")
    func spotlightIdentifierRoutes() {
        #expect(SpotlightRouteIdentifier.route(for: "video:dQw4w9WgXcQ") == .video(id: "dQw4w9WgXcQ"))
        #expect(SpotlightRouteIdentifier.route(for: "watchlater:dQw4w9WgXcQ") == .video(id: "dQw4w9WgXcQ"))
        #expect(SpotlightRouteIdentifier.route(for: "queue:dQw4w9WgXcQ") == .video(id: "dQw4w9WgXcQ"))
        #expect(
            SpotlightRouteIdentifier.route(for: "channel:UCuAXFkgsw1L7xaCfnd5JJOw")
                == .channel(id: "UCuAXFkgsw1L7xaCfnd5JJOw"))
        for invalid in ["", "video:", "video:abc def", "unknown:abc", "video", ":abc", "video:abc\n"] {
            #expect(SpotlightRouteIdentifier.route(for: invalid) == nil)
        }
    }

    @Test("Continue Watching Spotlight identifiers play that specific video")
    func continueWatchingSpotlightIdentifier() {
        // `continue:ID` must play the tapped video (resuming from its saved position),
        // not the parameter-less `.continueWatching` route, which would always resume
        // only the most recently watched video.
        let identifier = SpotlightRouteIdentifier.continueWatchingIdentifier(forVideoID: "dQw4w9WgXcQ")
        #expect(identifier == "continue:dQw4w9WgXcQ")
        #expect(SpotlightRouteIdentifier.route(for: identifier) == .video(id: "dQw4w9WgXcQ"))
        #expect(SpotlightRouteIdentifier.route(for: identifier) != .continueWatching)
        for invalid in ["continue:", "continue:abc def", "continue:abc\ndef", "continue"] {
            #expect(SpotlightRouteIdentifier.route(for: invalid) == nil)
        }
    }

    @Test("Safari-extracted video IDs round-trip through Watch Later and queue action routes")
    func safariActionRouteRoundTrip() throws {
        // Mirrors the URL forms content.js/background.js extract IDs from (see
        // SafariExtensionURLCoverageTests): every extracted ID, percent-encoded into
        // the smarttube://watchlater/add?v= / queue/add?v= query, must parse back to
        // the matching action route on the app side.
        for pageURL in [
            "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
            "https://m.youtube.com/watch?v=dQw4w9WgXcQ&t=42",
            "https://www.youtube.com/shorts/dQw4w9WgXcQ",
            "https://www.youtube.com/live/dQw4w9WgXcQ?si=abc",
            "https://www.youtube.com/embed/dQw4w9WgXcQ",
            "https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ",
            "https://music.youtube.com/watch?v=dQw4w9WgXcQ",
            "https://youtu.be/dQw4w9WgXcQ",
        ] {
            let page = try #require(URL(string: pageURL))
            let videoID = try #require(YouTubeLinkHandler.videoID(from: page))
            #expect(videoID == "dQw4w9WgXcQ")

            let watchLaterURL = try #require(URL(string: "smarttube://watchlater/add?v=\(videoID)"))
            #expect(SmartTubeRoute(url: watchLaterURL) == .addToWatchLater(id: videoID))
            #expect(SmartTubeRoute.addToWatchLater(id: videoID).url == watchLaterURL)

            let queueURL = try #require(URL(string: "smarttube://queue/add?v=\(videoID)"))
            #expect(SmartTubeRoute(url: queueURL) == .addToQueue(id: videoID))
            #expect(SmartTubeRoute.addToQueue(id: videoID).url == queueURL)
        }
    }

    @Test("every BrowseSection type round-trips through section routes")
    func sectionRoutesRoundTrip() {
        for type in BrowseSection.SectionType.allCases {
            let route = SmartTubeRoute.section(type)
            #expect(SmartTubeRoute(url: route.url) == route)
        }
    }
}
