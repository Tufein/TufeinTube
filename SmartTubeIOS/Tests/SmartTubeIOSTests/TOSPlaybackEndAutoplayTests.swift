#if !os(tvOS)
import Foundation
import Testing
@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - TOSPlaybackEndAutoplayTests
//
// Regression tests for #109: TOSPlayerViewModel had zero end-of-video handling
// at all — never ported from PlaybackViewModel+Navigation.handlePlaybackEnd()
// when TOS became the iOS default. Every video just stopped at YouTube's own
// native "replay" end screen regardless of the Autoplay/queue settings.
//
// Mirrors PlaybackEndAutoplayTests.swift's pattern (task #243) for the TOS
// pipeline's handlePlaybackEnd(), which delegates the actual queue-vs-
// suggestions navigation to the already-tested playNext() — these tests only
// need to verify handlePlaybackEnd()'s own gating decision.

@Suite("TOS playback end — autoplay/queue gating (#109)", .serialized)
@MainActor
struct TOSPlaybackEndAutoplayTests {

    @MainActor
    private func waitUntil(timeout: TimeInterval = 5, _ condition: @MainActor () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            await Task.yield()
        }
    }

    private func waitForAdvance(_ advancedTo: @escaping @MainActor () -> Video?) async -> Video? {
        for _ in 0..<200 {
            if let video = advancedTo() { return video }
            await Task.yield()
        }
        return nil
    }

    @Test("Queue context advances unconditionally, even with Autoplay disabled")
    func queueContextAdvancesRegardlessOfAutoplaySetting() async throws {
        let store = CurrentQueueStore(suiteName: "test-tos-queue-\(UUID().uuidString)")
        let queuedVideo = Video(id: "tos-queued-1", title: "Queued", channelTitle: "Ch")
        let nextVideo = Video(id: "tos-queued-2", title: "Next Queued", channelTitle: "Ch")
        await store.replaceAll(with: [queuedVideo, nextVideo])

        let vm = TOSPlayerViewModel(
            videoId: queuedVideo.id,
            playlistId: CurrentQueueStore.playlistID,
            playlistIndex: 0,
            api: InnerTubeAPI(),
            queueStore: store
        )
        var settings = AppSettings()
        settings.autoplayEnabled = false
        settings.loopEnabled = false
        vm.updateSettings(settings)

        var advancedTo: Video?
        vm.onPlayNext = { advancedTo = $0 }

        vm.handlePlaybackEnd()

        await waitUntil { advancedTo != nil }

        #expect(advancedTo != nil, "Queue continuation must happen even when Autoplay is disabled")
        #expect(advancedTo?.id == nextVideo.id)
    }

    @Test("Non-queue + Autoplay enabled → advances to first related video")
    func autoplayEnabledAdvancesToSuggestion() throws {
        let vm = TOSPlayerViewModel(videoId: "tos-standalone-1", api: InnerTubeAPI())
        var settings = AppSettings()
        settings.autoplayEnabled = true
        settings.loopEnabled = false
        vm.updateSettings(settings)

        let suggestion = Video(id: "tos-suggestion-1", title: "Suggested", channelTitle: "Ch")
        vm.relatedVideos = [suggestion]

        var advancedTo: Video?
        vm.onPlayNext = { advancedTo = $0 }

        vm.handlePlaybackEnd()

        #expect(advancedTo?.id == suggestion.id, "Expected autoplay to advance to the first related video")
    }

    @Test("Non-queue + Autoplay disabled → does not advance")
    func autoplayDisabledDoesNotAdvance() throws {
        let vm = TOSPlayerViewModel(videoId: "tos-standalone-2", api: InnerTubeAPI())
        var settings = AppSettings()
        settings.autoplayEnabled = false
        settings.loopEnabled = false
        vm.updateSettings(settings)

        let suggestion = Video(id: "tos-suggestion-2", title: "Suggested", channelTitle: "Ch")
        vm.relatedVideos = [suggestion]

        var advanced = false
        vm.onPlayNext = { _ in advanced = true }

        vm.handlePlaybackEnd()

        #expect(!advanced, "Must not advance when Autoplay is disabled and there's no queue")
    }

    @Test("Queue repeat-all wraps back to the first item at the end")
    func queueRepeatAllWraps() async {
        await CurrentQueueStore.shared.clear()
        defer { Task { await CurrentQueueStore.shared.clear() } }
        let first = Video(id: "tos-repeat-1", title: "First", channelTitle: "Ch")
        let second = Video(id: "tos-repeat-2", title: "Second", channelTitle: "Ch")
        await CurrentQueueStore.shared.replaceAll(with: [first, second])

        let vm = TOSPlayerViewModel(
            videoId: second.id,
            playlistId: CurrentQueueStore.playlistID,
            playlistIndex: 1,
            api: InnerTubeAPI()
        )
        var settings = AppSettings()
        settings.autoplayEnabled = false
        settings.loopEnabled = false
        settings.queueRepeatMode = .all
        settings.queueShuffleEnabled = false
        vm.updateSettings(settings)

        var advancedTo: Video?
        vm.onPlayNext = { advancedTo = $0 }
        vm.handlePlaybackEnd()
        let picked = await waitForAdvance { advancedTo }
        let remaining = await CurrentQueueStore.shared.videos
        #expect(picked?.id == first.id)
        #expect(remaining.count == 2)
    }

    @Test("Queue exhaustion clears the queue and falls back to suggestions when autoplay is enabled")
    func queueExhaustionClearsAndFallsBack() async {
        await CurrentQueueStore.shared.clear()
        defer { Task { await CurrentQueueStore.shared.clear() } }
        let first = Video(id: "tos-exhaust-1", title: "First", channelTitle: "Ch")
        let second = Video(id: "tos-exhaust-2", title: "Second", channelTitle: "Ch")
        await CurrentQueueStore.shared.replaceAll(with: [first, second])

        let vm = TOSPlayerViewModel(
            videoId: second.id,
            playlistId: CurrentQueueStore.playlistID,
            playlistIndex: 1,
            api: InnerTubeAPI()
        )
        var settings = AppSettings()
        settings.autoplayEnabled = true
        settings.loopEnabled = false
        settings.queueRepeatMode = .off
        settings.queueShuffleEnabled = false
        vm.updateSettings(settings)
        let suggestion = Video(id: "tos-suggestion-end", title: "Suggestion", channelTitle: "Ch")
        vm.relatedVideos = [suggestion]

        var advancedTo: Video?
        vm.onPlayNext = { advancedTo = $0 }
        vm.handlePlaybackEnd()
        let picked = await waitForAdvance { advancedTo }
        for _ in 0..<100 {
            if (await CurrentQueueStore.shared.videos).isEmpty { break }
            await Task.yield()
        }
        let remaining = await CurrentQueueStore.shared.videos
        #expect(picked?.id == suggestion.id)
        #expect(remaining.isEmpty, "Exhausted queue should be cleared before falling back")
    }

    @Test("Queue exhaustion with autoplay disabled clears the queue and does not advance")
    func queueExhaustionWithAutoplayDisabledEnds() async {
        await CurrentQueueStore.shared.clear()
        defer { Task { await CurrentQueueStore.shared.clear() } }
        let first = Video(id: "tos-exhaust-off-1", title: "First", channelTitle: "Ch")
        let second = Video(id: "tos-exhaust-off-2", title: "Second", channelTitle: "Ch")
        await CurrentQueueStore.shared.replaceAll(with: [first, second])

        let vm = TOSPlayerViewModel(
            videoId: second.id,
            playlistId: CurrentQueueStore.playlistID,
            playlistIndex: 1,
            api: InnerTubeAPI()
        )
        var settings = AppSettings()
        settings.autoplayEnabled = false
        settings.loopEnabled = false
        settings.queueRepeatMode = .off
        settings.queueShuffleEnabled = false
        vm.updateSettings(settings)
        vm.relatedVideos = [Video(id: "tos-unused", title: "Unused", channelTitle: "Ch")]

        var advanced = false
        vm.onPlayNext = { _ in advanced = true }
        vm.handlePlaybackEnd()
        for _ in 0..<100 {
            if (await CurrentQueueStore.shared.videos).isEmpty { break }
            await Task.yield()
        }
        let remaining = await CurrentQueueStore.shared.videos
        #expect(!advanced)
        #expect(remaining.isEmpty, "Exhausted queue should be cleared even when autoplay is off")
    }

    @Test("Manual playNext with queue repeat off advances sequentially")
    func manualPlayNextAdvancesQueue() async {
        await CurrentQueueStore.shared.clear()
        defer { Task { await CurrentQueueStore.shared.clear() } }
        let first = Video(id: "tos-manual-1", title: "First", channelTitle: "Ch")
        let second = Video(id: "tos-manual-2", title: "Second", channelTitle: "Ch")
        await CurrentQueueStore.shared.replaceAll(with: [first, second])

        let vm = TOSPlayerViewModel(
            videoId: first.id,
            playlistId: CurrentQueueStore.playlistID,
            playlistIndex: 0,
            api: InnerTubeAPI()
        )
        var settings = AppSettings()
        settings.autoplayEnabled = false
        settings.loopEnabled = false
        settings.queueRepeatMode = .off
        settings.queueShuffleEnabled = false
        vm.updateSettings(settings)
        var advancedTo: Video?
        vm.onPlayNext = { advancedTo = $0 }
        vm.playNext()
        let picked = await waitForAdvance { advancedTo }
        #expect(picked?.id == second.id)
    }
}
#endif
