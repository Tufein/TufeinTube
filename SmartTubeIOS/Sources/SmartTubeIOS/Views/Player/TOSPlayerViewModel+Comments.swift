#if !os(tvOS)
import Foundation
import SmartTubeIOSCore

// MARK: - Comments
//
// Transferred from PlayerView+Overlays.swift's loadComments() — a pure
// InnerTubeAPI fetch with zero AVPlayer dependency. The empty/in-flight guard
// that PlayerView+Overlays' moreMenuCommentsRow applies at the call site is
// handled inside CommentsController.load(videoId:) instead.

extension TOSPlayerViewModel {

    /// Fetches top-level comments for the current video (no-op if already
    /// loaded or a fetch is in flight).
    func loadComments() {
        comments.load(videoId: videoId)
    }

    /// Appends the next page of top-level comments. No-op when there is no token
    /// or a request is already in flight.
    func loadMoreComments() {
        comments.loadMore(videoId: videoId)
    }

    /// Retries the failed first page or failed pagination (preserving loaded comments).
    func retryComments() {
        comments.retryLoad(videoId: videoId)
    }

    // MARK: Reply threads

    func toggleCommentReplies(for comment: Comment) {
        comments.toggleReplies(for: comment)
    }

    func loadMoreCommentReplies(for commentId: String) {
        comments.loadMoreReplies(for: commentId)
    }

    func retryCommentReplies(for commentId: String) {
        comments.retryReplies(for: commentId)
    }

    func setCommentSort(_ sort: CommentSort) {
        comments.setSort(sort, videoId: videoId)
    }

    func toggleCommentLike(for commentId: String) {
        comments.toggleLike(for: commentId, videoId: videoId)
    }

    func toggleCommentDislike(for commentId: String) {
        comments.toggleDislike(for: commentId, videoId: videoId)
    }

    func postComment(text: String) async -> Bool {
        await comments.postComment(text: text, videoId: videoId)
    }

    func postReply(text: String, root: Comment, repliedTo: Comment) async -> Bool {
        await comments.postReply(text: text, videoId: videoId, root: root, repliedTo: repliedTo)
    }
}
#endif  // !os(tvOS)
