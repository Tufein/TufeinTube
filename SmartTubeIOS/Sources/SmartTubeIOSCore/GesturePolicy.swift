import Foundation

// MARK: - GesturePolicy (VX-05)
//
// Pure gesture tuning derived from AppSettings. Lives in Core (Foundation-only)
// so the sensitivity, zone, double-tap, hold-rate and haptics rules can be
// unit-tested without UIKit or a live player.

public enum GestureDoubleTapAction: Equatable, Sendable {
    case seekBack
    case seekForward
    case toggleAspect
    case none
}

public enum GestureEdgeSide: Equatable, Sendable {
    case left
    case right
}

public struct GesturePolicy: Equatable, Sendable {
    public static let defaultEdgeZoneFraction = 0.2
    public static let defaultDoubleTapSeekZoneFraction = 0.33
    public static let defaultHoldForSpeedRate = 2.0

    public let sensitivity: AppSettings.GestureSensitivity
    public let edgeZoneFraction: Double
    public let doubleTapSeekEnabled: Bool
    public let doubleTapSeekZoneFraction: Double
    public let holdForSpeedEnabled: Bool
    public let holdForSpeedRate: Double
    public let hudStyle: AppSettings.GestureHUDStyle
    public let hapticsStrength: AppSettings.HapticsStrength
    public let hapticsEnabled: Bool

    public init(
        sensitivity: AppSettings.GestureSensitivity = .normal,
        edgeZoneFraction: Double = GesturePolicy.defaultEdgeZoneFraction,
        doubleTapSeekEnabled: Bool = true,
        doubleTapSeekZoneFraction: Double = GesturePolicy.defaultDoubleTapSeekZoneFraction,
        holdForSpeedEnabled: Bool = true,
        holdForSpeedRate: Double = GesturePolicy.defaultHoldForSpeedRate,
        hudStyle: AppSettings.GestureHUDStyle = .full,
        hapticsStrength: AppSettings.HapticsStrength = .medium,
        hapticsEnabled: Bool = true
    ) {
        self.sensitivity = sensitivity
        self.edgeZoneFraction = edgeZoneFraction
        self.doubleTapSeekEnabled = doubleTapSeekEnabled
        self.doubleTapSeekZoneFraction = doubleTapSeekZoneFraction
        self.holdForSpeedEnabled = holdForSpeedEnabled
        self.holdForSpeedRate = holdForSpeedRate
        self.hudStyle = hudStyle
        self.hapticsStrength = hapticsStrength
        self.hapticsEnabled = hapticsEnabled
    }

    public init(settings: AppSettings) {
        self.init(
            sensitivity: settings.gestureSensitivity,
            edgeZoneFraction: settings.gestureEdgeZoneFraction,
            doubleTapSeekEnabled: settings.doubleTapSeekEnabled,
            doubleTapSeekZoneFraction: settings.doubleTapSeekZoneFraction,
            holdForSpeedEnabled: settings.holdForSpeedEnabled,
            holdForSpeedRate: settings.holdForSpeedRate,
            hudStyle: settings.gestureHUDStyle,
            hapticsStrength: settings.hapticsStrength,
            hapticsEnabled: settings.hapticsEnabled
        )
    }

    /// Scales vertical brightness/volume drag deltas and swipe thresholds.
    public var sensitivityMultiplier: Double {
        switch sensitivity {
        case .tight: return 0.7
        case .normal: return 1.0
        case .loose: return 1.4
        }
    }

    /// Outer fraction of the width that maps to brightness (left) / volume (right).
    public var clampedEdgeZoneFraction: Double {
        min(0.45, max(0.05, edgeZoneFraction))
    }

    /// Fraction of the width at each edge that triggers double-tap seek.
    public var clampedDoubleTapZoneFraction: Double {
        min(0.49, max(0.1, doubleTapSeekZoneFraction))
    }

    /// Hold-for-speed is clamped to a usable 1×...3× band.
    public var clampedHoldRate: Double {
        min(3.0, max(1.0, holdForSpeedRate))
    }

    public var isHUDEnabled: Bool { hudStyle != .off }

    /// Normalized impact strength for UIKit feedback, or nil when disabled.
    public var hapticIntensity: Float? {
        guard hapticsEnabled else { return nil }
        switch hapticsStrength {
        case .off: return nil
        case .light: return 0.35
        case .medium: return 0.65
        case .heavy: return 1.0
        }
    }

    /// Swipe distance threshold in points; tighter sensitivity needs a longer
    /// deliberate swipe, looser sensitivity reacts earlier.
    public var swipeThreshold: Double {
        40.0 / sensitivityMultiplier
    }

    /// Maps a vertical drag starting at `startX` to an edge adjustment zone.
    public func edgeSide(forStartX startX: Double, viewWidth: Double) -> GestureEdgeSide? {
        guard viewWidth > 0 else { return nil }
        let edge = viewWidth * clampedEdgeZoneFraction
        if startX <= edge { return .left }
        if startX >= viewWidth - edge { return .right }
        return nil
    }

    /// Maps a normalized horizontal double-tap position to its action.
    public func doubleTapAction(normalizedX: Double) -> GestureDoubleTapAction {
        guard doubleTapSeekEnabled else { return .none }
        let x = min(1.0, max(0.0, normalizedX))
        let zone = clampedDoubleTapZoneFraction
        if x < zone { return .seekBack }
        if x > 1.0 - zone { return .seekForward }
        return .toggleAspect
    }

    /// Resolves the signed seek delta for a double-tap action.
    public func seekDelta(
        for action: GestureDoubleTapAction,
        seekBackSeconds: Int,
        seekForwardSeconds: Int
    ) -> Double? {
        switch action {
        case .seekBack: return -Double(max(1, seekBackSeconds))
        case .seekForward: return Double(max(1, seekForwardSeconds))
        case .toggleAspect, .none: return nil
        }
    }
}

// MARK: - Swipe-down-to-mini arbitration (W7)
//
// Pure decision policy shared by every full-screen player so swipe-down-to-mini
// never fights the gestures those players already own: bottom scrub, edge
// brightness/volume, hold-for-speed and horizontal swipe navigation. This is
// decision vocabulary only — recognizers, animation and state changes stay in
// the view layer. Intended call sites:
//
// - TOS: the shared swipe-down modifier (or `TOSSwipeNavigationOverlay`'s pan)
//   queries `.tracking` on change and `.ended` on release, with fractions
//   measured inside the player surface (on the watch page: the player frame,
//   mirroring `verticalActivationHeight`, so comment scrolling never reaches
//   this policy) and `startLocationXFraction` set because edge drags are on.
// - AVPlayer: `PlayerSwipeGestureOverlay`'s pan coordinator queries `.tracking`
//   on `.changed` and `.ended` on `.ended` with `velocityY` from
//   `velocity(in:)` (0 while tracking), `startLocationXFraction: nil` (no edge
//   adjustment on that surface) and `isScrubbing` from the progress slider.
// - Shorts: query only inside the caller's top-zone gate; the bottom-scrub
//   default below still protects the native bottom controls.
//
// Priority, highest first: bottom scrub zone / active scrub, hold-for-speed,
// edge brightness/volume strip, horizontal-dominant navigation, swipe-down.
// `isLandscapeFullScreen` / `isWatchPageLayout` are deliberately NOT vetoes
// (roadmap §1: swipe-down works in landscape fullscreen and the iPad watch
// page — the view layer uses those flags for its scale animation); callers
// measuring fractions against the window instead of the player surface pass
// `bottomScrubZoneStartFraction`.

/// Lifecycle phase of the drag being arbitrated. `.tracking` never dismisses
/// (it only reports follow-the-finger progress); `.ended` is the only phase
/// that can return `.dismiss`; `.cancelled` always springs back.
public enum SwipeDownPhase: Equatable, Sendable {
    case tracking
    case ended
    case cancelled
}

/// Everything the swipe-down decision needs, in points / points-per-second /
/// unit fractions so the policy stays UIKit-free. `translationY` and
/// `velocityY` are positive downward (UIKit pan convention);
/// `startLocationYFraction` is 0 at the surface top and 1 at its bottom.
public struct SwipeDownInput: Equatable, Sendable {
    public let translationX: Double
    public let translationY: Double
    public let velocityY: Double
    public let startLocationYFraction: Double
    /// Horizontal start as a unit fraction of surface width. `nil` means the
    /// surface has no edge brightness/volume drags, so no edge strip is
    /// reserved from swipe-down (e.g. AVPlayer); pass it on TOS.
    public let startLocationXFraction: Double?
    /// Height of the surface the fractions were measured in. Only validates
    /// the fractions (must be finite and > 0); travel distances stay absolute.
    public let surfaceHeight: Double
    /// Overrides the default bottom-scrub boundary (see
    /// `SwipeDownIntent.bottomScrubZoneStartFraction`) for callers measuring
    /// fractions against the window on the watch page.
    public let bottomScrubZoneStartFraction: Double?
    public let isLandscapeFullScreen: Bool
    public let isWatchPageLayout: Bool
    /// The caller is already scrubbing (progress slider owns the touch).
    public let isScrubbing: Bool
    /// Hold-for-speed is currently active and owns the touch.
    public let isHoldForSpeedActive: Bool
    public let isEnabled: Bool
    /// Reduce Motion: no follow-the-finger tracking, threshold-only dismissal.
    public let reduceMotion: Bool

    public init(
        translationX: Double,
        translationY: Double,
        velocityY: Double = 0,
        startLocationYFraction: Double,
        startLocationXFraction: Double? = nil,
        surfaceHeight: Double,
        bottomScrubZoneStartFraction: Double? = nil,
        isLandscapeFullScreen: Bool = false,
        isWatchPageLayout: Bool = false,
        isScrubbing: Bool = false,
        isHoldForSpeedActive: Bool = false,
        isEnabled: Bool = true,
        reduceMotion: Bool = false
    ) {
        self.translationX = translationX
        self.translationY = translationY
        self.velocityY = velocityY
        self.startLocationYFraction = startLocationYFraction
        self.startLocationXFraction = startLocationXFraction
        self.surfaceHeight = surfaceHeight
        self.bottomScrubZoneStartFraction = bottomScrubZoneStartFraction
        self.isLandscapeFullScreen = isLandscapeFullScreen
        self.isWatchPageLayout = isWatchPageLayout
        self.isScrubbing = isScrubbing
        self.isHoldForSpeedActive = isHoldForSpeedActive
        self.isEnabled = isEnabled
        self.reduceMotion = reduceMotion
    }
}

/// Who owns a gesture touch, for view layers that want the arbitration answer
/// without evaluating swipe-down progress.
public enum GestureArbitrationWinner: Equatable, Sendable {
    case none
    case scrub
    case holdForSpeed
    case edgeAdjustment(GestureEdgeSide)
    case horizontalNavigation
    case swipeDown
}

/// Swipe-down-to-mini decision. All thresholds are inclusive (`>=`), matching
/// the roadmap's "≥ 90pt / ≥ 800pt/s" wording.
public enum SwipeDownIntent: Equatable, Sendable {
    /// Not a swipe-down: competing gesture owns the touch, or sub-threshold /
    /// ambiguous travel — the view springs back with no state change.
    case ignore
    /// Follow-the-finger progress, clamped to 0...1 over
    /// `trackingDistance` points of downward travel (tracking phase only).
    case track(progress: Double)
    /// Release past the distance or velocity threshold (ended phase only).
    case dismiss

    /// Downward travel at release that minimizes (roadmap §1).
    public static let dismissDistance: Double = 90
    /// Downward velocity at release that minimizes even below
    /// `dismissDistance` (the minimum-distance and dominance guards below
    /// still apply, so a jitter tap with spiked velocity cannot dismiss).
    public static let dismissVelocity: Double = 800
    /// Downward travel over which `.track` progress reaches 1.
    public static let trackingDistance: Double = 220
    /// Downward travel before any swipe-down intent is recognized.
    public static let minimumDistance: Double = 12
    /// Vertical-dominance guard: `translationY >= ratio * abs(translationX)`.
    public static let verticalDominanceRatio: Double = 2
    /// Fraction above which a touch starts in the bottom scrub zone. Mirrors
    /// `TOSSwipeNavigationOverlay.verticalActivationFraction` (0.75): touches
    /// at exactly 0.75 are still eligible, anything below them is scrub's.
    public static let bottomScrubZoneStartFraction: Double = 0.75

    /// Follow-the-finger progress for a downward translation, clamped 0...1.
    public static func trackProgress(translationY: Double) -> Double {
        guard translationY.isFinite else { return 0 }
        return min(1, max(0, translationY / trackingDistance))
    }

    /// Strict vertical-dominance ratio only (no minimum distance): downward
    /// and `translationY >= verticalDominanceRatio * abs(translationX)`.
    public static func isVerticalDominant(translationX: Double, translationY: Double) -> Bool {
        translationY > 0 && translationY >= verticalDominanceRatio * abs(translationX)
    }

    /// Horizontal dominance as the existing swipe-navigation overlays apply
    /// it: `abs(translationX) > abs(translationY)`.
    public static func isHorizontalDominant(translationX: Double, translationY: Double) -> Bool {
        abs(translationX) > abs(translationY)
    }

    /// Fraction form of `GesturePolicy.edgeSide(forStartX:viewWidth:)`, using
    /// the policy's clamped edge fraction; boundaries are inclusive and an
    /// absent/out-of-range fraction reserves no strip.
    public static func edgeSide(
        forStartLocationXFraction fraction: Double?,
        policy: GesturePolicy = GesturePolicy()
    ) -> GestureEdgeSide? {
        guard let fraction, (0...1).contains(fraction) else { return nil }
        let edge = policy.clampedEdgeZoneFraction
        if fraction <= edge { return .left }
        if fraction >= 1 - edge { return .right }
        return nil
    }

    /// True when the touch belongs to scrubbing: the caller is already
    /// scrubbing, or it started below the bottom-scrub boundary (the input's
    /// override, else `bottomScrubZoneStartFraction`; boundary is eligible).
    public static func isInBottomScrubZone(_ input: SwipeDownInput) -> Bool {
        if input.isScrubbing { return true }
        let start = input.bottomScrubZoneStartFraction ?? bottomScrubZoneStartFraction
        return input.startLocationYFraction > start
    }

    /// The pure swipe-down decision for one drag sample. Non-finite values,
    /// a non-positive surface, out-of-range fractions, a disabled policy,
    /// scrub/hold ownership, an edge strip start, sub-minimum or
    /// horizontally-dominant travel all yield `.ignore`; `.tracking` can only
    /// yield `.track`/`.ignore` and `.ended` only `.dismiss`/`.ignore`.
    public static func evaluate(
        _ input: SwipeDownInput,
        phase: SwipeDownPhase,
        policy: GesturePolicy = GesturePolicy()
    ) -> SwipeDownIntent {
        guard input.isEnabled, phase != .cancelled else { return .ignore }
        guard input.translationX.isFinite, input.translationY.isFinite,
            input.velocityY.isFinite, input.surfaceHeight.isFinite, input.surfaceHeight > 0,
            (0...1).contains(input.startLocationYFraction),
            input.startLocationXFraction.map { (0...1).contains($0) } ?? true,
            input.bottomScrubZoneStartFraction.map { $0.isFinite && (0...1).contains($0) } ?? true
        else { return .ignore }
        guard !isInBottomScrubZone(input), !input.isHoldForSpeedActive else { return .ignore }
        guard edgeSide(forStartLocationXFraction: input.startLocationXFraction, policy: policy) == nil
        else { return .ignore }
        guard input.translationY >= minimumDistance,
            isVerticalDominant(translationX: input.translationX, translationY: input.translationY)
        else { return .ignore }
        switch phase {
        case .tracking:
            return input.reduceMotion
                ? .ignore
                : .track(progress: trackProgress(translationY: input.translationY))
        case .ended:
            let pastDistance = input.translationY >= dismissDistance
            let pastVelocity = input.velocityY >= dismissVelocity
            return pastDistance || pastVelocity ? .dismiss : .ignore
        case .cancelled:
            return .ignore
        }
    }

    /// Convenience for the recognizer's changed phase.
    public static func trackingIntent(
        for input: SwipeDownInput,
        policy: GesturePolicy = GesturePolicy()
    ) -> SwipeDownIntent {
        evaluate(input, phase: .tracking, policy: policy)
    }

    /// Convenience for the recognizer's ended phase (pass velocity 0 for
    /// SwiftUI `DragGesture`, which exposes none, or on cancellation the
    /// caller should use phase `.cancelled` instead).
    public static func releaseIntent(
        for input: SwipeDownInput,
        policy: GesturePolicy = GesturePolicy()
    ) -> SwipeDownIntent {
        evaluate(input, phase: .ended, policy: policy)
    }

    /// Arbitration winner for a touch, highest priority first: scrub
    /// (bottom zone or active scrub), hold-for-speed, edge adjustment,
    /// horizontal navigation, swipe-down; `.none` while travel is
    /// sub-threshold or between the 1x horizontal and 2x vertical dominance
    /// rules (ambiguous — the view keeps waiting / springs back). This
    /// answers "must swipe-down yield, and to whom"; routing the winning
    /// gesture itself stays with the existing overlays.
    public static func priorityWinner(
        for input: SwipeDownInput,
        policy: GesturePolicy = GesturePolicy()
    ) -> GestureArbitrationWinner {
        guard input.isEnabled else { return .none }
        if isInBottomScrubZone(input) { return .scrub }
        if input.isHoldForSpeedActive { return .holdForSpeed }
        if let side = edgeSide(forStartLocationXFraction: input.startLocationXFraction, policy: policy) {
            return .edgeAdjustment(side)
        }
        if isHorizontalDominant(translationX: input.translationX, translationY: input.translationY) {
            return .horizontalNavigation
        }
        if input.translationY >= minimumDistance,
            isVerticalDominant(translationX: input.translationX, translationY: input.translationY)
        {
            return .swipeDown
        }
        return .none
    }
}

/// Readable alias for call sites that think in decisions rather than intents.
public typealias SwipeDownDecision = SwipeDownIntent

extension GesturePolicy {
    /// Settings-driven swipe-down decision: the policy's clamped edge zone
    /// decides which start strips belong to brightness/volume on this surface.
    public func swipeDownIntent(for input: SwipeDownInput, phase: SwipeDownPhase) -> SwipeDownIntent {
        SwipeDownIntent.evaluate(input, phase: phase, policy: self)
    }

    /// Settings-driven arbitration winner (see `SwipeDownIntent.priorityWinner`).
    public func swipeDownPriorityWinner(for input: SwipeDownInput) -> GestureArbitrationWinner {
        SwipeDownIntent.priorityWinner(for: input, policy: self)
    }
}
