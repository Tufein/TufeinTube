import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - SmartTubeURLSchemeTests (#84)

@Suite("SmartTubeURLScheme.videoID(from:)")
struct SmartTubeURLSchemeTests {

    @Test("smarttube://video/VIDEO_ID extracts the video ID")
    func videoPathForm() throws {
        let url = try #require(URL(string: "smarttube://video/dQw4w9WgXcQ"))
        #expect(SmartTubeURLScheme.videoID(from: url) == "dQw4w9WgXcQ")
    }

    @Test("smarttube://watch?v=VIDEO_ID extracts the video ID")
    func watchQueryForm() throws {
        let url = try #require(URL(string: "smarttube://watch?v=dQw4w9WgXcQ"))
        #expect(SmartTubeURLScheme.videoID(from: url) == "dQw4w9WgXcQ")
    }

    @Test("smarttube://watch?v=VIDEO_ID with extra query params still extracts the video ID")
    func watchQueryFormWithExtraParams() throws {
        let url = try #require(URL(string: "smarttube://watch?list=PL123&v=dQw4w9WgXcQ&t=30"))
        #expect(SmartTubeURLScheme.videoID(from: url) == "dQw4w9WgXcQ")
    }

    @Test("a non-smarttube scheme returns nil")
    func wrongSchemeReturnsNil() throws {
        let url = try #require(URL(string: "https://video/dQw4w9WgXcQ"))
        #expect(SmartTubeURLScheme.videoID(from: url) == nil)
    }

    @Test("an unrecognized host returns nil")
    func unrecognizedHostReturnsNil() throws {
        let url = try #require(URL(string: "smarttube://channel/UC123"))
        #expect(SmartTubeURLScheme.videoID(from: url) == nil)
    }

    @Test("smarttube://watch with no v= query param returns nil")
    func watchWithoutVideoIDReturnsNil() throws {
        let url = try #require(URL(string: "smarttube://watch?list=PL123"))
        #expect(SmartTubeURLScheme.videoID(from: url) == nil)
    }

    @Test("smarttube://video/ with an empty path returns nil")
    func emptyVideoPathReturnsNil() throws {
        let url = try #require(URL(string: "smarttube://video/"))
        #expect(SmartTubeURLScheme.videoID(from: url) == nil)
    }
}

// MARK: - SmartTubeRouteTests (App Intents, Spotlight)

@Suite("SmartTubeRoute")
struct SmartTubeRouteTests {

    @Test(
        "every route survives a round trip through its URL",
        arguments: [
            SmartTubeRoute.video(id: "dQw4w9WgXcQ"),
            .search(query: "lofi hip hop & chill"),
            .section(.watchLater),
            .section(.subscriptions),
            .playWatchLater,
            .continueWatching,
            .channel(id: "UC_x5XG1OV2P6uZZ5FSM9Ttw"),
            .addToWatchLater(id: "dQw4w9WgXcQ"),
            .addToQueue(id: "dQw4w9WgXcQ"),
        ])
    func roundTrip(_ route: SmartTubeRoute) {
        #expect(SmartTubeRoute(url: route.url) == route)
    }

    @Test("action routes carry their payload in the URL query")
    func actionRouteURLs() throws {
        let watchLater = SmartTubeRoute.addToWatchLater(id: "dQw4w9WgXcQ")
        #expect(watchLater.url.absoluteString == "smarttube://watchlater/add?v=dQw4w9WgXcQ")
        #expect(SmartTubeRoute(url: watchLater.url) == watchLater)
        #expect(SmartTubeURLScheme.videoID(from: watchLater.url) == nil)

        let queue = SmartTubeRoute.addToQueue(id: "dQw4w9WgXcQ")
        #expect(queue.url.absoluteString == "smarttube://queue/add?v=dQw4w9WgXcQ")
        #expect(SmartTubeRoute(url: queue.url) == queue)
        #expect(SmartTubeURLScheme.videoID(from: queue.url) == nil)

        let feed = try #require(URL(string: "https://www.youtube.com/feeds/videos.xml?channel_id=UC123"))
        let rss = SmartTubeRoute.addRSSFeed(url: feed)
        #expect(SmartTubeRoute(url: rss.url) == rss)
        let components = try #require(URLComponents(url: rss.url, resolvingAgainstBaseURL: false))
        #expect(components.host == "rss")
        #expect(components.queryItems?.first(where: { $0.name == "url" })?.value == feed.absoluteString)
    }

    @Test("percent-encoded RSS feed query payloads parse safely")
    func percentEncodedRSSRoute() throws {
        let url = try #require(
            URL(
                string:
                    "smarttube://rss/add?url=https%3A%2F%2Fwww.youtube.com%2Ffeeds%2Fvideos.xml%3Fchannel_id%3DUC123"
            ))
        let expected = try #require(URL(string: "https://www.youtube.com/feeds/videos.xml?channel_id=UC123"))
        #expect(SmartTubeRoute(url: url) == .addRSSFeed(url: expected))

        let genericFeed = try #require(URL(string: "https://example.com/feed.xml?channel=abc&lang=nl"))
        let genericRoute = SmartTubeRoute.addRSSFeed(url: genericFeed)
        #expect(SmartTubeRoute(url: genericRoute.url) == genericRoute)
    }

    @Test("existing video links still parse as video routes")
    func legacyVideoLinks() throws {
        #expect(SmartTubeRoute(url: try #require(URL(string: "smarttube://watch?v=abc123"))) == .video(id: "abc123"))
        #expect(SmartTubeRoute(url: try #require(URL(string: "smarttube://video/abc123"))) == .video(id: "abc123"))
    }

    @Test("existing search, section, play and channel routes remain compatible")
    func legacyRoutesRemainCompatible() throws {
        #expect(
            SmartTubeRoute(url: try #require(URL(string: "smarttube://search?q=lofi%20hip%20hop")))
                == .search(query: "lofi hip hop"))
        #expect(
            SmartTubeRoute(url: try #require(URL(string: "smarttube://section/subscriptions")))
                == .section(.subscriptions))
        #expect(
            SmartTubeRoute(url: try #require(URL(string: "smarttube://play/watchlater"))) == .playWatchLater)
        #expect(
            SmartTubeRoute(url: try #require(URL(string: "smarttube://play/continue"))) == .continueWatching)
        #expect(
            SmartTubeRoute(url: try #require(URL(string: "smarttube://channel/UC123"))) == .channel(id: "UC123"))
    }

    @Test(
        "malformed or unknown links are rejected",
        arguments: [
            "smarttube://search", "smarttube://search?q=%20%20", "smarttube://section/nope",
            "smarttube://play/somethingelse", "smarttube://channel", "smarttube://unknown/x",
            "https://www.youtube.com/watch?v=abc123",
            "smarttube://watchlater/add", "smarttube://watchlater/add?v=",
            "smarttube://watchlater/add?v=%20%20", "smarttube://watchlater/add?v=abc%0Adef",
            "smarttube://watchlater/remove?v=abc123", "smarttube://queue/add",
            "smarttube://queue/add?v=bad%20id", "smarttube://rss/add", "smarttube://rss/add?url=",
            "smarttube://rss/add?url=javascript%3Aalert(1)",
            "smarttube://rss/add?url=javascript%3A%2F%2Fwww.youtube.com%2Ffeeds%2Fvideos.xml",
            "smarttube://rss/add?url=file%3A%2F%2F%2Fetc%2Fpasswd",
            "smarttube://rss/add?url=ftp%3A%2F%2Fwww.youtube.com%2Ffeeds%2Fvideos.xml",
            "smarttube://rss/add?url=not-a-url",
            "smarttube://rss/add?url=https%3A%2F%2F",
            "smarttube://rss/remove?url=https%3A%2F%2Fwww.youtube.com%2Ffeeds%2Fvideos.xml%3Fchannel_id%3DUC123",
        ])
    func rejectsBadLinks(_ string: String) throws {
        #expect(SmartTubeRoute(url: try #require(URL(string: string))) == nil)
    }
}
