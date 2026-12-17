import AVFoundation
import SmartTubeIOSCore
import os

private let audioOnlyLog = CrashlyticsLogger(category: "AudioOnly")

// MARK: - Audio-Only Playback Mode

extension PlaybackViewModel {

    /// Toggles audio-only mode on the **currently playing video** immediately.
    /// - Turning ON: overlay appears immediately; attempts to swap to an audio-only
    ///   stream in the background. If the swap fails, the overlay stays visible with
    ///   HLS audio playing underneath — the setting is NOT reverted.
    /// - Turning OFF: overlay hides; reloads HLS only if an audio-only stream was
    ///   successfully loaded (tracked by `audioOnlyItemActive`).
    /// The caller is responsible for persisting `store.settings.audioOnlyMode`.
    func toggleAudioOnlyLive() {
        let savedTime = currentTime
        let newMode = !isAudioOnlyMode
        isAudioOnlyMode = newMode
        settings.audioOnlyMode = newMode
        baseSettings.audioOnlyMode = newMode
        toastMessage =
            newMode
            ? String(localized: "Audio-Only Mode", bundle: .module)
            : String(localized: "Video Mode", bundle: .module)
        applyAudioOnlyModeChange(newMode, seekTo: savedTime)
    }

    /// Applies an audio-only mode change to the current AVPlayerItem with
    /// cancellation + epoch guards so rapid toggles (overlay button vs. Settings
    /// switch) cannot let a stale asset load replace the wrong item or clobber a
    /// newer toggle's state. Must run on the main actor.
    func applyAudioOnlyModeChange(_ enabled: Bool, seekTo time: TimeInterval? = nil) {
        let savedTime = time ?? currentTime
        audioOnlyTransitionEpoch &+= 1
        let epoch = audioOnlyTransitionEpoch
        audioOnlyTransitionTask?.cancel()
        audioOnlyTransitionTask = nil

        if enabled {
            guard currentVideo != nil, playerInfo != nil else { return }
            guard !(playerInfo?.video.isLive ?? false) else {
                audioOnlyLog.notice("Audio-only: skipped for live stream id=\(self.currentVideo?.id ?? "nil")")
                return
            }
            guard !audioOnlyItemActive else { return }
            audioOnlyTransitionTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.loadAudioOnlyItemIfEnabled(seekTo: savedTime, liveToggle: true, epoch: epoch)
            }
        } else {
            guard audioOnlyItemActive else { return }
            audioOnlyItemActive = false
            audioOnlyTransitionTask = Task { @MainActor [weak self] in
                guard let self, self.audioOnlyTransitionEpoch == epoch else { return }
                // Restore the user's quality preference (fixes W6: passing nil dropped the preference).
                await self.reloadHLSItem(seekTo: savedTime, quality: self.settings.preferredQuality)
            }
        }
    }

    /// Invalidates any in-flight audio-only swap. Called from `load()`/`stop()`
    /// so a transition from the previous video cannot touch the next session.
    func cancelAudioOnlyTransition() {
        audioOnlyTransitionEpoch &+= 1
        audioOnlyTransitionTask?.cancel()
        audioOnlyTransitionTask = nil
    }

    /// Entry point called from `loadAsync()` only when `isAudioOnlyMode == true`
    /// and `playerInfo` is already populated by the normal fetch.
    ///
    /// The existing HLS item is already loaded when this runs. If every audio-only
    /// attempt fails the HLS item remains active — the user gets video silently.
    /// - Parameter liveToggle: When `true` (called from `toggleAudioOnlyLive` or an
    ///   external settings change), audio load failures do NOT revert `isAudioOnlyMode`
    ///   — the overlay stays visible with HLS audio playing underneath. When `false`
    ///   (new video load), failures silently fall back to HLS and reset the flag.
    /// - Parameter epoch: Live-transition generation; when non-nil, any mismatch
    ///   means a newer toggle superseded this transition and all further mutations
    ///   must stop.
    func loadAudioOnlyItemIfEnabled(
        seekTo seekTime: TimeInterval = 0, liveToggle: Bool = false, epoch: Int? = nil
    ) async {
        guard isAudioOnlyMode, !Task.isCancelled else { return }
        if let epoch, audioOnlyTransitionEpoch != epoch { return }
        guard let info = playerInfo else { return }

        // Live streams have no adaptive audio-only URL. Leave HLS path untouched.
        guard !info.video.isLive else {
            audioOnlyLog.notice("Audio-only: skipped for live stream id=\(info.video.id)")
            return
        }

        // Attempt 1: iOS client URL (already in memory, zero extra network cost).
        if let url = info.bestAdaptiveAudioURL {
            let success = await tryLoadAudioURL(
                url, userAgent: InnerTubeClients.iOS.userAgent, seekTo: seekTime, liveToggle: liveToggle,
                epoch: epoch)
            if success { return }
            if Task.isCancelled || isStaleAudioOnlyEpoch(epoch) { return }
            audioOnlyLog.notice("Audio-only: iOS client URL failed, retrying with android_vr")
        }

        // Attempt 2: android_vr client — no PO Token required for unauthenticated users.
        await retryAudioOnlyWithAndroidVR(
            videoId: info.video.id, seekTo: seekTime, liveToggle: liveToggle, epoch: epoch)
    }

    private func isStaleAudioOnlyEpoch(_ epoch: Int?) -> Bool {
        guard let epoch else { return false }
        return audioOnlyTransitionEpoch != epoch
    }

    /// Builds an `AVURLAsset` for the given audio URL, checks playability, and replaces
    /// the current player item. Returns `true` on success.
    private func tryLoadAudioURL(
        _ url: URL, userAgent: String, seekTo seekTime: TimeInterval = 0, liveToggle: Bool = false,
        epoch: Int? = nil
    ) async -> Bool {
        let opts: [String: Any] = [
            "AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": userAgent]
        ]
        let asset = AVURLAsset(url: url, options: opts)
        guard (try? await asset.load(.isPlayable)) == true else { return false }
        guard !Task.isCancelled, !isStaleAudioOnlyEpoch(epoch) else { return false }

        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .spectral

        // Set up an item observer before replacing the current item, matching the
        // pattern used by every other load path. Without this the audio item's
        // .failed status is never observed, causing silent playback stalls.
        // BUG-009 fix: replace the current item BEFORE setting up the observer.
        audioOnlyItemActive = true
        player.replaceCurrentItem(with: item)
        itemObserverTask?.cancel()
        itemObserverTask = Task { [weak self] in
            for await status in item.statusStream {
                guard let self, !Task.isCancelled else { return }
                guard !self.isStaleAudioOnlyEpoch(epoch) else { return }
                switch status {
                case .readyToPlay:
                    audioOnlyLog.notice(
                        "[benchmark] readyToPlay — audio-only — videoId=\(self.currentVideo?.id ?? "nil") title=\(self.currentVideo?.title ?? "nil")"
                    )
                    audioOnlyLog.notice("✅ Audio-only AVPlayerItem readyToPlay")
                    if seekTime > 0 { self.seek(to: seekTime) }
                    self.player.rate = Float(self.settings.playbackSpeed)
                    self.isPlaying = true
                    self.loadAudioTracks(from: item)
                    // Dismiss the spinner — audio item is buffered and playing.
                    self.isLoading = false
                case .failed:
                    let err = item.error.map { "\($0)" } ?? "nil"
                    audioOnlyLog.error("❌ Audio-only AVPlayerItem failed: \(err)")
                    self.audioOnlyItemActive = false
                    // BUG-008 fix: only reset isAudioOnlyMode when this is NOT a live toggle.
                    // On liveToggle, the overlay stays visible with HLS audio underneath.
                    if !liveToggle {
                        self.isAudioOnlyMode = false
                    }
                    self.error = item.error
                case .unknown:
                    audioOnlyLog.notice("Audio-only: AVPlayerItem status unknown (loading)")
                @unknown default:
                    break
                }
            }
        }

        // BUG-010 fix: restart endObserverTask so autoplay-to-next works in audio-only mode.
        // The main loadAsync sets up endObserverTask for the HLS AVPlayerItem; when we replace
        // that item with an audio-only AVPlayerItem, the old observer watches the wrong object
        // and didPlayToEndTimeNotification is never delivered.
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

        audioOnlyLog.notice("Audio-only: loaded \(url.absoluteString.prefix(80))")
        return true
    }

    /// Fetches player info with the android_vr client and retries loading the audio URL.
    /// Falls back to the existing HLS item (already in player) on any failure.
    private func retryAudioOnlyWithAndroidVR(
        videoId: String, seekTo seekTime: TimeInterval = 0, liveToggle: Bool = false, epoch: Int? = nil
    ) async {
        do {
            let vrInfo = try await api.fetchPlayerInfoAndroidVR(videoId: videoId)
            if Task.isCancelled || isStaleAudioOnlyEpoch(epoch) { return }
            if let url = vrInfo.bestAdaptiveAudioURL {
                let success = await tryLoadAudioURL(
                    url, userAgent: InnerTubeClients.AndroidVR.userAgent, seekTo: seekTime, liveToggle: liveToggle,
                    epoch: epoch)
                if success { return }
            }
        } catch {
            audioOnlyLog.error("Audio-only: android_vr fetch failed: \(error)")
        }

        if Task.isCancelled || isStaleAudioOnlyEpoch(epoch) { return }
        // Both attempts failed.
        audioOnlyItemActive = false
        if liveToggle {
            // Live toggle: keep overlay showing with HLS audio underneath.
            // Don't reset isAudioOnlyMode — the user's preference stays.
            audioOnlyLog.notice("Audio-only: all attempts failed (live toggle) — overlay stays, HLS audio continues")
            toastMessage = "Audio-only stream unavailable — showing thumbnail"
        } else {
            // New video load: silently fall back to HLS video.
            audioOnlyLog.notice("Audio-only: all attempts failed, falling back to HLS")
            isAudioOnlyMode = false
        }
    }
}
