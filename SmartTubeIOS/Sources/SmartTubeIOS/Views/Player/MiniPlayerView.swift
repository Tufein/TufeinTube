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
        // Ensure child buttons remain individually discoverable by XCTest even though
        // the enclosing HStack carries its own onTapGesture (which can cause SwiftUI
        // to group all children into a single accessibility element).
        .accessibilityElement(children: .contain)
        // Tapping the bar expands the player; the hint makes that discoverable
        // to VoiceOver without changing the bar's element type for XCUITest.
        .accessibilityHint(Text("Expand player", bundle: .module))
        .accessibilityIdentifier(AccessibilityID.MiniPlayer.bar)
    }

    private var playPauseAccessibilityLabel: Text {
        playerState.vm.isPlaying
            ? Text("Pause", bundle: .module)
            : Text("Play", bundle: .module)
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
