import AVFoundation
import CoreGraphics
import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// Download metadata embedding (V3): pure mapping + graceful-failure paths.
// The passthrough rewrite itself needs real media files, so these tests
// cover the testable seams: metadata-item construction (title/artist/
// album-artist/artwork mapping and missing-artwork degradation), the
// artwork candidate ladder, JPEG encoding of a generated image, and the
// rewrite's refusal to touch an unreadable input. No network, no sleeps.

@Suite("Download metadata mapping")
struct DownloadMetadataMappingTests {

    private func itemsByIdentifier(
        title: String, channelTitle: String, artworkData: Data?
    ) -> [String: AVMetadataItem] {
        let items = DownloadMetadataEmbedder.metadataItems(
            title: title, channelTitle: channelTitle, artworkData: artworkData)
        return Dictionary(
            items.map { ($0.identifier?.rawValue ?? "", $0) },
            uniquingKeysWith: { first, _ in first })
    }

    @Test("title/artist/album-artist/artwork map to iTunes metadata identifiers")
    func fullMapping() {
        let artwork = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
        let byID = itemsByIdentifier(
            title: "My Song", channelTitle: "My Channel", artworkData: artwork)

        #expect(byID.count == 4)
        #expect((byID["itsk/%A9nam"]?.value as? String) == "My Song")
        #expect((byID["itsk/%A9ART"]?.value as? String) == "My Channel")
        #expect((byID["itsk/aART"]?.value as? String) == "My Channel")
        #expect((byID["itsk/covr"]?.value as? Data) == artwork)
    }

    @Test("missing artwork degrades to text-only tags")
    func missingArtworkDegrades() {
        for artwork in [nil, Data()] as [Data?] {
            let byID = itemsByIdentifier(
                title: "My Song", channelTitle: "My Channel", artworkData: artwork)
            #expect(byID.count == 3)
            #expect(byID["itsk/covr"] == nil)
            #expect((byID["itsk/%A9nam"]?.value as? String) == "My Song")
            #expect((byID["itsk/aART"]?.value as? String) == "My Channel")
        }
    }

    @Test("empty title/channel are omitted, whitespace trimmed")
    func emptyFieldsOmitted() {
        let byID = itemsByIdentifier(
            title: "  ", channelTitle: "  Chan  ", artworkData: nil)
        #expect(byID.count == 2)
        #expect(byID["itsk/%A9nam"] == nil)
        #expect((byID["itsk/%A9ART"]?.value as? String) == "Chan")

        let nothing = DownloadMetadataEmbedder.metadataItems(
            title: "", channelTitle: "", artworkData: nil)
        #expect(nothing.isEmpty)
    }

    @Test("artwork candidates: best-first ladder, de-duplicated")
    func artworkCandidateLadder() {
        let sdURL = URL(string: "https://i.ytimg.com/vi/abc123/sddefault.jpg")
        let video = Video(
            id: "abc123", title: "T", channelTitle: "C", thumbnailURL: sdURL)
        let candidates = DownloadMetadataEmbedder.artworkCandidates(for: video)

        #expect(candidates.first?.absoluteString == "https://i.ytimg.com/vi/abc123/maxresdefault.jpg")
        #expect(candidates.filter { $0 == sdURL }.count == 1)
        #expect(
            candidates.map(\.absoluteString) == [
                "https://i.ytimg.com/vi/abc123/maxresdefault.jpg",
                "https://i.ytimg.com/vi/abc123/sddefault.jpg",
                "https://i.ytimg.com/vi/abc123/hqdefault.jpg",
                "https://i.ytimg.com/vi/abc123/mqdefault.jpg",
            ])
    }

    @Test("JPEG encoding of a generated image yields JPEG bytes")
    func jpegEncoding() throws {
        let width = 4
        let height = 4
        let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())

        let data = try #require(DownloadMetadataEmbedder.jpegData(from: image))
        #expect(data.count > 2)
        #expect(Array(data.prefix(2)) == [0xFF, 0xD8])
    }
}

@Suite("Download metadata rewrite failures")
struct DownloadMetadataRewriteFailureTests {

    private func tempURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("DownloadMetadataTests-\(UUID().uuidString)-\(name)")
    }

    @Test("rewrite of a nonexistent input throws and creates no output")
    func nonexistentInput() async {
        let input = tempURL("missing.m4a")
        let output = tempURL("tagged.m4a")
        var threw = false
        do {
            try await DownloadMetadataEmbedder.rewritePassthrough(
                .init(
                    inputURL: input, outputURL: output, fileType: .m4a,
                    metadataItems: DownloadMetadataEmbedder.metadataItems(
                        title: "T", channelTitle: "C", artworkData: nil)))
        } catch {
            threw = true
        }
        #expect(threw)
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test("rewrite of garbage bytes throws and leaves the input untouched")
    func garbageInputPreserved() async throws {
        let input = tempURL("garbage.m4a")
        let output = tempURL("tagged.m4a")
        let garbage = Data("definitely not media".utf8)
        try garbage.write(to: input)
        defer { try? FileManager.default.removeItem(at: input) }
        defer { try? FileManager.default.removeItem(at: output) }

        var threw = false
        do {
            try await DownloadMetadataEmbedder.rewritePassthrough(
                .init(
                    inputURL: input, outputURL: output, fileType: .m4a,
                    metadataItems: DownloadMetadataEmbedder.metadataItems(
                        title: "T", channelTitle: "C", artworkData: nil)))
        } catch {
            threw = true
        }
        #expect(threw)
        #expect(try Data(contentsOf: input) == garbage)
    }
}
