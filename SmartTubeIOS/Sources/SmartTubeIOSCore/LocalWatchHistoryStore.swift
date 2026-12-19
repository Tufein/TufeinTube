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

@Observable
@MainActor
public final class LocalWatchHistoryStore {
    public static let shared = LocalWatchHistoryStore()

    public static let maxEntries = 300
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
