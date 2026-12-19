#if !os(tvOS)
import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// W13: TOS Video Fit (Fit/Fill). Pure scale computation (no WKWebView), the
// persisted `VideoFitMode` setting (alias over `videoGravityMode` storage),
// and source pins tying the Swift formula to the JS mirror in
// `stateDetectionJS`. JS strings are asserted as text only — never executed.

private func approx(_ lhs: Double, _ rhs: Double, _ tolerance: Double = 0.0001) -> Bool {
    abs(lhs - rhs) < tolerance
}

// MARK: - Pure fill scale

@Suite("TOS Video Fit fill scale (W13)")
struct TOSVideoFitScaleTests {

    @Test("Matching aspects are a no-op (scale 1)")
    func matchingAspectsNoOp() {
        // 16:9 video already filling a 16:9 surface.
        #expect(
            approx(
                TOSPlayerStateDetectionJS.fillScale(
                    surfaceWidth: 1920, surfaceHeight: 1080, videoWidth: 1920, videoHeight: 1080), 1))
        // Vertical 9:16 video in a matching portrait surface.
        #expect(
            approx(
                TOSPlayerStateDetectionJS.fillScale(
                    surfaceWidth: 540, surfaceHeight: 960, videoWidth: 1080, videoHeight: 1920), 1))
    }

    @Test("16:9 in a wider landscape surface scales by the aspect ratio")
    func landscapeVideoWiderSurface() {
        // 19.5:9 surface (2340x1080): (2340/1080) / (16/9) = 1.21875.
        #expect(
            approx(
                TOSPlayerStateDetectionJS.fillScale(
                    surfaceWidth: 2340, surfaceHeight: 1080, videoWidth: 1920, videoHeight: 1080), 1.21875))
    }

    @Test("16:9 in a portrait surface clamps to the 2x maximum")
    func landscapeVideoPortraitSurfaceClamps() {
        // Raw ratio would be ~3.847; the sane clamp caps it at 2.
        #expect(
            approx(
                TOSPlayerStateDetectionJS.fillScale(
                    surfaceWidth: 390, surfaceHeight: 844, videoWidth: 1920, videoHeight: 1080), 2))
        #expect(approx(TOSPlayerStateDetectionJS.maximumVideoFitScale, 2))
    }

    @Test("4:3 in a 16:9 surface scales to fill the width")
    func fourThreeInSixteenNine() {
        // (16/9) / (4/3) = 1.333...
        #expect(
            approx(
                TOSPlayerStateDetectionJS.fillScale(
                    surfaceWidth: 1920, surfaceHeight: 1080, videoWidth: 1440, videoHeight: 1080),
                1.3333333))
    }

    @Test("Vertical video: landscape surface clamps, portrait surface fills exactly")
    func verticalVideo() {
        // 9:16 in 16:9: raw ~3.16, clamped to 2.
        #expect(
            approx(
                TOSPlayerStateDetectionJS.fillScale(
                    surfaceWidth: 1920, surfaceHeight: 1080, videoWidth: 1080, videoHeight: 1920), 2))
        // 9:16 in a taller portrait phone surface: 0.5625 / (390/844) = 1.2173...
        #expect(
            approx(
                TOSPlayerStateDetectionJS.fillScale(
                    surfaceWidth: 390, surfaceHeight: 844, videoWidth: 1080, videoHeight: 1920),
                1.2173077))
    }

    @Test("Invalid dimensions fall back to fit (scale 1)")
    func invalidDimensionsFit() {
        #expect(
            TOSPlayerStateDetectionJS.fillScale(
                surfaceWidth: 0, surfaceHeight: 1080, videoWidth: 1920, videoHeight: 1080) == 1)
        #expect(
            TOSPlayerStateDetectionJS.fillScale(
                surfaceWidth: 1920, surfaceHeight: 1080, videoWidth: 0, videoHeight: 1080) == 1)
        #expect(
            TOSPlayerStateDetectionJS.fillScale(
                surfaceWidth: .nan, surfaceHeight: 1080, videoWidth: 1920, videoHeight: 1080) == 1)
        #expect(
            TOSPlayerStateDetectionJS.fillScale(
                surfaceWidth: 1920, surfaceHeight: -1, videoWidth: 1920, videoHeight: 1080) == 1)
    }

    @Test("Fit mode is always scale 1; fill mode applies the formula")
    func modeAwareScale() {
        #expect(
            TOSPlayerStateDetectionJS.videoFitScale(
                mode: .fit, surfaceWidth: 390, surfaceHeight: 844, videoWidth: 1920, videoHeight: 1080) == 1)
        #expect(
            approx(
                TOSPlayerStateDetectionJS.videoFitScale(
                    mode: .fill, surfaceWidth: 390, surfaceHeight: 844, videoWidth: 1920, videoHeight: 1080), 2))
        #expect(
            approx(
                TOSPlayerStateDetectionJS.videoFitScale(
                    mode: .fill, surfaceWidth: 2340, surfaceHeight: 1080, videoWidth: 1920, videoHeight: 1080),
                1.21875))
    }

    @Test("A custom maximum raises the clamp")
    func customMaximum() {
        #expect(
            approx(
                TOSPlayerStateDetectionJS.fillScale(
                    surfaceWidth: 390, surfaceHeight: 844, videoWidth: 1920, videoHeight: 1080,
                    maximumScale: 3),
                3))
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

@Suite("TOS Video Fit JS wiring (W13)")
struct TOSVideoFitJSWiringTests {

    @Test("setVideoFitJS pushes the mode global and applies immediately")
    func setVideoFitJSContents() {
        let fill = TOSPlayerStateDetectionJS.setVideoFitJS(.fill)
        #expect(fill.contains("window.__tufeinVideoFitMode='fill'"))
        #expect(fill.contains("window.__tufeinApplyVideoFit"))
        let fit = TOSPlayerStateDetectionJS.setVideoFitJS(.fit)
        #expect(fit.contains("window.__tufeinVideoFitMode='fit'"))
    }

    @Test("stateDetectionJS applies the clamped centre-origin fill transform")
    func stateDetectionJSFillTransform() {
        let js = TOSPlayerStateDetectionJS.stateDetectionJS
        #expect(js.contains("function applyVideoFit(video)"))
        #expect(js.contains("window.__tufeinVideoFitMode !== 'fill'"))
        #expect(js.contains("document.querySelector('.html5-video-container')"))
        #expect(js.contains("Math.max(surfaceAspect / videoAspect, videoAspect / surfaceAspect)"))
        #expect(js.contains("Math.min(scale, 2)"))
        #expect(js.contains("transformOrigin = 'center center'"))
        #expect(js.contains("'scale(' + scale + ')'"))
        #expect(js.contains("window.__tufeinApplyVideoFit = function()"))
        // Re-fit hooks: every poll plus window resize.
        #expect(js.contains("applyVideoFit(video);"))
        #expect(js.contains("addNativeEventListener(window, 'resize'"))
        // Document PiP clears the page transform (system presents <video>).
        #expect(js.contains("document.pictureInPictureElement === video"))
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
