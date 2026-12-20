import Foundation

// MARK: - CaptionExport (W17 transcript export)
//
// Pure conversion of timedtext caption events into SRT (`.srt`) and
// plain-text transcripts. The input model is the existing
// `TranscriptSegment` (`id`/`start`/`duration`/`text`, in seconds)
// produced by `InnerTubeAPI.parseTranscriptJSON3`, which already joins
// each event's `segs[].utf8`, decodes the basic HTML entities, turns
// embedded newlines into spaces, trims, drops empty events, sorts by
// start, and defaults a missing `dDurationMs` to 0.
//
// Export still re-cleans defensively, because segments can also be
// built by other callers, using the same rule set as the existing
// parsers: tag stripping mirrors `WebVTTParser.stripVTTTags` and entity
// decoding mirrors `String.decodingHTMLEntities()` (both file-private
// in CaptionTrack.swift, so the algorithms are mirrored here rather
// than shared). Stripping runs before decoding, like the WebVTT
// parser, so an entity-encoded `&lt;` survives as literal text while a
// real `<b>` tag is removed.
//
// Timing rules (deterministic, applied after sorting by start and
// dropping segments whose cleaned text is empty):
//   - Positive duration: end = start + duration, clamped down to the
//     next cue's start when cues overlap (never at/below its own start).
//   - Missing/zero duration: end = next cue's start when one exists
//     strictly after this start, otherwise start + `fallbackCueDuration`.
//   - The last cue with missing duration therefore ends 2 s after its
//     start; cue ends are always strictly after their starts.

public enum CaptionExport {

    /// Cue length used when a segment has neither a positive duration nor
    /// a later cue start to end at (last cue with a missing duration, or
    /// duplicate starts). Never zero, so SRT cues are never zero-length.
    public static let fallbackCueDuration: TimeInterval = 2

    // MARK: - SRT

    /// Renders `segments` as SubRip: 1-based index, `HH:MM:SS,mmm -->
    /// HH:MM:SS,mmm` timing line, cue text (line breaks normalized to
    /// `\n`, blank lines dropped), and a blank line between cues; the
    /// output ends with a single trailing newline. Returns `""` when no
    /// segment survives cleaning — no cues are fabricated for empty input.
    public static func srt(segments: [TranscriptSegment]) -> String {
        let cues = preparedCues(segments)
        guard !cues.isEmpty else { return "" }
        let blocks = cues.enumerated().map { index, cue in
            "\(index + 1)\n\(srtTimestamp(cue.start)) --> \(srtTimestamp(cue.end))\n\(cue.srtText)"
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }

    // MARK: - Plain text

    /// One line per cue: `"<timestamp> <text>"`, with the timestamp
    /// formatted by Core `formatDuration` (`m:ss`, or `h:mm:ss` past an
    /// hour) — the same format the transcript rows show via
    /// `TranscriptView.timestampText`, which implements the identical
    /// format in the view target; Core cannot depend on that target, so
    /// the shared Core formatter is the reuse point. Cue line breaks
    /// collapse to single spaces so each cue stays on one line. Returns
    /// `""` when no segment survives cleaning (no trailing newline).
    public static func plainText(segments: [TranscriptSegment]) -> String {
        preparedCues(segments)
            .map { "\(formatDuration($0.start)) \($0.plainText)" }
            .joined(separator: "\n")
    }

    // MARK: - Export file name

    /// Sanitized `.srt` file name for a video's export: characters other
    /// than letters, digits, `-`, `_` and `.` become `-`, leading and
    /// trailing `-`/`.` are trimmed (no hidden files, no dangling
    /// separators), the base is capped at 80 characters, and an empty
    /// result falls back to `transcript.srt`.
    public static func fileName(videoId: String) -> String {
        let mapped = String(
            videoId.map { character -> Character in
                if character.isLetter || character.isNumber || "-_.".contains(character) {
                    return character
                }
                return "-"
            })
        let trimmed = mapped.trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        let base = String(trimmed.prefix(80)).trimmingCharacters(in: CharacterSet(charactersIn: "-."))
        return "\(base.isEmpty ? "transcript" : base).srt"
    }

    // MARK: - Cue preparation

    struct PreparedCue: Sendable {
        let start: TimeInterval
        let end: TimeInterval
        /// Cue text with normalized `\n` line breaks (SRT).
        let srtText: String
        /// Cue text collapsed onto one line (plain-text transcript).
        let plainText: String
    }

    /// Cleans, sorts (stable, by start), and times the segments. Segments
    /// whose text is empty after cleaning are dropped before timing
    /// resolution, so a dropped segment never serves as the "next start"
    /// a zero-duration cue borrows.
    static func preparedCues(_ segments: [TranscriptSegment]) -> [PreparedCue] {
        struct Entry {
            let start: TimeInterval
            let duration: TimeInterval
            let srtText: String
            let plainText: String
        }
        var entries: [Entry] = []
        entries.reserveCapacity(segments.count)
        for segment in segments {
            let lines = cleanedLines(segment.text)
            guard !lines.isEmpty else { continue }
            entries.append(
                Entry(
                    start: sanitizedSeconds(segment.start),
                    duration: sanitizedSeconds(segment.duration),
                    srtText: lines.joined(separator: "\n"),
                    plainText: lines.joined(separator: " ")))
        }
        let sorted = entries.sorted { $0.start < $1.start }
        return sorted.enumerated().map { index, entry in
            let nextStart = index + 1 < sorted.count ? sorted[index + 1].start : nil
            return PreparedCue(
                start: entry.start,
                end: resolvedEnd(start: entry.start, duration: entry.duration, nextStart: nextStart),
                srtText: entry.srtText,
                plainText: entry.plainText)
        }
    }

    /// End-time rule documented at the top of this file. The result is
    /// always strictly after `start`.
    static func resolvedEnd(start: TimeInterval, duration: TimeInterval, nextStart: TimeInterval?) -> TimeInterval {
        if duration > 0 {
            let naturalEnd = start + duration
            if let nextStart, nextStart > start {
                return min(naturalEnd, nextStart)
            }
            return naturalEnd
        }
        if let nextStart, nextStart > start {
            return nextStart
        }
        return start + fallbackCueDuration
    }

    /// Non-finite or negative times become 0 (parser output is already
    /// finite and non-negative; this guards hand-built segments).
    private static func sanitizedSeconds(_ seconds: TimeInterval) -> TimeInterval {
        seconds.isFinite ? max(0, seconds) : 0
    }

    // MARK: - Text cleaning (mirrors the existing parsers)

    /// One cleaned, non-empty line per source line: tags stripped,
    /// entities decoded, each line trimmed, blank lines dropped (a blank
    /// line would terminate an SRT cue block early).
    private static func cleanedLines(_ text: String) -> [String] {
        decodingEntities(strippingTags(text))
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Removes `<...>` spans, mirroring `WebVTTParser.stripVTTTags` in
    /// CaptionTrack.swift: everything from `<` to the next `>` (or the
    /// end of the string) is dropped.
    private static func strippingTags(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        var inTag = false
        for character in text {
            if character == "<" {
                inTag = true
            } else if character == ">" {
                inTag = false
            } else if !inTag {
                result.append(character)
            }
        }
        return result
    }

    /// Decodes the same entity list, in the same order, as
    /// `String.decodingHTMLEntities()` in CaptionTrack.swift.
    private static func decodingEntities(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&#x2F;", with: "/")
    }

    // MARK: - SRT timestamps

    /// `HH:MM:SS,mmm` for an SRT timing line. Negative/non-finite input
    /// clamps to zero; milliseconds are rounded to nearest (parser times
    /// are whole milliseconds, so this only absorbs binary floating-point
    /// representation error). Hours grow past two digits when needed.
    static func srtTimestamp(_ seconds: TimeInterval) -> String {
        let clamped = sanitizedSeconds(seconds)
        // Overflow guard for absurd hand-built values (~31,688 years).
        let bounded = min(clamped, 1_000_000_000_000)
        let totalMilliseconds = Int((bounded * 1000).rounded())
        let hours = totalMilliseconds / 3_600_000
        let minutes = (totalMilliseconds % 3_600_000) / 60_000
        let secs = (totalMilliseconds % 60_000) / 1000
        let milliseconds = totalMilliseconds % 1000
        return String(format: "%02d:%02d:%02d,%03d", hours, minutes, secs, milliseconds)
    }
}
