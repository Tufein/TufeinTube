import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - GestureSwipeDownIntentTests (W7 gesture-policy)
//
// Decision table for the pure swipe-down-to-mini arbitration policy. All
// thresholds are inclusive; the view layer owns recognizers and animation.

@Suite("GesturePolicy SwipeDownIntent (W7)")
struct GestureSwipeDownIntentTests {

    private func input(
        translationX: Double = 0,
        translationY: Double,
        velocityY: Double = 0,
        startLocationYFraction: Double = 0.5,
        startLocationXFraction: Double? = nil,
        surfaceHeight: Double = 800,
        bottomScrubZoneStartFraction: Double? = nil,
        isLandscapeFullScreen: Bool = false,
        isWatchPageLayout: Bool = false,
        isScrubbing: Bool = false,
        isHoldForSpeedActive: Bool = false,
        isEnabled: Bool = true,
        reduceMotion: Bool = false
    ) -> SwipeDownInput {
        SwipeDownInput(
            translationX: translationX,
            translationY: translationY,
            velocityY: velocityY,
            startLocationYFraction: startLocationYFraction,
            startLocationXFraction: startLocationXFraction,
            surfaceHeight: surfaceHeight,
            bottomScrubZoneStartFraction: bottomScrubZoneStartFraction,
            isLandscapeFullScreen: isLandscapeFullScreen,
            isWatchPageLayout: isWatchPageLayout,
            isScrubbing: isScrubbing,
            isHoldForSpeedActive: isHoldForSpeedActive,
            isEnabled: isEnabled,
            reduceMotion: reduceMotion
        )
    }

    @Test("Roadmap constants are pinned")
    func constants() {
        #expect(SwipeDownIntent.dismissDistance == 90)
        #expect(SwipeDownIntent.dismissVelocity == 800)
        #expect(SwipeDownIntent.trackingDistance == 220)
        #expect(SwipeDownIntent.minimumDistance == 12)
        #expect(SwipeDownIntent.verticalDominanceRatio == 2)
        #expect(SwipeDownIntent.bottomScrubZoneStartFraction == 0.75)
    }

    @Test("Tracking follows the finger with progress over 220pt, clamped 0...1")
    func trackingProgress() {
        #expect(SwipeDownIntent.trackingIntent(for: input(translationY: 110)) == .track(progress: 0.5))
        #expect(SwipeDownIntent.trackingIntent(for: input(translationY: 220)) == .track(progress: 1))
        #expect(SwipeDownIntent.trackingIntent(for: input(translationY: 500)) == .track(progress: 1))
        #expect(SwipeDownIntent.trackingIntent(for: input(translationY: 12)) == .track(progress: 12.0 / 220.0))
        #expect(SwipeDownIntent.trackProgress(translationY: -30) == 0)
        #expect(SwipeDownIntent.trackProgress(translationY: 55) == 0.25)
    }

    @Test("Tracking never dismisses; sub-minimum and upward travel are ignored")
    func trackingNeverDismisses() {
        // Past both release thresholds, still only tracking while dragging.
        let intent = SwipeDownIntent.trackingIntent(for: input(translationY: 200, velocityY: 2000))
        #expect(intent == .track(progress: 200.0 / 220.0))
        #expect(SwipeDownIntent.trackingIntent(for: input(translationY: 11.9)) == .ignore)
        #expect(SwipeDownIntent.trackingIntent(for: input(translationY: 0)) == .ignore)
        #expect(SwipeDownIntent.trackingIntent(for: input(translationY: -100)) == .ignore)
    }

    @Test("Release dismisses at >= 90pt translation")
    func releaseDistanceThreshold() {
        #expect(SwipeDownIntent.releaseIntent(for: input(translationY: 90)) == .dismiss)
        #expect(SwipeDownIntent.releaseIntent(for: input(translationY: 300)) == .dismiss)
        #expect(SwipeDownIntent.releaseIntent(for: input(translationY: 89.9)) == .ignore)
        #expect(SwipeDownIntent.releaseIntent(for: input(translationY: 89.9, velocityY: 0)) == .ignore)
    }

    @Test("Release dismisses on velocity alone, above the minimum-distance guard")
    func releaseVelocityOnly() {
        #expect(SwipeDownIntent.releaseIntent(for: input(translationY: 30, velocityY: 800)) == .dismiss)
        #expect(SwipeDownIntent.releaseIntent(for: input(translationY: 30, velocityY: 799.9)) == .ignore)
        #expect(SwipeDownIntent.releaseIntent(for: input(translationY: 30, velocityY: -900)) == .ignore)
        // Velocity uses the same inclusive 12pt minimum as distance.
        #expect(SwipeDownIntent.releaseIntent(for: input(translationY: 12, velocityY: 800)) == .dismiss)
        #expect(SwipeDownIntent.releaseIntent(for: input(translationY: 11.9, velocityY: 5000)) == .ignore)
    }

    @Test("Vertical dominance requires |dy| >= 2x|dx| in both phases")
    func verticalDominanceGuard() {
        #expect(
            SwipeDownIntent.trackingIntent(for: input(translationX: 20, translationY: 40))
                == .track(progress: 40.0 / 220.0))
        #expect(
            SwipeDownIntent.trackingIntent(for: input(translationX: -20, translationY: 40))
                == .track(progress: 40.0 / 220.0))
        #expect(SwipeDownIntent.trackingIntent(for: input(translationX: 21, translationY: 40)) == .ignore)
        // High downward velocity cannot override a horizontal-dominant drag.
        #expect(
            SwipeDownIntent.releaseIntent(for: input(translationX: 100, translationY: 50, velocityY: 2000)) == .ignore)
        #expect(
            SwipeDownIntent.releaseIntent(for: input(translationX: 100, translationY: 80, velocityY: 2000)) == .ignore)
    }

    @Test("Cancelled drags always spring back, whatever the travel or velocity")
    func cancelledDrag() {
        let drag = input(translationY: 200, velocityY: 2000)
        #expect(SwipeDownIntent.evaluate(drag, phase: .cancelled) == .ignore)
    }

    @Test("Bottom scrub zone wins: fraction > 0.75, boundary 0.75 stays eligible")
    func bottomScrubZone() {
        #expect(
            SwipeDownIntent.trackingIntent(for: input(translationY: 110, startLocationYFraction: 0.75))
                == .track(progress: 0.5))
        #expect(
            SwipeDownIntent.trackingIntent(for: input(translationY: 110, startLocationYFraction: 0.7501)) == .ignore)
        #expect(
            SwipeDownIntent.releaseIntent(for: input(translationY: 200, velocityY: 2000, startLocationYFraction: 0.95))
                == .ignore)
        // An already-active scrub owns the touch anywhere on the surface.
        #expect(SwipeDownIntent.releaseIntent(for: input(translationY: 200, isScrubbing: true)) == .ignore)
        #expect(SwipeDownIntent.isInBottomScrubZone(input(translationY: 0, startLocationYFraction: 0.75)) == false)
        #expect(SwipeDownIntent.isInBottomScrubZone(input(translationY: 0, startLocationYFraction: 0.76)) == true)
        #expect(SwipeDownIntent.isInBottomScrubZone(input(translationY: 0, isScrubbing: true)) == true)
    }

    @Test("Watch-page callers can lower the scrub boundary to the player frame")
    func customScrubBoundary() {
        let atBoundary = input(translationY: 110, startLocationYFraction: 0.4, bottomScrubZoneStartFraction: 0.4)
        let belowPlayer = input(translationY: 110, startLocationYFraction: 0.41, bottomScrubZoneStartFraction: 0.4)
        #expect(SwipeDownIntent.trackingIntent(for: atBoundary) == .track(progress: 0.5))
        #expect(SwipeDownIntent.trackingIntent(for: belowPlayer) == .ignore)
    }

    @Test("Edge strips win for brightness/volume when the surface reserves them")
    func edgeZonesWin() {
        // Default 20% strips, boundaries inclusive like GesturePolicy.edgeSide.
        #expect(SwipeDownIntent.trackingIntent(for: input(translationY: 110, startLocationXFraction: 0.2)) == .ignore)
        #expect(
            SwipeDownIntent.trackingIntent(for: input(translationY: 110, startLocationXFraction: 0.2001))
                == .track(progress: 0.5))
        #expect(SwipeDownIntent.trackingIntent(for: input(translationY: 110, startLocationXFraction: 0.8)) == .ignore)
        #expect(
            SwipeDownIntent.trackingIntent(for: input(translationY: 110, startLocationXFraction: 0.7999))
                == .track(progress: 0.5))
        #expect(SwipeDownIntent.releaseIntent(for: input(translationY: 200, startLocationXFraction: 0.05)) == .ignore)
        // No X fraction supplied (e.g. AVPlayer): no strip is reserved.
        #expect(
            SwipeDownIntent.trackingIntent(for: input(translationY: 110, startLocationXFraction: nil))
                == .track(progress: 0.5))
        // Fraction form agrees with the existing point-based edgeSide.
        let policy = GesturePolicy(edgeZoneFraction: 0.2)
        #expect(policy.edgeSide(forStartX: 80, viewWidth: 400) == .left)
        #expect(SwipeDownIntent.edgeSide(forStartLocationXFraction: 0.2, policy: policy) == .left)
        #expect(SwipeDownIntent.edgeSide(forStartLocationXFraction: 0.9, policy: policy) == .right)
        #expect(SwipeDownIntent.edgeSide(forStartLocationXFraction: 0.5, policy: policy) == nil)
        #expect(SwipeDownIntent.edgeSide(forStartLocationXFraction: nil, policy: policy) == nil)
    }

    @Test("Settings-driven policy widens the reserved edge strips")
    func edgeZoneFollowsSettingsPolicy() {
        let drag = input(translationY: 200, startLocationXFraction: 0.25)
        // Default 20% strips: 0.25 is centre, swipe-down proceeds.
        #expect(SwipeDownIntent.releaseIntent(for: drag) == .dismiss)
        // A 30% settings edge zone reserves 0.25 for brightness/volume.
        let wide = GesturePolicy(edgeZoneFraction: 0.3)
        #expect(wide.swipeDownIntent(for: drag, phase: .ended) == .ignore)
        #expect(wide.swipeDownPriorityWinner(for: drag) == .edgeAdjustment(.left))
        // Over-wide settings clamp like the existing policy (0.45 cap).
        let clamped = GesturePolicy(edgeZoneFraction: 0.9)
        #expect(
            clamped.swipeDownIntent(for: input(translationY: 200, startLocationXFraction: 0.4), phase: .ended)
                == .ignore)
    }

    @Test("Hold-for-speed and disabled policy suppress swipe-down")
    func holdAndDisabled() {
        #expect(SwipeDownIntent.releaseIntent(for: input(translationY: 200, isHoldForSpeedActive: true)) == .ignore)
        #expect(SwipeDownIntent.releaseIntent(for: input(translationY: 200, isEnabled: false)) == .ignore)
        #expect(SwipeDownIntent.trackingIntent(for: input(translationY: 110, isEnabled: false)) == .ignore)
    }

    @Test("Landscape fullscreen and watch-page layout never veto swipe-down")
    func landscapeAndWatchPage() {
        #expect(SwipeDownIntent.releaseIntent(for: input(translationY: 120, isLandscapeFullScreen: true)) == .dismiss)
        #expect(
            SwipeDownIntent.trackingIntent(for: input(translationY: 110, isWatchPageLayout: true))
                == .track(progress: 0.5))
        let both = input(translationY: 30, velocityY: 900, isLandscapeFullScreen: true, isWatchPageLayout: true)
        #expect(SwipeDownIntent.releaseIntent(for: both) == .dismiss)
    }

    @Test("Reduce Motion: no tracking, threshold-only dismissal")
    func reduceMotion() {
        #expect(SwipeDownIntent.trackingIntent(for: input(translationY: 110, reduceMotion: true)) == .ignore)
        #expect(SwipeDownIntent.releaseIntent(for: input(translationY: 110, reduceMotion: true)) == .dismiss)
        #expect(
            SwipeDownIntent.releaseIntent(for: input(translationY: 30, velocityY: 900, reduceMotion: true)) == .dismiss)
        #expect(SwipeDownIntent.releaseIntent(for: input(translationY: 30, reduceMotion: true)) == .ignore)
    }

    @Test("Degenerate surfaces and non-finite or out-of-range inputs are ignored")
    func invalidInputs() {
        #expect(SwipeDownIntent.trackingIntent(for: input(translationY: 110, surfaceHeight: 0)) == .ignore)
        #expect(SwipeDownIntent.trackingIntent(for: input(translationY: 110, surfaceHeight: -100)) == .ignore)
        #expect(SwipeDownIntent.trackingIntent(for: input(translationY: 110, surfaceHeight: .infinity)) == .ignore)
        #expect(SwipeDownIntent.trackingIntent(for: input(translationY: .nan)) == .ignore)
        #expect(SwipeDownIntent.trackingIntent(for: input(translationX: .nan, translationY: 110)) == .ignore)
        #expect(SwipeDownIntent.releaseIntent(for: input(translationY: 30, velocityY: .infinity)) == .ignore)
        #expect(SwipeDownIntent.trackingIntent(for: input(translationY: 110, startLocationYFraction: -0.1)) == .ignore)
        #expect(SwipeDownIntent.trackingIntent(for: input(translationY: 110, startLocationYFraction: 1.1)) == .ignore)
        #expect(SwipeDownIntent.trackingIntent(for: input(translationY: 110, startLocationXFraction: 1.2)) == .ignore)
        let badBoundary = input(translationY: 110, bottomScrubZoneStartFraction: 1.5)
        #expect(SwipeDownIntent.trackingIntent(for: badBoundary) == .ignore)
    }

    @Test("Tiny positive surfaces keep absolute travel; only the fraction matters")
    func tinySurface() {
        #expect(
            SwipeDownIntent.trackingIntent(for: input(translationY: 110, surfaceHeight: 1)) == .track(progress: 0.5))
        #expect(
            SwipeDownIntent.releaseIntent(for: input(translationY: 30, velocityY: 900, surfaceHeight: 44)) == .dismiss)
        // The 0.75 fraction boundary applies however small the surface is.
        let nearBottom = input(translationY: 110, startLocationYFraction: 0.9, surfaceHeight: 44)
        #expect(SwipeDownIntent.trackingIntent(for: nearBottom) == .ignore)
    }

    @Test("Dominance helpers match the existing overlays' rules")
    func dominanceHelpers() {
        #expect(SwipeDownIntent.isVerticalDominant(translationX: 20, translationY: 40))
        #expect(!SwipeDownIntent.isVerticalDominant(translationX: 21, translationY: 40))
        #expect(!SwipeDownIntent.isVerticalDominant(translationX: 0, translationY: -40))
        #expect(SwipeDownIntent.isHorizontalDominant(translationX: 50, translationY: 10))
        #expect(!SwipeDownIntent.isHorizontalDominant(translationX: 10, translationY: 50))
        #expect(!SwipeDownIntent.isHorizontalDominant(translationX: 20, translationY: 20))
    }

    @Test("Priority winner: scrub > hold > edge > horizontal > swipe-down > none")
    func priorityWinnerTable() {
        func winner(_ drag: SwipeDownInput) -> GestureArbitrationWinner {
            SwipeDownIntent.priorityWinner(for: drag)
        }
        #expect(winner(input(translationY: 200, startLocationYFraction: 0.9)) == .scrub)
        #expect(winner(input(translationY: 200, isScrubbing: true)) == .scrub)
        #expect(winner(input(translationY: 200, isScrubbing: true, isHoldForSpeedActive: true)) == .scrub)
        #expect(winner(input(translationY: 200, isHoldForSpeedActive: true)) == .holdForSpeed)
        #expect(
            winner(input(translationY: 200, startLocationXFraction: 0.1, isHoldForSpeedActive: true)) == .holdForSpeed)
        #expect(winner(input(translationY: 200, startLocationXFraction: 0.1)) == .edgeAdjustment(.left))
        #expect(winner(input(translationY: 200, startLocationXFraction: 0.9)) == .edgeAdjustment(.right))
        // Edge ownership outranks horizontal navigation for swipe-down arbitration.
        #expect(
            winner(input(translationX: 60, translationY: 10, startLocationXFraction: 0.1)) == .edgeAdjustment(.left))
        #expect(winner(input(translationX: 60, translationY: 10)) == .horizontalNavigation)
        #expect(winner(input(translationY: 50)) == .swipeDown)
        // Between the 1x horizontal and 2x vertical rules: nobody owns it yet.
        #expect(winner(input(translationX: 15, translationY: 20)) == .none)
        #expect(winner(input(translationY: 5)) == .none)
        #expect(winner(input(translationY: 200, isEnabled: false)) == .none)
    }

    @Test("Full decision table across phases for a centre downward drag")
    func decisionTable() {
        let cases: [(SwipeDownInput, SwipeDownPhase, SwipeDownIntent)] = [
            (input(translationY: 5), .tracking, .ignore),
            (input(translationY: 55), .tracking, .track(progress: 0.25)),
            (input(translationY: 55), .ended, .ignore),
            (input(translationY: 55, velocityY: 900), .ended, .dismiss),
            (input(translationY: 110), .tracking, .track(progress: 0.5)),
            (input(translationY: 110), .ended, .dismiss),
            (input(translationY: 110), .cancelled, .ignore),
            (input(translationX: 60, translationY: 110), .ended, .ignore),
            (input(translationY: 110, startLocationYFraction: 0.9), .ended, .ignore),
            (input(translationY: 110, startLocationXFraction: 0.05), .ended, .ignore),
        ]
        for (drag, phase, expected) in cases {
            #expect(SwipeDownIntent.evaluate(drag, phase: phase) == expected)
        }
    }
}
