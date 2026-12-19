import SwiftUI

// MARK: - AVPlayerSwipeDownToMini (W7 integration)
//
// The shared `swipeDownToMini(enabled:onMinimize:)` modifier lives in
// `SwipeDownToMiniModifier.swift` (single definition). This file keeps only
// the AVPlayer agent's pure threshold/interpolation statics (90pt progress
// curve, intent-lockout helpers) under a distinct name for its unit tests.

/// Pure thresholds/interpolation for swipe-down-to-mini (unit-tested).
enum AVPlayerSwipeDownToMini {
    /// Drag must travel at least this far before the gesture engages.
    static let minimumDistance: CGFloat = 12
    /// Translation (pt) at/above which release minimizes.
    static let threshold: CGFloat = 90
    /// Downward velocity (pt/s) at/above which release minimizes.
    static let velocityThreshold: CGFloat = 800
    /// Scale reduction at full progress (90pt → 0.92×).
    static let maxScaleReduction: CGFloat = 0.08
    /// Corner radius (pt) at full progress.
    static let maxCornerRadius: CGFloat = 16
    /// Velocity samples older than this are treated as stopped (finger held
    /// still before release must not keep a stale flick velocity).
    static let staleVelocityInterval: TimeInterval = 0.25

    /// True only for a clear downward intent: moving down (`dy > 0`) and
    /// vertical-dominant (`|dy| > |dx|`), so any drag whose vertical share
    /// is under 30% of total travel (and anything merely diagonal-down)
    /// stays with the horizontal/scrub gestures.
    static func hasVerticalIntent(dx: CGFloat, dy: CGFloat) -> Bool {
        dy > 0 && abs(dy) > abs(dx)
    }

    /// Minimizes on release at/above the translation threshold or the
    /// downward velocity threshold. Callers additionally gate on intent.
    static func shouldMinimize(translationY: CGFloat, velocityY: CGFloat) -> Bool {
        translationY >= threshold || velocityY >= velocityThreshold
    }

    /// Instantaneous downward velocity (pt/s) between two drag samples.
    /// Returns 0 for non-positive/too-small elapsed times (sample jitter).
    static func instantVelocityY(from previousY: CGFloat, to heightY: CGFloat, elapsed: TimeInterval) -> CGFloat {
        guard elapsed >= 0.005 else { return 0 }
        return (heightY - previousY) / CGFloat(elapsed)
    }

    /// 0...1 interpolation progress toward the minimize threshold.
    static func progress(translationY: CGFloat) -> CGFloat {
        guard threshold > 0 else { return 0 }
        return min(max(translationY / threshold, 0), 1)
    }

    /// Scale factor at a given downward translation; 1 under Reduce Motion.
    static func scale(translationY: CGFloat, reduceMotion: Bool) -> CGFloat {
        guard !reduceMotion else { return 1 }
        return 1 - maxScaleReduction * progress(translationY: translationY)
    }

    /// Corner radius at a given downward translation; 0 under Reduce Motion.
    static func cornerRadius(translationY: CGFloat, reduceMotion: Bool) -> CGFloat {
        guard !reduceMotion else { return 0 }
        return maxCornerRadius * progress(translationY: translationY)
    }

    /// Vertical offset the content follows: the finger's downward travel
    /// when enabled, vertically intended, and not Reduce Motion; else 0
    /// (upward drags never pull the player up).
    static func effectiveOffsetY(
        translationY: CGFloat,
        hasVerticalIntent: Bool,
        enabled: Bool,
        reduceMotion: Bool
    ) -> CGFloat {
        guard enabled, hasVerticalIntent, !reduceMotion else { return 0 }
        return max(translationY, 0)
    }
}
