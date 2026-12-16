import Foundation
import Testing

@testable import SmartTubeIOSCore

@Suite("Now Playing metadata helpers")
struct NowPlayingMetadataTests {

    @Test("skip intervals use the user's seek settings")
    func skipIntervalsUseSettings() {
        var settings = AppSettings()
        settings.seekBackSeconds = 5
        settings.seekForwardSeconds = 60
        let intervals = NowPlayingSkipIntervals(settings: settings)
        #expect(intervals.backward == 5)
        #expect(intervals.forward == 60)
    }

    @Test("default skip intervals fall back to 10s back / 30s forward")
    func defaultSkipIntervals() {
        let intervals = NowPlayingSkipIntervals(settings: AppSettings())
        #expect(intervals.backward == 10)
        #expect(intervals.forward == 30)
    }

    @Test("invalid skip intervals are sanitized and clamped")
    func invalidSkipIntervalsAreSanitized() {
        #expect(NowPlayingSkipIntervals(backward: 0, forward: -5).backward == 10)
        #expect(NowPlayingSkipIntervals(backward: 0, forward: -5).forward == 30)
        #expect(NowPlayingSkipIntervals(backward: 9999, forward: 1).backward == 600)
        #expect(NowPlayingSkipIntervals(backward: 1, forward: 9999).forward == 600)
    }

    @Test("metadata keeps title, artist, elapsed, rate and live flag")
    func metadataFields() {
        let assetURL = NowPlayingMetadata.watchURL(forVideoID: "dQw4w9WgXcQ")
        let metadata = NowPlayingMetadata(
            title: "Title",
            artist: "Channel",
            duration: 120,
            elapsed: 12.5,
            playbackRate: 1.5,
            defaultPlaybackRate: 1.0,
            isLive: true,
            assetURL: assetURL,
            externalContentIdentifier: "dQw4w9WgXcQ")
        #expect(metadata.title == "Title")
        #expect(metadata.artist == "Channel")
        #expect(metadata.duration == 120)
        #expect(metadata.elapsed == 12.5)
        #expect(metadata.playbackRate == 1.5)
        #expect(metadata.defaultPlaybackRate == 1.0)
        #expect(metadata.isLive)
        #expect(metadata.assetURL?.absoluteString == "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        #expect(metadata.externalContentIdentifier == "dQw4w9WgXcQ")
    }

    @Test("missing/zero duration is omitted and negative elapsed/rate are sanitized")
    func metadataSanitization() {
        let noDuration = NowPlayingMetadata(
            title: "Live", artist: "Channel", duration: 0, elapsed: -3,
            playbackRate: -1, defaultPlaybackRate: 0, isLive: true)
        #expect(noDuration.duration == nil)
        #expect(noDuration.elapsed == 0)
        #expect(noDuration.playbackRate == 0)
        #expect(noDuration.defaultPlaybackRate == 1.0)

        let nilDuration = NowPlayingMetadata(
            title: "Live", artist: "Channel", duration: nil, elapsed: 0, playbackRate: 0, isLive: true)
        #expect(nilDuration.duration == nil)
    }
}
