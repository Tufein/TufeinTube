import Foundation
import SmartTubeIOSCore

// MARK: - Comments
//
// Shared between PlaybackViewModel (standard player) and TOSPlayerViewModel
// (TOS player) — both fetched top-level comments via InnerTubeAPI with an
// identical "skip if already loaded or in flight" guard. `videoId` is
// supplied per call so each adapter can keep its own video-id resolution
// (`(vm.playerInfo?.video ?? video).id` vs. `self.videoId`).

/// Fetches and caches top-level comments for a video.
@MainActor
@Observable
final class CommentsController {

    private(set) var comments: [Comment] = []
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    /// Token for the next top-level comments page; nil when everything is loaded.
    private(set) var nextPageToken: String?

    // MARK: Reply threads (per top-level comment id)
    private(set) var repliesByParent: [String: [Comment]] = [:]
    private(set) var replyNextTokens: [String: String] = [:]
    private(set) var expandedReplyIDs: Set<String> = []
    private(set) var loadingReplyIDs: Set<String> = []
    private(set) var failedReplyIDs: Set<String> = []

    private let api: InnerTubeAPI
    private let logError: (String) -> Void

    init(api: InnerTubeAPI, logError: @escaping (String) -> Void = { _ in }) {
        self.api = api
        self.logError = logError
    }

    // MARK: Reply queries

    func isRepliesExpanded(for commentId: String) -> Bool {
        expandedReplyIDs.contains(commentId)
    }

    func replies(for commentId: String) -> [Comment] {
        repliesByParent[commentId] ?? []
    }

    func isLoadingReplies(for commentId: String) -> Bool {
        loadingReplyIDs.contains(commentId)
    }

    func hasMoreReplies(for commentId: String) -> Bool {
        replyNextTokens[commentId] != nil
    }

    func replyLoadFailed(for commentId: String) -> Bool {
        failedReplyIDs.contains(commentId)
    }

    /// Expands/collapses a reply thread. The first expansion fetches the first page
    /// using the comment's replyToken; subsequent expansions reuse the cached replies.
    func toggleReplies(for comment: Comment) {
        if expandedReplyIDs.contains(comment.id) {
            expandedReplyIDs.remove(comment.id)
            return
        }
        expandedReplyIDs.insert(comment.id)
        guard repliesByParent[comment.id] == nil else { return }
        if replyNextTokens[comment.id] == nil, let token = comment.replyToken {
            replyNextTokens[comment.id] = token
        }
        loadReplyPage(parentId: comment.id)
    }

    /// Retries a failed first/next reply page using the retained token.
    func retryReplies(for commentId: String) {
        expandedReplyIDs.insert(commentId)
        loadReplyPage(parentId: commentId)
    }

    /// Loads the next page of replies for an already-loaded thread.
    func loadMoreReplies(for commentId: String) {
        loadReplyPage(parentId: commentId)
    }

    private func loadReplyPage(parentId: String) {
        guard let token = replyNextTokens[parentId], !token.isEmpty, !loadingReplyIDs.contains(parentId) else {
            return
        }
        loadingReplyIDs.insert(parentId)
        failedReplyIDs.remove(parentId)
        Task {
            defer { loadingReplyIDs.remove(parentId) }
            do {
                let page = try await api.fetchCommentsPage(continuationToken: token)
                var seen = Set((repliesByParent[parentId] ?? []).map(\.id))
                let fresh = page.comments.filter { seen.insert($0.id).inserted }
                repliesByParent[parentId, default: []].append(contentsOf: fresh)
                if let next = page.nextPageToken, !(page.comments.isEmpty && next == token) {
                    replyNextTokens[parentId] = next
                } else {
                    replyNextTokens.removeValue(forKey: parentId)
                }
            } catch {
                logError("loadReplies failed: \(String(describing: error))")
                failedReplyIDs.insert(parentId)
            }
        }
    }

    /// Fetches the first page of top-level comments for `videoId`. No-op if already
    /// loaded or in flight.
    func load(videoId: String) {
        guard comments.isEmpty, !isLoading else { return }
        isLoading = true
        Task {
            do {
                let page = try await api.fetchCommentsPage(videoId: videoId)
                comments = page.comments
                nextPageToken = page.nextPageToken
            } catch {
                logError("fetchCommentsPage failed: \(String(describing: error))")
            }
            isLoading = false
        }
    }

    /// Appends the next top-level comments page. Duplicate comment IDs are skipped;
    /// a failed request keeps the token so the user can retry.
    func loadMore(videoId: String) {
        guard !isLoading, !isLoadingMore, let token = nextPageToken else { return }
        isLoadingMore = true
        Task {
            do {
                let page = try await api.fetchCommentsPage(continuationToken: token)
                var seen = Set(comments.map(\.id))
                comments.append(contentsOf: page.comments.filter { seen.insert($0.id).inserted })
                // Defensive: a malformed/empty page with the same token would leave
                // the "load more" button spinning forever; stop instead.
                nextPageToken = (page.comments.isEmpty && page.nextPageToken == token) ? nil : page.nextPageToken
            } catch {
                logError("loadMoreComments failed: \(String(describing: error))")
            }
            isLoadingMore = false
        }
    }
}
