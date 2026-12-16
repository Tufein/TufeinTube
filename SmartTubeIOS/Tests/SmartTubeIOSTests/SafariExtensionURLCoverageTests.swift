import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - SafariExtensionURLCoverageTests
//
// Verifies parity between the URL patterns declared in
// SafariExtension/manifest.json (content_scripts.matches) and
// YouTubeLinkHandler.videoID(from:).
//
// Every URL pattern that content.js intercepts must yield a non-nil video ID
// from YouTubeLinkHandler so that the smarttube://video/<id> deep link the
// extension produces can always be round-tripped back to a video ID on the
// app side.
//
// If a new URL pattern is added to manifest.json, add a corresponding test here.

@Suite("Safari Extension URL coverage — parity with YouTubeLinkHandler")
struct SafariExtensionURLCoverageTests {

    private static let testID = "dQw4w9WgXcQ"

    // MARK: - manifest.json pattern: *://www.youtube.com/watch*

    @Test("www.youtube.com/watch?v= is handled by YouTubeLinkHandler")
    func wwwWatchURL() {
        let url = URL(string: "https://www.youtube.com/watch?v=\(Self.testID)")!
        #expect(YouTubeLinkHandler.videoID(from: url) == Self.testID)
    }

    // MARK: - manifest.json pattern: *://m.youtube.com/watch*

    @Test("m.youtube.com/watch?v= is handled by YouTubeLinkHandler")
    func mobileWatchURL() {
        let url = URL(string: "https://m.youtube.com/watch?v=\(Self.testID)")!
        #expect(YouTubeLinkHandler.videoID(from: url) == Self.testID)
    }

    // MARK: - manifest.json pattern: *://www.youtube.com/shorts/*

    @Test("youtube.com/shorts/<id> is handled by YouTubeLinkHandler")
    func shortsURL() {
        let url = URL(string: "https://www.youtube.com/shorts/\(Self.testID)")!
        #expect(YouTubeLinkHandler.videoID(from: url) == Self.testID)
    }

    // MARK: - manifest.json pattern: *://music.youtube.com/watch*

    @Test("music.youtube.com/watch?v= is handled by YouTubeLinkHandler")
    func musicWatchURL() {
        let url = URL(string: "https://music.youtube.com/watch?v=\(Self.testID)")!
        #expect(YouTubeLinkHandler.videoID(from: url) == Self.testID)
    }

    // MARK: - manifest.json pattern: *://youtu.be/*

    @Test("youtu.be/<id> is handled by YouTubeLinkHandler")
    func youtuBeURL() {
        let url = URL(string: "https://youtu.be/\(Self.testID)")!
        #expect(YouTubeLinkHandler.videoID(from: url) == Self.testID)
    }

    // MARK: - manifest.json pattern: *://www.youtube.com/shorts/* and m.youtube.com/shorts/*

    @Test("m.youtube.com/shorts/<id> is handled by YouTubeLinkHandler")
    func mobileShortsURL() throws {
        let url = try #require(URL(string: "https://m.youtube.com/shorts/\(Self.testID)"))
        #expect(YouTubeLinkHandler.videoID(from: url) == Self.testID)
    }

    // MARK: - manifest.json pattern: *://www.youtube.com/live/* and m.youtube.com/live/*

    @Test("www.youtube.com/live/<id> is handled by YouTubeLinkHandler")
    func liveURL() throws {
        let url = try #require(URL(string: "https://www.youtube.com/live/\(Self.testID)"))
        #expect(YouTubeLinkHandler.videoID(from: url) == Self.testID)
    }

    @Test("m.youtube.com/live/<id> is handled by YouTubeLinkHandler")
    func mobileLiveURL() throws {
        let url = try #require(URL(string: "https://m.youtube.com/live/\(Self.testID)"))
        #expect(YouTubeLinkHandler.videoID(from: url) == Self.testID)
    }

    // MARK: - manifest.json pattern: *://www.youtube.com/embed/* and nocookie embed

    @Test("www.youtube.com/embed/<id> is handled by YouTubeLinkHandler")
    func embedURL() throws {
        let url = try #require(URL(string: "https://www.youtube.com/embed/\(Self.testID)"))
        #expect(YouTubeLinkHandler.videoID(from: url) == Self.testID)
    }

    @Test("www.youtube-nocookie.com/embed/<id> is handled by YouTubeLinkHandler")
    func nocookieEmbedURL() throws {
        let url = try #require(URL(string: "https://www.youtube-nocookie.com/embed/\(Self.testID)"))
        #expect(YouTubeLinkHandler.videoID(from: url) == Self.testID)
    }

    @Test("youtube-nocookie.com/embed/<id> (bare host) is handled by YouTubeLinkHandler")
    func bareNocookieEmbedURL() throws {
        let url = try #require(URL(string: "https://youtube-nocookie.com/embed/\(Self.testID)?start=30"))
        #expect(YouTubeLinkHandler.videoID(from: url) == Self.testID)
    }

    @Test("Live and embed URLs with extra query/path segments still extract the ID")
    func liveAndEmbedWithExtras() throws {
        let live = try #require(URL(string: "https://www.youtube.com/live/\(Self.testID)?si=abc"))
        let embed = try #require(URL(string: "https://www.youtube.com/embed/\(Self.testID)?autoplay=1"))
        #expect(YouTubeLinkHandler.videoID(from: live) == Self.testID)
        #expect(YouTubeLinkHandler.videoID(from: embed) == Self.testID)
    }

    // MARK: - Negative: non-intercepted YouTube pages must not produce false positives

    @Test("youtube.com channel page is NOT intercepted (not a match pattern)")
    func channelPageReturnsNil() {
        // content.js only matches /watch and /shorts/ — channel pages are excluded
        let url = URL(string: "https://www.youtube.com/channel/UCxxxxxxxxxxxxxx")!
        #expect(YouTubeLinkHandler.videoID(from: url) == nil)
    }

    @Test("youtube.com home page is NOT intercepted (not a match pattern)")
    func homePageReturnsNil() {
        let url = URL(string: "https://www.youtube.com/")!
        #expect(YouTubeLinkHandler.videoID(from: url) == nil)
    }
}
