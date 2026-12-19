import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - GesturePopupStartDecisionTests (W8 gesture-policy2)
//
// Decision table for the pure pop-up-vs-fallback policy. The swipe intent is
// an input (already granted by the W7 SwipeDownIntent policy); these tests
// pin how TOS/AVPlayer must turn a granted release into .startPiP, a typed
// .fallBackToMini(reason:), or .none.

@Suite("GesturePolicy PopupStartDecision (W8)")
struct GesturePopupStartDecisionTests {

    private func input(
        intent: SwipeDownIntent = .dismiss,
        hasController: Bool = true,
        canStartPictureInPicture: Bool = true,
        isPlayerItemReady: Bool = true,
        isPiPEnabled: Bool = true,
        isPiPAlreadyActive: Bool = false,
        isPiPSupportedOnPlatform: Bool = true
    ) -> PopupStartInput {
        PopupStartInput(
            intent: intent,
            hasController: hasController,
            canStartPictureInPicture: canStartPictureInPicture,
            isPlayerItemReady: isPlayerItemReady,
            isPiPEnabled: isPiPEnabled,
            isPiPAlreadyActive: isPiPAlreadyActive,
            isPiPSupportedOnPlatform: isPiPSupportedOnPlatform
        )
    }

    private func evaluate(
        intent: SwipeDownIntent = .dismiss,
        hasController: Bool = true,
        canStartPictureInPicture: Bool = true,
        isPlayerItemReady: Bool = true,
        isPiPEnabled: Bool = true,
        isPiPAlreadyActive: Bool = false,
        isPiPSupportedOnPlatform: Bool = true
    ) -> PopupStartDecision {
        PopupStartDecision.evaluate(
            input(
                intent: intent,
                hasController: hasController,
                canStartPictureInPicture: canStartPictureInPicture,
                isPlayerItemReady: isPlayerItemReady,
                isPiPEnabled: isPiPEnabled,
                isPiPAlreadyActive: isPiPAlreadyActive,
                isPiPSupportedOnPlatform: isPiPSupportedOnPlatform
            ))
    }

    @Test("Granted swipe-down with every PiP fact good starts PiP")
    func startPiPWhenAllFactsGood() {
        #expect(evaluate() == .startPiP)
        #expect(PopupStartDecision.evaluate(input()) == .startPiP)
    }

    @Test("Non-dismiss intents are a no-op, whatever the PiP facts")
    func nonDismissIntentsAreNone() {
        #expect(evaluate(intent: .ignore) == .none)
        #expect(evaluate(intent: .track(progress: 0)) == .none)
        #expect(evaluate(intent: .track(progress: 0.5)) == .none)
        // Even at full tracking progress, only a release-dismiss may act.
        #expect(evaluate(intent: .track(progress: 1)) == .none)
        // Intent wins over every PiP blocker: no fallback mini either.
        let allBlocked = input(
            intent: .ignore,
            hasController: false,
            canStartPictureInPicture: false,
            isPlayerItemReady: false,
            isPiPEnabled: false,
            isPiPAlreadyActive: true,
            isPiPSupportedOnPlatform: false
        )
        #expect(PopupStartDecision.evaluate(allBlocked) == .none)
        let trackingBlocked = input(
            intent: .track(progress: 1),
            hasController: false,
            isPiPEnabled: false,
            isPiPSupportedOnPlatform: false
        )
        #expect(PopupStartDecision.evaluate(trackingBlocked) == .none)
    }

    @Test("Platform without PiP support falls back as unsupportedPlatform")
    func unsupportedPlatform() {
        #expect(evaluate(isPiPSupportedOnPlatform: false) == .fallBackToMini(reason: .unsupportedPlatform))
    }

    @Test("pipEnabled setting off falls back as disabledBySetting")
    func disabledBySetting() {
        #expect(evaluate(isPiPEnabled: false) == .fallBackToMini(reason: .disabledBySetting))
    }

    @Test("Already-active PiP falls back as alreadyActive and stays idempotent")
    func alreadyActive() {
        #expect(evaluate(isPiPAlreadyActive: true) == .fallBackToMini(reason: .alreadyActive))
        // Evaluating the same already-active release twice never escalates
        // to a second start: the decision is a pure, stable fallback.
        let active = input(isPiPAlreadyActive: true)
        #expect(PopupStartDecision.evaluate(active) == .fallBackToMini(reason: .alreadyActive))
        #expect(PopupStartDecision.evaluate(active) == .fallBackToMini(reason: .alreadyActive))
        // Clearing only the already-active flag is what unlocks the start.
        #expect(evaluate(isPiPAlreadyActive: false) == .startPiP)
    }

    @Test("Missing or not-ready controller falls back as noController")
    func noController() {
        #expect(evaluate(hasController: false) == .fallBackToMini(reason: .noController))
        // Controller exists but cannot start right now (not possible yet):
        // same usable-controller reason, no separate vocabulary.
        #expect(evaluate(canStartPictureInPicture: false) == .fallBackToMini(reason: .noController))
        #expect(
            evaluate(hasController: false, canStartPictureInPicture: false)
                == .fallBackToMini(reason: .noController))
    }

    @Test("No ready player item falls back as noItem")
    func noItem() {
        #expect(evaluate(isPlayerItemReady: false) == .fallBackToMini(reason: .noItem))
    }

    @Test("Simultaneous blockers report the highest-precedence reason")
    func precedence() {
        // Unsupported beats disabled, already-active, controller and item.
        #expect(
            evaluate(
                hasController: false,
                canStartPictureInPicture: false,
                isPlayerItemReady: false,
                isPiPEnabled: false,
                isPiPAlreadyActive: true,
                isPiPSupportedOnPlatform: false
            ) == .fallBackToMini(reason: .unsupportedPlatform))
        // Disabled-by-setting beats already-active, controller and item.
        #expect(
            evaluate(
                hasController: false,
                isPlayerItemReady: false,
                isPiPEnabled: false,
                isPiPAlreadyActive: true
            ) == .fallBackToMini(reason: .disabledBySetting))
        // Already-active beats controller and item (idempotence first).
        #expect(
            evaluate(
                hasController: false,
                isPlayerItemReady: false,
                isPiPAlreadyActive: true
            ) == .fallBackToMini(reason: .alreadyActive))
        // No usable controller beats no ready item.
        #expect(
            evaluate(hasController: false, isPlayerItemReady: false)
                == .fallBackToMini(reason: .noController))
        #expect(
            evaluate(canStartPictureInPicture: false, isPlayerItemReady: false)
                == .fallBackToMini(reason: .noController))
    }

    @Test("Full decision table")
    func decisionTable() {
        let cases: [(PopupStartInput, PopupStartDecision)] = [
            (input(), .startPiP),
            (input(intent: .ignore), .none),
            (input(intent: .track(progress: 0.25)), .none),
            (input(isPiPSupportedOnPlatform: false), .fallBackToMini(reason: .unsupportedPlatform)),
            (input(isPiPEnabled: false), .fallBackToMini(reason: .disabledBySetting)),
            (input(isPiPAlreadyActive: true), .fallBackToMini(reason: .alreadyActive)),
            (input(hasController: false), .fallBackToMini(reason: .noController)),
            (input(canStartPictureInPicture: false), .fallBackToMini(reason: .noController)),
            (input(isPlayerItemReady: false), .fallBackToMini(reason: .noItem)),
            (
                input(intent: .ignore, isPiPEnabled: false, isPiPSupportedOnPlatform: false),
                .none
            ),
            (
                input(isPiPEnabled: false, isPiPAlreadyActive: true, isPiPSupportedOnPlatform: false),
                .fallBackToMini(reason: .unsupportedPlatform)
            ),
            (
                input(hasController: false, isPiPEnabled: false, isPiPAlreadyActive: true),
                .fallBackToMini(reason: .disabledBySetting)
            ),
            (
                input(hasController: false, isPlayerItemReady: false, isPiPAlreadyActive: true),
                .fallBackToMini(reason: .alreadyActive)
            ),
            (
                input(hasController: false, isPlayerItemReady: false),
                .fallBackToMini(reason: .noController)
            ),
        ]
        for (candidate, expected) in cases {
            #expect(PopupStartDecision.evaluate(candidate) == expected)
        }
    }

    @Test("The W7 intent flows through unchanged: dismiss acts, the rest is none")
    func swipeDownIntentIntegration() {
        func drag(translationY: Double, velocityY: Double = 0) -> SwipeDownInput {
            SwipeDownInput(
                translationX: 0,
                translationY: translationY,
                velocityY: velocityY,
                startLocationYFraction: 0.5,
                surfaceHeight: 800
            )
        }
        // Past-threshold release -> .dismiss -> PiP starts.
        let release = SwipeDownIntent.releaseIntent(for: drag(translationY: 120))
        #expect(release == .dismiss)
        #expect(evaluate(intent: release) == .startPiP)
        // Sub-threshold release -> .ignore -> no-op.
        let shortRelease = SwipeDownIntent.releaseIntent(for: drag(translationY: 40))
        #expect(shortRelease == .ignore)
        #expect(evaluate(intent: shortRelease) == .none)
        // Mid-drag tracking is never a release decision.
        let tracking = SwipeDownIntent.trackingIntent(for: drag(translationY: 200, velocityY: 2000))
        #expect(tracking == .track(progress: 200.0 / 220.0))
        #expect(evaluate(intent: tracking) == .none)
        // A granted release with PiP unavailable falls back to mini.
        #expect(
            evaluate(intent: release, isPiPSupportedOnPlatform: false)
                == .fallBackToMini(reason: .unsupportedPlatform))
    }
}
