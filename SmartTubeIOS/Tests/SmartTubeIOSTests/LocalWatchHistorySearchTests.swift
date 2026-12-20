import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - LocalWatchHistoryStore search/filter (W15 history-search)
//
// Covers the pure query (`matchingEntries`), the date buckets (fixed epochs
// against an injected GMT, Monday-first calendar), bulk delete scope, and
// that clear/delete leave other defaults domains untouched. Each test uses
// its own UUID suite, so the suite stays parallel-safe.

@MainActor
@Suite("LocalWatchHistoryStore search/filter (W15)")
struct LocalWatchHistorySearchTests {

    /// Wednesday 2026-12-16 12:00:00 UTC.
    private let referenceDate = Date(timeIntervalSince1970: 1_797_422_400)

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "GMT") ?? .current
        calendar.firstWeekday = 2  // Monday
        return calendar
    }

    private func entry(
        _ id: String,
        title: String,
        channel: String,
        at seconds: TimeInterval
    ) -> LocalWatchHistoryEntry {
        LocalWatchHistoryEntry(
            video: Video(id: id, title: title, channelTitle: channel),
            watchedAt: Date(timeIntervalSince1970: seconds))
    }

    private struct Fixture {
        let store: LocalWatchHistoryStore
        let defaults: UserDefaults
        let suite: String
    }

    private func makeStore() -> Fixture {
        let suite = "LocalWatchHistorySearchTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        return Fixture(store: LocalWatchHistoryStore(defaults: defaults), defaults: defaults, suite: suite)
    }

    private func makeOtherDefaults(_ label: String) -> (UserDefaults, String) {
        let suite = "LocalWatchHistorySearchTests-\(label)-\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite) ?? .standard, suite)
    }

    private func ids(_ entries: [LocalWatchHistoryEntry]) -> [String] {
        entries.map(\.video.id)
    }

    // MARK: - Text search (static, pure)

    @Test("query matches title substring case-insensitively")
    func queryMatchesTitleCaseInsensitive() {
        let entries = [
            entry("a", title: "Café del Mar", channel: "Renée Films", at: 100),
            entry("b", title: "Other Video", channel: "Someone Else", at: 200),
        ]
        #expect(
            ids(
                LocalWatchHistoryStore.matchingEntries(
                    in: entries, query: "DEL MAR", referenceDate: referenceDate, calendar: calendar))
                == ["a"])
    }

    @Test("query is diacritic-insensitive in both directions")
    func queryIsDiacriticInsensitive() {
        let entries = [
            entry("a", title: "Café del Mar", channel: "Renee Films", at: 100),
            entry("b", title: "Plain Title", channel: "Renée Films", at: 200),
        ]
        // ASCII query against accented title.
        #expect(
            ids(
                LocalWatchHistoryStore.matchingEntries(
                    in: entries, query: "cafe", referenceDate: referenceDate, calendar: calendar))
                == ["a"])
        // Accented query against ASCII channel.
        #expect(
            ids(
                LocalWatchHistoryStore.matchingEntries(
                    in: entries, query: "RENÉE", referenceDate: referenceDate, calendar: calendar))
                == ["a", "b"])
    }

    @Test("query matches channel title when the title does not match")
    func queryMatchesChannelOnly() {
        let entries = [
            entry("a", title: "Untitled Play", channel: "Renée Films", at: 100),
            entry("b", title: "Renée cover", channel: "Other", at: 200),
        ]
        #expect(
            ids(
                LocalWatchHistoryStore.matchingEntries(
                    in: entries, query: "renee", referenceDate: referenceDate, calendar: calendar))
                == ["a", "b"])
    }

    @Test("query normalization collapses whitespace; blank query matches all")
    func queryNormalization() {
        let entries = [
            entry("a", title: "Café  del   Mar", channel: "Chan", at: 100),
            entry("b", title: "Other", channel: "Chan", at: 200),
        ]
        #expect(
            ids(
                LocalWatchHistoryStore.matchingEntries(
                    in: entries, query: "  cafe   del ", referenceDate: referenceDate,
                    calendar: calendar))
                == ["a"])
        #expect(
            ids(
                LocalWatchHistoryStore.matchingEntries(
                    in: entries, query: "   ", referenceDate: referenceDate, calendar: calendar))
                == ["a", "b"])
        #expect(
            ids(
                LocalWatchHistoryStore.matchingEntries(
                    in: entries, query: "", referenceDate: referenceDate, calendar: calendar))
                == ["a", "b"])
    }

    @Test("query with no matches returns empty; input order is preserved")
    func queryNoMatchesPreservesOrder() {
        let entries = [
            entry("new", title: "Cafe News", channel: "Chan", at: 300),
            entry("old", title: "Cafe Archive", channel: "Chan", at: 100),
            entry("mid", title: "Elsewhere", channel: "Chan", at: 200),
        ]
        #expect(
            LocalWatchHistoryStore.matchingEntries(
                in: entries, query: "zzz", referenceDate: referenceDate, calendar: calendar
            )
            .isEmpty)
        #expect(
            ids(
                LocalWatchHistoryStore.matchingEntries(
                    in: entries, query: "cafe", referenceDate: referenceDate, calendar: calendar))
                == ["new", "old"])
    }

    // MARK: - Date buckets

    @Test("today bucket is the calendar day containing the reference date")
    func todayBucketBoundaries() {
        let entries = [
            entry("startOfDay", title: "T", channel: "C", at: 1_797_379_200),  // Dec 16 00:00 UTC
            entry("endOfDay", title: "T", channel: "C", at: 1_797_465_540),  // Dec 16 23:59 UTC
            entry("yesterday", title: "T", channel: "C", at: 1_797_379_140),  // Dec 15 23:59 UTC
            entry("tomorrow", title: "T", channel: "C", at: 1_797_465_600),  // Dec 17 00:00 UTC
        ]
        #expect(
            ids(
                LocalWatchHistoryStore.matchingEntries(
                    in: entries, bucket: .today, referenceDate: referenceDate, calendar: calendar))
                == ["startOfDay", "endOfDay"])
    }

    @Test("thisWeek bucket follows the injected calendar's first weekday")
    func thisWeekBucketBoundaries() {
        // Reference is Wednesday 2026-12-16; Monday-first week is Dec 14–20.
        let entries = [
            entry("mondayStart", title: "T", channel: "C", at: 1_797_206_400),  // Dec 14 00:00 UTC
            entry("sundayEnd", title: "T", channel: "C", at: 1_797_811_140),  // Dec 20 23:59 UTC
            entry("prevSunday", title: "T", channel: "C", at: 1_797_206_340),  // Dec 13 23:59 UTC
            entry("nextMonday", title: "T", channel: "C", at: 1_797_811_200),  // Dec 21 00:00 UTC
        ]
        #expect(
            ids(
                LocalWatchHistoryStore.matchingEntries(
                    in: entries, bucket: .thisWeek, referenceDate: referenceDate,
                    calendar: calendar))
                == ["mondayStart", "sundayEnd"])
    }

    @Test("thisMonth bucket is the calendar month containing the reference date")
    func thisMonthBucketBoundaries() {
        let entries = [
            entry("monthStart", title: "T", channel: "C", at: 1_796_083_200),  // Dec 01 00:00 UTC
            entry("monthEnd", title: "T", channel: "C", at: 1_798_761_540),  // Dec 31 23:59 UTC
            entry("prevMonth", title: "T", channel: "C", at: 1_796_083_140),  // Nov 30 23:59 UTC
            entry("nextMonth", title: "T", channel: "C", at: 1_798_761_600),  // Jan 01 00:00 UTC
        ]
        #expect(
            ids(
                LocalWatchHistoryStore.matchingEntries(
                    in: entries, bucket: .thisMonth, referenceDate: referenceDate,
                    calendar: calendar))
                == ["monthStart", "monthEnd"])
    }

    @Test("all bucket matches every date and has no interval")
    func allBucketIsUnbounded() {
        let entries = [
            entry("epoch", title: "T", channel: "C", at: 0),
            entry("farFuture", title: "T", channel: "C", at: 4_102_444_800),  // 2100-01-01 UTC
        ]
        #expect(
            ids(
                LocalWatchHistoryStore.matchingEntries(
                    in: entries, bucket: .all, referenceDate: referenceDate, calendar: calendar))
                == ["epoch", "farFuture"])
        #expect(
            LocalWatchHistoryDateBucket.all.dateInterval(
                containing: referenceDate, calendar: calendar)
                == nil)
        #expect(
            LocalWatchHistoryDateBucket.all.contains(
                .distantPast, referenceDate: referenceDate, calendar: calendar))
        #expect(
            LocalWatchHistoryDateBucket.all.contains(
                .distantFuture, referenceDate: referenceDate, calendar: calendar))
    }

    @Test("query and bucket intersect")
    func queryAndBucketIntersect() {
        let entries = [
            entry("todayCafe", title: "Cafe Today", channel: "Chan", at: 1_797_422_400),
            entry("oldCafe", title: "Cafe Archive", channel: "Chan", at: 1_795_176_000),
            entry("todayOther", title: "Other Today", channel: "Chan", at: 1_797_422_400),
        ]
        #expect(
            ids(
                LocalWatchHistoryStore.matchingEntries(
                    in: entries, query: "cafe", bucket: .today, referenceDate: referenceDate,
                    calendar: calendar))
                == ["todayCafe"])
        // Same query without the bucket reaches the older cafe entry too.
        #expect(
            ids(
                LocalWatchHistoryStore.matchingEntries(
                    in: entries, query: "cafe", bucket: .all, referenceDate: referenceDate,
                    calendar: calendar))
                == ["todayCafe", "oldCafe"])
    }

    // MARK: - Store query + bulk delete

    @Test("store matchingEntries searches recorded entries")
    func storeQueryOverRecordedEntries() {
        let fixture = makeStore()
        let store = fixture.store
        let defaults = fixture.defaults
        defer { defaults.removePersistentDomain(forName: fixture.suite) }
        store.record(
            Video(id: "a", title: "Café del Mar", channelTitle: "Renée"), at: Date(timeIntervalSince1970: 1_797_422_400)
        )
        store.record(
            Video(id: "b", title: "Other", channelTitle: "Chan"), at: Date(timeIntervalSince1970: 1_797_379_200))
        #expect(
            ids(store.matchingEntries(query: "cafe", referenceDate: referenceDate, calendar: calendar))
                == ["a"])
        // Stored order is newest-recorded first: "b" was recorded last.
        #expect(
            ids(store.matchingEntries(bucket: .today, referenceDate: referenceDate, calendar: calendar))
                == ["b", "a"])
        #expect(
            ids(
                store.matchingEntries(
                    query: "renee", referenceDate: referenceDate, calendar: calendar)) == ["a"])
    }

    @Test("removeEntries deletes exactly the matching query scope and persists")
    func removeEntriesByQueryExactScope() {
        let fixture = makeStore()
        let store = fixture.store
        let defaults = fixture.defaults
        defer { defaults.removePersistentDomain(forName: fixture.suite) }
        store.record(
            Video(id: "keep1", title: "Cooking Basics", channelTitle: "Chef"), at: Date(timeIntervalSince1970: 300))
        store.record(
            Video(id: "drop1", title: "Café Tour", channelTitle: "Travel"), at: Date(timeIntervalSince1970: 200))
        store.record(
            Video(id: "drop2", title: "Night Café", channelTitle: "Cafe Channel"), at: Date(timeIntervalSince1970: 100))

        let removed = store.removeEntries(matching: "cafe", referenceDate: referenceDate, calendar: calendar)
        #expect(removed == 2)
        #expect(ids(store.entries) == ["keep1"])
        #expect(ids(LocalWatchHistoryStore(defaults: defaults).entries) == ["keep1"])
    }

    @Test("removeEntries deletes exactly the matching bucket scope")
    func removeEntriesByBucketExactScope() {
        let fixture = makeStore()
        let store = fixture.store
        let defaults = fixture.defaults
        defer { defaults.removePersistentDomain(forName: fixture.suite) }
        store.record(
            Video(id: "yesterday", title: "Old", channelTitle: "Chan"), at: Date(timeIntervalSince1970: 1_797_379_140))
        store.record(
            Video(id: "today", title: "New", channelTitle: "Chan"), at: Date(timeIntervalSince1970: 1_797_422_400))

        let removed = store.removeEntries(
            matching: "", bucket: .today, referenceDate: referenceDate, calendar: calendar)
        #expect(removed == 1)
        #expect(ids(store.entries) == ["yesterday"])
        #expect(ids(LocalWatchHistoryStore(defaults: defaults).entries) == ["yesterday"])
    }

    @Test("removeEntries posts one removeMatching notification")
    func removeEntriesNotifiesOnce() {
        let fixture = makeStore()
        let store = fixture.store
        let defaults = fixture.defaults
        defer { defaults.removePersistentDomain(forName: fixture.suite) }
        store.record(Video(id: "a", title: "Cafe", channelTitle: "Chan"), at: Date(timeIntervalSince1970: 100))

        final class Box: @unchecked Sendable { var actions: [String] = [] }
        let box = Box()
        let token = NotificationCenter.default.addObserver(
            forName: .localWatchHistoryDidChange, object: store, queue: nil
        ) { note in
            if let action = note.userInfo?["action"] as? String { box.actions.append(action) }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        #expect(store.removeEntries(matching: "cafe", referenceDate: referenceDate, calendar: calendar) == 1)
        #expect(box.actions == ["removeMatching"])
    }

    @Test("removeEntries with no matches is a no-op (no persist, no notification)")
    func removeEntriesNoMatchIsNoOp() {
        let fixture = makeStore()
        let store = fixture.store
        let defaults = fixture.defaults
        defer { defaults.removePersistentDomain(forName: fixture.suite) }
        store.record(Video(id: "a", title: "Keep Me", channelTitle: "Chan"), at: Date(timeIntervalSince1970: 100))
        let before = store.entries

        final class Box: @unchecked Sendable { var actions: [String] = [] }
        let box = Box()
        let token = NotificationCenter.default.addObserver(
            forName: .localWatchHistoryDidChange, object: store, queue: nil
        ) { note in
            if let action = note.userInfo?["action"] as? String { box.actions.append(action) }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        #expect(
            store.removeEntries(matching: "absent", referenceDate: referenceDate, calendar: calendar)
                == 0)
        #expect(
            store.removeEntries(
                matching: "", bucket: .today, referenceDate: referenceDate, calendar: calendar)
                == 0)
        #expect(store.entries == before)
        #expect(box.actions.isEmpty)
    }

    @Test("query and no-op delete on an empty store write nothing")
    func emptyStoreQueryAndDeleteWriteNothing() {
        let fixture = makeStore()
        let store = fixture.store
        let defaults = fixture.defaults
        defer { defaults.removePersistentDomain(forName: fixture.suite) }
        #expect(store.matchingEntries(query: "cafe", referenceDate: referenceDate, calendar: calendar).isEmpty)
        #expect(store.removeEntries(matching: "cafe", referenceDate: referenceDate, calendar: calendar) == 0)
        #expect(LocalWatchHistoryStore(defaults: defaults).entries.isEmpty)
    }

    // MARK: - Isolation: clear/delete never touch other stores

    @Test("clear leaves other defaults domains and unrelated keys untouched")
    func clearLeavesOtherStoresUntouched() {
        let fixture = makeStore()
        let store = fixture.store
        let defaults = fixture.defaults
        let (otherDefaults, otherSuite) = makeOtherDefaults("other")
        defer {
            defaults.removePersistentDomain(forName: fixture.suite)
            otherDefaults.removePersistentDomain(forName: otherSuite)
        }
        store.record(Video(id: "a", title: "A", channelTitle: "Chan"), at: Date(timeIntervalSince1970: 100))
        let other = LocalWatchHistoryStore(defaults: otherDefaults)
        other.record(Video(id: "b", title: "B", channelTitle: "Chan"), at: Date(timeIntervalSince1970: 100))
        defaults.set("sentinel", forKey: "unrelated.key")

        store.clear()

        #expect(store.entries.isEmpty)
        #expect(ids(other.entries) == ["b"])
        #expect(ids(LocalWatchHistoryStore(defaults: otherDefaults).entries) == ["b"])
        #expect(defaults.string(forKey: "unrelated.key") == "sentinel")
    }

    @Test("bulk delete leaves other defaults domains untouched")
    func bulkDeleteLeavesOtherStoresUntouched() {
        let fixture = makeStore()
        let store = fixture.store
        let defaults = fixture.defaults
        let (otherDefaults, otherSuite) = makeOtherDefaults("delete")
        defer {
            defaults.removePersistentDomain(forName: fixture.suite)
            otherDefaults.removePersistentDomain(forName: otherSuite)
        }
        store.record(Video(id: "a", title: "Cafe", channelTitle: "Chan"), at: Date(timeIntervalSince1970: 100))
        let other = LocalWatchHistoryStore(defaults: otherDefaults)
        other.record(Video(id: "a", title: "Cafe", channelTitle: "Chan"), at: Date(timeIntervalSince1970: 100))

        #expect(store.removeEntries(matching: "cafe", referenceDate: referenceDate, calendar: calendar) == 1)
        #expect(store.entries.isEmpty)
        #expect(ids(other.entries) == ["a"])
    }

    @Test("entry cap still applies after bulk delete and new records")
    func capPreservedAfterBulkDelete() {
        let fixture = makeStore()
        let store = fixture.store
        let defaults = fixture.defaults
        defer { defaults.removePersistentDomain(forName: fixture.suite) }

        // Seed through the batched import (one persist + one notification)
        // rather than hundreds of records, so this suite adds no
        // notification storm to parallel neighbours.
        func importBatch(prefix: String, count: Int) {
            let records = (0..<count).map { index in
                GoogleTakeoutWatchHistoryParser.Record(
                    videoId: "\(prefix)\(index)",
                    title: "Title \(index)",
                    channelTitle: "Chan",
                    watchedAt: Date(timeIntervalSince1970: TimeInterval(index)))
            }
            _ = store.importEntries(records)
        }

        importBatch(prefix: "v", count: LocalWatchHistoryStore.maxEntries + 5)
        #expect(store.entries.count == LocalWatchHistoryStore.maxEntries)
        #expect(
            store.removeEntries(matching: "", referenceDate: referenceDate, calendar: calendar)
                == LocalWatchHistoryStore.maxEntries)
        #expect(store.entries.isEmpty)

        importBatch(prefix: "w", count: LocalWatchHistoryStore.maxEntries + 5)
        #expect(store.entries.count == LocalWatchHistoryStore.maxEntries)
        #expect(store.entries.first?.video.id == "w\(LocalWatchHistoryStore.maxEntries + 4)")
    }
}
