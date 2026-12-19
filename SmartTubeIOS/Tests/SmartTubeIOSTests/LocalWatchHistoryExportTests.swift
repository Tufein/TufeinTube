import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

#if !os(tvOS)
import UniformTypeIdentifiers
#endif

// MARK: - LocalWatchHistoryExporter tests (W11 history-export)

private let exportNow = Date(timeIntervalSince1970: 1_700_000_000)  // 2023-11-14T22:13:20Z

private func utf8String(_ data: Data) -> String {
    String(bytes: data, encoding: .utf8) ?? ""
}

private func historyEntry(
    id: String,
    title: String,
    channelTitle: String = "Channel",
    channelId: String? = nil,
    watchedAt: Date,
    duration: TimeInterval? = nil,
    watchProgress: Double? = nil,
    isLive: Bool = false,
    isShort: Bool = false,
    thumbnailURL: URL? = nil
) -> LocalWatchHistoryEntry {
    LocalWatchHistoryEntry(
        video: Video(
            id: id,
            title: title,
            channelTitle: channelTitle,
            channelId: channelId,
            thumbnailURL: thumbnailURL,
            duration: duration,
            isLive: isLive,
            isShort: isShort,
            watchProgress: watchProgress),
        watchedAt: watchedAt)
}

@Suite("LocalWatchHistoryExporter JSON (W11)")
struct LocalWatchHistoryExporterJSONTests {

    @Test("JSON envelope is deterministic, newest-first with ISO8601 dates")
    func jsonEnvelopeOrderingAndDates() throws {
        let entries = [
            historyEntry(id: "old", title: "Old", watchedAt: Date(timeIntervalSince1970: 10)),
            historyEntry(id: "new", title: "New", watchedAt: Date(timeIntervalSince1970: 3661)),
            historyEntry(id: "tie-b", title: "Tie B", watchedAt: Date(timeIntervalSince1970: 60)),
            historyEntry(id: "tie-a", title: "Tie A", watchedAt: Date(timeIntervalSince1970: 60)),
        ]

        let data = try LocalWatchHistoryExporter.jsonData(entries: entries, exportedAt: exportNow)
        let document = try JSONDecoder().decode(LocalWatchHistoryExporter.Document.self, from: data)

        #expect(document.scope == "local-watch-history-only")
        #expect(document.count == 4)
        #expect(document.exportedAt == "2023-11-14T22:13:20.000Z")
        // Newest first; equal timestamps fall back to ascending video id.
        #expect(document.entries.map(\.videoId) == ["new", "tie-a", "tie-b", "old"])
        #expect(document.entries.first?.watchedAt == "1970-01-01T01:01:01.000Z")
        #expect(document.entries.last?.watchedAt == "1970-01-01T00:00:10.000Z")

        // Input order must not matter: a permuted input exports byte-identical JSON.
        let permuted = try LocalWatchHistoryExporter.jsonData(
            entries: Array(entries.reversed()), exportedAt: exportNow)
        #expect(permuted == data)
    }

    @Test("JSON omits absent optionals, carries present progress, and leaks no tokens")
    func jsonOptionalsAndTokenAllowlist() throws {
        var video = Video(
            id: "abc123",
            title: "Some Title",
            channelTitle: "Some Channel",
            channelId: "UC123",
            thumbnailURL: URL(string: "https://example.com/thumb.jpg"),
            duration: 61.5,
            isShort: true,
            watchProgress: 0.5)
        video.notInterestedToken = "secret-not-interested"
        video.dontLikeToken = "secret-dont-like"
        video.hideChannelToken = "secret-hide-channel"
        video.playlistId = "secret-playlist"
        let withProgress = LocalWatchHistoryEntry(video: video, watchedAt: Date(timeIntervalSince1970: 1))
        let bare = historyEntry(id: "bare", title: "Bare", watchedAt: Date(timeIntervalSince1970: 2))

        let data = try LocalWatchHistoryExporter.jsonData(
            entries: [withProgress, bare], exportedAt: exportNow)
        let raw = utf8String(data)
        for secret in ["secret-not-interested", "secret-dont-like", "secret-hide-channel", "secret-playlist"] {
            #expect(!raw.contains(secret), "Allowlisted export leaked token: \(secret)")
        }

        let document = try JSONDecoder().decode(LocalWatchHistoryExporter.Document.self, from: data)
        let rich = document.entries.first { $0.videoId == "abc123" }
        #expect(rich?.channelId == "UC123")
        #expect(rich?.durationSeconds == 61.5)
        #expect(rich?.watchProgress == 0.5)
        #expect(rich?.isShort == true)
        #expect(rich?.isLive == false)
        #expect(rich?.thumbnailURL == "https://example.com/thumb.jpg")
        #expect(rich?.url == "https://www.youtube.com/watch?v=abc123")

        // Slim stored entries carry no progress/channel/duration: drop, don't invent.
        let slim = document.entries.first { $0.videoId == "bare" }
        #expect(slim?.channelId == nil)
        #expect(slim?.durationSeconds == nil)
        #expect(slim?.watchProgress == nil)
        #expect(slim?.thumbnailURL == nil)
        #expect(!raw.contains("\"watchProgress\" : null"))
        #expect(!raw.contains("null"))
    }

    @Test("JSON empty history still yields a valid envelope")
    func jsonEmpty() throws {
        let data = try LocalWatchHistoryExporter.jsonData(entries: [], exportedAt: exportNow)
        let document = try JSONDecoder().decode(LocalWatchHistoryExporter.Document.self, from: data)
        #expect(document.count == document.entries.count)
        #expect(document.entries.isEmpty)
        #expect(document.scope == LocalWatchHistoryExporter.exportScope)
    }

    @Test("JSON preserves unicode titles verbatim")
    func jsonUnicode() throws {
        let title = "Café — 日本語 🎬"
        let data = try LocalWatchHistoryExporter.jsonData(
            entries: [historyEntry(id: "u1", title: title, watchedAt: Date(timeIntervalSince1970: 1))],
            exportedAt: exportNow)
        #expect(utf8String(data).contains(title))
        let document = try JSONDecoder().decode(LocalWatchHistoryExporter.Document.self, from: data)
        #expect(document.entries.first?.title == title)
    }
}

@Suite("LocalWatchHistoryExporter CSV (W11)")
struct LocalWatchHistoryExporterCSVTests {

    @Test("CSV header, ordering and field values")
    func csvHeaderOrderingValues() {
        let entries = [
            historyEntry(id: "old", title: "Old", watchedAt: Date(timeIntervalSince1970: 10)),
            historyEntry(
                id: "new", title: "New", channelTitle: "Chan", channelId: "UC1",
                watchedAt: Date(timeIntervalSince1970: 3661), duration: 61.5, watchProgress: 0.25,
                isLive: true,
                thumbnailURL: URL(string: "https://example.com/t.jpg")),
        ]

        let csv = LocalWatchHistoryExporter.csvString(entries: entries)
        #expect(csv.hasSuffix("\r\n"))
        let rows = csv.components(separatedBy: "\r\n")
        #expect(rows.first == LocalWatchHistoryExporter.csvHeader)
        #expect(
            rows.first
                == "video_id,title,channel_title,channel_id,watched_at,duration_seconds,watch_progress,is_live,is_short,thumbnail_url,url"
        )
        #expect(rows.count == 4)  // header + 2 rows + trailing empty after CRLF
        #expect(
            rows[1]
                == "new,New,Chan,UC1,1970-01-01T01:01:01.000Z,61.5,0.25,true,false,https://example.com/t.jpg,https://www.youtube.com/watch?v=new"
        )
        // Absent optionals are empty fields; booleans render as true/false.
        #expect(
            rows[2]
                == "old,Old,Channel,,1970-01-01T00:00:10.000Z,,,false,false,,https://www.youtube.com/watch?v=old")
    }

    @Test("CSV RFC-4180 quoting: commas, quotes, newlines and edge whitespace")
    func csvQuoting() {
        let entry = historyEntry(
            id: "q1",
            title: "He said \"Hi, there\"\nSecond line",
            channelTitle: " Leading",
            watchedAt: Date(timeIntervalSince1970: 1))
        let csv = LocalWatchHistoryExporter.csvString(entries: [entry])
        #expect(
            csv.contains("\"He said \"\"Hi, there\"\"\nSecond line\""))
        #expect(csv.contains("\" Leading\""))
        #expect(LocalWatchHistoryExporter.csvField("plain") == "plain")
        #expect(LocalWatchHistoryExporter.csvField("a,b") == "\"a,b\"")
        #expect(LocalWatchHistoryExporter.csvField("a\"b") == "\"a\"\"b\"")
        #expect(LocalWatchHistoryExporter.csvField("a\rb") == "\"a\rb\"")
        #expect(LocalWatchHistoryExporter.csvField("trailing ") == "\"trailing \"")
        #expect(LocalWatchHistoryExporter.csvField("").isEmpty)
    }

    @Test("CSV empty history is header-only and unicode is preserved")
    func csvEmptyAndUnicode() {
        #expect(
            LocalWatchHistoryExporter.csvString(entries: [])
                == LocalWatchHistoryExporter.csvHeader + "\r\n")
        let csv = LocalWatchHistoryExporter.csvString(
            entries: [
                historyEntry(
                    id: "u1", title: "Café — 日本語 🎬", watchedAt: Date(timeIntervalSince1970: 1))
            ])
        #expect(csv.contains("Café — 日本語 🎬"))
    }
}

// MARK: - Store snapshot tests

@MainActor
@Suite("LocalWatchHistoryStore export snapshot (W11)")
struct LocalWatchHistoryExportStoreTests {

    private func makeDefaults() -> (defaults: UserDefaults, suite: String) {
        let suite = "LocalWatchHistoryExportTests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("Could not create isolated UserDefaults suite")
            return (defaults: .standard, suite: suite)
        }
        return (defaults: defaults, suite: suite)
    }

    @Test("exportSnapshot sorts by watchedAt, not insertion order, and exporters reuse it")
    func snapshotSorting() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LocalWatchHistoryStore(defaults: defaults)

        // Recorded in this order, but `b` carries the older timestamp.
        store.record(Video(id: "a", title: "A", channelTitle: "Chan"), at: Date(timeIntervalSince1970: 200))
        store.record(Video(id: "b", title: "B", channelTitle: "Chan"), at: Date(timeIntervalSince1970: 100))
        #expect(store.entries.map(\.video.id) == ["b", "a"])  // store keeps most-recently-recorded first
        #expect(store.exportSnapshot().map(\.video.id) == ["a", "b"])

        let json = try store.exportJSON(exportedAt: exportNow)
        let document = try JSONDecoder().decode(LocalWatchHistoryExporter.Document.self, from: json)
        #expect(document.entries.map(\.videoId) == ["a", "b"])
        #expect(document.entries.first?.watchedAt == "1970-01-01T00:03:20.000Z")

        let csvRows = store.exportCSV().components(separatedBy: "\r\n")
        #expect(csvRows[1].hasPrefix("a,"))
        #expect(csvRows[2].hasPrefix("b,"))
    }

    @Test("empty store exports an empty snapshot in both formats")
    func emptySnapshot() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LocalWatchHistoryStore(defaults: defaults)
        #expect(store.exportSnapshot().isEmpty)
        let document = try JSONDecoder().decode(
            LocalWatchHistoryExporter.Document.self, from: store.exportJSON(exportedAt: exportNow))
        #expect(document.count == document.entries.count)
        #expect(document.entries.isEmpty)
        #expect(store.exportCSV() == LocalWatchHistoryExporter.csvHeader + "\r\n")
    }
}

// MARK: - DiagnosticsService bridge / document tests

@MainActor
@Suite("Diagnostics watch-history export bridge (W11)")
struct DiagnosticsWatchHistoryExportTests {

    @Test("service bridge returns the Core builder payloads for both formats")
    func serviceBridgePayloads() throws {
        let service = DiagnosticsService()
        let entries = [
            historyEntry(id: "x1", title: "Title", watchedAt: Date(timeIntervalSince1970: 5))
        ]

        let json = try service.watchHistoryExportData(
            format: .json, entries: entries, exportedAt: exportNow)
        let expectedJSON = try LocalWatchHistoryExporter.jsonData(
            entries: entries, exportedAt: exportNow)
        #expect(json == expectedJSON)

        let csv = try service.watchHistoryExportData(format: .csv, entries: entries)
        #expect(utf8String(csv) == LocalWatchHistoryExporter.csvString(entries: entries))
        #expect(WatchHistoryExportFormat.allCases == [.json, .csv])
        #expect(WatchHistoryExportFormat.json.defaultFilename == "TufeinTube-Watch-History")
        #expect(WatchHistoryExportFormat.csv.defaultFilename == "TufeinTube-Watch-History")
    }

    #if !os(tvOS)
    @Test("export document carries bytes and maps formats to content types")
    func exportDocument() {
        let data = Data("hello".utf8)
        let document = WatchHistoryExportDocument(data: data)
        #expect(document.data == data)
        #expect(WatchHistoryExportDocument.readableContentTypes.contains(UTType.json))
        #expect(WatchHistoryExportFormat.json.contentType == UTType.json)
        let csvType = WatchHistoryExportFormat.csv.contentType
        #expect(csvType.identifier == "public.comma-separated-values-text")
        #expect(WatchHistoryExportDocument.readableContentTypes.contains(csvType))
        // `fileWrapper(configuration:)` mirrors SettingsExportDocument exactly;
        // its WriteConfiguration has no public initializer to drive it in a test.
    }
    #endif
}
