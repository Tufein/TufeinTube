#if !os(tvOS)
import Foundation
import Testing

@testable import SmartTubeIOSCore
@testable import SmartTubeIOS

// MARK: - RadioQueueBuilder (pure)

@Suite("Radio Queue Builder (S1)")
struct RadioQueueBuilderTests {

    private func makeVideo(
        _ id: String,
        duration: TimeInterval? = 180,
        isShort: Bool = false,
        isLive: Bool = false,
        isUpcoming: Bool = false,
        playlistId: String? = nil,
        playlistIndex: Int? = nil
    ) -> Video {
        Video(
            id: id, title: "Video \(id)", channelTitle: "Channel",
            duration: duration, isLive: isLive, isUpcoming: isUpcoming,
            isShort: isShort, playlistId: playlistId, playlistIndex: playlistIndex)
    }

    private func seed(isShort: Bool = false, isLive: Bool = false) -> Video {
        makeVideo("seed", isShort: isShort, isLive: isLive)
    }

    @Test("excludes the seed itself and dedupes preserving order")
    func excludesSeedAndDedupes() {
        let related = [
            makeVideo("b"), makeVideo("seed"), makeVideo("a"),
            makeVideo("b"), makeVideo("c"), makeVideo("a"),
        ]
        let radio = RadioQueueBuilder.radioQueue(seed: seed(), related: related)
        #expect(radio.map(\.id) == ["b", "a", "c"])
    }

    @Test("empty and whitespace-only IDs are excluded")
    func emptyIDsExcluded() {
        let related = [makeVideo(""), makeVideo("  "), makeVideo("b")]
        let radio = RadioQueueBuilder.radioQueue(seed: seed(), related: related)
        #expect(radio.map(\.id) == ["b"])
    }

    @Test("caps at the default limit of 25 and at a custom limit")
    func capsAtLimit() {
        let related = (0..<30).map { makeVideo("v\($0)") }
        #expect(RadioQueueBuilder.radioQueue(seed: seed(), related: related).count == 25)
        #expect(
            RadioQueueBuilder.radioQueue(seed: seed(), related: related, limit: 2).map(\.id) == ["v0", "v1"])
        #expect(RadioQueueBuilder.radioQueue(seed: seed(), related: related, limit: 0).isEmpty)
    }

    @Test("empty related list yields an empty radio and no next-up")
    func emptyRelated() {
        #expect(RadioQueueBuilder.radioQueue(seed: seed(), related: []).isEmpty)
        #expect(RadioQueueBuilder.nextUp(seed: seed(), related: []) == nil)
    }

    @Test("Shorts are excluded for a regular seed but kept for a Shorts seed")
    func shortsRule() {
        let related = [makeVideo("short1", isShort: true), makeVideo("long1")]
        #expect(RadioQueueBuilder.radioQueue(seed: seed(), related: related).map(\.id) == ["long1"])
        #expect(
            RadioQueueBuilder.radioQueue(seed: seed(isShort: true), related: related).map(\.id)
                == ["short1", "long1"])
    }

    @Test("live and upcoming are excluded for a regular seed")
    func liveUpcomingExcludedForRegularSeed() {
        let related = [
            makeVideo("live1", isLive: true),
            makeVideo("upcoming1", isUpcoming: true),
            makeVideo("vod1"),
        ]
        #expect(RadioQueueBuilder.radioQueue(seed: seed(), related: related).map(\.id) == ["vod1"])
    }

    @Test("a live seed keeps live items but still excludes upcoming ones")
    func liveSeedKeepsLive() {
        let related = [
            makeVideo("live1", duration: nil, isLive: true),
            makeVideo("upcoming1", isUpcoming: true),
            makeVideo("vod1"),
        ]
        #expect(
            RadioQueueBuilder.radioQueue(seed: seed(isLive: true), related: related).map(\.id)
                == ["live1", "vod1"])
    }

    @Test("duration-known videos are preferred, duration-unknown fill remaining slots")
    func durationPreferredNotRequired() {
        let related = [
            makeVideo("nodur1", duration: nil),
            makeVideo("dur1"),
            makeVideo("nodur2", duration: 0),
            makeVideo("dur2"),
        ]
        #expect(
            RadioQueueBuilder.radioQueue(seed: seed(), related: related, limit: 3).map(\.id)
                == ["dur1", "dur2", "nodur1"])
        // No hard requirement: with only duration-unknown candidates they all queue.
        let unknownOnly = [makeVideo("n1", duration: nil), makeVideo("n2", duration: nil)]
        #expect(RadioQueueBuilder.radioQueue(seed: seed(), related: unknownOnly).map(\.id) == ["n1", "n2"])
    }

    @Test("nextUp returns the first preferred radio item")
    func nextUpSelection() {
        let related = [makeVideo("nodur", duration: nil), makeVideo("dur")]
        #expect(RadioQueueBuilder.nextUp(seed: seed(), related: related)?.id == "dur")
    }

    @Test("radio copies have stale playlist tags cleared")
    func stripsPlaylistTags() {
        let related = [makeVideo("b", playlistId: "PL123", playlistIndex: 7)]
        let radio = RadioQueueBuilder.radioQueue(seed: seed(), related: related)
        #expect(radio.first?.playlistId == nil)
        #expect(radio.first?.playlistIndex == nil)
    }

    @Test("queue is the stripped seed followed by the radio items")
    func queueStartsWithSeed() {
        var taggedSeed = seed()
        taggedSeed.playlistId = "PL999"
        taggedSeed.playlistIndex = 3
        let queue = RadioQueueBuilder.queue(
            seed: taggedSeed, related: [taggedSeed, makeVideo("b"), makeVideo("b")])
        #expect(queue.map(\.id) == ["seed", "b"])
        #expect(queue.first?.playlistId == nil)
        #expect(queue.first?.playlistIndex == nil)
    }
}

// MARK: - Start Radio / Play Next wiring

@Suite("Smart queue radio wiring (S1)", .serialized)
@MainActor
struct RadioStartWiringTests {

    private func makeVideo(_ id: String) -> Video {
        Video(id: id, title: "Video \(id)", channelTitle: "Channel", duration: 180)
    }

    @Test("startRadio replaces the queue with seed + radio and advances to the first radio item")
    func startRadioReplacesQueueAndAdvances() async {
        let store = CurrentQueueStore(suiteName: "test-radio-\(UUID().uuidString)")
        let seedVideo = makeVideo("seed")
        await store.replaceAll(with: [makeVideo("stale")])

        let vm = TOSPlayerViewModel(
            videoId: seedVideo.id, title: seedVideo.title, channelTitle: seedVideo.channelTitle,
            api: InnerTubeAPI(), queueStore: store)
        var advancedTo: Video?
        vm.onPlayNext = { advancedTo = $0 }

        let related = [makeVideo("r1"), seedVideo, makeVideo("r1"), makeVideo("r2")]
        let count = await vm.startRadio(seed: seedVideo, related: related)

        #expect(count == 2)
        #expect(await store.videos.map(\.id) == ["seed", "r1", "r2"])
        #expect(advancedTo?.id == "r1")
        #expect(advancedTo?.playlistId == CurrentQueueStore.playlistID)
        #expect(advancedTo?.playlistIndex == 1)
    }

    @Test("startRadio in a queue context refreshes the panel videos")
    func startRadioRefreshesQueuePanel() async {
        let store = CurrentQueueStore(suiteName: "test-radio-panel-\(UUID().uuidString)")
        let seedVideo = makeVideo("seed")
        await store.replaceAll(with: [seedVideo, makeVideo("old")])

        let vm = TOSPlayerViewModel(
            videoId: seedVideo.id, title: seedVideo.title, channelTitle: seedVideo.channelTitle,
            playlistId: CurrentQueueStore.playlistID, playlistIndex: 0,
            api: InnerTubeAPI(), queueStore: store)
        vm.onPlayNext = { _ in }

        _ = await vm.startRadio(seed: seedVideo, related: [makeVideo("r1")])

        #expect(vm.playlistVideos.map(\.id) == ["seed", "r1"])
        #expect(vm.playlistVideos.allSatisfy { $0.playlistId == CurrentQueueStore.playlistID })
        #expect(vm.playlistVideos.map(\.playlistIndex) == [0, 1])
    }

    @Test("startRadio with no eligible related videos leaves the queue untouched and does not advance")
    func startRadioEmptyIsNoOp() async {
        let store = CurrentQueueStore(suiteName: "test-radio-empty-\(UUID().uuidString)")
        await store.replaceAll(with: [makeVideo("keep")])

        let vm = TOSPlayerViewModel(
            videoId: "seed", title: "Seed", channelTitle: "Channel",
            api: InnerTubeAPI(), queueStore: store)
        var advanced = false
        vm.onPlayNext = { _ in advanced = true }

        let count = await vm.startRadio(seed: makeVideo("seed"), related: [])

        #expect(count == 0)
        #expect(await store.videos.map(\.id) == ["keep"])
        #expect(!advanced)
    }

    @Test("insertNextInQueue inserts immediately after the current video")
    func insertNextAfterCurrent() async {
        let store = CurrentQueueStore(suiteName: "test-radio-next-\(UUID().uuidString)")
        await store.replaceAll(with: [makeVideo("seed"), makeVideo("a"), makeVideo("b")])

        let vm = TOSPlayerViewModel(
            videoId: "seed", title: "Seed", channelTitle: "Channel",
            api: InnerTubeAPI(), queueStore: store)
        await vm.insertNextInQueue(makeVideo("next"), afterVideoId: "seed")

        #expect(await store.videos.map(\.id) == ["seed", "next", "a", "b"])
    }

    @Test("insertNextInQueue appends at the end when the anchor is not queued, and at 0 for an empty queue")
    func insertNextFallbacks() async {
        let store = CurrentQueueStore(suiteName: "test-radio-next-fallback-\(UUID().uuidString)")
        let vm = TOSPlayerViewModel(
            videoId: "seed", title: "Seed", channelTitle: "Channel",
            api: InnerTubeAPI(), queueStore: store)

        await vm.insertNextInQueue(makeVideo("first"), afterVideoId: "missing")
        #expect(await store.videos.map(\.id) == ["first"])

        await vm.insertNextInQueue(makeVideo("last"), afterVideoId: "missing")
        #expect(await store.videos.map(\.id) == ["first", "last"])

        // Already-queued videos are a no-op (store dedupe).
        await vm.insertNextInQueue(makeVideo("first"), afterVideoId: "missing")
        #expect(await store.videos.map(\.id) == ["first", "last"])
    }
}
#endif  // !os(tvOS)
