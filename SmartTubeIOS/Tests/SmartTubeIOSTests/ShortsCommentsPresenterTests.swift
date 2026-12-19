import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - ShortsCommentsPresenterTests (V2)
//
// Pure resolver/gate tests for the Shorts comments button + sheet. The
// sheet itself reuses `CommentsOverlayView` + `CommentsController` as-is
// (covered by the existing comments suites); what is new here is only:
// which video id the sheet loads (VM id first, Shorts list fallback —
// mirroring how TOS/PlayerView load with their VM's current video id), and
// that Shorts paging stays suspended while the sheet is presented.

@Suite("Shorts Comments Presenter")
struct ShortsCommentsPresenterTests {

    private func videos(_ ids: [String]) -> [Video] {
        ids.map { Video(id: $0, title: "t-\($0)", channelTitle: "c") }
    }

    // MARK: - Video-id resolution

    @Test("Prefers the view model's current video id")
    func prefersVMVideoId() {
        let resolved = ShortsCommentsPresenter.resolveVideoId(
            vmVideoId: "vm-video", videos: videos(["a", "b"]), currentIndex: 1)
        #expect(resolved == "vm-video")
    }

    @Test("Falls back to the Short at the current index when the VM id is nil")
    func fallsBackToCurrentIndexNilVM() {
        let resolved = ShortsCommentsPresenter.resolveVideoId(
            vmVideoId: nil, videos: videos(["a", "b", "c"]), currentIndex: 2)
        #expect(resolved == "c")
    }

    @Test("Falls back when the VM id is empty or whitespace")
    func fallsBackWhenVMEmpty() {
        let list = videos(["a", "b"])
        #expect(ShortsCommentsPresenter.resolveVideoId(vmVideoId: "", videos: list, currentIndex: 0) == "a")
        #expect(ShortsCommentsPresenter.resolveVideoId(vmVideoId: "  ", videos: list, currentIndex: 1) == "b")
    }

    @Test("Returns nil when no VM id and the index is out of bounds")
    func nilWhenUnresolvable() {
        #expect(ShortsCommentsPresenter.resolveVideoId(vmVideoId: nil, videos: [], currentIndex: 0) == nil)
        #expect(ShortsCommentsPresenter.resolveVideoId(vmVideoId: "", videos: videos(["a"]), currentIndex: 1) == nil)
        #expect(ShortsCommentsPresenter.resolveVideoId(vmVideoId: nil, videos: videos(["a"]), currentIndex: -1) == nil)
    }

    @Test("VM id wins even when the list index is stale")
    func vmIdWinsOverStaleIndex() {
        let resolved = ShortsCommentsPresenter.resolveVideoId(
            vmVideoId: "playing", videos: videos(["a"]), currentIndex: 9)
        #expect(resolved == "playing")
    }

    // MARK: - Paging gate

    @Test("Paging is allowed when no comments sheet is presented")
    func pagingAllowedWhenClosed() {
        #expect(ShortsCommentsPresenter.allowsPaging(commentsPresented: false))
    }

    @Test("Paging is suspended while the comments sheet is presented")
    func pagingBlockedWhenPresented() {
        #expect(!ShortsCommentsPresenter.allowsPaging(commentsPresented: true))
    }

    // MARK: - Accessibility identifiers

    @Test("Shorts comments identifiers are pinned and collision-free")
    func commentsIdentifiersPinned() {
        #expect(AccessibilityID.Shorts.commentsButton == "shorts.commentsButton")
        #expect(AccessibilityID.Shorts.commentsOverlay == "shorts.commentsOverlay")
        let ids: [String] = [
            AccessibilityID.Shorts.commentsButton,
            AccessibilityID.Shorts.commentsOverlay,
            // Pre-existing Shorts neighbours these must not collide with.
            AccessibilityID.Shorts.muteButton,
            AccessibilityID.Shorts.loopButton,
            AccessibilityID.Shorts.skipToast,
            AccessibilityID.TOSPlayer.commentsOverlay,
            AccessibilityID.Comments.overlayRetryButton,
        ]
        #expect(Set(ids).count == ids.count)
        #expect(ids.allSatisfy { !$0.isEmpty })
    }

    @Test("Comment bubble symbol comes from the AppSymbol registry")
    func commentsSymbolPinned() {
        #expect(AppSymbol.bubbleLeftAndBubbleRight == "bubble.left.and.bubble.right")
    }
}
