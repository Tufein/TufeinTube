#if canImport(UIKit)
import Foundation
import MediaPlayer
import SmartTubeIOSCore

// MARK: - NowPlayingCommandCenter
//
// Both the AVPlayer player (PlaybackViewModel) and the TOS WebView player
// (TOSPlayerViewModel) share the process-wide MPRemoteCommandCenter. Calling
// removeTarget(nil) from each player's setup wiped the other player's handlers
// depending on load order. This coordinator owns the command targets, keeps one
// handler set per owner, and dispatches each command to the currently active
// owner. Re-installing only replaces the coordinator's own target tokens, so it
// never removes another player's registrations.

@MainActor
enum NowPlayingCommandCenter {
    enum Owner: Hashable {
        case standard
        case tos
    }

    struct Handlers {
        var play: @MainActor () -> Void
        var pause: @MainActor () -> Void
        var togglePlayPause: @MainActor () -> Void
        var skipForward: @MainActor (TimeInterval) -> Void
        var skipBackward: @MainActor (TimeInterval) -> Void
        var seek: @MainActor (TimeInterval) -> Void
        var next: @MainActor () -> Void
        var previous: @MainActor () -> Void
    }

    private enum Command: Hashable, CaseIterable {
        case play, pause, togglePlayPause, skipForward, skipBackward, seek, next, previous
    }

    private static var handlersByOwner: [Owner: Handlers] = [:]
    private static var activeOwner: Owner?
    private static var commandTargets: [Command: Any] = [:]

    /// Registers `handlers` for `owner` and makes it the active command target.
    static func configure(owner: Owner, handlers: Handlers) {
        handlersByOwner[owner] = handlers
        activeOwner = owner
        installTargets()
    }

    /// Removes `owner`'s handlers. Other owners and the active owner are untouched.
    static func unregister(owner: Owner) {
        handlersByOwner[owner] = nil
        if activeOwner == owner {
            activeOwner = nil
        }
    }

    static func isActive(owner: Owner) -> Bool {
        activeOwner == owner
    }

    /// Updates the lock-screen skip intervals to match the user's settings.
    static func setPreferredIntervals(_ intervals: NowPlayingSkipIntervals) {
        let center = MPRemoteCommandCenter.shared()
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: intervals.forward)]
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: intervals.backward)]
    }

    /// Re-installs the coordinator's shared targets if another caller removed all
    /// targets with removeTarget(nil). Safe to call repeatedly: the previous
    /// coordinator tokens are removed first so handlers never multiply.
    static func ensureInstalled() {
        installTargets()
    }

    private static func activeHandlers() -> Handlers? {
        guard let activeOwner else { return nil }
        return handlersByOwner[activeOwner]
    }

    private static func installTargets() {
        let center = MPRemoteCommandCenter.shared()
        for command in Command.allCases {
            guard let target = commandTargets[command],
                let remoteCommand = remoteCommand(for: command, in: center)
            else { continue }
            remoteCommand.removeTarget(target)
        }
        commandTargets.removeAll()

        commandTargets[.play] = center.playCommand.addTarget { _ in
            Task { @MainActor in NowPlayingCommandCenter.activeHandlers()?.play() }
            return .success
        }
        commandTargets[.pause] = center.pauseCommand.addTarget { _ in
            Task { @MainActor in NowPlayingCommandCenter.activeHandlers()?.pause() }
            return .success
        }
        commandTargets[.togglePlayPause] = center.togglePlayPauseCommand.addTarget { _ in
            Task { @MainActor in NowPlayingCommandCenter.activeHandlers()?.togglePlayPause() }
            return .success
        }
        commandTargets[.skipForward] = center.skipForwardCommand.addTarget { event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? 0
            Task { @MainActor in NowPlayingCommandCenter.activeHandlers()?.skipForward(interval) }
            return .success
        }
        commandTargets[.skipBackward] = center.skipBackwardCommand.addTarget { event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? 0
            Task { @MainActor in NowPlayingCommandCenter.activeHandlers()?.skipBackward(interval) }
            return .success
        }
        commandTargets[.seek] = center.changePlaybackPositionCommand.addTarget { event in
            let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime ?? 0
            Task { @MainActor in NowPlayingCommandCenter.activeHandlers()?.seek(position) }
            return .success
        }
        commandTargets[.next] = center.nextTrackCommand.addTarget { _ in
            Task { @MainActor in NowPlayingCommandCenter.activeHandlers()?.next() }
            return .success
        }
        commandTargets[.previous] = center.previousTrackCommand.addTarget { _ in
            Task { @MainActor in NowPlayingCommandCenter.activeHandlers()?.previous() }
            return .success
        }
    }

    private static func remoteCommand(
        for command: Command, in center: MPRemoteCommandCenter
    ) -> MPRemoteCommand? {
        switch command {
        case .play: return center.playCommand
        case .pause: return center.pauseCommand
        case .togglePlayPause: return center.togglePlayPauseCommand
        case .skipForward: return center.skipForwardCommand
        case .skipBackward: return center.skipBackwardCommand
        case .seek: return center.changePlaybackPositionCommand
        case .next: return center.nextTrackCommand
        case .previous: return center.previousTrackCommand
        }
    }
}
#endif
