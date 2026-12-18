import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - LocalWatchHistoryStoreTests (#150)

@MainActor
@Suite("LocalWatchHistoryStore (#150)")
struct LocalWatchHistoryStoreTests {

    private func makeStore() -> (LocalWatchHistoryStore, UserDefaults, String) {
        let suite = "LocalWatchHistoryStoreTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (LocalWatchHistoryStore(defaults: defaults), defaults, suite)
    }

    private func video(_ id: String) -> Video {
        Video(id: id, title: "Title \(id)", channelTitle: "Chan", channelId: "UC1")
    }

    @Test("records most recent first")
    func mostRecentFirst() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.record(video("a"), at: Date(timeIntervalSince1970: 1))
        store.record(video("b"), at: Date(timeIntervalSince1970: 2))
        #expect(store.videos.map(\.id) == ["b", "a"])
    }

    @Test("re-watching a video moves it to the front without duplicating")
    func dedupeMovesToFront() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.record(video("a"))
        store.record(video("b"))
        store.record(video("a"))
        #expect(store.videos.map(\.id) == ["a", "b"])
    }

    @Test("caps at maxEntries, evicting the oldest")
    func capsEntries() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        for index in 0..<(LocalWatchHistoryStore.maxEntries + 5) { store.record(video("v\(index)")) }
        #expect(store.entries.count == LocalWatchHistoryStore.maxEntries)
        #expect(store.videos.first?.id == "v\(LocalWatchHistoryStore.maxEntries + 4)")
        #expect(!store.videos.contains { $0.id == "v0" })
    }

    @Test("persists across instances sharing the same defaults")
    func persists() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.record(video("a"))
        let reloaded = LocalWatchHistoryStore(defaults: defaults)
        #expect(reloaded.videos.map(\.id) == ["a"])
    }

    @Test("clear removes everything, including from disk")
    func clearEmpties() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.record(video("a"))
        store.clear()
        #expect(store.videos.isEmpty)
        #expect(LocalWatchHistoryStore(defaults: defaults).videos.isEmpty)
    }

    @Test("stored entries keep display fields but drop per-fetch tokens")
    func slimsVideo() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        var entryVideo = video("a")
        entryVideo.notInterestedToken = "secret-token"
        store.record(entryVideo)
        #expect(store.videos.first?.title == "Title a")
        #expect(store.videos.first?.notInterestedToken == nil)
    }

    @Test("re-recording with real metadata upgrades a placeholder entry")
    func recordUpgradesPlaceholderMetadata() {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        let placeholder = Video(id: "short-1", title: "", channelTitle: "", isShort: true)
        store.record(placeholder)
        let real = Video(
            id: "short-1", title: "Real Short Title", channelTitle: "Real Channel",
            channelId: "UC-real", thumbnailURL: URL(string: "https://example.com/thumb.jpg"), isShort: true)
        store.record(real)
        let entry = store.entries.first { $0.video.id == "short-1" }
        #expect(entry?.video.title == "Real Short Title")
        #expect(entry?.video.channelTitle == "Real Channel")
        #expect(entry?.video.channelId == "UC-real")
        #expect(entry?.video.thumbnailURL?.absoluteString == "https://example.com/thumb.jpg")

        // A later partial record preserves existing non-empty display fields.
        store.record(Video(id: "short-1", title: "", channelTitle: "", isShort: true))
        let preserved = store.entries.first { $0.video.id == "short-1" }
        #expect(preserved?.video.title == "Real Short Title")
        #expect(preserved?.video.channelTitle == "Real Channel")
        #expect(preserved?.video.thumbnailURL?.absoluteString == "https://example.com/thumb.jpg")
    }
}
