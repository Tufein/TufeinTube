import Foundation
import SmartTubeIOSCore

// MARK: - Sleep Timer (PL-10)
//
// Shared between PlaybackViewModel (standard player), TOSPlayerViewModel
// (TOS player) and ShortsEmbedPlayerViewModel. The controller owns a deadline
// and refreshes the visible countdown / fade volume from an injectable clock,
// so tests can advance time deterministically without sleeping.
//
// Modes:
//   • .minutes(n)  — deadline-based countdown with an optional fade-out ramp
//   • .endOfVideo  — no clock deadline; the player's handlePlaybackEnd() checks
//                    `consumeEndOfVideoMode()` and stops instead of autoplaying.

@MainActor
@Observable
final class SleepTimerController {

    private(set) var mode: SleepTimerMode?
    private(set) var deadline: Date?
    private(set) var remainingSeconds: Int?

    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var onFade: ((Double) -> Void)?
    @ObservationIgnored private var onFire: (() -> Void)?
    @ObservationIgnored private var fadeOutEnabled = false
    @ObservationIgnored private var lastFadeVolume: Double?
    @ObservationIgnored private var isFiring = false

    /// Compatibility wrapper: non-nil only for the `.minutes` mode.
    var sleepTimerMinutes: Int? { mode?.minutes }
    var isEndOfVideoMode: Bool { mode == .endOfVideo }
    var isActive: Bool { mode != nil }

    /// Human-readable countdown for menus/quick access ("14:59" or "End of Video").
    var countdownLabel: String? {
        if mode == .endOfVideo { return "End of Video" }
        guard let remainingSeconds else { return nil }
        return SleepTimerMath.countdownText(remainingSeconds: remainingSeconds)
    }

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    /// Activates (or cancels) the sleep timer.
    /// - Parameters:
    ///   - mode: Nil cancels any running timer.
    ///   - fadeOutEnabled: Calls `onFade` with a 0...1 volume multiplier during
    ///     the final `SleepTimerMath.fadeWindow` seconds.
    ///   - onFade: Fade volume multiplier callback.
    ///   - onFire: Called when the deadline elapses (or end-of-video callbacks
    ///     are consumed by the player).
    func setTimer(
        mode: SleepTimerMode?,
        fadeOutEnabled: Bool = false,
        onFade: ((Double) -> Void)? = nil,
        onFire: (() -> Void)? = nil
    ) {
        task?.cancel()
        task = nil
        self.onFade = onFade
        self.onFire = onFire
        self.fadeOutEnabled = fadeOutEnabled
        lastFadeVolume = nil
        isFiring = false

        guard let mode else {
            self.mode = nil
            deadline = nil
            remainingSeconds = nil
            return
        }

        if case .minutes(let minutes) = mode, minutes <= 0 {
            self.mode = nil
            deadline = nil
            remainingSeconds = nil
            return
        }

        self.mode = mode
        switch mode {
        case .endOfVideo:
            deadline = nil
            remainingSeconds = nil
        case .minutes(let minutes):
            let target = now().addingTimeInterval(TimeInterval(minutes) * 60)
            deadline = target
            remainingSeconds = minutes * 60
            task = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    self.refresh()
                    guard self.mode != nil else { return }
                    try? await Task.sleep(for: .milliseconds(200))
                    if Task.isCancelled { return }
                }
            }
        }
    }

    /// Compatibility wrapper used by Shorts and older call sites.
    func setSleepTimer(minutes: Int?, onFire: @escaping () -> Void) {
        if let minutes {
            setTimer(mode: .minutes(minutes), fadeOutEnabled: false, onFade: nil, onFire: onFire)
        } else {
            setTimer(mode: nil, fadeOutEnabled: false, onFade: nil, onFire: onFire)
        }
    }

    /// Re-evaluates the deadline against the injected clock. Called by the
    /// scheduler and exposed internally so tests can advance a fake clock.
    func refresh() {
        guard case .minutes = mode, let deadline else { return }
        let remaining = deadline.timeIntervalSince(now())
        if remaining <= 0 {
            fire()
            return
        }
        let newRemaining = max(0, Int(ceil(remaining)))
        if remainingSeconds != newRemaining {
            remainingSeconds = newRemaining
        }
        guard fadeOutEnabled,
            let volume = SleepTimerMath.fadeVolume(remaining: remaining)
        else { return }
        if let lastFadeVolume, abs(lastFadeVolume - volume) < 0.01 { return }
        lastFadeVolume = volume
        onFade?(volume)
    }

    /// Returns true exactly once when the timer was armed for end-of-video;
    /// clears the timer so the player can stop instead of advancing.
    func consumeEndOfVideoMode() -> Bool {
        guard mode == .endOfVideo else { return false }
        task?.cancel()
        task = nil
        mode = nil
        deadline = nil
        remainingSeconds = nil
        onFade = nil
        onFire = nil
        fadeOutEnabled = false
        lastFadeVolume = nil
        isFiring = false
        return true
    }

    func cancel() {
        setTimer(mode: nil)
    }

    private func fire() {
        guard !isFiring else { return }
        isFiring = true
        task?.cancel()
        task = nil
        let callback = onFire
        mode = nil
        deadline = nil
        remainingSeconds = nil
        onFade = nil
        onFire = nil
        fadeOutEnabled = false
        lastFadeVolume = nil
        callback?()
    }
}
