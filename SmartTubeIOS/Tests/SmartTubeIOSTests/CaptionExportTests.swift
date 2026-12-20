import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - CaptionExportTests (W17 transcript export)
//
// Pins the pure SRT / plain-text conversion over `TranscriptSegment`
// (timedtext json3 events): exact SubRip layout, timestamp formatting,
// entity/tag cleaning, and the deterministic end-time rules — positive
// duration clamped to the next cue's start, missing duration borrowing
// the next start, and the last zero-duration cue ending
// `fallbackCueDuration` (2 s) after its start.

@Suite("CaptionExport — SRT and plain-text transcript (W17)")
struct CaptionExportTests {

    private func segment(
        _ id: Int, _ start: TimeInterval, _ duration: TimeInterval, _ text: String
    ) -> TranscriptSegment {
        TranscriptSegment(id: id, start: start, duration: duration, text: text)
    }

    // MARK: - Exact output pins

    @Test("SRT renders index, timing lines, blank-line separation, trailing newline")
    func srtExactFixture() {
        let segments = [
            segment(0, 0, 1.8, "Hello wörld 🌍"),
            segment(1, 3.0, 0, "second line"),
            segment(2, 6.5, 2.0, "third"),
            segment(3, 3661.25, 1.5, "hours"),
        ]

        let expected = """
            1
            00:00:00,000 --> 00:00:01,800
            Hello wörld 🌍

            2
            00:00:03,000 --> 00:00:06,500
            second line

            3
            00:00:06,500 --> 00:00:08,500
            third

            4
            01:01:01,250 --> 01:01:02,750
            hours
            """ + "\n"

        #expect(CaptionExport.srt(segments: segments) == expected)
    }

    @Test("plain text prefixes each cue with the view's m:ss / h:mm:ss timestamp")
    func plainTextExactFixture() {
        let segments = [
            segment(0, 0, 1.8, "Hello wörld 🌍"),
            segment(1, 3.0, 0, "second line"),
            segment(2, 3661, 1, "later"),
        ]

        #expect(CaptionExport.plainText(segments: segments) == "0:00 Hello wörld 🌍\n0:03 second line\n1:01:01 later")
    }

    @Test("plain-text timestamps match TranscriptView row formatting at 65 s and past an hour")
    func plainTextTimestampPins() {
        let segments = [
            segment(0, 0, 1, "a"),
            segment(1, 65, 1, "b"),
            segment(2, 3661, 1, "c"),
        ]

        #expect(CaptionExport.plainText(segments: segments) == "0:00 a\n1:05 b\n1:01:01 c")
    }

    @Test("plain-text timestamps equal the transcript rows' timestampText")
    func plainTimestampsMatchViewRows() {
        for seconds in [0.0, 59, 65, 3599, 3600, 3661, 7325] {
            let text = CaptionExport.plainText(segments: [segment(0, seconds, 1, "x")])
            #expect(text == "\(TranscriptView.timestampText(seconds)) x")
        }
    }

    // MARK: - End-time rules

    @Test("resolved end: duration wins, overlaps clamp to the next start")
    func resolvedEndWithDuration() {
        #expect(CaptionExport.resolvedEnd(start: 5, duration: 2, nextStart: 8) == 7)
        #expect(
            CaptionExport.resolvedEnd(start: 5, duration: 10, nextStart: 8) == 8,
            "Overlapping cue clamps to the next start")
        #expect(
            CaptionExport.resolvedEnd(start: 5, duration: 2, nextStart: 5) == 7,
            "Duplicate starts keep the cue's own duration")
        #expect(CaptionExport.resolvedEnd(start: 5, duration: 2, nextStart: nil) == 7)
    }

    @Test("resolved end: missing duration borrows the next start, else start + 2 s")
    func resolvedEndWithoutDuration() {
        #expect(CaptionExport.resolvedEnd(start: 5, duration: 0, nextStart: 8) == 8)
        #expect(
            CaptionExport.resolvedEnd(start: 5, duration: 0, nextStart: nil) == 7,
            "Last cue ends fallbackCueDuration after its start")
        #expect(
            CaptionExport.resolvedEnd(start: 5, duration: 0, nextStart: 5) == 7,
            "Duplicate starts fall back instead of a zero-length cue")
        #expect(CaptionExport.fallbackCueDuration == 2)
    }

    @Test("SRT clamps an overlapping cue to the next cue's start")
    func srtClampsOverlap() {
        let segments = [
            segment(0, 0, 5, "a"),
            segment(1, 3, 2, "b"),
        ]

        let expected = "1\n00:00:00,000 --> 00:00:03,000\na\n\n2\n00:00:03,000 --> 00:00:05,000\nb\n"
        #expect(CaptionExport.srt(segments: segments) == expected)
    }

    @Test("SRT gives a lone zero-duration cue a 2-second length")
    func srtZeroDurationLastCue() {
        let segments = [segment(0, 10, 0, "last")]

        #expect(CaptionExport.srt(segments: segments) == "1\n00:00:10,000 --> 00:00:12,000\nlast\n")
    }

    // MARK: - Cleaning

    @Test("tags are stripped, entities decoded, and line breaks normalized per format")
    func cleaningEntitiesTagsAndNewlines() {
        let segments = [
            segment(0, 65.4, 2, "<font color=\"#ffffff\">Tom &amp; Jerry</font> &lt;3\nline&nbsp;two\r\n  spaced  ")
        ]

        // Entity-encoded `&lt;` decodes to literal text (stripping runs
        // first), real `<font>` tags vanish, and the multi-line cue keeps
        // its three lines in SRT but collapses to one line in plain text.
        #expect(
            CaptionExport.srt(segments: segments)
                == "1\n00:01:05,400 --> 00:01:07,400\nTom & Jerry <3\nline two\nspaced\n")
        #expect(CaptionExport.plainText(segments: segments) == "1:05 Tom & Jerry <3 line two spaced")
    }

    @Test("segments that clean down to nothing are dropped and cues renumbered")
    func emptySegmentsDropped() {
        let segments = [
            segment(0, 0, 0, "keep"),
            segment(1, 1, 0, "   "),
            segment(2, 2, 1, "<b></b>"),
            segment(3, 4, 1, "next"),
        ]

        // The zero-duration first cue borrows the next *kept* cue's start
        // (4 s), not the dropped segments' starts.
        let expected = "1\n00:00:00,000 --> 00:00:04,000\nkeep\n\n2\n00:00:04,000 --> 00:00:05,000\nnext\n"
        #expect(CaptionExport.srt(segments: segments) == expected)
        #expect(CaptionExport.plainText(segments: segments) == "0:00 keep\n0:04 next")
    }

    // MARK: - Ordering and empty input

    @Test("out-of-order segments are sorted by start before rendering")
    func sortsByStart() {
        let segments = [
            segment(0, 5, 1, "b"),
            segment(1, 1, 1, "a"),
        ]

        let expected = "1\n00:00:01,000 --> 00:00:02,000\na\n\n2\n00:00:05,000 --> 00:00:06,000\nb\n"
        #expect(CaptionExport.srt(segments: segments) == expected)
    }

    @Test("empty input renders empty output in both formats, never fabricated cues")
    func emptyInput() {
        #expect(CaptionExport.srt(segments: []).isEmpty)
        #expect(CaptionExport.plainText(segments: []).isEmpty)
        #expect(CaptionExport.srt(segments: [segment(0, 0, 1, "  ")]).isEmpty)
        #expect(CaptionExport.plainText(segments: [segment(0, 0, 1, "<i></i>")]).isEmpty)
    }

    // MARK: - SRT timestamps

    @Test("SRT timestamps zero-pad, roll milliseconds into seconds, and clamp negatives")
    func srtTimestampPins() {
        #expect(CaptionExport.srtTimestamp(0) == "00:00:00,000")
        #expect(CaptionExport.srtTimestamp(61.5) == "00:01:01,500")
        #expect(CaptionExport.srtTimestamp(3600) == "01:00:00,000")
        #expect(CaptionExport.srtTimestamp(3661.25) == "01:01:01,250")
        #expect(
            CaptionExport.srtTimestamp(1.9999) == "00:00:02,000", "Rounded milliseconds carry into the seconds field")
        #expect(CaptionExport.srtTimestamp(-5) == "00:00:00,000")
    }

    // MARK: - Parser integration

    @Test("parser output with a missing duration exports with the next start as its end")
    func exportsParserOutput() throws {
        let json = """
            {"events": [
              {"tStartMs": 0, "dDurationMs": 1800, "segs": [{"utf8": "Hello\\n"}]},
              {"tStartMs": 3000, "segs": [{"utf8": "second"}]},
              {"tStartMs": 6000, "dDurationMs": 500, "segs": [{"utf8": "third"}]}
            ]}
            """
        let segments = try InnerTubeAPI.parseTranscriptJSON3(Data(json.utf8))

        let expected =
            "1\n00:00:00,000 --> 00:00:01,800\nHello\n\n2\n00:00:03,000 --> 00:00:06,000\nsecond\n\n3\n00:00:06,000 --> 00:00:06,500\nthird\n"
        #expect(CaptionExport.srt(segments: segments) == expected)
        #expect(CaptionExport.plainText(segments: segments) == "0:00 Hello\n0:03 second\n0:06 third")
    }

    // MARK: - File names

    @Test("export file names are sanitized with a transcript fallback")
    func fileNameSanitization() {
        #expect(CaptionExport.fileName(videoId: "dQw4w9WgXcQ") == "dQw4w9WgXcQ.srt")
        #expect(CaptionExport.fileName(videoId: "a/b:c d") == "a-b-c-d.srt")
        #expect(CaptionExport.fileName(videoId: "v?id") == "v-id.srt")
        #expect(CaptionExport.fileName(videoId: "a/b/") == "a-b.srt", "Trailing separators are trimmed")
        #expect(CaptionExport.fileName(videoId: "") == "transcript.srt")
        #expect(CaptionExport.fileName(videoId: "...") == "transcript.srt", "All-dot names would be hidden files")
        #expect(
            CaptionExport.fileName(videoId: String(repeating: "a", count: 90)) == String(repeating: "a", count: 80)
                + ".srt")
    }
}
