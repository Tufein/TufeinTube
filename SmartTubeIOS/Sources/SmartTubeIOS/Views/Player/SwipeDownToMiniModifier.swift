import SmartTubeIOSCore
import SwiftUI

// MARK: - SwipeDownToMini (pure decisions, W7 §1)
//
// Single source for the swipe-down-to-mini-player thresholds and arbitration.
// The view modifier below is a thin shell over these helpers so the
// threshold/velocity/zone decisions are unit-testable without any gesture
// simulation or sleeps (see SwipeDownToMiniTests).

enum SwipeDownToMini {
    /// Drag distance before the gesture starts reporting (spec: 12pt).
    static let minimumDistance: CGFloat = 12
    /// Release translation (pt) at/above which the player minimizes.
    static let distanceThreshold: CGFloat = 90
    /// Release downward velocity (pt/s) at/above which the player minimizes.
    static let velocityThreshold: CGFloat = 800
    /// Translation (pt) at which the drag transform reaches full progress.
    static let progressFullDistance: CGFloat = 220
    /// Scale at full progress (1 → minimumScale while dragging down).
    static let minimumScale: CGFloat = 0.92
    /// Corner radius (pt) at full progress (0 → maximumCornerRadius).
    static let maximumCornerRadius: CGFloat = 16
    /// Horizontal share that disqualifies vertical intent: a drag is ignored
    /// when |dx| > horizontalDominanceRatio × |dy| (scrub / swipe-nav win).
    static let horizontalDominanceRatio: CGFloat = 0.5
    /// Default activation region when the caller passes no activationHeight:
    /// the top fraction of the host view. Mirrors the 0.75 fraction
    /// TOSSwipeNavigationOverlay already uses so YouTube's bottom
    /// scrubber/control bar keeps receiving bottom-bar touches.
    static let defaultActivationFraction: CGFloat = 0.75
    /// Spring-back under threshold (spec: response 0.35, damping 0.85).
    static let springResponse: Double = 0.35
    static let springDampingFraction: Double = 0.85

    /// Clear vertical intent only: horizontal-dominant drags (YouTube scrub,
    /// swipe-left/right navigation) are ignored.
    static func hasVerticalIntent(translationX: CGFloat, translationY: CGFloat) -> Bool {
        abs(translationX) <= horizontalDominanceRatio * abs(translationY)
    }

    /// Downward component applied to the content while dragging, clamped at
    /// 0 (upward drags never move the player). Reduce Motion is
    /// threshold-only (W7 §1): no translation/scale/radius follows the finger.
    static func downwardOffsetY(translationY: CGFloat, hasVerticalIntent: Bool, reduceMotion: Bool) -> CGFloat {
        guard hasVerticalIntent, !reduceMotion else { return 0 }
        return max(0, translationY)
    }

    /// Normalized drag progress in 0...1, clamped by progressFullDistance.
    static func progress(downwardY: CGFloat) -> CGFloat {
        guard progressFullDistance > 0 else { return 0 }
        return min(1, max(0, downwardY / progressFullDistance))
    }

    /// Scale interpolated 1 → minimumScale by progress; identity under
    /// Reduce Motion.
    static func scale(downwardY: CGFloat, reduceMotion: Bool) -> CGFloat {
        guard !reduceMotion else { return 1 }
        return 1 - (1 - minimumScale) * progress(downwardY: downwardY)
    }

    /// Corner radius interpolated 0 → maximumCornerRadius by progress;
    /// identity under Reduce Motion.
    static func cornerRadius(downwardY: CGFloat, reduceMotion: Bool) -> CGFloat {
        guard !reduceMotion else { return 0 }
        return maximumCornerRadius * progress(downwardY: downwardY)
    }

    /// Release decision on translation/velocity alone (callers combine it
    /// with `isEligibleStart`). Minimizes at ≥ 90pt translation or
    /// ≥ 800pt/s downward velocity, and only with vertical intent.
    static func shouldMinimize(
        translationX: CGFloat,
        translationY: CGFloat,
        velocityY: CGFloat
    ) -> Bool {
        guard hasVerticalIntent(translationX: translationX, translationY: translationY) else { return false }
        return translationY >= distanceThreshold || velocityY >= velocityThreshold
    }

    /// Whether a drag starting at `startLocation` (host-local coordinates)
    /// may claim the swipe-down at all:
    /// - vertically, only at/above `activationHeight` when the caller gives
    ///   one (e.g. the watch-page player frame), otherwise the top
    ///   `defaultActivationFraction` of the host — the bottom zone stays
    ///   YouTube's scrubber/control bar;
    /// - horizontally, only outside the outer edge strips, which stay
    ///   brightness (left) / volume (right) via GestureEdgeZone — the same
    ///   zones TOSSwipeNavigationOverlay already arbitrates.
    static func isEligibleStart(
        startLocation: CGPoint,
        viewSize: CGSize,
        activationHeight: CGFloat?,
        edgeZoneFraction: CGFloat
    ) -> Bool {
        guard viewSize.width > 0, viewSize.height > 0 else { return false }
        let limitY = activationHeight ?? viewSize.height * defaultActivationFraction
        guard startLocation.y >= 0, startLocation.y <= limitY else { return false }
        return GestureEdgeZone.zone(
            forStartX: startLocation.x, viewWidth: viewSize.width, edgeFraction: edgeZoneFraction) == nil
    }

    /// Everything the release decision needs from a DragGesture.Value plus
    /// the host geometry captured at drag start.
    struct Release: Equatable {
        var translationX: CGFloat
        var translationY: CGFloat
        var velocityY: CGFloat
        var startLocation: CGPoint
        var viewSize: CGSize
        var activationHeight: CGFloat?
        var edgeZoneFraction: CGFloat
    }

    /// Full release decision: eligible start zone, vertical intent, then
    /// the distance/velocity threshold.
    static func shouldMinimizeOnRelease(_ release: Release) -> Bool {
        guard
            isEligibleStart(
                startLocation: release.startLocation, viewSize: release.viewSize,
                activationHeight: release.activationHeight, edgeZoneFraction: release.edgeZoneFraction)
        else { return false }
        return shouldMinimize(
            translationX: release.translationX, translationY: release.translationY, velocityY: release.velocityY)
    }
}

// MARK: - SwipeDownToMiniModifier
//
// Interactive swipe-down-to-mini-player (W7 §1, the priority feature).
//
// Placement/arbitration notes:
// - Attached by callers to a container (never to the embed itself) and
//   applied with `simultaneousGesture`, so touches are never stolen from
//   the WKWebView/AVPlayer surface, its buttons, a watch-page ScrollView, or
//   the window-level TOSSwipeNavigationOverlay pan. The modifier only
//   *observes* the drag and mirrors eligible downward movement into its own
//   transform; everything else keeps receiving touches exactly as before.
// - It claims nothing by default: a drag must start in the eligible zone
//   (middle band above the bottom control zone / player frame) and keep
//   clear vertical intent. Bottom-bar touches stay YouTube's scrubber,
//   outer-edge vertical drags stay brightness/volume, horizontal drags stay
//   scrub/swipe-navigation.
// - Reduced Motion: threshold-only dismissal — no offset/scale/radius while
//   dragging and no spring animation (DesignTokens.Motion collapses it).
// - The gesture adds no accessibility element of its own; the existing
//   minimize/back buttons remain the VoiceOver path (W7 §1).
//
// `@GestureState` carries the raw live translation during the drag. The
// displayed transform also mirrors into `settledOffsetY` (@State) because a
// GestureState resets instantaneously on release and cannot itself be
// animated: on release below threshold, `settledOffsetY` springs back to 0
// withAnimation (DesignTokens.Motion / spring 0.35·0.85), no state changes.

struct SwipeDownToMiniModifier: ViewModifier {
    var enabled: Bool
    /// Host-local height below which drags may start; nil = top
    /// `SwipeDownToMini.defaultActivationFraction` of the host.
    var activationHeight: CGFloat?
    /// Outer-strip fraction kept for brightness/volume (settings-driven at
    /// TOS call sites via GesturePolicy.clampedEdgeZoneFraction).
    var edgeZoneFraction = CGFloat(GesturePolicy.defaultEdgeZoneFraction)
    /// Release-past-threshold hook. W7 minimized directly; W8 callers first
    /// try to open the PiP pop-up here and fall back to mini-player minimize
    /// only when no pop-up attempt can start (see TOSPlayerView). The name is
    /// kept for the shared modifier API — the hook now means "open pop-up /
    /// minimize", with the choice inside the closure.
    var onMinimize: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var dragTranslation: CGSize = .zero
    /// Last onChanged-synced accepted offset; spring-back animates this to 0.
    @State private var settledOffsetY: CGFloat = 0
    /// Eligibility of the in-flight drag, synced in onChanged from its start.
    @State private var dragIsEligible = false
    /// Host layout size (pre-transform), for start-zone arbitration.
    @State private var viewSize: CGSize = .zero

    /// Live downward offset from the GestureState translation while a drag
    /// is in flight; the settled (springing) value once it has ended.
    private var displayedOffsetY: CGFloat {
        guard enabled else { return 0 }
        if dragTranslation == .zero { return settledOffsetY }
        guard dragIsEligible else { return 0 }
        return SwipeDownToMini.downwardOffsetY(
            translationY: dragTranslation.height,
            hasVerticalIntent: SwipeDownToMini.hasVerticalIntent(
                translationX: dragTranslation.width, translationY: dragTranslation.height),
            reduceMotion: reduceMotion)
    }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGSize.self) {
                $0.size
            } action: { newSize in
                viewSize = newSize
            }
            .offset(y: displayedOffsetY)
            .scaleEffect(SwipeDownToMini.scale(downwardY: displayedOffsetY, reduceMotion: reduceMotion))
            .clipShape(
                RoundedRectangle(
                    cornerRadius: SwipeDownToMini.cornerRadius(downwardY: displayedOffsetY, reduceMotion: reduceMotion))
            )
            // enabled=false is a true no-op (gesture masked out, identity
            // transforms above via displayedOffsetY==0) while keeping the
            // wrapped view's identity stable — toggling must never remount
            // an embedded WKWebView underneath.
            #if !os(tvOS)
        .simultaneousGesture(swipeGesture, including: enabled ? .all : .none)
            #endif
            .onChange(of: dragTranslation) { _, newTranslation in
                // System-cancelled drags never call onEnded; the GestureState
                // reset is the only signal. A normal release already zeroed
                // settledOffsetY in onEnded, so this is a no-op there.
                guard newTranslation == .zero, settledOffsetY > 0 else { return }
                springBack()
            }
    }

    #if !os(tvOS)
    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: SwipeDownToMini.minimumDistance)
            .onChanged { value in
                let eligible = SwipeDownToMini.isEligibleStart(
                    startLocation: value.startLocation, viewSize: viewSize,
                    activationHeight: activationHeight, edgeZoneFraction: edgeZoneFraction)
                dragIsEligible = eligible
                settledOffsetY =
                    eligible
                    ? SwipeDownToMini.downwardOffsetY(
                        translationY: value.translation.height,
                        hasVerticalIntent: SwipeDownToMini.hasVerticalIntent(
                            translationX: value.translation.width, translationY: value.translation.height),
                        reduceMotion: reduceMotion)
                    : 0
            }
            .onEnded { value in
                let shouldMinimize = SwipeDownToMini.shouldMinimizeOnRelease(
                    SwipeDownToMini.Release(
                        translationX: value.translation.width,
                        translationY: value.translation.height,
                        velocityY: value.velocity.height,
                        startLocation: value.startLocation, viewSize: viewSize,
                        activationHeight: activationHeight, edgeZoneFraction: edgeZoneFraction))
                dragIsEligible = false
                if shouldMinimize {
                    settledOffsetY = 0
                    onMinimize()
                } else {
                    springBack()
                }
            }
            .updating($dragTranslation) { value, state, _ in
                state = value.translation
            }
    }
    #endif

    /// Spring settledOffsetY back to 0 (instant under Reduce Motion via
    /// DesignTokens.Motion.perform). No state changes, no logging.
    private func springBack() {
        DesignTokens.Motion.perform(
            reduceMotion: reduceMotion,
            animation: .spring(
                response: SwipeDownToMini.springResponse,
                dampingFraction: SwipeDownToMini.springDampingFraction)
        ) {
            settledOffsetY = 0
        }
        dragIsEligible = false
    }
}

extension View {
    /// Interactive swipe-down-to-mini-player (W7 §1 shared API; W8 pop-up
    /// hook). The content follows the finger (vertical translation + subtle
    /// scale/corner radius); releasing past the threshold (≥ 90pt translation
    /// or ≥ 800pt/s downward velocity) calls `onMinimize()`; releasing below
    /// it springs back. Since W8 `onMinimize` means "open pop-up / minimize":
    /// TOS first tries to start the PiP pop-up inside the closure and falls
    /// back to mini-player minimize only when no attempt can start now.
    /// Reduce Motion disables scale/translation animation
    /// (threshold-only dismissal). `enabled == false` is a true no-op.
    func swipeDownToMini(
        enabled: Bool,
        onMinimize: @escaping () -> Void
    ) -> some View {
        modifier(
            SwipeDownToMiniModifier(
                enabled: enabled, activationHeight: nil, onMinimize: onMinimize))
    }

    /// Swipe-down with an explicit host-local activation height (e.g. the
    /// watch-page player frame, so drags starting in the content below the
    /// player keep scrolling it) and the caller's brightness/volume edge
    /// fraction. TOS attaches this to its whole player column.
    func swipeDownToMini(
        enabled: Bool,
        activationHeight: CGFloat?,
        edgeZoneFraction: CGFloat,
        onMinimize: @escaping () -> Void
    ) -> some View {
        modifier(
            SwipeDownToMiniModifier(
                enabled: enabled, activationHeight: activationHeight,
                edgeZoneFraction: edgeZoneFraction, onMinimize: onMinimize))
    }
}
