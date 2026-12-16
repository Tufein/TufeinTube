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
