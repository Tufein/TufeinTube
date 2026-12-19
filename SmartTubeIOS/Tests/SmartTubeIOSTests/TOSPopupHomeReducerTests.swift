import Testing

@testable import SmartTubeIOS

/// Pure W9 ordering for a TOS swipe-down release (see `TOSPopupHomeReducer`
/// in `TOSPlayerViewModel+PictureInPicture.swift`). No WKWebView, no AVKit,
/// no sleeps: release intent + pop-up start result map onto the ordered
/// actions `[.minimize, .goHome]` exactly once on both the popup and the
/// fallback path, and onto no actions at all without dismiss intent
/// (spring-back under threshold).
@Suite("TOS swipe-down pop-up → mini + Home reducer")
struct TOSPopupHomeReducerTests {

    private func outcome(hasDismissIntent: Bool, popupStarted: Bool) -> TOSPopupHomeOutcome {
        TOSPopupHomeReducer.outcome(
            hasDismissIntent: hasDismissIntent, popupStarted: popupStarted)
    }

    // MARK: - Granted release: minimize, then Home, on both paths

    @Test("Pop-up started: [.minimize, .goHome] in order, popup path")
    func grantedWithPopupStarted() {
        let result = outcome(hasDismissIntent: true, popupStarted: true)
        #expect(result.actions == [.minimize, .goHome])
        #expect(result.path == .popup)
        #expect(result.path?.logLabel == "popup")
    }

    @Test("Pop-up unavailable (fallback): same ordered actions, fallback path")
    func grantedWithFallback() {
        let result = outcome(hasDismissIntent: true, popupStarted: false)
        #expect(result.actions == [.minimize, .goHome])
        #expect(result.path == .fallback)
        #expect(result.path?.logLabel == "fallback")
    }

    // MARK: - No dismiss intent: nothing happens

    @Test("Spring-back (no dismiss intent) never minimizes or navigates, popup flag irrelevant")
    func noDismissIntentIsNoOp() {
        for popupStarted in [true, false] {
            let result = outcome(hasDismissIntent: false, popupStarted: popupStarted)
            #expect(result.actions.isEmpty)
            #expect(result.path == nil)
        }
    }

    // MARK: - Exactly once per granted release

    @Test("Granted releases contain minimize and goHome exactly once each, minimize first")
    func grantedActionsExactlyOnceAndOrdered() {
        for popupStarted in [true, false] {
            let actions = outcome(hasDismissIntent: true, popupStarted: popupStarted).actions
            #expect(actions.filter { $0 == .minimize }.count == 1)
            #expect(actions.filter { $0 == .goHome }.count == 1)
            #expect(actions.first == .minimize)
            #expect(actions.last == .goHome)
        }
    }

    @Test("All intent/start combinations map to exactly one outcome each")
    func exhaustiveTable() {
        var granted = 0
        var sprungBack = 0
        for hasDismissIntent in [false, true] {
            for popupStarted in [false, true] {
                let result = outcome(
                    hasDismissIntent: hasDismissIntent, popupStarted: popupStarted)
                if hasDismissIntent {
                    granted += 1
                    #expect(result.actions == [.minimize, .goHome])
                    #expect(result.path == (popupStarted ? .popup : .fallback))
                } else {
                    sprungBack += 1
                    #expect(result.actions.isEmpty)
                    #expect(result.path == nil)
                }
            }
        }
        #expect(granted == 2)
        #expect(sprungBack == 2)
    }
}
