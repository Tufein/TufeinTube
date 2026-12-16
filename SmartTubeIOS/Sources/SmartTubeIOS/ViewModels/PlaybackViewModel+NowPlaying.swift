import AVFoundation
import SmartTubeIOSCore
import os

#if canImport(UIKit)
import UIKit
import MediaPlayer
#endif

private let playerLog = CrashlyticsLogger(category: "Player")

// File-scope factory — deliberately nonisolated so MPMediaItemArtwork can invoke the
// returned closure from MediaPlayer's internal serial queue without triggering the
// Swift 6 actor-isolation assertion (_swift_task_checkIsolatedSwift → EXC_BREAKPOINT).
// An inline closure defined inside a @MainActor method inherits @MainActor isolation
// even when it only captures a value-type snapshot; extracting it here breaks that.
#if canImport(UIKit)
private func makeNonisolatedArtworkProvider(image: UIImage) -> (CGSize) -> UIImage {
    { _ in image }
}
#endif

// MARK: - Now Playing (lock screen + Dynamic Island)

#if canImport(UIKit)
extension PlaybackViewModel {

    func setupAudioSessionObserver() {
        audioSessionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let self,
                let typeValue = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                let type = AVAudioSession.InterruptionType(rawValue: typeValue)
            else { return }
            switch type {
            case .began:
                // System (phone call, Siri, etc.) took the audio session — note we
                // were playing so we can resume when it ends.
                playerLog.notice("[interruption] began — pausing player")
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.wasPlayingBeforeInterruption = self.isPlaying
                    self.isHandlingAudioInterruption = true
                    self.player.pause()
                    self.isPlaying = false
                    self.updateNowPlayingPlayback()
                }
            case .ended:
                let optionsValue = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
                playerLog.notice("[interruption] ended — shouldResume=\(options.contains(.shouldResume))")
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    do {
                        try AVAudioSession.sharedInstance().setActive(true)
                    } catch {
                        playerLog.error("[interruption] setActive failed: \(error.localizedDescription)")
                    }
                    if options.contains(.shouldResume) && self.wasPlayingBeforeInterruption {
                        self.player.rate = Float(self.settings.playbackSpeed)
                        self.isPlaying = true
                        self.updateNowPlayingPlayback()
                    }
                    self.isHandlingAudioInterruption = false
                    self.wasPlayingBeforeInterruption = false
                }
            @unknown default:
                break
            }
        }
    }

    func setupRemoteCommandCenter() {
        let intervals = NowPlayingSkipIntervals(settings: settings)
        // Register through the shared coordinator so configuring this player never
        // wipes the other player's (TOS) handlers with removeTarget(nil).
        NowPlayingCommandCenter.configure(
            owner: .standard,
            handlers: .init(
                play: { [weak self] in
                    guard let self else { return }
                    self.player.rate = Float(self.settings.playbackSpeed)
                    self.isPlaying = true
                    self.updateNowPlayingPlayback()
                },
                pause: { [weak self] in
                    guard let self else { return }
                    self.player.pause()
                    self.isPlaying = false
                    self.updateNowPlayingPlayback()
                },
                togglePlayPause: { [weak self] in
                    self?.togglePlayPause()
                },
                skipForward: { [weak self] interval in
                    guard let self else { return }
                    let seconds =
                        interval > 0 ? interval : NowPlayingSkipIntervals(settings: self.settings).forward
                    self.seekRelative(seconds: seconds)
                },
                skipBackward: { [weak self] interval in
                    guard let self else { return }
                    let seconds =
                        interval > 0 ? interval : NowPlayingSkipIntervals(settings: self.settings).backward
                    self.seekRelative(seconds: -seconds)
                },
                seek: { [weak self] position in
                    self?.seek(to: position)
                },
                next: { [weak self] in
                    self?.playNext()
                },
                previous: { [weak self] in
                    self?.playPrevious()
                }
            ))
        NowPlayingCommandCenter.setPreferredIntervals(intervals)

        let center = MPRemoteCommandCenter.shared()
        center.nextTrackCommand.isEnabled = hasNext
        center.previousTrackCommand.isEnabled = hasPrevious
    }

    func updateNowPlayingInfo() {
        let video = playerInfo?.video ?? currentVideo
        guard let video else {
            nowPlayingInfoCache = [:]
            setNowPlayingInfo(nil)
            return
        }
        let metadata = NowPlayingMetadata(
            title: video.title,
            artist: video.channelTitle,
            duration: duration,
            elapsed: currentTime,
            playbackRate: isPlaying ? Double(player.rate) : 0.0,
            defaultPlaybackRate: 1.0,
            isLive: video.isLive,
            assetURL: NowPlayingMetadata.watchURL(forVideoID: video.id),
            externalContentIdentifier: video.id)
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: metadata.title,
            MPMediaItemPropertyArtist: metadata.artist,
            MPNowPlayingInfoPropertyMediaType: NSNumber(value: MPNowPlayingInfoMediaType.video.rawValue),
            MPNowPlayingInfoPropertyIsLiveStream: NSNumber(value: metadata.isLive),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: NSNumber(value: metadata.elapsed),
            MPNowPlayingInfoPropertyPlaybackRate: NSNumber(value: metadata.playbackRate),
            MPNowPlayingInfoPropertyDefaultPlaybackRate: NSNumber(value: metadata.defaultPlaybackRate),
        ]
        if let duration = metadata.duration {
            info[MPMediaItemPropertyPlaybackDuration] = NSNumber(value: duration)
        }
        if let assetURL = metadata.assetURL {
            info[MPNowPlayingInfoPropertyAssetURL] = assetURL as NSURL
        }
        if let contentID = metadata.externalContentIdentifier {
            info[MPNowPlayingInfoPropertyExternalContentIdentifier] = contentID
        }
        nowPlayingInfoCache = info

        // Artwork — capture the current image by value so the MPMediaItemArtwork closure
        // never captures self. MediaPlayer calls the closure on its private serial queue;
        // capturing self (a @MainActor-isolated type) causes Swift 6 to assert actor
        // isolation via dispatch_assert_queue and throw EXC_BREAKPOINT (fix238).
        if let thumbURL = video.thumbnailURL {
            let snapshot: UIImage = cachedArtwork ?? UIImage()
            let artwork = MPMediaItemArtwork(
                boundsSize: CGSize(width: 600, height: 600),
                requestHandler: makeNonisolatedArtworkProvider(image: snapshot))
            nowPlayingInfoCache[MPMediaItemPropertyArtwork] = artwork

            // Kick off fetch only when the video changes to avoid redundant network hits.
            if cachedArtworkVideoID != video.id {
                cachedArtworkVideoID = video.id
                cachedArtwork = nil
                Task { [weak self, url = thumbURL, videoID = video.id] in
                    guard let (data, _) = try? await URLSession.shared.data(from: url),
                        let image = UIImage(data: data)
                    else { return }
                    await MainActor.run { [weak self] in
                        guard let self, self.cachedArtworkVideoID == videoID else { return }
                        self.cachedArtwork = image
                        // Update the artwork key in the cache with the real image. Use the
                        // nonisolated factory so MediaPlayer can call the closure from its
                        // internal background queue without hitting the Swift 6 actor-isolation
                        // assertion (same fix as the initial artwork registration above).
                        self.nowPlayingInfoCache[MPMediaItemPropertyArtwork] =
                            MPMediaItemArtwork(
                                boundsSize: image.size,
                                requestHandler: makeNonisolatedArtworkProvider(image: image))
                        self.setNowPlayingInfo(self.nowPlayingInfoCache)
                    }
                }
            }
        }

        // Keep command targets alive and reflect the latest seek settings.
        let intervals = NowPlayingSkipIntervals(settings: settings)
        NowPlayingCommandCenter.ensureInstalled()
        NowPlayingCommandCenter.setPreferredIntervals(intervals)

        // Update next/previous button enabled state.
        let center = MPRemoteCommandCenter.shared()
        center.nextTrackCommand.isEnabled = hasNext
        center.previousTrackCommand.isEnabled = hasPrevious

        setNowPlayingInfo(nowPlayingInfoCache)
    }

    func updateNowPlayingPlayback() {
        let intervals = NowPlayingSkipIntervals(settings: settings)
        NowPlayingCommandCenter.ensureInstalled()
        NowPlayingCommandCenter.setPreferredIntervals(intervals)
        nowPlayingInfoCache[MPNowPlayingInfoPropertyElapsedPlaybackTime] = NSNumber(
            value: max(0, currentTime))
        nowPlayingInfoCache[MPNowPlayingInfoPropertyPlaybackRate] = NSNumber(
            value: isPlaying ? Double(player.rate) : 0.0)
        nowPlayingInfoCache[MPNowPlayingInfoPropertyDefaultPlaybackRate] = NSNumber(value: 1.0)
        setNowPlayingInfo(nowPlayingInfoCache)
    }

    func clearNowPlayingInfo() {
        let wasActive = NowPlayingCommandCenter.isActive(owner: .standard)
        cachedArtwork = nil
        cachedArtworkVideoID = nil
        nowPlayingInfoCache = [:]
        NowPlayingCommandCenter.unregister(owner: .standard)
        // Only clear the system Now Playing info when this player owned it; a
        // standard-player teardown must not wipe an active TOS session.
        if wasActive {
            setNowPlayingInfo(nil)
        }
    }

    /// Writes to `MPNowPlayingInfoCenter` directly on `@MainActor` (= main thread).
    /// Do NOT use DispatchQueue.main.async here — dispatching async from @MainActor
    /// creates a new GCD block that may lack the proper queue-specific context that
    /// MediaPlayer's internal accessQueue asserts, causing EXC_BREAKPOINT.
    /// Since every caller is already @MainActor-isolated this call is always
    /// synchronous on the main thread.
    private func setNowPlayingInfo(_ info: [String: Any]?) {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
#endif
