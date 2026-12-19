import Foundation
import Testing

@testable import SmartTubeIOS

// MARK: - PlayerSwipeDownToMiniTests (W7 §1, AVPlayer copy)
//
// Pure threshold/progress helpers behind `swipeDownToMini(enabled:onMinimize:)`.
// The gesture delivery itself is covered by UI tests (swipe-down →
// mini-player visible; small swipe → player stays fullscreen).

@Suite("PlayerSwipeDownToMini (W7)")
struct PlayerSwipeDownToMiniTests {

    @Test("Release minimizes at ≥90pt translation or ≥800pt/s velocity, not below")
    func minimizeThresholds() {
        #expect(SwipeDownToMini.shouldMinimize(translationY: 90, velocityY: 0))
        #expect(SwipeDownToMini.shouldMinimize(translationY: 180, velocityY: 0))
        #expect(!SwipeDownToMini.shouldMinimize(translationY: 89, velocityY: 0))
        #expect(!SwipeDownToMini.shouldMinimize(translationY: 0, velocityY: 0))

        #expect(SwipeDownToMini.shouldMinimize(translationY: 40, velocityY: 800))
        #expect(!SwipeDownToMini.shouldMinimize(translationY: 40, velocityY: 799))
        #expect(!SwipeDownToMini.shouldMinimize(translationY: 40, velocityY: -800))
    }

    @Test("Only clear downward-dominant drags have vertical intent")
    func verticalIntent() {
        #expect(SwipeDownToMini.hasVerticalIntent(dx: 0, dy: 30))
        #expect(SwipeDownToMini.hasVerticalIntent(dx: 10, dy: 30))
        // Horizontal-dominant (vertical share well under 30% at dx=100, dy=20)
        #expect(!SwipeDownToMini.hasVerticalIntent(dx: 100, dy: 20))
        #expect(!SwipeDownToMini.hasVerticalIntent(dx: 40, dy: 30))
        // Upward and stationary drags never minimize
        #expect(!SwipeDownToMini.hasVerticalIntent(dx: 0, dy: -30))
        #expect(!SwipeDownToMini.hasVerticalIntent(dx: 0, dy: 0))
    }

    @Test("Progress clamps to 0...1 across the threshold")
    func progressClamp() {
        #expect(SwipeDownToMini.progress(translationY: -10) == 0)
        #expect(SwipeDownToMini.progress(translationY: 0) == 0)
        #expect(SwipeDownToMini.progress(translationY: 45) == 0.5)
        #expect(SwipeDownToMini.progress(translationY: 90) == 1)
        #expect(SwipeDownToMini.progress(translationY: 270) == 1)
    }

    @Test("Scale and corner radius interpolate, and vanish under Reduce Motion")
    func scaleAndCornerRadius() {
        #expect(SwipeDownToMini.scale(translationY: 0, reduceMotion: false) == 1)
        #expect(abs(SwipeDownToMini.scale(translationY: 90, reduceMotion: false) - 0.92) < 0.0001)
        #expect(abs(SwipeDownToMini.scale(translationY: 45, reduceMotion: false) - 0.96) < 0.0001)
        #expect(SwipeDownToMini.scale(translationY: 90, reduceMotion: true) == 1)

        #expect(SwipeDownToMini.cornerRadius(translationY: 0, reduceMotion: false) == 0)
        #expect(SwipeDownToMini.cornerRadius(translationY: 45, reduceMotion: false) == 8)
        #expect(SwipeDownToMini.cornerRadius(translationY: 90, reduceMotion: false) == 16)
        #expect(SwipeDownToMini.cornerRadius(translationY: 90, reduceMotion: true) == 0)
    }

    @Test("Effective offset follows only enabled, intended, non-Reduce-Motion drags")
    func effectiveOffset() {
        #expect(
            SwipeDownToMini.effectiveOffsetY(
                translationY: 60, hasVerticalIntent: true, enabled: true, reduceMotion: false) == 60)
        #expect(
            SwipeDownToMini.effectiveOffsetY(
                translationY: 60, hasVerticalIntent: true, enabled: false, reduceMotion: false) == 0)
        #expect(
            SwipeDownToMini.effectiveOffsetY(
                translationY: 60, hasVerticalIntent: false, enabled: true, reduceMotion: false) == 0)
        #expect(
            SwipeDownToMini.effectiveOffsetY(
                translationY: 60, hasVerticalIntent: true, enabled: true, reduceMotion: true) == 0)
        #expect(
            SwipeDownToMini.effectiveOffsetY(
                translationY: -60, hasVerticalIntent: true, enabled: true, reduceMotion: false) == 0)
    }

    @Test("Instantaneous velocity ignores too-small sample intervals")
    func instantVelocity() {
        #expect(SwipeDownToMini.instantVelocityY(from: 0, to: 80, elapsed: 0.1) == 800)
        #expect(SwipeDownToMini.instantVelocityY(from: 80, to: 0, elapsed: 0.1) == -800)
        #expect(SwipeDownToMini.instantVelocityY(from: 0, to: 80, elapsed: 0.001) == 0)
        #expect(SwipeDownToMini.instantVelocityY(from: 0, to: 80, elapsed: 0) == 0)
    }
}
