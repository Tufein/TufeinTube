import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - CurrentQueueStoreQueueManagementTests
//
// Covers the additive W11 queue-management API (moveItem / clearPlayed /
// shuffle) on isolated UserDefaults suites — no shared state, no sleeps.

@Suite("Current Queue Store — Queue Management")
struct CurrentQueueStoreQueueManagementTests {

    // MARK: - Helpers

    private func makeStore() -> CurrentQueueStore {
        CurrentQueueStore(suiteName: "test-\(UUID().uuidString)")
    }

    private func makeVideo(id: String) -> Video {
        Video(id: id, title: "Video \(id)", channelTitle: "Channel")
    }

    private func storeWith(_ ids: [String]) async -> CurrentQueueStore {
        let store = makeStore()
        await store.replaceAll(with: ids.map(makeVideo(id:)))
        return store
    }

    private func videoIDs(of store: CurrentQueueStore) async -> [String] {
        await store.videos.map(\.id)
    }

    // MARK: - moveItem(from:to:) — final-index semantics

    @Test("moveItem forward lands at the final index")
    func moveItemForward() async {
        let store = await storeWith(["aaa11111111", "bbb22222222", "ccc33333333", "ddd44444444"])
        await store.moveItem(from: 0, to: 2)
        #expect(await videoIDs(of: store) == ["bbb22222222", "ccc33333333", "aaa11111111", "ddd44444444"])
    }

    @Test("moveItem backward lands at the final index")
    func moveItemBackward() async {
        let store = await storeWith(["aaa11111111", "bbb22222222", "ccc33333333", "ddd44444444"])
        await store.moveItem(from: 3, to: 0)
        #expect(await videoIDs(of: store) == ["ddd44444444", "aaa11111111", "bbb22222222", "ccc33333333"])
    }

    @Test("moveItem to the last index appends at the end")
    func moveItemToLastIndex() async {
        let store = await storeWith(["aaa11111111", "bbb22222222", "ccc33333333"])
        await store.moveItem(from: 0, to: 2)
        #expect(await videoIDs(of: store) == ["bbb22222222", "ccc33333333", "aaa11111111"])
    }

    @Test("moveItem with the same source and destination is a no-op")
    func moveItemSameIndexNoOp() async {
        let store = await storeWith(["aaa11111111", "bbb22222222"])
        await store.moveItem(from: 1, to: 1)
        #expect(await videoIDs(of: store) == ["aaa11111111", "bbb22222222"])
    }

    @Test("moveItem with out-of-range indices is a no-op")
    func moveItemOutOfRangeNoOp() async {
        let store = await storeWith(["aaa11111111", "bbb22222222"])
        await store.moveItem(from: 99, to: 0)
        await store.moveItem(from: 0, to: 99)
        await store.moveItem(from: -1, to: 0)
        await store.moveItem(from: 0, to: -1)
        #expect(await videoIDs(of: store) == ["aaa11111111", "bbb22222222"])
    }

    @Test("moveItem persists and re-tags via videoAt")
    func moveItemPersists() async {
        let suiteName = "test-\(UUID().uuidString)"
        let storeA = CurrentQueueStore(suiteName: suiteName)
        await storeA.replaceAll(with: ["aaa11111111", "bbb22222222", "ccc33333333"].map(makeVideo(id:)))
        await storeA.moveItem(from: 2, to: 0)

        let storeB = CurrentQueueStore(suiteName: suiteName)
        #expect(await videoIDs(of: storeB) == ["ccc33333333", "aaa11111111", "bbb22222222"])
        let first = await storeB.videoAt(index: 0)
        #expect(first?.id == "ccc33333333")
        #expect(first?.playlistIndex == 0)
        #expect(first?.playlistId == CurrentQueueStore.playlistID)
    }

    // MARK: - remove(at:) in the management flow

    @Test("remove(at:) removes a middle item and persists")
    func removeMiddleItemPersists() async {
        let suiteName = "test-\(UUID().uuidString)"
        let storeA = CurrentQueueStore(suiteName: suiteName)
        await storeA.replaceAll(with: ["aaa11111111", "bbb22222222", "ccc33333333"].map(makeVideo(id:)))
        await storeA.remove(at: 1)

        let storeB = CurrentQueueStore(suiteName: suiteName)
        #expect(await videoIDs(of: storeB) == ["aaa11111111", "ccc33333333"])
    }

    // MARK: - clearPlayed(beforeIndex:)

    @Test("clearPlayed(beforeIndex:) removes the prefix and keeps the current item first")
    func clearPlayedBeforeIndexRemovesPrefix() async {
        let store = await storeWith(["aaa11111111", "bbb22222222", "ccc33333333", "ddd44444444"])
        let removed = await store.clearPlayed(beforeIndex: 2)
        #expect(removed == 2)
        #expect(await videoIDs(of: store) == ["ccc33333333", "ddd44444444"])
    }

    @Test("clearPlayed(beforeIndex: 0) is a no-op")
    func clearPlayedBeforeIndexZeroNoOp() async {
        let store = await storeWith(["aaa11111111", "bbb22222222"])
        let removed = await store.clearPlayed(beforeIndex: 0)
        #expect(removed == 0)
        #expect(await videoIDs(of: store) == ["aaa11111111", "bbb22222222"])
    }

    @Test("clearPlayed with a negative index is a no-op")
    func clearPlayedNegativeIndexNoOp() async {
        let store = await storeWith(["aaa11111111", "bbb22222222"])
        let removed = await store.clearPlayed(beforeIndex: -3)
        #expect(removed == 0)
        #expect(await videoIDs(of: store) == ["aaa11111111", "bbb22222222"])
    }

    @Test("clearPlayed with an index past the end clamps and empties the queue")
    func clearPlayedPastEndClamps() async {
        let store = await storeWith(["aaa11111111", "bbb22222222"])
        let removed = await store.clearPlayed(beforeIndex: 99)
        #expect(removed == 2)
        #expect(await videoIDs(of: store).isEmpty)
    }

    @Test("clearPlayed(beforeIndex:) persists")
    func clearPlayedPersists() async {
        let suiteName = "test-\(UUID().uuidString)"
        let storeA = CurrentQueueStore(suiteName: suiteName)
        await storeA.replaceAll(with: ["aaa11111111", "bbb22222222", "ccc33333333"].map(makeVideo(id:)))
        await storeA.clearPlayed(beforeIndex: 1)

        let storeB = CurrentQueueStore(suiteName: suiteName)
        #expect(await videoIDs(of: storeB) == ["bbb22222222", "ccc33333333"])
    }

    // MARK: - clearPlayed(keepingCurrentVideoId:)

    @Test("clearPlayed(keepingCurrentVideoId:) removes everything before the current video")
    func clearPlayedKeepingCurrentVideoId() async {
        let store = await storeWith(["aaa11111111", "bbb22222222", "ccc33333333", "ddd44444444"])
        let removed = await store.clearPlayed(keepingCurrentVideoId: "ccc33333333")
        #expect(removed == 2)
        #expect(await videoIDs(of: store) == ["ccc33333333", "ddd44444444"])
    }

    @Test("clearPlayed(keepingCurrentVideoId:) with the first video removes nothing")
    func clearPlayedKeepingFirstVideoNoOp() async {
        let store = await storeWith(["aaa11111111", "bbb22222222"])
        let removed = await store.clearPlayed(keepingCurrentVideoId: "aaa11111111")
        #expect(removed == 0)
        #expect(await videoIDs(of: store) == ["aaa11111111", "bbb22222222"])
    }

    @Test("clearPlayed(keepingCurrentVideoId:) with an unknown ID never wipes the queue")
    func clearPlayedUnknownIdNoOp() async {
        let store = await storeWith(["aaa11111111", "bbb22222222"])
        let removed = await store.clearPlayed(keepingCurrentVideoId: "zzz99999999")
        #expect(removed == 0)
        #expect(await videoIDs(of: store) == ["aaa11111111", "bbb22222222"])
    }

    @Test("clearPlayed(keepingCurrentVideoId:) with an empty ID is a no-op")
    func clearPlayedEmptyIdNoOp() async {
        let store = await storeWith(["aaa11111111", "bbb22222222"])
        let removed = await store.clearPlayed(keepingCurrentVideoId: "")
        #expect(removed == 0)
        #expect(await videoIDs(of: store) == ["aaa11111111", "bbb22222222"])
    }

    @Test("clearPlayed(keepingCurrentVideoId:) treats the first duplicate as current")
    func clearPlayedDuplicateIdsFirstOccurrence() async {
        let store = await storeWith(["aaa11111111", "bbb22222222", "aaa11111111", "ccc33333333"])
        let removed = await store.clearPlayed(keepingCurrentVideoId: "ccc33333333")
        #expect(removed == 3)
        #expect(await videoIDs(of: store) == ["ccc33333333"])

        let dupStore = await storeWith(["aaa11111111", "bbb22222222", "aaa11111111"])
        let dupRemoved = await dupStore.clearPlayed(keepingCurrentVideoId: "aaa11111111")
        #expect(dupRemoved == 0)
        #expect(await videoIDs(of: dupStore) == ["aaa11111111", "bbb22222222", "aaa11111111"])
    }

    // MARK: - shuffle(seed:) determinism

    @Test("shuffle(seed:) is deterministic for the same seed and input")
    func shuffleSeedDeterministic() async {
        let ids = ["aaa11111111", "bbb22222222", "ccc33333333", "ddd44444444", "eee55555555", "fff66666666"]
        let storeA = await storeWith(ids)
        let storeB = await storeWith(ids)
        await storeA.shuffle(seed: 42)
        await storeB.shuffle(seed: 42)
        let first = await videoIDs(of: storeA)
        let second = await videoIDs(of: storeB)
        #expect(first == second)
    }

    @Test("shuffle(seed:) yields a permutation of the queue")
    func shuffleSeedIsPermutation() async {
        let ids = ["aaa11111111", "bbb22222222", "ccc33333333", "ddd44444444", "eee55555555", "fff66666666"]
        let store = await storeWith(ids)
        await store.shuffle(seed: 42)
        let shuffled = await videoIDs(of: store)
        #expect(shuffled.count == ids.count)
        #expect(Set(shuffled) == Set(ids))
    }

    @Test("shuffle(seed:) with different seeds shuffles this fixture differently")
    func shuffleSeedDifferentSeedsDiffer() async {
        let ids = [
            "aaa11111111", "bbb22222222", "ccc33333333", "ddd44444444", "eee55555555", "fff66666666", "ggg77777777",
            "hhh88888888",
        ]
        let storeA = await storeWith(ids)
        let storeB = await storeWith(ids)
        await storeA.shuffle(seed: 42)
        await storeB.shuffle(seed: 43)
        let first = await videoIDs(of: storeA)
        let second = await videoIDs(of: storeB)
        #expect(first != second)
    }

    @Test("shuffle(seed:) persists and re-tags via videoAt")
    func shuffleSeedPersists() async {
        let suiteName = "test-\(UUID().uuidString)"
        let storeA = CurrentQueueStore(suiteName: suiteName)
        let ids = ["aaa11111111", "bbb22222222", "ccc33333333", "ddd44444444"]
        await storeA.replaceAll(with: ids.map(makeVideo(id:)))
        await storeA.shuffle(seed: 7)

        let storeB = CurrentQueueStore(suiteName: suiteName)
        let reloaded = await videoIDs(of: storeB)
        let original = await videoIDs(of: storeA)
        #expect(reloaded == original)
        #expect(Set(reloaded) == Set(ids))
        for index in reloaded.indices {
            let tagged = await storeB.videoAt(index: index)
            #expect(tagged?.id == reloaded[index])
            #expect(tagged?.playlistIndex == index)
            #expect(tagged?.playlistId == CurrentQueueStore.playlistID)
        }
    }

    @Test("shuffle(seed:) on empty and single-video queues is a no-op")
    func shuffleSeedShortQueuesNoOp() async {
        let empty = await storeWith([])
        await empty.shuffle(seed: 42)
        #expect(await videoIDs(of: empty).isEmpty)

        let single = await storeWith(["aaa11111111"])
        await single.shuffle(seed: 42)
        #expect(await videoIDs(of: single) == ["aaa11111111"])
    }

    // MARK: - shuffle(using:) with an injected generator

    @Test("shuffle(using:) with equal generator state is deterministic")
    func shuffleUsingInjectedGeneratorDeterministic() async {
        let ids = ["aaa11111111", "bbb22222222", "ccc33333333", "ddd44444444", "eee55555555"]
        let storeA = await storeWith(ids)
        let storeB = await storeWith(ids)
        await storeA.shuffle(using: LCG(state: 7))
        await storeB.shuffle(using: LCG(state: 7))
        let first = await videoIDs(of: storeA)
        let second = await videoIDs(of: storeB)
        #expect(first == second)
        #expect(Set(first) == Set(ids))
    }

    @Test("shuffle(using:) with an injected generator persists")
    func shuffleUsingInjectedGeneratorPersists() async {
        let suiteName = "test-\(UUID().uuidString)"
        let storeA = CurrentQueueStore(suiteName: suiteName)
        await storeA.replaceAll(with: ["aaa11111111", "bbb22222222", "ccc33333333"].map(makeVideo(id:)))
        await storeA.shuffle(using: LCG(state: 99))

        let storeB = CurrentQueueStore(suiteName: suiteName)
        let reloaded = await videoIDs(of: storeB)
        let original = await videoIDs(of: storeA)
        #expect(reloaded == original)
    }
}

// MARK: - LCG

/// Minimal deterministic generator proving `shuffle(using:)` injectability.
private struct LCG: RandomNumberGenerator {
    private var state: UInt64

    init(state: UInt64) {
        self.state = state
    }

    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state >> 32
    }
}
