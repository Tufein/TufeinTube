import Foundation
import Testing

@testable import SmartTubeIOSCore

#if canImport(MediaPlayer)
import MediaPlayer
#endif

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

    // MARK: - Info dictionary builder parity
    //
    // Expectations encode the dictionaries the AVPlayer and TOS extensions used to
    // assemble inline (same keys, same NSNumber wrapping, same conditional keys),
    // with literal MediaPlayer key strings so a drift in `NowPlayingInfoKey` fails here.

    private func expectInfoEqual(_ actual: [String: Any], _ expected: [String: Any]) {
        #expect(actual.count == expected.count)
        #expect(Set(actual.keys) == Set(expected.keys))
        for (key, expectedValue) in expected {
            if let number = expectedValue as? NSNumber {
                #expect(actual[key] as? NSNumber == number)
            } else if let string = expectedValue as? String {
                #expect(actual[key] as? String == string)
            } else if let url = expectedValue as? NSURL {
                #expect((actual[key] as? NSURL)?.absoluteString == url.absoluteString)
            } else {
                Issue.record("unsupported expected value type for key \(key)")
            }
        }
    }

    @Test("info dictionary for a playing VOD matches the previous inline assembly")
    func infoDictionaryVODPlayingParity() {
        guard let assetURL = NowPlayingMetadata.watchURL(forVideoID: "dQw4w9WgXcQ") else {
            Issue.record("watchURL unexpectedly nil for a non-empty video ID")
            return
        }
        let metadata = NowPlayingMetadata(
            title: "Title",
            artist: "Channel",
            duration: 120,
            elapsed: 12.5,
            playbackRate: 1.5,
            defaultPlaybackRate: 1.0,
            isLive: false,
            assetURL: assetURL,
            externalContentIdentifier: "dQw4w9WgXcQ")
        let expected: [String: Any] = [
            "title": "Title",
            "artist": "Channel",
            "MPNowPlayingInfoPropertyMediaType": NSNumber(value: 2),
            "MPNowPlayingInfoPropertyIsLiveStream": NSNumber(value: false),
            "MPNowPlayingInfoPropertyElapsedPlaybackTime": NSNumber(value: 12.5),
            "MPNowPlayingInfoPropertyPlaybackRate": NSNumber(value: 1.5),
            "MPNowPlayingInfoPropertyDefaultPlaybackRate": NSNumber(value: 1.0),
            "playbackDuration": NSNumber(value: 120.0),
            "MPNowPlayingInfoPropertyAssetURL": assetURL as NSURL,
            "MPNowPlayingInfoPropertyExternalContentIdentifier": "dQw4w9WgXcQ",
        ]
        expectInfoEqual(metadata.makeInfoDictionary(), expected)
        // The builder never adds artwork; that stays platform-side.
        #expect(metadata.makeInfoDictionary()["artwork"] == nil)
    }

    @Test("info dictionary for a live stream sets the live flag and omits duration")
    func infoDictionaryLiveParity() {
        guard let assetURL = NowPlayingMetadata.watchURL(forVideoID: "liveVideo1") else {
            Issue.record("watchURL unexpectedly nil for a non-empty video ID")
            return
        }
        let metadata = NowPlayingMetadata(
            title: "Live Now",
            artist: "Channel",
            duration: 0,
            elapsed: 42,
            playbackRate: 1.0,
            defaultPlaybackRate: 1.0,
            isLive: true,
            assetURL: assetURL,
            externalContentIdentifier: "liveVideo1")
        let info = metadata.makeInfoDictionary()
        #expect(info.count == 9)
        #expect(info["MPNowPlayingInfoPropertyIsLiveStream"] as? NSNumber == NSNumber(value: true))
        #expect(info["MPNowPlayingInfoPropertyElapsedPlaybackTime"] as? NSNumber == NSNumber(value: 42.0))
        #expect(info["MPNowPlayingInfoPropertyPlaybackRate"] as? NSNumber == NSNumber(value: 1.0))
        #expect(info["playbackDuration"] == nil)
        #expect(info["MPNowPlayingInfoPropertyAssetURL"] as? NSURL == assetURL as NSURL)
        #expect(info["MPNowPlayingInfoPropertyExternalContentIdentifier"] as? String == "liveVideo1")

        let nilDuration = NowPlayingMetadata(
            title: "Live Now", artist: "Channel", duration: nil, elapsed: 42,
            playbackRate: 1.0, isLive: true)
        #expect(nilDuration.makeInfoDictionary()["playbackDuration"] == nil)
    }

    @Test("info dictionary for a paused player carries a zero playback rate")
    func infoDictionaryPausedParity() {
        // Callers pass 0 while paused (AVPlayer: isPlaying ? rate : 0; TOS: playing ? speed : 0).
        let info = NowPlayingMetadata(
            title: "Title",
            artist: "Channel",
            duration: 120,
            elapsed: 12.5,
            playbackRate: 0.0,
            defaultPlaybackRate: 1.0,
            isLive: false,
            assetURL: NowPlayingMetadata.watchURL(forVideoID: "dQw4w9WgXcQ"),
            externalContentIdentifier: "dQw4w9WgXcQ"
        ).makeInfoDictionary()
        #expect(info["MPNowPlayingInfoPropertyPlaybackRate"] as? NSNumber == NSNumber(value: 0.0))
        #expect(info["MPNowPlayingInfoPropertyDefaultPlaybackRate"] as? NSNumber == NSNumber(value: 1.0))
        #expect(info["MPNowPlayingInfoPropertyElapsedPlaybackTime"] as? NSNumber == NSNumber(value: 12.5))
        #expect(info["playbackDuration"] as? NSNumber == NSNumber(value: 120.0))
    }

    @Test("info dictionary omits asset URL and external identifier when nil")
    func infoDictionaryOmitsNilOptionals() {
        let info = NowPlayingMetadata(
            title: "Title", artist: "Channel", duration: 60, elapsed: 1,
            playbackRate: 1.0, isLive: false
        ).makeInfoDictionary()
        #expect(info.count == 8)
        #expect(info["MPNowPlayingInfoPropertyAssetURL"] == nil)
        #expect(info["MPNowPlayingInfoPropertyExternalContentIdentifier"] == nil)
    }

    @Test("info dictionary sanitizes invalid values like the previous inline assembly")
    func infoDictionarySanitizationParity() {
        let info = NowPlayingMetadata(
            title: "Title",
            artist: "Channel",
            duration: .infinity,
            elapsed: -3,
            playbackRate: -1,
            defaultPlaybackRate: 0,
            isLive: false
        ).makeInfoDictionary()
        #expect(info["playbackDuration"] == nil)
        #expect(info["MPNowPlayingInfoPropertyElapsedPlaybackTime"] as? NSNumber == NSNumber(value: 0.0))
        #expect(info["MPNowPlayingInfoPropertyPlaybackRate"] as? NSNumber == NSNumber(value: 0.0))
        #expect(info["MPNowPlayingInfoPropertyDefaultPlaybackRate"] as? NSNumber == NSNumber(value: 1.0))

        let nanElapsed = NowPlayingMetadata(
            title: "Title", artist: "Channel", duration: 60, elapsed: .nan,
            playbackRate: .nan, isLive: false
        ).makeInfoDictionary()
        #expect(nanElapsed["MPNowPlayingInfoPropertyElapsedPlaybackTime"] as? NSNumber == NSNumber(value: 0.0))
        #expect(nanElapsed["MPNowPlayingInfoPropertyPlaybackRate"] as? NSNumber == NSNumber(value: 0.0))
    }

    @Test("applyPlaybackInfo patches only elapsed, rate and default rate")
    func applyPlaybackInfoPatchesPlaybackKeys() {
        var info = NowPlayingMetadata(
            title: "Title", artist: "Channel", duration: 120, elapsed: 12.5,
            playbackRate: 1.0, isLive: false
        ).makeInfoDictionary()
        info["artwork"] = "sentinel-artwork"

        // Playing again at a new position/rate.
        NowPlayingMetadata.applyPlaybackInfo(elapsed: 30, playbackRate: 1.5, to: &info)
        #expect(info["MPNowPlayingInfoPropertyElapsedPlaybackTime"] as? NSNumber == NSNumber(value: 30.0))
        #expect(info["MPNowPlayingInfoPropertyPlaybackRate"] as? NSNumber == NSNumber(value: 1.5))
        #expect(info["MPNowPlayingInfoPropertyDefaultPlaybackRate"] as? NSNumber == NSNumber(value: 1.0))
        // Untouched keys survive, including the platform-side artwork entry.
        #expect(info["title"] as? String == "Title")
        #expect(info["artwork"] as? String == "sentinel-artwork")

        // Paused: callers pass a zero rate; negative elapsed clamps to zero.
        NowPlayingMetadata.applyPlaybackInfo(elapsed: -5, playbackRate: 0.0, to: &info)
        #expect(info["MPNowPlayingInfoPropertyElapsedPlaybackTime"] as? NSNumber == NSNumber(value: 0.0))
        #expect(info["MPNowPlayingInfoPropertyPlaybackRate"] as? NSNumber == NSNumber(value: 0.0))

        // NaN elapsed also lands on zero, as the previous max(0, currentTime) code did.
        NowPlayingMetadata.applyPlaybackInfo(elapsed: .nan, playbackRate: 0.0, to: &info)
        #expect(info["MPNowPlayingInfoPropertyElapsedPlaybackTime"] as? NSNumber == NSNumber(value: 0.0))
    }

    #if canImport(MediaPlayer)
    @Test("info keys match the MediaPlayer constants")
    func infoKeysMatchMediaPlayerConstants() {
        #expect(NowPlayingInfoKey.title == MPMediaItemPropertyTitle)
        #expect(NowPlayingInfoKey.artist == MPMediaItemPropertyArtist)
        #expect(NowPlayingInfoKey.playbackDuration == MPMediaItemPropertyPlaybackDuration)
        #expect(NowPlayingInfoKey.mediaType == MPNowPlayingInfoPropertyMediaType)
        #expect(NowPlayingInfoKey.isLiveStream == MPNowPlayingInfoPropertyIsLiveStream)
        #expect(NowPlayingInfoKey.elapsedPlaybackTime == MPNowPlayingInfoPropertyElapsedPlaybackTime)
        #expect(NowPlayingInfoKey.playbackRate == MPNowPlayingInfoPropertyPlaybackRate)
        #expect(NowPlayingInfoKey.defaultPlaybackRate == MPNowPlayingInfoPropertyDefaultPlaybackRate)
        #expect(NowPlayingInfoKey.assetURL == MPNowPlayingInfoPropertyAssetURL)
        #expect(NowPlayingInfoKey.externalContentIdentifier == MPNowPlayingInfoPropertyExternalContentIdentifier)
        #expect(NowPlayingInfoKey.mediaTypeVideoRawValue == Int(MPNowPlayingInfoMediaType.video.rawValue))
    }
    #endif
}
