import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - Player payload format parsing tests (V5 sizes)
//
// Pins `InnerTubeAPI.videoFormat(from:)`, the shared muxed/adaptive
// format-dictionary parser: string `contentLength`/`approxDurationMs`
// decoding plus tolerant handling of absent/malformed values (old
// payloads without the keys must keep decoding). No network.

@Suite("VideoFormat parser sizes (V5)")
struct VideoFormatParserSizeTests {

    @Test("contentLength defaults to nil for hand-built formats (existing call sites unchanged)")
    func contentLengthDefaultsToNil() {
        let format = VideoFormat(label: "720p", width: 1280, height: 720, fps: 30, mimeType: "video/mp4")
        #expect(format.contentLength == nil)
        #expect(format.approxDurationMs == nil)
    }

    // MARK: - Player payload format parsing (V5 sizes)

    /// One `streamingData` format dictionary in the shape the player
    /// endpoint returns (string `contentLength`/`approxDurationMs`, see
    /// `docs/research/yt-dlp.md` §6).
    private func playerFormatDictionary(extra: [String: Any] = [:]) -> [String: Any] {
        var dict: [String: Any] = [
            "itag": 22,
            "url": "https://cdn.example.com/videoplayback?itag=22",
            "mimeType": "video/mp4; codecs=\"avc1.42001E, mp4a.40.2\"",
            "bitrate": 2_000_000,
            "width": 1280,
            "height": 720,
            "qualityLabel": "720p",
            "fps": 30,
        ]
        for (key, value) in extra { dict[key] = value }
        return dict
    }

    @Test("parser decodes string contentLength and approxDurationMs")
    func parserDecodesStringSizes() throws {
        let format = try #require(
            InnerTubeAPI.videoFormat(
                from: playerFormatDictionary(
                    extra: ["contentLength": "42000000", "approxDurationMs": "61234"])))
        #expect(format.contentLength == 42_000_000)
        #expect(format.approxDurationMs == 61_234)
        #expect(format.height == 720)
        #expect(format.bitrate == 2_000_000)
    }

    @Test("parser tolerates absent size keys (old payloads still decode)")
    func parserToleratesAbsentSizes() throws {
        let format = try #require(InnerTubeAPI.videoFormat(from: playerFormatDictionary()))
        #expect(format.contentLength == nil)
        #expect(format.approxDurationMs == nil)
        #expect(format.height == 720)
    }

    @Test("parser tolerates malformed and negative size strings as unknown")
    func parserToleratesMalformedSizes() throws {
        for bad in ["abc", "12x", "", "  ", "-5"] {
            let format = try #require(
                InnerTubeAPI.videoFormat(from: playerFormatDictionary(extra: ["contentLength": bad])))
            #expect(format.contentLength == nil, "value \(bad) must decode as unknown size")
        }
        let format = try #require(
            InnerTubeAPI.videoFormat(
                from: playerFormatDictionary(extra: ["approxDurationMs": "soon"])))
        #expect(format.approxDurationMs == nil)
    }

    @Test("parser accepts numeric size values too")
    func parserAcceptsNumericSizes() throws {
        let intFormat = try #require(
            InnerTubeAPI.videoFormat(from: playerFormatDictionary(extra: ["contentLength": 12345])))
        #expect(intFormat.contentLength == 12_345)
        let int64Format = try #require(
            InnerTubeAPI.videoFormat(from: playerFormatDictionary(extra: ["contentLength": Int64(9) << 40])))
        #expect(int64Format.contentLength == Int64(9) << 40)
    }
}
