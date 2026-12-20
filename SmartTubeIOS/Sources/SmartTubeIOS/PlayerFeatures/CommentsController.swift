import Foundation
import SmartTubeIOSCore

// MARK: - Comments
//
// Shared between PlaybackViewModel (standard player) and TOSPlayerViewModel
// (TOS player) — both fetched top-level comments via InnerTubeAPI with an
// identical "skip if already loaded or in flight" guard. `videoId` is
// supplied per call so each adapter can keep its own video-id resolution
// (`(vm.playerInfo?.video ?? video).id` vs. `self.videoId`).

// MARK: - Comment writes (W10 evidence)
//
// Delete/edit shapes were verified in public sources (see
// InnerTubeAPI+Comments.swift): delete replays the server's captured
// perform-comment-action token, edit replays the captured update params.
// Translate (W17) is verified as a locally built type-22 action (no
// server token exists for it in any public source), so it sends too.
// Pin/unpin still has NO verified public endpoint shape (W10 research:
// yt-dlp, youtubei.js, limusic, StreamTube and Koda all implement
// edit/delete/like but none pin), so `pinComment` stays a guarded no-op
// until a real creator-menu capture proves the shape.

/// Fetches and caches top-level comments for a video.
@MainActor
@Observable
final class CommentsController {  // swiftlint:disable:this type_body_length

    private(set) var comments: [Comment] = []
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    /// True when loading the first/refreshed page failed. Existing comments are
    /// preserved on pagination failure; UI shows Retry using `retryLoad(videoId:)`.
    private(set) var loadFailed = false
    /// True when an append (`loadMore`) request failed. Loaded comments and the
    /// pagination token are preserved so Retry can continue from the same page.
    private(set) var loadMoreFailed = false
    /// Token for the next top-level comments page; nil when everything is loaded.
    private(set) var nextPageToken: String?
    /// Current top-level sort; `availableSorts` is populated when YouTube exposes
    /// its Top/Newest menu (so the UI can hide the picker otherwise).
    private(set) var sort: CommentSort = .top
    private(set) var availableSorts: [CommentSort] = []

    // MARK: Reply threads (per top-level comment id)
    private(set) var repliesByParent: [String: [Comment]] = [:]
    private(set) var replyNextTokens: [String: String] = [:]
    private(set) var expandedReplyIDs: Set<String> = []
    private(set) var loadingReplyIDs: Set<String> = []
    private(set) var failedReplyIDs: Set<String> = []
    private var likingCommentIDs: Set<String> = []
    private var deletingCommentIDs: Set<String> = []
    private var editingCommentIDs: Set<String> = []
    private(set) var isPosting = false
    private(set) var postErrorMessage: String?
    /// Localized reason the last edit/delete send failed (W11 UI surfacing).
    /// Cleared when a new edit/delete attempt starts; guard no-ops (missing
    /// token/ownership/transport) leave it untouched.
    private(set) var writeErrorMessage: String?

    // MARK: Comment translation (W17, per-comment state)
    //
    // The translated/original wordings are kept per comment id so the
    // row can swap back and forth without re-sending; `Comment.text`
    // itself holds whichever wording is currently shown. Failure keeps
    // the original visible and only marks that id as failed.
    private(set) var translatedTextByID: [String: String] = [:]
    private(set) var originalTextByID: [String: String] = [:]
    private(set) var showingTranslatedIDs: Set<String> = []
    private(set) var translatingCommentIDs: Set<String> = []
    private(set) var translateFailedIDs: Set<String> = []
    /// Localized reason the last translate send failed (cleared when a
    /// new translate attempt for any comment starts).
    private(set) var translateErrorMessage: String?

    // MARK: Posting

    /// Posts a top-level comment, then reloads the first page so YouTube's own
    /// ordering/visibility rules apply. Returns false on empty/failure (error logged).
    func postComment(text: String, videoId: String) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isPosting else { return false }
        isPosting = true
        postErrorMessage = nil
        defer { isPosting = false }
        do {
            try await api.postComment(videoId: videoId, text: trimmed)
        } catch {
            logError("postComment failed: \(String(describing: error))")
            postErrorMessage = error.localizedDescription
            return false
        }
        comments = []
        nextPageToken = nil
        resetReplyState()
        loadInitialPage(videoId: videoId)
        return true
    }

    /// Posts a reply to `repliedTo` inside thread `root`, then reloads that
    /// thread's first reply page (YouTube decides visibility/ordering).
    func postReply(text: String, videoId: String, root: Comment, repliedTo: Comment) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isPosting else { return false }
        isPosting = true
        postErrorMessage = nil
        defer { isPosting = false }
        do {
            try await api.postReply(
                videoId: videoId,
                parentCommentId: repliedTo.id,
                text: trimmed,
                replyParams: repliedTo.replyParams
            )
        } catch {
            logError("postReply failed: \(String(describing: error))")
            postErrorMessage = error.localizedDescription
            return false
        }
        repliesByParent.removeValue(forKey: root.id)
        if let token = root.replyToken { replyNextTokens[root.id] = token }
        expandedReplyIDs.insert(root.id)
        loadReplyPage(parentId: root.id)
        return true
    }

    private let api: any InnerTubeAPIProtocol
    /// Server-token write seam; derived from `api` when it conforms
    /// (the real `InnerTubeAPI` does), injectable for tests. Nil means
    /// edit/delete cannot be sent and stay guarded no-ops.
    private let commentWriter: (any CommentWriteAPI)?
    private let logError: (String) -> Void

    init(
        api: any InnerTubeAPIProtocol,
        commentWriter: (any CommentWriteAPI)? = nil,
        logError: @escaping (String) -> Void = { _ in }
    ) {
        self.api = api
        self.commentWriter = commentWriter ?? (api as? any CommentWriteAPI)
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
        loadInitialPage(videoId: videoId)
    }

    /// Retries the failed initial load, or the failed next-page load when comments
    /// are already on screen. Safe to call repeatedly; no-op while in flight.
    func retryLoad(videoId: String) {
        guard !isLoading, !isLoadingMore else { return }
        if comments.isEmpty {
            loadInitialPage(videoId: videoId)
        } else {
            loadMore(videoId: videoId)
        }
    }

    private func loadInitialPage(videoId: String) {
        isLoading = true
        loadFailed = false
        loadMoreFailed = false
        Task {
            do {
                let page = try await api.fetchCommentsPage(videoId: videoId, sort: sort)
                comments = page.comments
                nextPageToken = page.nextPageToken
                if !page.availableSorts.isEmpty { availableSorts = page.availableSorts }
                loadFailed = false
                resetReplyState()
            } catch {
                logError("fetchCommentsPage failed: \(String(describing: error))")
                loadFailed = true
            }
            isLoading = false
        }
    }

    /// Switches the top-level sort and reloads the list from the first page.
    func setSort(_ newSort: CommentSort, videoId: String) {
        guard newSort != sort, !isLoading else { return }
        sort = newSort
        comments = []
        nextPageToken = nil
        resetReplyState()
        loadInitialPage(videoId: videoId)
    }

    private func resetReplyState() {
        repliesByParent = [:]
        replyNextTokens = [:]
        expandedReplyIDs = []
        loadingReplyIDs = []
        failedReplyIDs = []
        resetTranslationState()
    }

    private func resetTranslationState() {
        translatedTextByID = [:]
        originalTextByID = [:]
        showingTranslatedIDs = []
        translatingCommentIDs = []
        translateFailedIDs = []
        translateErrorMessage = nil
    }

    // MARK: Comment likes

    func isLiking(_ commentId: String) -> Bool {
        likingCommentIDs.contains(commentId)
    }

    /// Optimistically toggles like state, then sends the TV-auth comment action.
    /// Liking clears a dislike (YouTube's tri-state toolbar). Rolls back on failure.
    func toggleLike(for commentId: String, videoId: String) {
        guard !likingCommentIDs.contains(commentId), let existing = findComment(id: commentId) else { return }
        let target = !existing.isLiked
        let previousLiked = existing.isLiked
        let previousDisliked = existing.isDisliked
        let previousCount = existing.likeCount
        likingCommentIDs.insert(commentId)
        mutateComment(id: commentId) { comment in
            comment.isLiked = target
            if target { comment.isDisliked = false }
            if let count = Int(comment.likeCount) {
                comment.likeCount = "\(max(0, count + (target ? 1 : -1)))"
            }
        }
        Task {
            defer { likingCommentIDs.remove(commentId) }
            do {
                try await api.setCommentLiked(videoId: videoId, commentId: commentId, liked: target)
            } catch {
                logError("setCommentLiked failed: \(String(describing: error))")
                mutateComment(id: commentId) { comment in
                    comment.isLiked = previousLiked
                    comment.isDisliked = previousDisliked
                    comment.likeCount = previousCount
                }
            }
        }
    }

    /// Optimistically toggles dislike state (clears like when disliking), with rollback.
    func toggleDislike(for commentId: String, videoId: String) {
        guard !likingCommentIDs.contains(commentId), let existing = findComment(id: commentId) else { return }
        let target = !existing.isDisliked
        let previousLiked = existing.isLiked
        let previousDisliked = existing.isDisliked
        let previousCount = existing.likeCount
        likingCommentIDs.insert(commentId)
        mutateComment(id: commentId) { comment in
            comment.isDisliked = target
            if target && comment.isLiked {
                comment.isLiked = false
                if let count = Int(comment.likeCount) {
                    comment.likeCount = "\(max(0, count - 1))"
                }
            }
        }
        Task {
            defer { likingCommentIDs.remove(commentId) }
            do {
                try await api.setCommentDisliked(videoId: videoId, commentId: commentId, disliked: target)
            } catch {
                logError("setCommentDisliked failed: \(String(describing: error))")
                mutateComment(id: commentId) { comment in
                    comment.isLiked = previousLiked
                    comment.isDisliked = previousDisliked
                    comment.likeCount = previousCount
                }
            }
        }
    }

    // MARK: Comment edit/delete/pin (W10: edit/delete send, pin blocked)

    /// Deletes an own comment by replaying its captured action token.
    /// Optimistic: the comment leaves the list/thread at once and is
    /// restored if the send is refused (Koda CommentThreadController
    /// pattern). No-op (false, no request, no mutation) without a server
    /// delete token, ownership, or a write transport.
    func deleteComment(for comment: Comment, videoId: String) async -> Bool {
        guard comment.canDelete, let token = comment.deleteToken, !token.isEmpty,
            !deletingCommentIDs.contains(comment.id)
        else { return false }
        guard let commentWriter else {
            logError("deleteComment: no comment-write transport available (W10)")
            return false
        }
        let previousComments = comments
        let previousReplies = repliesByParent
        let previousExpanded = expandedReplyIDs
        writeErrorMessage = nil
        deletingCommentIDs.insert(comment.id)
        defer { deletingCommentIDs.remove(comment.id) }
        comments.removeAll { $0.id == comment.id }
        repliesByParent.removeValue(forKey: comment.id)
        for key in Array(repliesByParent.keys) {
            repliesByParent[key]?.removeAll { $0.id == comment.id }
        }
        expandedReplyIDs.remove(comment.id)
        do {
            try await commentWriter.deleteComment(actionToken: token)
            return true
        } catch {
            comments = previousComments
            repliesByParent = previousReplies
            expandedReplyIDs = previousExpanded
            writeErrorMessage = error.localizedDescription
            logError("deleteComment failed: \(String(describing: error))")
            return false
        }
    }

    /// Edits an own comment by replaying its captured update params
    /// (top-level vs reply shape chosen by `replyLevel`). The new text is
    /// applied locally only after the server accepts. No-op (false, no
    /// request) without a server edit token, ownership, or non-empty text.
    func editComment(for comment: Comment, videoId: String, newText: String) async -> Bool {
        let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard comment.canEdit, let token = comment.editToken, !trimmed.isEmpty,
            !editingCommentIDs.contains(comment.id)
        else { return false }
        guard let commentWriter else {
            logError("editComment: no comment-write transport available (W10)")
            return false
        }
        writeErrorMessage = nil
        editingCommentIDs.insert(comment.id)
        defer { editingCommentIDs.remove(comment.id) }
        do {
            try await commentWriter.editComment(
                token: token, isReply: comment.replyLevel > 0, text: trimmed)
        } catch {
            writeErrorMessage = error.localizedDescription
            logError("editComment failed: \(String(describing: error))")
            return false
        }
        let updated = replacingText(comment, with: trimmed)
        mutateComment(id: comment.id) { $0 = updated }
        return true
    }

    /// Pins (or unpins, when already pinned) a comment. Still blocked:
    /// W10 research found no public source that sends pin/unpin, so this
    /// never issues a request and never mutates local state.
    // swiftlint:disable:next async_without_await
    func pinComment(for comment: Comment, videoId: String) async -> Bool {
        guard comment.canPin else { return false }
        logError("pinComment: no verified endpoint shape in public sources (W10) — not sent")
        return false
    }

    // MARK: Comment translation (W17)

    /// True when a translate transport exists (the real API conforms to
    /// `CommentWriteAPI`; injected fakes in tests do too).
    var canTranslateComments: Bool { commentWriter != nil }

    /// Translate is offered for any comment with text worth sending —
    /// there is no server token to gate on (youtubei.js builds type 22
    /// locally). Emoji-only text passes this gate and fails honestly
    /// in the send (its sanitized form is empty).
    func canTranslate(_ comment: Comment) -> Bool {
        canTranslateComments
            && !comment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func isTranslatingComment(_ commentId: String) -> Bool {
        translatingCommentIDs.contains(commentId)
    }

    func hasTranslateFailed(_ commentId: String) -> Bool {
        translateFailedIDs.contains(commentId)
    }

    func isShowingTranslation(_ commentId: String) -> Bool {
        showingTranslatedIDs.contains(commentId)
    }

    /// Translates `comment`'s current original text to `targetLanguage`
    /// via the verified type-22 action and swaps the row to the
    /// translated wording. On failure the original stays visible, the
    /// comment is marked failed (retryable), and `translateErrorMessage`
    /// carries the reason. No-op (false) without a transport, with an
    /// empty target, while already translating/showing a translation
    /// (toggle back to the original first).
    func translateComment(for comment: Comment, videoId: String, targetLanguage: String) async -> Bool {
        let target = targetLanguage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let commentWriter else {
            logError("translateComment: no comment-write transport available (W17)")
            return false
        }
        guard !target.isEmpty,
            !translatingCommentIDs.contains(comment.id),
            !showingTranslatedIDs.contains(comment.id)
        else { return false }
        let source = originalTextByID[comment.id] ?? comment.text
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        translateErrorMessage = nil
        translateFailedIDs.remove(comment.id)
        translatingCommentIDs.insert(comment.id)
        defer { translatingCommentIDs.remove(comment.id) }
        do {
            let translated = try await commentWriter.translateComment(text: source, targetLanguage: target)
            guard !translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                translateFailedIDs.insert(comment.id)
                translateErrorMessage = "YouTube returned no translation for this comment."
                return false
            }
            let current = findComment(id: comment.id) ?? comment
            originalTextByID[comment.id] = current.text
            translatedTextByID[comment.id] = translated
            showingTranslatedIDs.insert(comment.id)
            mutateComment(id: comment.id) { $0 = replacingText($0, with: translated) }
            return true
        } catch {
            translateFailedIDs.insert(comment.id)
            translateErrorMessage = error.localizedDescription
            logError("translateComment failed: \(String(describing: error))")
            return false
        }
    }

    /// Swaps a translated comment back to its original wording, or an
    /// original back to its cached translation. No request is sent.
    func toggleTranslationDisplay(for comment: Comment) {
        let commentId = comment.id
        if showingTranslatedIDs.contains(commentId) {
            guard let original = originalTextByID[commentId] else {
                showingTranslatedIDs.remove(commentId)
                return
            }
            showingTranslatedIDs.remove(commentId)
            mutateComment(id: commentId) { $0 = replacingText($0, with: original) }
        } else if let translated = translatedTextByID[commentId] {
            showingTranslatedIDs.insert(commentId)
            mutateComment(id: commentId) { $0 = replacingText($0, with: translated) }
        }
    }

    /// Copy of `comment` with new text (`Comment.text` is immutable).
    private func replacingText(_ comment: Comment, with newText: String) -> Comment {
        Comment(
            id: comment.id,
            author: comment.author,
            authorAvatarURL: comment.authorAvatarURL,
            text: newText,
            likeCount: comment.likeCount,
            publishedTime: comment.publishedTime,
            isLiked: comment.isLiked,
            isDisliked: comment.isDisliked,
            replyCount: comment.replyCount,
            replyLevel: comment.replyLevel,
            replyToken: comment.replyToken,
            replyParams: comment.replyParams,
            isPinned: comment.isPinned,
            isHearted: comment.isHearted,
            isCreator: comment.isCreator,
            isOwn: comment.isOwn,
            editToken: comment.editToken,
            deleteToken: comment.deleteToken,
            pinToken: comment.pinToken,
            unpinToken: comment.unpinToken
        )
    }

    private func findComment(id: String) -> Comment? {
        if let match = comments.first(where: { $0.id == id }) { return match }
        for list in repliesByParent.values {
            if let match = list.first(where: { $0.id == id }) { return match }
        }
        return nil
    }

    private func mutateComment(id: String, _ mutate: (inout Comment) -> Void) {
        if let index = comments.firstIndex(where: { $0.id == id }) {
            mutate(&comments[index])
            return
        }
        for key in Array(repliesByParent.keys) {
            guard var list = repliesByParent[key], let index = list.firstIndex(where: { $0.id == id }) else {
                continue
            }
            mutate(&list[index])
            repliesByParent[key] = list
            return
        }
    }

    /// Appends the next top-level comments page. Duplicate comment IDs are skipped;
    /// a failed request keeps the loaded comments and token so the user can retry.
    func loadMore(videoId: String) {
        guard !isLoading, !isLoadingMore, let token = nextPageToken else { return }
        isLoadingMore = true
        loadMoreFailed = false
        Task {
            do {
                let page = try await api.fetchCommentsPage(continuationToken: token)
                var seen = Set(comments.map(\.id))
                comments.append(contentsOf: page.comments.filter { seen.insert($0.id).inserted })
                // Defensive: a malformed/empty page with the same token would leave
                // the "load more" button spinning forever; stop instead.
                nextPageToken = (page.comments.isEmpty && page.nextPageToken == token) ? nil : page.nextPageToken
                loadMoreFailed = false
            } catch {
                logError("loadMoreComments failed: \(String(describing: error))")
                loadMoreFailed = true
            }
            isLoadingMore = false
        }
    }
}
