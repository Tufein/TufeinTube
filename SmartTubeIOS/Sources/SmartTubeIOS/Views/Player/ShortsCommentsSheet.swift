#if !os(tvOS)
import SmartTubeIOSCore
import SwiftUI

// MARK: - Shorts comments (V2)
//
// Comments button + bottom sheet for Shorts, reusing the existing comments
// stack exactly as the regular players present it:
//
// - Presentation mirrors `TOSPlayerView` / `PlayerView+Overlays`: the shared
//   `CommentsOverlayView` inserted conditionally in the view hierarchy with a
//   move-from-bottom + opacity transition (Reduce Motion collapses it to
//   opacity at the call site), toggled by a plain `@State` bool — NOT a
//   SwiftUI `.sheet`. That distinction matters here: Shorts paging and tap
//   handling use window-level, simultaneous gesture recognizers
//   (`SwipeGestureOverlay` / `ShortsTopZonePanOverlay`), so Shorts gates
//   those callbacks explicitly while this sheet is presented (see
//   `ShortsCommentsPresenter.allowsPaging` and its call sites in
//   `ShortsPlayerView`) instead of relying on presentation modality.
// - Controller wiring mirrors the W11 integrator pattern at both existing
//   call sites: the overlay receives `commentsController` + `videoId` so row
//   edit/delete actions work through `CommentsController`'s W10 write paths,
//   and first-page loading goes through `CommentsController.load(videoId:)`
//   (which itself guards "already loaded or in flight").
//
// Controller lifecycle, deliberately adapted from the single-video players:
// TOS/`PlayerView` keep one controller on their view model for the player's
// lifetime and just toggle visibility — there is no unload/cancel API on
// `CommentsController` (verified; its fetches are unstructured `Task`s with
// no cancellation handle). Shorts pages through many videos in one session,
// and `load(videoId:)` no-ops while a previous video's comments are cached,
// so a VM-lifetime controller would serve the previous Short's comments.
// This sheet therefore owns a FRESH controller per presentation: created
// with the sheet, loaded on appear, and dropped with the view on dismiss
// (an in-flight fetch simply completes into the discarded instance). No
// additive `CommentsController` initializer was needed — the existing
// `init(api:)` + `load(videoId:)` suffice.
//
// The video id is snapshotted by the caller at tap time (see
// `ShortsCommentsPresenter.resolveVideoId`), so the sheet always shows the
// Short the user tapped Comments on.

/// Pure decision logic for presenting Shorts comments and for suspending
/// Shorts paging while the comments sheet is open.
enum ShortsCommentsPresenter {

    /// Resolves which video's comments to load: the playing view model's
    /// current video id when it has one (mirrors `showCommentsSheet` in
    /// `TOSPlayerView` / `PlayerView+Overlays`, which load with the VM's
    /// current video id), otherwise the id at `currentIndex` in the Shorts
    /// list. `nil` (no comments button action) when neither yields a video.
    static func resolveVideoId(vmVideoId: String?, videos: [Video], currentIndex: Int) -> String? {
        if let vmVideoId, !vmVideoId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return vmVideoId
        }
        guard videos.indices.contains(currentIndex) else { return nil }
        return videos[currentIndex].id
    }

    /// Shorts paging (window-level pan/tap recognizers plus the overlay
    /// `DragGesture`) must not fire while the comments sheet is presented:
    /// the recognizers recognize simultaneously with every other recognizer,
    /// so an ungated pan would page underneath the sheet (and a tap would
    /// toggle play/pause) while the user reads or scrolls comments.
    static func allowsPaging(commentsPresented: Bool) -> Bool {
        !commentsPresented
    }
}

/// Bottom sheet for the current Short's comments — a thin wrapper that owns
/// one presentation's `CommentsController` and loads it on appear, mirroring
/// the `loadComments()` call both regular players make when their comments
/// row is tapped.
struct ShortsCommentsSheet: View {
    let videoId: String
    let onDismiss: () -> Void

    @State private var controller: CommentsController

    init(videoId: String, api: InnerTubeAPI, onDismiss: @escaping () -> Void) {
        self.videoId = videoId
        self.onDismiss = onDismiss
        _controller = State(initialValue: CommentsController(api: api))
    }

    var body: some View {
        CommentsOverlayView(
            comments: controller.comments,
            isLoading: controller.isLoading,
            onDismiss: onDismiss,
            accessibilityId: AccessibilityID.Shorts.commentsOverlay,
            loadFailed: controller.loadFailed,
            onRetry: { controller.retryLoad(videoId: videoId) },
            commentsController: controller,
            videoId: videoId
        )
        .onAppear {
            controller.load(videoId: videoId)
        }
    }
}
#endif  // !os(tvOS)
