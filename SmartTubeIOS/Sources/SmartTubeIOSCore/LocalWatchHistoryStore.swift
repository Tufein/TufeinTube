import Foundation
import Observation

// MARK: - LocalWatchHistoryStore (#150, task #346)
//
// SmartTube's sign-in (Google device-code flow) yields no YouTube *web* session cookies, so
// YouTube doesn't reliably credit playback to the account's real history even with the
// account-bound tracking added in PR #152 (see task #293 for alternatives). So the app also
// keeps its own on-device history: every video that starts playing (outside Incognito, with
// Watch History enabled) is recorded here and shown at the top of the History tab.
// Nothing here talks to YouTube.

public struct LocalWatchHistoryEntry: Codable, Equatable, Sendable {
    public let video: Video
    public let watchedAt: Date

    public init(video: Video, watchedAt: Date) {
        self.video = video
        self.watchedAt = watchedAt
    }
}

// MARK: - LocalWatchHistoryExporter (W11 history-export)
//
// Pure, Foundation-only builder for exporting the *local* watch history
// (the entries kept on-device by `LocalWatchHistoryStore`). This is NOT the
// signed-in account's server-side YouTube watch history: no network access
// happens here and server history is never included.
//
// Privacy: the export uses an allowlist of fields (below) taken from the
// history entry itself. Per-fetch state on `Video` (feed-feedback tokens,
// playlist tokens, DeArrow overrides, local file URLs, …) is never copied
// into an export entry, and no account tokens or credentials are present:
// `LocalWatchHistoryStore.record` already persists only slim display fields.
// Building an export must only happen on an explicit user action (the
// Diagnostics export buttons); there is deliberately no analytics/event here.

public enum LocalWatchHistoryExporter {

    /// Value of the JSON envelope's `scope` field.
    public static let exportScope = "local-watch-history-only"

    /// One allowlisted export row. Optional fields are omitted from JSON
    /// when absent (e.g. `channelId` nil, or `watchProgress` — the slim
    /// stored entries normally carry no progress, so it stays absent
    /// rather than being invented as 0).
    public struct Entry: Codable, Equatable, Sendable {
        public let videoId: String
        public let title: String
        public let channelTitle: String
        public let channelId: String?
        public let watchedAt: String
        public let durationSeconds: Double?
        public let watchProgress: Double?
        public let isLive: Bool
        public let isShort: Bool
        public let thumbnailURL: String?
        /// Derived from `videoId` (`https://www.youtube.com/watch?v=<id>`),
        /// not stored on the entry.
        public let url: String
    }

    /// JSON envelope: `{ exportedAt, scope, count, entries }`.
    public struct Document: Codable, Equatable, Sendable {
        public let exportedAt: String
        public let scope: String
        public let count: Int
        public let entries: [Entry]
    }

    /// Deterministic ordering: newest `watchedAt` first, then video id
    /// ascending (title/channel as further tie-breakers) so the same set
    /// of entries always exports in the same order.
    public static func sorted(_ entries: [LocalWatchHistoryEntry]) -> [LocalWatchHistoryEntry] {
        entries.sorted { lhs, rhs in
            if lhs.watchedAt != rhs.watchedAt { return lhs.watchedAt > rhs.watchedAt }
            if lhs.video.id != rhs.video.id { return lhs.video.id < rhs.video.id }
            if lhs.video.title != rhs.video.title { return lhs.video.title < rhs.video.title }
            return lhs.video.channelTitle < rhs.video.channelTitle
        }
    }

    public static func document(
        entries: [LocalWatchHistoryEntry],
        exportedAt: Date
    ) -> Document {
        let ordered = sorted(entries)
        return Document(
            exportedAt: iso8601String(exportedAt),
            scope: exportScope,
            count: ordered.count,
            entries: ordered.map(entry(from:)))
    }

    /// Deterministic JSON: sorted keys, pretty-printed, ISO-8601 dates.
    public static func jsonData(
        entries: [LocalWatchHistoryEntry],
        exportedAt: Date
    ) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(document(entries: entries, exportedAt: exportedAt))
    }

    /// RFC-4180 CSV: header row plus one row per entry, CRLF line endings,
    /// fields quoted when they contain a comma, quote, CR/LF or edge
    /// whitespace, embedded quotes doubled. Absent optionals are empty
    /// fields. Empty input yields the header row only.
    public static func csvString(entries: [LocalWatchHistoryEntry]) -> String {
        var lines: [String] = [csvHeader]
        for entry in sorted(entries).map(entry(from:)) {
            lines.append(
                [
                    entry.videoId,
                    entry.title,
                    entry.channelTitle,
                    entry.channelId ?? "",
                    entry.watchedAt,
                    entry.durationSeconds.map(csvNumber) ?? "",
                    entry.watchProgress.map(csvNumber) ?? "",
                    entry.isLive ? "true" : "false",
                    entry.isShort ? "true" : "false",
                    entry.thumbnailURL ?? "",
                    entry.url,
                ].map(csvField).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    public static let csvHeader =
        "video_id,title,channel_title,channel_id,watched_at,duration_seconds,watch_progress,is_live,is_short,thumbnail_url,url"

    /// Locale-independent number rendering (always a `.` decimal separator).
    static func csvNumber(_ value: Double) -> String {
        value.description
    }

    static func csvField(_ field: String) -> String {
        let needsQuoting =
            field.contains(",") || field.contains("\"") || field.contains("\n")
            || field.contains("\r")
            || field.first?.isWhitespace == true || field.last?.isWhitespace == true
        guard needsQuoting else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func iso8601String(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private static func entry(from local: LocalWatchHistoryEntry) -> Entry {
        let video = local.video
        return Entry(
            videoId: video.id,
            title: video.title,
            channelTitle: video.channelTitle,
            channelId: video.channelId,
            watchedAt: iso8601String(local.watchedAt),
            durationSeconds: video.duration,
            watchProgress: video.watchProgress,
            isLive: video.isLive,
            isShort: video.isShort,
            thumbnailURL: video.thumbnailURL?.absoluteString,
            url: video.shareURL?.absoluteString ?? "https://www.youtube.com/watch?v=\(video.id)")
    }
}

// MARK: - GoogleTakeoutWatchHistoryParser (V2 history-import)
//
// Pure, Foundation-only parser for a Google Takeout `watch-history.json`
// export. Takeout yields a JSON array of activity objects, e.g.:
//
//     {
//       "header": "YouTube",
//       "title": "Watched Some Video Title",
//       "titleUrl": "https://www.youtube.com/watch?v=<video-id>",
//       "subtitles": [{ "name": "Channel Name",
//                       "url": "https://www.youtube.com/channel/UC..." }],
//       "time": "2024-01-15T12:34:56.000Z",
//       "products": ["YouTube"],
//       "activityControls": ["YouTube watch history"]
//     }
//
// The parser is deliberately tolerant because real exports also contain
// search/activity rows and deleted-video rows: any element that is not an
// object with a parseable video URL, a non-empty title and a parseable
// ISO-8601 `time` is skipped (counted in `skippedInvalid`) instead of
// failing the whole file. Only a malformed-JSON document or a non-array
// top level throws — callers parse fully before mutating any store, so a
// throw leaves existing history untouched.

public enum GoogleTakeoutWatchHistoryParser {

    /// One normalized watch-history record, ready to merge into
    /// `LocalWatchHistoryStore`.
    public struct Record: Equatable, Sendable {
        public let videoId: String
        /// Title with a leading `"Watched "` prefix removed (only when that
        /// exact prefix is present, and only once).
        public let title: String
        /// `subtitles[0].name`, or `""` when subtitles are absent/empty.
        public let channelTitle: String
        /// Channel id segment of `subtitles[0].url` when it is a
        /// `/channel/<id>` URL; `nil` for `@handle`/`/c/`/`/user/` URLs or
        /// when subtitles are absent.
        public let channelId: String?
        public let watchedAt: Date
        /// `true` when `titleUrl` was a `/shorts/<id>` URL.
        public let isShort: Bool

        public init(
            videoId: String,
            title: String,
            channelTitle: String,
            channelId: String? = nil,
            watchedAt: Date,
            isShort: Bool = false
        ) {
            self.videoId = videoId
            self.title = title
            self.channelTitle = channelTitle
            self.channelId = channelId
            self.watchedAt = watchedAt
            self.isShort = isShort
        }
    }

    public struct ParseResult: Equatable, Sendable {
        /// Valid records in the order they appear in the file.
        public let records: [Record]
        /// Elements skipped because they were not usable watch entries
        /// (non-object, no video id in `titleUrl`, missing/blank title, or
        /// missing/unparseable `time`).
        public let skippedInvalid: Int

        public init(records: [Record], skippedInvalid: Int) {
            self.records = records
            self.skippedInvalid = skippedInvalid
        }
    }

    public enum ParseError: Error, Equatable, Sendable {
        case malformedJSON
        case topLevelNotArray
    }

    /// Parses Takeout `watch-history.json` bytes. Throws only when the
    /// document is not a JSON array at all; per-entry problems are counted
    /// in `ParseResult.skippedInvalid`.
    public static func parse(data: Data) throws -> ParseResult {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw ParseError.malformedJSON
        }
        guard let array = object as? [Any] else {
            throw ParseError.topLevelNotArray
        }
        var records: [Record] = []
        records.reserveCapacity(array.count)
        var skippedInvalid = 0
        for element in array {
            guard let dictionary = element as? [String: Any],
                let record = record(from: dictionary)
            else {
                skippedInvalid += 1
                continue
            }
            records.append(record)
        }
        return ParseResult(records: records, skippedInvalid: skippedInvalid)
    }

    private static func record(from dictionary: [String: Any]) -> Record? {
        guard let titleURLString = dictionary["titleUrl"] as? String,
            let videoID = videoID(fromTitleURL: titleURLString),
            let rawTitle = dictionary["title"] as? String,
            let timeString = dictionary["time"] as? String,
            let watchedAt = parsedDate(timeString)
        else { return nil }

        let title = cleanedTitle(rawTitle)
        guard !title.isEmpty else { return nil }

        var channelTitle = ""
        var channelId: String?
        if let subtitles = dictionary["subtitles"] as? [Any],
            let first = subtitles.first as? [String: Any]
        {
            if let name = first["name"] as? String {
                channelTitle = name.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let urlString = first["url"] as? String {
                channelId = channelID(fromSubtitlesURL: urlString)
            }
        }

        return Record(
            videoId: videoID,
            title: title,
            channelTitle: channelTitle,
            channelId: channelId,
            watchedAt: watchedAt,
            isShort: isShortsURL(titleURLString))
    }

    /// Strips a single leading `"Watched "` prefix (exact, case-sensitive)
    /// from a Takeout title; any other title is returned trimmed but
    /// otherwise unchanged.
    static func cleanedTitle(_ rawTitle: String) -> String {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutPrefix =
            trimmed.hasPrefix("Watched ")
            ? String(trimmed.dropFirst("Watched ".count))
            : trimmed
        return withoutPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Extracts the video id from a Takeout `titleUrl`. Supports
    /// `watch?v=<id>` (any YouTube host), `/shorts/<id>` and `youtu.be/<id>`;
    /// every other URL (search, channel, feed, …) yields `nil`.
    static func videoID(fromTitleURL urlString: String) -> String? {
        guard let url = URL(string: urlString) else { return nil }
        let components = url.pathComponents
        if url.host == "youtu.be", components.count > 1 {
            let id = components[1]
            return id.isEmpty ? nil : id
        }
        if let shortsIndex = components.firstIndex(of: "shorts"),
            shortsIndex + 1 < components.count
        {
            let id = components[shortsIndex + 1]
            return id.isEmpty ? nil : id
        }
        guard let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else { return nil }
        for item in queryItems where item.name == "v" {
            let value = (item.value ?? "").trimmingCharacters(in: .whitespaces)
            if !value.isEmpty { return value }
        }
        return nil
    }

    static func isShortsURL(_ urlString: String) -> Bool {
        guard let url = URL(string: urlString) else { return false }
        return url.pathComponents.contains("shorts")
    }

    /// Extracts the channel id from a `subtitles[0].url` only when it is a
    /// canonical `/channel/<id>` URL; `@handle`, `/c/…` and `/user/…` URLs
    /// carry no channel id and yield `nil`.
    static func channelID(fromSubtitlesURL urlString: String) -> String? {
        guard let url = URL(string: urlString),
            let channelIndex = url.pathComponents.firstIndex(of: "channel"),
            channelIndex + 1 < url.pathComponents.count
        else { return nil }
        let id = url.pathComponents[channelIndex + 1]
        return id.isEmpty ? nil : id
    }

    /// Parses ISO-8601 dates with or without fractional seconds
    /// (Takeout emits e.g. `2024-01-15T12:34:56.000Z`).
    static func parsedDate(_ string: String) -> Date? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: trimmed) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: trimmed)
    }
}

extension GoogleTakeoutWatchHistoryParser.ParseError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .malformedJSON:
            return "This file is not valid JSON. Choose a Google Takeout watch-history.json file."
        case .topLevelNotArray:
            return
                "This file is not a Google Takeout watch history. Choose the watch-history.json file from your Takeout export."
        }
    }
}

/// Calendar date bucket for filtering local watch-history entries (W15
/// history-search). Buckets are half-open calendar intervals
/// `[start, nextStart)` containing the reference date, evaluated with the
/// caller's calendar — so tests can inject a fixed calendar/timezone and
/// production uses `Calendar.current` (whose `firstWeekday` defines the
/// week boundary for `.thisWeek`).
public enum LocalWatchHistoryDateBucket: String, CaseIterable, Hashable, Equatable, Sendable {
    case all
    case today
    case thisWeek
    case thisMonth

    /// The calendar interval this bucket spans for `referenceDate`, or
    /// `nil` for `.all` (unbounded).
    public func dateInterval(containing referenceDate: Date, calendar: Calendar) -> DateInterval? {
        let component: Calendar.Component?
        switch self {
        case .all:
            component = nil
        case .today:
            component = .day
        case .thisWeek:
            component = .weekOfYear
        case .thisMonth:
            component = .month
        }
        guard let component else { return nil }
        return calendar.dateInterval(of: component, for: referenceDate)
    }

    /// Whether `date` falls inside this bucket's interval around
    /// `referenceDate`. The interval is half-open (`start <= date < end`)
    /// so a timestamp exactly on a boundary belongs to the bucket that
    /// starts there — `DateInterval.contains` is closed on both ends and
    /// would count midnight in two buckets. `.all` contains every date.
    public func contains(_ date: Date, referenceDate: Date, calendar: Calendar) -> Bool {
        if self == .all { return true }
        guard let interval = dateInterval(containing: referenceDate, calendar: calendar) else {
            return false
        }
        return date >= interval.start && date < interval.end
    }
}

/// Outcome of merging Takeout records into `LocalWatchHistoryStore`.
public struct LocalWatchHistoryImportResult: Equatable, Sendable {
    /// Records inserted as new entries, plus records that replaced an
    /// older stored entry for the same video (newer watch won).
    public let imported: Int
    /// Records dropped as duplicates: same video id kept already (within
    /// the batch keeping the newest, or against the store when the stored
    /// watch is newer / within the timestamp tolerance).
    public let skippedDuplicates: Int
    /// Records dropped as invalid (no video id / blank title), including
    /// entries the parser already counted while reading the file.
    public let skippedInvalid: Int
    /// `true` when history recording was paused/disabled (incognito on or
    /// history disabled) at import time. Import is an explicit user
    /// action, so it still runs; the flag surfaces that context to the
    /// caller/alert instead of silently changing behaviour.
    public let historyRecordingSuppressed: Bool

    public init(
        imported: Int,
        skippedDuplicates: Int,
        skippedInvalid: Int,
        historyRecordingSuppressed: Bool = false
    ) {
        self.imported = imported
        self.skippedDuplicates = skippedDuplicates
        self.skippedInvalid = skippedInvalid
        self.historyRecordingSuppressed = historyRecordingSuppressed
    }
}

@Observable
@MainActor
public final class LocalWatchHistoryStore {
    public static let shared = LocalWatchHistoryStore()

    public typealias ImportResult = LocalWatchHistoryImportResult

    public static let maxEntries = 300
    /// Two watches of the same video this close in time are treated as the
    /// same watch during import (a local record and its Takeout twin can
    /// differ by a few seconds); a strictly newer watch beyond this
    /// tolerance replaces the stored entry.
    public static let duplicateTimestampTolerance: TimeInterval = 60
    private static let defaultsKey = "com.smarttube.localWatchHistory"

    /// Most recent first, unique by video id.
    public private(set) var entries: [LocalWatchHistoryEntry] = []

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.defaultsKey),
            let decoded = try? JSONDecoder().decode([LocalWatchHistoryEntry].self, from: data)
        {
            entries = decoded
        }
    }

    /// Records `video` as watched now, moving it to the front if already present and
    /// evicting the oldest entries beyond `maxEntries`. Only identity/display fields are
    /// kept — per-fetch state like tracking tokens is dropped so stale tokens are never
    /// replayed from disk.
    public func record(_ video: Video, at date: Date = Date()) {
        // Preserve known display metadata when a caller only has partial identity
        // info (e.g. the Shorts player transition), instead of blanking a richer entry.
        let existing = entries.first { $0.video.id == video.id }?.video
        let slim = Video(
            id: video.id,
            title: video.title.isEmpty ? (existing?.title ?? "") : video.title,
            channelTitle: video.channelTitle.isEmpty ? (existing?.channelTitle ?? "") : video.channelTitle,
            channelId: video.channelId ?? existing?.channelId,
            thumbnailURL: video.thumbnailURL ?? existing?.thumbnailURL,
            duration: video.duration ?? existing?.duration,
            isLive: video.isLive,
            isShort: video.isShort || (existing?.isShort ?? false))
        entries.removeAll { $0.video.id == video.id }
        entries.insert(LocalWatchHistoryEntry(video: slim, watchedAt: date), at: 0)
        if entries.count > Self.maxEntries { entries.removeLast(entries.count - Self.maxEntries) }
        persist()
        postChange(action: "record", videoId: video.id)
    }

    /// Removes a single video from the local history (e.g. Library history delete).
    @discardableResult
    public func remove(videoId: String) -> Bool {
        let before = entries.count
        entries.removeAll { $0.video.id == videoId }
        guard entries.count != before else { return false }
        persist()
        postChange(action: "remove", videoId: videoId)
        return true
    }

    public func clear() {
        entries = []
        persist()
        postChange(action: "clear")
    }

    private func postChange(action: String, videoId: String? = nil) {
        var userInfo: [String: Any] = ["action": action]
        if let videoId { userInfo["videoId"] = videoId }
        NotificationCenter.default.post(
            name: .localWatchHistoryDidChange, object: self, userInfo: userInfo)
    }

    /// Videos in the History tab's shape: local entries first (newest first).
    public var videos: [Video] { entries.map(\.video) }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}

// MARK: - LocalWatchHistoryStore export snapshot (W11 history-export)

extension LocalWatchHistoryStore {

    /// Snapshot of the stored entries in deterministic export order
    /// (newest first). Purely local: no server history is fetched.
    public func exportSnapshot() -> [LocalWatchHistoryEntry] {
        LocalWatchHistoryExporter.sorted(entries)
    }

    /// JSON export of `exportSnapshot()`; see `LocalWatchHistoryExporter`.
    public func exportJSON(exportedAt: Date = Date()) throws -> Data {
        try LocalWatchHistoryExporter.jsonData(entries: entries, exportedAt: exportedAt)
    }

    /// CSV (RFC-4180) export of `exportSnapshot()`; see `LocalWatchHistoryExporter`.
    public func exportCSV() -> String {
        LocalWatchHistoryExporter.csvString(entries: entries)
    }
}

// MARK: - LocalWatchHistoryStore Takeout import (V2 history-import)

extension LocalWatchHistoryStore {

    /// Merges normalized Takeout `records` into the local history.
    ///
    /// Dedupe (store invariant: unique by video id):
    /// - Within the batch, records sharing a video id keep only the newest
    ///   watch; the rest count as `skippedDuplicates`.
    /// - Against the store, a record whose video is already stored is a
    ///   duplicate — unless it is a strictly newer watch beyond
    ///   `duplicateTimestampTolerance`, in which case it replaces the
    ///   stored entry (keeping the newest watch) and counts as imported.
    ///
    /// Records with a blank video id or title count as `skippedInvalid`
    /// (in addition to any `skippedInvalid` the parser already counted).
    /// The merged entries are re-sorted newest-first and capped at
    /// `maxEntries`, then persisted once. When nothing is imported the
    /// store is left completely untouched (no persist, no notification).
    ///
    /// Import is an explicit user action: it runs even when history
    /// recording is currently suppressed (incognito on / history
    /// disabled); pass `historyRecordingSuppressed` so the caller can
    /// surface that in its result/alert. The store itself never reads
    /// `AppSettings`.
    public func `import`(
        entries records: [GoogleTakeoutWatchHistoryParser.Record],
        skippedInvalid: Int = 0,
        historyRecordingSuppressed: Bool = false
    ) -> ImportResult {
        var imported = 0
        var skippedDuplicates = 0
        var invalid = max(0, skippedInvalid)

        // Batch dedupe by video id, keeping the newest watch.
        var newestByID: [String: GoogleTakeoutWatchHistoryParser.Record] = [:]
        for record in records {
            guard !record.videoId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                !record.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                invalid += 1
                continue
            }
            if let current = newestByID[record.videoId] {
                skippedDuplicates += 1
                if record.watchedAt > current.watchedAt {
                    newestByID[record.videoId] = record
                }
            } else {
                newestByID[record.videoId] = record
            }
        }

        // Merge into the stored entries (unique by video id).
        var byID: [String: LocalWatchHistoryEntry] = [:]
        byID.reserveCapacity(entries.count + newestByID.count)
        for entry in entries where byID[entry.video.id] == nil {
            byID[entry.video.id] = entry
        }
        for record in newestByID.values {
            if let existing = byID[record.videoId] {
                let newestAllowed = existing.watchedAt
                    .addingTimeInterval(Self.duplicateTimestampTolerance)
                guard record.watchedAt > newestAllowed else {
                    skippedDuplicates += 1
                    continue
                }
                byID[record.videoId] = Self.importedEntry(from: record, preserving: existing.video)
                imported += 1
            } else {
                byID[record.videoId] = Self.importedEntry(from: record, preserving: nil)
                imported += 1
            }
        }

        let result = ImportResult(
            imported: imported,
            skippedDuplicates: skippedDuplicates,
            skippedInvalid: invalid,
            historyRecordingSuppressed: historyRecordingSuppressed)
        guard imported > 0 else { return result }

        var merged = Array(byID.values)
        merged.sort { lhs, rhs in
            if lhs.watchedAt != rhs.watchedAt { return lhs.watchedAt > rhs.watchedAt }
            return lhs.video.id < rhs.video.id
        }
        if merged.count > Self.maxEntries {
            merged.removeLast(merged.count - Self.maxEntries)
        }
        entries = merged
        persist()
        postChange(action: "import")
        return result
    }

    /// Positional alias for `import(entries:skippedInvalid:historyRecordingSuppressed:)`.
    public func importEntries(
        _ records: [GoogleTakeoutWatchHistoryParser.Record],
        skippedInvalid: Int = 0,
        historyRecordingSuppressed: Bool = false
    ) -> ImportResult {
        self.`import`(
            entries: records,
            skippedInvalid: skippedInvalid,
            historyRecordingSuppressed: historyRecordingSuppressed)
    }

    /// Parses a Google Takeout `watch-history.json` document fully and
    /// only then merges it. A parse error throws before any mutation, so
    /// the stored history is left unchanged on failure.
    public func importTakeoutData(
        _ data: Data,
        historyRecordingSuppressed: Bool = false
    ) throws -> ImportResult {
        let parsed = try GoogleTakeoutWatchHistoryParser.parse(data: data)
        return self.`import`(
            entries: parsed.records,
            skippedInvalid: parsed.skippedInvalid,
            historyRecordingSuppressed: historyRecordingSuppressed)
    }

    /// Builds the slim stored entry for an imported record, preserving
    /// richer display metadata of the entry it replaces (Takeout carries
    /// no thumbnail/duration). New entries get the standard CDN thumbnail
    /// derived from the video id so history cards render immediately.
    private static func importedEntry(
        from record: GoogleTakeoutWatchHistoryParser.Record,
        preserving existing: Video?
    ) -> LocalWatchHistoryEntry {
        var video = Video(
            id: record.videoId,
            title: record.title.isEmpty ? (existing?.title ?? "") : record.title,
            channelTitle: record.channelTitle.isEmpty
                ? (existing?.channelTitle ?? "") : record.channelTitle,
            channelId: record.channelId ?? existing?.channelId,
            thumbnailURL: existing?.thumbnailURL,
            duration: existing?.duration,
            isLive: existing?.isLive ?? false,
            isShort: record.isShort || (existing?.isShort ?? false))
        if video.thumbnailURL == nil {
            video.thumbnailURL = video.highQualityThumbnailURL
        }
        return LocalWatchHistoryEntry(video: video, watchedAt: record.watchedAt)
    }
}

// MARK: - LocalWatchHistoryStore search/filter (W15 history-search)
//
// Pure, local-only querying over the stored entries: title/channel substring
// search (case/diacritic-insensitive, reusing `ContentFilterPolicy.normalize`
// — the same folding the keyword filter uses) plus calendar date buckets
// derived from each entry's `watchedAt`. No network and no account data are
// involved, and this extension never reads `AppSettings`: incognito /
// history-disabled suppression happens at the recording call sites
// (`HistoryRecordingPolicy`), so searching or deleting here cannot record
// anything. The 300-entry cap and persistence behaviour are unchanged.

extension LocalWatchHistoryStore {

    /// Entries matching `query` (title or channel substring, normalized via
    /// `ContentFilterPolicy.normalize`; an empty/whitespace-only query
    /// matches everything) and falling in `bucket` around `referenceDate`,
    /// in stored order (newest first).
    public func matchingEntries(
        query: String = "",
        bucket: LocalWatchHistoryDateBucket = .all,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [LocalWatchHistoryEntry] {
        Self.matchingEntries(
            in: entries,
            query: query,
            bucket: bucket,
            referenceDate: referenceDate,
            calendar: calendar)
    }

    /// Pure form of `matchingEntries(query:bucket:referenceDate:calendar:)`
    /// over an arbitrary entry array — the testable core of the search.
    public static func matchingEntries(
        in allEntries: [LocalWatchHistoryEntry],
        query: String = "",
        bucket: LocalWatchHistoryDateBucket = .all,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [LocalWatchHistoryEntry] {
        let normalizedQuery = ContentFilterPolicy.normalize(query)
        return allEntries.filter { entry in
            guard bucket.contains(entry.watchedAt, referenceDate: referenceDate, calendar: calendar)
            else { return false }
            guard !normalizedQuery.isEmpty else { return true }
            return ContentFilterPolicy.normalize(entry.video.title).contains(normalizedQuery)
                || ContentFilterPolicy.normalize(entry.video.channelTitle).contains(normalizedQuery)
        }
    }

    /// Removes every entry matching `query`/`bucket` (same scope as
    /// `matchingEntries(query:bucket:referenceDate:calendar:)`) in one
    /// persist + `removeMatching` change notification, and returns how many
    /// entries were removed. When nothing matches the store is left
    /// completely untouched (no persist, no notification) — mirroring
    /// `remove(videoId:)` and `import(...)`. Bulk clear-all remains
    /// `clear()`.
    @discardableResult
    public func removeEntries(
        matching query: String = "",
        bucket: LocalWatchHistoryDateBucket = .all,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        let targets = matchingEntries(
            query: query,
            bucket: bucket,
            referenceDate: referenceDate,
            calendar: calendar)
        guard !targets.isEmpty else { return 0 }
        let targetIDs = Set(targets.map(\.video.id))
        let before = entries.count
        entries.removeAll { targetIDs.contains($0.video.id) }
        let removed = before - entries.count
        guard removed > 0 else { return 0 }
        persist()
        postChange(action: "removeMatching")
        return removed
    }
}
