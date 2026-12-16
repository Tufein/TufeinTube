#if !os(tvOS)
import Foundation
import os
import SmartTubeIOSCore

private let rydLog = Logger(subsystem: "com.void.smarttube.app", category: "TOSPlayer")

// MARK: - Return YouTube Dislike

extension TOSPlayerViewModel {

    /// Loads the Return YouTube Dislike estimate for the current video when enabled.
    /// Called from TOSWatchPageView's `.task(id:)`; repeated calls for the same video
    /// reuse the already-fetched vote instead of hitting the API again.
    func loadReturnYouTubeDislike() {
        guard settings.returnYouTubeDislikeEnabled else {
            rydVote = nil
            return
        }
        let videoId = videoId
        if let existing = rydVote, existing.id == videoId { return }
        if rydVote?.id != videoId { rydVote = nil }
        rydTask?.cancel()
        rydTask = Task { [weak self] in
            let result = await ReturnYouTubeDislikeService.shared.fetchVoteResult(for: videoId)
            guard !Task.isCancelled, let self, self.videoId == videoId else { return }
            switch result {
            case .success(let vote):
                self.rydVote = vote
                rydLog.notice(
                    "[ryd] videoId=\(videoId, privacy: .public) likes=\(vote.likeCount, privacy: .public) dislikes=\(vote.dislikeCount, privacy: .public)"
                )
            case .empty:
                // API-confirmed deleted/no estimate — keep the watch page usable.
                rydLog.notice("[ryd] videoId=\(videoId, privacy: .public) empty/deleted")
            case .failure(let message):
                rydLog.error(
                    "[ryd] videoId=\(videoId, privacy: .public) fetch failed — not cached: \(message, privacy: .public)"
                )
            }
        }
    }
}
#endif
