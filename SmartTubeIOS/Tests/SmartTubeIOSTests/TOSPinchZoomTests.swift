#if !os(tvOS)
import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// W15: TOS pinch-to-zoom JS channel. The zoom is applied page-side by
// `applyVideoFit` from `window.__tufeinVideoZoom` (pushed via
// `setVideoZoomJS`), composing with the W14 contain CSS / Fill backdrop.
// JS strings are asserted as text only — never executed.

@Suite("TOS Pinch-Zoom JS wiring (W15)")
struct TOSPinchZoomJSWiringTests {

    @Test("setVideoZoomJS pushes the zoom global and applies immediately")
    func setVideoZoomJSContents() {
        let js = TOSPlayerStateDetectionJS.setVideoZoomJS(scale: 2.5, x: 120, y: -40)
        #expect(js.contains("window.__tufeinVideoZoom={scale:2.5,x:120.0,y:-40.0}"))
        #expect(js.contains("if(typeof window.__tufeinApplyVideoFit==='function'){window.__tufeinApplyVideoFit();}"))
        #expect(js.contains("return {videoZoomScale: window.__tufeinVideoZoom.scale};"))
    }

    @Test("setVideoZoomJS clamps scale through PinchZoomPolicy and zeroes non-finite offsets")
    func setVideoZoomJSClamps() {
        // Above max → 4.0 (PinchZoomPolicy.maxScale).
        #expect(
            TOSPlayerStateDetectionJS.setVideoZoomJS(scale: 99, x: 0, y: 0)
                .contains("window.__tufeinVideoZoom={scale:4.0,x:0.0,y:0.0}"))
        // Below reset → 1.0 (PinchZoomPolicy.resetScale).
        #expect(
            TOSPlayerStateDetectionJS.setVideoZoomJS(scale: 0.2, x: 0, y: 0)
                .contains("window.__tufeinVideoZoom={scale:1.0,x:0.0,y:0.0}"))
        // Non-finite scale resets to 1.0; non-finite offsets collapse to 0 —
        // never invalid JS (`nan`/`inf` literals) or a runaway transform.
        let bad = TOSPlayerStateDetectionJS.setVideoZoomJS(scale: .nan, x: .infinity, y: -.infinity)
        #expect(bad.contains("window.__tufeinVideoZoom={scale:1.0,x:0.0,y:0.0}"))
        #expect(!bad.contains("nan"))
        #expect(!bad.contains("inf"))
    }

    @Test("applyVideoFit applies translate+scale only above the 1.001 zoom threshold")
    func applyVideoFitZoomBranch() {
        let js = TOSPlayerStateDetectionJS.stateDetectionJS
        // Zoom globals are read with a scale-1 default (undefined = W14 state).
        #expect(js.contains("var zoom = window.__tufeinVideoZoom || {};"))
        #expect(js.contains("? zoom.scale : 1;"))
        // The threshold literal mirrors PinchZoomPolicy.zoomThreshold.
        #expect(js.contains("if (zoomScale > 1.001) {"))
        #expect(
            js.contains(
                "target.style.transform = 'translate(' + zoomX + 'px, ' + zoomY + 'px) scale(' + zoomScale + ')'"))
        #expect(js.contains("target.style.transformOrigin = 'center center'"))
        #expect(js.contains("document.querySelector('.html5-video-container')"))
    }

    @Test("applyVideoFit no longer clears the transform unconditionally")
    func applyVideoFitClearIsConditional() throws {
        let js = TOSPlayerStateDetectionJS.stateDetectionJS
        // Exactly one clear, in the ≤ threshold (else) branch — the zoom
        // assignment precedes it, so a zoomed poll can never wipe the zoom.
        let zoomBranch = try #require(js.range(of: "if (zoomScale > 1.001) {"))
        let zoomTransform = try #require(
            js.range(of: "target.style.transform = 'translate('", range: zoomBranch.upperBound..<js.endIndex))
        let clearElse = try #require(
            js.range(of: "} else {", range: zoomTransform.upperBound..<js.endIndex))
        let clear = try #require(
            js.range(
                of: "target.style.transform = ''", range: clearElse.upperBound..<js.endIndex))
        #expect(zoomBranch.lowerBound < zoomTransform.lowerBound)
        #expect(zoomTransform.lowerBound < clear.lowerBound)
        #expect(occurrences(of: "target.style.transform = ''", in: js) == 1)
        #expect(occurrences(of: "target.style.transformOrigin = ''", in: js) == 1)
    }

    @Test("Zoom transform targets only the video container — the Fill backdrop never zooms")
    func zoomDoesNotTouchBackdrop() {
        let js = TOSPlayerStateDetectionJS.stateDetectionJS
        // The only transform assignments in the whole script are the zoom
        // set + the W14 clear, both on the container `target`.
        #expect(occurrences(of: ".style.transform =", in: js) == 2)
        #expect(occurrences(of: "target.style.transform =", in: js) == 2)
        // The Fill backdrop element is a separate body-level node; nothing
        // sets a transform on it.
        #expect(!js.contains("existing.style.transform"))
        #expect(js.contains("function applyFillBackdrop(isFill)"))
        #expect(js.contains("document.body.insertBefore(existing, document.body.firstChild)"))
    }

    @Test("Zoom composes with the W14 contain CSS and is re-applied on poll and resize")
    func zoomComposesWithContain() {
        let js = TOSPlayerStateDetectionJS.stateDetectionJS
        // Contain CSS untouched by zoom (whole frame visible at scale 1;
        // the zoom transform stacks on top of it when active).
        #expect(js.contains(TOSPlayerStateDetectionJS.videoContainCSS))
        #expect(js.contains("object-fit:contain!important"))
        // Re-apply hooks read the zoom globals: every poll plus resize.
        #expect(js.contains("applyVideoFit(video);"))
        #expect(js.contains("addNativeEventListener(window, 'resize'"))
        #expect(js.contains("window.__tufeinApplyVideoFit = function()"))
    }

    private func occurrences(of needle: String, in haystack: String) -> Int {
        haystack.components(separatedBy: needle).count - 1
    }
}
#endif
