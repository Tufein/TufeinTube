import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - GesturePopupReleaseActionTests (W9 gesture-popup-home)
//
// Decision table for the pure popup-release-to-Home composition on top of
// the W8 `PopupStartDecision`. A successful release (PiP started or mini
// fallback) must yield exactly one `.goHome`; every non-dismiss intent
// must never navigate. The W7/W8 decisions themselves stay unchanged.

@Suite("GesturePolicy PopupReleaseAction (W9)")
struct GesturePopupReleaseActionTests {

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

    private func evaluateRelease(
        intent: SwipeDownIntent = .dismiss,
        hasController: Bool = true,
        canStartPictureInPicture: Bool = true,
        isPlayerItemReady: Bool = true,
        isPiPEnabled: Bool = true,
        isPiPAlreadyActive: Bool = false,
        isPiPSupportedOnPlatform: Bool = true
    ) -> PopupReleaseAction {
        PopupReleaseAction.evaluateRelease(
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

    /// Inputs that fall back, one per `PopupStartFallbackReason`.
    private var fallbackInputs: [(PopupStartInput, PopupStartFallbackReason)] {
        [
            (input(isPiPSupportedOnPlatform: false), .unsupportedPlatform),
            (input(isPiPEnabled: false), .disabledBySetting),
            (input(isPiPAlreadyActive: true), .alreadyActive),
            (input(hasController: false), .noController),
            (input(canStartPictureInPicture: false), .noController),
            (input(isPlayerItemReady: false), .noItem),
        ]
    }

    @Test("Every W8 decision maps to its W9 release action")
    func decisionMapping() {
        struct MappingCase {
            let decision: PopupStartDecision
            let expectedAction: PopupReleaseAction
            let expectedNavigation: PopupHomeNavigation
        }
        let cases: [MappingCase] = [
            MappingCase(decision: .none, expectedAction: .none, expectedNavigation: .none),
            MappingCase(
                decision: .startPiP, expectedAction: .openPopupThenGoHome,
                expectedNavigation: .goHome),
            MappingCase(
                decision: .fallBackToMini(reason: .unsupportedPlatform),
                expectedAction: .miniFallbackThenGoHome(reason: .unsupportedPlatform),
                expectedNavigation: .goHome),
            MappingCase(
                decision: .fallBackToMini(reason: .disabledBySetting),
                expectedAction: .miniFallbackThenGoHome(reason: .disabledBySetting),
                expectedNavigation: .goHome),
            MappingCase(
                decision: .fallBackToMini(reason: .alreadyActive),
                expectedAction: .miniFallbackThenGoHome(reason: .alreadyActive),
                expectedNavigation: .goHome),
            MappingCase(
                decision: .fallBackToMini(reason: .noController),
                expectedAction: .miniFallbackThenGoHome(reason: .noController),
                expectedNavigation: .goHome),
            MappingCase(
                decision: .fallBackToMini(reason: .noItem),
                expectedAction: .miniFallbackThenGoHome(reason: .noItem),
                expectedNavigation: .goHome),
        ]
        for mappingCase in cases {
            #expect(PopupReleaseAction(decision: mappingCase.decision) == mappingCase.expectedAction)
            #expect(mappingCase.decision.releaseAction == mappingCase.expectedAction)
            #expect(mappingCase.expectedAction.homeNavigation == mappingCase.expectedNavigation)
            #expect(
                mappingCase.expectedAction.navigatesHome
                    == (mappingCase.expectedNavigation == .goHome))
        }
    }

    @Test("Granted swipe-down with every PiP fact good opens the popup then goes Home")
    func openPopupThenGoHome() {
        #expect(evaluateRelease() == .openPopupThenGoHome)
        #expect(PopupReleaseAction.evaluateRelease(input()) == .openPopupThenGoHome)
        #expect(evaluateRelease().homeNavigation == .goHome)
        #expect(evaluateRelease().navigatesHome)
    }

    @Test("Each fallback reason still falls back to mini and goes Home exactly once")
    func eachFallbackReasonGoesHome() {
        for (candidate, reason) in fallbackInputs {
            let expected = PopupReleaseAction.miniFallbackThenGoHome(reason: reason)
            #expect(PopupStartDecision.evaluate(candidate) == .fallBackToMini(reason: reason))
            let action = PopupReleaseAction.evaluateRelease(candidate)
            #expect(action == expected)
            // One action value carries one `.goHome` — never zero for a
            // fallback release, and never a second navigation instruction.
            #expect(action.homeNavigation == .goHome)
            #expect(action.navigatesHome)
        }
    }

    @Test("Non-dismiss intents never navigate, whatever the PiP facts")
    func nonDismissIntentsNeverNavigate() {
        let intents: [SwipeDownIntent] = [
            .ignore, .track(progress: 0), .track(progress: 0.5), .track(progress: 1),
        ]
        let factVariants: [PopupStartInput] = [
            input(),
            input(hasController: false, isPiPEnabled: false, isPiPSupportedOnPlatform: false),
            input(isPlayerItemReady: false, isPiPAlreadyActive: true),
        ]
        for intent in intents {
            for facts in factVariants {
                let candidate = PopupStartInput(
                    intent: intent,
                    hasController: facts.hasController,
                    canStartPictureInPicture: facts.canStartPictureInPicture,
                    isPlayerItemReady: facts.isPlayerItemReady,
                    isPiPEnabled: facts.isPiPEnabled,
                    isPiPAlreadyActive: facts.isPiPAlreadyActive,
                    isPiPSupportedOnPlatform: facts.isPiPSupportedOnPlatform
                )
                let action = PopupReleaseAction.evaluateRelease(candidate)
                #expect(action == .none)
                #expect(action.homeNavigation == .none)
                #expect(!action.navigatesHome)
            }
        }
        #expect(evaluateRelease(intent: .ignore) == .none)
        #expect(evaluateRelease(intent: .track(progress: 1)) == .none)
    }

    @Test("Repeating an evaluation is idempotent: one input, one stable action")
    func repeatedEvaluationIsIdempotent() {
        let candidates: [PopupStartInput] = [
            input(),
            input(intent: .ignore),
            input(intent: .track(progress: 1)),
            input(isPiPSupportedOnPlatform: false),
            input(isPiPEnabled: false),
            input(isPiPAlreadyActive: true),
            input(hasController: false),
            input(isPlayerItemReady: false),
        ]
        for candidate in candidates {
            let first = PopupReleaseAction.evaluateRelease(candidate)
            // The composed and direct paths agree on every repetition:
            // evaluating again can never yield a second, distinct
            // navigation instruction for the same release.
            for _ in 0..<5 {
                #expect(PopupReleaseAction.evaluateRelease(candidate) == first)
                #expect(
                    PopupReleaseAction(decision: PopupStartDecision.evaluate(candidate)) == first)
                #expect(PopupStartDecision.evaluate(candidate).releaseAction == first)
            }
            let goHomeValues = [first].filter { $0.homeNavigation == .goHome }
            #expect(goHomeValues.count <= 1)
        }
    }

    @Test("Full release decision table mirrors W8, with go-Home on both outcomes")
    func releaseDecisionTable() {
        let cases: [(PopupStartInput, PopupReleaseAction)] = [
            (input(), .openPopupThenGoHome),
            (input(intent: .ignore), .none),
            (input(intent: .track(progress: 0.25)), .none),
            (
                input(isPiPSupportedOnPlatform: false),
                .miniFallbackThenGoHome(reason: .unsupportedPlatform)
            ),
            (
                input(isPiPEnabled: false),
                .miniFallbackThenGoHome(reason: .disabledBySetting)
            ),
            (
                input(isPiPAlreadyActive: true),
                .miniFallbackThenGoHome(reason: .alreadyActive)
            ),
            (
                input(hasController: false),
                .miniFallbackThenGoHome(reason: .noController)
            ),
            (
                input(canStartPictureInPicture: false),
                .miniFallbackThenGoHome(reason: .noController)
            ),
            (
                input(isPlayerItemReady: false),
                .miniFallbackThenGoHome(reason: .noItem)
            ),
            (
                input(intent: .ignore, isPiPEnabled: false, isPiPSupportedOnPlatform: false),
                .none
            ),
            (
                input(isPiPEnabled: false, isPiPAlreadyActive: true, isPiPSupportedOnPlatform: false),
                .miniFallbackThenGoHome(reason: .unsupportedPlatform)
            ),
            (
                input(hasController: false, isPiPEnabled: false, isPiPAlreadyActive: true),
                .miniFallbackThenGoHome(reason: .disabledBySetting)
            ),
            (
                input(hasController: false, isPlayerItemReady: false, isPiPAlreadyActive: true),
                .miniFallbackThenGoHome(reason: .alreadyActive)
            ),
            (
                input(hasController: false, isPlayerItemReady: false),
                .miniFallbackThenGoHome(reason: .noController)
            ),
        ]
        for (candidate, expected) in cases {
            let action = PopupReleaseAction.evaluateRelease(candidate)
            #expect(action == expected)
            #expect(action.navigatesHome == (expected != .none))
        }
    }

    @Test("The W7 intent flows through unchanged: dismiss goes Home, the rest does not")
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
        // Past-threshold release -> .dismiss -> popup, then Home once.
        let release = SwipeDownIntent.releaseIntent(for: drag(translationY: 120))
        #expect(release == .dismiss)
        #expect(evaluateRelease(intent: release) == .openPopupThenGoHome)
        // Sub-threshold spring-back -> .ignore -> no navigation.
        let shortRelease = SwipeDownIntent.releaseIntent(for: drag(translationY: 40))
        #expect(shortRelease == .ignore)
        #expect(evaluateRelease(intent: shortRelease) == .none)
        #expect(!evaluateRelease(intent: shortRelease).navigatesHome)
        // Mid-drag tracking is never a release decision.
        let tracking = SwipeDownIntent.trackingIntent(for: drag(translationY: 200, velocityY: 2000))
        #expect(tracking == .track(progress: 200.0 / 220.0))
        #expect(evaluateRelease(intent: tracking) == .none)
        // A granted release with PiP unavailable falls back to mini, then Home.
        let fallback = evaluateRelease(intent: release, isPiPSupportedOnPlatform: false)
        #expect(fallback == .miniFallbackThenGoHome(reason: .unsupportedPlatform))
        #expect(fallback.homeNavigation == .goHome)
    }
}
