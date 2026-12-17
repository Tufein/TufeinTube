#if !os(tvOS)
import Foundation
import os
import SmartTubeIOSCore

private let tosEndCardsLog = Logger(subsystem: appSubsystem, category: "TOSPlayer")

// MARK: - End-screen cards (YT-04)
//
// Cache-first end-card fetch mirroring PlaybackViewModel+Loading's endCards phase:
// a fresh VideoPreloadCache entry is used as-is, a stale entry is shown immediately
// and revalidated in the background, and a cache miss calls the WEB-client
// `api.fetchEndCards(videoId:)` once (storing the result for reuse). Failed fetches
// are not cached as empty so a later visit can retry.

extension TOSPlayerViewModel {

    func fetchEndCards() async {
        let videoId = videoId
        let cached = await VideoPreloadCache.shared.consume(videoId: videoId)
        if let cachedCards = cached.endCards, !cached.staleFields.contains(.endCards) {
            endCards = cachedCards
            tosEndCardsLog.notice("[endCards] cache HIT — \(cachedCards.count) card(s) for \(videoId)")
            return
        }
        if let staleCards = cached.endCards, cached.staleFields.contains(.endCards) {
            endCards = staleCards
            tosEndCardsLog.notice(
                "[endCards] cache STALE — showing \(staleCards.count) card(s) for \(videoId), revalidating")
            Task(priority: .background) { [weak self] in
                guard let self else { return }
                guard let fresh = try? await self.api.fetchEndCards(videoId: videoId) else { return }
                await VideoPreloadCache.shared.store(endCards: fresh, for: videoId)
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    self.endCards = fresh
                }
            }
            return
        }
        do {
            let webCards = try await api.fetchEndCards(videoId: videoId)
            guard !Task.isCancelled else { return }
            endCards = webCards
            await VideoPreloadCache.shared.store(endCards: webCards, for: videoId)
            tosEndCardsLog.notice("[endCards] fetched \(webCards.count) card(s) for \(videoId)")
        } catch {
            guard !Task.isCancelled else { return }
            tosEndCardsLog.error(
                "[endCards] fetch failed for \(videoId): \(error.localizedDescription)")
            endCards = []
        }
    }

    /// Tap-to-play handler for an end-card video. Routes through `onPlayNext`,
    /// wired by `TOSPlayerStateStore.play(video:api:)` on iOS.
    func playEndCard(_ card: EndCard) {
        guard let targetId = card.videoId, !targetId.isEmpty, targetId != videoId else { return }
        dismissEndCards()
        let video = Video(
            id: targetId, title: card.title, channelTitle: "", thumbnailURL: card.thumbnailURL)
        tosEndCardsLog.notice("[endCards] tap → play \(targetId, privacy: .public)")
        onPlayNext?(video)
    }

    /// Hides the TOS end-card overlay for the rest of this video.
    func dismissEndCards() {
        endCardsDismissed = true
    }
}
#endif  // !os(tvOS)
