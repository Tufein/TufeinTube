import Foundation
import SmartTubeIOSCore

// MARK: - HLSManifestParsing
//
// WS4 step 1 (W15) extraction from `PlaybackViewModel+Fallback.swift`: the five
// private instance helpers that used to live at the bottom of the WKWebView-HLS
// section (`parseHLSAudioLanguages`, `parseHLSVariantURLsForLanguage`,
// `extractQuotedHLSAttribute`, `parseHLSAllVariants`, `parseHLSBestVariant`) now
// live here as statics on one caseless enum, with signatures and Fallback doc
// comments carried over verbatim. Call sites in Fallback were updated to
// `HLSManifestParsing.…` and nothing else changed there.
//
// Placement: `Services/` (not `ViewModels/`) because this is stateless parsing
// with no view-model state, sitting beside the other HLS services
// (`YTHLSProxyLoader`, `YouTubeWebViewHLSExtractor`); the WS4 `StreamSource`
// types that will consume it also live in `Services/` (see `StreamSource.swift`).
//
// The parsing bodies themselves were already in `SmartTubeIOSCore`
// (`HLSManifestParser.swift`, `HLSAudioLanguageParser.swift`) before this step
// and are untouched — each static below forwards to the Core free function it
// wrapped, exactly as the deleted Fallback copies did. Behavior is pinned by
// `HLSManifestParsingTests`.
public enum HLSManifestParsing {

    /// Same `os.Logger` destination as `PlaybackViewModel`'s `playerLog`
    /// (`CrashlyticsLogger(category: "Player")`), so moving the best-variant
    /// log line here keeps subsystem, category, message and Crashlytics
    /// breadcrumb forwarding identical. This is the one helper that was not
    /// purely functional in Fallback (it logged on success); every other
    /// static below is a pure function of its inputs.
    private static let bestVariantLog = CrashlyticsLogger(category: "Player")

    /// Parses YouTube's HLS master manifest for dubbed-audio language tracks encoded via
    /// YT-EXT-AUDIO-CONTENT-ID attributes on #EXT-X-STREAM-INF lines.
    ///
    /// YouTube does NOT use standard #EXT-X-MEDIA:TYPE=AUDIO groups for dubbed content.
    /// Instead each quality level appears N times — once per audio language — with
    /// YT-EXT-AUDIO-CONTENT-ID="xx-XX.N" identifying the language. The original audio
    /// variant has no YT-EXT-AUDIO-CONTENT-ID and is NOT returned here.
    ///
    /// The YT-EXT-XTAGS attribute on each variant is base64-encoded protobuf containing
    /// "acont=original" or "acont=dubbed-auto" plus "lang=xx-XX". We use this to mark
    /// the `acont=original` track as isOriginal=true.
    ///
    /// Returns deduplicated AudioTrack array (original first if present, then dubbed).
    public static func parseHLSAudioLanguages(from manifest: String) -> [AudioTrack] {
        SmartTubeIOSCore.parseHLSAudioLanguages(from: manifest)
    }

    /// Parses a map of stream height → variant URL from the HLS master manifest for a
    /// specific dubbed-audio content ID. Used by switchHLSLanguage to update hlsVariantURLs.
    /// If `contentID` is nil, returns original-audio variant URLs (no YT-EXT-AUDIO-CONTENT-ID).
    public static func parseHLSVariantURLsForLanguage(
        _ contentID: String?,
        from manifest: String,
        baseURL: URL
    ) -> [Int: URL] {
        SmartTubeIOSCore.parseHLSVariantURLsForLanguage(contentID, from: manifest, baseURL: baseURL)
    }

    /// Extracts the value of a quoted HLS attribute (e.g. `ATTR="value"`) from a tag line.
    ///
    /// Note: no Fallback call site used this wrapper (the Core parser calls its
    /// own copy internally); it is preserved here because WS4 sources and the
    /// characterization tests need the same extraction surface Fallback exposed.
    public static func extractQuotedHLSAttribute(_ name: String, from line: String) -> String? {
        SmartTubeIOSCore.extractQuotedHLSAttribute(name, from: line)
    }

    /// Parses an HLS master M3U8 manifest and returns a map of stream height → variant URL
    /// for all streams present. Handles both absolute and relative URIs.
    /// Returns one URL per quality level — the first variant seen per height (original audio when
    /// available, first dubbed entry as fallback when the manifest omits no-CONTENT-ID variants).
    public static func parseHLSAllVariants(from manifest: String, baseURL: URL) -> [Int: URL] {
        SmartTubeIOSCore.parseHLSAllVariants(from: manifest, baseURL: baseURL)
    }

    /// Parses an HLS master M3U8 manifest and returns the URL of the best stream at ≥ `minHeight`.
    /// Handles both absolute URIs and relative paths (resolved against `baseURL`).
    public static func parseHLSBestVariant(from manifest: String, baseURL: URL, minHeight: Int) -> URL? {
        let result = SmartTubeIOSCore.parseHLSBestVariant(from: manifest, baseURL: baseURL, minHeight: minHeight)
        if let result {
            bestVariantLog.notice("[webView/HLS] best variant ≥\(minHeight)p: \(result.absoluteString.prefix(80))")
        }
        return result
    }
}
