#if !os(tvOS)
import Foundation
import Testing

@testable import SmartTubeIOSCore
@testable import SmartTubeIOS

// MARK: - LiveSeekPolicy media-state parsing / unified seek resolution

@Suite("LiveSeekPolicy — media state parsing and seek resolution (PL-09)")
struct LiveSeekMediaStateTests {

    @Test("sanitizedDuration rejects non-finite, negative and zero values")
    func sanitizedDuration() {
        #expect(LiveSeekPolicy.sanitizedDuration(nil) == 0)
        #expect(LiveSeekPolicy.sanitizedDuration(.nan) == 0)
        #expect(LiveSeekPolicy.sanitizedDuration(.infinity) == 0)
        #expect(LiveSeekPolicy.sanitizedDuration(-10) == 0)
        #expect(LiveSeekPolicy.sanitizedDuration(0) == 0)
        #expect(LiveSeekPolicy.sanitizedDuration(120) == 120)
    }

    @Test("VOD state keeps finite duration and seekable window")
    func vodState() {
        let state = LiveSeekPolicy.mediaState(
            duration: 120,
            reportedLive: false,
            seekableStart: 0,
            seekableEnd: 120)
        #expect(!state.isLive)
        #expect(state.duration == 120)
        #expect(state.hasSeekableWindow)
        #expect(state.dvrDuration == 120)
        #expect(state.seekableWindow == 0...120)
    }

    @Test("live edge without finite duration has no seekable window")
    func liveWithoutFiniteDuration() {
        let infinite = LiveSeekPolicy.mediaState(
            duration: .infinity,
            reportedLive: nil,
            seekableStart: nil,
            seekableEnd: nil)
        #expect(infinite.isLive)
        #expect(infinite.duration == 0)
        #expect(!infinite.hasSeekableWindow)
        #expect(infinite.dvrDuration == nil)

        let reported = LiveSeekPolicy.mediaState(
            duration: nil,
            reportedLive: true,
            seekableStart: 0,
            seekableEnd: 0)
        #expect(reported.isLive)
        #expect(!reported.hasSeekableWindow)
        #expect(reported.seekableWindow == nil)
    }

    @Test("metadata live hint marks live playback even with unknown duration")
    func metadataLiveHint() {
        let state = LiveSeekPolicy.mediaState(
            duration: nil,
            reportedLive: false,
            seekableStart: nil,
            seekableEnd: nil,
            metadataIsLive: true)
        #expect(state.isLive)
        #expect(!state.hasSeekableWindow)

        let dvr = LiveSeekPolicy.mediaState(
            duration: 3600,
            reportedLive: false,
            seekableStart: 0,
            seekableEnd: 3600,
            metadataIsLive: true)
        #expect(dvr.isLive)
        #expect(dvr.hasSeekableWindow)
        #expect(dvr.dvrDuration == 3600)
    }

    @Test("NaN duration is not misclassified as live without metadata hint")
    func nanDurationIsNotLive() {
        let state = LiveSeekPolicy.mediaState(
            duration: .nan,
            reportedLive: false,
            seekableStart: nil,
            seekableEnd: nil)
        #expect(!state.isLive)
        #expect(state.duration == 0)
        #expect(!state.hasSeekableWindow)
    }

    @Test("malformed seekable ranges are discarded")
    func sanitizedSeekableRange() {
        let inverted = LiveSeekPolicy.mediaState(
            duration: 100, reportedLive: false, seekableStart: 50, seekableEnd: 10)
        #expect(inverted.seekableStart == nil)
        #expect(inverted.seekableEnd == nil)
        #expect(inverted.seekableWindow == nil)

        let negative = LiveSeekPolicy.mediaState(
            duration: 100, reportedLive: false, seekableStart: -1, seekableEnd: 100)
        #expect(negative.seekableWindow == nil)

        let nan = LiveSeekPolicy.mediaState(
            duration: 100, reportedLive: false, seekableStart: .nan, seekableEnd: 100)
        #expect(nan.seekableWindow == nil)
    }

    @Test("resolvedAbsoluteSeek preserves VOD clamping")
    func absoluteVod() {
        let vod = LiveMediaState(isLive: false, duration: 120)
        #expect(
            LiveSeekPolicy.resolvedAbsoluteSeek(requested: 45, currentTime: 10, duration: 120, liveState: vod) == 45)
        #expect(LiveSeekPolicy.resolvedAbsoluteSeek(requested: -5, currentTime: 10, duration: 120, liveState: vod) == 0)
        #expect(
            LiveSeekPolicy.resolvedAbsoluteSeek(requested: 500, currentTime: 10, duration: 120, liveState: vod) == 120)
        #expect(
            LiveSeekPolicy.resolvedAbsoluteSeek(requested: 100, currentTime: 10, duration: 0, liveState: vod) == 100)
        #expect(LiveSeekPolicy.resolvedAbsoluteSeek(requested: -5, currentTime: 10, duration: 0, liveState: vod) == 0)
        #expect(
            LiveSeekPolicy.resolvedAbsoluteSeek(requested: .nan, currentTime: 10, duration: 120, liveState: vod) == nil)
    }

    @Test("live seeks clamp to a finite DVR window or are rejected")
    func absoluteLive() {
        let dvr = LiveMediaState(isLive: true, duration: 120)
        #expect(LiveSeekPolicy.resolvedAbsoluteSeek(requested: -5, currentTime: 10, duration: 120, liveState: dvr) == 0)
        #expect(
            LiveSeekPolicy.resolvedAbsoluteSeek(requested: 45, currentTime: 10, duration: 120, liveState: dvr) == 45)
        #expect(
            LiveSeekPolicy.resolvedAbsoluteSeek(requested: 500, currentTime: 10, duration: 120, liveState: dvr) == 120)

        let edge = LiveMediaState(isLive: true, duration: 0)
        #expect(
            LiveSeekPolicy.resolvedAbsoluteSeek(requested: 30, currentTime: 10, duration: 0, liveState: edge) == nil)
        let tooShort = LiveMediaState(isLive: true, duration: 0.5)
        #expect(
            LiveSeekPolicy.resolvedAbsoluteSeek(requested: 30, currentTime: 10, duration: 0.5, liveState: tooShort)
                == nil)
        #expect(
            LiveSeekPolicy.resolvedAbsoluteSeek(requested: .infinity, currentTime: 10, duration: 120, liveState: dvr)
                == nil)
    }

    @Test("resolvedRelativeSeek clamps live DVR and VOD consistently")
    func relativeSeek() {
        let dvr = LiveMediaState(isLive: true, duration: 120)
        #expect(LiveSeekPolicy.resolvedRelativeSeek(currentTime: 110, delta: 30, duration: 120, liveState: dvr) == 120)
        #expect(LiveSeekPolicy.resolvedRelativeSeek(currentTime: 10, delta: -25, duration: 120, liveState: dvr) == 0)

        let edge = LiveMediaState(isLive: true, duration: 0)
        #expect(LiveSeekPolicy.resolvedRelativeSeek(currentTime: 10, delta: 5, duration: 0, liveState: edge) == nil)

        let vod = LiveMediaState(isLive: false, duration: 0)
        #expect(LiveSeekPolicy.resolvedRelativeSeek(currentTime: 100, delta: 30, duration: 0, liveState: vod) == 130)
        #expect(LiveSeekPolicy.resolvedRelativeSeek(currentTime: 115, delta: 10, duration: 120, liveState: vod) == 120)
        #expect(
            LiveSeekPolicy.resolvedRelativeSeek(currentTime: .infinity, delta: 5, duration: 120, liveState: vod) == nil)
    }
}

// MARK: - TOSPlayerViewModel live state wiring

@Suite("TOS live/DVR state wiring (PL-09)")
@MainActor
struct TOSLiveSeekWiringTests {

    @Test("applyLiveMediaState parses bridge fields and live hint")
    func applyBridgeState() throws {
        let vm = TOSPlayerViewModel(videoId: "live-bridge-vod", api: InnerTubeAPI())
        #expect(!vm.liveMediaState.isLive)
        #expect(!vm.hasLiveSeekableWindow)

        let vodJSON = Data(
            #"{"duration": 90.0, "live": false, "seekableStart": 0.0, "seekableEnd": 90.0}"#.utf8)
        let vodDict = try #require(JSONSerialization.jsonObject(with: vodJSON) as? [String: Any])
        vm.applyLiveMediaState(from: vodDict)
        #expect(!vm.liveMediaState.isLive)
        #expect(vm.liveMediaState.duration == 90)
        #expect(vm.hasLiveSeekableWindow)
        #expect(vm.liveMediaState.seekableWindow == 0...90)

        let liveJSON = Data(#"{"duration": 0, "live": true, "seekableStart": 0, "seekableEnd": 12}"#.utf8)
        let liveDict = try #require(JSONSerialization.jsonObject(with: liveJSON) as? [String: Any])
        vm.applyLiveMediaState(from: liveDict)
        #expect(vm.liveMediaState.isLive)
        #expect(!vm.hasLiveSeekableWindow)
        #expect(vm.liveMediaState.duration == 0)
    }

    @Test("live metadata hint keeps live playback active and DVR window usable")
    func liveHintState() {
        let vm = TOSPlayerViewModel(
            videoId: "live-bridge-dvr", api: InnerTubeAPI(), isLiveHint: true)
        #expect(vm.liveMediaState.isLive)
        #expect(vm.isLivePlayback)
        #expect(!vm.hasLiveSeekableWindow)

        vm.applyLiveMediaState(
            duration: 3600, reportedLive: false, seekableStart: 0, seekableEnd: 3600)
        #expect(vm.liveMediaState.isLive)
        #expect(vm.hasLiveSeekableWindow)
        #expect(vm.liveMediaState.dvrDuration == 3600)

        vm.applyLiveMediaState(duration: 0, reportedLive: false, seekableStart: 0, seekableEnd: 0)
        #expect(vm.liveMediaState.isLive)
        #expect(!vm.hasLiveSeekableWindow)
    }

    @Test("late /next live metadata promotes playback to live and keeps the DVR window")
    func lateMetadataHint() {
        let vm = TOSPlayerViewModel(videoId: "live-late-hint", api: InnerTubeAPI())
        vm.applyLiveMediaState(
            duration: 180, reportedLive: false, seekableStart: 0, seekableEnd: 180)
        #expect(!vm.liveMediaState.isLive)
        #expect(vm.liveMediaState.hasSeekableWindow)

        vm.applyLiveMetadataHint(true)

        #expect(vm.liveMediaState.isLive)
        #expect(vm.isLivePlayback)
        #expect(vm.hasLiveSeekableWindow)
        #expect(vm.liveMediaState.duration == 180)
    }

    @Test("stateDetectionJS sanitises duration and reports live + seekable fields")
    func jsReportsSafeLiveState() {
        let js = TOSPlayerStateDetectionJS.stateDetectionJS
        #expect(js.contains("function mediaState(video)"))
        #expect(js.contains("isFinite(rawDuration)"))
        #expect(js.contains("rawDuration === Infinity"))
        #expect(js.contains("seekable.start(0)"))
        #expect(js.contains("seekable.end(seekable.length - 1)"))
        #expect(js.contains("live: readyMedia.live"))
        #expect(js.contains("live: tickMedia.live"))
        #expect(js.contains("duration: readyMedia.duration"))
        #expect(js.contains("duration: tickMedia.duration"))
        #expect(js.contains("seekableStart: tickMedia.seekableStart"))
        #expect(js.contains("seekableEnd: tickMedia.seekableEnd"))
        // The old raw `video.duration || 0` turned Infinity into null via JSON.
        #expect(!js.contains("duration: video.duration || 0"))
    }
}
#endif  // !os(tvOS)
