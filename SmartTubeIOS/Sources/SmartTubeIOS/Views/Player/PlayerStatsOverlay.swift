import Foundation
import SmartTubeIOSCore
import SwiftUI

// MARK: - PlayerPlaybackStats
//
// Honest, read-only snapshot of the state the AVPlayer playback path already
// exposes to Swift, mirroring the W4 TOS stats builder (`TOSPlaybackStats`):
// player state, position/duration/live, the requested playback rate, the
// loaded SponsorBlock segment count, and PiP activity on iOS — plus the
// AVPlayer-only diagnostics asset tracks can report honestly (video size,
// frame rate, codec, estimated bitrate) and the buffered-ahead duration from
// `loadedTimeRanges`.
//
// Deliberately absent: anything the current item/VM cannot report for this
// stream (a size before tracks load, a frame rate the track does not carry,
// a bitrate with no estimate, a buffer range that does not contain the
// playhead). Such fields are omitted from `displayRows` rather than
// placeholdered — the legacy `StatsForNerdsSnapshot` keeps its own
// "—"/"Adaptive" conventions for Crashlytics-oriented diagnostics.
// The one exception is Video Fit (W13): it comes from the persisted
// `AppSettings.VideoGravityMode` setting, which is always known (default
// `.fit`), so its row is always shown.
//

struct PlayerPlaybackStats: Equatable, Sendable {

    struct Row: Equatable, Sendable {
        let label: String
        let value: String
    }

    enum PlayerState: Equatable, Sendable {
        case playing
        case paused
        /// `AVPlayer.timeControlStatus == .waitingToPlayAtSpecifiedRate`.
        case waiting
        case ended
        case unknown
    }

    let videoId: String
    let playerStateLabel: String
    /// "VOD" or "Live" from the VM's already-known live flag.
    let streamLabel: String
    let isLive: Bool
    let currentTime: TimeInterval
    /// Finite known duration; nil when the item/VM has not reported a
    /// usable one (live edge, metadata not yet loaded).
    let duration: TimeInterval?
    let videoWidth: Int?
    let videoHeight: Int?
    /// Rounded frame rate derived from `AVAssetTrack.nominalFrameRate`
    /// (e.g. 29.97 → 30); nil when the track reports none.
    let frameRate: Int?
    let codec: String?
    /// `AVAssetTrack.estimatedDataRate` snapshot (bits/sec); nil when the
    /// asset exposes no estimate. Never the nominal `selectedFormat`
    /// bitrate, which can describe a rendition other than the one playing.
    let bitrateBps: Int?
    /// Seconds buffered ahead of the playhead, when a loaded range
    /// actually contains it; nil otherwise.
    let bufferDuration: TimeInterval?
    /// Requested rate (`settings.playbackSpeed`), mirroring TOS. AVPlayer's
    /// live read-back (`player.rate`) is 0 while paused, so it cannot serve
    /// as the source here.
    let playbackRate: Double
    let sponsorSegmentCount: Int
    /// Nil when the caller has no PiP flag (macOS/tvOS PlayerView does not
    /// track one) — the row is omitted.
    let isPictureInPictureActive: Bool?
    /// Active Fit/Fill mode (W13). Sourced from the persisted settings
    /// value, so — unlike the omittable fields above — it is always known
    /// and its row is always shown. The builder input defaults to `.fit`
    /// for call sites that do not feed the setting in yet.
    let videoFitMode: AppSettings.VideoGravityMode

    /// Position as `current / duration` when a duration is known, otherwise
    /// just the position (live edge / not-yet-loaded metadata).
    var positionLabel: String {
        guard let duration else { return Self.formatTime(currentTime) }
        return "\(Self.formatTime(currentTime)) / \(Self.formatTime(duration))"
    }

    var resolutionLabel: String? {
        guard let videoWidth, let videoHeight else { return nil }
        return "\(videoWidth)×\(videoHeight)"
    }

    var frameRateLabel: String? {
        frameRate.map { "\($0) fps" }
    }

    var displayRows: [Row] {
        var rows: [Row] = []
        if !videoId.isEmpty {
            rows.append(Row(label: "Video ID", value: videoId))
        }
        rows.append(Row(label: "State", value: playerStateLabel))
        rows.append(Row(label: "Stream", value: streamLabel))
        if let resolutionLabel {
            rows.append(Row(label: "Resolution", value: resolutionLabel))
        }
        if let frameRateLabel {
            rows.append(Row(label: "Frame Rate", value: frameRateLabel))
        }
        if let codec {
            rows.append(Row(label: "Codec", value: codec))
        }
        if let bitrateBps {
            rows.append(Row(label: "Bitrate", value: Self.formatBitrate(bitrateBps)))
        }
        if let bufferDuration {
            rows.append(Row(label: "Buffer", value: Self.formatTime(bufferDuration)))
        }
        rows.append(Row(label: "Position", value: positionLabel))
        if playbackRate.isFinite, playbackRate > 0 {
            rows.append(
                Row(label: "Playback Rate", value: PlaybackSpeedFormatter.label(for: playbackRate)))
        }
        rows.append(Row(label: "SponsorBlock Segments", value: "\(sponsorSegmentCount)"))
        rows.append(Row(label: "Video Fit", value: videoFitLabel))
        if let isPictureInPictureActive {
            rows.append(
                Row(
                    label: "Picture in Picture",
                    value: isPictureInPictureActive ? "Active" : "Inactive"))
        }
        return rows
    }

    /// "Fit" / "Fill" wording for the Video Fit row (and, by convention,
    /// the fill toggle's VoiceOver label: "Video Fit: Fit/Fill").
    var videoFitLabel: String { Self.videoFitLabel(for: videoFitMode) }

    /// Single combined label for VoiceOver: every visible row, in order.
    /// Includes the Video Fit row whenever it is displayed.
    var accessibilitySummary: String {
        let rows = displayRows.map { "\($0.label): \($0.value)" }
        return "Playback stats: " + rows.joined(separator: ", ")
    }

    /// Copy with the PiP flag supplied by the view layer (PlayerView owns
    /// `isPiPActive` on iOS; the VM does not track PiP). A nil argument
    /// leaves the existing value untouched.
    func withPictureInPictureActive(_ value: Bool?) -> PlayerPlaybackStats {
        guard let value, value != isPictureInPictureActive else { return self }
        return PlayerPlaybackStats(
            videoId: videoId,
            playerStateLabel: playerStateLabel,
            streamLabel: streamLabel,
            isLive: isLive,
            currentTime: currentTime,
            duration: duration,
            videoWidth: videoWidth,
            videoHeight: videoHeight,
            frameRate: frameRate,
            codec: codec,
            bitrateBps: bitrateBps,
            bufferDuration: bufferDuration,
            playbackRate: playbackRate,
            sponsorSegmentCount: sponsorSegmentCount,
            isPictureInPictureActive: value,
            videoFitMode: videoFitMode)
    }

    /// Copy with the Video Fit mode supplied by the view layer (PlayerView
    /// owns the persisted setting; the VM snapshot may predate the wiring).
    /// A nil argument leaves the existing value untouched.
    func withVideoFitMode(_ value: AppSettings.VideoGravityMode?) -> PlayerPlaybackStats {
        guard let value, value != videoFitMode else { return self }
        return PlayerPlaybackStats(
            videoId: videoId,
            playerStateLabel: playerStateLabel,
            streamLabel: streamLabel,
            isLive: isLive,
            currentTime: currentTime,
            duration: duration,
            videoWidth: videoWidth,
            videoHeight: videoHeight,
            frameRate: frameRate,
            codec: codec,
            bitrateBps: bitrateBps,
            bufferDuration: bufferDuration,
            playbackRate: playbackRate,
            sponsorSegmentCount: sponsorSegmentCount,
            isPictureInPictureActive: isPictureInPictureActive,
            videoFitMode: value)
    }

    /// Already-available player state fed to the pure builder. Grouped as one
    /// input value so the builder signature stays small and call sites must
    /// name the source of every field explicitly.
    struct Input: Sendable {
        let videoId: String
        let playerState: PlayerState
        let currentTime: TimeInterval
        let duration: TimeInterval?
        let isLive: Bool
        let videoWidth: Double?
        let videoHeight: Double?
        let frameRate: Double?
        let codec: String?
        let bitrateBps: Int?
        let bufferDuration: TimeInterval?
        let playbackRate: Double
        let sponsorSegmentCount: Int
        let isPictureInPictureActive: Bool?
        /// Active Fit/Fill mode (W13). Additive input defaulting to `.fit`
        /// so existing call sites compile unchanged; the view model should
        /// feed `settings.videoGravityMode` once wired.
        let videoFitMode: AppSettings.VideoGravityMode

        init(
            videoId: String,
            playerState: PlayerState,
            currentTime: TimeInterval,
            duration: TimeInterval?,
            isLive: Bool,
            videoWidth: Double? = nil,
            videoHeight: Double? = nil,
            frameRate: Double? = nil,
            codec: String? = nil,
            bitrateBps: Int? = nil,
            bufferDuration: TimeInterval? = nil,
            playbackRate: Double,
            sponsorSegmentCount: Int,
            isPictureInPictureActive: Bool? = nil,
            videoFitMode: AppSettings.VideoGravityMode = .fit
        ) {
            self.videoId = videoId
            self.playerState = playerState
            self.currentTime = currentTime
            self.duration = duration
            self.isLive = isLive
            self.videoWidth = videoWidth
            self.videoHeight = videoHeight
            self.frameRate = frameRate
            self.codec = codec
            self.bitrateBps = bitrateBps
            self.bufferDuration = bufferDuration
            self.playbackRate = playbackRate
            self.sponsorSegmentCount = sponsorSegmentCount
            self.isPictureInPictureActive = isPictureInPictureActive
            self.videoFitMode = videoFitMode
        }
    }

    /// Pure builder from already-available state. Sanitises non-finite /
    /// negative inputs to "unknown" (omitted) instead of propagating them.
    static func make(from input: Input) -> PlayerPlaybackStats {
        let sanitizedCurrentTime = input.currentTime.isFinite ? max(0, input.currentTime) : 0
        let effectiveDuration: TimeInterval?
        if let duration = input.duration, duration.isFinite, duration > 0 {
            effectiveDuration = duration
        } else {
            effectiveDuration = nil
        }
        // Resolution needs both dimensions usable; one-sided metadata is
        // not a resolution worth showing.
        let resolution: (width: Int, height: Int)?
        if let width = sanitizedDimension(input.videoWidth),
            let height = sanitizedDimension(input.videoHeight)
        {
            resolution = (width: width, height: height)
        } else {
            resolution = nil
        }
        // NTSC-family rates (29.97/59.94/23.976) are reported nominally.
        let sanitizedFrameRate: Int?
        if let frameRate = input.frameRate, frameRate.isFinite, frameRate > 0 {
            let rounded = Int(frameRate.rounded())
            sanitizedFrameRate = rounded >= 1 ? rounded : nil
        } else {
            sanitizedFrameRate = nil
        }
        let sanitizedCodec = input.codec.flatMap { raw -> String? in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty || trimmed == "—" ? nil : trimmed
        }
        let sanitizedBitrate = input.bitrateBps.flatMap { $0 > 0 ? $0 : nil }
        let sanitizedBuffer = input.bufferDuration.flatMap { buffer -> TimeInterval? in
            // Same ~1000-year trap guard as `formatTime`'s Int conversion.
            guard buffer.isFinite, buffer >= 0, buffer < 31_536_000_000 else { return nil }
            return buffer
        }
        return PlayerPlaybackStats(
            videoId: input.videoId,
            playerStateLabel: playerStateLabel(for: input.playerState),
            streamLabel: input.isLive ? "Live" : "VOD",
            isLive: input.isLive,
            currentTime: sanitizedCurrentTime,
            duration: effectiveDuration,
            videoWidth: resolution?.width,
            videoHeight: resolution?.height,
            frameRate: sanitizedFrameRate,
            codec: sanitizedCodec,
            bitrateBps: sanitizedBitrate,
            bufferDuration: sanitizedBuffer,
            playbackRate: input.playbackRate,
            sponsorSegmentCount: max(0, input.sponsorSegmentCount),
            isPictureInPictureActive: input.isPictureInPictureActive,
            videoFitMode: input.videoFitMode)
    }

    private static func sanitizedDimension(_ value: Double?) -> Int? {
        guard let value, value.isFinite, value > 0 else { return nil }
        let rounded = Int(value.rounded())
        return rounded >= 1 ? rounded : nil
    }

    static func videoFitLabel(for mode: AppSettings.VideoGravityMode) -> String {
        mode == .fill ? "Fill" : "Fit"
    }

    static func playerStateLabel(for state: PlayerState) -> String {
        switch state {
        case .playing: return "Playing"
        case .paused: return "Paused"
        case .waiting: return "Buffering"
        case .ended: return "Ended"
        case .unknown: return "Unknown"
        }
    }

    /// `m:ss` under an hour, `h:mm:ss` at/over an hour. Non-finite or negative
    /// input renders as an em dash rather than a fabricated timestamp.
    /// (Mirrors `TOSPlaybackStats.formatTime`; that type is `!os(tvOS)`-gated
    /// while this overlay also serves the tvOS AVPlayer.)
    static func formatTime(_ interval: TimeInterval) -> String {
        // Upper bound (≈1000 years) keeps the Int conversion below trap-free.
        guard interval.isFinite, interval >= 0, interval < 31_536_000_000 else { return "—" }
        let totalSeconds = Int(interval)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    /// Same thresholds as the legacy `PlaybackViewModel.formatBitrate`
    /// (kept pure here so builder tests never touch the MainActor VM).
    static func formatBitrate(_ bps: Int) -> String {
        if bps >= 1_000_000 { return String(format: "%.1f Mbps", Double(bps) / 1_000_000) }
        if bps >= 1_000 { return String(format: "%.0f kbps", Double(bps) / 1_000) }
        return "\(bps) bps"
    }
}

// MARK: - VideoFitStatsRowModifier
//
// Applies the central `AccessibilityID.VideoFit.statsRow` identifier to the
// Video Fit row of a stats overlay only; every other row carries no
// identifier. Rows stay accessibility-hidden duplicates of the combined
// panel label (see the overlays), so this pins the registered identifier to
// its row for the day that structure changes. Internal (not private) so
// `TOSStatsOverlay` — unavailable on tvOS, where this file still compiles —
// shares the one definition.

struct VideoFitStatsRowModifier: ViewModifier {
    let label: String

    func body(content: Content) -> some View {
        if label == "Video Fit" {
            content.accessibilityIdentifier(AccessibilityID.VideoFit.statsRow)
        } else {
            content
        }
    }
}

// MARK: - PlayerStatsOverlay
//
// Compact monospaced "Stats for nerds" panel for the AVPlayer, mirroring
// `TOSStatsOverlay`. Anchored top-leading below the native control row.
// Dismissal is via the more-menu "Stats for Nerds" toggle (which flips
// `vm.statsForNerdsVisible`); `allowsHitTesting(false)` lets surface taps
// through to the gesture layers underneath. Live updates arrive via the
// observable VM state read in `body` (time-observer ticks on `currentTime`).
//
// FLAG(integrator): legacy `StatsForNerdsOverlay` (PlayerView+AuxViews,
// rendered from PlayerView+Lifecycle) also keys off `statsForNerdsVisible`
// and shows the Crashlytics-oriented diagnostics (TTP/cache/report ID).
// Remove that Lifecycle block when integrating so the two panels do not
// stack; Shorts keeps its own legacy rendering untouched.

struct PlayerStatsOverlay: View {
    let stats: PlayerPlaybackStats
    var isPictureInPictureActive: Bool?
    /// View-layer Video Fit override (W13), mirroring the PiP flag above:
    /// PlayerView owns the persisted setting. Nil keeps the snapshot's mode.
    var videoFitMode: AppSettings.VideoGravityMode?

    init(
        stats: PlayerPlaybackStats,
        isPictureInPictureActive: Bool? = nil,
        videoFitMode: AppSettings.VideoGravityMode? = nil
    ) {
        self.stats = stats
        self.isPictureInPictureActive = isPictureInPictureActive
        self.videoFitMode = videoFitMode
    }

    var body: some View {
        let effectiveStats =
            stats
            .withPictureInPictureActive(isPictureInPictureActive)
            .withVideoFitMode(videoFitMode)
        // iOS reserves the top row for the auto-hiding back/speed/more cluster;
        // macOS/tvOS have no equivalent top-leading native row here.
        #if os(iOS)
        let topPadding: CGFloat = 60
        #else
        let topPadding: CGFloat = 12
        #endif
        VStack(alignment: .leading, spacing: 4) {
            Text("Playback Stats")
                .font(DesignTokens.Typography.caption.weight(.semibold)).fontDesign(.monospaced)
                .foregroundStyle(DesignTokens.Overlay.onMediaText)
            ForEach(effectiveStats.displayRows, id: \.label) { row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.label)
                        // 0.55 secondary-on-media tier (pre-token value, now centralized).
                        .foregroundStyle(
                            DesignTokens.Overlay.onMediaText(opacity: DesignTokens.Overlay.iconBadgeOpacity)
                        )
                        .frame(minWidth: 132, alignment: .leading)
                    Text(row.value)
                        .foregroundStyle(DesignTokens.Overlay.onMediaText)
                }
                .font(DesignTokens.Typography.caption).fontDesign(.monospaced)
                .modifier(VideoFitStatsRowModifier(label: row.label))
                // Purely duplicative of the panel's combined label below.
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        // 0.72 badge-scrim tier (pre-token value, now centralized).
        .background(DesignTokens.Overlay.mediaScrim(opacity: DesignTokens.Overlay.badgeOpacity))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.leading, 16)
        .padding(.top, topPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(effectiveStats.accessibilitySummary)
        .accessibilityIdentifier(AccessibilityID.Player.statsOverlay)
    }
}
