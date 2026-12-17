import Foundation

// MARK: - PlaybackReconnectPolicy (PL-01 / PL-02 / PL-06 support)
//
// Pure, bounded reconnect-recovery policy for playback when network
// connectivity returns (`.networkDidBecomeAvailable`). It answers one
// question — "may playback retry now, and if so, when?" — from three
// inputs: the failure classification, how many reconnect attempts the
// current load/play session has already spent, and an injected monotonic
// instant (`MonotonicInstant`, ENG-04). It owns no timers, tasks, or
// network/player state, so every decision is unit-testable with a fake
// clock and no real sleeps.
//
// Bounds (the anti-loop guarantees):
// - At most `maxAttempts` reconnect retries per load/play session.
// - Successive attempts are separated by an exponentially growing
//   cooldown (`baseCooldown`, doubling per attempt, capped at
//   `maxCooldown`). A connectivity flap that posts the notification
//   again inside the cooldown does not retry immediately; the policy
//   instead reports the remaining `retryAfter` so the caller can
//   schedule exactly one delayed attempt (cancellable on stop/new load).
// - Permanent failures (see `PlaybackReconnectFailureKind`) never retry.
// - `PlaybackReconnectTracker.reset()` (successful ready/play, or a new
//   load session) restores the full budget.
//
// Callers still own the side effects: when the policy says retry, the
// AVPlayer view model calls its existing `retryLoad()` and the TOS view
// model reloads its embed through its existing load path — immediately,
// or after sleeping `retryAfter` in an epoch-guarded, cancellable task.

/// Classification of a playback failure for reconnect purposes.
public enum PlaybackReconnectFailureKind: Equatable, Sendable, CustomStringConvertible {
    /// Transient network failure (offline / timed out / connection lost /
    /// cancelled in-flight request / untrusted certificate). Derived from
    /// the `NSURLErrorDomain` codes the player already treated as
    /// transient for Crashlytics suppression (`PlaybackViewModel.error`).
    case transientNetwork
    /// The TOS WKWebView failed to load the embed page (typically because
    /// the network was down). A reconnect may succeed.
    case webViewLoadFailed
    /// YouTube IFrame error 153 ("Video player configuration error").
    /// Often a player-config check that timed out while hidden or while
    /// the network was unavailable, so one bounded reload can recover;
    /// the attempt cap keeps it from looping on a genuinely broken embed.
    case playerConfigurationError(code: Int)
    /// Anything else: embedding disabled, video not found, sign-in
    /// required, invalid parameters, API unavailability, decoding —
    /// connectivity returning cannot fix these, so reconnect must not
    /// retry (and must not delay the existing fallback/banner for them).
    case nonRecoverable

    public var isRecoverable: Bool {
        self != .nonRecoverable
    }

    public var description: String {
        switch self {
        case .transientNetwork: return "transientNetwork"
        case .webViewLoadFailed: return "webViewLoadFailed"
        case .playerConfigurationError(let code): return "playerConfigurationError(\(code))"
        case .nonRecoverable: return "nonRecoverable"
        }
    }

    /// Transient `NSURLErrorDomain` codes, mirroring the list
    /// `PlaybackViewModel` historically used to suppress Crashlytics
    /// non-fatals for expected poor-network failures:
    /// -1 unknown, -999 cancelled, -1001 timed out, -1005 connection
    /// lost, -1009 offline, -1202 secure-connection failure.
    public static let transientNetworkErrorCodes: [Int] = [-1, -999, -1001, -1005, -1009, -1202]

    /// Classifies an `Error` from the AVPlayer / URLSession world.
    /// `AVPlayerItem.error` frequently wraps the underlying `URLError`
    /// (AVFoundation domain with `NSUnderlyingErrorKey`), so one level
    /// of underlying-error unwrapping is applied on top of the direct
    /// domain/code check.
    public static func classify(_ error: Error) -> PlaybackReconnectFailureKind {
        classify(error, depth: 0)
    }

    private static func classify(_ error: Error, depth: Int) -> PlaybackReconnectFailureKind {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain,
            transientNetworkErrorCodes.contains(nsError.code)
        {
            return .transientNetwork
        }
        if depth == 0,
            let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error
        {
            return classify(underlying, depth: depth + 1)
        }
        return .nonRecoverable
    }

    /// Classifies a YouTube IFrame player error code (bridge `"error"`).
    /// Only 153 is treated as potentially transient; 100 (not found),
    /// 101/150 (embedding disabled), 2 (invalid parameter) and 5
    /// (HTML5 unsupported) are permanent for this video.
    public static func classifyIFrameErrorCode(_ code: Int) -> PlaybackReconnectFailureKind {
        switch code {
        case 153:
            return .playerConfigurationError(code: code)
        default:
            return .nonRecoverable
        }
    }
}

/// Why the policy refused a reconnect retry.
public enum PlaybackReconnectNoRetryReason: Equatable, Sendable, CustomStringConvertible {
    case nonRecoverableFailure
    case maxAttemptsReached

    public var description: String {
        switch self {
        case .nonRecoverableFailure: return "nonRecoverableFailure"
        case .maxAttemptsReached: return "maxAttemptsReached"
        }
    }
}

/// The policy's answer for one reconnect notification.
public enum PlaybackReconnectDecision: Equatable, Sendable {
    /// Retry allowed. `attempt` is the 1-based session attempt number
    /// being spent; `retryAfter` is how long the caller should wait
    /// before performing it (zero for an immediate retry, positive when
    /// the notification arrived inside the backoff cooldown).
    case retry(attempt: Int, retryAfter: PerformanceElapsed)
    case noRetry(PlaybackReconnectNoRetryReason)
}

/// Exponential-backoff reconnect policy. Pure value type: configuration
/// in, decisions out, no clock of its own — callers pass `now`.
public struct PlaybackReconnectPolicy: Equatable, Sendable {
    /// Maximum reconnect retries per load/play session.
    public let maxAttempts: Int
    /// Cooldown required after the first reconnect attempt, doubling
    /// after each subsequent attempt.
    public let baseCooldown: TimeInterval
    /// Upper bound for the cooldown.
    public let maxCooldown: TimeInterval

    public init(
        maxAttempts: Int = 3,
        baseCooldown: TimeInterval = 2,
        maxCooldown: TimeInterval = 30
    ) {
        self.maxAttempts = max(0, maxAttempts)
        self.baseCooldown = max(0, baseCooldown)
        // The cap must never shrink below the base, or the first
        // cooldown would exceed its own ceiling.
        self.maxCooldown = max(maxCooldown, self.baseCooldown)
    }

    public static let `default` = PlaybackReconnectPolicy()

    /// Cooldown that must elapse after `attempt` spent attempts
    /// (1-based: after attempt 1 → `baseCooldown`, after attempt 2 →
    /// `2 × baseCooldown`, …), capped at `maxCooldown`. Attempts ≤ 0
    /// report the base cooldown.
    public func cooldown(afterAttempt attempt: Int) -> TimeInterval {
        var value = baseCooldown
        var remainingDoublings = max(0, attempt - 1)
        while remainingDoublings > 0 {
            value = min(maxCooldown, value * 2)
            remainingDoublings -= 1
            if value >= maxCooldown { break }
        }
        return min(value, maxCooldown)
    }

    /// The earliest instant a further attempt is allowed, given when the
    /// previous attempt was spent. Saturates at `UInt64.max` instead of
    /// overflowing the monotonic timeline.
    public func earliestNextAttempt(
        afterAttempt attempt: Int,
        lastAttemptAt: MonotonicInstant
    ) -> MonotonicInstant {
        adding(cooldown(afterAttempt: attempt), to: lastAttemptAt)
    }

    /// Pure decision for one reconnect notification.
    public func decision(
        failure: PlaybackReconnectFailureKind,
        attemptCount: Int,
        lastAttemptAt: MonotonicInstant?,
        now: MonotonicInstant
    ) -> PlaybackReconnectDecision {
        guard failure.isRecoverable else {
            return .noRetry(.nonRecoverableFailure)
        }
        let spent = max(0, attemptCount)
        guard spent < maxAttempts else {
            return .noRetry(.maxAttemptsReached)
        }
        let attempt = spent + 1
        if let lastAttemptAt {
            let earliest = earliestNextAttempt(afterAttempt: spent, lastAttemptAt: lastAttemptAt)
            if now < earliest {
                return .retry(attempt: attempt, retryAfter: now.elapsed(to: earliest))
            }
        }
        return .retry(attempt: attempt, retryAfter: PerformanceElapsed(nanoseconds: 0))
    }

    /// Saturating `instant + interval` for monotonic instants.
    func adding(_ interval: TimeInterval, to instant: MonotonicInstant) -> MonotonicInstant {
        let clamped = min(max(0, interval), Double(UInt64.max) / 1_000_000_000.0)
        let addition = UInt64(clamped * 1_000_000_000.0)
        let (sum, overflow) = instant.nanoseconds.addingReportingOverflow(addition)
        return MonotonicInstant(nanoseconds: overflow ? UInt64.max : sum)
    }
}

/// Per-session attempt state for `PlaybackReconnectPolicy`.
///
/// A tracker lives for one load/play session in each player view model.
/// `claim` both decides and spends the attempt (including scheduling
/// it `retryAfter` in the future by anchoring `lastAttemptAt` at the
/// scheduled instant), which is what makes duplicate notifications
/// during one connectivity flap spend at most one attempt. `reset()`
/// restores the full budget on successful ready/play and on new loads.
public struct PlaybackReconnectTracker: Equatable, Sendable {
    public let policy: PlaybackReconnectPolicy
    public private(set) var attemptCount: Int = 0
    /// Scheduled instant of the most recent claimed attempt.
    public private(set) var lastAttemptAt: MonotonicInstant?

    public init(policy: PlaybackReconnectPolicy = .default) {
        self.policy = policy
    }

    /// Non-mutating peek at what `claim` would decide right now.
    public func decision(
        failure: PlaybackReconnectFailureKind,
        now: MonotonicInstant
    ) -> PlaybackReconnectDecision {
        policy.decision(
            failure: failure,
            attemptCount: attemptCount,
            lastAttemptAt: lastAttemptAt,
            now: now)
    }

    /// Decides and, on `.retry`, spends the attempt. The returned
    /// `retryAfter` tells the caller how long to wait before performing
    /// the retry (zero = immediately).
    public mutating func claim(
        failure: PlaybackReconnectFailureKind,
        now: MonotonicInstant
    ) -> PlaybackReconnectDecision {
        let decision = self.decision(failure: failure, now: now)
        if case .retry(let attempt, let retryAfter) = decision {
            attemptCount = attempt
            lastAttemptAt = policy.adding(retryAfter.seconds, to: now)
        }
        return decision
    }

    /// Restores the full attempt budget (new load session, or playback
    /// reached ready/playing again).
    public mutating func reset() {
        attemptCount = 0
        lastAttemptAt = nil
    }

    /// Successful ready/play hook — same reset, named for the call site.
    public mutating func recordSuccessfulReady() {
        reset()
    }
}
