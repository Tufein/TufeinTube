#if !os(tvOS)
import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// W13/W14: TOS Video Fit (Fit/Fill). W14 removed the cover-scale transform
// (it cropped subtitles/edges); both modes always show the whole video frame.
// Fill makes the player page transparent and injects an in-page blurred
// thumbnail backdrop so the letterbox area is ambient color, not black bars.
// JS strings are asserted as text only — never executed.

// MARK: - No-crop CSS contract

@Suite("TOS Video Fit no-crop layout (W14)")
struct TOSVideoFitScaleTests {

    @Test("Contain baseline never crops regardless of surface/video aspect")
    func containBaselineNeverCrops() {
        let css = TOSPlayerStateDetectionJS.videoContainCSS
        #expect(css.contains("object-fit:contain!important"))
        #expect(css.contains("background:transparent!important"))
        #expect(!css.contains("scale("))
        #expect(!css.contains("cover"))
    }

    @Test("Fit uses only the contain baseline; Fill adds transparent backgrounds")
    func modeCSS() {
        #expect(TOSPlayerStateDetectionJS.videoFitCSS(.fit) == TOSPlayerStateDetectionJS.videoContainCSS)
        let fill = TOSPlayerStateDetectionJS.videoFitCSS(.fill)
        #expect(
            fill == TOSPlayerStateDetectionJS.videoContainCSS + TOSPlayerStateDetectionJS.fillTransparentBackgroundCSS)
        #expect(fill.contains("html,body"))
        #expect(fill.contains("#movie_player"))
        #expect(fill.contains(".html5-video-player"))
        // Fill adds background transparency only — never a scale/crop rule.
        #expect(!fill.contains("scale("))
        #expect(!fill.contains("resizeAspectFill"))
    }

    @Test("Transparent fill rules target the player containers, not video content")
    func transparentFillTargetsContainers() {
        let css = TOSPlayerStateDetectionJS.fillTransparentBackgroundCSS
        #expect(css.contains("background:transparent!important"))
        #expect(css.contains("#movie_player"))
        #expect(css.contains(".html5-video-player"))
        // The video element itself keeps contain + transparent background from
        // the baseline; no object-fit cover rule exists anywhere.
        #expect(!css.contains("object-fit:cover"))
    }
}

// MARK: - Persisted VideoFitMode setting

@Suite("VideoFitMode setting (W13)")
struct VideoFitModeSettingTests {

    @Test("Default is .fit and the alias reads/writes the same storage")
    func defaultFitAndAliasSync() {
        var settings = AppSettings()
        #expect(settings.videoFitMode == .fit)
        #expect(settings.videoGravityMode == .fit)

        settings.videoFitMode = .fill
        #expect(settings.videoGravityMode == .fill)

        settings.videoGravityMode = .fit
        #expect(settings.videoFitMode == .fit)
        #expect(AppSettings.VideoFitMode.fill == AppSettings.VideoGravityMode.fill)
        #expect(VideoFitMode.fill.rawValue == "fill")
    }

    @Test("Toggled flips fit/fill; labels read Fit/Fill")
    func toggledAndLabels() {
        #expect(AppSettings.VideoFitMode.fit.toggled == .fill)
        #expect(AppSettings.VideoFitMode.fill.toggled == .fit)
        #expect(AppSettings.VideoFitMode.fit.fillFitLabel == "Fit")
        #expect(AppSettings.VideoFitMode.fill.fillFitLabel == "Fill")
    }

    @Test("Legacy JSON with only videoGravityMode decodes into videoFitMode")
    func legacyGravityKeyDecodes() throws {
        let json = Data(#"{"videoGravityMode":"fill"}"#.utf8)
        let settings = try JSONDecoder().decode(AppSettings.self, from: json)
        #expect(settings.videoFitMode == .fill)
    }

    @Test("JSON with only videoFitMode decodes, and wins when both keys present")
    func videoFitKeyDecodesAndWins() throws {
        let onlyFit = try JSONDecoder().decode(
            AppSettings.self, from: Data(#"{"videoFitMode":"fill"}"#.utf8))
        #expect(onlyFit.videoFitMode == .fill)

        let both = try JSONDecoder().decode(
            AppSettings.self,
            from: Data(#"{"videoGravityMode":"fit","videoFitMode":"fill"}"#.utf8))
        #expect(both.videoFitMode == .fill)
        #expect(both.videoGravityMode == .fill)
    }

    @Test("Missing keys default to .fit")
    func missingKeyDefaultsFit() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(#"{}"#.utf8))
        #expect(settings.videoFitMode == .fit)
    }

    @Test("Encoding writes both synced keys with equal values")
    func encodingWritesBothKeys() throws {
        var settings = AppSettings()
        settings.videoFitMode = .fill
        let data = try JSONEncoder().encode(settings)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains("\"videoGravityMode\":\"fill\""))
        #expect(json.contains("\"videoFitMode\":\"fill\""))

        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(decoded.videoFitMode == .fill)
        #expect(decoded.videoGravityMode == .fill)
    }

    @Test("Player-section reset restores .fit; other sections leave it alone")
    func resetPlayerRestoresFit() {
        var settings = AppSettings()
        settings.videoFitMode = .fill
        settings.reset(.interface)
        #expect(settings.videoFitMode == .fill)

        settings.reset(.player)
        #expect(settings.videoFitMode == .fit)
        #expect(settings.videoGravityMode == .fit)
    }

    @Test("Settings export/import round-trips the mode")
    func exportImportRoundTrip() throws {
        var settings = AppSettings()
        settings.videoFitMode = .fill
        let data = try SettingsTransferCodec.encodeExport(settings: settings)
        let imported = try SettingsTransferCodec.decodeImport(data, preservingPINHash: nil)
        #expect(imported.videoFitMode == .fill)
    }
}

// MARK: - JS mirror pins

@Suite("TOS Video Fit JS wiring (W13/W14)")
struct TOSVideoFitJSWiringTests {

    @Test("setVideoFitJS pushes the mode global, backdrop URL, and applies immediately")
    func setVideoFitJSContents() throws {
        let fill = TOSPlayerStateDetectionJS.setVideoFitJS(.fill)
        #expect(fill.contains("window.__tufeinVideoFitMode='fill'"))
        #expect(fill.contains("window.__tufeinApplyVideoFit"))
        #expect(fill.contains("window.__tufeinVideoFitBackdropURL=\'\'"))
        let fit = TOSPlayerStateDetectionJS.setVideoFitJS(.fit)
        #expect(fit.contains("window.__tufeinVideoFitMode='fit'"))
        let url = "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg"
        let withURL = TOSPlayerStateDetectionJS.setVideoFitJS(.fill, backdropURL: url)
        // JSON-encoded JS string literal carries the URL safely (JSONEncoder
        // may escape '/', which is equivalent in a JS string literal).
        let marker = "window.__tufeinVideoFitBackdropURL="
        let start = try #require(withURL.range(of: marker)?.upperBound)
        let end = try #require(withURL.range(of: ";if(typeof", range: start..<withURL.endIndex)?.lowerBound)
        let literal = String(withURL[start..<end])
        let decoded = try JSONDecoder().decode(String.self, from: Data(literal.utf8))
        #expect(decoded == url)
    }

    @Test("stateDetectionJS mirrors the no-crop CSS and never scales the video")
    func stateDetectionJSCSSMirror() {
        let js = TOSPlayerStateDetectionJS.stateDetectionJS
        #expect(js.contains("function applyVideoFit(video)"))
        #expect(js.contains("window.__tufeinVideoFitMode === 'fill'"))
        #expect(js.contains("document.querySelector('.html5-video-container')"))
        #expect(js.contains(TOSPlayerStateDetectionJS.videoContainCSS))
        #expect(js.contains(TOSPlayerStateDetectionJS.fillTransparentBackgroundCSS))
        // W14 clear survives only as the scale ≤ 1.001 branch (W15 zoom
        // replaced the unconditional clear — see TOSPinchZoomTests).
        #expect(js.contains("target.style.transform = ''"))
        #expect(js.contains("target.style.transformOrigin = 'center center'"))
        // Legacy W13 cover-scaling math must stay gone (W15 uses zoomScale).
        #expect(!js.contains("'scale(' + scale + ')'"))
        #expect(!js.contains("Math.min(scale, 2)"))
        #expect(!js.contains("surfaceAspect / videoAspect"))
        #expect(js.contains("window.__tufeinApplyVideoFit = function()"))
        #expect(js.contains("function applyFillBackdrop(isFill)"))
        #expect(js.contains("tufein-fill-backdrop"))
        #expect(js.contains("window.__tufeinVideoFitBackdropURL"))
        #expect(js.contains("filter:blur(40px) saturate(1.35)"))
        // Re-apply hooks: every poll plus window resize.
        #expect(js.contains("applyVideoFit(video);"))
        #expect(js.contains("addNativeEventListener(window, 'resize'"))
    }

    @Test("stateDetectionJS reports videoWidth/videoHeight additively")
    func stateDetectionJSReportsVideoSize() {
        let js = TOSPlayerStateDetectionJS.stateDetectionJS
        #expect(js.contains("videoWidth: readyMedia.videoWidth"))
        #expect(js.contains("videoWidth: tickMedia.videoWidth"))
        #expect(js.contains("tickMedia.videoWidth === _lastPostedTickVideoWidth"))
        #expect(js.contains("tickMedia.videoHeight === _lastPostedTickVideoHeight"))
    }
}
#endif
