#if !os(tvOS)
import Foundation
import os
import SmartTubeIOSCore

private let tosLiveLog = Logger(subsystem: appSubsystem, category: "TOSPlayer")

// MARK: - Live / DVR bridge state (PL-09)
//
// `stateDetectionJS` posts sanitised media fields on every "ready"/"tick"
// message: finite `duration` (0 for live edges), `live`, and the finite
// `seekableStart`/`seekableEnd` range. These helpers parse that payload through
// `LiveSeekPolicy.mediaState` and expose it to the player and watch page.

extension TOSPlayerViewModel {

    /// Applies the live/DVR fields from a raw bridge message dictionary.
    func applyLiveMediaState(from json: [String: Any]) {
        applyLiveMediaState(
            duration: json["duration"] as? Double,
            reportedLive: json["live"] as? Bool,
            seekableStart: json["seekableStart"] as? Double,
            seekableEnd: json["seekableEnd"] as? Double)
    }

    /// Typed entry point used by the bridge handlers and unit tests.
    func applyLiveMediaState(
        duration: Double?,
        reportedLive: Bool?,
        seekableStart: Double?,
        seekableEnd: Double?
    ) {
        let previous = liveMediaState
        let next = LiveSeekPolicy.mediaState(
            duration: duration,
            reportedLive: reportedLive,
            seekableStart: seekableStart,
            seekableEnd: seekableEnd,
            metadataIsLive: isLiveHint)
        liveMediaState = next
        if next.isLive != previous.isLive || next.hasSeekableWindow != previous.hasSeekableWindow {
            tosLiveLog.notice(
                "[live] state isLive=\(next.isLive, privacy: .public) duration=\(next.duration, format: .fixed(precision: 1))s hasWindow=\(next.hasSeekableWindow, privacy: .public) seekable=\(next.seekableStart ?? 0, format: .fixed(precision: 1))…\(next.seekableEnd ?? 0, format: .fixed(precision: 1))s"
            )
        }
    }

    /// Updates the metadata hint when `/next` resolves authoritative live state
    /// after the embed has already reported its initial tick.
    func applyLiveMetadataHint(_ isLive: Bool) {
        guard isLive, !isLiveHint else { return }
        isLiveHint = true
        let current = liveMediaState
        liveMediaState = LiveSeekPolicy.mediaState(
            duration: current.duration,
            reportedLive: current.isLive,
            seekableStart: current.seekableStart,
            seekableEnd: current.seekableEnd,
            metadataIsLive: true)
    }

    /// True while the current playback is live (metadata hint or embed signal).
    var isLivePlayback: Bool {
        liveMediaState.isLive || isLiveHint
    }

    /// True when a live stream exposes a finite DVR window that native seeking
    /// can target (`LiveSeekPolicy.hasSeekableWindow`).
    var hasLiveSeekableWindow: Bool {
        liveMediaState.hasSeekableWindow
    }
}
#endif  // !os(tvOS)
