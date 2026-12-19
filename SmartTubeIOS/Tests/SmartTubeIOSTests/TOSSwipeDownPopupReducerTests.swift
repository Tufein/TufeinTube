import Testing

@testable import SmartTubeIOS

/// Pure pop-up-vs-fallback decision for a TOS swipe-down release (W8, see
/// `TOSSwipeDownPopupReducer` in `TOSPlayerViewModel+PictureInPicture.swift`).
/// No WKWebView, no AVKit, no sleeps: the view model samples availability
/// booleans at gesture release and this reducer picks exactly one outcome —
/// AVKit transplant start first, JS enter second, already-starting, or the
/// W7 mini-player fallback.
@Suite("TOS swipe-down pop-up reducer")
struct TOSSwipeDownPopupReducerTests {

    private func decision(
        pipEnabled: Bool = true,
        alreadyStarting: Bool = false,
        avkitNow: Bool = false,
        jsEnter: Bool = false
    ) -> TOSSwipeDownPopupDecision {
        TOSSwipeDownPopupReducer.decision(
            isPipEnabled: pipEnabled,
            isPictureInPictureActiveOrStarting: alreadyStarting,
            canStartAVKitNow: avkitNow,
            canEnterJSPiP: jsEnter)
    }

    // MARK: - AVKit first

    @Test("Prepared and possible AVKit wins over JS (programmatic start from the release)")
    func avkitWinsOverJS() {
        #expect(decision(avkitNow: true, jsEnter: true) == .startAVKitPiP)
    }

    @Test("AVKit possible now starts even when JS enter is unavailable")
    func avkitNowWithoutJS() {
        #expect(decision(avkitNow: true, jsEnter: false) == .startAVKitPiP)
    }

    // MARK: - JS second

    @Test("AVKit not possible now falls through to the existing JS enter")
    func jsWhenAVKitNotPossibleNow() {
        #expect(decision(avkitNow: false, jsEnter: true) == .startJSPiP)
    }

    // MARK: - Mini-player fallback

    @Test("Neither path available falls back to the mini-player")
    func fallbackWhenNothingAvailable() {
        #expect(decision(avkitNow: false, jsEnter: false) == .fallBackToMini)
    }

    @Test("PiP setting off falls back even when both paths look available")
    func fallbackWhenPipDisabled() {
        #expect(decision(pipEnabled: false, avkitNow: true, jsEnter: true) == .fallBackToMini)
    }

    // MARK: - Already starting (exactly one attempt)

    @Test("Already active/starting never starts a second pop-up")
    func alreadyStartingWins() {
        #expect(decision(alreadyStarting: true, avkitNow: true, jsEnter: true) == .alreadyStarting)
    }

    @Test("Already starting is not minimized over even with PiP since disabled")
    func alreadyStartingBeatsPipDisabled() {
        #expect(decision(pipEnabled: false, alreadyStarting: true) == .alreadyStarting)
    }

    // MARK: - Exhaustive pin

    @Test("All 16 availability combinations map to exactly one outcome each")
    func exhaustiveTable() {
        var counts: [TOSSwipeDownPopupDecision: Int] = [:]
        for pipEnabled in [false, true] {
            for alreadyStarting in [false, true] {
                for avkitNow in [false, true] {
                    for jsEnter in [false, true] {
                        let outcome = decision(
                            pipEnabled: pipEnabled, alreadyStarting: alreadyStarting,
                            avkitNow: avkitNow, jsEnter: jsEnter)
                        counts[outcome, default: 0] += 1
                    }
                }
            }
        }
        // 8 already-starting combos; of the rest, PiP-off (4) plus
        // neither-available (1) fall back; AVKit-now (2) and JS-only (1) start.
        #expect(counts[.alreadyStarting] == 8)
        #expect(counts[.fallBackToMini] == 5)
        #expect(counts[.startAVKitPiP] == 2)
        #expect(counts[.startJSPiP] == 1)
        #expect(counts.values.reduce(0, +) == 16)
    }
}
