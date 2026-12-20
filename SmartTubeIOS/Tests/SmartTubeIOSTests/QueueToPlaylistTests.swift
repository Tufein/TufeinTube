import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - QueueToPlaylistTests (W17)
//
// Covers the "Save Queue as Playlist" snapshot + guest-local save flow on
// isolated UserDefaults suites — no shared state, no sleeps, no network.
// The SwiftUI sheet itself is exercised by UI tests, not here.

@Suite("Queue to local playlist — snapshot & save")
@MainActor
struct QueueToPlaylistTests {

    // MARK: - Helpers

    private func makeVideo(id: String) -> Video {
        Video(id: id, title: "Video \(id)", channelTitle: "Channel")
    }

    private struct Fixture {
        let store: PlaylistBookmarksStore
        let suite: String
        let defaults: UserDefaults
    }

    private func makeBookmarksStore() -> Fixture {
        let suite = "queue-to-playlist-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        return Fixture(store: PlaylistBookmarksStore(defaults: defaults), suite: suite, defaults: defaults)
    }

    // MARK: - Snapshot semantics

    @Test("snapshot dedupes by video ID preserving first-occurrence order")
    func snapshotDedupesPreservingOrder() {
        let videos = ["b", "a", "b", "", "c", "a"].map(makeVideo(id:))
        #expect(QueuePlaylistSaver.snapshotVideoIds(from: videos) == ["b", "a", "c"])
        #expect(QueuePlaylistSaver.snapshotVideoIds(["b", "a", "b", "", "c", "a"]) == ["b", "a", "c"])
    }

    @Test("snapshot trims whitespace IDs and drops whitespace-only entries")
    func snapshotTrimsAndDropsBlankIDs() {
        #expect(QueuePlaylistSaver.snapshotVideoIds(["  x1 ", " ", "x1", "\tx2\n"]) == ["x1", "x2"])
        #expect(QueuePlaylistSaver.snapshotVideoIds(from: []).isEmpty)
        #expect(QueuePlaylistSaver.snapshotVideoIds([" ", ""]).isEmpty)
    }

    @Test("snapshot is frozen at tap time: later queue mutations do not affect it")
    func snapshotFrozenAtTapTime() {
        var queue = ["aaa11111111", "bbb22222222"].map(makeVideo(id:))
        let snapshot = QueuePlaylistSaver.snapshotVideoIds(from: queue)

        // Mutations after the tap (playback advancing, external edits)
        // must not leak into the pending save.
        queue.removeFirst()
        queue.append(makeVideo(id: "ccc33333333"))

        #expect(snapshot == ["aaa11111111", "bbb22222222"])

        let fixture = makeBookmarksStore()
        let store = fixture.store
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }
        let created = QueuePlaylistSaver.save(
            title: "My Queue",
            snapshotVideoIds: snapshot,
            into: store
        )
        #expect(created?.videoIds == ["aaa11111111", "bbb22222222"])
    }

    // MARK: - Save flow against the real store

    @Test("save creates a guest-local playlist in queue order, deduped and persisted")
    func saveCreatesPersistedPlaylist() {
        let fixture = makeBookmarksStore()
        let store = fixture.store
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }

        let created = QueuePlaylistSaver.save(
            title: "  Favorites  ",
            snapshotVideoIds: ["dQw4w9WgXcQ", "abc12345678", "dQw4w9WgXcQ", ""],
            into: store
        )
        #expect(created != nil)
        #expect(created?.title == "Favorites")
        #expect(created?.videoIds == ["dQw4w9WgXcQ", "abc12345678"])
        #expect(store.localPlaylists.count == 1)
        #expect(store.localPlaylists.first == created)

        let reloaded = PlaylistBookmarksStore(defaults: fixture.defaults)
        #expect(reloaded.localPlaylists.first?.id == created?.id)
        #expect(reloaded.localPlaylists.first?.videoIds == ["dQw4w9WgXcQ", "abc12345678"])
    }

    @Test("save with a blank title creates nothing")
    func saveBlankTitleCreatesNothing() {
        let fixture = makeBookmarksStore()
        let store = fixture.store
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }

        #expect(QueuePlaylistSaver.save(title: "", snapshotVideoIds: ["dQw4w9WgXcQ"], into: store) == nil)
        #expect(QueuePlaylistSaver.save(title: "   ", snapshotVideoIds: ["dQw4w9WgXcQ"], into: store) == nil)
        #expect(store.localPlaylists.isEmpty)
    }

    @Test("save with an empty snapshot creates nothing (never a partial/empty playlist)")
    func saveEmptySnapshotCreatesNothing() {
        let fixture = makeBookmarksStore()
        let store = fixture.store
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }

        #expect(QueuePlaylistSaver.save(title: "Queue", snapshotVideoIds: [], into: store) == nil)
        #expect(QueuePlaylistSaver.save(title: "Queue", snapshotVideoIds: [" ", ""], into: store) == nil)
        #expect(store.localPlaylists.isEmpty)
    }

    @Test("saving the same snapshot twice creates two distinct playlists")
    func saveTwiceCreatesTwoPlaylists() {
        let fixture = makeBookmarksStore()
        let store = fixture.store
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }

        let snapshot = ["dQw4w9WgXcQ", "abc12345678"]
        let first = QueuePlaylistSaver.save(title: "Queue", snapshotVideoIds: snapshot, into: store)
        let second = QueuePlaylistSaver.save(title: "Queue", snapshotVideoIds: snapshot, into: store)

        #expect(first != nil && second != nil)
        #expect(first?.id != second?.id)
        #expect(store.localPlaylists.count == 2)
        #expect(store.localPlaylists.map(\.videoIds) == [snapshot, snapshot])
    }

    @Test("default title mirrors the existing queue-save prompt prefill")
    func defaultTitle() {
        #expect(QueuePlaylistSaver.defaultTitle == "Current Queue")
    }

    // MARK: - End-to-end with the real queue store

    @Test("snapshot from CurrentQueueStore preserves queue order incl. duplicates, deduped on save")
    func saveFromCurrentQueueStore() async {
        let queueSuite = "queue-to-playlist-queue-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: queueSuite)?.removePersistentDomain(forName: queueSuite) }
        let fixture = makeBookmarksStore()
        let store = fixture.store
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suite) }

        let queueStore = CurrentQueueStore(suiteName: queueSuite)
        // `replaceAll` is the only store path that admits duplicate IDs
        // (a real playlist can repeat a video); the save must dedupe them
        // keeping first-occurrence order.
        await queueStore.replaceAll(with: ["b", "a", "b", "c", "a"].map(makeVideo(id:)))

        let snapshot = QueuePlaylistSaver.snapshotVideoIds(from: await queueStore.videos)
        #expect(snapshot == ["b", "a", "c"])

        let created = QueuePlaylistSaver.save(
            title: QueuePlaylistSaver.defaultTitle,
            snapshotVideoIds: snapshot,
            into: store
        )
        #expect(created?.videoIds == ["b", "a", "c"])

        // The queue itself is untouched by the save.
        #expect(await queueStore.videos.map(\.id) == ["b", "a", "b", "c", "a"])
    }
}
