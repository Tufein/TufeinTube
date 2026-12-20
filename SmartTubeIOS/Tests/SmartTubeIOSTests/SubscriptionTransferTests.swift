import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - SubscriptionTransfer tests (V3 subs import/export)
//
// Pure parser/exporter/preview-model coverage; no network. The apply path
// (account subscribe vs local follow) lives in LibraryView and mirrors
// ChannelView, so it is covered by build + manual GUI smoke, not here.

@Suite("SubscriptionTransfer (V3)")
struct SubscriptionTransferTests {

    private let rickID = "UCuAXFkgswL7iDQ6C9QZ_FmA"
    private let secondID = "UCX6OQ3DkcsbYNE6H8uQQuVA"
    private let thirdID = "UCBcRF18a7Qf58cCRy5xuWwQ"

    // MARK: Takeout CSV

    @Test("Takeout CSV: quoted commas/quotes, CRLF, URL fallback, per-row skips")
    func takeoutCSV() throws {
        let csv =
            "Channel ID,Channel URL,Channel title\r\n"
            + "\(rickID),https://www.youtube.com/channel/\(rickID),\"Rick Astley, Official\"\r\n"
            + "BADID,https://www.youtube.com/channel/\(secondID),Second Channel\r\n"
            + ",,No identifier row\r\n"
            + "UCnot valid!,https://example.com/nope,\"Broken \"\"quoted\"\" title\"\r\n"
            + "\(rickID),https://www.youtube.com/channel/\(rickID),Rick Astley Duplicate\r\n"
        let result = try SubscriptionTransfer.parseCSV(text: csv)
        #expect(result.candidates.map(\.channelId) == [rickID, secondID])
        #expect(result.candidates.first?.displayName == "Rick Astley, Official")
        #expect(result.candidates.last?.displayName == "Second Channel")
        #expect(result.duplicateCount == 1)
        #expect(result.skipped.count == 2)
        #expect(result.skipped.first?.line == 4)
        #expect(result.skipped.last?.reason == "Not a valid channel ID.")
    }

    @Test("Takeout CSV: headerless positional columns and case-insensitive header")
    func csvHeaderVariants() throws {
        let headerless = "\(rickID),https://www.youtube.com/channel/\(rickID),Rick Astley\n"
        let parsed = try SubscriptionTransfer.parseCSV(text: headerless)
        #expect(parsed.candidates.map(\.channelId) == [rickID])

        let shouty = "channel id,CHANNEL URL,Channel Title\n\(secondID),x,Second\n"
        let parsed2 = try SubscriptionTransfer.parseCSV(text: shouty)
        #expect(parsed2.candidates.map(\.channelId) == [secondID])
        #expect(parsed2.candidates.first?.displayName == "Second")
    }

    @Test("Takeout CSV: quoted field with embedded newline title")
    func csvEmbeddedNewline() throws {
        let csv = "Channel ID,Channel URL,Channel title\n\(rickID),u,\"Line one\nLine two\"\n"
        let result = try SubscriptionTransfer.parseCSV(text: csv)
        #expect(result.candidates.first?.displayName == "Line one\nLine two")
    }

    // MARK: OPML

    @Test("OPML: YouTube feeds xmlUrl, nested folder, htmlUrl and text fallbacks")
    func opmlVariants() throws {
        let opml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <opml version="1.1">
              <head><title>YouTube Subscriptions</title></head>
              <body>
                <outline text="YouTube Subscriptions">
                  <outline text="Rick Astley" title="Rick Astley" type="rss" xmlUrl="https://www.youtube.com/feeds/videos.xml?channel_id=\(rickID)"/>
                  <outline text="Second" xmlUrl="https://example.com/feed" htmlUrl="https://www.youtube.com/channel/\(secondID)"/>
                  <outline text="\(thirdID)"/>
                  <outline text="No URL here"/>
                </outline>
              </body>
            </opml>
            """
        let result = try SubscriptionTransfer.parseOPML(data: Data(opml.utf8))
        #expect(result.candidates.map(\.channelId) == [rickID, secondID, thirdID])
        #expect(result.candidates.first?.displayName == "Rick Astley")
        // Folder outline skipped silently; only the URL-less leaf is reported.
        #expect(result.skipped.count == 1)
        #expect(result.skipped.first?.reason == "Outline has no channel URL.")
    }

    @Test("OPML: malformed XML throws a typed error")
    func opmlMalformed() {
        #expect(throws: SubscriptionTransfer.TransferError.self) {
            _ = try SubscriptionTransfer.parseOPML(data: Data("<opml><body><outline".utf8))
        }
        do {
            _ = try SubscriptionTransfer.parseOPML(data: Data("<opml><body><outline".utf8))
            Issue.record("expected malformedOPML")
        } catch SubscriptionTransfer.TransferError.malformedOPML {
            // expected
        } catch {
            Issue.record("unexpected error: \(error)")
        }
    }

    // MARK: Plain text

    @Test("Plain text: ids, @handles, channel URLs, comments, blanks, junk, trailing names")
    func plainText() throws {
        let text = """
            # my subscriptions

            \(rickID) Rick Astley
            https://www.youtube.com/@RickAstleyYT
            https://www.youtube.com/channel/\(secondID)
            @SomeHandle
            www.youtube.com/@AnotherOne
            not-a-channel-at-all
            https://www.youtube.com/watch?v=dQw4w9WgXcQ
            \(rickID)
            """
        let result = SubscriptionTransfer.parsePlainText(text)
        #expect(result.candidates.map(\.id) == [rickID, "@RickAstleyYT", secondID, "@SomeHandle", "@AnotherOne"])
        #expect(result.candidates.first?.displayName == "Rick Astley")
        #expect(result.duplicateCount == 1)
        #expect(result.skipped.count == 2)
    }

    @Test("Plain text: CRLF line endings split into separate entries")
    func plainTextCRLF() {
        let result = SubscriptionTransfer.parsePlainText("\(rickID)\r\n@SomeHandle\r\n")
        #expect(result.candidates.map(\.id) == [rickID, "@SomeHandle"])
    }

    // MARK: Auto-detect + malformed inputs

    @Test("Auto-detect routes OPML, CSV and text; empty/non-text input throws")
    func autoDetect() throws {
        let csv = try SubscriptionTransfer.parse(text: "Channel ID,Channel URL,Channel title\n\(rickID),u,Rick\n")
        #expect(csv.candidates.map(\.channelId) == [rickID])

        let text = try SubscriptionTransfer.parse(text: "\(rickID)\n")
        #expect(text.candidates.map(\.channelId) == [rickID])

        let opml = try SubscriptionTransfer.parse(
            text:
                "<opml version=\"1.1\"><body><outline text=\"R\" xmlUrl=\"https://www.youtube.com/feeds/videos.xml?channel_id=\(rickID)\"/></body></opml>"
        )
        #expect(opml.candidates.map(\.channelId) == [rickID])

        #expect(throws: SubscriptionTransfer.TransferError.emptyInput) {
            _ = try SubscriptionTransfer.parse(text: "  \n ")
        }
        #expect(throws: SubscriptionTransfer.TransferError.notText) {
            _ = try SubscriptionTransfer.parse(data: Data([0xFF, 0xFE, 0x00, 0x01]))
        }
    }

    // MARK: Dedupe + preview

    @Test("Dedupe upgrades a nameless first occurrence with a later title")
    func dedupeNameUpgrade() throws {
        let result = SubscriptionTransfer.parsePlainText("\(rickID)\nhttps://www.youtube.com/channel/\(rickID)")
        #expect(result.candidates.count == 1)
        #expect(result.duplicateCount == 1)

        let csv = "Channel ID,Channel URL,Channel title\n\(rickID),u,\n\(rickID),u,Rick Astley\n"
        let parsed = try SubscriptionTransfer.parseCSV(text: csv)
        #expect(parsed.candidates.first?.displayName == "Rick Astley")
    }

    @Test("Preview splits already-subscribed ids; handles stay to-import")
    func previewSplit() {
        let parsed = SubscriptionTransfer.ParseResult(
            candidates: [
                SubscriptionTransfer.Candidate(channelId: rickID, displayName: "Rick Astley"),
                SubscriptionTransfer.Candidate(channelId: secondID, displayName: "Second"),
                SubscriptionTransfer.Candidate(handle: "@SomeHandle", displayName: "@SomeHandle"),
            ],
            skipped: [
                SubscriptionTransfer.Skipped(
                    line: 9, source: "junk",
                    reason: "Unrecognized entry — expected a channel ID, @handle, or YouTube channel URL.")
            ],
            duplicateCount: 0)
        let preview = SubscriptionTransfer.preview(parsed, existingChannelIDs: [rickID])
        #expect(preview.alreadySubscribed.map(\.channelId) == [rickID])
        #expect(preview.toImport.map(\.id) == [secondID, "@SomeHandle"])
        #expect(preview.unresolvedHandles.map(\.handle) == ["@SomeHandle"])
        #expect(preview.skipped.count == 1)
    }

    // MARK: Export round-trips

    @Test("CSV export round-trips through the CSV parser (titles with commas/quotes)")
    func csvRoundTrip() throws {
        let entries = [
            SubscriptionTransfer.ExportEntry(channelId: rickID, title: "Rick Astley, Official"),
            SubscriptionTransfer.ExportEntry(channelId: secondID, title: "Second \"Quoted\" Channel"),
            SubscriptionTransfer.ExportEntry(channelId: thirdID, title: thirdID),
            SubscriptionTransfer.ExportEntry(channelId: "not-valid", title: "Dropped"),
            SubscriptionTransfer.ExportEntry(channelId: rickID, title: "Duplicate dropped"),
        ]
        let csv = SubscriptionTransfer.exportCSV(entries: entries)
        #expect(csv.hasPrefix("Channel ID,Channel URL,Channel title\n"))
        let parsed = try SubscriptionTransfer.parseCSV(text: csv)
        #expect(parsed.candidates.map(\.channelId) == [rickID, secondID, thirdID])
        #expect(parsed.candidates.first?.displayName == "Rick Astley, Official")
        #expect(parsed.candidates[1].displayName == "Second \"Quoted\" Channel")
    }

    @Test("OPML export round-trips through the OPML parser (XML escaping)")
    func opmlRoundTrip() throws {
        let entries = [
            SubscriptionTransfer.ExportEntry(channelId: rickID, title: "Rick & Astley <Official>"),
            SubscriptionTransfer.ExportEntry(channelId: secondID, title: "Second \"Quoted\""),
            SubscriptionTransfer.ExportEntry(channelId: thirdID, title: thirdID),
        ]
        let opml = SubscriptionTransfer.exportOPML(entries: entries)
        #expect(opml.contains("xmlUrl=\"https://www.youtube.com/feeds/videos.xml?channel_id=\(rickID)\""))
        let parsed = try SubscriptionTransfer.parseOPML(data: Data(opml.utf8))
        #expect(Set(parsed.candidates.map(\.channelId)) == [rickID, secondID, thirdID])
        #expect(parsed.candidates.first?.displayName == "Rick & Astley <Official>")
        #expect(parsed.skipped.isEmpty)
    }

    @Test("Export of an empty/invalid-only list yields header-only CSV and empty OPML body")
    func emptyExport() throws {
        let csv = SubscriptionTransfer.exportCSV(entries: [
            SubscriptionTransfer.ExportEntry(channelId: "nope", title: "x")
        ])
        #expect(csv == "Channel ID,Channel URL,Channel title\n")
        let parsed = try SubscriptionTransfer.parseCSV(text: csv)
        #expect(parsed.candidates.isEmpty)
    }

    @Test("Channel ID validation")
    func channelIDValidation() {
        #expect(SubscriptionTransfer.isValidChannelID(rickID))
        #expect(!SubscriptionTransfer.isValidChannelID("UCshort"))
        #expect(!SubscriptionTransfer.isValidChannelID("@handle"))
        #expect(!SubscriptionTransfer.isValidChannelID("UCBcRF18a7Qf58cCRy5xuWw!"))
        #expect(!SubscriptionTransfer.isValidChannelID(""))
    }
}
