import Foundation
import Testing

@testable import SmartTubeIOS

// MARK: - MiniPlayerSwipeGestureTests (W7)
//
// Pure threshold/decision coverage for the mini-player bar swipe: up expands,
// down closes, below threshold springs back (.none = no state change), and
// horizontal-dominant drags never trigger a vertical action. The helper lives
// outside `#if os(iOS)` so these tests also run on macOS package builds.

@Suite("MiniPlayerSwipe gestures (W7)")
struct MiniPlayerSwipeGestureTests {

    @Test("Thresholds are pinned to the W7 spec (60pt / 600pt/s)")
    func thresholdsPinned() {
        #expect(MiniPlayerSwipe.translationThreshold == 60)
        #expect(MiniPlayerSwipe.velocityThreshold == 600)
    }

    @Test("Translation at or past 60pt commits expand (up) / close (down)")
    func translationThresholdCommits() {
        #expect(MiniPlayerSwipe.action(translationWidth: 0, translationHeight: -60, velocityY: 0) == .expand)
        #expect(MiniPlayerSwipe.action(translationWidth: 0, translationHeight: -120, velocityY: 0) == .expand)
        #expect(MiniPlayerSwipe.action(translationWidth: 0, translationHeight: 60, velocityY: 0) == .close)
        #expect(MiniPlayerSwipe.action(translationWidth: 0, translationHeight: 120, velocityY: 0) == .close)
    }

    @Test("Below translation and velocity thresholds springs back with no action")
    func belowThresholdIsNone() {
        #expect(MiniPlayerSwipe.action(translationWidth: 0, translationHeight: -59, velocityY: 0) == .none)
        #expect(MiniPlayerSwipe.action(translationWidth: 0, translationHeight: 59, velocityY: 0) == .none)
        #expect(MiniPlayerSwipe.action(translationWidth: 0, translationHeight: 0, velocityY: 0) == .none)
        #expect(MiniPlayerSwipe.action(translationWidth: 0, translationHeight: -59, velocityY: -599) == .none)
        #expect(MiniPlayerSwipe.action(translationWidth: 0, translationHeight: 59, velocityY: 599) == .none)
    }

    @Test("Velocity at or past 600pt/s commits even below the translation threshold")
    func velocityThresholdCommits() {
        #expect(MiniPlayerSwipe.action(translationWidth: 0, translationHeight: -20, velocityY: -600) == .expand)
        #expect(MiniPlayerSwipe.action(translationWidth: 0, translationHeight: -20, velocityY: -900) == .expand)
        #expect(MiniPlayerSwipe.action(translationWidth: 0, translationHeight: 20, velocityY: 600) == .close)
        #expect(MiniPlayerSwipe.action(translationWidth: 0, translationHeight: 20, velocityY: 900) == .close)
    }

    @Test("Horizontal-dominant drags never trigger vertical actions")
    func horizontalDominanceGuard() {
        // Past every vertical threshold, but horizontal component wins.
        #expect(MiniPlayerSwipe.action(translationWidth: 100, translationHeight: -80, velocityY: -900) == .none)
        #expect(MiniPlayerSwipe.action(translationWidth: -100, translationHeight: 80, velocityY: 900) == .none)
        #expect(MiniPlayerSwipe.action(translationWidth: 101, translationHeight: -100, velocityY: 0) == .none)
        // Equal components are not vertical-dominant (strict >).
        #expect(MiniPlayerSwipe.action(translationWidth: 70, translationHeight: -70, velocityY: -900) == .none)
    }

    @Test("Clear vertical intent with minor horizontal drift still commits")
    func verticalWithMinorDriftCommits() {
        #expect(MiniPlayerSwipe.action(translationWidth: 10, translationHeight: -70, velocityY: 0) == .expand)
        #expect(MiniPlayerSwipe.action(translationWidth: -69, translationHeight: -70, velocityY: 0) == .expand)
        #expect(MiniPlayerSwipe.action(translationWidth: 69, translationHeight: 70, velocityY: 0) == .close)
    }

    @Test("isVerticalDominant mirrors the action guard")
    func verticalDominantHelper() {
        #expect(MiniPlayerSwipe.isVerticalDominant(translationWidth: 0, translationHeight: -10))
        #expect(MiniPlayerSwipe.isVerticalDominant(translationWidth: 9, translationHeight: 10))
        #expect(!MiniPlayerSwipe.isVerticalDominant(translationWidth: 10, translationHeight: -10))
        #expect(!MiniPlayerSwipe.isVerticalDominant(translationWidth: 11, translationHeight: 10))
        #expect(!MiniPlayerSwipe.isVerticalDominant(translationWidth: 0, translationHeight: 0))
    }

    @Test("Non-finite inputs never commit an action")
    func nonFiniteInputsAreNone() {
        #expect(MiniPlayerSwipe.action(translationWidth: 0, translationHeight: .nan, velocityY: -900) == .none)
        #expect(MiniPlayerSwipe.action(translationWidth: 0, translationHeight: -80, velocityY: .infinity) == .none)
        #expect(MiniPlayerSwipe.action(translationWidth: .infinity, translationHeight: -80, velocityY: 0) == .none)
        #expect(!MiniPlayerSwipe.isVerticalDominant(translationWidth: .nan, translationHeight: -80))
    }
}
