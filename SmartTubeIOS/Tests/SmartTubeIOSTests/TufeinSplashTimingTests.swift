import Testing

@testable import SmartTubeIOS

// MARK: - TufeinSplashTiming (ENG-04 startup fluidity)
//
// Pure timing decisions behind TufeinAnimatedSplashView. The view itself is
// iOS-only, so the timing policy lives outside `#if os(iOS)` and is pinned
// here: Reduce Motion must finish immediately (no minimum display time),
// and full motion must finish when the longest intro animation ends —
// not after an arbitrary linger.

@Suite("Tufein splash timing (ENG-04)")
struct TufeinSplashTimingTests {

    @Test("Reduce Motion finishes immediately with no display delay")
    func reducedMotionFinishesImmediately() {
        #expect(TufeinSplashTiming.finishDelayNanoseconds(reduceMotion: true) == 0)
        #expect(TufeinSplashTiming.reducedMotionDelayNanoseconds == 0)
    }

    @Test("Full motion waits for the longest finite animation only")
    func fullMotionDelayMatchesLongestAnimation() {
        // Longest finite timeline entry is the satellite's 1.15 s ease-in-out
        // (no delay); the shimmer ends at 0.28 s + 0.65 s = 0.93 s.
        #expect(TufeinSplashTiming.animationFinishDelayNanoseconds == 1_150_000_000)
        #expect(TufeinSplashTiming.animationFinishDelayNanoseconds > 930_000_000)
        #expect(
            TufeinSplashTiming.finishDelayNanoseconds(reduceMotion: false)
                == TufeinSplashTiming.animationFinishDelayNanoseconds)
    }

    @Test("Full motion no longer lingers for the previous fixed 1.55 s")
    func fullMotionDoesNotLingerBeyondAnimation() {
        #expect(TufeinSplashTiming.animationFinishDelayNanoseconds < 1_550_000_000)
    }
}
