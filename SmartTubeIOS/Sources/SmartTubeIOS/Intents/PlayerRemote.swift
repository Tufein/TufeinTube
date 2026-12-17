#if os(iOS)
import Foundation
import SmartTubeIOSCore

// MARK: - PlayerRemote (App Intents)
//
// Lets the player-control App Intents (play/pause, skip, next/previous, queue,
// audio-only) act on whichever player is open without bringing the app forward.
// AppEntry attaches the two player stores at launch; each call returns false when
// nothing is playing (or the requested control isn't available).

@MainActor
public enum PlayerRemote {
    private static weak var playerState: PlayerStateStore?
    private static weak var tosState: TOSPlayerStateStore?

    public static func attach(playerState: PlayerStateStore, tosState: TOSPlayerStateStore) {
        self.playerState = playerState
        self.tosState = tosState
    }

    private static var tosVM: TOSPlayerViewModel? {
        guard let tosState, tosState.presentation != .hidden else { return nil }
        return tosState.vm
    }

    private static var playbackVM: PlaybackViewModel? {
        guard let playerState, playerState.presentation != .hidden else { return nil }
        return playerState.vm
    }

    /// The video currently loaded in whichever player is presenting, if any.
    public static var currentVideo: Video? {
        if tosVM != nil {
            return tosState?.currentVideo
        }
        return playbackVM?.currentVideo
    }

    @discardableResult
    public static func togglePlayPause() -> Bool {
        if let vm = tosVM {
            if vm.playerState == .playing { vm.pause() } else { vm.play() }
            return true
        }
        if let vm = playbackVM {
            vm.togglePlayPause()
            return true
        }
        return false
    }

    @discardableResult
    public static func skip(by seconds: TimeInterval) -> Bool {
        if let vm = tosVM {
            vm.seekRelative(seconds)
            return true
        }
        if let vm = playbackVM {
            vm.seekRelative(seconds: seconds)
            return true
        }
        return false
    }

    @discardableResult
    public static func playNext() -> Bool {
        if let vm = tosVM {
            vm.playNext()
            return true
        }
        if let vm = playbackVM {
            vm.playNext()
            return true
        }
        return false
    }

    @discardableResult
    public static func playPrevious() -> Bool {
        if let vm = tosVM {
            vm.playPrevious()
            return true
        }
        if let vm = playbackVM {
            vm.playPrevious()
            return true
        }
        return false
    }

    /// Toggles audio-only playback for the standard AVPlayer player. The TOS
    /// WebView embed has no audio-only stream mode, so this returns false there.
    @discardableResult
    public static func toggleAudioOnly() -> Bool {
        guard let vm = playbackVM else { return false }
        vm.toggleAudioOnlyLive()
        return true
    }

    /// Appends the currently playing video to the Current Queue. Works without
    /// opening the app; returns false when nothing is playing.
    @discardableResult
    public static func addCurrentToQueue() async -> Bool {
        guard let video = currentVideo else { return false }
        await CurrentQueueStore.shared.append(video)
        await SpotlightIndexer.shared.syncCurrentQueue()
        return true
    }

    /// Empties the Current Queue.
    public static func clearQueue() async {
        await CurrentQueueStore.shared.clear()
        await SpotlightIndexer.shared.syncCurrentQueue()
    }
}
#endif
