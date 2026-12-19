import Foundation
import Testing

@testable import SmartTubeIOS

// MARK: - ShortsPiPStartDecisionTests (W11)
//
// Pure start-vs-fallback decision for the Shorts top-zone swipe-down PiP
// pop-up (see `ShortsPiPStartReducer`/`ShortsPiPContentSizePolicy` in
// `ShortsPiPController.swift`). No WKWebView, no AVKit, no sleeps: the view
// model samples availability booleans + controller phase at gesture release
// and the reducer picks exactly one outcome — start the single AVKit
// transplant now, or fall back to the W7 dismiss exactly as before W11.
// The standby case pins ADR-0008: a standby VM is never transplanted.

@Suite("Shorts PiP start decision")
struct ShortsPiPStartDecisionTests {

    private func decision(
        pipEnabled: Bool = true,
        supported: Bool = true,
        ready: Bool = true,
        standby: Bool = false,
        phase: ShortsPiPPhase = .idle,
        canStartNow: Bool = true
    ) -> ShortsPiPStartDecision {
        ShortsPiPStartReducer.decision(
            sample: ShortsPiPSwipeDownSample(
                isPipEnabled: pipEnabled,
                isSupported: supported,
                isReady: ready,
                isStandby: standby,
                phase: phase,
                canStartNow: canStartNow))
    }

    // MARK: - Start when everything is available and possible now

    @Test("All available + possible now starts the pop-up")
    func startWhenAvailableAndPossibleNow() {
        #expect(decision() == .startPiP)
    }

    // MARK: - Availability gates (idle phase): each one falls back to dismiss

    @Test("PiP setting off falls back to dismiss")
    func fallbackWhenPipDisabled() {
        #expect(decision(pipEnabled: false) == .fallBackToDismiss)
    }

    @Test("PiP unsupported (e.g. Simulator) falls back to dismiss")
    func fallbackWhenUnsupported() {
        #expect(decision(supported: false) == .fallBackToDismiss)
    }

    @Test("Player not ready falls back to dismiss")
    func fallbackWhenNotReady() {
        #expect(decision(ready: false) == .fallBackToDismiss)
    }

    @Test("Standby VM falls back — ADR-0008: never transplant a standby web view")
    func fallbackWhenStandby() {
        #expect(decision(standby: true) == .fallBackToDismiss)
    }

    @Test("Prepared controller not possible now falls back (no deferred start is parked)")
    func fallbackWhenNotPossibleNow() {
        #expect(decision(canStartNow: false) == .fallBackToDismiss)
    }

    // MARK: - Phase: already in flight means PiP path, never a second start or a dismiss

    @Test("Already starting takes the PiP path even with nothing else available")
    func startingTakesPiPPath() {
        #expect(
            decision(
                pipEnabled: false, supported: false, ready: false, standby: false,
                phase: .starting, canStartNow: false) == .startPiP)
    }

    @Test("Already active takes the PiP path (no dismiss under a live PiP window)")
    func activeTakesPiPPath() {
        #expect(decision(phase: .active, canStartNow: false) == .startPiP)
    }

    // MARK: - Phase derivation

    @Test("Phase derivation: active wins, then starting, else idle")
    func phaseDerivation() {
        #expect(ShortsPiPPhase.phase(isActive: false, isStarting: false) == .idle)
        #expect(ShortsPiPPhase.phase(isActive: false, isStarting: true) == .starting)
        #expect(ShortsPiPPhase.phase(isActive: true, isStarting: false) == .active)
        #expect(ShortsPiPPhase.phase(isActive: true, isStarting: true) == .active)
    }

    // MARK: - Exhaustive pin (availability × phase)

    @Test("All 96 availability×phase combinations map to exactly one outcome each")
    func exhaustiveTable() {
        var startCount = 0
        var fallbackCount = 0
        for pipEnabled in [false, true] {
            for supported in [false, true] {
                for ready in [false, true] {
                    for standby in [false, true] {
                        for canStartNow in [false, true] {
                            for phase in [ShortsPiPPhase.idle, .starting, .active] {
                                switch decision(
                                    pipEnabled: pipEnabled, supported: supported, ready: ready,
                                    standby: standby, phase: phase, canStartNow: canStartNow)
                                {
                                case .startPiP: startCount += 1
                                case .fallBackToDismiss: fallbackCount += 1
                                }
                            }
                        }
                    }
                }
            }
        }
        // Idle (32 combos): starts only for the one all-available combination.
        // Starting/active (64 combos): always the PiP path.
        #expect(startCount == 65)
        #expect(fallbackCount == 31)
        #expect(startCount + fallbackCount == 96)
    }
}

@Suite("Shorts PiP content size")
struct ShortsPiPContentSizeTests {

    @Test("9:16-ish Shorts surface yields a portrait PiP window at the same aspect")
    func portraitFromShortsFrame() {
        // 402×714 ≈ 9:16: 1920 × (1920·714/402) = 1920×3410, portrait.
        let size = ShortsPiPContentSizePolicy.size(width: 402, height: 714)
        #expect(size.width == 1920)
        #expect(size.height == 3410)
        #expect(size.height > size.width)
    }

    @Test("Exact 9:16 frame scales to 1080-wide portrait proportions")
    func exactNineSixteen() {
        let size = ShortsPiPContentSizePolicy.size(width: 360, height: 640)
        #expect(size.width == 1920)
        #expect(size.height == 3413)
    }

    @Test("Degenerate bounds fall back to portrait 1080×1920, never landscape")
    func degenerateFallsBackPortrait() {
        #expect(ShortsPiPContentSizePolicy.size(width: 0, height: 0) == CGSize(width: 1080, height: 1920))
        #expect(ShortsPiPContentSizePolicy.size(width: 0, height: 714) == CGSize(width: 1080, height: 1920))
        #expect(ShortsPiPContentSizePolicy.size(width: 402, height: 0) == CGSize(width: 1080, height: 1920))
    }

    @Test("Extreme aspects clamp to [0.25, 4.0] like TOS")
    func extremeAspectsClamp() {
        // Wider than 4:1 → clamped to 4:1 → 1920×480.
        #expect(ShortsPiPContentSizePolicy.size(width: 4000, height: 100) == CGSize(width: 1920, height: 480))
        // Taller than 1:0.25 → clamped to 0.25 → 1920×7680.
        #expect(ShortsPiPContentSizePolicy.size(width: 100, height: 4000) == CGSize(width: 1920, height: 7680))
    }
}
