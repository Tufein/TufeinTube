import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - PlaylistTransfer tests (V4 playlist export/import)
//
// Pure parser/exporter/preview-model coverage; no network. The apply path
// (guest bulk-create vs account create+add) lives in LibraryView, so it is
// covered by build + manual GUI smoke, not here.

@Suite("PlaylistTransfer (V4)")
struct PlaylistTransferTests {

    private let rickID = "dQw4w9WgXcQ"
    private let secondID = "9bZkp7q19f0"
    private let thirdID = "aqz-KE-bpKQ"

    // MARK: M3U parsing

    @Test("M3U: EXTINF titles with commas, durations, header and comments")
    func m3uExtinf() throws {
        let m3u = """
            #EXTM3U
            #EXTINF:212,Never Gonna Give You Up, Official Video
            https://www.youtube.com/watch?v=\(rickID)
            # a comment between entries
            #EXTINF:-1,Second, With, Commas
            https://youtu.be/\(secondID)
            #EXTINF:61,Third Video
            https://www.youtube.com/shorts/\(thirdID)
            """
        let result = try PlaylistTransfer.parseM3U(text: m3u)
        #expect(result.candidates.map(\.videoId) == [rickID, secondID, thirdID])
        #expect(result.candidates.first?.title == "Never Gonna Give You Up, Official Video")
        #expect(result.candidates.first?.durationSeconds == 212)
        #expect(result.candidates[1].title == "Second, With, Commas")
        #expect(result.candidates[1].durationSeconds == nil)
        #expect(result.candidates.last?.durationSeconds == 61)
        #expect(result.skipped.isEmpty)
        #expect(result.duplicateCount == 0)
    }

    @Test("M3U: youtu.be, /shorts/, watch?v= with extra params, attributes, CRLF")
    func m3uURLVariants() throws {
        let m3u =
            "#EXTM3U\r\n"
            + "#EXTINF:-1 tvg-id=\"x\",Short Link\r\n"
            + "https://youtu.be/\(rickID)?si=tracking\r\n"
            + "#EXTINF:12.5,Shorts Link\r\n"
            + "https://www.youtube.com/shorts/\(secondID)?feature=share\r\n"
            + "#EXTINF:-1,Watch With Params\r\n"
            + "https://www.youtube.com/watch?t=42s&v=\(thirdID)&list=PL123\r\n"
        let result = try PlaylistTransfer.parse(text: m3u)
        #expect(result.candidates.map(\.videoId) == [rickID, secondID, thirdID])
        #expect(result.candidates.first?.title == "Short Link")
        #expect(result.candidates[1].durationSeconds == 12.5)
        #expect(result.candidates.last?.videoId == thirdID)
    }

    @Test("M3U: orphan EXTINF at EOF and non-EXTINF directives are dropped silently")
    func m3uOrphans() throws {
        let m3u = """
            #EXTM3U
            #PLAYLIST:My Mix
            #EXTGRP:Music
            #EXTINF:10,Kept
            https://www.youtube.com/watch?v=\(rickID)
            #EXTINF:99,Never Followed By A URL
            """
        let result = try PlaylistTransfer.parseM3U(text: m3u)
        #expect(result.candidates.map(\.videoId) == [rickID])
        #expect(result.skipped.isEmpty)
    }

    // MARK: Plain text parsing

    @Test("Plain text: bare IDs, URLs, trailing titles, comments, blanks, bullets")
    func plainText() {
        let text = """
            # my mix

            \(rickID) Never Gonna Give You Up
            https://www.youtube.com/watch?v=\(secondID)
            - https://youtu.be/\(thirdID)
            www.youtube.com/watch?v=dQw4w9WgXcQ
            """
        let result = PlaylistTransfer.parsePlainText(text)
        #expect(result.candidates.map(\.videoId) == [rickID, secondID, thirdID])
        #expect(result.candidates.first?.title == "Never Gonna Give You Up")
        #expect(result.candidates[1].title == nil)
        #expect(result.duplicateCount == 1)
        #expect(result.skipped.isEmpty)
    }

    @Test("Plain text: CRLF line endings split into separate entries")
    func plainTextCRLF() {
        let result = PlaylistTransfer.parsePlainText("\(rickID)\r\n\(secondID)\r\n")
        #expect(result.candidates.map(\.videoId) == [rickID, secondID])
    }

    @Test("Malformed lines are skipped with reasons and 1-based line numbers")
    func malformedLines() {
        let text = """
            https://www.youtube.com/watch?v=\(rickID)
            https://example.com/watch?v=\(secondID)
            not a url at all
            abc123
            dQw4w9WgXc!
            https://vimeo.com/12345
            """
        let result = PlaylistTransfer.parsePlainText(text)
        #expect(result.candidates.map(\.videoId) == [rickID])
        #expect(result.skipped.map(\.line) == [2, 3, 4, 5, 6])
        #expect(result.skipped.first?.reason == "Not a recognizable YouTube video URL.")
        #expect(result.skipped[1].reason.contains("11-character"))
        #expect(result.skipped[2].reason.contains("11-character"))
        #expect(result.skipped[3].reason == "Not a valid video ID.")
        #expect(result.skipped.last?.reason == "Not a recognizable YouTube video URL.")
    }

    @Test("Auto-detect: M3U and text both parse; empty/non-text input throws")
    func autoDetect() throws {
        let m3u = try PlaylistTransfer.parse(text: "#EXTM3U\nhttps://youtu.be/\(rickID)\n")
        #expect(m3u.candidates.map(\.videoId) == [rickID])

        let text = try PlaylistTransfer.parse(data: Data("\(secondID)\n".utf8))
        #expect(text.candidates.map(\.videoId) == [secondID])

        #expect(throws: PlaylistTransfer.TransferError.emptyInput) {
            _ = try PlaylistTransfer.parse(text: "  \n ")
        }
        #expect(throws: PlaylistTransfer.TransferError.notText) {
            _ = try PlaylistTransfer.parse(data: Data([0xFF, 0xFE, 0x00, 0x01]))
        }
    }

    // MARK: Dedupe + preview

    @Test("Dedupe upgrades a title-less first occurrence with a later EXTINF title")
    func dedupeTitleUpgrade() throws {
        let m3u = """
            #EXTM3U
            https://www.youtube.com/watch?v=\(rickID)
            #EXTINF:212,Late Title
            https://youtu.be/\(rickID)?si=x
            """
        let result = try PlaylistTransfer.parseM3U(text: m3u)
        #expect(result.candidates.count == 1)
        #expect(result.duplicateCount == 1)
        #expect(result.candidates.first?.title == "Late Title")
        #expect(result.candidates.first?.durationSeconds == 212)
    }

    @Test("Preview carries every candidate to import plus skipped/duplicates")
    func previewSplit() {
        let parsed = PlaylistTransfer.ParseResult(
            candidates: [
                PlaylistTransfer.Candidate(videoId: rickID, title: "Rick"),
                PlaylistTransfer.Candidate(videoId: secondID),
            ],
            skipped: [
                PlaylistTransfer.Skipped(line: 4, source: "junk", reason: "Not a valid video ID.")
            ],
            duplicateCount: 2)
        let preview = PlaylistTransfer.preview(parsed)
        #expect(preview.toImport.map(\.videoId) == [rickID, secondID])
        #expect(preview.toImport.map(\.displayTitle) == ["Rick", secondID])
        #expect(preview.skipped.count == 1)
        #expect(preview.duplicateCount == 2)
    }

    // MARK: Export round-trips

    @Test("M3U export round-trips IDs, titles (with commas) and durations")
    func m3uRoundTrip() throws {
        let entries = [
            PlaylistTransfer.ExportEntry(
                videoId: rickID, title: "Never Gonna Give You Up, Official", durationSeconds: 212),
            PlaylistTransfer.ExportEntry(videoId: secondID, title: "Second Video", durationSeconds: nil),
            PlaylistTransfer.ExportEntry(videoId: thirdID, title: "", durationSeconds: 61),
            PlaylistTransfer.ExportEntry(videoId: "not-valid", title: "Dropped"),
            PlaylistTransfer.ExportEntry(videoId: rickID, title: "Duplicate dropped"),
        ]
        let m3u = PlaylistTransfer.exportM3U(entries: entries)
        #expect(m3u.hasPrefix("#EXTM3U\n#EXTINF:212,Never Gonna Give You Up, Official\n"))
        #expect(m3u.contains("#EXTINF:-1,Second Video\n"))
        // Empty title falls back to the video ID.
        #expect(m3u.contains("#EXTINF:61,\(thirdID)\n"))
        let parsed = try PlaylistTransfer.parseM3U(text: m3u)
        #expect(parsed.candidates.map(\.videoId) == [rickID, secondID, thirdID])
        #expect(parsed.candidates.first?.title == "Never Gonna Give You Up, Official")
        #expect(parsed.candidates.first?.durationSeconds == 212)
        #expect(parsed.candidates[1].durationSeconds == nil)
        #expect(parsed.candidates.last?.title == thirdID)
        #expect(parsed.skipped.isEmpty)
    }

    @Test("Text export round-trips IDs (titles are dropped by design)")
    func textRoundTrip() throws {
        let entries = [
            PlaylistTransfer.ExportEntry(videoId: rickID, title: "Rick"),
            PlaylistTransfer.ExportEntry(videoId: secondID, title: "Second"),
        ]
        let text = PlaylistTransfer.exportPlainText(entries: entries)
        #expect(text == "https://www.youtube.com/watch?v=\(rickID)\nhttps://www.youtube.com/watch?v=\(secondID)\n")
        let parsed = try PlaylistTransfer.parse(text: text)
        #expect(parsed.candidates.map(\.videoId) == [rickID, secondID])
        #expect(parsed.candidates.allSatisfy { $0.title == nil })
    }

    @Test("M3U writer flattens newlines in titles so one entry stays two lines")
    func m3uTitleFlattening() {
        let entries = [
            PlaylistTransfer.ExportEntry(videoId: rickID, title: "Line one\nLine two\r\nLine three")
        ]
        let m3u = PlaylistTransfer.exportM3U(entries: entries)
        #expect(m3u.components(separatedBy: "\n").count == 4)
        #expect(m3u.contains("#EXTINF:-1,Line one Line two Line three\n"))
    }

    @Test("Export of an empty/invalid-only list yields a bare M3U header and empty text")
    func emptyExport() throws {
        let entries = [PlaylistTransfer.ExportEntry(videoId: "nope", title: "x")]
        #expect(PlaylistTransfer.exportM3U(entries: entries) == "#EXTM3U\n")
        #expect(PlaylistTransfer.exportPlainText(entries: entries).isEmpty)
        let parsed = try PlaylistTransfer.parseM3U(text: PlaylistTransfer.exportM3U(entries: entries))
        #expect(parsed.candidates.isEmpty)
        #expect(parsed.skipped.isEmpty)
    }

    @Test("Export entries from videos and local playlists")
    func exportEntryMapping() {
        let videos = [
            Video(id: rickID, title: "Rick", channelTitle: "", duration: 212),
            Video(id: secondID, title: "Second", channelTitle: ""),
        ]
        let fromVideos = PlaylistTransfer.exportEntries(from: videos)
        #expect(fromVideos.map(\.videoId) == [rickID, secondID])
        #expect(fromVideos.first?.title == "Rick")
        #expect(fromVideos.first?.durationSeconds == 212)
        #expect(fromVideos.last?.durationSeconds == nil)

        let local = LocalPlaylist(title: "Mine", videoIds: [rickID, secondID])
        let fromLocal = PlaylistTransfer.exportEntries(from: local)
        #expect(fromLocal.map(\.videoId) == [rickID, secondID])
        #expect(fromLocal.allSatisfy { $0.title == $0.videoId && $0.durationSeconds == nil })
    }

    @Test("Video ID validation matches YouTubeLinkHandler")
    func videoIDValidation() {
        #expect(PlaylistTransfer.isValidVideoID(rickID))
        #expect(PlaylistTransfer.isValidVideoID(thirdID))
        #expect(!PlaylistTransfer.isValidVideoID("dQw4w9WgXc"))  // 10 chars
        #expect(!PlaylistTransfer.isValidVideoID("dQw4w9WgXcQ!"))  // 12 chars / bad charset
        #expect(!PlaylistTransfer.isValidVideoID("https://youtu.be/\(rickID)"))
        #expect(!PlaylistTransfer.isValidVideoID(""))
    }
}
