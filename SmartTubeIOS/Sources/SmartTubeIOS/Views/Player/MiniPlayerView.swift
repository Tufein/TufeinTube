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
        // W7: swipe up expands, swipe down closes (same paths as tap / ✕ above).
        .modifier(
            MiniPlayerSwipeModifier(
                onExpand: { playerState.expand() },
                onClose: { playerState.stop() }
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

/// Vertical swipe on the mini-player bar (W7): up expands, down closes, below
/// threshold springs back with no state change. Applied to the bar container —
/// never to a live layer view (`MiniPlayerLayerView` / `TOSMiniPlayerLayerView`) —
/// so the offset transform below cannot detach the transplanted player layer
/// (the AVPlayer host / WKWebView stays in its container; playback is untouched).
///
/// `.simultaneousGesture` mirrors the player-overlay precedent
/// (`PlayerView+Lifecycle`): child buttons (play/pause, close, expand) keep
/// working, while `MiniPlayerSwipe`'s dominance guard keeps horizontal drags
/// from ever firing a vertical action. Reduce Motion: the bar does not follow
/// the finger and the spring-back runs without animation (`DesignTokens.Motion`).
struct MiniPlayerSwipeModifier: ViewModifier {
    let onExpand: () -> Void
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragOffset: CGFloat = 0
    @State private var lastTranslationHeight: CGFloat = 0
    @State private var lastSampleTime: Date?
    /// Last sampled vertical velocity in pt/s (positive = downward).
    @State private var dragVelocityY: Double = 0

    func body(content: Content) -> some View {
        content
            .offset(y: dragOffset)
            .simultaneousGesture(
                DragGesture(minimumDistance: 10, coordinateSpace: .global)
                    .onChanged(handleChanged)
                    .onEnded(handleEnded)
            )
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
        // Follow the finger only on clear vertical intent; under Reduce Motion
        // the bar stays put and the swipe is threshold-only.
        dragOffset =
            !reduceMotion
                && MiniPlayerSwipe.isVerticalDominant(
                    translationWidth: Double(value.translation.width),
                    translationHeight: Double(value.translation.height))
            ? value.translation.height : 0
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
        let action = MiniPlayerSwipe.action(
            translationWidth: Double(value.translation.width),
            translationHeight: Double(value.translation.height),
            velocityY: velocityY)
        lastSampleTime = nil
        lastTranslationHeight = 0
        dragVelocityY = 0
        switch action {
        case .expand:
            dragOffset = 0
            onExpand()
        case .close:
            dragOffset = 0
            onClose()
        case .none:
            // Spring back below threshold — no state change. The spring is
            // suppressed (nil animation) under Reduce Motion.
            DesignTokens.Motion.perform(
                reduceMotion: reduceMotion,
                animation: DesignTokens.Motion.spring
            ) {
                dragOffset = 0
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
