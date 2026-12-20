import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - GesturePolicyTests (VX-05)

@Suite("GesturePolicy (VX-05)")
struct GesturePolicyTests {

    @Test("Sensitivity multipliers order tight < normal < loose")
    func sensitivityMultipliers() {
        let tight = GesturePolicy(sensitivity: .tight)
        let normal = GesturePolicy(sensitivity: .normal)
        let loose = GesturePolicy(sensitivity: .loose)
        #expect(tight.sensitivityMultiplier < normal.sensitivityMultiplier)
        #expect(normal.sensitivityMultiplier == 1.0)
        #expect(loose.sensitivityMultiplier > normal.sensitivityMultiplier)
        #expect(tight.swipeThreshold > normal.swipeThreshold)
        #expect(loose.swipeThreshold < normal.swipeThreshold)
        #expect(normal.swipeThreshold == 40.0)
    }

    @Test("Edge zone maps outer strips and clamps the configured fraction")
    func edgeZoneMapping() {
        let policy = GesturePolicy(edgeZoneFraction: 0.2)
        #expect(policy.edgeSide(forStartX: 10, viewWidth: 400) == .left)
        #expect(policy.edgeSide(forStartX: 80, viewWidth: 400) == .left)
        #expect(policy.edgeSide(forStartX: 200, viewWidth: 400) == nil)
        #expect(policy.edgeSide(forStartX: 320, viewWidth: 400) == .right)
        #expect(policy.edgeSide(forStartX: 390, viewWidth: 400) == .right)
        #expect(policy.edgeSide(forStartX: 10, viewWidth: 0) == nil)

        #expect(GesturePolicy(edgeZoneFraction: 0.9).clampedEdgeZoneFraction == 0.45)
        #expect(GesturePolicy(edgeZoneFraction: 0.0).clampedEdgeZoneFraction == 0.05)
    }

    @Test("Double tap maps left/right to seek and centre to aspect toggle")
    func doubleTapZones() {
        let policy = GesturePolicy(doubleTapSeekEnabled: true, doubleTapSeekZoneFraction: 0.33)
        #expect(policy.doubleTapAction(normalizedX: 1.0 / 6.0) == .seekBack)
        #expect(policy.doubleTapAction(normalizedX: 0.4) == .toggleAspect)
        #expect(policy.doubleTapAction(normalizedX: 5.0 / 6.0) == .seekForward)
        #expect(policy.seekDelta(for: .seekBack, seekBackSeconds: 10, seekForwardSeconds: 30) == -10)
        #expect(policy.seekDelta(for: .seekForward, seekBackSeconds: 10, seekForwardSeconds: 30) == 30)
        #expect(policy.seekDelta(for: .toggleAspect, seekBackSeconds: 10, seekForwardSeconds: 30) == nil)
    }

    @Test("Disabled double-tap seek disables all double-tap actions")
    func doubleTapDisabled() {
        let policy = GesturePolicy(doubleTapSeekEnabled: false)
        #expect(policy.doubleTapAction(normalizedX: 0.05) == .none)
        #expect(policy.doubleTapAction(normalizedX: 0.5) == .none)
        #expect(policy.doubleTapAction(normalizedX: 0.95) == .none)
    }

    @Test("Custom double-tap zone fraction is honored and clamped")
    func doubleTapCustomZone() {
        let wide = GesturePolicy(doubleTapSeekZoneFraction: 0.25)
        #expect(wide.doubleTapAction(normalizedX: 0.2) == .seekBack)
        #expect(wide.doubleTapAction(normalizedX: 0.3) == .toggleAspect)
        #expect(GesturePolicy(doubleTapSeekZoneFraction: 0.9).clampedDoubleTapZoneFraction == 0.49)
        #expect(GesturePolicy(doubleTapSeekZoneFraction: 0.01).clampedDoubleTapZoneFraction == 0.1)
    }

    @Test("Hold-for-speed rate is clamped to 1x...3x")
    func holdRateClamp() {
        #expect(GesturePolicy(holdForSpeedRate: 2.0).clampedHoldRate == 2.0)
        #expect(GesturePolicy(holdForSpeedRate: 0.1).clampedHoldRate == 1.0)
        #expect(GesturePolicy(holdForSpeedRate: 5.0).clampedHoldRate == 3.0)
    }

    @Test("Haptics map strength to intensities and respect off + master toggle")
    func hapticMapping() {
        #expect(GesturePolicy(hapticsStrength: .off).hapticIntensity == nil)
        let light = GesturePolicy(hapticsStrength: .light).hapticIntensity ?? 0
        let medium = GesturePolicy(hapticsStrength: .medium).hapticIntensity ?? 0
        let heavy = GesturePolicy(hapticsStrength: .heavy).hapticIntensity ?? 0
        #expect(light < medium)
        #expect(medium < heavy)
        #expect(heavy == 1.0)
        #expect(GesturePolicy(hapticsStrength: .heavy, hapticsEnabled: false).hapticIntensity == nil)
    }

    @Test("Policy inherits scaffolded AppSettings fields")
    func fromSettings() {
        var settings = AppSettings()
        settings.gestureSensitivity = .loose
        settings.gestureEdgeZoneFraction = 0.3
        settings.doubleTapSeekEnabled = false
        settings.doubleTapSeekZoneFraction = 0.25
        settings.holdForSpeedEnabled = false
        settings.holdForSpeedRate = 2.5
        settings.gestureHUDStyle = .compact
        settings.hapticsStrength = .heavy
        settings.hapticsEnabled = false
        let policy = GesturePolicy(settings: settings)
        #expect(policy.sensitivity == .loose)
        #expect(policy.clampedEdgeZoneFraction == 0.3)
        #expect(policy.doubleTapSeekEnabled == false)
        #expect(policy.clampedDoubleTapZoneFraction == 0.25)
        #expect(policy.holdForSpeedEnabled == false)
        #expect(policy.clampedHoldRate == 2.5)
        #expect(policy.hudStyle == .compact)
        #expect(policy.hapticsStrength == .heavy)
        #expect(policy.hapticIntensity == nil)
    }

    @Test("HUD style is disabled only for .off")
    func hudStyle() {
        #expect(GesturePolicy(hudStyle: .full).isHUDEnabled)
        #expect(GesturePolicy(hudStyle: .compact).isHUDEnabled)
        #expect(!GesturePolicy(hudStyle: .off).isHUDEnabled)
    }
}

// MARK: - PinchZoomPolicyTests (W15)
//
// Pure policy math shared by TOS and AVPlayer: scale band, zoomed
// threshold and pan-offset clamping. No UI, no player required.

@Suite("PinchZoomPolicy (W15)")
struct PinchZoomPolicyTests {

    @Test("Constants pin the roadmap band and threshold")
    func constants() {
        #expect(PinchZoomPolicy.maxScale == 4.0)
        #expect(PinchZoomPolicy.resetScale == 1.0)
        #expect(PinchZoomPolicy.zoomThreshold == 1.001)
    }

    @Test("clampScale passes in-band values through unchanged")
    func clampScaleInBand() {
        #expect(PinchZoomPolicy.clampScale(1.0) == 1.0)
        #expect(PinchZoomPolicy.clampScale(1.5) == 1.5)
        #expect(PinchZoomPolicy.clampScale(2.0) == 2.0)
        #expect(PinchZoomPolicy.clampScale(4.0) == 4.0)
    }

    @Test("clampScale clamps below 1 up to reset and above max down to max")
    func clampScaleOutOfBand() {
        #expect(PinchZoomPolicy.clampScale(0.99) == 1.0)
        #expect(PinchZoomPolicy.clampScale(0.0) == 1.0)
        #expect(PinchZoomPolicy.clampScale(-3.0) == 1.0)
        #expect(PinchZoomPolicy.clampScale(4.01) == 4.0)
        #expect(PinchZoomPolicy.clampScale(100.0) == 4.0)
    }

    @Test("clampScale resets non-finite input to 1, not to an endpoint")
    func clampScaleNonFinite() {
        #expect(PinchZoomPolicy.clampScale(.nan) == 1.0)
        #expect(PinchZoomPolicy.clampScale(.infinity) == 1.0)
        #expect(PinchZoomPolicy.clampScale(-.infinity) == 1.0)
    }

    @Test("isZoomed is strict above the threshold and resets non-finite")
    func isZoomed() {
        #expect(!PinchZoomPolicy.isZoomed(1.0))
        #expect(!PinchZoomPolicy.isZoomed(1.001))
        #expect(PinchZoomPolicy.isZoomed(1.002))
        #expect(PinchZoomPolicy.isZoomed(4.0))
        #expect(!PinchZoomPolicy.isZoomed(.nan))
        #expect(!PinchZoomPolicy.isZoomed(.infinity))
        // Out-of-band input is clamped first: 100 reads as max (zoomed),
        // 0.5 as reset (unzoomed).
        #expect(PinchZoomPolicy.isZoomed(100.0))
        #expect(!PinchZoomPolicy.isZoomed(0.5))
    }

    @Test("Portrait phone 402x874 at 2x clamps pan to half the zoomed excess")
    func clampOffsetPortrait2x() {
        let viewport = CGSize(width: 402, height: 874)
        let zoomed = CGSize(width: 804, height: 1748)  // 2x
        // Excess per axis 402x874 → bounds ±201 / ±437.
        #expect(
            PinchZoomPolicy.clampOffset(
                CGPoint(x: 1000, y: 1000), zoomedSize: zoomed, viewportSize: viewport)
                == CGPoint(x: 201, y: 437))
        #expect(
            PinchZoomPolicy.clampOffset(
                CGPoint(x: -1000, y: -1000), zoomedSize: zoomed, viewportSize: viewport)
                == CGPoint(x: -201, y: -437))
        // Inside the bounds the offset passes through unchanged.
        #expect(
            PinchZoomPolicy.clampOffset(
                CGPoint(x: 50, y: -60), zoomedSize: zoomed, viewportSize: viewport)
                == CGPoint(x: 50, y: -60))
        // Exactly on the boundary is unchanged.
        #expect(
            PinchZoomPolicy.clampOffset(
                CGPoint(x: 201, y: -437), zoomedSize: zoomed, viewportSize: viewport)
                == CGPoint(x: 201, y: -437))
        #expect(
            PinchZoomPolicy.clampOffset(
                .zero, zoomedSize: zoomed, viewportSize: viewport) == .zero)
    }

    @Test("Landscape 874x402 at 2x clamps to the swapped bounds")
    func clampOffsetLandscape2x() {
        let viewport = CGSize(width: 874, height: 402)
        let zoomed = CGSize(width: 1748, height: 804)
        #expect(
            PinchZoomPolicy.clampOffset(
                CGPoint(x: 999, y: -999), zoomedSize: zoomed, viewportSize: viewport)
                == CGPoint(x: 437, y: -201))
    }

    @Test("Mid-scale 1.5x clamps proportionally")
    func clampOffsetMidScale() {
        let viewport = CGSize(width: 400, height: 800)
        let zoomed = CGSize(width: 600, height: 1200)  // 1.5x → bounds ±100/±200
        #expect(
            PinchZoomPolicy.clampOffset(
                CGPoint(x: 150, y: -250), zoomedSize: zoomed, viewportSize: viewport)
                == CGPoint(x: 100, y: -200))
        #expect(
            PinchZoomPolicy.clampOffset(
                CGPoint(x: -80, y: 120), zoomedSize: zoomed, viewportSize: viewport)
                == CGPoint(x: -80, y: 120))
    }

    @Test("Max scale 4x on a small viewport clamps to 1.5x the viewport per axis")
    func clampOffsetMaxScale() {
        let viewport = CGSize(width: 100, height: 200)
        let zoomed = CGSize(width: 400, height: 800)  // 4x → bounds ±150/±300
        #expect(
            PinchZoomPolicy.clampOffset(
                CGPoint(x: -999, y: 999), zoomedSize: zoomed, viewportSize: viewport)
                == CGPoint(x: -150, y: 300))
    }

    @Test("Scale 1 (zoomed size equals viewport) always yields .zero")
    func clampOffsetScaleOne() {
        let size = CGSize(width: 402, height: 874)
        #expect(
            PinchZoomPolicy.clampOffset(
                CGPoint(x: 500, y: -500), zoomedSize: size, viewportSize: size) == .zero)
        #expect(
            PinchZoomPolicy.clampOffset(
                CGPoint(x: 1, y: 1), zoomedSize: size, viewportSize: size) == .zero)
    }

    @Test("An axis that does not exceed the viewport never pans on that axis")
    func clampOffsetPerAxis() {
        // Wider only: x pans, y pinned.
        #expect(
            PinchZoomPolicy.clampOffset(
                CGPoint(x: 999, y: 999),
                zoomedSize: CGSize(width: 800, height: 100),
                viewportSize: CGSize(width: 400, height: 100)) == CGPoint(x: 200, y: 0))
        // Zoomed smaller than viewport on both axes: no pan at all.
        #expect(
            PinchZoomPolicy.clampOffset(
                CGPoint(x: 50, y: 50),
                zoomedSize: CGSize(width: 200, height: 100),
                viewportSize: CGSize(width: 400, height: 200)) == .zero)
    }

    @Test("Non-positive or non-finite dimensions yield .zero")
    func clampOffsetInvalidDims() {
        let good = CGSize(width: 800, height: 800)
        let viewport = CGSize(width: 400, height: 400)
        let offset = CGPoint(x: 100, y: 100)
        #expect(PinchZoomPolicy.clampOffset(offset, zoomedSize: .zero, viewportSize: viewport) == .zero)
        #expect(
            PinchZoomPolicy.clampOffset(
                offset, zoomedSize: CGSize(width: -800, height: 800), viewportSize: viewport) == .zero)
        #expect(
            PinchZoomPolicy.clampOffset(
                offset, zoomedSize: CGSize(width: 800, height: CGFloat.nan), viewportSize: viewport) == .zero)
        #expect(
            PinchZoomPolicy.clampOffset(
                offset, zoomedSize: good, viewportSize: .zero) == .zero)
        #expect(
            PinchZoomPolicy.clampOffset(
                offset, zoomedSize: good, viewportSize: CGSize(width: 400, height: -CGFloat.infinity)) == .zero)
        #expect(
            PinchZoomPolicy.clampOffset(
                offset, zoomedSize: good, viewportSize: CGSize(width: CGFloat.infinity, height: 400)) == .zero)
    }

    @Test("Non-finite offset yields .zero")
    func clampOffsetNonFiniteOffset() {
        let zoomed = CGSize(width: 800, height: 800)
        let viewport = CGSize(width: 400, height: 400)
        #expect(
            PinchZoomPolicy.clampOffset(
                CGPoint(x: CGFloat.nan, y: 10), zoomedSize: zoomed, viewportSize: viewport) == .zero)
        #expect(
            PinchZoomPolicy.clampOffset(
                CGPoint(x: 10, y: CGFloat.infinity), zoomedSize: zoomed, viewportSize: viewport) == .zero)
    }
}
