import Foundation

// MARK: - LiveSeekPolicy
//
// Pure clamping policy for live/DVR seeking. The TOS player embeds YouTube's own
// IFrame/WKWebView player, so native seek commands only reach the embed when
// YouTube exposes a finite seekable/DVR window (HTMLMediaElement.duration becomes
// finite > 0 in DVR mode). When duration is 0, negative, NaN, or infinite (live
// edge without DVR), native seeking must be treated as unsupported rather than
// blindly writing an out-of-range currentTime into the embed. These helpers are
// intentionally pure and side-effect free.

public enum LiveSeekPolicy {

    /// Durations below 1 second are not a useful seekable DVR window and are
    /// usually a placeholder/NaN-ish sentinel from the embedded `<video>`.
    public static let minimumUsefulDuration: TimeInterval = 1

    /// True when `duration` describes a finite, seekable window.
    public static func hasSeekableWindow(duration: TimeInterval?) -> Bool {
        guard let duration, duration.isFinite else { return false }
        return duration >= minimumUsefulDuration
    }

    /// Clamps an absolute seek target into `[0, duration]` for a live/DVR stream.
    /// Returns `nil` when the stream exposes no finite seekable window or the
    /// requested target is non-finite.
    public static func clampedSeekTime(
        _ requested: TimeInterval, duration: TimeInterval?
    ) -> TimeInterval? {
        guard let duration, hasSeekableWindow(duration: duration) else { return nil }
        guard requested.isFinite else { return nil }
        return min(max(0, requested), duration)
    }

    /// Clamps a relative seek (`currentTime + delta`) into the DVR window.
    /// Returns `nil` when current/delta are non-finite or no window is available.
    public static func clampedRelativeSeek(
        currentTime: TimeInterval, delta: TimeInterval, duration: TimeInterval?
    ) -> TimeInterval? {
        guard currentTime.isFinite, delta.isFinite else { return nil }
        return clampedSeekTime(currentTime + delta, duration: duration)
    }

    // MARK: - Media state parsing (TOS bridge)

    /// Sanitises a media duration reported from the embed. `Infinity`, `NaN`,
    /// negative values and zero all collapse to `0` so they can be sent safely
    /// through JSON (`JSON.stringify` turns `Infinity`/`NaN` into `null`).
    public static func sanitizedDuration(_ raw: TimeInterval?) -> TimeInterval {
        guard let raw, raw.isFinite, raw > 0 else { return 0 }
        return raw
    }

    /// Builds a `LiveMediaState` from the fields emitted by `stateDetectionJS`.
    ///
    /// - `metadataIsLive` comes from the app's own feed/`/next` metadata and lets
    ///   live streams without a finite duration still be treated as live even when
    ///   the embed reports `live: false` for a loading/unknown media timeline.
    public static func mediaState(
        duration rawDuration: TimeInterval?,
        reportedLive: Bool?,
        seekableStart: TimeInterval?,
        seekableEnd: TimeInterval?,
        metadataIsLive: Bool = false
    ) -> LiveMediaState {
        let duration = sanitizedDuration(rawDuration)
        let infiniteDuration = rawDuration.map { $0.isInfinite && $0 > 0 } ?? false
        let isLive = metadataIsLive || (reportedLive ?? false) || infiniteDuration
        let range = sanitizedSeekableRange(start: seekableStart, end: seekableEnd)
        return LiveMediaState(
            isLive: isLive,
            duration: duration,
            seekableStart: range?.start,
            seekableEnd: range?.end)
    }

    private static func sanitizedSeekableRange(
        start: TimeInterval?, end: TimeInterval?
    ) -> (start: TimeInterval, end: TimeInterval)? {
        guard let start, let end, start.isFinite, end.isFinite, start >= 0, end > start else {
            return nil
        }
        return (start, end)
    }

    // MARK: - Unified seek resolution

    /// Resolves an absolute seek request for VOD or live/DVR playback.
    ///
    /// VOD keeps the historical clamping behaviour (clamp into `[0, duration]`
    /// when duration is known, otherwise only clamp the lower bound to `0`).
    /// Live/DVR always goes through `clampedSeekTime`, returning `nil` when the
    /// stream exposes no finite seekable window so callers can skip the native
    /// seek instead of writing an out-of-range `currentTime` into the embed.
    public static func resolvedAbsoluteSeek(
        requested: TimeInterval,
        currentTime: TimeInterval,
        duration: TimeInterval,
        liveState: LiveMediaState
    ) -> TimeInterval? {
        if liveState.isLive {
            return clampedSeekTime(requested, duration: liveState.dvrDuration)
        }
        guard requested.isFinite else { return nil }
        return duration > 0 ? max(0, min(duration, requested)) : max(0, requested)
    }

    /// Resolves a relative seek (`currentTime + delta`) for VOD or live/DVR playback.
    /// Returns `nil` when live/DVR has no finite seekable window or inputs are non-finite.
    public static func resolvedRelativeSeek(
        currentTime: TimeInterval,
        delta: TimeInterval,
        duration: TimeInterval,
        liveState: LiveMediaState
    ) -> TimeInterval? {
        if liveState.isLive {
            return clampedRelativeSeek(
                currentTime: currentTime, delta: delta, duration: liveState.dvrDuration)
        }
        guard currentTime.isFinite, delta.isFinite else { return nil }
        let target = currentTime + delta
        return duration > 0 ? max(0, min(duration, target)) : max(0, target)
    }
}

// MARK: - LiveMediaState

/// Parsed live/DVR media state reported by the TOS embed.
public struct LiveMediaState: Equatable, Sendable {
    /// True for live streams (including DVR). False for VOD / unknown.
    public let isLive: Bool
    /// Sanitised finite duration (> 0), or 0 when unknown/non-finite.
    public let duration: TimeInterval
    /// Finite seekable range reported by `HTMLMediaElement.seekable`, if any.
    public let seekableStart: TimeInterval?
    public let seekableEnd: TimeInterval?

    public init(
        isLive: Bool = false,
        duration: TimeInterval = 0,
        seekableStart: TimeInterval? = nil,
        seekableEnd: TimeInterval? = nil
    ) {
        self.isLive = isLive
        self.duration = duration
        self.seekableStart = seekableStart
        self.seekableEnd = seekableEnd
    }

    /// Non-live state with no known duration.
    public static let unknown = LiveMediaState()

    /// Finite duration usable as a DVR seek window, or `nil` when seeking is
    /// unsupported (live edge, loading, or too-short placeholder duration).
    public var dvrDuration: TimeInterval? {
        LiveSeekPolicy.hasSeekableWindow(duration: duration) ? duration : nil
    }

    public var hasSeekableWindow: Bool { dvrDuration != nil }

    public var seekableWindow: ClosedRange<TimeInterval>? {
        guard let seekableStart, let seekableEnd,
            seekableStart.isFinite, seekableEnd.isFinite,
            seekableStart >= 0, seekableEnd > seekableStart
        else { return nil }
        return seekableStart...seekableEnd
    }
}
