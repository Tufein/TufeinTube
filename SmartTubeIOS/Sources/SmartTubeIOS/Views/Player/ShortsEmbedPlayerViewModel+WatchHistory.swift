#if !os(tvOS)
import Foundation
import os
import SmartTubeIOSCore

private let shortsLog = Logger(subsystem: appSubsystem, category: "ShortsPlayer")

// MARK: - Watch History / Mark-as-Watched
//
// Adapts TOSPlayerViewModel+WatchHistory.swift's WatchtimeTracker integration for a
// view model that plays many Shorts in sequence (one persistent instance per Shorts
// session, vs. one TOSPlayerViewModel instance per video). TOS calls
// tracker.transition(...) ONCE, from "ready" — opening the session for its single
// video with a no-op flush (no prior video in that instance's lifetime). Here,
// transitionWatchHistory(to:) is called from EVERY loadShort(video:) (see Task 7,
// Step 3): each swipe both flushes the OUTGOING Short's watch interval
// ([0, currentTime], via tracker.transition's returned closure) and opens a fresh
// session for the incoming Short. The very first call behaves like TOS's: the
// tracker's internal videoId is empty, so the flush closure no-ops.

extension ShortsEmbedPlayerViewModel {

    /// Flushes the outgoing Short's watch-progress report and opens a WatchtimeTracker
    /// session for `newVideoId`. Must be called BEFORE `loadShort(video:)` resets
    /// `currentTime`/`duration`/`videoId` to the new Short's (zeroed) values — see
    /// Task 7, Step 3.
    func transitionWatchHistory(to newVideoId: String, videoMetadata: Video? = nil) {
        guard HistoryRecordingPolicy.allowsRecording(settings: settings) else {
            // VX-01: global incognito / history disabled — drop any previous session
            // without flushing and never open a new one.
            tracker.setHistorySuppressed(true)
            tracker.reset()
            if settings.incognitoModeEnabled {
                shortsLog.debug("[watchtime] global incognito — skipping tracker transition")
            } else {
                shortsLog.debug("[watchtime] history disabled — skipping tracker transition")
            }
            return
        }
        tracker.setHistorySuppressed(false)
        // #150 parity: record the Short in on-device history when history is allowed
        // (skip standby pre-warm VMs that haven't been promoted to playback).
        // The real Short metadata (title/channel/thumbnail/id) is supplied by loadShort
        // so the history card isn't a blank "Short" placeholder.
        recordLocalHistoryIfAllowed(videoId: newVideoId, videoMetadata: videoMetadata)
        let outgoingVideoId = videoId
        let flush = tracker.transition(
            to: newVideoId, cpn: InnerTubeAPI.generateCPN(),
            flushPosition: currentTime, flushDuration: duration
        )
        Task { await flush() }
        shortsLog.notice("[watchtime] session transitioned \(outgoingVideoId) → \(newVideoId)")

        // Resolve cached account-bound tracking URLs for the new video — mirrors
        // TOSPlayerViewModel+WatchHistory.swift's beginWatchtimeTracking() cache
        // consume. A cache miss simply leaves trackingURLs nil (anonymous reporting),
        // which is still functionally correct.
        Task {
            let cached = await VideoPreloadCache.shared.consume(videoId: newVideoId)
            let urls = cached.trackingURLs ?? nil
            self.tracker.setTrackingURLs(urls)
            shortsLog.notice(
                "[watchtime] trackingURLs resolved for \(newVideoId): \(urls != nil ? "account-bound" : "none")")
        }
    }

    /// Checkpoints the last-displayed Short's watch position/duration when the Shorts
    /// player session ends. Identical to
    /// TOSPlayerViewModel+WatchHistory.swift's saveProgress() — called from
    /// `ShortsPlayerView.onDisappear` (Task 9).
    func saveProgress() {
        guard HistoryRecordingPolicy.allowsRecording(settings: settings), duration > 0 else {
            tracker.setHistorySuppressed(true)
            shortsLog.debug(
                "[watchtime] saveProgress skipped — incognito=\(self.settings.incognitoModeEnabled, privacy: .public) historyState=\(self.settings.historyState.rawValue, privacy: .public) duration=\(self.duration, format: .fixed(precision: 1))s"
            )
            return
        }
        // Covers a standby VM that was promoted via activate() without a fresh
        // transitionWatchHistory() call.
        recordLocalHistoryIfAllowed(
            videoId: videoId, channelIdOverride: channelId, videoMetadata: currentVideoMetadata)
        let pos = currentTime
        let dur = duration
        Task {
            await self.tracker.checkpoint(position: pos, duration: dur)
            shortsLog.notice("[watchtime] checkpoint saved — videoId=\(self.videoId) pos=\(Int(pos))s dur=\(Int(dur))s")
        }
    }

    /// Records the currently playing Short in the local watch-history store.
    /// Standby pre-warm VMs are skipped until promoted. Uses the real Short
    /// metadata when available so LocalWatchHistoryStore doesn't end up with a
    /// placeholder title.
    func recordLocalHistoryIfAllowed(
        videoId: String, channelIdOverride: String? = nil, videoMetadata: Video? = nil
    ) {
        guard HistoryRecordingPolicy.allowsLocalHistory(settings: settings) else { return }
        guard !isStandby, !videoId.isEmpty else { return }
        var record: Video
        if let metadata = videoMetadata, metadata.id == videoId {
            record = metadata
        } else {
            record = Video(
                id: videoId, title: "", channelTitle: "", channelId: channelIdOverride, isShort: true)
        }
        if record.channelId == nil, let channelIdOverride, !channelIdOverride.isEmpty {
            record.channelId = channelIdOverride
        }
        record.isShort = true
        historyStore.record(record)
    }
}
#endif  // !os(tvOS)
