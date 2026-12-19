import Foundation
import Testing

@testable import SmartTubeIOS

// MARK: - SwipeDownToMiniTests (W7 §1)
//
// Pure threshold/velocity/zone decisions behind SwipeDownToMiniModifier —
// no live gesture, no sleeps. XCUI proof (swipe → mini-player visible,
// small swipe → stays fullscreen) lives in the qa-ui-swipe UI tests.

@Suite("SwipeDownToMini decisions")
struct SwipeDownToMiniTests {

    private func approx(_ lhs: CGFloat, _ rhs: CGFloat) -> Bool { abs(lhs - rhs) < 0.0001 }

    // MARK: Spec constants

    @Test("thresholds match the W7 §1 binding spec")
    func specConstants() {
        #expect(approx(SwipeDownToMini.minimumDistance, 12))
        #expect(approx(SwipeDownToMini.distanceThreshold, 90))
        #expect(approx(SwipeDownToMini.velocityThreshold, 800))
        #expect(approx(SwipeDownToMini.progressFullDistance, 220))
        #expect(approx(SwipeDownToMini.minimumScale, 0.92))
        #expect(approx(SwipeDownToMini.maximumCornerRadius, 16))
        #expect(approx(SwipeDownToMini.horizontalDominanceRatio, 0.5))
        #expect(approx(SwipeDownToMini.defaultActivationFraction, 0.75))
        #expect(SwipeDownToMini.springResponse == 0.35)
        #expect(SwipeDownToMini.springDampingFraction == 0.85)
    }

    // MARK: Vertical intent

    @Test("clear downward drag has vertical intent")
    func verticalIntentDown() {
        #expect(SwipeDownToMini.hasVerticalIntent(translationX: 10, translationY: 100))
        #expect(SwipeDownToMini.hasVerticalIntent(translationX: 0, translationY: 120))
        #expect(SwipeDownToMini.hasVerticalIntent(translationX: -30, translationY: 100))
    }

    @Test("horizontal-dominant drags have no vertical intent (scrub/swipe-nav win)")
    func verticalIntentHorizontalIgnored() {
        #expect(!SwipeDownToMini.hasVerticalIntent(translationX: 100, translationY: 100))
        #expect(!SwipeDownToMini.hasVerticalIntent(translationX: 120, translationY: -40))
        #expect(!SwipeDownToMini.hasVerticalIntent(translationX: 46, translationY: 90))
    }

    @Test("vertical intent boundary |dx| == 0.5|dy| still counts as vertical")
    func verticalIntentBoundary() {
        #expect(SwipeDownToMini.hasVerticalIntent(translationX: 45, translationY: 90))
        #expect(SwipeDownToMini.hasVerticalIntent(translationX: -45, translationY: 90))
    }

    // MARK: Drag transform

    @Test("downward offset follows the finger, clamps upward drags to zero")
    func downwardOffset() {
        #expect(
            approx(SwipeDownToMini.downwardOffsetY(translationY: 80, hasVerticalIntent: true, reduceMotion: false), 80))
        #expect(
            approx(SwipeDownToMini.downwardOffsetY(translationY: -60, hasVerticalIntent: true, reduceMotion: false), 0))
        #expect(
            approx(SwipeDownToMini.downwardOffsetY(translationY: 80, hasVerticalIntent: false, reduceMotion: false), 0))
    }

    @Test("Reduce Motion disables offset, scale and corner radius (threshold-only)")
    func reduceMotionIdentity() {
        #expect(
            approx(SwipeDownToMini.downwardOffsetY(translationY: 200, hasVerticalIntent: true, reduceMotion: true), 0))
        #expect(approx(SwipeDownToMini.scale(downwardY: 220, reduceMotion: true), 1))
        #expect(approx(SwipeDownToMini.cornerRadius(downwardY: 220, reduceMotion: true), 0))
    }

    @Test("progress interpolates 0...1 over 220pt and clamps")
    func progress() {
        #expect(approx(SwipeDownToMini.progress(downwardY: 0), 0))
        #expect(approx(SwipeDownToMini.progress(downwardY: 110), 0.5))
        #expect(approx(SwipeDownToMini.progress(downwardY: 220), 1))
        #expect(approx(SwipeDownToMini.progress(downwardY: 440), 1))
        #expect(approx(SwipeDownToMini.progress(downwardY: -10), 0))
    }

    @Test("scale interpolates 1 → 0.92 and corner radius 0 → 16 by progress")
    func scaleAndRadius() {
        #expect(approx(SwipeDownToMini.scale(downwardY: 0, reduceMotion: false), 1))
        #expect(approx(SwipeDownToMini.scale(downwardY: 110, reduceMotion: false), 0.96))
        #expect(approx(SwipeDownToMini.scale(downwardY: 220, reduceMotion: false), 0.92))
        #expect(approx(SwipeDownToMini.scale(downwardY: 900, reduceMotion: false), 0.92))
        #expect(approx(SwipeDownToMini.cornerRadius(downwardY: 0, reduceMotion: false), 0))
        #expect(approx(SwipeDownToMini.cornerRadius(downwardY: 110, reduceMotion: false), 8))
        #expect(approx(SwipeDownToMini.cornerRadius(downwardY: 220, reduceMotion: false), 16))
        #expect(approx(SwipeDownToMini.cornerRadius(downwardY: 900, reduceMotion: false), 16))
    }

    // MARK: Release threshold / velocity

    @Test("minimizes at ≥90pt translation, springs back below")
    func distanceThreshold() {
        #expect(SwipeDownToMini.shouldMinimize(translationX: 0, translationY: 90, velocityY: 0))
        #expect(SwipeDownToMini.shouldMinimize(translationX: 5, translationY: 200, velocityY: 0))
        #expect(!SwipeDownToMini.shouldMinimize(translationX: 0, translationY: 89, velocityY: 0))
        #expect(!SwipeDownToMini.shouldMinimize(translationX: 0, translationY: 0, velocityY: 0))
    }

    @Test("minimizes at ≥800pt/s downward velocity even below distance threshold")
    func velocityThreshold() {
        #expect(SwipeDownToMini.shouldMinimize(translationX: 0, translationY: 30, velocityY: 800))
        #expect(SwipeDownToMini.shouldMinimize(translationX: 0, translationY: 10, velocityY: 1200))
        #expect(!SwipeDownToMini.shouldMinimize(translationX: 0, translationY: 30, velocityY: 799))
    }

    @Test("upward flicks never minimize")
    func upwardNeverMinimizes() {
        #expect(!SwipeDownToMini.shouldMinimize(translationX: 0, translationY: -120, velocityY: -900))
        #expect(!SwipeDownToMini.shouldMinimize(translationX: 0, translationY: -5, velocityY: -800))
    }

    @Test("horizontal-dominant release never minimizes, however far/fast")
    func horizontalReleaseNeverMinimizes() {
        #expect(!SwipeDownToMini.shouldMinimize(translationX: 200, translationY: 150, velocityY: 900))
        #expect(!SwipeDownToMini.shouldMinimize(translationX: -180, translationY: 20, velocityY: 900))
    }

    // MARK: Start-zone arbitration

    @Test("fullscreen: middle-band starts above the bottom zone are eligible")
    func eligibleFullscreenMiddle() {
        let size = CGSize(width: 400, height: 800)
        #expect(
            SwipeDownToMini.isEligibleStart(
                startLocation: CGPoint(x: 200, y: 300), viewSize: size, activationHeight: nil, edgeZoneFraction: 0.2))
        #expect(
            SwipeDownToMini.isEligibleStart(
                startLocation: CGPoint(x: 200, y: 600), viewSize: size, activationHeight: nil, edgeZoneFraction: 0.2))
    }

    @Test("fullscreen: bottom control zone (below top 75%) stays YouTube's scrubber")
    func ineligibleBottomZone() {
        let size = CGSize(width: 400, height: 800)
        #expect(
            !SwipeDownToMini.isEligibleStart(
                startLocation: CGPoint(x: 200, y: 601), viewSize: size, activationHeight: nil, edgeZoneFraction: 0.2))
        #expect(
            !SwipeDownToMini.isEligibleStart(
                startLocation: CGPoint(x: 200, y: 780), viewSize: size, activationHeight: nil, edgeZoneFraction: 0.2))
    }

    @Test("outer edge strips stay brightness/volume")
    func ineligibleEdgeStrips() {
        let size = CGSize(width: 400, height: 800)
        #expect(
            !SwipeDownToMini.isEligibleStart(
                startLocation: CGPoint(x: 10, y: 200), viewSize: size, activationHeight: nil, edgeZoneFraction: 0.2))
        #expect(
            !SwipeDownToMini.isEligibleStart(
                startLocation: CGPoint(x: 80, y: 200), viewSize: size, activationHeight: nil, edgeZoneFraction: 0.2))
        #expect(
            !SwipeDownToMini.isEligibleStart(
                startLocation: CGPoint(x: 320, y: 200), viewSize: size, activationHeight: nil, edgeZoneFraction: 0.2))
        #expect(
            SwipeDownToMini.isEligibleStart(
                startLocation: CGPoint(x: 81, y: 200), viewSize: size, activationHeight: nil, edgeZoneFraction: 0.2))
        #expect(
            SwipeDownToMini.isEligibleStart(
                startLocation: CGPoint(x: 319, y: 200), viewSize: size, activationHeight: nil, edgeZoneFraction: 0.2))
    }

    @Test("watch page: only drags starting on the player frame are eligible")
    func eligibleWatchPagePlayerFrame() {
        let size = CGSize(width: 400, height: 800)
        let playerHeight = 225 as CGFloat  // 400 × 9/16
        #expect(
            SwipeDownToMini.isEligibleStart(
                startLocation: CGPoint(x: 200, y: 200), viewSize: size, activationHeight: playerHeight,
                edgeZoneFraction: 0.2))
        #expect(
            !SwipeDownToMini.isEligibleStart(
                startLocation: CGPoint(x: 200, y: 226), viewSize: size, activationHeight: playerHeight,
                edgeZoneFraction: 0.2))
        #expect(
            !SwipeDownToMini.isEligibleStart(
                startLocation: CGPoint(x: 200, y: 500), viewSize: size, activationHeight: playerHeight,
                edgeZoneFraction: 0.2))
    }

    @Test("custom edge fraction is honored; unusable size is never eligible")
    func eligibleCustomEdgeAndZeroSize() {
        let size = CGSize(width: 400, height: 800)
        #expect(
            !SwipeDownToMini.isEligibleStart(
                startLocation: CGPoint(x: 90, y: 200), viewSize: size, activationHeight: nil, edgeZoneFraction: 0.25))
        #expect(
            SwipeDownToMini.isEligibleStart(
                startLocation: CGPoint(x: 110, y: 200), viewSize: size, activationHeight: nil, edgeZoneFraction: 0.25))
        #expect(
            !SwipeDownToMini.isEligibleStart(
                startLocation: CGPoint(x: 200, y: 200), viewSize: .zero, activationHeight: nil, edgeZoneFraction: 0.2))
    }

    // MARK: Composed release decision

    @Test("composed: eligible drag past threshold minimizes")
    func composedMinimizes() {
        let size = CGSize(width: 400, height: 800)
        #expect(
            SwipeDownToMini.shouldMinimizeOnRelease(
                SwipeDownToMini.Release(
                    translationX: 4, translationY: 120, velocityY: 0,
                    startLocation: CGPoint(x: 200, y: 250), viewSize: size,
                    activationHeight: nil, edgeZoneFraction: 0.2)))
        #expect(
            SwipeDownToMini.shouldMinimizeOnRelease(
                SwipeDownToMini.Release(
                    translationX: 4, translationY: 40, velocityY: 900,
                    startLocation: CGPoint(x: 200, y: 250), viewSize: size,
                    activationHeight: nil, edgeZoneFraction: 0.2)))
    }

    @Test("composed: ineligible starts and small eligible drags spring back")
    func composedSpringsBack() {
        let size = CGSize(width: 400, height: 800)
        // Bottom-zone start: YouTube's scrubber keeps the touch.
        #expect(
            !SwipeDownToMini.shouldMinimizeOnRelease(
                SwipeDownToMini.Release(
                    translationX: 0, translationY: 300, velocityY: 1000,
                    startLocation: CGPoint(x: 200, y: 700), viewSize: size,
                    activationHeight: nil, edgeZoneFraction: 0.2)))
        // Edge start: brightness/volume keeps the touch.
        #expect(
            !SwipeDownToMini.shouldMinimizeOnRelease(
                SwipeDownToMini.Release(
                    translationX: 0, translationY: 300, velocityY: 1000,
                    startLocation: CGPoint(x: 20, y: 200), viewSize: size,
                    activationHeight: nil, edgeZoneFraction: 0.2)))
        // Watch-page comments area: scrolling keeps the touch.
        #expect(
            !SwipeDownToMini.shouldMinimizeOnRelease(
                SwipeDownToMini.Release(
                    translationX: 0, translationY: 300, velocityY: 1000,
                    startLocation: CGPoint(x: 200, y: 400), viewSize: size,
                    activationHeight: 225, edgeZoneFraction: 0.2)))
        // Eligible but below both thresholds: spring back, no minimize.
        #expect(
            !SwipeDownToMini.shouldMinimizeOnRelease(
                SwipeDownToMini.Release(
                    translationX: 0, translationY: 89, velocityY: 799,
                    startLocation: CGPoint(x: 200, y: 250), viewSize: size,
                    activationHeight: nil, edgeZoneFraction: 0.2)))
    }
}
