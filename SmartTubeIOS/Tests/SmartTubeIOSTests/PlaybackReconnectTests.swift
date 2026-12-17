import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - PlaybackReconnectTests (PL-01)
//
// Pure-policy decisions are driven by an injected monotonic clock (no
// real time passes). View-model lifecycle tests use an injected
// NotificationCenter plus the retry seams, so no real load, WKWebView
// page load, or network fetch ever starts; async notification delivery
// is awaited by polling with Task.yield, never by fixed delays.

private func instant(seconds: Double) -> MonotonicInstant {
    // Arbitrary non-zero origin on the monotonic timeline.
    MonotonicInstant(nanoseconds: UInt64((3600 + seconds) * 1_000_000_000))
}

@MainActor
private func waitUntil(_ condition: @MainActor () -> Bool) async {
    for _ in 0..<2000 {
        if condition() { return }
        await Task.yield()
    }
}

@MainActor
private func drainYields(_ count: Int = 100) async {
    for _ in 0..<count {
        await Task.yield()
    }
}

// MARK: - Notification name contract

@Suite("networkDidBecomeAvailable notification name")
struct NetworkDidBecomeAvailableNameTests {

    @Test("name equals the literal contract string")
    func nameEqualsLiteral() {
        #expect(Notification.Name.networkDidBecomeAvailable.rawValue == "com.tufein.networkDidBecomeAvailable")
        #expect(
            Notification.Name.networkDidBecomeAvailable == Notification.Name("com.tufein.networkDidBecomeAvailable"))
    }
}

// MARK: - Pure policy

@Suite("PlaybackReconnectPolicy decisions")
struct PlaybackReconnectPolicyTests {

    @Test("first transient failure retries immediately as attempt 1")
    func firstAttemptImmediate() {
        let policy = PlaybackReconnectPolicy.default
        let decision = policy.decision(
            failure: .transientNetwork, attemptCount: 0, lastAttemptAt: nil, now: instant(seconds: 0))
        #expect(decision == .retry(attempt: 1, retryAfter: PerformanceElapsed(nanoseconds: 0)))
    }

    @Test("non-recoverable failures never retry")
    func nonRecoverableNeverRetries() {
        let policy = PlaybackReconnectPolicy.default
        for failure in [
            PlaybackReconnectFailureKind.nonRecoverable,
            PlaybackReconnectFailureKind.classifyIFrameErrorCode(101),
            PlaybackReconnectFailureKind.classifyIFrameErrorCode(100),
            PlaybackReconnectFailureKind.classifyIFrameErrorCode(2),
        ] {
            #expect(
                policy.decision(failure: failure, attemptCount: 0, lastAttemptAt: nil, now: instant(seconds: 0))
                    == .noRetry(.nonRecoverableFailure))
        }
    }

    @Test("web-view and player-configuration failures are recoverable")
    func recoverableKinds() {
        #expect(PlaybackReconnectFailureKind.webViewLoadFailed.isRecoverable)
        #expect(PlaybackReconnectFailureKind.classifyIFrameErrorCode(153) == .playerConfigurationError(code: 153))
        #expect(PlaybackReconnectFailureKind.classifyIFrameErrorCode(153).isRecoverable)
        #expect(!PlaybackReconnectFailureKind.nonRecoverable.isRecoverable)
    }

    @Test("exponential cooldown grows per attempt and is capped")
    func cooldownCaps() {
        let policy = PlaybackReconnectPolicy(maxAttempts: 10, baseCooldown: 2, maxCooldown: 5)
        #expect(policy.cooldown(afterAttempt: 0) == 2)
        #expect(policy.cooldown(afterAttempt: 1) == 2)
        #expect(policy.cooldown(afterAttempt: 2) == 4)
        #expect(policy.cooldown(afterAttempt: 3) == 5)
        #expect(policy.cooldown(afterAttempt: 10) == 5)

        let defaults = PlaybackReconnectPolicy.default
        #expect(defaults.cooldown(afterAttempt: 1) == 2)
        #expect(defaults.cooldown(afterAttempt: 2) == 4)
        #expect(defaults.cooldown(afterAttempt: 3) == 8)
        #expect(defaults.cooldown(afterAttempt: 6) == 30)
    }

    @Test("claim inside cooldown schedules for the remaining interval, then budget ends")
    func claimBackoffAndMaxAttempts() {
        var tracker = PlaybackReconnectTracker()
        let t0 = instant(seconds: 0)

        #expect(
            tracker.claim(failure: .transientNetwork, now: t0)
                == .retry(attempt: 1, retryAfter: PerformanceElapsed(nanoseconds: 0)))
        // Flap back 0.5s later: spent attempt 2 is scheduled 1.5s out
        // (base cooldown 2s after attempt 1), not fired immediately.
        let second = tracker.claim(failure: .transientNetwork, now: instant(seconds: 0.5))
        guard case .retry(let attempt, let retryAfter) = second else {
            Issue.record("expected retry, got \(second)")
            return
        }
        #expect(attempt == 2)
        #expect(retryAfter.seconds == 1.5)
        // Attempt 2 is anchored at its scheduled instant (t0+2s); the
        // next gate is a further 4s of cooldown after it.
        let third = tracker.claim(failure: .transientNetwork, now: instant(seconds: 2))
        guard case .retry(_, let thirdAfter) = third else {
            Issue.record("expected retry, got \(third)")
            return
        }
        #expect(thirdAfter.seconds == 4)
        // Default budget is 3 attempts per session.
        #expect(tracker.attemptCount == 3)
        #expect(
            tracker.claim(failure: .transientNetwork, now: instant(seconds: 1000))
                == .noRetry(.maxAttemptsReached))
        #expect(tracker.attemptCount == 3)
    }

    @Test("decision peek does not spend an attempt")
    func peekDoesNotSpend() {
        var tracker = PlaybackReconnectTracker()
        _ = tracker.decision(failure: .transientNetwork, now: instant(seconds: 0))
        _ = tracker.decision(failure: .transientNetwork, now: instant(seconds: 0))
        #expect(tracker.attemptCount == 0)
        #expect(tracker.lastAttemptAt == nil)
    }

    @Test("reset and successful-ready restore the full budget")
    func resetRestoresBudget() {
        var tracker = PlaybackReconnectTracker()
        _ = tracker.claim(failure: .transientNetwork, now: instant(seconds: 0))
        tracker.recordSuccessfulReady()
        #expect(tracker.attemptCount == 0)
        #expect(tracker.lastAttemptAt == nil)
        #expect(
            tracker.claim(failure: .transientNetwork, now: instant(seconds: 0))
                == .retry(attempt: 1, retryAfter: PerformanceElapsed(nanoseconds: 0)))

        _ = tracker.claim(failure: .webViewLoadFailed, now: instant(seconds: 10))
        tracker.reset()
        #expect(tracker.attemptCount == 0)
        #expect(tracker.lastAttemptAt == nil)
    }

    @Test("maxAttempts of zero disables reconnect retries")
    func zeroBudget() {
        let tracker = PlaybackReconnectTracker(policy: PlaybackReconnectPolicy(maxAttempts: 0))
        var mutable = tracker
        #expect(mutable.claim(failure: .transientNetwork, now: instant(seconds: 0)) == .noRetry(.maxAttemptsReached))
    }
}

// MARK: - Failure classification

@Suite("PlaybackReconnectFailureKind classification")
struct PlaybackReconnectClassificationTests {

    @Test("transient URL error codes classify as transientNetwork")
    func transientURLCodes() {
        #expect(PlaybackReconnectFailureKind.classify(URLError(.notConnectedToInternet)) == .transientNetwork)
        #expect(PlaybackReconnectFailureKind.classify(URLError(.timedOut)) == .transientNetwork)
        #expect(PlaybackReconnectFailureKind.classify(URLError(.networkConnectionLost)) == .transientNetwork)
        #expect(PlaybackReconnectFailureKind.classify(URLError(.cancelled)) == .transientNetwork)
        for code in [-1, -999, -1001, -1005, -1009, -1202] {
            let error = NSError(domain: NSURLErrorDomain, code: code)
            #expect(PlaybackReconnectFailureKind.classify(error) == .transientNetwork)
        }
        #expect(PlaybackReconnectFailureKind.transientNetworkErrorCodes == [-1, -999, -1001, -1005, -1009, -1202])
    }

    @Test("non-transient errors classify as nonRecoverable")
    func nonTransientCodes() {
        #expect(
            PlaybackReconnectFailureKind.classify(NSError(domain: NSURLErrorDomain, code: -1102)) == .nonRecoverable)
        #expect(PlaybackReconnectFailureKind.classify(APIError.unavailable("nope")) == .nonRecoverable)
        #expect(PlaybackReconnectFailureKind.classify(APIError.httpError(403)) == .nonRecoverable)
        #expect(PlaybackReconnectFailureKind.classify(APIError.signInRequired) == .nonRecoverable)
    }

    @Test("AVFoundation-wrapped transient underlying errors classify as transient")
    func wrappedUnderlying() {
        let underlying = NSError(domain: NSURLErrorDomain, code: -1009)
        let wrapped = NSError(
            domain: "AVFoundationErrorDomain",
            code: -11832,
            userInfo: [NSUnderlyingErrorKey: underlying])
        #expect(PlaybackReconnectFailureKind.classify(wrapped) == .transientNetwork)
    }
}

// MARK: - AVPlayer (PlaybackViewModel) lifecycle

@Suite("PlaybackViewModel network reconnect")
@MainActor
struct PlaybackViewModelReconnectTests {

    private func makeVM() -> (PlaybackViewModel, NotificationCenter) {
        let center = NotificationCenter()
        let vm = PlaybackViewModel(
            queueStore: CurrentQueueStore(suiteName: "reconnect-test-\(UUID().uuidString)"),
            notificationCenter: center)
        vm.currentVideo = Video(id: "reconnect-video", title: "Reconnect", channelTitle: "Channel")
        // Seam mimics retryLoad()'s synchronous error clearing without
        // starting a real load.
        vm.networkReconnectRetryAction = { [weak vm] in vm?.error = nil }
        return (vm, center)
    }

    @Test("notification while in transient error state triggers exactly one retry")
    func notificationTriggersOnce() async {
        let (vm, center) = makeVM()
        // Let the observer task run its first iteration so the
        // subscription is registered before posting (same registration
        // pattern the feed-hide suites rely on during their loads).
        await drainYields()
        vm.error = URLError(.notConnectedToInternet)

        center.post(name: .networkDidBecomeAvailable, object: nil)
        await waitUntil { vm.networkReconnectRetryCount == 1 }

        #expect(vm.networkReconnectRetryCount == 1)
        #expect(vm.error == nil)
        #expect(vm.networkReconnectTracker.attemptCount == 1)

        // A duplicate post finds no error state (retryLoad already
        // cleared it) and must not spend another attempt.
        center.post(name: .networkDidBecomeAvailable, object: nil)
        await drainYields()
        #expect(vm.networkReconnectRetryCount == 1)
    }

    @Test("direct handle retries immediately, then backoff-schedules a flap")
    func directHandleAndBackoff() {
        let (vm, _) = makeVM()
        let t0 = instant(seconds: 0)
        vm.error = URLError(.notConnectedToInternet)

        vm.handleNetworkDidBecomeAvailable(now: t0)
        #expect(vm.networkReconnectRetryCount == 1)
        #expect(vm.networkReconnectTask == nil)

        // Load failed again transiently; the next flap inside the 2s
        // cooldown is scheduled, not fired, and spends attempt 2.
        vm.error = URLError(.timedOut)
        vm.handleNetworkDidBecomeAvailable(now: t0)
        #expect(vm.networkReconnectRetryCount == 1)
        #expect(vm.networkReconnectTask != nil)
        #expect(vm.networkReconnectTracker.attemptCount == 2)

        // The mechanism stop()/suspend()/load() use to cancel a
        // scheduled retry (resetNetworkReconnectSession).
        vm.resetNetworkReconnectSession()
        #expect(vm.networkReconnectTask == nil)
        #expect(vm.networkReconnectTracker.attemptCount == 0)

        vm.handleNetworkDidBecomeAvailable(now: instant(seconds: 30))
        #expect(vm.networkReconnectRetryCount == 2)
    }

    @Test("non-transient error state never retries")
    func nonTransientNoRetry() {
        let (vm, _) = makeVM()
        vm.error = APIError.unavailable("gone")
        vm.handleNetworkDidBecomeAvailable(now: instant(seconds: 0))
        #expect(vm.networkReconnectRetryCount == 0)
        #expect(vm.networkReconnectTracker.attemptCount == 0)
    }

    @Test("no retry without a video, while loading, or after reaching play resets budget")
    func guardsAndPlayReset() {
        let (vm, _) = makeVM()
        let t0 = instant(seconds: 0)

        vm.currentVideo = nil
        vm.error = URLError(.notConnectedToInternet)
        vm.handleNetworkDidBecomeAvailable(now: t0)
        #expect(vm.networkReconnectRetryCount == 0)

        vm.currentVideo = Video(id: "reconnect-video", title: "Reconnect", channelTitle: "Channel")
        vm.isLoading = true
        vm.handleNetworkDidBecomeAvailable(now: t0)
        #expect(vm.networkReconnectRetryCount == 0)

        vm.isLoading = false
        vm.handleNetworkDidBecomeAvailable(now: t0)
        #expect(vm.networkReconnectRetryCount == 1)
        #expect(vm.networkReconnectTracker.attemptCount == 1)

        // Reaching play (isPlaying didSet) restores the budget.
        vm.isPlaying = true
        #expect(vm.networkReconnectTracker.attemptCount == 0)
        #expect(vm.networkReconnectTracker.lastAttemptAt == nil)
    }
}

// MARK: - TOS lifecycle

#if !os(tvOS)
@Suite("TOSPlayerViewModel network reconnect")
@MainActor
struct TOSPlayerReconnectTests {

    private func makeVM(isLive: Bool = false) -> (TOSPlayerViewModel, NotificationCenter) {
        let center = NotificationCenter()
        let vm = TOSPlayerViewModel(
            videoId: "tos-reconnect-video",
            api: InnerTubeAPI(),
            isLiveHint: isLive,
            notificationCenter: center)
        // The seam records the reload; the handler's own clearing of
        // playerError/isReady/embedFrameInfo runs before it.
        vm.networkReconnectReloadAction = {}
        return (vm, center)
    }

    @Test("error kinds map to reconnect kinds, permanent fatals excluded")
    func errorKindMapping() {
        #expect(TOSPlayerError.webViewLoadFailed.reconnectFailureKind == .webViewLoadFailed)
        #expect(TOSPlayerError.iframeError(153).reconnectFailureKind == .playerConfigurationError(code: 153))
        #expect(TOSPlayerError.embeddingDisabled.reconnectFailureKind == .nonRecoverable)
        #expect(TOSPlayerError.notFound.reconnectFailureKind == .nonRecoverable)
        #expect(TOSPlayerError.signInRequired.reconnectFailureKind == .nonRecoverable)
        #expect(TOSPlayerError.iframeError(101).reconnectFailureKind == .nonRecoverable)
        #expect(TOSPlayerError.iframeError(2).reconnectFailureKind == .nonRecoverable)
    }

    @Test("notification in webViewLoadFailed state reloads once and preserves live hint")
    func notificationReloadsOnce() async {
        let (vm, center) = makeVM(isLive: true)
        await drainYields()
        vm.playerError = .webViewLoadFailed

        center.post(name: .networkDidBecomeAvailable, object: nil)
        await waitUntil { vm.networkReconnectRetryCount == 1 }

        #expect(vm.networkReconnectRetryCount == 1)
        #expect(vm.playerError == nil)
        #expect(vm.isReady == false)
        #expect(vm.isLiveHint == true)
        #expect(vm.networkReconnectTracker.attemptCount == 1)

        center.post(name: .networkDidBecomeAvailable, object: nil)
        await drainYields()
        #expect(vm.networkReconnectRetryCount == 1)
    }

    @Test("permanent fatals never reload; iframe 153 does")
    func permanentFatalsNoReload() {
        let t0 = instant(seconds: 0)
        for error in [
            TOSPlayerError.embeddingDisabled,
            .notFound,
            .signInRequired,
            .iframeError(101),
            .iframeError(2),
        ] {
            let (vm, _) = makeVM()
            vm.playerError = error
            vm.handleNetworkDidBecomeAvailable(now: t0)
            #expect(vm.networkReconnectRetryCount == 0, "unexpected reload for \(error)")
            #expect(vm.playerError == error)
        }

        let (vm153, _) = makeVM()
        vm153.playerError = .iframeError(153)
        vm153.handleNetworkDidBecomeAvailable(now: t0)
        #expect(vm153.networkReconnectRetryCount == 1)
        #expect(vm153.playerError == nil)
    }

    @Test("backoff-scheduled reload is cancelled by cancel() teardown")
    func cancelInvalidatesScheduledReload() {
        let (vm, _) = makeVM()
        let t0 = instant(seconds: 0)
        vm.playerError = .webViewLoadFailed
        vm.handleNetworkDidBecomeAvailable(now: t0)
        #expect(vm.networkReconnectRetryCount == 1)

        vm.playerError = .webViewLoadFailed
        vm.handleNetworkDidBecomeAvailable(now: t0)
        #expect(vm.networkReconnectRetryCount == 1)
        #expect(vm.networkReconnectTask != nil)

        vm.cancel()
        #expect(vm.networkReconnectTask == nil)
        #expect(vm.networkReconnectTracker.attemptCount == 0)

        // After teardown the session is fresh: the same error state may
        // claim a new first attempt (a *new* VM/session in production —
        // cancel() is terminal for this instance via the state store).
        vm.handleNetworkDidBecomeAvailable(now: instant(seconds: 30))
        #expect(vm.networkReconnectRetryCount == 2)
    }

    @Test("successful ready/play hook restores the budget")
    func successHookResets() {
        let (vm, _) = makeVM()
        vm.playerError = .webViewLoadFailed
        vm.handleNetworkDidBecomeAvailable(now: instant(seconds: 0))
        #expect(vm.networkReconnectTracker.attemptCount == 1)

        vm.resetNetworkReconnectSessionAfterSuccess()
        #expect(vm.networkReconnectTracker.attemptCount == 0)
        #expect(vm.networkReconnectTracker.lastAttemptAt == nil)
    }

    @Test("transient navigation failure before ready records webViewLoadFailed")
    func navigationFailureClassification() {
        let (vm, _) = makeVM()
        vm.noteNavigationFailed(URLError(.notConnectedToInternet))
        #expect(vm.playerError == .webViewLoadFailed)

        let (vmNonTransient, _) = makeVM()
        vmNonTransient.noteNavigationFailed(NSError(domain: NSURLErrorDomain, code: -1102))
        #expect(vmNonTransient.playerError == nil)

        let (vmReady, _) = makeVM()
        vmReady.isReady = true
        vmReady.noteNavigationFailed(URLError(.notConnectedToInternet))
        #expect(vmReady.playerError == nil)
    }
}
#endif
