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

    private let api: InnerTubeAPI
    private let logError: (String) -> Void

    init(api: InnerTubeAPI, logError: @escaping (String) -> Void = { _ in }) {
        self.api = api
        self.logError = logError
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
