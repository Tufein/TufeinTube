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
        rydTask?.cancel()
        rydTask = Task { [weak self] in
            let vote = await ReturnYouTubeDislikeService.shared.fetchVote(for: videoId)
            guard !Task.isCancelled, let self, self.videoId == videoId else { return }
            if let vote { self.rydVote = vote }
            rydLog.notice(
                "[ryd] videoId=\(videoId, privacy: .public) likes=\(vote?.likeCount ?? -1, privacy: .public) dislikes=\(vote?.dislikeCount ?? -1, privacy: .public)"
            )
        }
    }
}
#endif
