#if os(macOS)
import Foundation
import Testing

@testable import SmartTubeIOS

// MARK: - MacPlaybackCommandsTests (W11)
//
// AppEntry's macOS Playback menu posts through MacPlaybackCommands; both
// macOS players observe the same names. These tests pin the names, the
// shared seek interval, and that each post helper delivers exactly its
// own notification to an injected NotificationCenter (and nowhere else).
// Every test uses a fresh center — no `.default`, no shared state.

/// Records every macOS playback notification on an injected center.
/// `@unchecked Sendable`: posts are delivered synchronously on the
/// posting (main) thread and tests read it after the call returns.
private final class MacPlaybackPostRecorder: @unchecked Sendable {
    private(set) var names: [String] = []

    var isEmpty: Bool { names.isEmpty }

    func record(_ note: Notification) {
        names.append(note.name.rawValue)
    }
}

// Deliberately not @MainActor: posting to a fresh NotificationCenter is
// synchronous on the caller's thread, and staying off the main actor
// keeps this suite out of the parallel main-actor contention that the
// BrowseViewModel waitUntil polls are sensitive to.
@Suite("MacPlaybackCommands (W11)")
struct MacPlaybackCommandsTests {

    private func makeRecorder(
        center: NotificationCenter
    ) -> (recorder: MacPlaybackPostRecorder, tokens: [NSObjectProtocol]) {
        let recorder = MacPlaybackPostRecorder()
        let names: [Notification.Name] = [
            .macPlaybackToggle,
            .macPlaybackSeekForward,
            .macPlaybackSeekBackward,
            .macPlaybackNext,
            .macPlaybackPrevious,
        ]
        let tokens = names.map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { note in
                recorder.record(note)
            }
        }
        return (recorder, tokens)
    }

    private func removeObservers(_ tokens: [NSObjectProtocol], from center: NotificationCenter) {
        for token in tokens {
            center.removeObserver(token)
        }
    }

    @Test("Notification names are the documented, distinct raw values")
    func notificationNames() {
        let names: [Notification.Name] = [
            .macPlaybackToggle,
            .macPlaybackSeekForward,
            .macPlaybackSeekBackward,
            .macPlaybackNext,
            .macPlaybackPrevious,
        ]
        #expect(
            names.map(\.rawValue) == [
                "com.smarttube.macPlayback.togglePlayPause",
                "com.smarttube.macPlayback.seekForward",
                "com.smarttube.macPlayback.seekBackward",
                "com.smarttube.macPlayback.playNext",
                "com.smarttube.macPlayback.playPrevious",
            ])
        #expect(Set(names.map(\.rawValue)).count == names.count)
    }

    @Test("Shared seek interval is 10 seconds")
    func seekIntervalIsTenSeconds() {
        #expect(MacPlaybackCommands.seekInterval == 10)
    }

    @Test("Each post helper delivers exactly its own notification")
    func postHelpersDeliverOwnNotification() {
        let center = NotificationCenter()
        let (recorder, tokens) = makeRecorder(center: center)
        defer { removeObservers(tokens, from: center) }

        MacPlaybackCommands.postToggle(center: center)
        MacPlaybackCommands.postSeekForward(center: center)
        MacPlaybackCommands.postSeekBackward(center: center)
        MacPlaybackCommands.postNext(center: center)
        MacPlaybackCommands.postPrevious(center: center)

        #expect(
            recorder.names == [
                Notification.Name.macPlaybackToggle.rawValue,
                Notification.Name.macPlaybackSeekForward.rawValue,
                Notification.Name.macPlaybackSeekBackward.rawValue,
                Notification.Name.macPlaybackNext.rawValue,
                Notification.Name.macPlaybackPrevious.rawValue,
            ])
    }

    @Test("Posts go only to the injected center")
    func postsGoOnlyToInjectedCenter() {
        let injectedCenter = NotificationCenter()
        let (injectedRecorder, injectedTokens) = makeRecorder(center: injectedCenter)
        defer { removeObservers(injectedTokens, from: injectedCenter) }
        let otherCenter = NotificationCenter()
        let (otherRecorder, otherTokens) = makeRecorder(center: otherCenter)
        defer { removeObservers(otherTokens, from: otherCenter) }

        MacPlaybackCommands.postToggle(center: injectedCenter)
        MacPlaybackCommands.postSeekForward(center: injectedCenter)

        #expect(injectedRecorder.names.count == 2)
        #expect(otherRecorder.isEmpty)
    }
}
#endif
