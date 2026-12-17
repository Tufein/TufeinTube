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
}
