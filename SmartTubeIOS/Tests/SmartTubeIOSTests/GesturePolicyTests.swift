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
