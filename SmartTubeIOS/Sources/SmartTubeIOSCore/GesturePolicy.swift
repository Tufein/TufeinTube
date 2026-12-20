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

// MARK: - Popup-start arbitration (W8)
//
// Pure pop-up-vs-fallback decision shared by TOS and AVPlayer so a granted
// swipe-down release behaves identically on both surfaces: PiP pop-up first,
// in-app mini-player only when PiP really cannot start (roadmap §1). This is
// decision vocabulary only — starting PiP, minimizing and logging stay in
// the view layer. Intended call sites:
//
// - TOS: `SwipeDownToMiniModifier.onEnded` (via `TOSPlayerView`'s
//   `swipeDownToMini`, currently calling `onMinimize()` directly) routes its
//   granted release through here and starts the existing prepared
//   controller (`TOSPlayerViewModel+PictureInPicture`) on `.startPiP`.
// - AVPlayer: the swipe-down release in `PlayerView+Lifecycle` /
//   `PlayerView+TopBar` routes through here and calls
//   `pipController.startPictureInPicture()` on `.startPiP`.
//
// The caller first obtains the swipe intent with the existing W7 policy
// (`SwipeDownIntent.releaseIntent(for:policy:)` or the modifier's release
// check) and passes that result in unchanged — thresholds are not
// re-decided here. Only `.dismiss` can start a pop-up or fall back;
// `.ignore` / `.track` yield `.none` (spring back, no state change),
// whatever the PiP facts are.
//
// Fallback precedence when several facts block PiP (first match wins, so
// the single fallback log line names the most fundamental blocker):
// unsupported platform, disabled by setting, already active, no usable
// controller, no ready player item.

/// Why PiP cannot start, for the one fallback log line at the call site.
public enum PopupStartFallbackReason: Equatable, Sendable {
    /// Platform cannot do PiP (`isPictureInPictureSupported()` is false,
    /// e.g. simulator, tvOS): falling back is the expected behaviour there.
    case unsupportedPlatform
    /// PiP is turned off in settings (`AppSettings.pipEnabled` is false).
    case disabledBySetting
    /// PiP is already active (or starting): starting it again must stay a
    /// no-op, so the release falls back instead of double-starting.
    case alreadyActive
    /// No usable controller: none exists yet, or the existing controller
    /// cannot start right now (`isPictureInPicturePossible` is false).
    case noController
    /// The player has no ready item/source for PiP to move.
    case noItem
}

/// Everything the pop-up decision needs, as plain facts the call site reads
/// off its own controller, player and settings — no AVKit types cross into
/// Core. `intent` is a `SwipeDownIntent` already evaluated by the caller.
public struct PopupStartInput: Equatable, Sendable {
    /// Swipe-down intent already granted by the W7 policy.
    public let intent: SwipeDownIntent
    /// A PiP controller exists (TOS prepared controller / AVPlayer
    /// `pipController`).
    public let hasController: Bool
    /// The controller reports it can start now
    /// (`isPictureInPicturePossible`).
    public let canStartPictureInPicture: Bool
    /// The player has a ready item/source PiP can move.
    public let isPlayerItemReady: Bool
    /// `AppSettings.pipEnabled`.
    public let isPiPEnabled: Bool
    /// PiP is already active; callers that also treat "starting" as active
    /// (e.g. TOS `isActiveOrStarting`) fold that in here.
    public let isPiPAlreadyActive: Bool
    /// Platform supports PiP (`isPictureInPictureSupported()`).
    public let isPiPSupportedOnPlatform: Bool

    public init(
        intent: SwipeDownIntent,
        hasController: Bool,
        canStartPictureInPicture: Bool,
        isPlayerItemReady: Bool,
        isPiPEnabled: Bool,
        isPiPAlreadyActive: Bool,
        isPiPSupportedOnPlatform: Bool
    ) {
        self.intent = intent
        self.hasController = hasController
        self.canStartPictureInPicture = canStartPictureInPicture
        self.isPlayerItemReady = isPlayerItemReady
        self.isPiPEnabled = isPiPEnabled
        self.isPiPAlreadyActive = isPiPAlreadyActive
        self.isPiPSupportedOnPlatform = isPiPSupportedOnPlatform
    }
}

/// Pop-up-vs-fallback decision for one swipe-down release.
public enum PopupStartDecision: Equatable, Sendable {
    /// Intent was not `.dismiss`: no-op — spring back, no state change.
    case none
    /// Start the PiP pop-up via the surface's existing controller.
    case startPiP
    /// PiP cannot start; fall back to the existing minimize-to-mini, logging
    /// `reason` in one line.
    case fallBackToMini(reason: PopupStartFallbackReason)

    /// The pure pop-up decision for one release. A non-`.dismiss` intent is
    /// always `.none`; otherwise PiP starts only when the platform supports
    /// it, the setting allows it, it is not already active, a usable
    /// controller exists and the player item is ready. Any blocker yields
    /// `.fallBackToMini` with the highest-precedence reason (see the
    /// section header).
    public static func evaluate(_ input: PopupStartInput) -> PopupStartDecision {
        guard input.intent == .dismiss else { return .none }
        guard input.isPiPSupportedOnPlatform else {
            return .fallBackToMini(reason: .unsupportedPlatform)
        }
        guard input.isPiPEnabled else {
            return .fallBackToMini(reason: .disabledBySetting)
        }
        guard !input.isPiPAlreadyActive else {
            return .fallBackToMini(reason: .alreadyActive)
        }
        guard input.hasController, input.canStartPictureInPicture else {
            return .fallBackToMini(reason: .noController)
        }
        guard input.isPlayerItemReady else {
            return .fallBackToMini(reason: .noItem)
        }
        return .startPiP
    }
}

// MARK: - Popup release → go Home (W9)
//
// Pure composition on top of `PopupStartDecision` (unchanged): a successful
// swipe-down release — PiP pop-up started, or mini fallback shown — yields
// exactly one go-Home navigation; anything else yields none. "Exactly once
// by construction": the action is a single enum value whose navigating cases
// carry one `.goHome` (see `homeNavigation`), never a list or count, and
// re-evaluating the same input always yields that same value. The consumer
// still evaluates once per physical release and acts on the value once.
//
// Intended consumer wiring (roadmap §1):
//
// - TOS: the swipe-down release handler (`SwipeDownToMiniModifier.onEnded`
//   via `TOSPlayerView`'s `swipeDownToMini`) evaluates the W7 intent on
//   `.ended`, builds a `PopupStartInput` from the prepared controller /
//   settings / item, then calls `PopupReleaseAction.evaluateRelease` once.
//   `.openPopupThenGoHome` starts the existing prepared controller
//   (`TOSPlayerViewModel+PictureInPicture`), `minimize()`s to mini, then
//   posts the single Home navigation (shared `PopupHomeNavigator`, existing
//   `smartTubeOpenSection` Home route). `.miniFallbackThenGoHome` logs the
//   reason in one line, `minimize()`s, then the same single navigation.
// - AVPlayer: the release handler in `PlayerView+Lifecycle` /
//   `PlayerView+TopBar` does the same, starting
//   `pipController.startPictureInPicture()` on `.openPopupThenGoHome`.
// - `.none`: spring back only — no state change, no navigation. The tracking
//   phase never evaluates this policy, restore/close paths never evaluate
//   it, and Shorts (top-zone dismiss) does not route through it, so none of
//   those can navigate Home.

/// Navigation half of a popup release: at most one `.goHome` per release.
public enum PopupHomeNavigation: Equatable, Sendable {
    case none
    case goHome
}

/// What a granted swipe-down release must do next, go-Home included. Both
/// navigating cases mean "show the pop-up/mini, then select the Home tab
/// once"; `.none` means spring back with no navigation.
public enum PopupReleaseAction: Equatable, Sendable {
    /// No pop-up, no mini, no navigation (intent was not `.dismiss`).
    case none
    /// Start the PiP pop-up, minimize to mini, then go Home once.
    case openPopupThenGoHome
    /// PiP cannot start: minimize to mini (logging `reason` once), then go
    /// Home once.
    case miniFallbackThenGoHome(reason: PopupStartFallbackReason)

    /// Maps an existing pop-up decision onto its release action: both
    /// `.startPiP` and every `.fallBackToMini(reason:)` navigate Home
    /// exactly once; `.none` never navigates.
    public init(decision: PopupStartDecision) {
        switch decision {
        case .none:
            self = .none
        case .startPiP:
            self = .openPopupThenGoHome
        case .fallBackToMini(let reason):
            self = .miniFallbackThenGoHome(reason: reason)
        }
    }

    /// The pure release decision for one swipe-down release: W8's
    /// `PopupStartDecision.evaluate` composed with the go-Home mapping.
    public static func evaluateRelease(_ input: PopupStartInput) -> PopupReleaseAction {
        PopupReleaseAction(decision: PopupStartDecision.evaluate(input))
    }

    /// The single navigation this action performs: `.goHome` for both
    /// navigating cases, `.none` otherwise.
    public var homeNavigation: PopupHomeNavigation {
        switch self {
        case .none:
            return .none
        case .openPopupThenGoHome, .miniFallbackThenGoHome:
            return .goHome
        }
    }

    /// Whether acting on this release selects the Home tab (once).
    public var navigatesHome: Bool {
        homeNavigation == .goHome
    }
}

extension PopupStartDecision {
    /// This decision as a release action (see `PopupReleaseAction`).
    public var releaseAction: PopupReleaseAction {
        PopupReleaseAction(decision: self)
    }
}

// MARK: - Pinch-to-zoom (W15)
//
// Pure zoom/pan policy shared by the TOS (WKWebView) and AVPlayer surfaces
// (roadmap §1): the view layers own the recognizers and apply the transform;
// this type owns the one scale band, the one zoomed threshold and the pan
// clamping so both players zoom identically. Default scale is 1.0, which is
// exactly the pre-W15 behaviour — the whole frame visible, nothing cropped —
// until the user actively pinches. At scale 1 the pan clamp always yields
// `.zero`, so no offset can survive an unzoomed state.
//
// Offset convention: `clampOffset` works in viewport points. The caller
// passes the already-zoomed content size (`viewportSize * scale`) and the
// desired centre-relative translation; the result is clamped per axis to
// ±(zoomed − viewport)/2, i.e. the zoomed content's edges never move inside
// the viewport edges (no gap can open between content and viewport edge).
// TOS applies the result as a CSS `translate(x, y) scale(s)` about the
// centre, whose translation is in unscaled viewport points; AVPlayer applies
// the equivalent CATransform about the layer centre.

/// Pinch-zoom scale band and pan clamping shared by TOS and AVPlayer.
public enum PinchZoomPolicy {
    /// Maximum pinch magnification.
    public static let maxScale: Double = 4.0
    /// Scale with no zoom applied — the W14 default (whole frame visible).
    public static let resetScale: Double = 1.0
    /// Scales at or below this count as unzoomed: pan stays inert,
    /// double-tap keeps its existing meaning, and swipe-down-to-mini stays
    /// enabled. The TOS JS mirrors this value literally (it cannot import
    /// Swift); `TOSPinchZoomTests` pins the mirror.
    public static let zoomThreshold: Double = 1.001

    /// Clamps a raw pinch scale into `resetScale...maxScale`. Non-finite
    /// input (NaN, ±∞) resets to `resetScale` rather than clamping to an
    /// endpoint, so a broken magnification sample lands on the safe
    /// whole-frame state instead of a stuck 4×.
    public static func clampScale(_ scale: Double) -> Double {
        guard scale.isFinite else { return resetScale }
        return min(maxScale, max(resetScale, scale))
    }

    /// Whether `scale` counts as zoomed (strictly above `zoomThreshold`).
    /// Clamps through `clampScale` semantics first: non-finite input is
    /// unzoomed, exactly like `clampScale`.
    public static func isZoomed(_ scale: Double) -> Bool {
        clampScale(scale) > zoomThreshold
    }

    /// Clamps a desired pan offset so the zoomed content never moves past
    /// the viewport edges. Per axis the bound is
    /// `max(0, (zoomed − viewport) / 2)`; when the zoomed size equals the
    /// viewport (scale 1) the bound is 0 and the result is `.zero`, and an
    /// axis whose zoomed size does not exceed the viewport never pans.
    /// Any non-positive or non-finite dimension, or a non-finite offset,
    /// yields `.zero` (whole-frame state) rather than a partial clamp.
    public static func clampOffset(
        _ offset: CGPoint,
        zoomedSize: CGSize,
        viewportSize: CGSize
    ) -> CGPoint {
        guard offset.x.isFinite, offset.y.isFinite,
            zoomedSize.width.isFinite, zoomedSize.height.isFinite,
            viewportSize.width.isFinite, viewportSize.height.isFinite,
            zoomedSize.width > 0, zoomedSize.height > 0,
            viewportSize.width > 0, viewportSize.height > 0
        else { return .zero }
        let maxX = max(0, (zoomedSize.width - viewportSize.width) / 2)
        let maxY = max(0, (zoomedSize.height - viewportSize.height) / 2)
        return CGPoint(
            x: min(maxX, max(-maxX, offset.x)),
            y: min(maxY, max(-maxY, offset.y)))
    }
}
