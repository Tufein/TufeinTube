import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - GoogleTakeoutWatchHistoryParser tests (V2 history-import)

@Suite("GoogleTakeoutWatchHistoryParser (V2)")
struct GoogleTakeoutWatchHistoryParserTests {

    /// Realistic Takeout sample: a normal fractional-seconds entry, a
    /// no-fraction entry without the "Watched " prefix, a subtitles-less
    /// entry, a Shorts entry, and entries that must be skipped (search row
    /// without titleUrl, channel URL, empty `v=`, bad date, non-object).
    private let takeoutJSON = """
        [
          {
            "header": "YouTube",
            "title": "Watched Rick Astley - Never Gonna Give You Up",
            "titleUrl": "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
            "subtitles": [
              { "name": "Rick Astley", "url": "https://www.youtube.com/channel/UCuAXFkgswL7iDQ6C9QZ_FmA" }
            ],
            "time": "2024-01-15T12:34:56.000Z",
            "products": ["YouTube"],
            "activityControls": ["YouTube watch history"]
          },
          {
            "header": "YouTube",
            "title": "Plain Title Without Prefix",
            "titleUrl": "https://www.youtube.com/watch?v=abc123XYZ-_&t=42s",
            "subtitles": [
              { "name": "Some Channel", "url": "https://www.youtube.com/@SomeChannel" }
            ],
            "time": "2024-01-16T08:00:00Z",
            "products": ["YouTube"]
          },
          {
            "header": "YouTube",
            "title": "Watched No Subtitles Video",
            "titleUrl": "https://www.youtube.com/watch?v=noSub123456",
            "time": "2024-01-17T09:30:00.123Z",
            "products": ["YouTube"]
          },
          {
            "header": "YouTube",
            "title": "Watched A Short",
            "titleUrl": "https://www.youtube.com/shorts/short12345",
            "subtitles": [
              { "name": "Shorts Channel", "url": "https://www.youtube.com/c/ShortsChannel" }
            ],
            "time": "2024-01-18T10:00:00.000Z",
            "products": ["YouTube"]
          },
          {
            "header": "YouTube",
            "title": "Searched for cats",
            "time": "2024-01-18T11:00:00.000Z",
            "products": ["YouTube"]
          },
          {
            "header": "YouTube",
            "title": "Watched Channel Page",
            "titleUrl": "https://www.youtube.com/channel/UCuAXFkgswL7iDQ6C9QZ_FmA",
            "time": "2024-01-18T12:00:00.000Z"
          },
          {
            "header": "YouTube",
            "title": "Watched Empty Video Param",
            "titleUrl": "https://www.youtube.com/watch?v=",
            "time": "2024-01-18T13:00:00.000Z"
          },
          {
            "header": "YouTube",
            "title": "Watched Bad Date",
            "titleUrl": "https://www.youtube.com/watch?v=badDate1234",
            "time": "not-a-date"
          },
          "just a string, not an object"
        ]
        """

    @Test("parses a realistic Takeout file, skipping non-watch entries")
    func realisticTakeoutFixture() throws {
        let result = try GoogleTakeoutWatchHistoryParser.parse(data: Data(takeoutJSON.utf8))

        #expect(result.skippedInvalid == 5)
        #expect(result.records.count == 4)

        let first = result.records[0]
        #expect(first.videoId == "dQw4w9WgXcQ")
        #expect(first.title == "Rick Astley - Never Gonna Give You Up")
        #expect(first.channelTitle == "Rick Astley")
        #expect(first.channelId == "UCuAXFkgswL7iDQ6C9QZ_FmA")
        #expect(first.watchedAt == Date(timeIntervalSince1970: 1_705_322_096))
        #expect(first.isShort == false)

        // No "Watched " prefix to strip; @handle URL yields no channel id;
        // date without fractional seconds still parses; extra query params ok.
        let second = result.records[1]
        #expect(second.videoId == "abc123XYZ-_")
        #expect(second.title == "Plain Title Without Prefix")
        #expect(second.channelTitle == "Some Channel")
        #expect(second.channelId == nil)
        #expect(second.watchedAt == Date(timeIntervalSince1970: 1_705_392_000))

        // Absent subtitles: empty channel title, nil channel id.
        let third = result.records[2]
        #expect(third.videoId == "noSub123456")
        #expect(third.title == "No Subtitles Video")
        #expect(third.channelTitle.isEmpty)
        #expect(third.channelId == nil)

        // Shorts URL: id extracted, flagged short, /c/ URL has no channel id.
        let fourth = result.records[3]
        #expect(fourth.videoId == "short12345")
        #expect(fourth.title == "A Short")
        #expect(fourth.channelTitle == "Shorts Channel")
        #expect(fourth.channelId == nil)
        #expect(fourth.isShort == true)
    }

    @Test("'Watched ' prefix is stripped once, only when present")
    func watchedPrefixHandling() throws {
        let json = """
            [
              { "title": "Watched Once Only", "titleUrl": "https://www.youtube.com/watch?v=once1234567", "time": "2024-01-15T00:00:00.000Z" },
              { "title": "Watched Watched Twice", "titleUrl": "https://www.youtube.com/watch?v=twice123456", "time": "2024-01-15T00:00:00.000Z" },
              { "title": "Watchedness Matters", "titleUrl": "https://www.youtube.com/watch?v=ness1234567", "time": "2024-01-15T00:00:00.000Z" }
            ]
            """
        let result = try GoogleTakeoutWatchHistoryParser.parse(data: Data(json.utf8))
        #expect(result.records.map(\.title) == ["Once Only", "Watched Twice", "Watchedness Matters"])
        #expect(result.skippedInvalid == 0)
    }

    @Test("empty array parses to no records and no invalid entries")
    func emptyArray() throws {
        let result = try GoogleTakeoutWatchHistoryParser.parse(data: Data("[]".utf8))
        #expect(result.records.isEmpty)
        #expect(result.skippedInvalid == 0)
    }

    @Test("malformed JSON throws and non-array top level throws")
    func malformedDocumentsThrow() {
        do {
            _ = try GoogleTakeoutWatchHistoryParser.parse(data: Data("not json".utf8))
            #expect(Bool(false), "expected malformedJSON throw")
        } catch let error as GoogleTakeoutWatchHistoryParser.ParseError {
            #expect(error == .malformedJSON)
        } catch {
            #expect(Bool(false), "unexpected error type: \(error)")
        }

        do {
            _ = try GoogleTakeoutWatchHistoryParser.parse(data: Data("{}".utf8))
            #expect(Bool(false), "expected topLevelNotArray throw")
        } catch let error as GoogleTakeoutWatchHistoryParser.ParseError {
            #expect(error == .topLevelNotArray)
        } catch {
            #expect(Bool(false), "unexpected error type: \(error)")
        }
    }
}

// MARK: - LocalWatchHistoryStore import merge tests (V2)

@MainActor
@Suite("LocalWatchHistoryStore Takeout import (V2)")
struct LocalWatchHistoryStoreTakeoutImportTests {

    private func makeDefaults() -> (defaults: UserDefaults, suite: String) {
        let suite = "TakeoutImportTests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("Could not create isolated UserDefaults suite")
            return (defaults: .standard, suite: suite)
        }
        return (defaults: defaults, suite: suite)
    }

    private func record(
        _ id: String,
        title: String,
        channelTitle: String = "Channel",
        channelId: String? = "UC1",
        at seconds: TimeInterval
    ) -> GoogleTakeoutWatchHistoryParser.Record {
        GoogleTakeoutWatchHistoryParser.Record(
            videoId: id,
            title: title,
            channelTitle: channelTitle,
            channelId: channelId,
            watchedAt: Date(timeIntervalSince1970: seconds))
    }

    @Test("imports new entries newest-first, persists, and derives thumbnails")
    func importsNewEntries() {
        let (defaults, suite) = makeDefaults()
        let store = LocalWatchHistoryStore(defaults: defaults)
        defer { defaults.removePersistentDomain(forName: suite) }

        let result = store.import(entries: [
            record("old1", title: "Older", at: 100),
            record("new1", title: "Newer", at: 300),
            record("mid1", title: "Middle", at: 200),
        ])
        #expect(result.imported == 3)
        #expect(result.skippedDuplicates == 0)
        #expect(result.skippedInvalid == 0)
        #expect(result.historyRecordingSuppressed == false)
        #expect(store.entries.map(\.video.id) == ["new1", "mid1", "old1"])
        #expect(store.entries.first?.video.thumbnailURL?.absoluteString == "https://i.ytimg.com/vi/new1/hqdefault.jpg")
        #expect(LocalWatchHistoryStore(defaults: defaults).entries.map(\.video.id) == ["new1", "mid1", "old1"])
    }

    @Test("batch duplicates keep the newest watch")
    func batchDuplicatesKeepNewest() {
        let (defaults, suite) = makeDefaults()
        let store = LocalWatchHistoryStore(defaults: defaults)
        defer { defaults.removePersistentDomain(forName: suite) }

        let result = store.import(entries: [
            record("dup1", title: "First Watch", at: 100),
            record("dup1", title: "Later Watch", at: 500),
            record("dup1", title: "Middle Watch", at: 300),
        ])
        #expect(result.imported == 1)
        #expect(result.skippedDuplicates == 2)
        #expect(store.entries.count == 1)
        #expect(store.entries.first?.video.title == "Later Watch")
        #expect(store.entries.first?.watchedAt == Date(timeIntervalSince1970: 500))
    }

    @Test("already-stored videos at newer/equal/within-tolerance times are duplicates")
    func existingNewerOrToleranceIsDuplicate() {
        let (defaults, suite) = makeDefaults()
        let store = LocalWatchHistoryStore(defaults: defaults)
        defer { defaults.removePersistentDomain(forName: suite) }
        store.record(Video(id: "v1", title: "Stored", channelTitle: "Chan"), at: Date(timeIntervalSince1970: 1_000))

        // 30s newer is within the 60s tolerance: duplicate, store unchanged.
        let withinTolerance = store.import(entries: [record("v1", title: "Twin", at: 1_030)])
        #expect(withinTolerance.imported == 0)
        #expect(withinTolerance.skippedDuplicates == 1)
        #expect(store.entries.first?.video.title == "Stored")
        #expect(store.entries.first?.watchedAt == Date(timeIntervalSince1970: 1_000))

        // Strictly older incoming watch: also a duplicate.
        let older = store.import(entries: [record("v1", title: "Older", at: 500)])
        #expect(older.imported == 0)
        #expect(older.skippedDuplicates == 1)
        #expect(store.entries.first?.watchedAt == Date(timeIntervalSince1970: 1_000))
    }

    @Test("a strictly newer watch beyond tolerance replaces the stored entry")
    func newerWatchReplacesEntry() {
        let (defaults, suite) = makeDefaults()
        let store = LocalWatchHistoryStore(defaults: defaults)
        defer { defaults.removePersistentDomain(forName: suite) }
        store.record(
            Video(id: "v1", title: "Stored", channelTitle: "Chan", channelId: "UCold"),
            at: Date(timeIntervalSince1970: 1_000))

        let result = store.importEntries([
            record("v1", title: "Rewatched", channelTitle: "New Chan", channelId: "UCnew", at: 2_000)
        ])
        #expect(result.imported == 1)
        #expect(result.skippedDuplicates == 0)
        #expect(store.entries.count == 1)
        #expect(store.entries.first?.video.title == "Rewatched")
        #expect(store.entries.first?.video.channelTitle == "New Chan")
        #expect(store.entries.first?.video.channelId == "UCnew")
        #expect(store.entries.first?.watchedAt == Date(timeIntervalSince1970: 2_000))
    }

    @Test("manual blank records count as invalid alongside parser-invalid counts")
    func invalidManualRecordsCounted() {
        let (defaults, suite) = makeDefaults()
        let store = LocalWatchHistoryStore(defaults: defaults)
        defer { defaults.removePersistentDomain(forName: suite) }

        let result = store.import(
            entries: [
                record("", title: "No Id", at: 100),
                record("good1", title: "Good", at: 100),
            ],
            skippedInvalid: 2)
        #expect(result.imported == 1)
        #expect(result.skippedInvalid == 3)
        #expect(store.entries.map(\.video.id) == ["good1"])
    }

    @Test("import still runs while history recording is suppressed, and flags it")
    func importWhileSuppressedStillImports() {
        let (defaults, suite) = makeDefaults()
        let store = LocalWatchHistoryStore(defaults: defaults)
        defer { defaults.removePersistentDomain(forName: suite) }

        let result = store.import(
            entries: [record("s1", title: "While Paused", at: 100)],
            historyRecordingSuppressed: true)
        #expect(result.imported == 1)
        #expect(result.historyRecordingSuppressed == true)
        #expect(store.entries.map(\.video.id) == ["s1"])
    }

    @Test("Takeout data import parses then merges; invalid entries are counted")
    func importTakeoutDataEndToEnd() throws {
        let (defaults, suite) = makeDefaults()
        let store = LocalWatchHistoryStore(defaults: defaults)
        defer { defaults.removePersistentDomain(forName: suite) }
        let json = """
            [
              { "title": "Watched Alpha", "titleUrl": "https://www.youtube.com/watch?v=alpha123456",
                "subtitles": [{ "name": "Alpha Chan", "url": "https://www.youtube.com/channel/UCAlpha" }],
                "time": "2024-02-01T00:00:00.000Z" },
              { "title": "Searched for something", "time": "2024-02-01T01:00:00.000Z" }
            ]
            """

        let result = try store.importTakeoutData(Data(json.utf8))
        #expect(result.imported == 1)
        #expect(result.skippedInvalid == 1)
        #expect(store.entries.first?.video.id == "alpha123456")
        #expect(store.entries.first?.video.title == "Alpha")
        #expect(store.entries.first?.video.channelId == "UCAlpha")
    }

    @Test("invalid JSON throws and leaves the store completely unchanged")
    func invalidJSONNoMutation() {
        let (defaults, suite) = makeDefaults()
        let store = LocalWatchHistoryStore(defaults: defaults)
        defer { defaults.removePersistentDomain(forName: suite) }
        store.record(Video(id: "keep", title: "Keep Me", channelTitle: "Chan"), at: Date(timeIntervalSince1970: 42))
        let before = store.entries

        do {
            _ = try store.importTakeoutData(Data("this is not json".utf8))
            #expect(Bool(false), "expected importTakeoutData to throw")
        } catch {
            // Expected: malformed JSON.
        }
        #expect(store.entries == before)
        #expect(LocalWatchHistoryStore(defaults: defaults).entries == before)
    }

    @Test("empty array imports nothing and changes nothing")
    func emptyArrayNoChange() throws {
        let (defaults, suite) = makeDefaults()
        let store = LocalWatchHistoryStore(defaults: defaults)
        defer { defaults.removePersistentDomain(forName: suite) }
        store.record(Video(id: "keep", title: "Keep Me", channelTitle: "Chan"), at: Date(timeIntervalSince1970: 42))
        let before = store.entries

        let result = try store.importTakeoutData(Data("[]".utf8))
        #expect(result.imported == 0)
        #expect(result.skippedDuplicates == 0)
        #expect(result.skippedInvalid == 0)
        #expect(store.entries == before)
    }

    @Test("merged history is capped at maxEntries keeping the newest")
    func importCappedAtMaxEntries() {
        let (defaults, suite) = makeDefaults()
        let store = LocalWatchHistoryStore(defaults: defaults)
        defer { defaults.removePersistentDomain(forName: suite) }
        let records = (0..<(LocalWatchHistoryStore.maxEntries + 5)).map { index in
            record("cap\(index)", title: "T\(index)", at: TimeInterval(index))
        }
        _ = store.import(entries: records)
        #expect(store.entries.count == LocalWatchHistoryStore.maxEntries)
        #expect(store.entries.first?.video.id == "cap\(LocalWatchHistoryStore.maxEntries + 4)")
        #expect(!store.entries.contains { $0.video.id == "cap0" })
    }
}

// MARK: - DiagnosticsService import bridge tests (V2)

@MainActor
@Suite("Diagnostics watch-history import bridge (V2)")
struct DiagnosticsWatchHistoryImportTests {

    private func makeDefaults() -> (defaults: UserDefaults, suite: String) {
        let suite = "TakeoutBridgeTests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("Could not create isolated UserDefaults suite")
            return (defaults: .standard, suite: suite)
        }
        return (defaults: defaults, suite: suite)
    }

    @Test("bridge imports into an injected store and surfaces suppression")
    func bridgeImportsIntoInjectedStore() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let historyStore = LocalWatchHistoryStore(defaults: defaults)
        let service = DiagnosticsService()

        let json = """
            [
              { "title": "Watched Bridge Video", "titleUrl": "https://www.youtube.com/watch?v=bridge12345",
                "time": "2024-03-01T00:00:00.000Z" }
            ]
            """
        let result = try service.importWatchHistory(
            data: Data(json.utf8),
            into: historyStore,
            historyRecordingSuppressed: true)
        #expect(result.imported == 1)
        #expect(result.historyRecordingSuppressed == true)
        #expect(historyStore.entries.first?.video.id == "bridge12345")
        #expect(historyStore.entries.first?.video.title == "Bridge Video")
    }

    @Test("bridge throws on invalid JSON without mutating the store")
    func bridgeInvalidJSONNoMutation() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let historyStore = LocalWatchHistoryStore(defaults: defaults)
        historyStore.record(Video(id: "keep", title: "Keep", channelTitle: "Chan"))
        let before = historyStore.entries
        let service = DiagnosticsService()

        do {
            _ = try service.importWatchHistory(
                data: Data("garbage".utf8),
                into: historyStore,
                historyRecordingSuppressed: false)
            #expect(Bool(false), "expected bridge to throw")
        } catch {
            // Expected: malformed JSON.
        }
        #expect(historyStore.entries == before)
    }
}
