import Foundation
import Testing

@testable import SmartTubeIOS

/// Pure V2 ambient-backdrop decisions (see `AmbientBackdropPolicy` in
/// `AmbientBackdropView.swift`). No rendering, no network, no sleeps: the
/// display gate, the modest/fixed visual constants, the clamps, the
/// concentric clip radius, the edge-fade locations, and the W3 decode
/// bucket are all pinned here so the glow stays subtle, cheap, and
/// layout-neutral by construction.
@Suite("Ambient backdrop policy (V2)")
struct AmbientBackdropPolicyTests {

    private var sampleURL: URL {
        URL(string: "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg")!
    }

    // MARK: - Display gate

    @Test("No thumbnail URL → no backdrop")
    func hiddenWithoutThumbnailURL() {
        #expect(!AmbientBackdropPolicy.shouldDisplay(thumbnailURL: nil))
    }

    @Test("Thumbnail URL present → backdrop displays")
    func shownWithThumbnailURL() {
        #expect(AmbientBackdropPolicy.shouldDisplay(thumbnailURL: sampleURL))
    }

    // MARK: - Fixed visual constants (modest, cheap, static)

    @Test("Opacity is the pinned modest value and within the clamp ceiling")
    func opacityPinnedModest() {
        #expect(AmbientBackdropPolicy.imageOpacity == 0.5)
        #expect(AmbientBackdropPolicy.imageOpacity > 0)
        #expect(AmbientBackdropPolicy.imageOpacity <= AmbientBackdropPolicy.maxOpacity)
    }

    @Test("Blur radius is fixed at the documented value for every frame size")
    func blurRadiusPinnedFixed() {
        #expect(AmbientBackdropPolicy.blurRadius == 32)
        #expect(AmbientBackdropPolicy.blurRadius > 0)
        #expect(AmbientBackdropPolicy.blurRadius <= AmbientBackdropPolicy.maxBlurRadius)
    }

    @Test("Saturation oversaturates (> 1.0) at the pinned value")
    func saturationPinned() {
        #expect(AmbientBackdropPolicy.saturation == 1.35)
        #expect(AmbientBackdropPolicy.saturation > 1)
    }

    @Test("Expansion is the pinned slight halo, within its clamp ceiling")
    func expansionPinned() {
        #expect(AmbientBackdropPolicy.expansion == 24)
        #expect(AmbientBackdropPolicy.expansion > 0)
        #expect(AmbientBackdropPolicy.expansion <= AmbientBackdropPolicy.maxExpansion)
    }

    @Test("Crossfade duration is pinned positive (Reduce Motion collapses it via DesignTokens.Motion)")
    func crossfadeDurationPinned() {
        #expect(AmbientBackdropPolicy.crossfadeDuration == 0.35)
        #expect(AmbientBackdropPolicy.crossfadeDuration > 0)
    }

    // MARK: - Clamps

    @Test("Opacity clamps to 0...maxOpacity")
    func opacityClamped() {
        #expect(AmbientBackdropPolicy.clampedOpacity(-1) == 0)
        #expect(AmbientBackdropPolicy.clampedOpacity(0) == 0)
        #expect(AmbientBackdropPolicy.clampedOpacity(AmbientBackdropPolicy.imageOpacity) == 0.5)
        #expect(AmbientBackdropPolicy.clampedOpacity(42) == AmbientBackdropPolicy.maxOpacity)
    }

    @Test("Blur radius clamps to 0...maxBlurRadius")
    func blurRadiusClamped() {
        #expect(AmbientBackdropPolicy.clampedBlurRadius(-8) == 0)
        #expect(AmbientBackdropPolicy.clampedBlurRadius(AmbientBackdropPolicy.blurRadius) == 32)
        #expect(AmbientBackdropPolicy.clampedBlurRadius(10_000) == AmbientBackdropPolicy.maxBlurRadius)
    }

    @Test("Expansion clamps to 0...maxExpansion")
    func expansionClamped() {
        #expect(AmbientBackdropPolicy.clampedExpansion(-24) == 0)
        #expect(AmbientBackdropPolicy.clampedExpansion(AmbientBackdropPolicy.expansion) == 24)
        #expect(AmbientBackdropPolicy.clampedExpansion(10_000) == AmbientBackdropPolicy.maxExpansion)
    }

    // MARK: - Concentric clip radius

    @Test("Player surface is square-edged today (pinned single source of truth)")
    func playerCornerRadiusPinnedZero() {
        // TOSPlayerView applies no clip shape to the player surface
        // (full-width 16:9 strip / full-bleed immersive). If a radius is
        // ever added there, update AmbientBackdropPolicy.playerCornerRadius
        // and this pin together.
        #expect(AmbientBackdropPolicy.playerCornerRadius == 0)
    }

    @Test("Clip radius is concentric: player radius + clamped expansion")
    func clipRadiusConcentric() {
        #expect(AmbientBackdropPolicy.clipCornerRadius(playerCornerRadius: 0, expansion: 24) == 24)
        #expect(AmbientBackdropPolicy.clipCornerRadius(playerCornerRadius: 8, expansion: 24) == 32)
        #expect(AmbientBackdropPolicy.clipCornerRadius(playerCornerRadius: 12, expansion: 0) == 12)
    }

    @Test("Clip radius never goes negative and clamps oversized expansion")
    func clipRadiusClamped() {
        #expect(AmbientBackdropPolicy.clipCornerRadius(playerCornerRadius: -4, expansion: 24) == 24)
        #expect(AmbientBackdropPolicy.clipCornerRadius(playerCornerRadius: 0, expansion: -10) == 0)
        #expect(
            AmbientBackdropPolicy.clipCornerRadius(playerCornerRadius: 0, expansion: 10_000)
                == AmbientBackdropPolicy.maxExpansion)
    }

    @Test("Default clip radius resolves to expansion for today's square-edged player")
    func defaultClipRadius() {
        #expect(AmbientBackdropPolicy.clipCornerRadius() == AmbientBackdropPolicy.expansion)
    }

    // MARK: - Edge fade

    @Test("Edge fade locations are symmetric with a clear middle")
    func edgeFadeLocationsSymmetric() {
        let locations = AmbientBackdropPolicy.edgeFadeLocations()
        #expect(locations.start == AmbientBackdropPolicy.edgeFadeFraction)
        #expect(locations.start > 0)
        #expect(locations.start < 0.5)
        #expect(locations.end == 1 - locations.start)
        #expect(locations.end > locations.start)
    }

    // MARK: - W3 decode bucket reuse

    @Test("Target pixel size resolves to the existing 480 bucket (no new pipeline parameters)")
    func targetPixelSizeUsesExistingBucket() {
        #expect(AmbientBackdropPolicy.targetPixelSize == 480)
        let key = ThumbnailCacheKey(
            url: sampleURL, requestedMaxPixelSize: AmbientBackdropPolicy.targetPixelSize)
        #expect(key.maxPixelSize == 480)
        #expect(key.url == sampleURL)
    }
}
