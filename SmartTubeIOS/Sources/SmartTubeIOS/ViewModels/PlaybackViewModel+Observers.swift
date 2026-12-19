import AVFoundation
import SmartTubeIOSCore
import os

#if canImport(UIKit)
import MediaPlayer
#endif

private let playerLog = CrashlyticsLogger(category: "Player")

// MARK: - AVPlayer Observers

extension PlaybackViewModel {

    func setupTimeObserver() {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: nil) { [weak self] time in
            guard let self else { return }
            let seconds = time.seconds
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Don't overwrite the slider position or trigger SponsorBlock auto-seeks
                // while the user is scrubbing. Auto-seeks call seek() → showControls() →
                // scheduleControlsHide(), which cancels and restarts the 4 s hide-timer
                // every 0.5 s, preventing controls from ever auto-hiding post-scrub.
                guard !self.isScrubbing else { return }
                guard !self.sponsorBlockManager.isSkippingSegment else { return }
                // Suspend time updates during a quality-change transition: the new
                // AVPlayerItem is not yet ready and player.currentTime() may return 0
                // or a stale value. currentTime is restored by qualityItemDidBecomeReady.
                guard !self.isQualityChangePending else { return }
                self.currentTime = seconds
                self.checkSponsorSkip(at: seconds)
                self.updateCaptionCue(for: seconds)
                if self.statsForNerdsVisible { self.updateStatsSnapshot() }
                if self.isPlaying,
                    HistoryRecordingPolicy.allowsRecording(settings: self.settings),
                    self.duration > 0
                {
                    await self.tracker.checkpointIfDue(position: seconds, duration: self.duration)
                }
            }
        }
    }

    func setupRateObserver() {
        // KVO on player.rate so isPlaying stays in sync when the system externally
        // pauses the player (e.g. headphones removed, audio session interruption ends
        // without shouldResume). Without this, isPlaying stays true while the player
        // is actually silent, causing handleForeground() to re-start a ghost session.
        rateObserver = player.observe(\.rate, options: [.new]) { [weak self] _, change in
            guard let self, let newRate = change.newValue else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Ignore rate changes that we ourselves triggered (load/pause/resume/stop)
                // by only acting when the player goes silent unexpectedly while we
                // believed it was playing.
                //
                // Also ignore rate→0 when currentTime is within 1 s of the total
                // duration: that's the video naturally reaching its end, not a stall.
                // In that case AVFoundation will post didPlayToEndTimeNotification
                // immediately after, which calls handlePlaybackEnd() correctly.
                // Without this guard the recovery logic seeks back by ~1 s and fights
                // the natural ending, causing repeated spurious stall reports and
                // blocking the end-of-video / autoplay-next flow (crash log confirmed
                // via Crashlytics: stall #1–4 at t=15s for a 15.3 s video).
                let nearEnd = self.duration > 0 && self.currentTime >= self.duration - 1.0
                let playerWentSilent =
                    newRate == 0 && self.isPlaying && !self.isSwappingItem && !self.isHandlingAudioInterruption
                    && !nearEnd
                if playerWentSilent {
                    self.isPlaying = false
                    playerLog.notice("[rateObserver] player.rate→0 while isPlaying=true — syncing isPlaying=false")
                    self.stallCount += 1
                    if self.firstRapidStallTime == nil { self.firstRapidStallTime = Date() }
                    let t = Int(self.currentTime)
                    let stallError = NSError(
                        domain: "SmartTube.PlaybackStall",
                        code: 1,
                        userInfo: [
                            NSLocalizedDescriptionKey:
                                "player.rate→0 while isPlaying=true at t=\(t)s (stall #\(self.stallCount))"
                        ]
                    )
                    playerLog.recordNonFatal(
                        stallError,
                        userInfo: [
                            "video_id": self.currentVideo?.id ?? "unknown",
                            "stall_at_time": String(t),
                            "stall_count": String(self.stallCount),
                            "video_duration": String(Int(self.duration)),
                            "stall_trigger": "rateObserver",
                        ])
                    #if canImport(UIKit)
                    self.updateNowPlayingPlayback()
                    #endif
                    // Stall recovery: mirror the AVPlayerItemPlaybackStalled path (#193).
                    // Wait 2 s for the system to self-heal (audio route change, interruption
                    // resume, etc.), then nudge the pipeline if still stalled. Guard on
                    // !isPlaying (already set above) rather than isPlaying, and also on
                    // !isSwappingItem to avoid interfering with intentional item swaps.
                    // Capped at 3 attempts per item, same as the notification-based path.
                    let recoveryCount = self.stallCount
                    let elapsed = self.firstRapidStallTime.map { Date().timeIntervalSince($0) } ?? 0
                    let isRapidRepeat = elapsed < 30
                    if recoveryCount >= 3 && isRapidRepeat && self.exhaustiveRetryTask == nil {
                        // Rapid stall loop: seeks are re-stalling immediately because the
                        // format URL is expired or rate-limited (CDN returns the same broken
                        // URL after each seek). Escalate to exhaustiveRetry instead of
                        // another wasted seek. Guard on exhaustiveRetryTask == nil to avoid
                        // launching duplicate retries if further stalls fire during retry.
                        if let video = self.currentVideo {
                            playerLog.notice(
                                "[rateObserver] rapid stall loop — \(recoveryCount) stalls in \(Int(elapsed))s — escalating to exhaustiveRetry"
                            )
                            let loopError = NSError(
                                domain: "SmartTube.PlaybackStall",
                                code: 2,
                                userInfo: [
                                    NSLocalizedDescriptionKey:
                                        "Stall loop \(recoveryCount)× in \(Int(elapsed))s — format unrecoverable, escalating"
                                ]
                            )
                            self.exhaustiveRetryTask = Task {
                                await self.exhaustiveRetry(video: video, originalError: loopError)
                            }
                        }
                    } else if recoveryCount <= 3 {
                        Task { @MainActor [weak self] in
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                            guard let self, !self.isPlaying, self.player.rate == 0,
                                !self.isQualityChangePending, !self.isSwappingItem
                            else { return }
                            let seekT = self.currentTime
                            playerLog.notice(
                                "[rateObserver] recovery#\(recoveryCount): seeking to \(seekT)s to flush pipeline")
                            self.player.seek(
                                to: CMTime(seconds: seekT, preferredTimescale: 600),
                                toleranceBefore: .zero,
                                toleranceAfter: CMTime(seconds: 1, preferredTimescale: 600)
                            ) { [weak self] _ in
                                Task { @MainActor [weak self] in
                                    guard let self, !self.isPlaying, self.player.rate == 0 else { return }
                                    self.player.rate = Float(self.settings.playbackSpeed)
                                    self.isPlaying = true
                                    playerLog.notice(
                                        "[rateObserver] recovery#\(recoveryCount): rate restored, isPlaying=true")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    #if canImport(UIKit)
    func setupAirPlayObserver() {
        airPlayObserver = player.observe(\.isExternalPlaybackActive, options: [.new]) { [weak self] _, change in
            guard let self, let active = change.newValue else { return }
            Task { @MainActor [weak self] in
                self?.isAirPlaying = active
            }
        }
    }
    #endif

    /// Wires `didPlayToEndTime` for `item` into `handlePlaybackEnd()`.
    func setupEndObserver(for item: AVPlayerItem) {
        endObserverTask?.cancel()
        endObserverTask = Task { [weak self] in
            let notifications = NotificationCenter.default.notifications(
                named: AVPlayerItem.didPlayToEndTimeNotification,
                object: item
            )
            for await _ in notifications {
                guard let self, !Task.isCancelled else { return }
                self.handlePlaybackEnd()
            }
        }
    }

    /// Wires `playbackStalled` for `item`: Crashlytics non-fatal plus the
    /// bounded stall-recovery seek (#193). Used by the local-file and primary loads.
    func setupStallObserver(for item: AVPlayerItem) {
        stallObserverTask?.cancel()
        stallObserverTask = Task { @MainActor [weak self] in
            let notifications = NotificationCenter.default.notifications(
                named: AVPlayerItem.playbackStalledNotification,
                object: item
            )
            for await _ in notifications {
                guard let self, !Task.isCancelled else { return }
                self.stallCount += 1
                let t = Int(self.currentTime)
                playerLog.notice(
                    "[stall] AVPlayerItemPlaybackStalled at t=\(t)s stall#\(self.stallCount) video=\(self.currentVideo?.id ?? "unknown")"
                )
                let stallError = NSError(
                    domain: "SmartTube.PlaybackStall",
                    code: 0,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "AVPlayerItemPlaybackStalled at t=\(t)s (stall #\(self.stallCount))"
                    ]
                )
                playerLog.recordNonFatal(
                    stallError,
                    userInfo: [
                        "video_id": self.currentVideo?.id ?? "unknown",
                        "stall_at_time": String(t),
                        "stall_count": String(self.stallCount),
                        "video_duration": String(Int(self.duration)),
                        "stall_trigger": "AVPlayerItemPlaybackStalled",
                    ])
                // Stall recovery (#193): wait 2 s for AVPlayer to self-heal;
                // if still stalled, nudge the pipeline with a near-zero seek
                // + explicit rate restore. Capped at 3 attempts per item.
                let recoveryCount = self.stallCount
                if recoveryCount <= 3 {
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        guard let self, self.isPlaying, self.player.rate == 0,
                            !self.isQualityChangePending
                        else { return }
                        let seekT = self.currentTime
                        playerLog.notice(
                            "[stall] recovery#\(recoveryCount): seeking to \(seekT)s to flush pipeline")
                        self.player.seek(
                            to: CMTime(seconds: seekT, preferredTimescale: 600),
                            toleranceBefore: .zero,
                            toleranceAfter: CMTime(seconds: 1, preferredTimescale: 600)
                        ) { [weak self] _ in
                            Task { @MainActor [weak self] in
                                guard let self, self.isPlaying else { return }
                                self.player.rate = Float(self.settings.playbackSpeed)
                                playerLog.notice("[stall] recovery#\(recoveryCount): rate restored")
                            }
                        }
                    }
                }
            }
        }
    }

    /// fix12: lightweight stall counter for a parked item reused by `load()` —
    /// logs only, with no Crashlytics non-fatal or recovery seek (preserved as-is).
    func setupParkedStallObserver(for item: AVPlayerItem) {
        stallObserverTask?.cancel()
        stallObserverTask = Task { @MainActor [weak self, item] in
            let notifications = NotificationCenter.default.notifications(
                named: AVPlayerItem.playbackStalledNotification, object: item
            )
            for await _ in notifications {
                guard let self, !Task.isCancelled else { return }
                self.stallCount += 1
                playerLog.notice("[fix12/stall] playbackStalled at t=\(Int(self.currentTime))s #\(self.stallCount)")
            }
        }
    }

    /// Primary-load item status observer (readyToPlay / failed / unknown).
    /// The caller must `replaceCurrentItem` before calling this (BUG-009),
    /// matching the ordering preserved at the `loadAsync` call site.
    func setupItemStatusObserver(for item: AVPlayerItem, isHLS: Bool, hasHLSURL: Bool) {
        itemObserverTask?.cancel()
        itemObserverTask = Task { [weak self, item] in
            for await status in item.statusStream {
                guard let self, !Task.isCancelled else { return }
                switch status {
                case .readyToPlay:
                    let elapsedMs: Int
                    if let monotonicStart = self.videoLoadStartedMonotonic {
                        let elapsed = PerformanceSignposts.shared.recordPlaybackFirstFrame(
                            since: monotonicStart,
                            streamType: isHLS ? "primaryHLS" : "primaryDirect")
                        elapsedMs = elapsed.millisecondsRounded
                    } else {
                        elapsedMs = Int(Date().timeIntervalSince(self.videoLoadStartedAt) * 1000)
                    }
                    self.timeToPlayMs = elapsedMs
                    playerLog.notice(
                        "✅ AVPlayerItem readyToPlay — video=\(self.currentVideo?.id ?? "nil") rate=\(self.player.rate) timeControlStatus=\(self.player.timeControlStatus.rawValue) isAudioOnlyMode=\(self.isAudioOnlyMode)"
                    )
                    playerLog.notice(
                        "[benchmark] readyToPlay in \(elapsedMs) ms since load() — videoId=\(self.currentVideo?.id ?? "nil") title=\(self.currentVideo?.title ?? "nil")"
                    )
                    // Only set the stream type here if a fallback path hasn't already set it
                    // (fallback paths set it in attemptURL/tryWebViewHLS readyToPlay handlers).
                    if self.lastSuccessfulStreamType == "unknown" {
                        self.lastSuccessfulStreamType = isHLS ? "primaryHLS" : "primaryDirect"
                    }
                    if elapsedMs > 4_000 {
                        CrashlyticsLogger.recordSlowVideoLoad(
                            videoId: self.currentVideo?.id ?? "unknown",
                            elapsedMs: elapsedMs,
                            streamType: self.lastSuccessfulStreamType,
                            hasError: item.error != nil,
                            errorDescription: item.error?.localizedDescription
                        )
                    }
                    // Refresh duration from the AVPlayerItem now that it is
                    // ready — the API metadata may have been absent (nil) or
                    // inaccurate, which would leave duration=0 and break scrubbing
                    // (every seekBar drag computes fraction*0 = 0).
                    let itemDur = item.duration.seconds
                    if itemDur.isFinite && itemDur > 0 {
                        let prevDur = self.duration
                        self.duration = itemDur
                        playerLog.notice(
                            "[duration] updated from AVPlayerItem: \(String(format: "%.1f", itemDur))s (was \(String(format: "%.1f", prevDur))s from metadata)"
                        )
                    } else if self.duration == 0 {
                        // Some HLS streams report .invalid duration at readyToPlay and
                        // deliver it later via KVO once playlist segments are parsed.
                        // Watch for the first valid value so the scrubber is not
                        // permanently greyed out (#183).
                        self.durationObserverTask?.cancel()
                        self.durationObserverTask = Task { [weak self, weak item] in
                            guard let self, let item else { return }
                            for await seconds in item.firstValidDurationStream {
                                guard !Task.isCancelled else { return }
                                let prev = self.duration
                                self.duration = seconds
                                playerLog.notice(
                                    "[duration] deferred KVO update: \(String(format: "%.1f", seconds))s (was \(String(format: "%.1f", prev))s)"
                                )
                                break
                            }
                        }
                    }
                    if let pos = self.savedPositionToRestore, pos > 0 {
                        self.savedPositionToRestore = nil
                        self.seek(to: pos)
                    }
                    // Load alternate audio renditions (dubbed / translated tracks).
                    self.loadAudioTracks(from: item)  // Dismiss the spinner: the first frame is ready to display.
                    // Previously this was done after player.rate was set, which
                    // dismissed the spinner before buffering completed on slow
                    // networks (GitHub issue #53).
                    self.isLoading = false
                    // Fast-start quality ramp: first frame is visible now. Upgrade
                    // ABR hints to the user's preferred quality so AVPlayer switches
                    // to a higher-quality variant during continued playback. This is
                    // a hint update only — no item replacement, no stutter.
                    if hasHLSURL {
                        let targetMaxH = self.settings.preferredQuality.maxHeight
                        Task { [weak self, weak item] in
                            try? await Task.sleep(for: .milliseconds(800))
                            guard let self, !Task.isCancelled else { return }
                            self.timeToHighQualityMs = Int(Date().timeIntervalSince(self.videoLoadStartedAt) * 1000)
                            // Reset to system default so scrubbing has a comfortable
                            // forward buffer after the first frame is on screen.
                            item?.preferredForwardBufferDuration = 0
                            if let h = targetMaxH {
                                let hf = CGFloat(h)
                                item?.preferredMaximumResolution = CGSize(width: hf * 4, height: hf)
                                item?.preferredPeakBitRate = self.peakBitRate(for: h)
                                playerLog.notice("[fast-start] ABR ramp → \(h)p + buffer unconstrained")
                            } else {
                                item?.preferredMaximumResolution = .zero
                                item?.preferredPeakBitRate = 0
                                playerLog.notice(
                                    "[fast-start] ABR ramp → Auto (unconstrained) + buffer unconstrained")
                            }
                        }
                    }
                case .failed:
                    let err = item.error.map { "\($0)" } ?? "nil"
                    playerLog.error("❌ AVPlayerItem failed: \(err)")
                    if let video = self.currentVideo {
                        self.exhaustiveRetryTask?.cancel()
                        self.exhaustiveRetryTask = Task {
                            await self.exhaustiveRetry(video: video, originalError: item.error)
                        }
                    } else {
                        self.error = item.error
                    }
                case .unknown:
                    playerLog.notice("AVPlayerItem status: unknown (loading)")
                @unknown default:
                    break
                }
            }
        }
    }

    /// Local-file item status observer (readyToPlay / failed / unknown).
    /// The caller wires this before `replaceCurrentItem` (task-80 rule).
    func setupLocalFileItemObserver(for item: AVPlayerItem, video: Video) {
        itemObserverTask?.cancel()
        itemObserverTask = Task { [weak self] in
            for await status in item.statusStream {
                guard let self, !Task.isCancelled else { return }
                switch status {
                case .readyToPlay:
                    playerLog.notice(
                        "[benchmark] readyToPlay — local-file — videoId=\(video.id) title=\(video.title)")
                    self.loadAudioTracks(from: item)
                    self.isLoading = false
                case .failed:
                    playerLog.error("❌ local-file AVPlayerItem failed: \(String(describing: item.error))")
                    self.error = item.error
                case .unknown:
                    break
                @unknown default:
                    break
                }
            }
        }
    }

    // MARK: - Network reconnect recovery (PL-01)
    //
    // When connectivity returns (`.networkDidBecomeAvailable`) while this
    // session sits in a transient network-error state, spend one bounded
    // `PlaybackReconnectPolicy` attempt on the existing `retryLoad()`.
    // No fallback cascade or stream-method selection changes here: the
    // retry is the same from-scratch reload the error banner's button
    // already triggers. Attempts are epoch-guarded and scheduled in a
    // cancellable task, cancelled by `load()`/`stop()`/`suspend()` via
    // `resetNetworkReconnectSession()`; the budget resets when playback
    // reaches `isPlaying` (see PlaybackViewModel.isPlaying didSet).

    /// Subscribes to `.networkDidBecomeAvailable` for this VM's lifetime.
    /// Installed in init (not PlayerView) so recovery also works from the
    /// mini-player, where PlayerView is dismissed but this VM keeps
    /// playing. Cancelled in deinit.
    func setupNetworkReconnectObserver() {
        let center = notificationCenter
        networkReconnectObserverTask = Task { @MainActor [weak self] in
            for await _ in center.notifications(named: .networkDidBecomeAvailable) {
                guard let self else { return }
                self.handleNetworkDidBecomeAvailable()
            }
        }
    }

    /// True when the current `error` is a transient network failure —
    /// the same Core classification the `error` didSet uses to suppress
    /// Crashlytics non-fatals, so "noisy expected failure" and
    /// "worth one reconnect retry" can never disagree.
    var hasTransientNetworkError: Bool {
        guard let error else { return false }
        return PlaybackReconnectFailureKind.classify(error) == .transientNetwork
    }

    /// Ends the current reconnect session: invalidates any scheduled
    /// retry (epoch bump + task cancel) and restores the attempt budget.
    /// Called on new load, stop, suspend, and on reaching playback.
    func resetNetworkReconnectSession() {
        networkReconnectEpoch &+= 1
        networkReconnectTask?.cancel()
        networkReconnectTask = nil
        networkReconnectTracker.reset()
    }

    /// Handles one connectivity-return notification. `now` is injectable
    /// so tests drive the policy with a fake monotonic clock.
    func handleNetworkDidBecomeAvailable(now: MonotonicInstant = MonotonicClock.system.now()) {
        // Only an idle, failed load may reconnect-retry: healthy playback
        // (no error) and in-flight loads (which succeed or fail on their
        // own) are left strictly alone.
        guard currentVideo != nil, !isLoading, let error else { return }
        let kind = PlaybackReconnectFailureKind.classify(error)
        guard kind.isRecoverable else {
            playerLog.notice(
                "[reconnect] network returned but error is not transient (\(String(describing: error))) — no retry")
            return
        }
        guard networkReconnectTask == nil else {
            playerLog.notice("[reconnect] retry already scheduled for this flap — ignoring duplicate notification")
            return
        }
        claimAndScheduleNetworkReconnect(kind: kind, now: now)
    }

    private func claimAndScheduleNetworkReconnect(
        kind: PlaybackReconnectFailureKind,
        now: MonotonicInstant
    ) {
        guard let videoId = currentVideo?.id else { return }
        let epoch = networkReconnectEpoch
        switch networkReconnectTracker.claim(failure: kind, now: now) {
        case .noRetry(let reason):
            playerLog.notice(
                "[reconnect] policy refused retry (\(reason)) — attempts=\(networkReconnectTracker.attemptCount) video=\(videoId)"
            )
        case .retry(let attempt, let retryAfter):
            let delay = retryAfter.seconds
            playerLog.notice(
                "[reconnect] attempt \(attempt)/\(networkReconnectTracker.policy.maxAttempts) — delay=\(delay)s video=\(videoId)"
            )
            if delay <= 0 {
                performNetworkReconnectRetry(epoch: epoch, videoId: videoId)
            } else {
                // Backoff: connectivity flapped back inside the cooldown.
                // Schedule exactly one delayed attempt; duplicate
                // notifications see `networkReconnectTask != nil` above.
                networkReconnectTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(delay))
                    guard let self, !Task.isCancelled, self.networkReconnectEpoch == epoch else { return }
                    self.networkReconnectTask = nil
                    self.performNetworkReconnectRetry(epoch: epoch, videoId: videoId)
                }
            }
        }
    }

    private func performNetworkReconnectRetry(epoch: Int, videoId: String) {
        // Re-validate everything at fire time: a stop/new load/suspend
        // bumps the epoch, a manual retry clears the error, and a
        // successful load clears both — any of those makes this stale.
        guard networkReconnectEpoch == epoch, currentVideo?.id == videoId, !isLoading,
            hasTransientNetworkError
        else {
            playerLog.notice("[reconnect] stale retry dropped — epoch=\(epoch) video=\(videoId)")
            return
        }
        networkReconnectRetryCount += 1
        playerLog.notice(
            "[reconnect] performing retryLoad() — attempt=\(networkReconnectTracker.attemptCount) video=\(videoId)")
        if let action = networkReconnectRetryAction {
            action()
        } else {
            retryLoad()
        }
    }
}
