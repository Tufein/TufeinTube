import Foundation
import SmartTubeIOSCore
import Testing

@testable import SmartTubeIOS

// MARK: - ShortsDoubleTapLikeTests (W15)
//
// Pure resolution logic for double-tap-like (`ShortsDoubleTapLikePolicy`,
// ShortsPlayerView+Overlay.swift) plus the ShortsEmbedPlayerViewModel like
// wiring (shared LikeDislikeController, reset/seed per Short in loadShort).
//
// `vm.like()` itself is deliberately NOT called here: it fires a real
// InnerTube like request (LikeDislikeController has no fake seam), and unit
// tests must not touch the network. The controller's optimistic/rollback
// behaviour is the TOS/AVPlayer-proven shared path; these tests pin the
// Shorts-side resolution and per-Short status bookkeeping around it.

@Suite("Shorts double-tap-like policy")
struct ShortsDoubleTapLikePolicyTests {

    private func shouldToggle(
        pointY: CGFloat = 400,
        screenHeight: CGFloat = 800,
        isPaused: Bool = false,
        commentsPresented: Bool = false,
        isSignedIn: Bool = true,
        currentIndex: Int = 1,
        videoCount: Int = 3
    ) -> Bool {
        ShortsDoubleTapLikePolicy.shouldToggleLike(
            .init(
                pointY: pointY,
                screenHeight: screenHeight,
                isPaused: isPaused,
                commentsPresented: commentsPresented,
                isSignedIn: isSignedIn,
                currentIndex: currentIndex,
                videoCount: videoCount
            ))
    }

    @Test("double-tap mid-screen while playing toggles like")
    func midScreenWhilePlaying() {
        #expect(shouldToggle() == true)
    }

    @Test("double-tap works at first and last index")
    func atPagerBounds() {
        #expect(shouldToggle(currentIndex: 0) == true)
        #expect(shouldToggle(currentIndex: 2) == true)
    }

    @Test("paused double-tap in the native-controls zone does not toggle (WKWebView owns it)")
    func pausedInNativeControlsZone() {
        // 0.95 * 800 = 760 — inside the bottom ~12% native controls bar.
        #expect(shouldToggle(pointY: 760, isPaused: true) == false)
    }

    @Test("paused double-tap above the native-controls zone still toggles")
    func pausedAboveNativeControlsZone() {
        // 0.80 * 800 = 640 — above the 0.88 fraction.
        #expect(shouldToggle(pointY: 640, isPaused: true) == true)
    }

    @Test("playing double-tap in the bottom zone still toggles (pass-through is paused-only, like onTap)")
    func playingInBottomZone() {
        #expect(shouldToggle(pointY: 760, isPaused: false) == true)
    }

    @Test("no toggle while the comments sheet is presented")
    func commentsPresentedBlocks() {
        #expect(shouldToggle(commentsPresented: true) == false)
    }

    @Test("no toggle while signed out (mirrors TOS like-row gating)")
    func signedOutBlocks() {
        #expect(shouldToggle(isSignedIn: false) == false)
    }

    @Test("no toggle when the current index is out of bounds")
    func outOfBoundsIndexBlocks() {
        #expect(shouldToggle(currentIndex: 3) == false)
        #expect(shouldToggle(currentIndex: -1) == false)
        #expect(shouldToggle(currentIndex: 0, videoCount: 0) == false)
    }

    @Test("no toggle with a degenerate screen height")
    func degenerateHeightBlocks() {
        #expect(shouldToggle(screenHeight: 0) == false)
    }

    @Test("toggleTargetIndex returns the current index only when in bounds")
    func toggleTargetIndexResolution() {
        #expect(ShortsDoubleTapLikePolicy.toggleTargetIndex(currentIndex: 0, videoCount: 1) == 0)
        #expect(ShortsDoubleTapLikePolicy.toggleTargetIndex(currentIndex: 2, videoCount: 3) == 2)
        #expect(ShortsDoubleTapLikePolicy.toggleTargetIndex(currentIndex: 3, videoCount: 3) == nil)
        #expect(ShortsDoubleTapLikePolicy.toggleTargetIndex(currentIndex: -1, videoCount: 3) == nil)
        #expect(ShortsDoubleTapLikePolicy.toggleTargetIndex(currentIndex: 0, videoCount: 0) == nil)
    }

    @Test("native-controls fraction is the shared bottom-zone boundary")
    func nativeControlsFraction() {
        #expect(ShortsDoubleTapLikePolicy.nativeControlsTopFraction == 0.88)
        // Exactly at the boundary is NOT inside the zone (single-tap uses `>`).
        #expect(shouldToggle(pointY: 704, isPaused: true) == true)
        #expect(shouldToggle(pointY: 705, isPaused: true) == false)
    }
}

#if !os(tvOS)
@MainActor
@Suite("ShortsEmbedPlayerViewModel like wiring")
struct ShortsEmbedLikeWiringTests {

    @Test("fresh VM starts with no like status")
    func initialLikeStatusIsNone() {
        let vm = ShortsEmbedPlayerViewModel(api: InnerTubeAPI())
        #expect(vm.likeStatus == .none)
    }

    @Test("likeStatus forwards the shared controller's status")
    func likeStatusForwardsController() {
        let vm = ShortsEmbedPlayerViewModel(api: InnerTubeAPI())
        vm.likeDislike.setLikeStatus(.like)
        #expect(vm.likeStatus == .like)
        vm.likeDislike.setLikeStatus(.dislike)
        #expect(vm.likeStatus == .dislike)
    }

    @Test("loadShort resets the like status for the new Short")
    func loadShortResetsLikeStatus() {
        let vm = ShortsEmbedPlayerViewModel(api: InnerTubeAPI())
        vm.likeDislike.setLikeStatus(.like)
        vm.loadShort(video: Video(id: "abc123", title: "Test Short", channelTitle: "Channel"))
        // Synchronous reset happens before the async cache seed; a cache miss
        // (the norm for a synthetic id) leaves it at .none.
        #expect(vm.likeStatus == .none)
        #expect(vm.videoId == "abc123")
    }
}
#endif
