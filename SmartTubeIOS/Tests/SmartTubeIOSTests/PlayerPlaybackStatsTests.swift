import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - PlayerPlaybackStats builder tests (W11)
//
// Pure builder tests with synthetic inputs: no PlaybackViewModel (and thus
// no AVPlayer) is instantiated. These pin the honest-labelling contract —
// resolution/frame-rate formatting from asset-track values, codec/bitrate/
// buffer omission rules, VOD vs live wording — mirroring
// `TOSPlaybackStatsTests` for the W4 TOS builder.

@Suite("PlayerPlaybackStats — pure builder (W11)")
struct PlayerPlaybackStatsTests {

    private func makeStats(
        videoId: String = "abc123XYZ_-",
        playerState: PlayerPlaybackStats.PlayerState = .playing,
        currentTime: TimeInterval = 45,
        duration: TimeInterval? = 120,
        isLive: Bool = false,
        videoWidth: Double? = 1920,
        videoHeight: Double? = 1080,
        frameRate: Double? = 29.97,
        codec: String? = "H.264",
        bitrateBps: Int? = 2_500_000,
        bufferDuration: TimeInterval? = 12.5,
        playbackRate: Double = 1.5,
        sponsorSegmentCount: Int = 3,
        isPictureInPictureActive: Bool? = nil,
        videoFitMode: AppSettings.VideoGravityMode = .fit
    ) -> PlayerPlaybackStats {
        PlayerPlaybackStats.make(
            from: PlayerPlaybackStats.Input(
                videoId: videoId,
                playerState: playerState,
                currentTime: currentTime,
                duration: duration,
                isLive: isLive,
                videoWidth: videoWidth,
                videoHeight: videoHeight,
                frameRate: frameRate,
                codec: codec,
                bitrateBps: bitrateBps,
                bufferDuration: bufferDuration,
                playbackRate: playbackRate,
                sponsorSegmentCount: sponsorSegmentCount,
                isPictureInPictureActive: isPictureInPictureActive,
                videoFitMode: videoFitMode))
    }

    private func row(_ label: String, in stats: PlayerPlaybackStats) -> PlayerPlaybackStats.Row? {
        stats.displayRows.first { $0.label == label }
    }

    @Test("VOD wording, position/duration and TOS-parity rows")
    func vodWording() {
        let stats = makeStats()
        #expect(!stats.isLive)
        #expect(stats.streamLabel == "VOD")
        #expect(stats.duration == 120)
        #expect(stats.positionLabel == "0:45 / 2:00")
        #expect(row("Stream", in: stats)?.value == "VOD")
        #expect(row("Position", in: stats)?.value == "0:45 / 2:00")
        #expect(row("State", in: stats)?.value == "Playing")
        #expect(row("Video ID", in: stats)?.value == "abc123XYZ_-")
        #expect(row("SponsorBlock Segments", in: stats)?.value == "3")
    }

    @Test("live wording has no duration and position carries no slash")
    func liveWording() {
        let stats = makeStats(currentTime: 65, duration: nil, isLive: true)
        #expect(stats.isLive)
        #expect(stats.streamLabel == "Live")
        #expect(stats.duration == nil)
        #expect(stats.positionLabel == "1:05")
        #expect(row("Stream", in: stats)?.value == "Live")
        #expect(row("Position", in: stats)?.value == "1:05")
        #expect(!stats.positionLabel.contains("/"))
    }

    @Test("unknown duration is omitted from position, never invented")
    func unknownDurationOmitted() {
        let stats = makeStats(currentTime: 12, duration: nil)
        #expect(stats.duration == nil)
        #expect(stats.positionLabel == "0:12")
        #expect(row("Duration", in: stats) == nil)
    }

    @Test("resolution formatting rounds dimensions and needs both sides")
    func resolutionFormatting() {
        let stats = makeStats(videoWidth: 1920, videoHeight: 1080)
        #expect(stats.videoWidth == 1920)
        #expect(stats.videoHeight == 1080)
        #expect(stats.resolutionLabel == "1920×1080")
        #expect(row("Resolution", in: stats)?.value == "1920×1080")

        let fractional = makeStats(videoWidth: 1279.6, videoHeight: 719.4)
        #expect(fractional.resolutionLabel == "1280×719")

        for (width, height) in [
            (Double(0), Double(720)), (Double(1280), Double(0)),
            (Double(-1280), Double(720)), (Double.nan, Double(720)),
            (Double.infinity, Double(720)),
        ] {
            let invalid = makeStats(videoWidth: width, videoHeight: height)
            #expect(invalid.videoWidth == nil)
            #expect(invalid.videoHeight == nil)
            #expect(invalid.resolutionLabel == nil)
            #expect(row("Resolution", in: invalid) == nil)
        }
        #expect(row("Resolution", in: makeStats(videoWidth: nil, videoHeight: 720)) == nil)
        #expect(row("Resolution", in: makeStats(videoWidth: 1280, videoHeight: nil)) == nil)
    }

    @Test("frame-rate rounding maps NTSC rates nominally and omits unusable values")
    func frameRateRounding() {
        #expect(makeStats(frameRate: 29.97).frameRate == 30)
        #expect(makeStats(frameRate: 29.97).frameRateLabel == "30 fps")
        #expect(row("Frame Rate", in: makeStats(frameRate: 29.97))?.value == "30 fps")
        #expect(makeStats(frameRate: 23.976).frameRate == 24)
        #expect(makeStats(frameRate: 59.94).frameRate == 60)
        #expect(makeStats(frameRate: 25).frameRateLabel == "25 fps")

        for frameRate in [Double(0), Double(-30), Double.nan, Double.infinity, 0.4] {
            let invalid = makeStats(frameRate: frameRate)
            #expect(invalid.frameRate == nil)
            #expect(row("Frame Rate", in: invalid) == nil)
        }
        #expect(row("Frame Rate", in: makeStats(frameRate: nil)) == nil)
    }

    @Test("codec row is trimmed and omitted when empty or a placeholder")
    func codecRow() {
        #expect(row("Codec", in: makeStats(codec: "H.264"))?.value == "H.264")
        #expect(row("Codec", in: makeStats(codec: "  VP9  "))?.value == "VP9")
        #expect(makeStats(codec: "—").codec == nil)
        #expect(row("Codec", in: makeStats(codec: "—")) == nil)
        #expect(row("Codec", in: makeStats(codec: "")) == nil)
        #expect(row("Codec", in: makeStats(codec: "   ")) == nil)
        #expect(row("Codec", in: makeStats(codec: nil)) == nil)
    }

    @Test("bitrate uses shared thresholds and is omitted when no estimate exists")
    func bitrateRow() {
        #expect(row("Bitrate", in: makeStats(bitrateBps: 2_500_000))?.value == "2.5 Mbps")
        #expect(row("Bitrate", in: makeStats(bitrateBps: 450_000))?.value == "450 kbps")
        #expect(row("Bitrate", in: makeStats(bitrateBps: 900))?.value == "900 bps")
        #expect(PlayerPlaybackStats.formatBitrate(1_000_000) == "1.0 Mbps")
        #expect(PlayerPlaybackStats.formatBitrate(1_500) == "2 kbps")

        #expect(row("Bitrate", in: makeStats(bitrateBps: nil)) == nil)
        #expect(row("Bitrate", in: makeStats(bitrateBps: 0)) == nil)
        #expect(row("Bitrate", in: makeStats(bitrateBps: -100)) == nil)
        #expect(makeStats(bitrateBps: 0).bitrateBps == nil)
    }

    @Test("buffer row formats buffered-ahead time and omits unknown/invalid values")
    func bufferRow() {
        #expect(row("Buffer", in: makeStats(bufferDuration: 12.5))?.value == "0:12")
        #expect(row("Buffer", in: makeStats(bufferDuration: 0))?.value == "0:00")
        #expect(row("Buffer", in: makeStats(bufferDuration: nil)) == nil)
        #expect(row("Buffer", in: makeStats(bufferDuration: -5)) == nil)
        #expect(row("Buffer", in: makeStats(bufferDuration: .nan)) == nil)
        #expect(row("Buffer", in: makeStats(bufferDuration: .infinity)) == nil)
    }

    @Test("player-state labels cover every AVPlayer state case")
    func playerStateLabels() {
        #expect(PlayerPlaybackStats.playerStateLabel(for: .playing) == "Playing")
        #expect(PlayerPlaybackStats.playerStateLabel(for: .paused) == "Paused")
        #expect(PlayerPlaybackStats.playerStateLabel(for: .waiting) == "Buffering")
        #expect(PlayerPlaybackStats.playerStateLabel(for: .ended) == "Ended")
        #expect(PlayerPlaybackStats.playerStateLabel(for: .unknown) == "Unknown")
        #expect(row("State", in: makeStats(playerState: .waiting))?.value == "Buffering")
    }

    @Test("formatTime renders m:ss / h:mm:ss and rejects non-finite or negative input")
    func formatTime() {
        #expect(PlayerPlaybackStats.formatTime(0) == "0:00")
        #expect(PlayerPlaybackStats.formatTime(59) == "0:59")
        #expect(PlayerPlaybackStats.formatTime(60) == "1:00")
        #expect(PlayerPlaybackStats.formatTime(65) == "1:05")
        #expect(PlayerPlaybackStats.formatTime(3599) == "59:59")
        #expect(PlayerPlaybackStats.formatTime(3600) == "1:00:00")
        #expect(PlayerPlaybackStats.formatTime(3661) == "1:01:01")
        #expect(PlayerPlaybackStats.formatTime(-5) == "—")
        #expect(PlayerPlaybackStats.formatTime(.nan) == "—")
        #expect(PlayerPlaybackStats.formatTime(.infinity) == "—")
        #expect(PlayerPlaybackStats.formatTime(1e30) == "—")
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

    @Test("SponsorBlock segment count is carried through and clamped at zero")
    func sponsorSegmentCount() {
        #expect(row("SponsorBlock Segments", in: makeStats(sponsorSegmentCount: 0))?.value == "0")
        let negative = makeStats(sponsorSegmentCount: -2)
        #expect(negative.sponsorSegmentCount == 0)
        #expect(row("SponsorBlock Segments", in: negative)?.value == "0")
    }

    @Test("PiP row appears only when the caller supplies the flag")
    func pictureInPictureRow() {
        let bare = makeStats()
        #expect(bare.isPictureInPictureActive == nil)
        #expect(row("Picture in Picture", in: bare) == nil)

        #expect(row("Picture in Picture", in: makeStats(isPictureInPictureActive: true))?.value == "Active")
        #expect(row("Picture in Picture", in: makeStats(isPictureInPictureActive: false))?.value == "Inactive")

        // View-layer override mirrors PlayerView supplying `isPiPActive`.
        let overridden = bare.withPictureInPictureActive(true)
        #expect(row("Picture in Picture", in: overridden)?.value == "Active")
        #expect(overridden.withPictureInPictureActive(nil) == overridden)
        #expect(overridden.withPictureInPictureActive(false).isPictureInPictureActive == false)
    }

    @Test("empty video ID omits its row")
    func emptyVideoIdOmitted() {
        let stats = makeStats(videoId: "")
        #expect(row("Video ID", in: stats) == nil)
        #expect(row("State", in: stats)?.value == "Playing")
    }

    @Test("bare snapshot omits every unavailable media row instead of placeholdering")
    func bareSnapshotOmitsMediaRows() {
        let stats = makeStats(
            videoWidth: nil, videoHeight: nil, frameRate: nil, codec: nil,
            bitrateBps: nil, bufferDuration: nil)
        #expect(row("Resolution", in: stats) == nil)
        #expect(row("Frame Rate", in: stats) == nil)
        #expect(row("Codec", in: stats) == nil)
        #expect(row("Bitrate", in: stats) == nil)
        #expect(row("Buffer", in: stats) == nil)
        #expect(row("State", in: stats)?.value == "Playing")
        #expect(row("Position", in: stats)?.value == "0:45 / 2:00")
        // Video Fit is the exception to the omission rules: the persisted
        // setting always has a value, so the row is never omitted (W13).
        #expect(row("Video Fit", in: stats)?.value == "Fit")
    }

    @Test("accessibility summary combines every display row in order")
    func accessibilitySummary() {
        let stats = makeStats(isPictureInPictureActive: false)
        let summary = stats.accessibilitySummary
        #expect(summary.hasPrefix("Playback stats: "))
        for entry in stats.displayRows.map({ "\($0.label): \($0.value)" }) {
            #expect(summary.contains(entry))
        }
        #expect(summary.contains("Stream: VOD"))
        #expect(summary.contains("Resolution: 1920×1080"))
        #expect(summary.contains("Frame Rate: 30 fps"))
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

        #expect(PlayerPlaybackStats.videoFitLabel(for: .fit) == "Fit")
        #expect(PlayerPlaybackStats.videoFitLabel(for: .fill) == "Fill")

        // View-layer override mirrors PlayerView supplying the setting.
        let overridden = defaulted.withVideoFitMode(.fill)
        #expect(row("Video Fit", in: overridden)?.value == "Fill")
        #expect(overridden.withVideoFitMode(nil) == overridden)
        #expect(overridden.withVideoFitMode(.fit).videoFitMode == .fit)
        // The PiP copy helper must preserve the fit mode.
        #expect(overridden.withPictureInPictureActive(true).videoFitMode == .fill)
    }
}
