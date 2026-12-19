import Foundation
import Testing

@testable import SmartTubeIOS

// MARK: - PlayerPiPPopupDecisionTests (W8 §1, AVPlayer)
//
// Pure decision behind `PlayerView.startPiPPopupIfPossible()`: swipe-down
// opens the PiP pop-up when every precondition the PiP button/creation path
// uses holds, and falls back to the in-app mini-player otherwise. The
// AVKit start itself cannot run in the simulator (PiP unsupported there),
// so the fallback route is the expected simulator behaviour; the actual
// start call is covered by the existing PiP button path.

@Suite("PlayerPiPPopupDecision (W8)")
struct PlayerPiPPopupDecisionTests {

    private func decide(
        pipEnabled: Bool = true,
        isSupported: Bool = true,
        hasPlayer: Bool = true,
        isActive: Bool = false,
        isControllerActive: Bool = false
    ) -> AVPlayerPiPPopupDecision {
        AVPlayerPiPPopupDecision.decide(
            pipEnabled: pipEnabled,
            isSupported: isSupported,
            hasPlayer: hasPlayer,
            isActive: isActive,
            isControllerActive: isControllerActive
        )
    }

    @Test("All preconditions met starts the PiP pop-up")
    func startsWhenAvailable() {
        #expect(decide() == .startPiP)
    }

    @Test("PiP disabled in settings falls back to mini")
    func fallsBackWhenDisabled() {
        #expect(decide(pipEnabled: false) == .fallBackToMini)
    }

    @Test("PiP unsupported on this device (e.g. simulator) falls back to mini")
    func fallsBackWhenUnsupported() {
        #expect(decide(isSupported: false) == .fallBackToMini)
    }

    @Test("No player attached to the layer falls back to mini")
    func fallsBackWithoutPlayer() {
        #expect(decide(hasPlayer: false) == .fallBackToMini)
    }

    @Test("Already-active PiP falls back instead of double-starting")
    func fallsBackWhenActive() {
        #expect(decide(isActive: true) == .fallBackToMini)
    }

    @Test("Controller-active (starting) PiP falls back instead of double-starting")
    func fallsBackWhenControllerActive() {
        #expect(decide(isControllerActive: true) == .fallBackToMini)
    }

    @Test("Every failing precondition independently forces the mini fallback")
    func eachUnavailableInputFallsBack() {
        #expect(decide(pipEnabled: false, isSupported: false) == .fallBackToMini)
        #expect(decide(hasPlayer: false, isActive: true) == .fallBackToMini)
        #expect(decide(isSupported: false, isControllerActive: true) == .fallBackToMini)
        #expect(
            decide(
                pipEnabled: false, isSupported: false, hasPlayer: false, isActive: true,
                isControllerActive: true) == .fallBackToMini)
    }
}
