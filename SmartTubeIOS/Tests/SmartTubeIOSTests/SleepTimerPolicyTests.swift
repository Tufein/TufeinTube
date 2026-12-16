import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - SleepTimerPolicyTests (PL-10)

@Suite("SleepTimerMath (PL-10)")
struct SleepTimerPolicyTests {

    @Test("Remaining seconds round up and never go negative")
    func remainingSeconds() {
        let now = Date(timeIntervalSince1970: 1_000)
        #expect(SleepTimerMath.remainingSeconds(deadline: now.addingTimeInterval(90), now: now) == 90)
        #expect(SleepTimerMath.remainingSeconds(deadline: now.addingTimeInterval(0.2), now: now) == 1)
        #expect(SleepTimerMath.remainingSeconds(deadline: now.addingTimeInterval(-3), now: now) == 0)
    }

    @Test("Fade volume ramps linearly inside the final fade window")
    func fadeVolume() {
        #expect(SleepTimerMath.fadeVolume(remaining: 10) == nil)
        #expect(SleepTimerMath.fadeVolume(remaining: 5) == nil)
        #expect(SleepTimerMath.fadeVolume(remaining: 2.5) == 0.5)
        #expect(SleepTimerMath.fadeVolume(remaining: 0) == 0)
        #expect(SleepTimerMath.fadeVolume(remaining: -1) == 0)
        #expect(SleepTimerMath.fadeVolume(remaining: 1, window: 0) == nil)
    }

    @Test("Countdown text formats MM:SS and H:MM:SS")
    func countdownText() {
        #expect(SleepTimerMath.countdownText(remainingSeconds: 0) == "0:00")
        #expect(SleepTimerMath.countdownText(remainingSeconds: 59) == "0:59")
        #expect(SleepTimerMath.countdownText(remainingSeconds: 90) == "1:30")
        #expect(SleepTimerMath.countdownText(remainingSeconds: 3600) == "1:00:00")
        #expect(SleepTimerMath.countdownText(remainingSeconds: 3661) == "1:01:01")
        #expect(SleepTimerMath.countdownText(remainingSeconds: -5) == "0:00")
    }

    @Test("SleepTimerMode exposes minutes and end-of-video helpers")
    func modeHelpers() {
        #expect(SleepTimerMode.minutes(15).minutes == 15)
        #expect(SleepTimerMode.minutes(15).isEndOfVideo == false)
        #expect(SleepTimerMode.endOfVideo.minutes == nil)
        #expect(SleepTimerMode.endOfVideo.isEndOfVideo)
    }
}
