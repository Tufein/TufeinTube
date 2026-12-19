#if !os(tvOS)
import Foundation
import Testing

@testable import SmartTubeIOSCore
@testable import SmartTubeIOS

// MARK: - TOSPlaybackStats builder tests (S4)
//
// Pure builder tests with synthetic inputs: no TOSPlayerViewModel (and thus
// no WKWebView) is instantiated. These pin the honest-labelling contract —
// VOD vs live vs live-DVR wording, seekable-window formatting, and the
// SponsorBlock segment count — plus the omission rules for unavailable
// fields (unknown duration, macOS PiP, absent playlist index).

@Suite("TOSPlaybackStats — pure builder (S4)")
struct TOSPlaybackStatsTests {

    private func makeStats(
        videoId: String = "abc123XYZ_-",
        playerState: YTPlayerState = .playing,
        currentTime: TimeInterval = 45,
        duration: TimeInterval? = 120,
        liveMediaState: LiveMediaState = LiveMediaState(
            isLive: false, duration: 120, seekableStart: 0, seekableEnd: 120),
        isLive: Bool = false,
        playbackRate: Double = 1.5,
        sponsorSegmentCount: Int = 3,
        playlistIndex: Int? = nil,
        isPictureInPictureActive: Bool? = nil,
        videoFitMode: AppSettings.VideoGravityMode = .fit
    ) -> TOSPlaybackStats {
        TOSPlaybackStats.make(
            from: TOSPlaybackStats.Input(
                videoId: videoId,
                playerState: playerState,
                currentTime: currentTime,
                duration: duration,
                liveMediaState: liveMediaState,
                isLive: isLive,
                playbackRate: playbackRate,
                sponsorSegmentCount: sponsorSegmentCount,
                playlistIndex: playlistIndex,
                isPictureInPictureActive: isPictureInPictureActive,
                videoFitMode: videoFitMode))
    }

    private func row(_ label: String, in stats: TOSPlaybackStats) -> TOSPlaybackStats.Row? {
        stats.displayRows.first { $0.label == label }
    }

    @Test("VOD wording, position/duration and seekable window")
    func vodWording() {
        let stats = makeStats()
        #expect(!stats.isLive)
        #expect(stats.streamLabel == "VOD")
        #expect(stats.duration == 120)
        #expect(stats.positionLabel == "0:45 / 2:00")
        #expect(stats.seekableWindow == 0...120)
        #expect(stats.seekableLabel == "0:00–2:00")
        #expect(row("Stream", in: stats)?.value == "VOD")
        #expect(row("Position", in: stats)?.value == "0:45 / 2:00")
        #expect(row("Seekable", in: stats)?.value == "0:00–2:00")
        #expect(row("State", in: stats)?.value == "Playing")
        #expect(row("Video ID", in: stats)?.value == "abc123XYZ_-")
    }

    @Test("live edge is labelled Live, has no duration and reports seekable unavailable")
    func liveEdgeWording() {
        let stats = makeStats(
            currentTime: 65,
            duration: nil,
            liveMediaState: LiveMediaState(isLive: true, duration: 0),
            isLive: true)
        #expect(stats.isLive)
        #expect(stats.streamLabel == "Live")
        #expect(stats.duration == nil)
        #expect(stats.positionLabel == "1:05")
        #expect(stats.seekableLabel == "Unavailable")
        #expect(row("Stream", in: stats)?.value == "Live")
        #expect(row("Seekable", in: stats)?.value == "Unavailable")
        #expect(row("Position", in: stats)?.value == "1:05")
        #expect(!stats.positionLabel.contains("/"))
    }

    @Test("live with a finite DVR window is labelled Live (DVR) with a formatted window")
    func liveDVRWording() {
        let stats = makeStats(
            currentTime: 1800,
            duration: nil,
            liveMediaState: LiveMediaState(
                isLive: true, duration: 3600, seekableStart: 0, seekableEnd: 3600),
            isLive: true)
        #expect(stats.streamLabel == "Live (DVR)")
        #expect(stats.duration == 3600)
        #expect(stats.positionLabel == "30:00 / 1:00:00")
        #expect(stats.seekableLabel == "0:00–1:00:00")
    }

    @Test("VOD without a seekable window omits the Seekable row instead of duplicating duration")
    func vodWithoutSeekableWindow() {
        let stats = makeStats(liveMediaState: LiveMediaState(isLive: false, duration: 90))
        #expect(stats.streamLabel == "VOD")
        #expect(stats.seekableWindow == nil)
        #expect(stats.seekableLabel == nil)
        #expect(row("Seekable", in: stats) == nil)
    }

    @Test("unknown duration is omitted from position, never invented")
    func unknownDurationOmitted() {
        let stats = makeStats(
            currentTime: 12,
            duration: nil,
            liveMediaState: .unknown)
        #expect(stats.duration == nil)
        #expect(stats.positionLabel == "0:12")
        #expect(row("Duration", in: stats) == nil)
    }

    @Test("finite live duration wins, view-model duration is only the fallback")
    func durationPrecedence() {
        let liveWins = makeStats(
            duration: 90,
            liveMediaState: LiveMediaState(isLive: true, duration: 3600),
            isLive: true)
        #expect(liveWins.duration == 3600)

        let fallback = makeStats(
            duration: 90,
            liveMediaState: LiveMediaState(isLive: false, duration: 0))
        #expect(fallback.duration == 90)
    }

    @Test("SponsorBlock segment count is carried through and clamped at zero")
    func sponsorSegmentCount() {
        #expect(row("SponsorBlock Segments", in: makeStats(sponsorSegmentCount: 3))?.value == "3")
        #expect(row("SponsorBlock Segments", in: makeStats(sponsorSegmentCount: 0))?.value == "0")
        let negative = makeStats(sponsorSegmentCount: -2)
        #expect(negative.sponsorSegmentCount == 0)
        #expect(row("SponsorBlock Segments", in: negative)?.value == "0")
    }

    @Test("player-state labels cover every YTPlayerState case")
    func playerStateLabels() {
        #expect(TOSPlaybackStats.playerStateLabel(for: .unstarted) == "Unstarted")
        #expect(TOSPlaybackStats.playerStateLabel(for: .ended) == "Ended")
        #expect(TOSPlaybackStats.playerStateLabel(for: .playing) == "Playing")
        #expect(TOSPlaybackStats.playerStateLabel(for: .paused) == "Paused")
        #expect(TOSPlaybackStats.playerStateLabel(for: .buffering) == "Buffering")
        #expect(TOSPlaybackStats.playerStateLabel(for: .cued) == "Cued")
        #expect(TOSPlaybackStats.playerStateLabel(for: .unknown) == "Unknown")
    }

    @Test("formatTime renders m:ss / h:mm:ss and rejects non-finite or negative input")
    func formatTime() {
        #expect(TOSPlaybackStats.formatTime(0) == "0:00")
        #expect(TOSPlaybackStats.formatTime(59) == "0:59")
        #expect(TOSPlaybackStats.formatTime(60) == "1:00")
        #expect(TOSPlaybackStats.formatTime(65) == "1:05")
        #expect(TOSPlaybackStats.formatTime(3599) == "59:59")
        #expect(TOSPlaybackStats.formatTime(3600) == "1:00:00")
        #expect(TOSPlaybackStats.formatTime(3661) == "1:01:01")
        #expect(TOSPlaybackStats.formatTime(-5) == "—")
        #expect(TOSPlaybackStats.formatTime(.nan) == "—")
        #expect(TOSPlaybackStats.formatTime(.infinity) == "—")
        #expect(TOSPlaybackStats.formatTime(1e30) == "—")
    }

    @Test("non-finite or negative currentTime sanitises to zero")
    func sanitizedCurrentTime() {
        #expect(makeStats(currentTime: -10).currentTime == 0)
        #expect(makeStats(currentTime: .nan).currentTime == 0)
        #expect(makeStats(currentTime: .infinity).currentTime == 0)
        #expect(makeStats(currentTime: -10).positionLabel == "0:00 / 2:00")
    }

    @Test("playback-rate row uses the shared speed formatter and is omitted when invalid")
    func playbackRateRow() {
        #expect(row("Playback Rate", in: makeStats(playbackRate: 1.5))?.value == "1.5×")
        #expect(row("Playback Rate", in: makeStats(playbackRate: 1))?.value == "Normal (1×)")
        #expect(row("Playback Rate", in: makeStats(playbackRate: 0)) == nil)
        #expect(row("Playback Rate", in: makeStats(playbackRate: .nan)) == nil)
    }

    @Test("playlist index and PiP rows appear only when the platform/stream exposes them")
    func optionalRows() {
        let bare = makeStats()
        #expect(bare.playlistIndex == nil)
        #expect(bare.isPictureInPictureActive == nil)
        #expect(row("Playlist Index", in: bare) == nil)
        #expect(row("Picture in Picture", in: bare) == nil)

        let withContext = makeStats(playlistIndex: 2, isPictureInPictureActive: true)
        #expect(row("Playlist Index", in: withContext)?.value == "2")
        #expect(row("Picture in Picture", in: withContext)?.value == "Active")

        let inactivePiP = makeStats(isPictureInPictureActive: false)
        #expect(row("Picture in Picture", in: inactivePiP)?.value == "Inactive")

        let invalidIndex = makeStats(playlistIndex: -1)
        #expect(invalidIndex.playlistIndex == nil)
        #expect(row("Playlist Index", in: invalidIndex) == nil)
    }

    @Test("empty video ID omits its row")
    func emptyVideoIdOmitted() {
        let stats = makeStats(videoId: "")
        #expect(row("Video ID", in: stats) == nil)
        #expect(row("State", in: stats)?.value == "Playing")
    }

    @Test("accessibility summary combines every display row in order")
    func accessibilitySummary() {
        let stats = makeStats(playlistIndex: 0, isPictureInPictureActive: false)
        let summary = stats.accessibilitySummary
        #expect(summary.hasPrefix("Playback stats: "))
        for entry in stats.displayRows.map({ "\($0.label): \($0.value)" }) {
            #expect(summary.contains(entry))
        }
        #expect(summary.contains("Stream: VOD"))
        #expect(summary.contains("SponsorBlock Segments: 3"))
        #expect(summary.contains("Video Fit: Fit"))
        #expect(summary.contains("Picture in Picture: Inactive"))
    }

    @Test("Video Fit row defaults to Fit and reflects Fill when fed in (W13)")
    func videoFitRow() {
        // Default input is .fit, so call sites that predate the wiring
        // still show the row — the persisted setting always has a value.
        let defaulted = makeStats()
        #expect(defaulted.videoFitMode == .fit)
        #expect(defaulted.videoFitLabel == "Fit")
        #expect(row("Video Fit", in: defaulted)?.value == "Fit")
        #expect(defaulted.accessibilitySummary.contains("Video Fit: Fit"))

        let fill = makeStats(videoFitMode: .fill)
        #expect(fill.videoFitMode == .fill)
        #expect(fill.videoFitLabel == "Fill")
        #expect(row("Video Fit", in: fill)?.value == "Fill")
        #expect(fill.accessibilitySummary.contains("Video Fit: Fill"))

        #expect(TOSPlaybackStats.videoFitLabel(for: .fit) == "Fit")
        #expect(TOSPlaybackStats.videoFitLabel(for: .fill) == "Fill")
    }

    @Test("Video Fit row is shown even when every omittable row is absent (W13)")
    func videoFitRowAlwaysShown() {
        let bare = makeStats(
            videoId: "",
            duration: nil,
            liveMediaState: .unknown,
            playlistIndex: nil,
            isPictureInPictureActive: nil,
            videoFitMode: .fill)
        #expect(row("Playlist Index", in: bare) == nil)
        #expect(row("Picture in Picture", in: bare) == nil)
        #expect(row("Video Fit", in: bare)?.value == "Fill")
    }
}
#endif  // !os(tvOS)
