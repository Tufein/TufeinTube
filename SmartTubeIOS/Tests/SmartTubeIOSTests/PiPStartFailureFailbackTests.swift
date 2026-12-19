import Testing

@testable import SmartTubeIOS

// MARK: - PiPStartFailureFailbackTests (W10)
//
// Pure origin × presentation landing decision behind both players'
// async `failedToStartPictureInPicture` handling (TOS
// `handleFailedToStart…` in `TOSPlayerViewModel+PictureInPicture.swift`,
// AVPlayer `PiPDelegate` armed by the TopBar swipe helper). Only a
// swipe-down pop-up start may land the user (mini-player + Home), and
// only when the store is still full-screen; the normal W9 async case
// already minimized + went Home synchronously (`.alreadyLanded`), and
// manual-button / background failures keep today's behavior at every
// presentation. No AVKit/WKWebView instantiation, no sleeps.

@Suite("PiPStartFailurePolicy (W10)")
struct PiPStartFailureFailbackTests {

    private func landing(
        _ origin: PiPStartFailureOrigin,
        _ phase: PopupRestorePhase
    ) -> PiPStartFailureLanding {
        PiPStartFailurePolicy.landing(origin: origin, phase: phase)
    }

    // MARK: - Swipe-down origin

    @Test("Swipe failure while still full-screen lands on mini-player + Home")
    func swipeFullScreenLands() {
        #expect(landing(.swipeDownPopUp, .fullScreen) == .landOnMiniPlayerAndHome)
    }

    @Test("Swipe failure already minimized by the W9 caller does nothing extra")
    func swipeMiniAlreadyLanded() {
        #expect(landing(.swipeDownPopUp, .miniPlayer) == .alreadyLanded)
    }

    @Test("Swipe failure while hidden never resurrects the player")
    func swipeHiddenKeepsHidden() {
        #expect(landing(.swipeDownPopUp, .hidden) == .keepCurrentPresentation)
    }

    // MARK: - Non-swipe origins keep today's behavior at every phase

    @Test("Manual-button failure keeps the current presentation everywhere")
    func manualKeepsPresentation() {
        for phase in [PopupRestorePhase.hidden, .miniPlayer, .fullScreen] {
            #expect(landing(.manualButton, phase) == .keepCurrentPresentation)
        }
    }

    @Test("Background auto-start failure keeps the current presentation everywhere")
    func backgroundKeepsPresentation() {
        for phase in [PopupRestorePhase.hidden, .miniPlayer, .fullScreen] {
            #expect(landing(.backgroundAutoStart, phase) == .keepCurrentPresentation)
        }
    }

    @Test("Untagged starts keep the current presentation everywhere")
    func otherKeepsPresentation() {
        for phase in [PopupRestorePhase.hidden, .miniPlayer, .fullScreen] {
            #expect(landing(.other, phase) == .keepCurrentPresentation)
        }
    }

    // MARK: - Full matrix: only swipe + fullScreen lands

    @Test("Only swipe-down + fullScreen lands; every other cell keeps or already landed")
    func onlySwipeFullScreenLands() {
        let origins: [PiPStartFailureOrigin] = [
            .swipeDownPopUp, .manualButton, .backgroundAutoStart, .other,
        ]
        let phases: [PopupRestorePhase] = [.hidden, .miniPlayer, .fullScreen]
        for origin in origins {
            for phase in phases {
                let result = landing(origin, phase)
                if origin == .swipeDownPopUp, phase == .fullScreen {
                    #expect(result == .landOnMiniPlayerAndHome)
                } else if origin == .swipeDownPopUp, phase == .miniPlayer {
                    #expect(result == .alreadyLanded)
                } else {
                    #expect(result == .keepCurrentPresentation)
                }
            }
        }
    }

    // MARK: - Log tokens

    @Test("Origin and landing log tokens are stable and distinct")
    func logTokens() {
        #expect(PiPStartFailureOrigin.swipeDownPopUp.logLabel == "swipe-down")
        #expect(PiPStartFailureOrigin.manualButton.logLabel == "manual-button")
        #expect(PiPStartFailureOrigin.backgroundAutoStart.logLabel == "background-auto")
        #expect(PiPStartFailureOrigin.other.logLabel == "other")
        let originTokens = [
            PiPStartFailureOrigin.swipeDownPopUp,
            .manualButton, .backgroundAutoStart, .other,
        ].map(\.logLabel)
        #expect(Set(originTokens).count == originTokens.count)

        #expect(PiPStartFailureLanding.landOnMiniPlayerAndHome.logLabel == "land-mini-home")
        #expect(PiPStartFailureLanding.alreadyLanded.logLabel == "already-landed")
        #expect(PiPStartFailureLanding.keepCurrentPresentation.logLabel == "keep-presentation")
        let landingTokens = [
            PiPStartFailureLanding.landOnMiniPlayerAndHome,
            .alreadyLanded, .keepCurrentPresentation,
        ].map(\.logLabel)
        #expect(Set(landingTokens).count == landingTokens.count)
    }
}
