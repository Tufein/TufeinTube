#if !os(tvOS)
import SwiftUI

// MARK: - AmbientBackdropPolicy (pure decisions)

/// Pure constants/clamps for `AmbientBackdropView`, extracted so the visual
/// decisions (opacity, blur, expansion, clip radius, edge fade, decode bucket)
/// are unit-testable without rendering. One definition per value — the view
/// below reads only these constants.
enum AmbientBackdropPolicy {
    /// Opacity of the blurred thumbnail layer. Modest by design: the centre
    /// of the layer sits behind the opaque WKWebView, so this value mainly
    /// sets the strength of the visible halo around the player.
    static let imageOpacity: Double = 0.5
    /// Ceiling for `clampedOpacity(_:)` — future callers cannot exceed the
    /// "subtle" range.
    static let maxOpacity: Double = 0.6

    /// Fixed blur radius (points) for every frame size. Fixed (documented
    /// V2 choice) so the backdrop is one rasterized static layer: no
    /// size-dependent recompute and no per-frame filter work.
    static let blurRadius: CGFloat = 32
    /// Ceiling for `clampedBlurRadius(_:)`.
    static let maxBlurRadius: CGFloat = 64

    /// Oversaturation factor applied before blurring (YouTube ambient feel).
    static let saturation: Double = 1.35

    /// How far (points) the backdrop extends beyond the player frame on
    /// every side — the visible halo. Applied only as negative padding
    /// inside overlay content, so it never sizes the host.
    static let expansion: CGFloat = 24
    /// Ceiling for `clampedExpansion(_:)`.
    static let maxExpansion: CGFloat = 48

    /// Corner radius of the TOS player surface itself. The surface is
    /// square-edged today (full-width 16:9 strip / full-bleed immersive; no
    /// clip shape anywhere in TOSPlayerView), so this is 0 and the backdrop
    /// clips concentrically at `0 + expansion`. If the player ever gains a
    /// radius, update this single constant and the clip follows concentrically.
    static let playerCornerRadius: CGFloat = 0

    /// Fraction of the frame width/height over which the edges fade to the
    /// theme background (top/bottom for the vertical gradient,
    /// leading/trailing for the horizontal one).
    static let edgeFadeFraction: CGFloat = 0.22

    /// Crossfade duration (seconds) when the thumbnail changes. Routed
    /// through `DesignTokens.Motion.animation(reduceMotion:…)`, so Reduce
    /// Motion collapses it to a static swap.
    static let crossfadeDuration: Double = 0.35

    /// Long-edge decode size requested from the W3 thumbnail pipeline.
    /// 480px resolves to the existing 480 bucket in `ThumbnailCacheKey`
    /// (no new pipeline parameters); at a 32pt blur a mid-size bucket is
    /// indistinguishable from a full-size decode, and it is usually already
    /// cached/coalesced by feed and watch-page rows.
    static let targetPixelSize: Int = 480

    /// The backdrop renders only when a thumbnail URL exists.
    static func shouldDisplay(thumbnailURL: URL?) -> Bool {
        thumbnailURL != nil
    }

    static func clampedOpacity(_ value: Double) -> Double {
        min(max(value, 0), maxOpacity)
    }

    static func clampedBlurRadius(_ value: CGFloat) -> CGFloat {
        min(max(value, 0), maxBlurRadius)
    }

    static func clampedExpansion(_ value: CGFloat) -> CGFloat {
        min(max(value, 0), maxExpansion)
    }

    /// Concentric clip radius: player radius plus (clamped) expansion, so
    /// the backdrop's corners stay parallel to the player's at any size.
    static func clipCornerRadius(playerCornerRadius: CGFloat, expansion: CGFloat) -> CGFloat {
        max(0, playerCornerRadius) + clampedExpansion(expansion)
    }

    static func clipCornerRadius() -> CGFloat {
        clipCornerRadius(
            playerCornerRadius: AmbientBackdropPolicy.playerCornerRadius,
            expansion: AmbientBackdropPolicy.expansion)
    }

    /// Gradient stop locations for the edge fade: opaque theme background at
    /// both ends, clear through the middle. `start` is clamped to 0...0.5 so
    /// the clear middle never inverts.
    static func edgeFadeLocations() -> (start: CGFloat, end: CGFloat) {
        let start = min(max(edgeFadeFraction, 0), 0.5)
        return (start: start, end: 1 - start)
    }
}

// MARK: - AmbientBackdropView (V2 ambient player)
//
// Subtle ambient glow behind/around the TOS player surface, derived from
// the current video's static thumbnail (YouTube "ambient mode" feel).
//
// Deliberately cheap and static:
// - The source is the video thumbnail loaded through the W3
//   `CachedAsyncImage` pipeline (coalesced fetch, off-main bucketed decode,
//   shared cache) at the 480px bucket — never raw `AsyncImage`.
// - No per-frame sampling and no video-frame capture: snapshotting the
//   WKWebView (`takeSnapshot`) would rasterize the web surface, jank
//   playback, and fight the PiP/fullscreen constraints documented in
//   TOSPlayerView. Explicitly out of scope; the glow derives from the
//   thumbnail only and never animates (fixed blur, static image).
// - Crossfade on video change is the only motion, and it routes through
//   `DesignTokens.Motion` so Reduce Motion renders a static swap.
//
// Layout neutrality (TOSPlayerView's W6/W7 geometry depends on it):
// - The host is a plain `Color.clear` anchor sized purely by the proposal
//   it receives; all expanded content lives in `.overlay`, which never
//   influences host size. No `GeometryReader` (TOSPlayerView reads
//   `geo.safeAreaInsets` for the back button and swipe-down activation
//   height) and no `.ignoresSafeArea()` (that would distort those insets).
// - The 24pt halo is drawn by negative padding inside the overlay, so it
//   overflows the player frame visually without changing any layout
//   metrics, safe-area reports, or hit areas. It never intercepts touches
//   (`allowsHitTesting(false)`) and is hidden from Accessibility.
//
// Known limitation: in immersive full-bleed layout (and on macOS) the
// opaque WKWebView covers the backdrop entirely; the halo is visible in
// the watch-page layout, where it spills past the player frame — above
// it into the safe-area strip, and below it underneath the watch page,
// whose opaque theme background paints over the bottom spill.

struct AmbientBackdropView: View {
    let thumbnailURL: URL?

    @Environment(\.appTheme) private var appTheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if AmbientBackdropPolicy.shouldDisplay(thumbnailURL: thumbnailURL),
                    let thumbnailURL
                {
                    ambientImage(url: thumbnailURL)
                        .id(thumbnailURL)
                        .transition(.opacity)
                        .animation(
                            DesignTokens.Motion.animation(
                                reduceMotion: reduceMotion,
                                .easeInOut(duration: AmbientBackdropPolicy.crossfadeDuration)),
                            value: thumbnailURL)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func ambientImage(url: URL) -> some View {
        CachedAsyncImage(
            url: url,
            targetPixelSize: AmbientBackdropPolicy.targetPixelSize
        ) {
            Color.clear
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Negative padding inside overlay content: expands the drawn image
        // `expansion` points past the player frame on every side without
        // affecting the host's layout size (overlay content never sizes
        // its host).
        .padding(-AmbientBackdropPolicy.expansion)
        .saturation(AmbientBackdropPolicy.saturation)
        .blur(radius: AmbientBackdropPolicy.blurRadius)
        .opacity(AmbientBackdropPolicy.clampedOpacity(AmbientBackdropPolicy.imageOpacity))
        .clipShape(
            RoundedRectangle(
                cornerRadius: AmbientBackdropPolicy.clipCornerRadius(), style: .continuous)
        )
        .overlay { edgeFade }
        .clipShape(
            RoundedRectangle(
                cornerRadius: AmbientBackdropPolicy.clipCornerRadius(), style: .continuous))
    }

    /// Fades every edge to the theme background so the clip boundary and
    /// blur bleed melt into the page instead of ending in a hard line.
    private var edgeFade: some View {
        let locations = AmbientBackdropPolicy.edgeFadeLocations()
        let stops: [Gradient.Stop] = [
            .init(color: appTheme.background, location: 0),
            .init(color: .clear, location: Double(locations.start)),
            .init(color: .clear, location: Double(locations.end)),
            .init(color: appTheme.background, location: 1),
        ]
        return ZStack {
            LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
            LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
        }
        .allowsHitTesting(false)
    }
}
#endif
