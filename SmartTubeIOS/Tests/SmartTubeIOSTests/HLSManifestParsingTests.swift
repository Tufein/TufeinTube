import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - HLSManifestParsingTests (WS4 step 1 characterization)
//
// Pins the CURRENT behavior of the five helpers extracted from
// `PlaybackViewModel+Fallback.swift` into `HLSManifestParsing` (bodies in
// SmartTubeIOSCore, untouched). Where current behavior is surprising, the
// test pins it and says so — WS4 step 1 must not "fix" any of it.
// Existing Core-level coverage lives in HLSManifestParserTests /
// PlaybackQualityTests; this suite pins the Fallback-facing surface.

@Suite("HLS Manifest Parsing")
struct HLSManifestParsingTests {

    /// The variant parsers resolve relative URIs against
    /// `baseURL.deletingLastPathComponent()`, so `baseURL` is the master
    /// manifest's own URL, not its containing directory.
    private let manifestURL = URL(string: "https://cdn.example.com/hls/master.m3u8")!
    private let directoryURL = URL(string: "https://cdn.example.com/hls/")!

    // MARK: - extractQuotedHLSAttribute

    @Test("quoted attribute returns its value")
    func extractQuoted_basic_returnsValue() {
        let line = "#EXT-X-MEDIA:TYPE=AUDIO,LANGUAGE=\"en\",NAME=\"English\""
        #expect(HLSManifestParsing.extractQuotedHLSAttribute("LANGUAGE", from: line) == "en")
        #expect(HLSManifestParsing.extractQuotedHLSAttribute("NAME", from: line) == "English")
    }

    @Test("missing attribute returns nil")
    func extractQuoted_missing_returnsNil() {
        #expect(HLSManifestParsing.extractQuotedHLSAttribute("LANGUAGE", from: "#EXT-X-MEDIA:TYPE=AUDIO") == nil)
    }

    @Test("unquoted attribute value returns nil (quotes are required)")
    func extractQuoted_unquoted_returnsNil() {
        // Pinned quirk: no fallback to unquoted values.
        #expect(HLSManifestParsing.extractQuotedHLSAttribute("LANGUAGE", from: "LANGUAGE=en") == nil)
    }

    @Test("empty quoted value returns empty string, not nil")
    func extractQuoted_emptyValue_returnsEmptyString() {
        // `?.isEmpty == true` pins both halves: non-nil (nil would make the
        // chain nil) and zero-length.
        #expect(HLSManifestParsing.extractQuotedHLSAttribute("LANGUAGE", from: "LANGUAGE=\"\"")?.isEmpty == true)
    }

    @Test("unterminated quote returns nil")
    func extractQuoted_unterminated_returnsNil() {
        #expect(HLSManifestParsing.extractQuotedHLSAttribute("LANGUAGE", from: "LANGUAGE=\"en") == nil)
    }

    @Test("value containing '=' is returned whole")
    func extractQuoted_valueWithEquals_returnsWhole() {
        #expect(
            HLSManifestParsing.extractQuotedHLSAttribute("YT-EXT-XTAGS", from: "YT-EXT-XTAGS=\"abc=def\"") == "abc=def")
    }

    @Test("first occurrence of a repeated attribute wins")
    func extractQuoted_repeated_firstWins() {
        let line = "LANGUAGE=\"en\",LANGUAGE=\"fr\""
        #expect(HLSManifestParsing.extractQuotedHLSAttribute("LANGUAGE", from: line) == "en")
    }

    @Test("no attribute-boundary check: AGE matches inside LANGUAGE")
    func extractQuoted_substringName_matchesInsideLongerName() {
        // Pinned quirk: matching is a plain substring search for `NAME="`,
        // so a suffix of a longer attribute name matches that attribute.
        let line = "#EXT-X-MEDIA:LANGUAGE=\"en\""
        #expect(HLSManifestParsing.extractQuotedHLSAttribute("AGE", from: line) == "en")
    }

    // MARK: - parseHLSAudioLanguages

    @Test("empty manifest returns no tracks")
    func audioLanguages_empty_returnsEmpty() {
        #expect(HLSManifestParsing.parseHLSAudioLanguages(from: "").isEmpty)
    }

    @Test("variants without YT-EXT-AUDIO-CONTENT-ID return no tracks")
    func audioLanguages_noContentID_returnsEmpty() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1280x720
            https://example.com/720p.m3u8
            """
        #expect(HLSManifestParsing.parseHLSAudioLanguages(from: manifest).isEmpty)
    }

    @Test("dubbed tracks get a synthetic Original prepended when no variant is marked original")
    func audioLanguages_dubbedTracks_prependsSyntheticOriginal() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1280x720
            https://example.com/original.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720,YT-EXT-AUDIO-CONTENT-ID="ja-JP.1"
            https://example.com/ja.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720,YT-EXT-AUDIO-CONTENT-ID="fr.2"
            https://example.com/fr.m3u8
            """
        let tracks = HLSManifestParsing.parseHLSAudioLanguages(from: manifest)
        #expect(tracks.count == 3)
        // Synthetic Original: first, isOriginal, nil contentID (hardcoded values).
        #expect(tracks[0].id == "yt-original-audio")
        #expect(tracks[0].name == "Original")
        #expect(tracks[0].languageCode == "original")
        #expect(tracks[0].isOriginal)
        #expect(tracks[0].contentID == nil)
        // Language code is the content ID up to the last "."; dubbed order is
        // by localized name, so pin the set, not the order.
        #expect(Set(tracks.dropFirst().map(\.languageCode)) == ["ja-JP", "fr"])
        #expect(Set(tracks.dropFirst().map(\.contentID)) == ["ja-JP.1", "fr.2"])
        #expect(tracks.dropFirst().allSatisfy { !$0.isOriginal })
    }

    @Test("content ID without a dot uses the whole ID as language code")
    func audioLanguages_contentIDWithoutDot_usesWholeID() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720,YT-EXT-AUDIO-CONTENT-ID="fr"
            https://example.com/fr.m3u8
            """
        let tracks = HLSManifestParsing.parseHLSAudioLanguages(from: manifest)
        #expect(tracks.count == 2)  // fr + synthetic Original
        #expect(tracks.contains { $0.languageCode == "fr" && $0.contentID == "fr" })
    }

    @Test("same content ID at multiple heights is deduplicated")
    func audioLanguages_duplicateContentID_deduplicated() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,YT-EXT-AUDIO-CONTENT-ID="ja-JP.1"
            https://example.com/1080p_ja.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720,YT-EXT-AUDIO-CONTENT-ID="ja-JP.1"
            https://example.com/720p_ja.m3u8
            """
        let tracks = HLSManifestParsing.parseHLSAudioLanguages(from: manifest)
        #expect(tracks.count == 2)  // one ja-JP + synthetic Original
        #expect(tracks.filter { $0.languageCode == "ja-JP" }.count == 1)
    }

    @Test("unquoted content ID is ignored (asymmetry with parseHLSVariantURLsForLanguage)")
    func audioLanguages_unquotedContentID_returnsEmpty() {
        // Pinned quirk: this parser requires the quoted form via
        // extractQuotedHLSAttribute, unlike parseHLSVariantURLsForLanguage
        // which also accepts the unquoted form.
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720,YT-EXT-AUDIO-CONTENT-ID=es-ES.1
            https://example.com/es.m3u8
            """
        #expect(HLSManifestParsing.parseHLSAudioLanguages(from: manifest).isEmpty)
    }

    @Test("empty quoted content ID is ignored")
    func audioLanguages_emptyContentID_returnsEmpty() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720,YT-EXT-AUDIO-CONTENT-ID=""
            https://example.com/es.m3u8
            """
        #expect(HLSManifestParsing.parseHLSAudioLanguages(from: manifest).isEmpty)
    }

    @Test("XTAGS marking acont=original suppresses the synthetic Original")
    func audioLanguages_xtagsOriginal_noSynthetic() {
        let xtags = Data("acont=original lang=en-US".utf8).base64EncodedString()
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720,YT-EXT-AUDIO-CONTENT-ID="en-US.4",YT-EXT-XTAGS="\(xtags)"
            https://example.com/en.m3u8
            """
        let tracks = HLSManifestParsing.parseHLSAudioLanguages(from: manifest)
        #expect(tracks.count == 1)
        #expect(tracks[0].isOriginal)
        #expect(tracks[0].contentID == "en-US.4")
        #expect(tracks[0].languageCode == "en-US")
    }

    @Test("XTAGS marking acont=dubbed-auto leaves isOriginal false and synthesizes Original")
    func audioLanguages_xtagsDubbed_marksNotOriginal() {
        let xtags = Data("acont=dubbed-auto lang=es-ES".utf8).base64EncodedString()
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720,YT-EXT-AUDIO-CONTENT-ID="es-ES.1",YT-EXT-XTAGS="\(xtags)"
            https://example.com/es.m3u8
            """
        let tracks = HLSManifestParsing.parseHLSAudioLanguages(from: manifest)
        #expect(tracks.count == 2)
        #expect(tracks[0].id == "yt-original-audio")
        #expect(tracks[1].isOriginal == false)
        #expect(tracks[1].languageCode == "es-ES")
    }

    @Test("undecodable XTAGS leaves isOriginal false")
    func audioLanguages_xtagsInvalid_marksNotOriginal() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720,YT-EXT-AUDIO-CONTENT-ID="es-ES.1",YT-EXT-XTAGS="!!!"
            https://example.com/es.m3u8
            """
        let tracks = HLSManifestParsing.parseHLSAudioLanguages(from: manifest)
        #expect(tracks.count == 2)
        #expect(tracks[0].id == "yt-original-audio")
        #expect(tracks[1].isOriginal == false)
    }

    @Test("CRLF line endings still extract dubbed tracks")
    func audioLanguages_crlf_stillParses() {
        let manifest = [
            "#EXTM3U",
            "#EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720,YT-EXT-AUDIO-CONTENT-ID=\"es-ES.1\"",
            "https://example.com/es.m3u8",
        ].joined(separator: "\r\n")
        let tracks = HLSManifestParsing.parseHLSAudioLanguages(from: manifest)
        #expect(
            tracks.map(\.languageCode) == ["original", "es-ES"] || Set(tracks.map(\.contentID)) == [nil, "es-ES.1"])
        #expect(tracks.count == 2)
    }

    // MARK: - parseHLSVariantURLsForLanguage

    @Test("nil content ID returns only variants without a content ID")
    func variantURLs_nilContentID_originalOnly() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
            original_1080p.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1280x720,YT-EXT-AUDIO-CONTENT-ID="es-ES.1"
            dubbed_720p.m3u8
            """
        let result = HLSManifestParsing.parseHLSVariantURLsForLanguage(nil, from: manifest, baseURL: manifestURL)
        #expect(result == [1080: URL(string: "https://cdn.example.com/hls/original_1080p.m3u8")!])
    }

    @Test("matching content ID returns only that dubbed track's variants")
    func variantURLs_matchingContentID_dubbedOnly() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
            original_1080p.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,YT-EXT-AUDIO-CONTENT-ID="es-ES.1"
            dubbed_1080p.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=854x480,YT-EXT-AUDIO-CONTENT-ID="es-ES.1"
            dubbed_480p.m3u8
            """
        let result = HLSManifestParsing.parseHLSVariantURLsForLanguage("es-ES.1", from: manifest, baseURL: manifestURL)
        #expect(result[1080] == URL(string: "https://cdn.example.com/hls/dubbed_1080p.m3u8"))
        #expect(result[480] == URL(string: "https://cdn.example.com/hls/dubbed_480p.m3u8"))
        #expect(result.count == 2)
    }

    @Test("unquoted content ID in the manifest still matches")
    func variantURLs_unquotedContentID_matches() {
        // Pinned asymmetry: unlike parseHLSAudioLanguages, this parser has an
        // unquoted fallback match (substring on `YT-EXT-AUDIO-CONTENT-ID=xx`).
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,YT-EXT-AUDIO-CONTENT-ID=es-ES.1
            dubbed_1080p.m3u8
            """
        let result = HLSManifestParsing.parseHLSVariantURLsForLanguage("es-ES.1", from: manifest, baseURL: manifestURL)
        #expect(result[1080] == URL(string: "https://cdn.example.com/hls/dubbed_1080p.m3u8"))
    }

    @Test("later variant at the same height overwrites the earlier one")
    func variantURLs_duplicateHeight_lastWins() {
        // Pinned: assignment is unconditional here (contrast
        // parseHLSAllVariants, where the first entry per height wins).
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,YT-EXT-AUDIO-CONTENT-ID="es-ES.1"
            first_1080p.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,YT-EXT-AUDIO-CONTENT-ID="es-ES.1"
            second_1080p.m3u8
            """
        let result = HLSManifestParsing.parseHLSVariantURLsForLanguage("es-ES.1", from: manifest, baseURL: manifestURL)
        #expect(result == [1080: URL(string: "https://cdn.example.com/hls/second_1080p.m3u8")!])
    }

    @Test("non-matching variant with no URI line causes the next variant to be skipped")
    func variantURLs_nonMatchingWithoutURI_skipsNextVariant() {
        // Pinned quirk: a non-match advances by 2 lines (STREAM-INF + assumed
        // URI), so a STREAM-INF immediately following is jumped over.
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,YT-EXT-AUDIO-CONTENT-ID="fr-FR.1"
            #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,YT-EXT-AUDIO-CONTENT-ID="es-ES.1"
            dubbed_1080p.m3u8
            """
        let result = HLSManifestParsing.parseHLSVariantURLsForLanguage("es-ES.1", from: manifest, baseURL: manifestURL)
        #expect(result.isEmpty)
    }

    @Test("variant without RESOLUTION is omitted even when the language matches")
    func variantURLs_missingResolution_omitted() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=5000000,YT-EXT-AUDIO-CONTENT-ID="es-ES.1"
            dubbed.m3u8
            """
        #expect(
            HLSManifestParsing.parseHLSVariantURLsForLanguage("es-ES.1", from: manifest, baseURL: manifestURL).isEmpty)
        #expect(HLSManifestParsing.parseHLSVariantURLsForLanguage(nil, from: manifest, baseURL: manifestURL).isEmpty)
    }

    @Test("no matching content ID returns empty; empty manifest returns empty")
    func variantURLs_noMatchAndEmpty_returnsEmpty() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
            original_1080p.m3u8
            """
        #expect(
            HLSManifestParsing.parseHLSVariantURLsForLanguage("fr-FR.1", from: manifest, baseURL: manifestURL).isEmpty)
        #expect(HLSManifestParsing.parseHLSVariantURLsForLanguage(nil, from: "", baseURL: manifestURL).isEmpty)
    }

}

// MARK: - HLSManifestParsingVariantSelectionTests
//
// Second suite in this file (split only to keep each type body within the
// lint limit): pins parseHLSAllVariants / parseHLSBestVariant.

@Suite("HLS Manifest Parsing — variant selection")
struct HLSManifestParsingVariantSelectionTests {

    private let manifestURL = URL(string: "https://cdn.example.com/hls/master.m3u8")!
    private let directoryURL = URL(string: "https://cdn.example.com/hls/")!

    // MARK: - parseHLSAllVariants

    @Test("empty and tags-only manifests return empty")
    func allVariants_empty_returnsEmpty() {
        #expect(HLSManifestParsing.parseHLSAllVariants(from: "", baseURL: manifestURL).isEmpty)
        let tagsOnly = """
            #EXTM3U
            #EXT-X-VERSION:3
            """
        #expect(HLSManifestParsing.parseHLSAllVariants(from: tagsOnly, baseURL: manifestURL).isEmpty)
    }

    @Test("first entry per height wins and CODECS is ignored")
    func allVariants_firstPerHeightWins_codecsIgnored() {
        // Pinned: unlike parseHLSMasterManifest there is no H.264 upgrade —
        // an HEVC entry listed first at a height beats a later H.264 entry.
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=6000000,RESOLUTION=1920x1080,CODECS="hvc1.2.4.L123.B0"
            hevc_1080p.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,CODECS="avc1.640028,mp4a.40.2"
            h264_1080p.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=8000000,RESOLUTION=1280x720,CODECS="avc1.640028,mp4a.40.2"
            https://other-cdn.example.net/720p.m3u8
            """
        let result = HLSManifestParsing.parseHLSAllVariants(from: manifest, baseURL: manifestURL)
        #expect(result.count == 2)
        #expect(result[1080] == URL(string: "https://cdn.example.com/hls/hevc_1080p.m3u8"))
        #expect(result[720] == URL(string: "https://other-cdn.example.net/720p.m3u8"))
    }

    @Test("quoted CODECS containing commas does not disturb RESOLUTION extraction")
    func allVariants_quotedCodecsWithCommas_parses() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=8000000,CODECS="avc1.640028,mp4a.40.2",RESOLUTION=1280x720
            720p.m3u8
            """
        let result = HLSManifestParsing.parseHLSAllVariants(from: manifest, baseURL: manifestURL)
        #expect(result[720] == URL(string: "https://cdn.example.com/hls/720p.m3u8"))
    }

    @Test("variant without RESOLUTION (or with a height-less RESOLUTION) is omitted")
    func allVariants_missingResolution_omitted() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=5000000
            noheight.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x
            badheight.m3u8
            """
        #expect(HLSManifestParsing.parseHLSAllVariants(from: manifest, baseURL: manifestURL).isEmpty)
    }

    @Test("blank and comment lines between STREAM-INF and its URI are skipped")
    func allVariants_interveningLines_skippedToURI() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080

            #EXT-X-PROGRAM-DATE-TIME:2026-01-01T00:00:00Z
            1080p.m3u8
            """
        let result = HLSManifestParsing.parseHLSAllVariants(from: manifest, baseURL: manifestURL)
        #expect(result[1080] == URL(string: "https://cdn.example.com/hls/1080p.m3u8"))
    }

    @Test("relative URIs resolve against the manifest URL's directory")
    func allVariants_relativeURI_resolvesAgainstManifestDirectory() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
            1080p.m3u8
            """
        let result = HLSManifestParsing.parseHLSAllVariants(from: manifest, baseURL: manifestURL)
        #expect(result[1080] == URL(string: "https://cdn.example.com/hls/1080p.m3u8"))
    }

    @Test("directory baseURL loses its last component (deletingLastPathComponent quirk)")
    func allVariants_directoryBaseURL_dropsLastComponent() {
        // Pinned quirk: baseURL is treated as the manifest file URL, so a
        // directory URL ending in "/" resolves relatives against its parent.
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
            1080p.m3u8
            """
        let result = HLSManifestParsing.parseHLSAllVariants(from: manifest, baseURL: directoryURL)
        #expect(result[1080] == URL(string: "https://cdn.example.com/1080p.m3u8"))
    }

    @Test("root-relative URI resolves against the host root")
    func allVariants_rootRelativeURI_resolvesAgainstHost() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
            /streams/1080p.m3u8
            """
        let result = HLSManifestParsing.parseHLSAllVariants(from: manifest, baseURL: manifestURL)
        #expect(result[1080] == URL(string: "https://cdn.example.com/streams/1080p.m3u8"))
    }

    @Test("CRLF manifests produce %0D-suffixed variant URLs except on the last line (pinned quirk)")
    func allVariants_crlf_uriGainsEncodedCarriageReturn() {
        // Pinned quirk: lines split on "\n" only and trimming uses
        // .whitespaces (no \r), so the trailing \r survives into every URI
        // except one on the final line (which has no line terminator), and
        // URL percent-encodes it as %0D. Do not "fix" in WS4 step 1.
        let manifest = [
            "#EXTM3U",
            "#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080",
            "https://cdn.example.com/hls/1080p.m3u8",
            "#EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1280x720",
            "https://cdn.example.com/hls/720p.m3u8",
        ].joined(separator: "\r\n")
        let result = HLSManifestParsing.parseHLSAllVariants(from: manifest, baseURL: manifestURL)
        #expect(result[1080] == URL(string: "https://cdn.example.com/hls/1080p.m3u8%0D"))
        #expect(result[720] == URL(string: "https://cdn.example.com/hls/720p.m3u8"))
    }

    // MARK: - parseHLSBestVariant

    @Test("empty manifest and below-threshold variants return nil")
    func bestVariant_noneMeetMinHeight_returnsNil() {
        #expect(HLSManifestParsing.parseHLSBestVariant(from: "", baseURL: manifestURL, minHeight: 720) == nil)
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=854x480
            480p.m3u8
            """
        #expect(HLSManifestParsing.parseHLSBestVariant(from: manifest, baseURL: manifestURL, minHeight: 720) == nil)
    }

    @Test("highest variant at or above minHeight wins (not the lowest above it)")
    func bestVariant_selectsHighestAboveMinHeight() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=854x480
            480p.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=8000000,RESOLUTION=1280x720
            720p.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=15000000,RESOLUTION=1920x1080
            1080p.m3u8
            """
        let result = HLSManifestParsing.parseHLSBestVariant(from: manifest, baseURL: manifestURL, minHeight: 720)
        #expect(result == URL(string: "https://cdn.example.com/hls/1080p.m3u8"))
    }

    @Test("a variant exactly at minHeight qualifies")
    func bestVariant_exactlyMinHeight_qualifies() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=8000000,RESOLUTION=1280x720
            720p.m3u8
            """
        let result = HLSManifestParsing.parseHLSBestVariant(from: manifest, baseURL: manifestURL, minHeight: 720)
        #expect(result == URL(string: "https://cdn.example.com/hls/720p.m3u8"))
    }

    @Test("minHeight 0 returns the highest variant overall")
    func bestVariant_zeroMinHeight_returnsHighest() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=854x480
            480p.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=8000000,RESOLUTION=1280x720
            720p.m3u8
            """
        let result = HLSManifestParsing.parseHLSBestVariant(from: manifest, baseURL: manifestURL, minHeight: 0)
        #expect(result == URL(string: "https://cdn.example.com/hls/720p.m3u8"))
    }

    @Test("height-less variants never win, even at minHeight 0 (pinned quirk)")
    func bestVariant_missingResolution_returnsNilAtZeroMinHeight() {
        // Pinned quirk: selection requires height > bestHeight (starting at
        // 0), so a height-0 variant is skipped even though 0 >= minHeight.
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=5000000
            noheight.m3u8
            """
        #expect(HLSManifestParsing.parseHLSBestVariant(from: manifest, baseURL: manifestURL, minHeight: 0) == nil)
    }

    @Test("tie at the same height keeps the first variant")
    func bestVariant_tie_firstWins() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=15000000,RESOLUTION=1920x1080
            first_1080p.m3u8
            #EXT-X-STREAM-INF:BANDWIDTH=14000000,RESOLUTION=1920x1080
            second_1080p.m3u8
            """
        let result = HLSManifestParsing.parseHLSBestVariant(from: manifest, baseURL: manifestURL, minHeight: 720)
        #expect(result == URL(string: "https://cdn.example.com/hls/first_1080p.m3u8"))
    }

    @Test("relative URI resolves against the manifest URL's directory")
    func bestVariant_relativeURI_resolvesAgainstManifestDirectory() {
        let manifest = """
            #EXTM3U
            #EXT-X-STREAM-INF:BANDWIDTH=15000000,RESOLUTION=1920x1080
            1080p.m3u8
            """
        let result = HLSManifestParsing.parseHLSBestVariant(from: manifest, baseURL: manifestURL, minHeight: 0)
        #expect(result == URL(string: "https://cdn.example.com/hls/1080p.m3u8"))
    }

    @Test("CRLF manifest yields a %0D-suffixed best URL when the winner is mid-manifest (pinned quirk)")
    func bestVariant_crlf_uriGainsEncodedCarriageReturn() {
        // The 1080p URI is followed by "\r\n" (mid-manifest), so its trailing
        // \r survives trimming and percent-encodes to %0D — see the
        // parseHLSAllVariants CRLF pin.
        let manifest = [
            "#EXTM3U",
            "#EXT-X-STREAM-INF:BANDWIDTH=15000000,RESOLUTION=1920x1080",
            "1080p.m3u8",
            "#EXT-X-STREAM-INF:BANDWIDTH=8000000,RESOLUTION=1280x720",
            "720p.m3u8",
        ].joined(separator: "\r\n")
        let result = HLSManifestParsing.parseHLSBestVariant(from: manifest, baseURL: manifestURL, minHeight: 720)
        #expect(result == URL(string: "https://cdn.example.com/hls/1080p.m3u8%0D"))
    }
}
