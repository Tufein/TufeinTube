import Foundation

// MARK: - Sleep timer policy (PL-10)
//
// Pure deadline/fade/countdown math shared by SleepTimerController and the
// player integrations. Foundation-only so it can be tested independently.

public enum SleepTimerMode: Equatable, Codable, Sendable {
    case minutes(Int)
    case endOfVideo

    public var minutes: Int? {
        if case .minutes(let minutes) = self { return minutes }
        return nil
    }

    public var isEndOfVideo: Bool {
        self == .endOfVideo
    }
}

public enum SleepTimerMath {
    /// Duration of the fade-out ramp before a minutes timer fires.
    public static let fadeWindow: TimeInterval = 5.0

    public static func remainingSeconds(deadline: Date, now: Date) -> Int {
        max(0, Int(ceil(deadline.timeIntervalSince(now))))
    }

    /// Volume multiplier for the fade ramp, or nil when outside the fade window.
    /// 1.0 at the start of the window, falling to ~0 at the deadline.
    public static func fadeVolume(
        remaining: TimeInterval,
        window: TimeInterval = SleepTimerMath.fadeWindow
    ) -> Double? {
        guard window > 0, remaining < window else { return nil }
        return max(0, min(1, remaining / window))
    }

    /// "MM:SS" below an hour, "H:MM:SS" above.
    public static func countdownText(remainingSeconds: Int) -> String {
        let total = max(0, remainingSeconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }
}
