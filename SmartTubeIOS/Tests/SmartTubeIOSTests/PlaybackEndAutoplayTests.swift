import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - PlaybackEndAutoplayTests
//
// Regression tests for task #243: when the user's queue (CurrentQueueStore) is
// exhausted at the end of playback, handlePlaybackEnd() must fall through to
// YouTube's recommended videos (relatedVideos) the same way it already does
// when there's no queue at all — instead of unconditionally setting
// videoEnded = true. This matters most for background playback, where the
// user has no UI affordance to manually start the next video.

@Suite("Playback end — queue exhaustion autoplay (#243)")
@MainActor
struct PlaybackEndAutoplayTests {

    @MainActor
    private func waitUntil(timeout: TimeInterval = 5, _ condition: @MainActor () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            await Task.yield()
        }
    }

    @Test("Queue exhausted + autoplay enabled → falls through to first related video")
    func queueExhaustionFallsThroughToRecommendations() async throws {
        let store = CurrentQueueStore(suiteName: "test-queue-\(UUID().uuidString)")
        let queuedVideo = Video(id: "queued-1", title: "Queued Video", channelTitle: "Ch")
        await store.replaceAll(with: [queuedVideo])

        let vm = PlaybackViewModel(queueStore: store)
        vm.settings.loopEnabled = false
        vm.settings.queueShuffleEnabled = false
        vm.settings.shuffleEnabled = false
        vm.settings.autoplayEnabled = true

        // currentVideo is the single queue item at index 0, tagged with playlistId/playlistIndex
        vm.currentVideo = await store.videoAt(index: 0)

        let recommended = Video(id: "recommended-1", title: "Recommended Video", channelTitle: "Ch")
        vm.relatedVideos = [recommended]

        vm.handlePlaybackEnd()

        await waitUntil { vm.currentVideo?.id == recommended.id }

        #expect(
            vm.currentVideo?.id == recommended.id,
            "Expected autoplay to fall through to the first related video after the queue was exhausted")
        #expect(vm.videoEnded == false, "videoEnded must not be set when a recommendation was loaded")
    }

    @Test("Queue exhausted + autoplay disabled + no related videos → videoEnded becomes true")
    func queueExhaustionWithNoFallbackEndsVideo() async throws {
        let store = CurrentQueueStore(suiteName: "test-queue-\(UUID().uuidString)")
        let queuedVideo = Video(id: "queued-2", title: "Queued Video", channelTitle: "Ch")
        await store.replaceAll(with: [queuedVideo])

        let vm = PlaybackViewModel(queueStore: store)
        vm.settings.loopEnabled = false
        vm.settings.queueShuffleEnabled = false
        vm.settings.shuffleEnabled = false
        vm.settings.autoplayEnabled = false

        vm.currentVideo = await store.videoAt(index: 0)
        vm.relatedVideos = []

        vm.handlePlaybackEnd()

        await waitUntil { vm.videoEnded }

        #expect(
            vm.videoEnded, "videoEnded should become true when the queue is exhausted and there is nothing to autoplay")
    }
}
