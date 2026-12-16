#if os(iOS)
import UIKit
import MediaPlayer
import ObjectiveC
import SmartTubeIOSCore

private let tosNowPlayingLog = CrashlyticsLogger(category: "TOSPlayer")

// File-scope factory — deliberately nonisolated so MPMediaItemArtwork can invoke the
// returned closure from MediaPlayer's internal serial queue without triggering the
// Swift 6 actor-isolation assertion. Mirrors PlaybackViewModel+NowPlaying.swift's
// identical helper — see that file's doc comment for the full story.
private func makeNonisolatedArtworkProvider(image: UIImage) -> (CGSize) -> UIImage {
    { _ in image }
}

// TOSPlayerViewModel is an NSObject; store the live flag as an associated object so
// lock-screen metadata can report MPNowPlayingInfoPropertyIsLiveStream without adding
// stored state to the TOSPlayerViewModel.swift file (which is outside this task's
// allowed files). The caller wires it when constructing a TOS session
// (`vm.isLive = video.isLive`).
nonisolated(unsafe) private var tosIsLiveAssociationKey: UInt8 = 0

extension TOSPlayerViewModel {
    var isLive: Bool {
        get { (objc_getAssociatedObject(self, &tosIsLiveAssociationKey) as? NSNumber)?.boolValue ?? false }
        set {
            objc_setAssociatedObject(
                self, &tosIsLiveAssociationKey, NSNumber(value: newValue), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
    }
}

// MARK: - Now Playing (lock screen + Dynamic Island + headphone controls)
//
// #283: TOSPlayerViewModel previously had zero MPNowPlayingInfoCenter/
// MPRemoteCommandCenter integration — confirmed live on device that the lock
// screen widget showed stale info from a previous AVPlayer session, with
// non-functional controls. This gives TOS player correct metadata and working
// play/pause/skip/seek/next/previous while the app is foregrounded or
// minimized to TOSMiniPlayerView. It does NOT add background audio or system
// PiP — both were investigated and found not feasible without a hybrid
// AVPlayer-handoff approach the user explicitly rejected (see task-283).

extension TOSPlayerViewModel {

    func setupRemoteCommandCenter() {
        tosNowPlayingLog.notice("[NowPlaying] setupRemoteCommandCenter() called")
        let intervals = NowPlayingSkipIntervals(settings: settings)
        // Register through the shared coordinator so configuring TOS never wipes
        // the standard AVPlayer's command handlers with removeTarget(nil).
        NowPlayingCommandCenter.configure(
            owner: .tos,
            handlers: .init(
                play: { [weak self] in
                    self?.play()
                },
                pause: { [weak self] in
                    self?.pause()
                },
                togglePlayPause: { [weak self] in
                    guard let self else { return }
                    if self.playerState == .playing { self.pause() } else { self.play() }
                },
                skipForward: { [weak self] interval in
                    guard let self else { return }
                    let seconds =
                        interval > 0 ? interval : NowPlayingSkipIntervals(settings: self.settings).forward
                    self.seekRelative(seconds)
                },
                skipBackward: { [weak self] interval in
                    guard let self else { return }
                    let seconds =
                        interval > 0 ? interval : NowPlayingSkipIntervals(settings: self.settings).backward
                    self.seekRelative(-seconds)
                },
                seek: { [weak self] position in
                    self?.seekTo(position)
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
        tosNowPlayingLog.notice(
            "[NowPlaying] updateNowPlayingInfo — title='\(videoTitle)' channel='\(channelTitle)' duration=\(String(format: "%.1f", duration))s"
        )
        let metadata = NowPlayingMetadata(
            title: videoTitle,
            artist: channelTitle,
            duration: duration,
            elapsed: currentTime,
            playbackRate: playerState == .playing ? settings.playbackSpeed : 0.0,
            defaultPlaybackRate: 1.0,
            isLive: isLive,
            assetURL: NowPlayingMetadata.watchURL(forVideoID: videoId),
            externalContentIdentifier: videoId)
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

        // Artwork — capture the current image by value so the MPMediaItemArtwork
        // closure never captures self (see makeNonisolatedArtworkProvider's doc
        // comment / PlaybackViewModel+NowPlaying.swift's fix238 for why).
        if let thumbnailURL {
            let snapshot: UIImage = cachedArtwork ?? UIImage()
            let artwork = MPMediaItemArtwork(
                boundsSize: CGSize(width: 600, height: 600),
                requestHandler: makeNonisolatedArtworkProvider(image: snapshot))
            nowPlayingInfoCache[MPMediaItemPropertyArtwork] = artwork

            if cachedArtworkVideoID != videoId {
                cachedArtworkVideoID = videoId
                cachedArtwork = nil
                Task { [weak self, url = thumbnailURL, videoID = videoId] in
                    guard let (data, _) = try? await URLSession.shared.data(from: url),
                        let image = UIImage(data: data)
                    else { return }
                    await MainActor.run { [weak self] in
                        guard let self, self.cachedArtworkVideoID == videoID else { return }
                        self.cachedArtwork = image
                        self.nowPlayingInfoCache[MPMediaItemPropertyArtwork] =
                            MPMediaItemArtwork(
                                boundsSize: image.size,
                                requestHandler: makeNonisolatedArtworkProvider(image: image))
                        self.setNowPlayingInfo(self.nowPlayingInfoCache)
                    }
                }
            }
        }

        let intervals = NowPlayingSkipIntervals(settings: settings)
        NowPlayingCommandCenter.ensureInstalled()
        NowPlayingCommandCenter.setPreferredIntervals(intervals)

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
            value: playerState == .playing ? settings.playbackSpeed : 0.0)
        nowPlayingInfoCache[MPNowPlayingInfoPropertyDefaultPlaybackRate] = NSNumber(value: 1.0)
        setNowPlayingInfo(nowPlayingInfoCache)
    }

    func clearNowPlayingInfo() {
        let wasActive = NowPlayingCommandCenter.isActive(owner: .tos)
        cachedArtwork = nil
        cachedArtworkVideoID = nil
        nowPlayingInfoCache = [:]
        NowPlayingCommandCenter.unregister(owner: .tos)
        if wasActive {
            setNowPlayingInfo(nil)
        }
    }

    /// Writes to `MPNowPlayingInfoCenter` directly on `@MainActor` (main thread).
    /// Do NOT dispatch async here — see PlaybackViewModel+NowPlaying.swift's
    /// identical doc comment for why that causes an EXC_BREAKPOINT.
    private func setNowPlayingInfo(_ info: [String: Any]?) {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
#endif
