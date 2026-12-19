#if !os(tvOS)
import Foundation
import SmartTubeIOSCore
import SwiftUI

// MARK: - TOSPlaybackStats
//
// Accessibility identifiers for the stats overlay live in the central
// `AccessibilityID.TOSPlayer` registry (`statsOverlay` /
// `moreMenuPlaybackStatsRow`, UX-01/UX-06).
//
// Honest, read-only snapshot of the state the TOS (WKWebView IFrame embed)
// player already exposes to Swift: player state, position/duration/live and
// seekable-window metadata from W3's `LiveMediaState`, the requested playback
// rate, the current video ID, the loaded SponsorBlock segment count, the
// playlist index the video was opened with, and PiP activity on iOS.
//
// Deliberately absent: bitrate, resolution, codec, fps, dropped frames and
// similar AVPlayer-only diagnostics (cf. `StatsForNerdsSnapshot`). The embed
// does not report any of those to Swift, so inventing them would be lying in
// a diagnostics overlay. Fields that are unavailable for the current platform
// or stream (e.g. PiP on macOS, a seekable window at the live edge, an
// unknown duration) are omitted from `displayRows` rather than placeholdered.
// The one exception is Video Fit (W13): the mode comes from the persisted
// `AppSettings.VideoGravityMode` setting, which is always known (default
// `.fit`), so its row is always shown.

struct TOSPlaybackStats: Equatable, Sendable {

    struct Row: Equatable, Sendable {
        let label: String
        let value: String
    }

    let videoId: String
    let playerStateLabel: String
    /// "VOD", "Live", or "Live (DVR)" when a finite seekable window exists.
    let streamLabel: String
    let isLive: Bool
    let currentTime: TimeInterval
    /// Finite known duration (VOD length or DVR window length); nil when the
    /// embed has not reported a usable one.
    let duration: TimeInterval?
    let seekableWindow: ClosedRange<TimeInterval>?
    /// Requested/effective rate (`settings.playbackSpeed`). The embed reports
    /// no `ratechange` back to Swift, so this is the rate last sent/selected,
    /// not a live read-back from the `<video>` element.
    let playbackRate: Double
    let sponsorSegmentCount: Int
    /// Raw 0-based playlist index the video was opened with, if any.
    let playlistIndex: Int?
    /// Nil when the platform exposes no PiP flag (macOS) — the row is omitted.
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

    /// Formatted seekable window, "Unavailable" at the live edge, or nil for
    /// VOD without a reported window (where it would just duplicate duration).
    var seekableLabel: String? {
        if let seekableWindow {
            return "\(Self.formatTime(seekableWindow.lowerBound))–\(Self.formatTime(seekableWindow.upperBound))"
        }
        return isLive ? "Unavailable" : nil
    }

    var displayRows: [Row] {
        var rows: [Row] = []
        if !videoId.isEmpty {
            rows.append(Row(label: "Video ID", value: videoId))
        }
        rows.append(Row(label: "State", value: playerStateLabel))
        rows.append(Row(label: "Stream", value: streamLabel))
        rows.append(Row(label: "Position", value: positionLabel))
        if let seekableLabel {
            rows.append(Row(label: "Seekable", value: seekableLabel))
        }
        if playbackRate.isFinite, playbackRate > 0 {
            rows.append(
                Row(label: "Playback Rate", value: PlaybackSpeedFormatter.label(for: playbackRate)))
        }
        rows.append(Row(label: "SponsorBlock Segments", value: "\(sponsorSegmentCount)"))
        if let playlistIndex {
            rows.append(Row(label: "Playlist Index", value: "\(playlistIndex)"))
        }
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

    /// Already-available player state fed to the pure builder. Grouped as one
    /// input value so the builder signature stays small and call sites must
    /// name the source of every field explicitly.
    struct Input: Sendable {
        let videoId: String
        let playerState: YTPlayerState
        let currentTime: TimeInterval
        let duration: TimeInterval?
        let liveMediaState: LiveMediaState
        let isLive: Bool
        let playbackRate: Double
        let sponsorSegmentCount: Int
        let playlistIndex: Int?
        let isPictureInPictureActive: Bool?
        /// Active Fit/Fill mode (W13). Additive input defaulting to `.fit`
        /// so existing call sites compile unchanged; the view model should
        /// feed `settings.videoGravityMode` once wired.
        let videoFitMode: AppSettings.VideoGravityMode

        init(
            videoId: String,
            playerState: YTPlayerState,
            currentTime: TimeInterval,
            duration: TimeInterval?,
            liveMediaState: LiveMediaState,
            isLive: Bool,
            playbackRate: Double,
            sponsorSegmentCount: Int,
            playlistIndex: Int? = nil,
            isPictureInPictureActive: Bool? = nil,
            videoFitMode: AppSettings.VideoGravityMode = .fit
        ) {
            self.videoId = videoId
            self.playerState = playerState
            self.currentTime = currentTime
            self.duration = duration
            self.liveMediaState = liveMediaState
            self.isLive = isLive
            self.playbackRate = playbackRate
            self.sponsorSegmentCount = sponsorSegmentCount
            self.playlistIndex = playlistIndex
            self.isPictureInPictureActive = isPictureInPictureActive
            self.videoFitMode = videoFitMode
        }
    }

    /// Pure builder from already-available state. Sanitises non-finite /
    /// negative inputs to "unknown" (omitted) instead of propagating them.
    /// `liveMediaState.duration` wins when finite; the view model's own
    /// `duration` is the fallback for streams whose live state is still
    /// reporting an unknown (0) duration.
    static func make(from input: Input) -> TOSPlaybackStats {
        let sanitizedCurrentTime = input.currentTime.isFinite ? max(0, input.currentTime) : 0
        let effectiveDuration: TimeInterval?
        if input.liveMediaState.duration.isFinite, input.liveMediaState.duration > 0 {
            effectiveDuration = input.liveMediaState.duration
        } else if let duration = input.duration, duration.isFinite, duration > 0 {
            effectiveDuration = duration
        } else {
            effectiveDuration = nil
        }
        let hasDVRWindow =
            input.liveMediaState.dvrDuration != nil || input.liveMediaState.seekableWindow != nil
        let streamLabel: String
        if input.isLive {
            streamLabel = hasDVRWindow ? "Live (DVR)" : "Live"
        } else {
            streamLabel = "VOD"
        }
        return TOSPlaybackStats(
            videoId: input.videoId,
            playerStateLabel: playerStateLabel(for: input.playerState),
            streamLabel: streamLabel,
            isLive: input.isLive,
            currentTime: sanitizedCurrentTime,
            duration: effectiveDuration,
            seekableWindow: input.liveMediaState.seekableWindow,
            playbackRate: input.playbackRate,
            sponsorSegmentCount: max(0, input.sponsorSegmentCount),
            playlistIndex: input.playlistIndex.flatMap { $0 >= 0 ? $0 : nil },
            isPictureInPictureActive: input.isPictureInPictureActive,
            videoFitMode: input.videoFitMode)
    }

    static func videoFitLabel(for mode: AppSettings.VideoGravityMode) -> String {
        mode == .fill ? "Fill" : "Fit"
    }

    static func playerStateLabel(for state: YTPlayerState) -> String {
        switch state {
        case .unstarted: return "Unstarted"
        case .ended: return "Ended"
        case .playing: return "Playing"
        case .paused: return "Paused"
        case .buffering: return "Buffering"
        case .cued: return "Cued"
        case .unknown: return "Unknown"
        }
    }

    /// `m:ss` under an hour, `h:mm:ss` at/over an hour. Non-finite or negative
    /// input renders as an em dash rather than a fabricated timestamp.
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
}

// MARK: - TOSStatsOverlay
//
// Compact monospaced "Stats for nerds" panel for the TOS embed player.
// Anchored top-leading below the native back/control row (iOS) so it never
// covers the SponsorBlock toasts at bottom-leading, the embed's own bottom
// scrubber, or the top-right control cluster (macOS) — and it is NOT tied to
// the iOS controls auto-hide opacity, so toggling stats on survives the
// chrome fading. Dismissal is exclusively via the more-menu toggle;
// `allowsHitTesting(false)` lets surface taps and swipe gestures through to
// the embed/gesture layers underneath. Live updates arrive via the tick
// driven `@Observable` view-model state read in `body`.

struct TOSStatsOverlay: View {
    let vm: TOSPlayerViewModel

    var body: some View {
        let stats = vm.playbackStats
        // iOS reserves the top row for the auto-hiding back/speed/more cluster;
        // macOS has no top-leading native controls (its cluster is top-right).
        #if os(iOS)
        let topPadding: CGFloat = 60
        #else
        let topPadding: CGFloat = 12
        #endif
        VStack(alignment: .leading, spacing: 4) {
            Text("Playback Stats")
                .font(DesignTokens.Typography.caption.weight(.semibold)).fontDesign(.monospaced)
                .foregroundStyle(DesignTokens.Overlay.onMediaText)
            ForEach(stats.displayRows, id: \.label) { row in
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
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(stats.accessibilitySummary)
        .accessibilityIdentifier(AccessibilityID.TOSPlayer.statsOverlay)
    }
}
#endif  // !os(tvOS)
