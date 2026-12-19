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
        #expect(AVPlayerSwipeDownToMini.shouldMinimize(translationY: 90, velocityY: 0))
        #expect(AVPlayerSwipeDownToMini.shouldMinimize(translationY: 180, velocityY: 0))
        #expect(!AVPlayerSwipeDownToMini.shouldMinimize(translationY: 89, velocityY: 0))
        #expect(!AVPlayerSwipeDownToMini.shouldMinimize(translationY: 0, velocityY: 0))

        #expect(AVPlayerSwipeDownToMini.shouldMinimize(translationY: 40, velocityY: 800))
        #expect(!AVPlayerSwipeDownToMini.shouldMinimize(translationY: 40, velocityY: 799))
        #expect(!AVPlayerSwipeDownToMini.shouldMinimize(translationY: 40, velocityY: -800))
    }

    @Test("Only clear downward-dominant drags have vertical intent")
    func verticalIntent() {
        #expect(AVPlayerSwipeDownToMini.hasVerticalIntent(dx: 0, dy: 30))
        #expect(AVPlayerSwipeDownToMini.hasVerticalIntent(dx: 10, dy: 30))
        // Horizontal-dominant (vertical share well under 30% at dx=100, dy=20)
        #expect(!AVPlayerSwipeDownToMini.hasVerticalIntent(dx: 100, dy: 20))
        #expect(!AVPlayerSwipeDownToMini.hasVerticalIntent(dx: 40, dy: 30))
        // Upward and stationary drags never minimize
        #expect(!AVPlayerSwipeDownToMini.hasVerticalIntent(dx: 0, dy: -30))
        #expect(!AVPlayerSwipeDownToMini.hasVerticalIntent(dx: 0, dy: 0))
    }

    @Test("Progress clamps to 0...1 across the threshold")
    func progressClamp() {
        #expect(AVPlayerSwipeDownToMini.progress(translationY: -10) == 0)
        #expect(AVPlayerSwipeDownToMini.progress(translationY: 0) == 0)
        #expect(AVPlayerSwipeDownToMini.progress(translationY: 45) == 0.5)
        #expect(AVPlayerSwipeDownToMini.progress(translationY: 90) == 1)
        #expect(AVPlayerSwipeDownToMini.progress(translationY: 270) == 1)
    }

    @Test("Scale and corner radius interpolate, and vanish under Reduce Motion")
    func scaleAndCornerRadius() {
        #expect(AVPlayerSwipeDownToMini.scale(translationY: 0, reduceMotion: false) == 1)
        #expect(abs(AVPlayerSwipeDownToMini.scale(translationY: 90, reduceMotion: false) - 0.92) < 0.0001)
        #expect(abs(AVPlayerSwipeDownToMini.scale(translationY: 45, reduceMotion: false) - 0.96) < 0.0001)
        #expect(AVPlayerSwipeDownToMini.scale(translationY: 90, reduceMotion: true) == 1)

        #expect(AVPlayerSwipeDownToMini.cornerRadius(translationY: 0, reduceMotion: false) == 0)
        #expect(AVPlayerSwipeDownToMini.cornerRadius(translationY: 45, reduceMotion: false) == 8)
        #expect(AVPlayerSwipeDownToMini.cornerRadius(translationY: 90, reduceMotion: false) == 16)
        #expect(AVPlayerSwipeDownToMini.cornerRadius(translationY: 90, reduceMotion: true) == 0)
    }

    @Test("Effective offset follows only enabled, intended, non-Reduce-Motion drags")
    func effectiveOffset() {
        #expect(
            AVPlayerSwipeDownToMini.effectiveOffsetY(
                translationY: 60, hasVerticalIntent: true, enabled: true, reduceMotion: false) == 60)
        #expect(
            AVPlayerSwipeDownToMini.effectiveOffsetY(
                translationY: 60, hasVerticalIntent: true, enabled: false, reduceMotion: false) == 0)
        #expect(
            AVPlayerSwipeDownToMini.effectiveOffsetY(
                translationY: 60, hasVerticalIntent: false, enabled: true, reduceMotion: false) == 0)
        #expect(
            AVPlayerSwipeDownToMini.effectiveOffsetY(
                translationY: 60, hasVerticalIntent: true, enabled: true, reduceMotion: true) == 0)
        #expect(
            AVPlayerSwipeDownToMini.effectiveOffsetY(
                translationY: -60, hasVerticalIntent: true, enabled: true, reduceMotion: false) == 0)
    }

    @Test("Instantaneous velocity ignores too-small sample intervals")
    func instantVelocity() {
        #expect(AVPlayerSwipeDownToMini.instantVelocityY(from: 0, to: 80, elapsed: 0.1) == 800)
        #expect(AVPlayerSwipeDownToMini.instantVelocityY(from: 80, to: 0, elapsed: 0.1) == -800)
        #expect(AVPlayerSwipeDownToMini.instantVelocityY(from: 0, to: 80, elapsed: 0.001) == 0)
        #expect(AVPlayerSwipeDownToMini.instantVelocityY(from: 0, to: 80, elapsed: 0) == 0)
    }
}
