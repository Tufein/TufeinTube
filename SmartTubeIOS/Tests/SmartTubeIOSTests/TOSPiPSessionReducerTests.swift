import Testing

@testable import SmartTubeIOS

/// Pure JS-PiP session transitions (see `TOSJSPiPSessionReducer` in
/// `TOSPlayerViewModel+PictureInPicture.swift`). No WKWebView, no sleeps:
/// stateDetectionJS can report one real transition twice (standard +
/// webkit listeners) and a document reload destroys the listeners without
/// reporting the exit, so duplicates must collapse to `.none` and reloads
/// must clear stale pending/active sessions.
@Suite("TOS JS PiP session reducer")
struct TOSPiPSessionReducerTests {

    // MARK: - Flag mapping

    @Test("Session state maps the view-model flags, active winning over pending")
    func stateMapping() {
        #expect(TOSJSPiPSessionReducer.state(isActive: false, isPending: false) == .inactive)
        #expect(TOSJSPiPSessionReducer.state(isActive: false, isPending: true) == .pending)
        #expect(TOSJSPiPSessionReducer.state(isActive: true, isPending: false) == .active)
        #expect(TOSJSPiPSessionReducer.state(isActive: true, isPending: true) == .active)
    }

    // MARK: - Enter

    @Test("Enter from inactive starts a JS session")
    func enterFromInactive() {
        let transition = TOSJSPiPSessionReducer.transition(from: .inactive, event: .enter)
        #expect(transition.newState == .active)
        #expect(transition.action == .enteredJS)
    }

    @Test("Enter from pending confirms the pending request")
    func enterFromPending() {
        let transition = TOSJSPiPSessionReducer.transition(from: .pending, event: .enter)
        #expect(transition.newState == .active)
        #expect(transition.action == .enteredJS)
    }

    @Test("Duplicate enter while active is a no-op (second listener report)")
    func duplicateEnterIsNoOp() {
        let transition = TOSJSPiPSessionReducer.transition(from: .active, event: .enter)
        #expect(transition.newState == .active)
        #expect(transition.action == .none)
    }

    // MARK: - Exit

    @Test("Exit from active ends the session and re-arms auto-PiP")
    func exitFromActive() {
        let transition = TOSJSPiPSessionReducer.transition(from: .active, event: .exit)
        #expect(transition.newState == .inactive)
        #expect(transition.action == .exitedJS)
    }

    @Test("Exit from pending abandons the in-flight request")
    func exitFromPending() {
        let transition = TOSJSPiPSessionReducer.transition(from: .pending, event: .exit)
        #expect(transition.newState == .inactive)
        #expect(transition.action == .exitedJS)
    }

    @Test("Duplicate exit while inactive is a no-op")
    func duplicateExitIsNoOp() {
        let transition = TOSJSPiPSessionReducer.transition(from: .inactive, event: .exit)
        #expect(transition.newState == .inactive)
        #expect(transition.action == .none)
    }

    // MARK: - Document reload (stale-flag clearing)

    @Test("Reload while active clears the stale session instead of sticking")
    func reloadFromActive() {
        let transition = TOSJSPiPSessionReducer.transition(from: .active, event: .documentReloaded)
        #expect(transition.newState == .inactive)
        #expect(transition.action == .clearedStaleOnReload)
    }

    @Test("Reload while pending clears the stale request")
    func reloadFromPending() {
        let transition = TOSJSPiPSessionReducer.transition(from: .pending, event: .documentReloaded)
        #expect(transition.newState == .inactive)
        #expect(transition.action == .clearedStaleOnReload)
    }

    @Test("Reload while inactive changes nothing")
    func reloadFromInactive() {
        let transition = TOSJSPiPSessionReducer.transition(from: .inactive, event: .documentReloaded)
        #expect(transition.newState == .inactive)
        #expect(transition.action == .none)
    }

    // MARK: - Full sequences (the mini-player → background pop-up chain)

    @Test("Duplicate reports around one enter/exit produce exactly one transition each")
    func duplicateReportsCollapse() {
        var state = TOSJSPiPSessionState.inactive
        var actions: [TOSJSPiPSessionAction] = []
        // Standard + webkit listeners both report enter, then both report exit.
        for event in [TOSJSPiPSessionEvent.enter, .enter, .exit, .exit] {
            let transition = TOSJSPiPSessionReducer.transition(from: state, event: event)
            state = transition.newState
            actions.append(transition.action)
        }
        #expect(state == .inactive)
        #expect(actions == [.enteredJS, .none, .exitedJS, .none])
    }

    @Test("Reload during JS PiP, then a fresh enter in the new document, still works")
    func reloadThenReenter() {
        var state = TOSJSPiPSessionState.active
        var reload = TOSJSPiPSessionReducer.transition(from: state, event: .documentReloaded)
        state = reload.newState
        #expect(reload.action == .clearedStaleOnReload)
        #expect(state == .inactive)

        reload = TOSJSPiPSessionReducer.transition(from: state, event: .enter)
        state = reload.newState
        #expect(reload.action == .enteredJS)
        #expect(state == .active)
    }
}
