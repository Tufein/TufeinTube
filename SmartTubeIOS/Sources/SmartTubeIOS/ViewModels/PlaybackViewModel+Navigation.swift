import AVFoundation
import SmartTubeIOSCore
import os

private let playerLog = CrashlyticsLogger(category: "Player")

// MARK: - Queue, History & Chapter Navigation

extension PlaybackViewModel {

    // MARK: - Next-video prefetch

    /// Prefetches the queue video at `index` in the background so its PlayerInfo
    /// is warm in `VideoPreloadCache` before `load(video:)` is called for it.
    /// Uses `.immediate` priority so it jumps ahead of speculative card prefetches.
    /// Safe to call multiple times for the same video — the cache deduplicates.
    func prefetchQueueVideo(at index: Int) {
        let sponsorCats = settings.activeSponsorCategories
        let token = currentAuthToken
        // Pre-warm BotGuardWebViewRunner for rqh=1 queue videos — fire once, no-ops when ready.
        #if canImport(WebKit)
        if !BotGuardWebViewRunner.shared.isReady {
            Task.detached(priority: .background) {
                await BotGuardWebViewRunner.shared.prepare()
            }
        }
        #endif
        let queue = queueStore
        Task(priority: .userInitiated) { [weak self] in
            guard let next = await queue.videoAt(index: index) else { return }
            playerLog.notice("[prefetch] next-queue video index=\(index) id=\(next.id)")
            await VideoPreloadCache.shared.prefetch(
                videoId: next.id,
                sponsorCategories: sponsorCats,
                authToken: token,
                priority: .immediate
            )
            // Also prefetch the one after — avoids a cold start if the user
            // taps "next" quickly before the first prefetch completes.
            guard let _ = self else { return }
            let afterNext = await queue.videoAt(index: index + 1)
            if let afterNext {
                playerLog.notice("[prefetch] next+1 queue video index=\(index + 1) id=\(afterNext.id)")
                await VideoPreloadCache.shared.prefetch(
                    videoId: afterNext.id,
                    sponsorCategories: sponsorCats,
                    authToken: token,
                    priority: .visible  // beats home-feed card prefetches so it finishes before the user taps twice
                )
            }
        }
    }

    // MARK: - Navigation

    /// Play the next related video. Advances through the Current Queue if one is
    /// active; otherwise falls back to the first related (suggestion) video.
    public func playNext() {
        if let idx = currentVideo?.playlistIndex,
            currentVideo?.playlistId == CurrentQueueStore.playlistID
        {
            let queue = queueStore
            let repeatMode = settings.queueRepeatMode
            let shuffleEnabled = settings.queueShuffleEnabled
            Task { [weak self] in
                guard let self else { return }
                let queueCount = await queue.videos.count
                let policy = QueuePlaybackPolicy()
                let decision = policy.nextQueueDecision(
                    currentIndex: idx,
                    itemCount: queueCount,
                    repeatMode: repeatMode,
                    shuffleEnabled: shuffleEnabled,
                    includeRepeatOne: false)
                switch decision {
                case .replayCurrent:
                    if let next = await queue.videoAt(index: idx) {
                        playerLog.notice("playNext (queue): replaying index=\(idx) id=\(next.id)")
                        CrashlyticsLogger.setIntendedVideo(id: next.id, title: next.title)
                        self.load(video: next)
                    }
                case .playQueueItem(let nextIndex):
                    if let next = await queue.videoAt(index: nextIndex) {
                        playerLog.notice("playNext (queue): index=\(nextIndex) id=\(next.id)")
                        self.prefetchQueueVideo(at: nextIndex + 1)
                        CrashlyticsLogger.setIntendedVideo(id: next.id, title: next.title)
                        self.load(video: next)
                    }
                case .queueExhausted:
                    playerLog.notice("playNext (queue): exhausted at index=\(idx), clearing")
                    await queue.clear()
                    self.playNextFromSuggestions()
                }
            }
            return
        }
        playNextFromSuggestions()
    }

    private func playNextFromSuggestions() {
        guard let next = relatedVideos.first else { return }
        playerLog.notice("playNext: id=\(next.id)")
        CrashlyticsLogger.setIntendedVideo(id: next.id, title: next.title)
        load(video: next)
    }

    /// Play the most recently played video from the history stack.
    /// Pops the last entry from history; load() will push the current video back so
    /// the user can navigate forward again with playNext() or via suggestions.
    public func playPrevious() {
        guard !history.isEmpty else { return }
        let prev = history.removeLast()
        hasPrevious = !history.isEmpty
        playerLog.notice("playPrevious: id=\(prev.id)")
        CrashlyticsLogger.setIntendedVideo(id: prev.id, title: prev.title)
        load(video: prev)
    }

    /// Seek to the start of the next chapter.
    public func skipToNextChapter() {
        guard let next = chapters.first(where: { $0.startTime > currentTime }) else { return }
        seek(to: next.startTime)
        showControls()
    }

    /// Seek to the start of the current chapter (if >3 s in) or to the previous chapter.
    public func skipToPreviousChapter() {
        guard let current = currentChapter else { return }
        if currentTime - current.startTime > 3 {
            seek(to: current.startTime)
        } else if let prev = chapters.last(where: { $0.startTime < current.startTime }) {
            seek(to: prev.startTime)
        }
        showControls()
    }

    public func handlePlaybackEnd() {
        // PL-10: sleep timer armed for "End of Video" stops here instead of
        // looping, advancing the queue, or autoplaying a recommendation.
        if sleepTimer.consumeEndOfVideoMode() {
            restoreSleepFadeVolumeIfNeeded()
            player.pause()
            isPlaying = false
            videoEnded = true
            playerLog.notice("[sleepTimer] end-of-video stop — suppressing loop/queue/autoplay")
            #if canImport(UIKit)
            updateNowPlayingPlayback()
            #endif
            return
        }
        let policy = QueuePlaybackPolicy()
        let decisionSettings = settings
        let queue = queueStore
        if let idx = currentVideo?.playlistIndex,
            currentVideo?.playlistId == CurrentQueueStore.playlistID
        {
            Task { [weak self] in
                guard let self else { return }
                let queueCount = await queue.videos.count
                let related = self.relatedVideos
                let decision = policy.playbackEndDecision(
                    context: PlaybackEndContext(
                        isQueueContext: true,
                        currentQueueIndex: idx,
                        queueCount: queueCount,
                        loopEnabled: decisionSettings.loopEnabled,
                        queueRepeatMode: decisionSettings.queueRepeatMode,
                        queueShuffleEnabled: decisionSettings.queueShuffleEnabled,
                        autoplayEnabled: decisionSettings.autoplayEnabled,
                        shuffleEnabled: decisionSettings.shuffleEnabled,
                        relatedCount: related.count))
                await self.applyQueuePlaybackEnd(decision, relatedVideos: related, queue: queue)
            }
            return
        }
        let related = relatedVideos
        let decision = policy.playbackEndDecision(
            context: PlaybackEndContext(
                isQueueContext: false,
                currentQueueIndex: nil,
                queueCount: 0,
                loopEnabled: decisionSettings.loopEnabled,
                queueRepeatMode: decisionSettings.queueRepeatMode,
                queueShuffleEnabled: decisionSettings.queueShuffleEnabled,
                autoplayEnabled: decisionSettings.autoplayEnabled,
                shuffleEnabled: decisionSettings.shuffleEnabled,
                relatedCount: related.count))
        applySuggestionPlaybackEnd(decision, relatedVideos: related)
    }

    private func applyQueuePlaybackEnd(
        _ decision: PlaybackEndDecision,
        relatedVideos: [Video],
        queue: CurrentQueueStore
    ) async {
        switch decision {
        case .replayCurrent:
            playerLog.notice("Autoplay (queue): loop/repeat current video")
            await player.seek(to: .zero)
            player.rate = Float(settings.playbackSpeed)
        case .playQueueItem(let nextIndex):
            guard let next = await queue.videoAt(index: nextIndex) else {
                videoEnded = true
                return
            }
            playerLog.notice("Autoplay (queue): index=\(nextIndex) id=\(next.id)")
            prefetchQueueVideo(at: nextIndex + 1)
            CrashlyticsLogger.setIntendedVideo(id: next.id, title: next.title)
            load(video: next)
        case .clearQueueAndAutoplay(let suggestionIndex):
            playerLog.notice("Autoplay (queue): exhausted, clearing queue and falling back to recommendations")
            await queue.clear()
            guard relatedVideos.indices.contains(suggestionIndex) else {
                videoEnded = true
                return
            }
            let pick = relatedVideos[suggestionIndex]
            playerLog.notice("Autoplay (queue): fallback id=\(pick.id)")
            CrashlyticsLogger.setIntendedVideo(id: pick.id, title: pick.title)
            load(video: pick)
        case .clearQueueAndEnd:
            playerLog.notice("Autoplay (queue): exhausted, clearing queue and ending")
            await queue.clear()
            videoEnded = true
        case .autoplaySuggestion, .end:
            await queue.clear()
            applySuggestionPlaybackEnd(decision, relatedVideos: relatedVideos)
        }
    }

    private func applySuggestionPlaybackEnd(_ decision: PlaybackEndDecision, relatedVideos: [Video]) {
        switch decision {
        case .replayCurrent:
            playerLog.notice("Autoplay: loop enabled, replaying current video")
            player.seek(to: .zero)
            player.rate = Float(settings.playbackSpeed)
        case .autoplaySuggestion(let index):
            guard relatedVideos.indices.contains(index) else {
                videoEnded = true
                return
            }
            let pick = relatedVideos[index]
            let source = settings.shuffleEnabled ? "Shuffle" : "Autoplay"
            playerLog.notice("\(source): loading id=\(pick.id)")
            CrashlyticsLogger.setIntendedVideo(id: pick.id, title: pick.title)
            load(video: pick)
        case .end, .clearQueueAndEnd, .clearQueueAndAutoplay, .playQueueItem:
            videoEnded = true
        }
    }
}
