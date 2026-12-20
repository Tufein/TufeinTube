import Foundation
import Observation
import os

private let searchHistoryLog = Logger(subsystem: appSubsystem, category: "SearchHistory")

// MARK: - SearchHistoryStore
//
// Persists the user's recent search queries across sessions. Stores up to
// `maxEntries` entries, most-recent-first. Re-submitting an existing query
// moves it to the front rather than creating a duplicate.
//
// Main-actor confined like `PlaylistBookmarksStore` / `HiddenVideoStore`
// (`@MainActor @Observable`, injectable `UserDefaults`): mutated from the
// search UI submit path and read back into `SearchViewModel.history`.
//
// This store is pure persistence: *whether* a query is recorded (explicit
// submit only, never in Incognito mode) is the caller's decision — see
// `SearchViewModel.search(recordInHistory:)`.

@MainActor
@Observable
public final class SearchHistoryStore {

    // MARK: - Singleton

    public static let shared = SearchHistoryStore()

    // MARK: - Storage

    // Unchanged key from the former actor-backed store: payloads written by
    // older builds are `[SearchHistoryEntry]` JSON and migrate transparently.
    nonisolated static let defaultsKey = "st_search_history"
    static let maxEntries = 20

    /// History entries, most-recent-first.
    public private(set) var entries: [SearchHistoryEntry] = []

    /// Recorded queries, most-recent-first.
    public var recents: [String] { entries.map(\.query) }

    /// Legacy alias for `entries`, kept for `SearchViewModel` and tests that
    /// were written against the former actor store's `all` property.
    public var all: [SearchHistoryEntry] { entries }

    private let defaults: UserDefaults

    // MARK: - Init

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    /// Designated initializer for unit testing with an isolated defaults suite.
    public convenience init(suiteName: String) {
        let suiteDefaults = UserDefaults(suiteName: suiteName) ?? .standard
        self.init(defaults: suiteDefaults)
    }

    // MARK: - Public API

    /// Records a submitted query at the front of the recents list.
    /// Whitespace is trimmed; empty/whitespace-only queries are ignored.
    /// Re-recording an existing query (case-insensitive) moves it to the
    /// front with the latest casing. The list is capped at `maxEntries`,
    /// dropping the oldest entries.
    public func record(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        entries.removeAll { $0.query.lowercased() == trimmed.lowercased() }
        entries.insert(SearchHistoryEntry(query: trimmed), at: 0)
        if entries.count > Self.maxEntries {
            entries = Array(entries.prefix(Self.maxEntries))
        }
        persist()
    }

    /// Removes the entry matching `query` (case-insensitive). No-op if not found.
    public func remove(_ query: String) {
        let originalCount = entries.count
        entries.removeAll { $0.query.lowercased() == query.lowercased() }
        if entries.count != originalCount { persist() }
    }

    /// Deletes all recorded queries.
    public func clear() {
        entries = []
        persist()
    }

    // MARK: - Compatibility

    /// Decodes the persisted entries directly from `defaults` without
    /// instantiating a store. Kept for `UserDefaultsBackedStoreTests`, which
    /// exercised the former actor conformance's `loadFrom` helper.
    nonisolated public static func loadFrom(_ defaults: UserDefaults) -> [SearchHistoryEntry]? {
        guard let data = defaults.data(forKey: defaultsKey),
            let decoded = try? JSONDecoder().decode([SearchHistoryEntry].self, from: data)
        else { return nil }
        return decoded
    }

    // MARK: - Persistence

    private func load() {
        guard let data = defaults.data(forKey: Self.defaultsKey) else { return }
        do {
            let decoded = try JSONDecoder().decode([SearchHistoryEntry].self, from: data)
            // Normalize on load so duplicates, blank entries, and over-cap
            // lists from older or hand-edited payloads can never wedge the UI.
            var seen = Set<String>()
            entries = Array(
                decoded.compactMap { entry in
                    let trimmed = entry.query.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { return nil }
                    return SearchHistoryEntry(query: trimmed, timestamp: entry.timestamp)
                }
                .prefix(Self.maxEntries)
            )
        } catch {
            searchHistoryLog.error(
                "[\(Self.defaultsKey, privacy: .public)] load failed, starting empty: \(error.localizedDescription, privacy: .public)"
            )
            entries = []
        }
    }

    private func persist() {
        do {
            let data = try JSONEncoder().encode(entries)
            defaults.set(data, forKey: Self.defaultsKey)
        } catch {
            searchHistoryLog.error(
                "[\(Self.defaultsKey, privacy: .public)] persist failed: \(error.localizedDescription, privacy: .public)"
            )
        }
    }
}
