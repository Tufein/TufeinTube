#if !os(tvOS)
import Foundation
import os
import SmartTubeIOSCore

private let tosLog = Logger(subsystem: appSubsystem, category: "TOSPlayer")

// MARK: - Navigation (swipe left/right)
//
// Backs TOSSwipeNavigationOverlay. `relatedVideos` is populated from the "ready"
// bridge message (see TOSPlayerViewModel+WebBridge.swift) using the same
// cache-first/stale-revalidate/full-miss pattern as fetchSponsorSegments()
// (TOSPlayerViewModel+SponsorBlock.swift).
//
// Navigation priority:
//   1. CurrentQueue playlist  — playlistId == CurrentQueueStore.playlistID
//      Swipe-left  → next queue item (wraps to index 0 at end)
//      Swipe-right → previous queue item (wraps to last at start)
//   2. Suggestions (relatedVideos) — all other cases
//      seenVideoIds filters already-watched videos to avoid loop-back.

extension TOSPlayerViewModel {
    /// Whether a "next" suggestion video is available to swipe to.
    /// Always true for CurrentQueue (wraps around), true for suggestions when non-empty.
    var hasNext: Bool {
        if playlistId == CurrentQueueStore.playlistID { return true }
        return !relatedVideos.isEmpty
    }

    /// Called by `TOSPlayerStateStore.play(video:api:)` after creating this vm.
    func setNavigationContext(hasPrevious: Bool) {
        self.hasPrevious = hasPrevious
    }

    /// Swipe-left handler.
    /// - CurrentQueue: advance using the shared queue policy (repeat/shuffle, clear
    ///   on exhaustion and fall back to the first suggestion).
    /// - Suggestions: play the first related video.
    func playNext() {
        if playlistId == CurrentQueueStore.playlistID, let idx = playlistIndex {
            let queue = queueStore
            let repeatMode = settings.queueRepeatMode
            let shuffleEnabled = settings.queueShuffleEnabled
            Task { @MainActor [weak self] in
                guard let self else { return }
                let count = await queue.videos.count
                let policy = QueuePlaybackPolicy()
                let decision = policy.nextQueueDecision(
                    currentIndex: idx,
                    itemCount: count,
                    repeatMode: repeatMode,
                    shuffleEnabled: shuffleEnabled,
                    includeRepeatOne: false)
                switch decision {
                case .replayCurrent:
                    tosLog.notice("[navigation] playNext (queue) — replaying current index=\(idx)")
                    self.seekTo(0)
                    self.play()
                case .playQueueItem(let nextIdx):
                    guard let next = await queue.videoAt(index: nextIdx) else { return }
                    tosLog.notice(
                        "[navigation] playNext (queue) — index=\(nextIdx)/\(count) id=\(next.id, privacy: .public)")
                    self.onPlayNext?(next)
                case .queueExhausted:
                    await queue.clear()
                    tosLog.notice(
                        "[navigation] playNext (queue) — exhausted at index=\(idx), cleared queue")
                    if let fallback = self.manualRelatedSuggestion() {
                        tosLog.notice(
                            "[navigation] playNext (queue) — fallback suggestion id=\(fallback.id, privacy: .public)")
                        self.onPlayNext?(fallback)
                    }
                }
            }
            return
        }
        tosLog.notice(
            "[navigation] playNext called — relatedVideos=\(self.relatedVideos.count) hasNext=\(self.hasNext)")
        guard let next = manualRelatedSuggestion() else { return }
        tosLog.notice("[navigation] playNext — \(next.id, privacy: .public)")
        onPlayNext?(next)
    }

    /// Called when the embed reports `playerState == .ended`. Uses the shared
    /// QueuePlaybackPolicy: loop/repeat takes priority, then queue continuation
    /// (clear on exhaustion), then suggestions gated by `settings.autoplayEnabled`.
    func handlePlaybackEnd() {
        // PL-10: sleep timer armed for "End of Video" stops here instead of
        // looping, advancing the queue, or autoplaying a suggestion.
        if sleepTimer.consumeEndOfVideoMode() {
            setVideoVolume(1.0)
            pause()
            tosLog.notice("[sleepTimer] end-of-video stop — suppressing loop/queue/autoplay")
            return
        }
        let policy = QueuePlaybackPolicy()
        let settingsSnapshot = settings
        let queue = queueStore
        if playlistId == CurrentQueueStore.playlistID, let idx = playlistIndex {
            Task { @MainActor [weak self] in
                guard let self else { return }
                let queueCount = await queue.videos.count
                let related = self.relatedVideos
                let decision = policy.playbackEndDecision(
                    context: PlaybackEndContext(
                        isQueueContext: true,
                        currentQueueIndex: idx,
                        queueCount: queueCount,
                        loopEnabled: settingsSnapshot.loopEnabled,
                        queueRepeatMode: settingsSnapshot.queueRepeatMode,
                        queueShuffleEnabled: settingsSnapshot.queueShuffleEnabled,
                        autoplayEnabled: settingsSnapshot.autoplayEnabled,
                        shuffleEnabled: settingsSnapshot.shuffleEnabled,
                        relatedCount: related.count))
                switch decision {
                case .replayCurrent:
                    tosLog.notice("[navigation] handlePlaybackEnd — loop/repeat current video")
                    self.seekTo(0)
                    self.play()
                case .playQueueItem(let nextIdx):
                    guard let next = await queue.videoAt(index: nextIdx) else { return }
                    tosLog.notice(
                        "[navigation] handlePlaybackEnd — queue index=\(nextIdx) id=\(next.id, privacy: .public)")
                    self.onPlayNext?(next)
                case .clearQueueAndAutoplay(let suggestionIndex):
                    await queue.clear()
                    guard related.indices.contains(suggestionIndex) else { return }
                    let next = related[suggestionIndex]
                    tosLog.notice(
                        "[navigation] handlePlaybackEnd — queue exhausted, cleared, autoplay suggestion id=\(next.id, privacy: .public)"
                    )
                    self.onPlayNext?(next)
                case .clearQueueAndEnd:
                    await queue.clear()
                    tosLog.notice(
                        "[navigation] handlePlaybackEnd — queue exhausted, cleared, leaving native end screen")
                case .autoplaySuggestion(let suggestionIndex):
                    guard related.indices.contains(suggestionIndex) else { return }
                    self.onPlayNext?(related[suggestionIndex])
                case .end:
                    tosLog.notice("[navigation] handlePlaybackEnd — nothing to play")
                }
            }
            return
        }
        let related = relatedVideos
        let decision = policy.playbackEndDecision(
            context: PlaybackEndContext(
                isQueueContext: false,
                currentQueueIndex: nil,
                queueCount: 0,
                loopEnabled: settingsSnapshot.loopEnabled,
                queueRepeatMode: settingsSnapshot.queueRepeatMode,
                queueShuffleEnabled: settingsSnapshot.queueShuffleEnabled,
                autoplayEnabled: settingsSnapshot.autoplayEnabled,
                shuffleEnabled: settingsSnapshot.shuffleEnabled,
                relatedCount: related.count))
        switch decision {
        case .replayCurrent:
            tosLog.notice("[navigation] handlePlaybackEnd — loop enabled, replaying")
            seekTo(0)
            play()
        case .autoplaySuggestion(let suggestionIndex):
            guard related.indices.contains(suggestionIndex) else { return }
            let next = related[suggestionIndex]
            tosLog.notice(
                "[navigation] handlePlaybackEnd — autoplay enabled, advancing to suggestion id=\(next.id, privacy: .public)"
            )
            onPlayNext?(next)
        case .end:
            tosLog.notice("[navigation] handlePlaybackEnd — autoplay disabled, leaving native end screen")
        default:
            break
        }
    }

    private func manualRelatedSuggestion() -> Video? {
        let planner = AutoplayPlanner()
        guard let index = planner.manualSuggestionIndex(count: relatedVideos.count),
            relatedVideos.indices.contains(index)
        else { return nil }
        return relatedVideos[index]
    }

    /// Swipe-right handler.
    /// - CurrentQueue: go to the previous queue item, wrapping to last at start.
    /// - Suggestions: re-play the most recent history entry.
    func playPrevious() {
        if playlistId == CurrentQueueStore.playlistID, let idx = playlistIndex {
            let queue = queueStore
            Task { @MainActor [weak self] in
                guard let self else { return }
                let count = await queue.videos.count
                guard count > 0 else { return }
                let prevIdx = idx > 0 ? idx - 1 : count - 1
                guard let prev = await queue.videoAt(index: prevIdx) else { return }
                tosLog.notice(
                    "[navigation] playPrevious (queue) — index=\(prevIdx)/\(count) id=\(prev.id, privacy: .public)")
                onPlayNext?(prev)
            }
            return
        }
        tosLog.notice("[navigation] playPrevious called — hasPrevious=\(self.hasPrevious)")
        guard hasPrevious else { return }
        tosLog.notice("[navigation] playPrevious — navigating back")
        onPlayPrevious?()
    }

    /// Cache-first fetch of related videos for swipe-left navigation.
    /// Mirrors PlaybackViewModel+Loading.swift's related-video fetch with the
    /// same search fallback when fetchNextInfo returns 0 results.
    /// Results are filtered against `seenVideoIds` to prevent loop-back.
    func fetchRelatedVideos() async {
        let videoId = videoId
        let cached = await VideoPreloadCache.shared.consume(videoId: videoId)
        applyDeArrowBranding(cached.deArrowBranding)
        if let cachedNextInfo = cached.nextInfo {
            let isStale = cached.staleFields.contains(.nextInfo)
            relatedVideos = await enrichWithCachedDeArrow(filter(cachedNextInfo.relatedVideos, videoId: videoId))
            chapters = cachedNextInfo.chapters
            applyWatchMetadata(cachedNextInfo)
            tosLog.notice(
                "[navigation] cache \(isStale ? "STALE" : "HIT") — \(self.relatedVideos.count) related video(s), \(self.chapters.count) chapter(s) for \(videoId)"
            )
            if relatedVideos.isEmpty { await searchFallback() }
            guard isStale else { return }
            Task(priority: .background) { [weak self] in
                guard let self else { return }
                guard let fresh = try? await self.api.fetchNextInfo(videoId: videoId) else { return }
                await VideoPreloadCache.shared.store(nextInfo: fresh, for: videoId)
                let updated = await MainActor.run {
                    self.filter(fresh.relatedVideos, videoId: videoId)
                }
                let enriched = await self.enrichWithCachedDeArrow(updated)
                await MainActor.run {
                    let freshChapters = fresh.chapters
                    tosLog.notice("[navigation] revalidated — \(enriched.count) related video(s) for \(videoId)")
                    if !enriched.isEmpty { self.relatedVideos = enriched }
                    self.chapters = freshChapters
                    self.applyWatchMetadata(fresh)
                }
            }
            return
        }

        guard let fresh = try? await api.fetchNextInfo(videoId: videoId) else {
            tosLog.notice("[navigation] fetchNextInfo failed for \(videoId)")
            await searchFallback()
            return
        }
        await VideoPreloadCache.shared.store(nextInfo: fresh, for: videoId)
        relatedVideos = await enrichWithCachedDeArrow(filter(fresh.relatedVideos, videoId: videoId))
        chapters = fresh.chapters
        applyWatchMetadata(fresh)
        tosLog.notice(
            "[navigation] cache MISS — fetched \(self.relatedVideos.count) related video(s), \(self.chapters.count) chapter(s) for \(videoId)"
        )
        if relatedVideos.isEmpty { await searchFallback() }
    }

    /// Search-based fallback when fetchNextInfo returns 0 related videos —
    /// mirrors PlaybackViewModel+Loading.swift:1267-1273.
    private func searchFallback() async {
        guard !videoTitle.isEmpty else { return }
        tosLog.notice("[navigation] search fallback — query='\(self.videoTitle, privacy: .public)'")
        guard let result = try? await api.search(query: videoTitle) else { return }
        let videos = filter(result.videos, videoId: videoId)
        guard !videos.isEmpty else { return }
        relatedVideos = await enrichWithCachedDeArrow(Array(videos.prefix(25)))
        tosLog.notice("[navigation] search fallback — \(self.relatedVideos.count) video(s)")
    }

    /// Attaches cache-backed DeArrow branding to related `Video` copies using a
    /// single non-mutating cache read (no per-card network fetches).
    private func enrichWithCachedDeArrow(_ videos: [Video]) async -> [Video] {
        guard !videos.isEmpty else { return videos }
        let brandings = await VideoPreloadCache.shared.cachedDeArrowBrandings(for: videos.map(\.id))
        guard !brandings.isEmpty else { return videos }
        return videos.map { video in
            guard let branding = brandings[video.id] else { return video }
            return DeArrowPresentation.applying(branding, to: video)
        }
    }

    /// Copies the authoritative `/next` metadata into the vm. Only fills gaps:
    /// a value supplied by the originating Video wins over the rendered text.
    private func applyWatchMetadata(_ info: NextInfo) {
        if viewCount == nil { resolvedViewCountText = info.viewCountText }
        if publishedTimeText == nil { resolvedPublishedTimeText = info.publishedTimeText }
        if videoDescription == nil { resolvedDescription = info.shortDescription }
        if let url = info.ownerAvatarURL { resolvedOwnerAvatarURL = url }
        if let likeCount = info.likeCountText, !likeCount.isEmpty { resolvedLikeCountText = likeCount }
        if let subs = info.ownerSubscriberCountText, !subs.isEmpty { resolvedOwnerSubscriberCountText = subs }
        if let subscribed = info.isChannelSubscribed { channelSubscribed = subscribed }
        if let liveInfo = info.liveStreamInfo {
            liveStreamInfo = liveInfo
            if liveInfo.isLive { applyLiveMetadataHint(true) }
        }
        liveChatContinuation = info.liveChatContinuation
        liveChatIsReplay = info.liveChatIsReplay
    }

    /// Removes the current video and any already-seen videos from a candidate list.
    private func filter(_ videos: [Video], videoId: String) -> [Video] {
        videos.filter { $0.id != videoId && !seenVideoIds.contains($0.id) }
    }
}
#endif  // !os(tvOS)
