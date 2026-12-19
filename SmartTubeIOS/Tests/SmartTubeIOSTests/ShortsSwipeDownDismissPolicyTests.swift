import Foundation
import Testing

@testable import SmartTubeIOS

// MARK: - ShortsSwipeDownDismissPolicyTests (W7)
//
// Pure zone/threshold tests for the top-zone swipe-down dismiss in Shorts.
// The policy is the safety core of the feature: vertical paging (the
// dominant Shorts gesture) must be untouched unless a downward drag starts
// in the top zone AND reaches the higher dismiss threshold (90pt /
// 800pt/s). Sub-threshold top-zone drags and all drags starting elsewhere
// keep the legacy previous / load-more-at-start outcome.
//
// Container height 850 is used as the iPhone-like surface: 12% = 102pt,
// which sits inside the 64–128pt clamp.

@Suite("Shorts Swipe-Down Dismiss Policy")
struct ShortsSwipeDownDismissPolicyTests {

    private let height: CGFloat = 850

    // MARK: - Top zone

    @Test("Drag starting at the very top is in the zone")
    func topEdgeInZone() {
        #expect(ShortsSwipeDownDismissPolicy.isInTopZone(startY: 0, containerHeight: height))
    }

    @Test("Drag starting on the top bar (y=56) is in the zone")
    func topBarInZone() {
        #expect(ShortsSwipeDownDismissPolicy.isInTopZone(startY: 56, containerHeight: height))
    }

    @Test("12% boundary of an 850pt surface is inclusive")
    func boundaryInclusive() {
        #expect(ShortsSwipeDownDismissPolicy.isInTopZone(startY: 102, containerHeight: height))
        #expect(!ShortsSwipeDownDismissPolicy.isInTopZone(startY: 103, containerHeight: height))
    }

    @Test("Drag starting mid-screen is outside the zone")
    func midScreenOutsideZone() {
        #expect(!ShortsSwipeDownDismissPolicy.isInTopZone(startY: 400, containerHeight: height))
    }

    @Test("Negative start Y is outside the zone")
    func negativeStartOutsideZone() {
        #expect(!ShortsSwipeDownDismissPolicy.isInTopZone(startY: -10, containerHeight: height))
    }

    @Test("Zone height clamps to 64pt minimum on short surfaces")
    func minClamp() {
        // 12% of 400 = 48 → clamped up to 64.
        #expect(ShortsSwipeDownDismissPolicy.topZoneHeight(containerHeight: 400) == 64)
        #expect(ShortsSwipeDownDismissPolicy.isInTopZone(startY: 64, containerHeight: 400))
        #expect(!ShortsSwipeDownDismissPolicy.isInTopZone(startY: 65, containerHeight: 400))
    }

    @Test("Zone height clamps to 128pt maximum on tall surfaces")
    func maxClamp() {
        // 12% of 2000 = 240 → clamped down to 128.
        #expect(ShortsSwipeDownDismissPolicy.topZoneHeight(containerHeight: 2000) == 128)
        #expect(ShortsSwipeDownDismissPolicy.isInTopZone(startY: 128, containerHeight: 2000))
        #expect(!ShortsSwipeDownDismissPolicy.isInTopZone(startY: 129, containerHeight: 2000))
    }

    @Test("Degenerate container height falls back to the minimum zone")
    func degenerateHeight() {
        #expect(ShortsSwipeDownDismissPolicy.topZoneHeight(containerHeight: 0) == 64)
        #expect(ShortsSwipeDownDismissPolicy.isInTopZone(startY: 50, containerHeight: 0))
        #expect(!ShortsSwipeDownDismissPolicy.isInTopZone(startY: 100, containerHeight: 0))
    }

    // MARK: - Translation threshold (90pt, inclusive)

    @Test("Top-zone drag of exactly 90pt dismisses")
    func exactTranslationDismisses() {
        #expect(
            ShortsSwipeDownDismissPolicy.shouldDismiss(
                startY: 20, translationY: 90, translationX: 0, velocityY: 0,
                containerHeight: height))
    }

    @Test("Top-zone drag of 89pt does not dismiss (legacy paging applies)")
    func belowTranslationDoesNotDismiss() {
        #expect(
            !ShortsSwipeDownDismissPolicy.shouldDismiss(
                startY: 20, translationY: 89, translationX: 0, velocityY: 0,
                containerHeight: height))
    }

    @Test("Long top-zone drag dismisses")
    func longDragDismisses() {
        #expect(
            ShortsSwipeDownDismissPolicy.shouldDismiss(
                startY: 20, translationY: 240, translationX: 10, velocityY: 0,
                containerHeight: height))
    }

    // MARK: - Velocity threshold (800pt/s, inclusive)

    @Test("Fast downward flick from the top zone dismisses by velocity")
    func velocityDismisses() {
        #expect(
            ShortsSwipeDownDismissPolicy.shouldDismiss(
                startY: 20, translationY: 50, translationX: 0, velocityY: 800,
                containerHeight: height))
    }

    @Test("Velocity just below 800pt/s with short drag does not dismiss")
    func belowVelocityDoesNotDismiss() {
        #expect(
            !ShortsSwipeDownDismissPolicy.shouldDismiss(
                startY: 20, translationY: 50, translationX: 0, velocityY: 799,
                containerHeight: height))
    }

    @Test("Upward velocity never dismisses a downward drag on its own")
    func upwardVelocityTranslationStillCounts() {
        // Translation alone past 90pt dismisses regardless of velocity sign…
        #expect(
            ShortsSwipeDownDismissPolicy.shouldDismiss(
                startY: 20, translationY: 120, translationX: 0, velocityY: -900,
                containerHeight: height))
        // …but a negative velocity cannot substitute for translation.
        #expect(
            !ShortsSwipeDownDismissPolicy.shouldDismiss(
                startY: 20, translationY: 50, translationX: 0, velocityY: -900,
                containerHeight: height))
    }

    // MARK: - Direction / dominance

    @Test("Upward drag from the top zone never dismisses")
    func upwardNeverDismisses() {
        #expect(
            !ShortsSwipeDownDismissPolicy.shouldDismiss(
                startY: 20, translationY: -150, translationX: 0, velocityY: -1000,
                containerHeight: height))
    }

    @Test("Horizontal-dominant drag from the top zone does not dismiss")
    func horizontalDominantDoesNotDismiss() {
        #expect(
            !ShortsSwipeDownDismissPolicy.shouldDismiss(
                startY: 20, translationY: 100, translationX: 100, velocityY: 0,
                containerHeight: height))
        #expect(
            !ShortsSwipeDownDismissPolicy.shouldDismiss(
                startY: 20, translationY: 100, translationX: 200, velocityY: 1000,
                containerHeight: height))
    }

    @Test("Zero translation does not dismiss even at high velocity")
    func zeroTranslationDoesNotDismiss() {
        #expect(
            !ShortsSwipeDownDismissPolicy.shouldDismiss(
                startY: 20, translationY: 0, translationX: 0, velocityY: 1000,
                containerHeight: height))
    }

    // MARK: - Paging safety: drags outside the zone are untouched

    @Test("Strong drag starting below the zone never dismisses (paging untouched)")
    func belowZoneNeverDismisses() {
        #expect(
            !ShortsSwipeDownDismissPolicy.shouldDismiss(
                startY: 300, translationY: 300, translationX: 0, velocityY: 1500,
                containerHeight: height))
    }

    @Test("Drag starting just below the zone does not dismiss")
    func justBelowZoneDoesNotDismiss() {
        #expect(
            !ShortsSwipeDownDismissPolicy.shouldDismiss(
                startY: 103, translationY: 200, translationX: 0, velocityY: 0,
                containerHeight: height))
    }

    // MARK: - Interactive follow scale

    @Test("No scale at rest or for upward follow")
    func scaleResting() {
        #expect(ShortsSwipeDownDismissPolicy.followScale(translationY: 0, reduceMotion: false) == 1)
        #expect(ShortsSwipeDownDismissPolicy.followScale(translationY: -50, reduceMotion: false) == 1)
    }

    @Test("Scale shrinks subtly with downward follow, clamped at 0.92")
    func scaleShrinksAndClamps() {
        #expect(
            ShortsSwipeDownDismissPolicy.followScale(translationY: 150, reduceMotion: false) == 0.96)
        #expect(
            ShortsSwipeDownDismissPolicy.followScale(translationY: 300, reduceMotion: false) == 0.92)
        #expect(
            ShortsSwipeDownDismissPolicy.followScale(translationY: 600, reduceMotion: false) == 0.92)
    }

    @Test("Reduce Motion disables the scale entirely")
    func scaleReduceMotion() {
        #expect(ShortsSwipeDownDismissPolicy.followScale(translationY: 300, reduceMotion: true) == 1)
        #expect(ShortsSwipeDownDismissPolicy.followScale(translationY: 1000, reduceMotion: true) == 1)
    }
}
