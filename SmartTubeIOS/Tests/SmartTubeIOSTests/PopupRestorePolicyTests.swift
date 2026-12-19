import Testing

@testable import SmartTubeIOS

/// W9 restore coherence decisions (pure — no UIKit, no WKWebView, no sleeps):
/// - `PopupRestorePolicy` (`TOSPlayerStateStore.swift`): after a swipe-down
///   pop-up start the TOS store sits in mini while PiP owns the web view, so
///   a mini expand tap must be blocked until the pop-up stops, and the
///   pop-up's tap-to-restore must land full-screen without resurrecting a
///   closed player.
/// - `PlayerPipelineExclusivityPolicy` (`TOSPlayerStateStore.swift`, pure
///   section): whichever of the
///   AVPlayer/TOS pipelines just entered full-screen stops the other, so a
///   direct open that bypasses PlayerRouter (DownloadsView) cannot leave
///   the other pipeline's audio playing underneath the cover.
@Suite("Pop-up restore policy (TOS store)")
struct PopupRestorePolicyTests {

    @Test("Mini expand tap blocked while a pop-up is active/starting")
    func miniExpandBlockedWhilePictureInPictureActive() {
        #expect(
            PopupRestorePolicy.miniExpandDecision(
                phase: .miniPlayer, isPictureInPictureActiveOrStarting: true)
                == .blockedByPictureInPicture)
    }

    @Test("Mini expand tap expands when no pop-up owns the web view")
    func miniExpandWithoutPictureInPicture() {
        #expect(
            PopupRestorePolicy.miniExpandDecision(
                phase: .miniPlayer, isPictureInPictureActiveOrStarting: false)
                == .expand)
    }

    @Test("Mini expand tap is a no-op outside the mini-player phase")
    func miniExpandOutsideMiniPlayer() {
        for phase in [PopupRestorePhase.hidden, PopupRestorePhase.fullScreen] {
            for pipActive in [false, true] {
                #expect(
                    PopupRestorePolicy.miniExpandDecision(
                        phase: phase, isPictureInPictureActiveOrStarting: pipActive)
                        == .none)
            }
        }
    }

    @Test("PiP tap-to-restore from mini lands full-screen")
    func pictureInPictureRestoreFromMiniExpands() {
        #expect(
            PopupRestorePolicy.pictureInPictureRestoreDecision(phase: .miniPlayer) == .expand)
    }

    @Test("PiP restore from full-screen is a no-op (cover never left)")
    func pictureInPictureRestoreFromFullScreenIsNoOp() {
        #expect(
            PopupRestorePolicy.pictureInPictureRestoreDecision(phase: .fullScreen) == .none)
    }

    @Test("PiP restore never resurrects a stopped player")
    func pictureInPictureRestoreFromHiddenIsNoOp() {
        #expect(
            PopupRestorePolicy.pictureInPictureRestoreDecision(phase: .hidden) == .none)
    }
}

@Suite("Player pipeline exclusivity (RootView covers)")
struct PlayerPipelineExclusivityPolicyTests {

    private func pipelineToStop(
        changedPipeline: PlayerPipelineExclusivityPolicy.Pipeline,
        changedPhase: PipelinePresentationPhase,
        otherPhase: PipelinePresentationPhase
    ) -> PlayerPipelineExclusivityPolicy.Pipeline? {
        PlayerPipelineExclusivityPolicy.pipelineToStop(
            changedPipeline: changedPipeline,
            changedPhase: changedPhase,
            otherPhase: otherPhase)
    }

    @Test("AVPlayer entering full-screen stops a minimized TOS pipeline")
    func avFullScreenStopsTOSMiniPlayer() {
        // The DownloadsView shape: direct AVPlayer play while TOS is mini.
        #expect(
            pipelineToStop(changedPipeline: .avPlayer, changedPhase: .fullScreen, otherPhase: .miniPlayer)
                == .tos)
    }

    @Test("TOS entering full-screen stops a minimized AVPlayer pipeline")
    func tosFullScreenStopsAVMiniPlayer() {
        #expect(
            pipelineToStop(changedPipeline: .tos, changedPhase: .fullScreen, otherPhase: .miniPlayer)
                == .avPlayer)
    }

    @Test("Full-screen entry also stops the other pipeline's full-screen")
    func fullScreenStopsOtherFullScreen() {
        #expect(
            pipelineToStop(changedPipeline: .avPlayer, changedPhase: .fullScreen, otherPhase: .fullScreen)
                == .tos)
        #expect(
            pipelineToStop(changedPipeline: .tos, changedPhase: .fullScreen, otherPhase: .fullScreen)
                == .avPlayer)
    }

    @Test("Entering mini or hidden never stops the other pipeline")
    func miniOrHiddenStopsNothing() {
        for changedPhase in [PipelinePresentationPhase.miniPlayer, .hidden] {
            for otherPhase in [PipelinePresentationPhase.hidden, .miniPlayer, .fullScreen] {
                #expect(
                    pipelineToStop(changedPipeline: .avPlayer, changedPhase: changedPhase, otherPhase: otherPhase)
                        == nil)
                #expect(
                    pipelineToStop(changedPipeline: .tos, changedPhase: changedPhase, otherPhase: otherPhase)
                        == nil)
            }
        }
    }

    @Test("Full-screen entry stops nothing when the other pipeline is already hidden")
    func fullScreenWithOtherHiddenStopsNothing() {
        // Router-ordered hand-offs stop the other pipeline first, so this
        // is the common case — the guards must stay silent (no stop loop).
        #expect(
            pipelineToStop(changedPipeline: .avPlayer, changedPhase: .fullScreen, otherPhase: .hidden) == nil)
        #expect(
            pipelineToStop(changedPipeline: .tos, changedPhase: .fullScreen, otherPhase: .hidden) == nil)
    }

    @Test("Exhaustive table: only the just-entered-full-screen case stops the other pipeline")
    func exhaustiveTable() {
        let phases: [PipelinePresentationPhase] = [.hidden, .miniPlayer, .fullScreen]
        for changedPipeline in [
            PlayerPipelineExclusivityPolicy.Pipeline.avPlayer, .tos,
        ] {
            for changedPhase in phases {
                for otherPhase in phases {
                    let expected: PlayerPipelineExclusivityPolicy.Pipeline? =
                        (changedPhase == .fullScreen && otherPhase != .hidden)
                        ? (changedPipeline == .avPlayer ? .tos : .avPlayer) : nil
                    #expect(
                        pipelineToStop(
                            changedPipeline: changedPipeline,
                            changedPhase: changedPhase,
                            otherPhase: otherPhase) == expected)
                }
            }
        }
    }
}
