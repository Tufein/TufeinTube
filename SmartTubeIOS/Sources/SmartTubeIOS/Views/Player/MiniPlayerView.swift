import Foundation

// MARK: - MiniPlayerSwipe (W7)

/// Pure vertical-swipe decision for the mini-player bar, shared by the
/// AVPlayer (`MiniPlayerView`) and TOS (`TOSMiniPlayerView`) bars so both
/// surfaces use identical thresholds. Lives outside the `#if os(iOS)`
/// views below (same pattern as `MainTabView.resolvedMiniPlayerBottomInset`)
/// so the decision is unit-testable on macOS package builds.
///
/// Sign convention matches `DragGesture.Value.translation` / UIKit: positive
/// height and velocity are downward, negative are upward.
enum MiniPlayerSwipeAction: Equatable, Sendable {
    /// Swipe up past threshold → expand to fullscreen.
    case expand
    /// Swipe down past threshold → close/stop.
    case close
    /// Below threshold (or horizontal-dominant) → spring back, no state change.
    case none
}

enum MiniPlayerSwipe {
    /// Translation (pt) that commits a vertical mini-player swipe. Smaller
    /// than the fullscreen swipe-down-to-mini threshold (90pt,
    /// TUFEIN-W7-ROADMAP §1) because the bar itself is only 64pt tall.
    static let translationThreshold: Double = 60

    /// Velocity (pt/s) that commits a flick even below the translation threshold.
    static let velocityThreshold: Double = 600

    /// Vertical intent wins only when the vertical component dominates:
    /// `abs(height) > abs(width)` — the same guard shape as the player
    /// overlay swipe navigation. Horizontal-dominant drags never trigger.
    static func isVerticalDominant(translationWidth: Double, translationHeight: Double) -> Bool {
        guard translationWidth.isFinite, translationHeight.isFinite else { return false }
        return abs(translationHeight) > abs(translationWidth)
    }

    static func action(
        translationWidth: Double,
        translationHeight: Double,
        velocityY: Double
    ) -> MiniPlayerSwipeAction {
        guard translationWidth.isFinite, translationHeight.isFinite, velocityY.isFinite,
            isVerticalDominant(
                translationWidth: translationWidth,
                translationHeight: translationHeight)
        else { return .none }
        if translationHeight <= -translationThreshold || velocityY <= -velocityThreshold {
            return .expand
        }
        if translationHeight >= translationThreshold || velocityY >= velocityThreshold {
            return .close
        }
        return .none
    }
}

// MARK: - MiniPlayerPopupDrag (W8)

/// Corner the fallback mini-player snaps to on release of a popup drag.
enum MiniPlayerDockCorner: Equatable, Sendable {
    case topLeading
    case topTrailing
    case bottomLeading
    case bottomTrailing
}

/// Offset of the mini-player bar relative to its docked (default bottom-bar)
/// position, in points. `(0, 0)` is the visually unchanged docked bar.
struct MiniPlayerPopupOffset: Equatable, Sendable {
    var x: Double
    var y: Double

    static let zero = MiniPlayerPopupOffset(x: 0, y: 0)
}

/// Geometry the popup-drag decisions need, all in container (global/window)
/// coordinates. The container rect is the host-provided area the bar may
/// occupy: its trailing/bottom edges come from the bar's docked global frame
/// (the current host docks the full-width bar at the bottom of that area,
/// above the tab-bar spacer), its leading/top edges are the window edges.
/// `safeInsetBottom` is therefore 0 at the current call sites — the container
/// bottom already sits above the tab bar / home-indicator zone, so applying
/// the window bottom inset again would double-count it (see
/// `MiniPlayerSwipeModifier`).
struct MiniPlayerPopupGeometry: Equatable, Sendable {
    var containerMinX: Double
    var containerMinY: Double
    var containerMaxX: Double
    var containerMaxY: Double
    var barWidth: Double
    var barHeight: Double
    var dockedOriginX: Double
    var dockedOriginY: Double
    var safeInsetTop: Double
    var safeInsetLeading: Double
    var safeInsetBottom: Double
    var safeInsetTrailing: Double
}

/// Result of snapping a candidate offset to its nearest corner.
struct MiniPlayerPopupSnap: Equatable, Sendable {
    var offset: MiniPlayerPopupOffset
    var corner: MiniPlayerDockCorner
}

/// Pure clamp / snap-to-corner decisions for dragging the fallback
/// mini-player as a floating pop-up inside the app (W8). Lives outside the
/// `#if os(iOS)` views (same pattern as `MiniPlayerSwipe`) so the decisions
/// are unit-testable on macOS package builds.
///
/// Origins are the bar's top-left in container coordinates. The docked
/// origin is a valid snap target by construction: each axis' allowed range
/// is extended to include it, so a drag starting at the dock never jumps
/// (the docked bar already sits inside the host's 10pt horizontal padding /
/// above-tab-bar bottom) and the full-width bar — whose width can never
/// satisfy a few-pt inset on both sides at once — collapses to the docked
/// x on that axis instead of clipping off either screen edge. Snapped
/// corners otherwise sit `edgeInset` inside the safe edges.
enum MiniPlayerPopupDrag {
    /// Inset (pt) a snapped corner keeps from the safe edges.
    static let edgeInset: Double = 12

    /// Subtle scale applied to the bar while a popup drag is in flight
    /// (identity under Reduce Motion / when not dragging).
    static let liftScale: Double = 1.03

    /// Scale factor for the live lift. Pure so the Reduce Motion collapse
    /// is testable without gesture simulation.
    static func liftScale(isDragging: Bool, reduceMotion: Bool) -> Double {
        isDragging && !reduceMotion ? liftScale : 1
    }

    /// Allowed origin range on one axis, extended to include the docked
    /// origin. Returns nil for unusable geometry (zero-size container/bar
    /// or non-finite values): the bar then simply stays at its dock offset.
    private static func effectiveRange(
        lower: Double,
        upper: Double,
        docked: Double
    ) -> (lower: Double, upper: Double)? {
        guard lower.isFinite, upper.isFinite, docked.isFinite else { return nil }
        return (min(lower, docked), max(upper, docked))
    }

    private static func sanitizeInset(_ value: Double) -> Double {
        value.isFinite ? max(0, value) : 0
    }

    /// Per-axis allowed origin ranges (extended to include the dock), or
    /// nil when the geometry is unusable.
    private static func originRanges(
        _ geometry: MiniPlayerPopupGeometry
    ) -> (x: (lower: Double, upper: Double), y: (lower: Double, upper: Double))? {
        guard
            geometry.containerMinX.isFinite, geometry.containerMinY.isFinite,
            geometry.containerMaxX > geometry.containerMinX,
            geometry.containerMaxY > geometry.containerMinY,
            geometry.barWidth > 0, geometry.barHeight > 0,
            geometry.dockedOriginX.isFinite, geometry.dockedOriginY.isFinite
        else { return nil }
        guard
            let x = effectiveRange(
                lower: geometry.containerMinX + sanitizeInset(geometry.safeInsetLeading) + edgeInset,
                upper: geometry.containerMaxX - sanitizeInset(geometry.safeInsetTrailing)
                    - edgeInset - geometry.barWidth,
                docked: geometry.dockedOriginX),
            let y = effectiveRange(
                lower: geometry.containerMinY + sanitizeInset(geometry.safeInsetTop) + edgeInset,
                upper: geometry.containerMaxY - sanitizeInset(geometry.safeInsetBottom)
                    - edgeInset - geometry.barHeight,
                docked: geometry.dockedOriginY)
        else { return nil }
        return (x, y)
    }

    /// Offset to display while dragging: the dock offset plus the live
    /// translation, clamped so the bar stays inside the container's safe
    /// edges (`edgeInset` inside them, docked origin always allowed).
    static func clampedCandidateOffset(
        dockOffset: MiniPlayerPopupOffset,
        translationX: Double,
        translationY: Double,
        geometry: MiniPlayerPopupGeometry
    ) -> MiniPlayerPopupOffset {
        guard translationX.isFinite, translationY.isFinite,
            dockOffset.x.isFinite, dockOffset.y.isFinite,
            let ranges = originRanges(geometry)
        else { return dockOffset }
        let candidateX = geometry.dockedOriginX + dockOffset.x + translationX
        let candidateY = geometry.dockedOriginY + dockOffset.y + translationY
        return MiniPlayerPopupOffset(
            x: min(max(candidateX, ranges.x.lower), ranges.x.upper) - geometry.dockedOriginX,
            y: min(max(candidateY, ranges.y.lower), ranges.y.upper) - geometry.dockedOriginY)
    }

    /// Nearest-corner snap for a candidate offset (typically the clamped
    /// candidate from `clampedCandidateOffset`): each axis independently
    /// picks its nearer range end (ties go to leading/top), so the result
    /// is the container corner nearest the candidate's origin. With
    /// unusable geometry this is the docked corner at offset `.zero`.
    static func snappedOffset(
        candidateOffset: MiniPlayerPopupOffset,
        geometry: MiniPlayerPopupGeometry
    ) -> MiniPlayerPopupSnap {
        guard candidateOffset.x.isFinite, candidateOffset.y.isFinite,
            let ranges = originRanges(geometry)
        else {
            return MiniPlayerPopupSnap(offset: .zero, corner: .bottomLeading)
        }
        let candidateX = geometry.dockedOriginX + candidateOffset.x
        let candidateY = geometry.dockedOriginY + candidateOffset.y
        let midX = (ranges.x.lower + ranges.x.upper) / 2
        let midY = (ranges.y.lower + ranges.y.upper) / 2
        let isLeading = candidateX <= midX
        let isTop = candidateY <= midY
        let originX = isLeading ? ranges.x.lower : ranges.x.upper
        let originY = isTop ? ranges.y.lower : ranges.y.upper
        let corner: MiniPlayerDockCorner
        switch (isTop, isLeading) {
        case (true, true): corner = .topLeading
        case (true, false): corner = .topTrailing
        case (false, true): corner = .bottomLeading
        case (false, false): corner = .bottomTrailing
        }
        return MiniPlayerPopupSnap(
            offset: MiniPlayerPopupOffset(
                x: originX - geometry.dockedOriginX,
                y: originY - geometry.dockedOriginY),
            corner: corner)
    }

    /// Release decision for a popup drag that the W7 swipe did not claim
    /// (`MiniPlayerSwipe.action(...) == .none`): clamp the live candidate,
    /// then snap it to the nearest corner.
    static func snappedOffset(
        dockOffset: MiniPlayerPopupOffset,
        translationX: Double,
        translationY: Double,
        geometry: MiniPlayerPopupGeometry
    ) -> MiniPlayerPopupSnap {
        snappedOffset(
            candidateOffset: clampedCandidateOffset(
                dockOffset: dockOffset,
                translationX: translationX,
                translationY: translationY,
                geometry: geometry),
            geometry: geometry)
    }
}

#if os(iOS)
import SwiftUI
import UIKit
import SmartTubeIOSCore

// MARK: - MiniPlayerView

/// Compact bar overlaid at the bottom of MainTabView when the player is minimized.
/// Shows a live video thumbnail (the shared PersistentPlayerHostView), title,
/// channel, play/pause button, and a close button.
/// Tapping the bar expands back to full-screen.
struct MiniPlayerView: View {
    @Environment(PlayerStateStore.self) private var playerState

    /// Dynamic Type-adaptive glyph sizes (default values apply at the Large
    /// content size, so the default layout is unchanged).
    @ScaledMetric(relativeTo: .body) private var playPauseGlyphSize: CGFloat = 17
    @ScaledMetric(relativeTo: .body) private var closeGlyphSize: CGFloat = 13

    var body: some View {
        HStack(spacing: 10) {
            // Live video thumbnail (same AVPlayerLayer, transplanted here)
            MiniPlayerLayerView(hostView: playerState.playerHostView)
                .frame(width: 88, height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(DesignTokens.Overlay.onMediaText(opacity: 0.14), lineWidth: 0.75)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(playerState.playingVideo?.title ?? "")
                    .font(DesignTokens.Typography.subheadlineSemibold)
                    .lineLimit(1)
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier(AccessibilityID.MiniPlayer.titleLabel)
                Text(playerState.playingVideo?.channelTitle ?? "")
                    .font(DesignTokens.Typography.caption)
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            Button {
                playerState.vm.togglePlayPause()
            } label: {
                Image(systemName: playerState.vm.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: playPauseGlyphSize, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 38, height: 38)
                    .background(DesignTokens.Surface.fill(opacity: 0.10), in: Circle())
                    .frame(
                        width: DesignTokens.Layout.minTapTarget,
                        height: DesignTokens.Layout.minTapTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playPauseAccessibilityLabel)
            .accessibilityValue(
                playerState.vm.isPlaying ? Text("Playing") : Text("Paused")
            )
            .accessibilityIdentifier(AccessibilityID.MiniPlayer.playPauseButton)

            Button {
                playerState.stop()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: closeGlyphSize, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
                    .background(DesignTokens.Surface.fill(opacity: 0.06), in: Circle())
                    .frame(
                        width: DesignTokens.Layout.minTapTarget,
                        height: DesignTokens.Layout.minTapTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Close", bundle: .module))
            .accessibilityIdentifier(AccessibilityID.MiniPlayer.closeButton)
        }
        .padding(.horizontal, 10)
        .frame(height: 64)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(DesignTokens.Surface.border(opacity: 0.18), lineWidth: 1)
        )
        .shadow(color: DesignTokens.Overlay.mediaScrim(opacity: 0.45), radius: 14, y: 6)
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .contentShape(Rectangle())
        .onTapGesture { playerState.expand() }
        // W7 swipe (up expands, down closes — same paths as tap / ✕ above) kept
        // intact, plus W8 popup drag: other drags move the bar as a floating
        // pop-up and snap it to the nearest corner on release. `resetID` is
        // the playing video's id, so starting a new video re-docks the pop-up
        // to the bottom bar (existing view identity — no store changes; the
        // modifier's @State also resets when this view leaves the hierarchy).
        .modifier(
            MiniPlayerSwipeModifier(
                onExpand: { playerState.expand() },
                onClose: { playerState.stop() },
                resetID: playerState.playingVideo?.id
            )
        )
        // Ensure child buttons remain individually discoverable by XCTest even though
        // the enclosing HStack carries its own onTapGesture (which can cause SwiftUI
        // to group all children into a single accessibility element).
        .accessibilityElement(children: .contain)
        // Tapping the bar expands the player; the hint makes that discoverable
        // to VoiceOver without changing the bar's element type for XCUITest.
        .accessibilityHint(Text("Expand player", bundle: .module))
        // VoiceOver custom actions mirror the swipe-up / swipe-down gestures.
        .accessibilityAction(named: Text("Expand player", bundle: .module)) {
            playerState.expand()
        }
        .accessibilityAction(named: Text("Close", bundle: .module)) {
            playerState.stop()
        }
        .accessibilityIdentifier(AccessibilityID.MiniPlayer.bar)
    }

    private var playPauseAccessibilityLabel: Text {
        playerState.vm.isPlaying
            ? Text("Pause", bundle: .module)
            : Text("Play", bundle: .module)
    }
}

// MARK: - MiniPlayerSwipeModifier

/// W7 vertical swipe + W8 popup drag on the mini-player bar. Applied to the
/// bar container — never to a live layer view (`MiniPlayerLayerView` /
/// `TOSMiniPlayerLayerView`) — so the offset/scale transforms below are pure
/// render transforms and cannot detach the transplanted player layer (the
/// AVPlayer host / WKWebView stays in its container; playback is untouched).
///
/// Release arbitration (W7 intact first): `MiniPlayerSwipe.action` decides
/// first — a vertical-dominant flick past its thresholds still expands
/// (up) / closes (down) exactly as in W7. Every other release (sub-threshold
/// or horizontal/diagonal drags, which W7 ignored) commits the W8 popup
/// move: the bar springs to the nearest corner (`MiniPlayerPopupDrag`),
/// e.g. a diagonal drag up-left docks it at the top-leading corner. The bar
/// visibly follows the finger in both axes while dragging, with a subtle
/// scale lift; one deliberate consequence of keeping W7 byte-identical is
/// that a purely vertical drag *to* a top/bottom corner expands/closes
/// instead of docking there — corner moves use horizontal/diagonal drags.
///
/// `.simultaneousGesture` mirrors the player-overlay precedent
/// (`PlayerView+Lifecycle`): child buttons (play/pause, close, expand) keep
/// working. The modifier adds no accessibility elements or identifiers and
/// the drag state is not exposed to the accessibility tree — the bar's
/// `.contain` subtree, hint, and Expand/Close custom actions (applied by
/// the owning views around this modifier) are unchanged. Reduce Motion:
/// the bar does not follow the finger and does not lift (W7 precedent);
/// the release snap/tap-back still applies, instantly and without spring
/// (`DesignTokens.Motion.perform` with a nil animation).
///
/// Container geometry comes from a non-layout-affecting `GeometryReader`
/// probe in the bar's background: it reports the bar's global frame while
/// docked (offset zero), from which `popupGeometry` derives the host
/// container (window leading/top edges; docked trailing/bottom edges as the
/// host-provided limits) plus the window safe insets. Dock offset, live
/// translation, and the captured docked frame are `@State` local to each
/// mini view's modifier instance — the AVPlayer and TOS bars never coexist,
/// so no shared store is needed (and none was added). The dock resets when
/// `resetID` (the current video's id) changes, and naturally when the mini
/// view leaves the hierarchy (expand/stop), via ordinary view identity.
struct MiniPlayerSwipeModifier: ViewModifier {
    let onExpand: () -> Void
    let onClose: () -> Void
    /// Current video id; a change re-docks the pop-up to the bottom bar.
    var resetID: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Committed dock offset relative to the default bottom bar (W8 snap).
    @State private var dockOffset: CGSize = .zero
    /// Live raw translation of the in-flight drag (zero between drags).
    @State private var dragTranslation: CGSize = .zero
    @State private var isDragging = false
    /// Bar's global frame captured while docked (offset zero); nil until
    /// the probe's first report. Layout size is unaffected by the probe.
    @State private var dockedFrame: CGRect = .zero
    @State private var lastTranslationHeight: CGFloat = 0
    @State private var lastSampleTime: Date?
    /// Last sampled vertical velocity in pt/s (positive = downward).
    @State private var dragVelocityY: Double = 0

    func body(content: Content) -> some View {
        content
            // GeometryReader probe sized to the bar (backgrounds do not
            // affect layout): captures the docked global frame the popup
            // clamp/snap math needs. Updates are ignored while undocked or
            // dragging, when the rendered frame reflects the pop-up offset
            // rather than the host's dock. No accessibility surface: a
            // clear background inside the bar's existing `.contain` subtree.
            .background {
                GeometryReader { probe in
                    Color.clear
                        .onChange(of: probe.frame(in: .global), initial: true) { _, newFrame in
                            guard dockOffset == .zero, dragTranslation == .zero else { return }
                            dockedFrame = newFrame
                        }
                }
            }
            .offset(x: displayedOffset.width, y: displayedOffset.height)
            .scaleEffect(
                CGFloat(
                    MiniPlayerPopupDrag.liftScale(isDragging: isDragging, reduceMotion: reduceMotion))
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 10, coordinateSpace: .global)
                    .onChanged(handleChanged)
                    .onEnded(handleEnded)
            )
            .onChange(of: resetID) { _, _ in
                // New video started while the mini bar stayed mounted:
                // re-dock instantly (no spring across the screen). The
                // probe recaptures the docked frame once offset is zero.
                dockOffset = .zero
                dragTranslation = .zero
                isDragging = false
            }
    }

    /// Dock offset plus, mid-drag, the clamped live translation. Under
    /// Reduce Motion the bar stays at its dock while dragging (W7
    /// precedent); the release snap still commits from the raw translation.
    private var displayedOffset: CGSize {
        guard isDragging else { return dockOffset }
        guard !reduceMotion, let geometry = popupGeometry else { return dockOffset }
        let clamped = MiniPlayerPopupDrag.clampedCandidateOffset(
            dockOffset: popupOffset(dockOffset),
            translationX: Double(dragTranslation.width),
            translationY: Double(dragTranslation.height),
            geometry: geometry)
        return CGSize(width: CGFloat(clamped.x), height: CGFloat(clamped.y))
    }

    /// Host container + bar geometry for the pure popup decisions, or nil
    /// before the probe's first docked report. The container's trailing
    /// edge is the docked bar's trailing edge and its bottom edge is the
    /// docked bar's bottom edge: in the current host the bar is full-width
    /// docked at the bottom of the overlay area (above the tab-bar spacer),
    /// so those edges are the window trailing edge and the above-tab-bar
    /// limit — the window's own bottom safe inset is deliberately not
    /// applied again (`safeInsetBottom: 0`). See the integrator host
    /// contract in the W8 report if the host geometry changes.
    private var popupGeometry: MiniPlayerPopupGeometry? {
        guard dockedFrame.width > 0, dockedFrame.height > 0 else { return nil }
        let safeInsets = windowSafeInsets
        return MiniPlayerPopupGeometry(
            containerMinX: 0,
            containerMinY: 0,
            containerMaxX: Double(dockedFrame.maxX),
            containerMaxY: Double(dockedFrame.maxY),
            barWidth: Double(dockedFrame.width),
            barHeight: Double(dockedFrame.height),
            dockedOriginX: Double(dockedFrame.minX),
            dockedOriginY: Double(dockedFrame.minY),
            safeInsetTop: Double(safeInsets.top),
            safeInsetLeading: Double(safeInsets.left),
            safeInsetBottom: 0,
            safeInsetTrailing: Double(safeInsets.right))
    }

    /// Window safe insets from the key window (zero when no window scene is
    /// reachable, e.g. previews): only the top/leading/trailing insets are
    /// used — see `popupGeometry` for why the bottom inset is not.
    private var windowSafeInsets: UIEdgeInsets {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?
            .keyWindow?
            .safeAreaInsets ?? .zero
    }

    private func popupOffset(_ size: CGSize) -> MiniPlayerPopupOffset {
        MiniPlayerPopupOffset(x: Double(size.width), y: Double(size.height))
    }

    private func handleChanged(_ value: DragGesture.Value) {
        if let lastSampleTime {
            let deltaTime = value.time.timeIntervalSince(lastSampleTime)
            if deltaTime > 0.001 {
                dragVelocityY =
                    Double(value.translation.height - lastTranslationHeight) / deltaTime
            }
        }
        lastSampleTime = value.time
        lastTranslationHeight = value.translation.height
        dragTranslation = value.translation
        // Spring the subtle lift in on the first sample of a drag; the
        // offset itself is driven unanimated by `displayedOffset` above.
        // Under Reduce Motion `perform` runs without animation and the
        // lift scale collapses to identity.
        if !isDragging {
            DesignTokens.Motion.perform(
                reduceMotion: reduceMotion,
                animation: DesignTokens.Motion.spring
            ) {
                isDragging = true
            }
        }
    }

    private func handleEnded(_ value: DragGesture.Value) {
        var velocityY = dragVelocityY
        if let lastSampleTime {
            let deltaTime = value.time.timeIntervalSince(lastSampleTime)
            if deltaTime > 0.001 {
                velocityY =
                    Double(value.translation.height - lastTranslationHeight) / deltaTime
            }
        }
        // Raw release translation, not the Reduce-Motion-frozen displayed
        // offset: W7 was threshold-only under Reduce Motion, and the W8
        // snap likewise commits from the gesture the user actually made.
        let translationX = Double(value.translation.width)
        let translationY = Double(value.translation.height)
        let action = MiniPlayerSwipe.action(
            translationWidth: translationX,
            translationHeight: translationY,
            velocityY: velocityY)
        lastSampleTime = nil
        lastTranslationHeight = 0
        dragVelocityY = 0
        switch action {
        case .expand:
            // W7 path unchanged: back to the dock, then expand. The dock
            // offset itself is untouched (the view is leaving the mini
            // hierarchy, which resets this modifier's @State anyway).
            dragTranslation = .zero
            isDragging = false
            onExpand()
        case .close:
            dragTranslation = .zero
            isDragging = false
            onClose()
        case .none:
            // W8 popup move: snap the clamped candidate to its nearest
            // corner and commit it as the new dock. Without captured
            // geometry there is nothing to snap against, so the bar simply
            // springs back to its current dock (the pre-W8 behaviour).
            let target: CGSize
            if let geometry = popupGeometry {
                let snap = MiniPlayerPopupDrag.snappedOffset(
                    dockOffset: popupOffset(dockOffset),
                    translationX: translationX,
                    translationY: translationY,
                    geometry: geometry)
                target = CGSize(width: CGFloat(snap.offset.x), height: CGFloat(snap.offset.y))
            } else {
                target = dockOffset
            }
            // Spring under normal motion; instant (no animation) under
            // Reduce Motion via `DesignTokens.Motion.perform`.
            DesignTokens.Motion.perform(
                reduceMotion: reduceMotion,
                animation: DesignTokens.Motion.spring
            ) {
                dockOffset = target
                dragTranslation = .zero
                isDragging = false
            }
        }
    }
}

// MARK: - MiniPlayerLayerView

/// UIViewRepresentable that embeds PersistentPlayerHostView as a subview.
/// UIView.addSubview transplants the hostView from the full-screen context
/// automatically — no explicit removeFromSuperview needed.
private struct MiniPlayerLayerView: UIViewRepresentable {
    let hostView: PersistentPlayerHostView

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        // UIKit video-surface backdrop (not a SwiftUI scrim) — stays true black.
        container.backgroundColor = .black
        hostView.videoGravity = .resizeAspectFill
        hostView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(hostView)
        NSLayoutConstraint.activate([
            hostView.topAnchor.constraint(equalTo: container.topAnchor),
            hostView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            hostView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hostView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
#endif
