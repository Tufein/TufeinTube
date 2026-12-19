import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - PopupStartDecisionTests (W8 pop-up-first gate)
//
// W8 (TUFEIN-W8-ROADMAP §1): swipe-down past the W7 thresholds
// (>=90pt or >=800pt/s, with the same intent/zone arbitration) attempts
// the Picture-in-Picture pop-up first; the in-app mini-player is only
// the fallback when PiP cannot start.
//
// API note (honest base state): as of this worktree's base there is NO
// `PopupStartDecision` type in SmartTubeIOSCore yet — it is owned by the
// parallel gesture-policy2 agent (`SmartTubeIOSCore/GesturePolicy.swift`)
// and must not be invented here. What CAN be pinned now is the existing
// public Core gate that any such decision must consume:
// `SwipeDownIntent.releaseIntent(...) == .dismiss` is the ONLY release
// outcome that may attempt a PiP start. Every other outcome — `.ignore`
// from sub-threshold travel or a competing-gesture veto, `.track` while
// still dragging, and cancelled drags — must not start the pop-up (and
// must not minimize either: the player springs back). The PiP-availability
// half of the decision ("no controller/source", simulator-unsupported)
// is AVKit state, not Core policy, so it stays with the view layer and
// its UI tests; when `PopupStartDecision` merges, replace
// `attemptsPopupStart` below with that API and keep this table's rows.
//
// This file intentionally does not re-pin the per-parameter W7 matrix
// (GestureSwipeDownIntentTests owns it); it pins the W8 mapping from
// that matrix onto start-vs-no-start.

@Suite("PopupStartDecision gate via SwipeDownIntent (W8)")
struct PopupStartDecisionTests {

    private func input(
        translationX: Double = 0,
        translationY: Double,
        velocityY: Double = 0,
        startLocationYFraction: Double = 0.5,
        startLocationXFraction: Double? = nil,
        surfaceHeight: Double = 800,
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
            isScrubbing: isScrubbing,
            isHoldForSpeedActive: isHoldForSpeedActive,
            isEnabled: isEnabled,
            reduceMotion: reduceMotion
        )
    }

    /// The W8 mapping under test: only a release `.dismiss` may attempt
    /// the PiP pop-up start (mini-player is the view layer's fallback
    /// when that attempt cannot start, not a Core outcome).
    private func attemptsPopupStart(_ drag: SwipeDownInput, phase: SwipeDownPhase = .ended) -> Bool {
        SwipeDownIntent.evaluate(drag, phase: phase) == .dismiss
    }

    @Test("Start: release at or past the W7 distance/velocity thresholds attempts the pop-up")
    func startOnDismiss() {
        // Inclusive thresholds shared with W7 (roadmap §1: same thresholds).
        #expect(SwipeDownIntent.dismissDistance == 90)
        #expect(SwipeDownIntent.dismissVelocity == 800)
        #expect(attemptsPopupStart(input(translationY: 90)))
        #expect(attemptsPopupStart(input(translationY: 300)))
        #expect(attemptsPopupStart(input(translationY: 30, velocityY: 800)))
        #expect(attemptsPopupStart(input(translationY: 12, velocityY: 800)))
        // Landscape fullscreen / watch-page layout are not vetoes (W7 §1).
        #expect(
            attemptsPopupStart(
                SwipeDownInput(
                    translationX: 0, translationY: 120, startLocationYFraction: 0.5,
                    surfaceHeight: 800, isLandscapeFullScreen: true, isWatchPageLayout: true)))
        // Reduce Motion suppresses tracking, not the release decision.
        #expect(attemptsPopupStart(input(translationY: 30, velocityY: 900, reduceMotion: true)))
    }

    @Test("No-start (sub-threshold): below 90pt and below 800pt/s never starts the pop-up")
    func noStartSubThreshold() {
        #expect(!attemptsPopupStart(input(translationY: 89.9)))
        #expect(!attemptsPopupStart(input(translationY: 89.9, velocityY: 799.9)))
        #expect(!attemptsPopupStart(input(translationY: 30, velocityY: 799.9)))
        #expect(!attemptsPopupStart(input(translationY: 11.9, velocityY: 5000)))
        #expect(!attemptsPopupStart(input(translationY: 0)))
    }

    @Test("No-start (not a release): tracking and cancelled drags never start, whatever the travel")
    func noStartUnlessEnded() {
        // Past both thresholds, still only tracking while the finger is down.
        #expect(!attemptsPopupStart(input(translationY: 300, velocityY: 2000), phase: .tracking))
        #expect(SwipeDownIntent.evaluate(input(translationY: 110), phase: .tracking) != .ignore)
        #expect(!attemptsPopupStart(input(translationY: 300, velocityY: 2000), phase: .cancelled))
    }

    @Test("No-start (competing gesture owns the touch): scrub, hold, edge strip and horizontal nav veto")
    func noStartCompetingGestures() {
        #expect(!attemptsPopupStart(input(translationY: 300, startLocationYFraction: 0.9)))
        #expect(!attemptsPopupStart(input(translationY: 300, isScrubbing: true)))
        #expect(!attemptsPopupStart(input(translationY: 300, isHoldForSpeedActive: true)))
        // TOS reserves edge strips via an X fraction; AVPlayer passes nil.
        #expect(!attemptsPopupStart(input(translationY: 300, startLocationXFraction: 0.05)))
        #expect(!attemptsPopupStart(input(translationX: 100, translationY: 50, velocityY: 2000)))
    }

    @Test("No-start (disabled or degenerate input): no pop-up attempt from an invalid drag")
    func noStartInvalidInputs() {
        #expect(!attemptsPopupStart(input(translationY: 300, isEnabled: false)))
        #expect(!attemptsPopupStart(input(translationY: 300, surfaceHeight: 0)))
        #expect(!attemptsPopupStart(input(translationY: .nan)))
        #expect(!attemptsPopupStart(input(translationY: 300, startLocationYFraction: 1.1)))
    }

    @Test("Arbitration winner is not a start signal: .swipeDown at 50pt still waits for release thresholds")
    func winnerIsNotStart() {
        // Vertical intent exists (winner .swipeDown) but neither release
        // threshold is met — a pop-up decision keyed on the winner alone
        // would start too early. W8 starts only on release `.dismiss`.
        let drag = input(translationY: 50)
        #expect(SwipeDownIntent.priorityWinner(for: drag) == .swipeDown)
        #expect(!attemptsPopupStart(drag))
        // And .track progress is likewise not a start signal.
        #expect(SwipeDownIntent.trackingIntent(for: input(translationY: 110)) != .dismiss)
    }
}
