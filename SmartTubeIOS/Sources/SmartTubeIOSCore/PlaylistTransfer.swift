import Foundation

// MARK: - PlaylistTransfer
//
// Pure, Foundation-only import/export for playlist video lists (V4),
// mirroring `SubscriptionTransfer` (V3):
//   • Extended M3U: `#EXTM3U` header, `#EXTINF:<duration>,<title>` lines
//     followed by a `https://www.youtube.com/watch?v=<id>` URL per entry
//     (duration `-1` when unknown)
//   • Plain text: one video URL or bare 11-character video ID per line
//     (`#` comments and blank lines ignored; trailing words on a line are
//     kept as the entry title)
//
// Parsers never crash on malformed input: whole-document problems (empty
// input, non-UTF-8 bytes) throw a typed `TransferError`; per-line problems
// are reported as `Skipped` entries with a reason and a 1-based source
// line. Blank lines, `#EXTM3U`, and other `#` directives/comments (except
// `#EXTINF`, which carries the next entry's title/duration) are ignored
// silently, exactly like blank/comment lines in `SubscriptionTransfer`.
// Candidates are de-duplicated by video ID; the first occurrence wins,
// upgraded with a later title/duration when the first had none.
//
// Applying a preview is the caller's job: guest-local imports call
// `PlaylistBookmarksStore.createLocalPlaylist(title:videoIds:)` once
// (bulk, one persist); signed-in account imports mirror the Library UI's
// `InnerTubeAPI.createPlaylist(title:videoIds:)` creation.

/// One raw parsed line awaiting token interpretation.
private struct RawEntry {
    let token: String
    let title: String?
    let durationSeconds: Double?
    let line: Int
}

public enum PlaylistTransfer {

    // MARK: - Model

    /// One normalized video from an import file. `title`/`durationSeconds`
    /// are `nil` when the source carried neither (plain-text lists have no
    /// titles; `#EXTINF:-1` means the duration is unknown).
    public struct Candidate: Equatable, Hashable, Sendable, Identifiable {
        public let videoId: String
        public let title: String?
        public let durationSeconds: Double?

        public init(videoId: String, title: String? = nil, durationSeconds: Double? = nil) {
            self.videoId = videoId
            self.title = title
            self.durationSeconds = durationSeconds
        }

        public var id: String { videoId }
        /// Display fallback used by previews: the title when known, else the id.
        public var displayTitle: String { title ?? videoId }
    }

    /// A line that could not be turned into a candidate.
    public struct Skipped: Equatable, Hashable, Sendable {
        /// 1-based line number in the source file.
        public let line: Int?
        /// The raw entry text (trimmed/truncated) for display in the preview.
        public let source: String
        public let reason: String

        public init(line: Int?, source: String, reason: String) {
            self.line = line
            self.source = source
            self.reason = reason
        }
    }

    public struct ParseResult: Equatable, Sendable {
        /// De-duplicated candidates in first-seen order.
        public let candidates: [Candidate]
        public let skipped: [Skipped]
        /// Lines that parsed fine but duplicated an earlier candidate.
        public let duplicateCount: Int

        public init(candidates: [Candidate], skipped: [Skipped], duplicateCount: Int) {
            self.candidates = candidates
            self.skipped = skipped
            self.duplicateCount = duplicateCount
        }
    }

    /// One video to export. `title` may equal the video id for guest-local
    /// playlists, whose entries are known by ID only.
    public struct ExportEntry: Equatable, Hashable, Sendable {
        public let videoId: String
        public let title: String
        public let durationSeconds: Double?

        public init(videoId: String, title: String, durationSeconds: Double? = nil) {
            self.videoId = videoId
            self.title = title
            self.durationSeconds = durationSeconds
        }
    }

    /// Preview split produced before anything is applied. Import always
    /// creates a NEW playlist, so every candidate lands in `toImport`;
    /// duplicates were already removed by the parser and are only counted.
    public struct Preview: Equatable, Sendable {
        public let toImport: [Candidate]
        public let skipped: [Skipped]
        public let duplicateCount: Int

        public init(toImport: [Candidate], skipped: [Skipped], duplicateCount: Int) {
            self.toImport = toImport
            self.skipped = skipped
            self.duplicateCount = duplicateCount
        }
    }

    public enum TransferError: Error, Equatable, Sendable {
        case emptyInput
        case notText
    }

    // MARK: - Validation helpers

    /// A canonical YouTube video ID (exactly 11 URL-safe characters).
    /// Reuses `YouTubeLinkHandler.videoID(from:)` so the charset/length
    /// rule has exactly one definition.
    public static func isValidVideoID(_ value: String) -> Bool {
        YouTubeLinkHandler.videoID(from: value) == value
    }

    private static func shortSource(_ token: String) -> String {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > 80 ? String(trimmed.prefix(80)) + "…" : trimmed
    }

    private static func skipReason(for token: String) -> String {
        if token.isEmpty { return "Empty entry." }
        if token.contains("://") || token.contains("/") {
            return "Not a recognizable YouTube video URL."
        }
        if token.count == 11 { return "Not a valid video ID." }
        return "Unrecognized entry — expected a YouTube video URL or 11-character video ID."
    }

    /// Builds candidates from raw entries, skipping unrecognized tokens
    /// and de-duplicating by video ID.
    private static func collect(entries: [RawEntry], skipped: inout [Skipped]) -> ParseResult {
        var candidates: [Candidate] = []
        var indexByVideoID: [String: Int] = [:]
        var duplicateCount = 0
        for entry in entries {
            let token = entry.token.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let videoId = YouTubeLinkHandler.videoID(from: token) else {
                skipped.append(Skipped(line: entry.line, source: shortSource(token), reason: skipReason(for: token)))
                continue
            }
            let candidate = Candidate(videoId: videoId, title: entry.title, durationSeconds: entry.durationSeconds)
            if let existing = indexByVideoID[videoId] {
                duplicateCount += 1
                // Upgrade missing title/duration from a later occurrence.
                let current = candidates[existing]
                if current.title == nil || current.durationSeconds == nil {
                    candidates[existing] = Candidate(
                        videoId: videoId,
                        title: current.title ?? candidate.title,
                        durationSeconds: current.durationSeconds ?? candidate.durationSeconds)
                }
                continue
            }
            indexByVideoID[videoId] = candidates.count
            candidates.append(candidate)
        }
        return ParseResult(candidates: candidates, skipped: skipped, duplicateCount: duplicateCount)
    }

    // MARK: - Auto-detecting entry point

    /// Parses M3U or plain-text content. The two shapes share one tolerant
    /// line parser (`#EXTINF` metadata is honored whenever present), so
    /// detection is unnecessary: a text list parses identically with or
    /// without the `#EXTM3U` header.
    public static func parse(data: Data) throws -> ParseResult {
        guard let text = String(data: data, encoding: .utf8) else { throw TransferError.notText }
        return try parse(text: text)
    }

    public static func parse(text: String) throws -> ParseResult {
        let withoutBOM = strippedBOM(text)
        guard !withoutBOM.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TransferError.emptyInput
        }
        return parseLines(withoutBOM)
    }

    // MARK: - M3U / plain text (one tolerant parser)

    /// Parses extended M3U (`#EXTM3U` + `#EXTINF:<duration>,<title>`).
    /// Titles may contain commas (everything after the first comma is the
    /// title); attribute text between the duration and the comma
    /// (`#EXTINF:-1 tvg-id="x",Title`) is tolerated. `#EXTINF` lines not
    /// followed by a URL line are dropped.
    public static func parseM3U(text: String) throws -> ParseResult {
        try parse(text: text)
    }

    /// Parses a plain-text list: one YouTube video URL (`watch?v=…` with
    /// any extra parameters, `youtube.be/…`, `/shorts/…`, `/live/…`) or
    /// bare 11-character video ID per line. Trailing words on a line are
    /// kept as the entry title. `#` comments and blank lines are ignored.
    public static func parsePlainText(_ text: String) -> ParseResult {
        parseLines(strippedBOM(text))
    }

    private static func strippedBOM(_ text: String) -> String {
        text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }

    private static func parseLines(_ text: String) -> ParseResult {
        // CRLF grapheme-clusters as one Character in Swift; normalize so
        // the per-line split below sees real line breaks.
        let normalized =
            text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var entries: [RawEntry] = []
        var skipped: [Skipped] = []
        var pendingTitle: String?
        var pendingDuration: Double?

        for (index, rawLine) in normalized.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let lineNumber = index + 1
            var trimmed = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix("#") {
                if let extinf = parseEXTINF(trimmed) {
                    pendingTitle = extinf.title
                    pendingDuration = extinf.durationSeconds
                }
                // `#EXTM3U` and every other directive/comment are ignored.
                continue
            }
            // Tolerate simple list bullets ("- <url>").
            if trimmed.hasPrefix("- ") { trimmed = String(trimmed.dropFirst(2)) }
            // First whitespace-separated token is the URL/ID; the rest of
            // the line is a trailing title (plain-text lists).
            let tokenEnd = trimmed.firstIndex(where: { $0.isWhitespace }) ?? trimmed.endIndex
            let token = String(trimmed[..<tokenEnd])
            let rest = String(trimmed[tokenEnd...]).trimmingCharacters(in: .whitespacesAndNewlines)
            entries.append(
                RawEntry(
                    token: token,
                    title: pendingTitle ?? (rest.isEmpty ? nil : rest),
                    durationSeconds: pendingDuration,
                    line: lineNumber))
            pendingTitle = nil
            pendingDuration = nil
        }
        return collect(entries: entries, skipped: &skipped)
    }

    /// Parses `#EXTINF:<duration>[ attributes],<title>`. Returns `nil`
    /// for non-EXTINF lines. Duration `-1` (or any negative/unparseable
    /// value) means unknown. The title is everything after the first
    /// comma, so titles containing commas round-trip.
    private static func parseEXTINF(_ line: String) -> (title: String?, durationSeconds: Double?)? {
        guard line.uppercased().hasPrefix("#EXTINF:") else { return nil }
        let rest = line.dropFirst("#EXTINF:".count)
        guard let comma = rest.firstIndex(of: ",") else {
            let durationToken = rest.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
            return (nil, knownDuration(durationToken))
        }
        let durationPart = rest[..<comma]
        let durationToken = durationPart.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
        let title = String(rest[rest.index(after: comma)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return (title.isEmpty ? nil : title, knownDuration(durationToken))
    }

    private static func knownDuration(_ token: String) -> Double? {
        guard let value = Double(token), value >= 0 else { return nil }
        return value
    }

    // MARK: - Preview

    /// Wraps a parse result for display before anything is applied. The
    /// import always creates a new playlist, so no candidate can already
    /// be present; `duplicateCount` reports what the parser removed.
    public static func preview(_ result: ParseResult) -> Preview {
        Preview(toImport: result.candidates, skipped: result.skipped, duplicateCount: result.duplicateCount)
    }

    // MARK: - Export entries from app models

    /// Export entries for already-fetched videos (account/bookmarked
    /// playlists). Invalid IDs and duplicates are dropped by the writers.
    public static func exportEntries(from videos: [Video]) -> [ExportEntry] {
        videos.map { ExportEntry(videoId: $0.id, title: $0.title, durationSeconds: $0.duration) }
    }

    /// Export entries for a guest-local playlist (IDs only, so the ID is
    /// its own display title, mirroring `LocalPlaylistDetailView` rows).
    public static func exportEntries(from playlist: LocalPlaylist) -> [ExportEntry] {
        playlist.videoIds.map { ExportEntry(videoId: $0, title: $0) }
    }
}

// MARK: - Export writers

extension PlaylistTransfer {

    /// Extended M3U: `#EXTM3U`, then per entry
    /// `#EXTINF:<duration>,<title>` + `https://www.youtube.com/watch?v=<id>`.
    /// Duration is `-1` when unknown, else whole seconds (rounded).
    /// Titles have newlines flattened and fall back to the video ID.
    /// Entries with invalid IDs are dropped; duplicates keep the first.
    public static func exportM3U(entries: [ExportEntry]) -> String {
        var lines = ["#EXTM3U"]
        for entry in sanitizedExportEntries(entries) {
            lines.append("#EXTINF:\(extinfDuration(entry.durationSeconds)),\(extinfTitle(entry))")
            lines.append("https://www.youtube.com/watch?v=\(entry.videoId)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Plain-text URL list: one `https://www.youtube.com/watch?v=<id>`
    /// per line. Entries with invalid IDs are dropped; duplicates keep
    /// the first. An empty entry list yields an empty string.
    public static func exportPlainText(entries: [ExportEntry]) -> String {
        let urls = sanitizedExportEntries(entries).map { "https://www.youtube.com/watch?v=\($0.videoId)" }
        return urls.isEmpty ? "" : urls.joined(separator: "\n") + "\n"
    }

    private static func sanitizedExportEntries(_ entries: [ExportEntry]) -> [ExportEntry] {
        var seen = Set<String>()
        return entries.filter {
            let id = $0.videoId.trimmingCharacters(in: .whitespacesAndNewlines)
            return isValidVideoID(id) && seen.insert(id).inserted
        }.map {
            ExportEntry(
                videoId: $0.videoId.trimmingCharacters(in: .whitespacesAndNewlines),
                title: $0.title,
                durationSeconds: $0.durationSeconds)
        }
    }

    private static func extinfDuration(_ durationSeconds: Double?) -> String {
        guard let durationSeconds, durationSeconds >= 0 else { return "-1" }
        return String(Int(durationSeconds.rounded()))
    }

    private static func extinfTitle(_ entry: ExportEntry) -> String {
        let flattened =
            entry.title
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return flattened.isEmpty ? entry.videoId : flattened
    }
}

extension PlaylistTransfer.TransferError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "This file is empty."
        case .notText:
            return "This file is not a text file. Choose an M3U or text playlist file."
        }
    }
}
