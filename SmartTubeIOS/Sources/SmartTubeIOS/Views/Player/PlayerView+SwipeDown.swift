import SwiftUI

// MARK: - SwipeDownToMini (W7 §1 shared modifier — AVPlayer integration copy)
//
// INTEGRATION NOTE: This is the AVPlayer agent's standalone copy of the
// binding §1 API from TUFEIN-W7-ROADMAP.md. The swipe-tos agent defines the
// same API in parallel (`SwipeDownToMiniModifier.swift`); at integration the
// integrator must keep exactly ONE definition (prefer the shared/tos file
// and delete this file, keeping the PlayerView attachment in
// `PlayerView+Lifecycle.swift`). Do not add a second copy elsewhere.
//
// Behaviour (§1): the content follows the finger (vertical translation +
// subtle scale + corner radius); releasing past the threshold (≥ 90pt
// translation or ≥ 800pt/s downward velocity) calls `onMinimize()`;
// releasing below it springs back with no state change. Reduce Motion
// disables scale/translation (threshold-only dismissal). `enabled == false`
// is a no-op (no gesture attached).
//
// Arbitration: this modifier is meant to be attached with
// `.simultaneousGesture` on an ancestor of the player surface, never with
// `.gesture`/`highPriorityGesture`, so child gestures keep priority:
// scrubber drags (highPriority in the transport controls), double-tap seek
// (a tap has no ≥12pt travel), and button taps are unaffected. Horizontal
// drags are locked out by the vertical-intent guard in
// `SwipeDownDragState` (first ≥12pt movement decides; a horizontal-dominant
// or upward start can never flip vertical mid-drag), leaving horizontal
// swipe-navigation and any vertical volume/brightness edge-drags that a
// caller layering this modifier cares to keep uncontested. There is no
// separate accessibility element: the existing back/minimize buttons remain
// the VoiceOver path.

/// Pure thresholds/interpolation for swipe-down-to-mini (unit-tested).
enum SwipeDownToMini {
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

/// Per-gesture drag tracking for `swipeDownToMini(enabled:onMinimize:)`.
/// The intent is locked in on the first ≥12pt movement so scrub/volume/
/// horizontal drags can never flip into a minimize mid-gesture.
struct SwipeDownDragState: Equatable {
    enum Intent: Equatable {
        case undecided
        case vertical
        case other
    }

    var translation: CGSize = .zero
    /// Smoothed downward velocity in pt/s from drag samples.
    var velocityY: CGFloat = 0
    var intent: Intent = .undecided

    private var lastTime: Date?
    private var lastHeightY: CGFloat = 0

    /// Seconds since the last drag sample relative to `now`; used to drop
    /// stale velocity when the finger was held still before release.
    func sampleAge(now: Date) -> TimeInterval {
        guard let lastTime else { return .infinity }
        return now.timeIntervalSince(lastTime)
    }

    mutating func update(with value: DragGesture.Value) {
        let dx = value.translation.width
        let dy = value.translation.height

        if intent == .undecided,
            abs(dx) >= SwipeDownToMini.minimumDistance || abs(dy) >= SwipeDownToMini.minimumDistance
        {
            intent = SwipeDownToMini.hasVerticalIntent(dx: dx, dy: dy) ? .vertical : .other
        }

        if let lastTime {
            let instant = SwipeDownToMini.instantVelocityY(
                from: lastHeightY,
                to: dy,
                elapsed: value.time.timeIntervalSince(lastTime)
            )
            // Light smoothing keeps single-sample jitter from spiking past
            // the velocity threshold; a stationary sample (instant == 0
            // from a too-small elapsed) leaves the estimate untouched.
            if instant != 0 {
                velocityY = velocityY == 0 ? instant : velocityY * 0.6 + instant * 0.4
            }
        }
        lastTime = value.time
        lastHeightY = dy
        translation = value.translation
    }
}

extension View {
    /// Interactive swipe-down-to-mini-player. The content follows the finger
    /// (vertical translation + subtle scale/corner radius); releasing past the
    /// threshold (≥ 90pt translation or ≥ 800pt/s downward velocity) calls
    /// `onMinimize()`; releasing below it springs back. Reduce Motion disables
    /// scale/translation animation (threshold-only dismissal).
    func swipeDownToMini(
        enabled: Bool,
        onMinimize: @escaping () -> Void
    ) -> some View {
        modifier(SwipeDownToMiniModifier(enabled: enabled, onMinimize: onMinimize))
    }
}

/// Integration copy — see note at top of file. The integrator keeps one
/// definition of this modifier (and of `SwipeDownToMini`/`SwipeDownDragState`)
/// when merging the parallel TOS copy.
struct SwipeDownToMiniModifier: ViewModifier {
    let enabled: Bool
    let onMinimize: () -> Void

    @GestureState private var dragState = SwipeDownDragState()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasVerticalIntent: Bool {
        dragState.intent == .vertical
    }

    private var offsetY: CGFloat {
        SwipeDownToMini.effectiveOffsetY(
            translationY: dragState.translation.height,
            hasVerticalIntent: hasVerticalIntent,
            enabled: enabled,
            reduceMotion: reduceMotion
        )
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content
                .offset(y: offsetY)
                .scaleEffect(
                    SwipeDownToMini.scale(
                        translationY: offsetY,
                        reduceMotion: reduceMotion
                    )
                )
                .clipShape(
                    RoundedRectangle(
                        cornerRadius: SwipeDownToMini.cornerRadius(
                            translationY: offsetY,
                            reduceMotion: reduceMotion
                        ),
                        style: .continuous
                    )
                )
                // Interactive tracking while dragging; the same spring
                // animates the GestureState reset back to rest on release.
                .animation(
                    reduceMotion ? .none : .interactiveSpring(response: 0.3, dampingFraction: 0.85),
                    value: dragState.translation.height
                )
                .simultaneousGesture(swipeDownGesture)
        } else {
            content
        }
    }

    private var swipeDownGesture: some Gesture {
        DragGesture(minimumDistance: SwipeDownToMini.minimumDistance, coordinateSpace: .global)
            .updating($dragState) { value, state, _ in
                state.update(with: value)
            }
            .onEnded { value in
                // Vertical intent only: horizontal/upward drags (locked out
                // in `SwipeDownDragState` when it read `.other`, and always
                // re-checked from the final value) belong to
                // swipe-nav/scrub and never minimize. An `.undecided`
                // state here means GestureState already reset; the final
                // -value check below still applies on its own.
                guard dragState.intent != .other,
                    SwipeDownToMini.hasVerticalIntent(
                        dx: value.translation.width,
                        dy: value.translation.height
                    )
                else { return }
                // Drop stale velocity if the finger was held still before
                // release; a reset-to-zero GestureState still leaves the
                // ≥90pt translation path intact.
                let velocityY =
                    dragState.sampleAge(now: value.time) <= SwipeDownToMini.staleVelocityInterval
                    ? dragState.velocityY : 0
                if SwipeDownToMini.shouldMinimize(
                    translationY: value.translation.height,
                    velocityY: velocityY
                ) {
                    onMinimize()
                }
                // Below threshold: no state change — GestureState resets
                // and the spring animation above returns content to rest.
            }
    }
}
