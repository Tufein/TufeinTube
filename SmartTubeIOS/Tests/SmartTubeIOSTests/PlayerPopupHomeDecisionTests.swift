import Foundation
import Testing

@testable import SmartTubeIOS

// MARK: - PlayerPopupHomeDecisionTests (W9 §1, AVPlayer)
//
// Pure order/decision behind AVPlayer swipe-down in
// `PlayerView+Lifecycle.swift` (`applySwipeDownToMini`): past-threshold
// release → PiP pop-up attempt → `minimize()` → Home, exactly once, in
// both the pop-up and mini-fallback outcomes; spring-back / no-intent /
// ineligible releases do nothing. The AVKit start, `minimize()` itself
// and the `.smartTubeOpenSection` post cannot run under the package
// tests (no PiP in the simulator), so the ordering contract is pinned
// here as data. Gesture delivery is covered by the W7/W8 suites.

@Suite("PlayerPopupHomeDecision (W9)")
struct PlayerPopupHomeDecisionTests {

    private func decide(
        eligibleRelease: Bool = true,
        popup: AVPlayerPiPPopupStartOutcome = .started
    ) -> AVPlayerSwipeDownHomeDecision {
        AVPlayerSwipeDownHomeDecision.decide(eligibleRelease: eligibleRelease, popup: popup)
    }

    @Test("Pop-up started: minimize then go Home, each exactly once")
    func popupStartedMinimizesThenGoesHome() {
        let decision = decide()
        #expect(decision == .openPopupMinimizeAndGoHome)
        #expect(decision.orderedActions == [.minimize, .goHome])
        #expect(decision.orderedActions.filter { $0 == .minimize }.count == 1)
        #expect(decision.orderedActions.filter { $0 == .goHome }.count == 1)
    }

    @Test("Pop-up unavailable: fallback still minimizes then goes Home, reason kept")
    func fallbackMinimizesThenGoesHomeWithReason() {
        for reason in AVPlayerPiPPopupUnavailableReason.allCasesForTest {
            let decision = decide(popup: .unavailable(reason))
            #expect(decision == .fallBackToMiniAndGoHome(reason: reason))
            #expect(decision.orderedActions == [.minimize, .goHome])
        }
    }

    @Test("Ineligible release (spring-back / no intent / guard failure) does nothing")
    func ineligibleReleaseIsNoAction() {
        #expect(decide(eligibleRelease: false) == .noAction)
        #expect(decide(eligibleRelease: false).orderedActions.isEmpty)
        #expect(
            decide(eligibleRelease: false, popup: .unavailable(.unsupported)) == .noAction)
        #expect(decide(eligibleRelease: false, popup: .unavailable(.unsupported)).orderedActions.isEmpty)
    }

    @Test("Unavailable reason names each failing precondition")
    func unavailableReasons() {
        func reason(
            pipEnabled: Bool = true,
            isSupported: Bool = true,
            hasPlayer: Bool = true,
            isActive: Bool = false,
            isControllerActive: Bool = false
        ) -> AVPlayerPiPPopupUnavailableReason? {
            AVPlayerPiPPopupDecision.unavailableReason(
                pipEnabled: pipEnabled,
                isSupported: isSupported,
                hasPlayer: hasPlayer,
                isActive: isActive,
                isControllerActive: isControllerActive
            )
        }

        #expect(reason() == nil)
        #expect(reason(pipEnabled: false) == .pipDisabled)
        #expect(reason(isSupported: false) == .unsupported)
        #expect(reason(hasPlayer: false) == .noPlayer)
        #expect(reason(isActive: true) == .alreadyActive)
        #expect(reason(isControllerActive: true) == .alreadyActive)
        // First failing precondition wins, matching the W8 guard order.
        #expect(reason(pipEnabled: false, isSupported: false, hasPlayer: false) == .pipDisabled)
        #expect(reason(isSupported: false, hasPlayer: false, isActive: true) == .unsupported)
        #expect(reason(hasPlayer: false, isActive: true) == .noPlayer)
    }

    @Test("W8 decide stays consistent: startPiP iff no unavailable reason")
    func decideMatchesUnavailableReason() {
        func consistent(
            pipEnabled: Bool = true,
            isSupported: Bool = true,
            hasPlayer: Bool = true,
            isActive: Bool = false,
            isControllerActive: Bool = false
        ) -> Bool {
            let decision = AVPlayerPiPPopupDecision.decide(
                pipEnabled: pipEnabled,
                isSupported: isSupported,
                hasPlayer: hasPlayer,
                isActive: isActive,
                isControllerActive: isControllerActive
            )
            let reason = AVPlayerPiPPopupDecision.unavailableReason(
                pipEnabled: pipEnabled,
                isSupported: isSupported,
                hasPlayer: hasPlayer,
                isActive: isActive,
                isControllerActive: isControllerActive
            )
            return (decision == .startPiP) == (reason == nil)
        }

        #expect(consistent())
        #expect(consistent(pipEnabled: false))
        #expect(consistent(isSupported: false))
        #expect(consistent(hasPlayer: false))
        #expect(consistent(isActive: true))
        #expect(consistent(isControllerActive: true))
        #expect(
            consistent(
                pipEnabled: false, isSupported: false, hasPlayer: false, isActive: true,
                isControllerActive: true))
    }

    @Test("Fallback log tokens are stable and distinct")
    func reasonLogTokens() {
        #expect(AVPlayerPiPPopupUnavailableReason.pipDisabled.rawValue == "pip-disabled")
        #expect(AVPlayerPiPPopupUnavailableReason.unsupported.rawValue == "unsupported")
        #expect(AVPlayerPiPPopupUnavailableReason.noPlayer.rawValue == "no-player")
        #expect(AVPlayerPiPPopupUnavailableReason.alreadyActive.rawValue == "already-active")
        #expect(
            AVPlayerPiPPopupUnavailableReason.controllerCreationFailed.rawValue
                == "controller-creation-failed")
        let tokens = AVPlayerPiPPopupUnavailableReason.allCasesForTest.map(\.rawValue)
        #expect(Set(tokens).count == tokens.count)
    }
}

private extension AVPlayerPiPPopupUnavailableReason {
    static var allCasesForTest: [AVPlayerPiPPopupUnavailableReason] {
        [
            .pipDisabled,
            .unsupported,
            .noPlayer,
            .alreadyActive,
            .controllerCreationFailed,
        ]
    }
}
