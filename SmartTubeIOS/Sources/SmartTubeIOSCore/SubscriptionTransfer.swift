import Foundation

// MARK: - SubscriptionTransfer
//
// Pure, Foundation-only import/export for subscription lists (V3):
//   • Google Takeout `subscriptions.csv`  ("Channel ID","Channel URL","Channel title",…)
//   • OPML (YouTube subscription exports and the standard rss-outline
//     shape NewPipe/LibreTube importers read)
//   • Plain text: one bare channel ID (`UC…`), `@handle`, or youtube.com
//     channel URL per line (`#` comments and blank lines ignored)
//
// Parsers never crash on malformed input: whole-document problems (empty
// input, non-UTF-8 bytes, malformed XML) throw a typed `TransferError`;
// per-row problems are reported as `Skipped` entries with a reason and a
// 1-based source line. Candidates are de-duplicated by channel ID (or
// handle for unresolved `@handle` entries); the first occurrence wins,
// upgraded with a later display name when the first had none.
//
// Applying a preview is the caller's job: signed-in imports mirror
// `ChannelView.toggleSubscription` (`InnerTubeAPI.subscribe`) and
// signed-out imports mirror `toggleFollow` (`LocalSubscriptionStore.follow`).

/// One raw parsed row awaiting token interpretation.
private struct RawEntry {
    let token: String
    let displayName: String
    let line: Int?
}

private struct CSVHeaderColumns {
    let id: Int
    let url: Int?
    let title: Int?
}

/// One CSV record plus the 1-based source line it starts on.
private struct CSVRecord {
    let fields: [String]
    let line: Int
}

/// Result of interpreting one token (cell, line, or OPML attribute).
private enum TokenInterpretation {
    case channelId(String)
    case handle(String)
    case unrecognized
}

public enum SubscriptionTransfer {

    // MARK: - Model

    /// One normalized channel from an import file. Exactly one of
    /// `channelId` / `handle` is set for every candidate produced by the
    /// parsers; `displayName` falls back to the id/handle when the source
    /// carried no title.
    public struct Candidate: Equatable, Hashable, Sendable, Identifiable {
        public let channelId: String?
        /// `@handle` (or a legacy `c/<slug>` / `user/<slug>` path) that still
        /// needs resolving to a `UC…` id via `resolveChannelHandle`.
        public let handle: String?
        public let displayName: String

        public init(channelId: String? = nil, handle: String? = nil, displayName: String) {
            self.channelId = channelId
            self.handle = handle
            self.displayName = displayName
        }

        public var id: String { channelId ?? handle ?? displayName }
        /// De-duplication key: channel id when known, else the lowercased handle.
        var dedupeKey: String { channelId ?? handle?.lowercased() ?? displayName.lowercased() }
    }

    /// A row/line/outline that could not be turned into a candidate.
    public struct Skipped: Equatable, Hashable, Sendable {
        /// 1-based line number in the source file, when the format has lines
        /// (CSV records, plain-text lines). `nil` for OPML outlines.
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
        /// Rows that parsed fine but duplicated an earlier candidate.
        public let duplicateCount: Int

        public init(candidates: [Candidate], skipped: [Skipped], duplicateCount: Int) {
            self.candidates = candidates
            self.skipped = skipped
            self.duplicateCount = duplicateCount
        }
    }

    /// One channel to export. `title` may equal the id for account-only
    /// subscriptions whose display name is unknown.
    public struct ExportEntry: Equatable, Hashable, Sendable {
        public let channelId: String
        public let title: String

        public init(channelId: String, title: String) {
            self.channelId = channelId
            self.title = title
        }
    }

    /// Preview split produced before anything is applied: candidates whose
    /// channel id is already followed are separated out so re-importing the
    /// same file is idempotent. Handle-only candidates stay in `toImport`
    /// (they can only be de-duplicated after resolution at apply time).
    public struct Preview: Equatable, Sendable {
        public let toImport: [Candidate]
        public let alreadySubscribed: [Candidate]
        public let skipped: [Skipped]
        public let duplicateCount: Int

        public init(
            toImport: [Candidate], alreadySubscribed: [Candidate], skipped: [Skipped], duplicateCount: Int
        ) {
            self.toImport = toImport
            self.alreadySubscribed = alreadySubscribed
            self.skipped = skipped
            self.duplicateCount = duplicateCount
        }

        /// Handle-only candidates in `toImport` (need resolution before subscribing).
        public var unresolvedHandles: [Candidate] { toImport.filter { $0.channelId == nil } }
    }

    public enum TransferError: Error, Equatable, Sendable {
        case emptyInput
        case notText
        case malformedOPML(String)
    }

    // MARK: - Validation helpers

    /// A canonical YouTube channel id: `UC` + id characters (24 total for
    /// real ids). Slightly tolerant on length (≥ 12 chars total) so test
    /// fixtures and shortened ids are not rejected, but charset is strict.
    public static func isValidChannelID(_ value: String) -> Bool {
        guard value.hasPrefix("UC"), value.count >= 12 else { return false }
        return value.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
    }

    private static func normalizedHandle(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("@"), trimmed.count >= 3 else { return nil }
        let body = trimmed.dropFirst()
        guard body.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "-" }) else {
            return nil
        }
        return trimmed
    }

    /// Interprets a single token: bare `UC…` id, `@handle`, or a YouTube URL
    /// (`/channel/UC…`, `/@handle`, `/c/<slug>`, `/user/<slug>`, or a feeds
    /// URL carrying `?channel_id=UC…`).
    private static func interpret(token rawToken: String) -> TokenInterpretation {
        let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return .unrecognized }
        if isValidChannelID(token) { return .channelId(token) }
        if let handle = normalizedHandle(token) { return .handle(handle) }
        guard
            token.contains("://") || token.hasPrefix("www.") || token.hasPrefix("youtube.com")
                || token.hasPrefix("youtu.be"),
            let url = URL(string: token.hasPrefix("http") ? token : "https://\(token)")
        else { return .unrecognized }

        // feeds/videos.xml?channel_id=UC… (YouTube's own OPML export shape)
        if let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems {
            for item in items where item.name == "channel_id" {
                if let value = item.value, isValidChannelID(value) { return .channelId(value) }
            }
        }
        let components = url.pathComponents
        if let channelIndex = components.firstIndex(of: "channel"), channelIndex + 1 < components.count {
            let id = components[channelIndex + 1]
            if isValidChannelID(id) { return .channelId(id) }
            return .unrecognized
        }
        if let atIndex = components.firstIndex(where: { $0.hasPrefix("@") }) {
            if let handle = normalizedHandle(components[atIndex]) { return .handle(handle) }
            return .unrecognized
        }
        for prefix in ["c", "user"] {
            if let index = components.firstIndex(of: prefix), index + 1 < components.count,
                !components[index + 1].isEmpty
            {
                return .handle("\(prefix)/\(components[index + 1])")
            }
        }
        return .unrecognized
    }

    private static func trimmedName(_ raw: String?) -> String {
        (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Builds candidates from raw entries, skipping unrecognized tokens
    /// and de-duplicating.
    private static func collect(entries: [RawEntry], skipped: inout [Skipped]) -> ParseResult {
        var candidates: [Candidate] = []
        var indexByKey: [String: Int] = [:]
        var duplicateCount = 0
        for entry in entries {
            let token = entry.token.trimmingCharacters(in: .whitespacesAndNewlines)
            switch interpret(token: token) {
            case .unrecognized:
                skipped.append(Skipped(line: entry.line, source: shortSource(token), reason: skipReason(for: token)))
            case .channelId(let channelId):
                appendCandidate(
                    Candidate(
                        channelId: channelId, displayName: entry.displayName.isEmpty ? channelId : entry.displayName),
                    into: &candidates, indexByKey: &indexByKey, duplicateCount: &duplicateCount)
            case .handle(let handle):
                appendCandidate(
                    Candidate(handle: handle, displayName: entry.displayName.isEmpty ? handle : entry.displayName),
                    into: &candidates, indexByKey: &indexByKey, duplicateCount: &duplicateCount)
            }
        }
        return ParseResult(candidates: candidates, skipped: skipped, duplicateCount: duplicateCount)
    }

    private static func appendCandidate(
        _ candidate: Candidate, into candidates: inout [Candidate],
        indexByKey: inout [String: Int], duplicateCount: inout Int
    ) {
        let key = candidate.dedupeKey
        if let existing = indexByKey[key] {
            duplicateCount += 1
            // Upgrade the stored display name when the first occurrence had
            // none (it fell back to the id/handle) and a later row has one.
            let current = candidates[existing]
            if current.displayName == current.id, candidate.displayName != candidate.id {
                candidates[existing] = Candidate(
                    channelId: current.channelId, handle: current.handle, displayName: candidate.displayName)
            }
            return
        }
        indexByKey[key] = candidates.count
        candidates.append(candidate)
    }

    private static func shortSource(_ token: String) -> String {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > 80 ? String(trimmed.prefix(80)) + "…" : trimmed
    }

    private static func skipReason(for token: String) -> String {
        if token.isEmpty { return "Empty entry." }
        if token.hasPrefix("UC") { return "Not a valid channel ID." }
        if token.hasPrefix("@") { return "Not a valid channel handle." }
        if token.contains("/") { return "Not a recognizable YouTube channel URL." }
        return "Unrecognized entry — expected a channel ID, @handle, or YouTube channel URL."
    }

    // MARK: - Auto-detecting entry point

    /// Parses any supported format by sniffing the content: leading `<`
    /// means OPML/XML, a comma in the first non-blank line means CSV,
    /// anything else is treated as a plain-text list.
    public static func parse(data: Data) throws -> ParseResult {
        guard let text = String(data: data, encoding: .utf8) else { throw TransferError.notText }
        return try parse(text: text)
    }

    public static func parse(text: String) throws -> ParseResult {
        let stripped = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutBOM = stripped.hasPrefix("\u{FEFF}") ? String(stripped.dropFirst()) : stripped
        guard !withoutBOM.isEmpty else { throw TransferError.emptyInput }
        if withoutBOM.hasPrefix("<") {
            return try parseOPML(data: Data(withoutBOM.utf8))
        }
        let firstLine = withoutBOM.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? withoutBOM
        if firstLine.contains(",") {
            return try parseCSV(text: withoutBOM)
        }
        return parsePlainText(withoutBOM)
    }

    // MARK: - Google Takeout CSV

    /// Parses a Takeout `subscriptions.csv`. Header names are matched
    /// case-insensitively (`Channel ID`, `Channel URL`, `Channel title`);
    /// a headerless file is read positionally (id, url, title). Quoted
    /// fields, escaped quotes (`""`), embedded newlines, and CRLF/CR/LF
    /// line endings are supported. Rows without a usable channel id or
    /// URL are skipped with a reason.
    public static func parseCSV(data: Data) throws -> ParseResult {
        guard let text = String(data: data, encoding: .utf8) else { throw TransferError.notText }
        return try parseCSV(text: text)
    }

    public static func parseCSV(text: String) throws -> ParseResult {
        let withoutBOM = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        guard !withoutBOM.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TransferError.emptyInput
        }
        let records = csvRecords(from: withoutBOM)
        guard !records.isEmpty else { throw TransferError.emptyInput }

        var idColumn = 0
        var urlColumn = 1
        var titleColumn = 2
        var firstDataIndex = 0
        if let header = headerColumns(records[0].fields) {
            idColumn = header.id
            urlColumn = header.url ?? -1
            titleColumn = header.title ?? -1
            firstDataIndex = 1
        }

        var entries: [RawEntry] = []
        var skipped: [Skipped] = []
        for record in records[firstDataIndex...] {
            let fields = record.fields
            let isBlank = fields.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if isBlank { continue }
            let idField = field(at: idColumn, in: fields)
            let urlField = urlColumn >= 0 ? field(at: urlColumn, in: fields) : ""
            let title = titleColumn >= 0 ? trimmedName(field(at: titleColumn, in: fields)) : ""
            // Prefer whichever of the ID / URL columns actually interprets
            // as a channel (an invalid ID cell falls back to the URL);
            // when neither does, keep the ID cell for the skip reason.
            let token = preferredToken(idField: idField, urlField: urlField)
            if token.isEmpty {
                skipped.append(
                    Skipped(
                        line: record.line, source: shortSource(fields.joined(separator: ",")),
                        reason: "Row has no channel ID or URL."))
                continue
            }
            entries.append(RawEntry(token: token, displayName: title, line: record.line))
        }
        return collect(entries: entries, skipped: &skipped)
    }

    private static func preferredToken(idField: String, urlField: String) -> String {
        func usable(_ token: String) -> Bool {
            if case .unrecognized = interpret(token: token) { return false }
            return true
        }
        if usable(idField) { return idField }
        if usable(urlField) { return urlField }
        return idField.isEmpty ? urlField : idField
    }

    private static func field(at column: Int, in fields: [String]) -> String {
        guard column >= 0, column < fields.count else { return "" }
        return fields[column]
    }

    private static func headerColumns(_ fields: [String]) -> CSVHeaderColumns? {
        var id: Int?
        var url: Int?
        var title: Int?
        for (index, raw) in fields.enumerated() {
            switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "channel id", "channelid", "channel_id": id = index
            case "channel url", "channelurl", "url": url = index
            case "channel title", "channeltitle", "title", "channel name": title = index
            default: break
            }
        }
        guard let id else { return nil }
        return CSVHeaderColumns(id: id, url: url, title: title)
    }

    /// Full CSV tokenizer: quoted fields may contain commas, doubled
    /// quotes, and newlines; `\r\n`, `\n`, and `\r` all end a record.
    private static func csvRecords(from text: String) -> [CSVRecord] {
        // Normalize line endings up front: Swift grapheme-clusters CRLF
        // into a single Character, so per-Character \r / \n checks would
        // never fire on Windows-style files.
        let text =
            text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var records: [CSVRecord] = []
        var field = ""
        var fields: [String] = []
        var inQuotes = false
        var line = 1
        var recordLine = 1
        var hasContent = false
        let characters = Array(text)
        var index = 0
        func endField() {
            fields.append(field)
            field = ""
        }
        func endRecord() {
            endField()
            records.append(CSVRecord(fields: fields, line: recordLine))
            fields = []
            hasContent = false
        }
        while index < characters.count {
            let ch = characters[index]
            if inQuotes {
                if ch == "\"" {
                    if index + 1 < characters.count, characters[index + 1] == "\"" {
                        field.append("\"")
                        index += 2
                        continue
                    }
                    inQuotes = false
                    index += 1
                    continue
                }
                if ch == "\n" { line += 1 }
                field.append(ch)
                index += 1
                continue
            }
            switch ch {
            case "\"" where field.isEmpty:
                inQuotes = true
                hasContent = true
            case ",":
                endField()
                hasContent = true
            case "\n":
                endRecord()
                line += 1
                recordLine = line
            default:
                field.append(ch)
                hasContent = true
            }
            index += 1
        }
        // Final unterminated record (also flushed when quotes never closed —
        // the tolerant choice: keep whatever was read instead of crashing).
        if hasContent || !fields.isEmpty || !field.isEmpty {
            endRecord()
        }
        return records
    }

    // MARK: - OPML

    /// Parses OPML subscription exports. Every `outline` element is
    /// considered: channel identity comes from `xmlUrl` (YouTube feeds
    /// URLs carry `?channel_id=UC…`), then `url`/`htmlUrl`, then a
    /// `text` attribute that itself is an id/handle/URL. Outlines that
    /// contain child outlines are folders and are skipped silently.
    public static func parseOPML(data: Data) throws -> ParseResult {
        guard !data.isEmpty else { throw TransferError.emptyInput }
        let delegate = OPMLDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        guard parser.parse() else {
            throw TransferError.malformedOPML(parser.parserError?.localizedDescription ?? "Unknown XML error.")
        }
        var skipped: [Skipped] = []
        var entries: [RawEntry] = []
        for outline in delegate.outlines where !outline.hasChildOutlines {
            let displayName = outline.title ?? outline.text ?? ""
            let attrTokens = [outline.xmlUrl, outline.url, outline.htmlUrl]
                .compactMap { $0 }
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let textToken = outline.text.flatMap {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0
            }
            // Try xmlUrl, then url/htmlUrl, then a text attribute that is
            // itself an id/handle/URL; the first token that interprets wins.
            let usable = (attrTokens + [textToken].compactMap { $0 })
                .first {
                    if case .unrecognized = interpret(token: $0) { return false }
                    return true
                }
            guard let token = usable ?? attrTokens.first else {
                skipped.append(
                    Skipped(line: nil, source: shortSource(displayName), reason: "Outline has no channel URL."))
                continue
            }
            entries.append(RawEntry(token: token, displayName: displayName, line: nil))
        }
        return collect(entries: entries, skipped: &skipped)
    }

    // MARK: - Plain text

    /// Parses a plain-text list: one channel id, `@handle`, or YouTube
    /// channel URL per line. Blank lines and `#` comments are ignored.
    /// Trailing text after the token on a line is kept as the display name.
    public static func parsePlainText(_ text: String) -> ParseResult {
        let withoutBOM = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        // CRLF grapheme-clusters as one Character in Swift; normalize so
        // the per-line split below sees real line breaks.
        let normalized =
            withoutBOM
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var entries: [RawEntry] = []
        var skipped: [Skipped] = []
        var lineNumber = 0
        var current = ""
        func flush() {
            lineNumber += 1
            let raw = current
            current = ""
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return }
            let parts = trimmed.split(separator: " ", maxSplits: 1)
            let token = String(parts.first ?? "")
            let rest = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
            entries.append(RawEntry(token: token, displayName: rest, line: lineNumber))
        }
        for ch in normalized {
            if ch == "\n" {
                flush()
            } else {
                current.append(ch)
            }
        }
        flush()
        return collect(entries: entries, skipped: &skipped)
    }

    // MARK: - Preview

    /// Splits a parse result against the channels already followed
    /// (local ∪ account, as displayed). Idempotent: re-importing the
    /// same file lands everything in `alreadySubscribed`.
    public static func preview(_ result: ParseResult, existingChannelIDs: Set<String>) -> Preview {
        var toImport: [Candidate] = []
        var already: [Candidate] = []
        for candidate in result.candidates {
            if let channelId = candidate.channelId, existingChannelIDs.contains(channelId) {
                already.append(candidate)
            } else {
                toImport.append(candidate)
            }
        }
        return Preview(
            toImport: toImport, alreadySubscribed: already,
            skipped: result.skipped, duplicateCount: result.duplicateCount)
    }
}

// MARK: - OPML delegate (file-private)

private struct OPMLOutline {
    var text: String?
    var title: String?
    var xmlUrl: String?
    var url: String?
    var htmlUrl: String?
    var hasChildOutlines = false
}

private final class OPMLDelegate: NSObject, XMLParserDelegate {
    private(set) var outlines: [OPMLOutline] = []
    private var openOutlineIndexes: [Int] = []

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        guard elementName.lowercased() == "outline" else { return }
        if let parent = openOutlineIndexes.last {
            outlines[parent].hasChildOutlines = true
        }
        openOutlineIndexes.append(outlines.count)
        func attr(_ names: String...) -> String? {
            for name in names {
                if let value = attributeDict[name] { return value }
            }
            // Attribute names are case-sensitive in XML; tolerate the
            // lowercase variant some exporters emit for xmlUrl.
            for name in names {
                if let value = attributeDict[name.lowercased()] { return value }
            }
            return nil
        }
        outlines.append(
            OPMLOutline(
                text: attr("text"),
                title: attr("title"),
                xmlUrl: attr("xmlUrl", "xmlurl"),
                url: attr("url"),
                htmlUrl: attr("htmlUrl", "htmlurl")))
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if elementName.lowercased() == "outline", !openOutlineIndexes.isEmpty {
            openOutlineIndexes.removeLast()
        }
    }
}

// MARK: - Export

extension SubscriptionTransfer {

    /// Takeout-compatible CSV: `Channel ID,Channel URL,Channel title`.
    /// Entries with invalid ids are dropped; duplicates keep the first.
    public static func exportCSV(entries: [ExportEntry]) -> String {
        var lines = ["Channel ID,Channel URL,Channel title"]
        for entry in sanitizedExportEntries(entries) {
            lines.append(
                [
                    entry.channelId,
                    "https://www.youtube.com/channel/\(entry.channelId)",
                    entry.title,
                ].map(csvField).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Standard OPML 1.1 subscription export: one `outline` per channel
    /// with the YouTube feeds URL (`…/feeds/videos.xml?channel_id=UC…`)
    /// as `xmlUrl`, matching what NewPipe/LibreTube/FreeTube importers read.
    public static func exportOPML(entries: [ExportEntry]) -> String {
        var lines = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<opml version=\"1.1\">",
            "  <head>",
            "    <title>YouTube Subscriptions</title>",
            "  </head>",
            "  <body>",
            "    <outline text=\"YouTube Subscriptions\" title=\"YouTube Subscriptions\">",
        ]
        for entry in sanitizedExportEntries(entries) {
            let title = xmlEscaped(entry.title.isEmpty ? entry.channelId : entry.title)
            lines.append(
                "      <outline text=\"\(title)\" title=\"\(title)\" type=\"rss\" "
                    + "xmlUrl=\"https://www.youtube.com/feeds/videos.xml?channel_id=\(entry.channelId)\" "
                    + "htmlUrl=\"https://www.youtube.com/channel/\(entry.channelId)\"/>")
        }
        lines.append(contentsOf: ["    </outline>", "  </body>", "</opml>", ""])
        return lines.joined(separator: "\n")
    }

    private static func sanitizedExportEntries(_ entries: [ExportEntry]) -> [ExportEntry] {
        var seen = Set<String>()
        return entries.filter {
            let id = $0.channelId.trimmingCharacters(in: .whitespacesAndNewlines)
            return isValidChannelID(id) && seen.insert(id).inserted
        }.map {
            ExportEntry(
                channelId: $0.channelId.trimmingCharacters(in: .whitespacesAndNewlines),
                title: $0.title.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private static func csvField(_ value: String) -> String {
        guard value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") else {
            return value
        }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func xmlEscaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}

extension SubscriptionTransfer.TransferError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "This file is empty."
        case .notText:
            return "This file is not a text file. Choose a subscriptions.csv, OPML, or text file."
        case .malformedOPML(let detail):
            return "This OPML file could not be read: \(detail)"
        }
    }
}
