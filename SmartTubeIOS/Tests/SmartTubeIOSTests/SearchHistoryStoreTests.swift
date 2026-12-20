import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - SearchHistoryStoreTests
//
// Uses an isolated UserDefaults suite per test to avoid cross-test pollution.
// Mirrors PlaylistBookmarksStoreTests patterns.

private func makeDefaults() -> (suiteName: String, defaults: UserDefaults) {
    let suiteName = "search-history-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName) ?? .standard
    return (suiteName, defaults)
}

@Suite("Search History Store")
@MainActor
struct SearchHistoryStoreTests {

    // MARK: - Record

    @Test("Recording a query saves it to the store, most-recent first")
    func recordSavesEntry() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = SearchHistoryStore(defaults: defaults)
        store.record("swift concurrency")
        store.record("lofi beats")
        #expect(store.recents == ["lofi beats", "swift concurrency"])
        #expect(store.all.map(\.query) == store.recents)
    }

    @Test("Recording the same query (case-insensitive) does not create a duplicate")
    func recordNoDuplicate() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = SearchHistoryStore(defaults: defaults)
        store.record("Swift")
        store.record("swift")
        #expect(store.recents == ["swift"])
    }

    @Test("Re-recording an existing query moves it to the front")
    func reRecordMovesToFront() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = SearchHistoryStore(defaults: defaults)
        store.record("first query")
        store.record("second query")
        store.record("first query")
        #expect(store.recents == ["first query", "second query"])
    }

    @Test("Recording beyond the cap of 20 drops the oldest entries")
    func capsAt20() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = SearchHistoryStore(defaults: defaults)
        for index in 1...21 {
            store.record("query \(index)")
        }
        #expect(store.recents.count == 20)
        // "query 1" was the oldest and should be gone
        #expect(!store.recents.contains("query 1"))
        // "query 21" is the newest and should be first
        #expect(store.recents.first == "query 21")
    }

    @Test("Recorded queries are trimmed")
    func trimsQuery() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = SearchHistoryStore(defaults: defaults)
        store.record("  lofi beats  ")
        #expect(store.recents == ["lofi beats"])
    }

    @Test("Blank/whitespace-only queries are ignored")
    func blankQueryIgnored() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = SearchHistoryStore(defaults: defaults)
        store.record("   ")
        store.record("")
        store.record("\n\t ")
        #expect(store.recents.isEmpty)
    }

    // MARK: - Remove

    @Test("Removing a query deletes only that entry")
    func removeDeletesSingleEntry() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = SearchHistoryStore(defaults: defaults)
        store.record("to remove")
        store.record("to keep")
        store.remove("to remove")
        #expect(store.recents == ["to keep"])
    }

    @Test("Removing a non-existent query is a no-op")
    func removeNonExistentIsNoOp() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = SearchHistoryStore(defaults: defaults)
        store.record("present")
        store.remove("absent")
        #expect(store.recents == ["present"])
    }

    // MARK: - Clear

    @Test("Clear removes all entries")
    func clearRemovesAll() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = SearchHistoryStore(defaults: defaults)
        store.record("a")
        store.record("b")
        store.clear()
        #expect(store.recents.isEmpty)
    }

    // MARK: - Persistence

    @Test("Entries persist across store re-initialization with the same defaults")
    func persistsAcrossReinit() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store1 = SearchHistoryStore(defaults: defaults)
        store1.record("persisted query")

        let store2 = SearchHistoryStore(defaults: defaults)
        #expect(store2.recents == ["persisted query"])
    }

    @Test("Entries persist across the suiteName initializer")
    func persistsAcrossSuiteNameInit() {
        let suite = "test-persist-\(UUID().uuidString)"
        let store1 = SearchHistoryStore(suiteName: suite)
        store1.record("persisted query")

        let store2 = SearchHistoryStore(suiteName: suite)
        #expect(store2.recents == ["persisted query"])
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    @Test("Removal and clear are persisted")
    func mutationsPersist() {
        let (suiteName, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = SearchHistoryStore(defaults: defaults)
        store.record("keep")
        store.record("drop")
        store.remove("drop")
        #expect(SearchHistoryStore(defaults: defaults).recents == ["keep"])

        store.clear()
        #expect(SearchHistoryStore(defaults: defaults).recents.isEmpty)
    }

    @Test("Different suite names do not share state")
    func isolatedSuites() {
        let (suiteA, defaultsA) = makeDefaults()
        let (suiteB, defaultsB) = makeDefaults()
        defer { defaultsA.removePersistentDomain(forName: suiteA) }
        defer { defaultsB.removePersistentDomain(forName: suiteB) }
        let storeA = SearchHistoryStore(defaults: defaultsA)
        let storeB = SearchHistoryStore(defaults: defaultsB)
        storeA.record("only in A")
        #expect(storeA.recents == ["only in A"])
        #expect(storeB.recents.isEmpty)
    }
}
