#if os(iOS)
import SwiftUI
import WebKit
import SmartTubeIOSCore

// MARK: - TOSMiniPlayerView
//
// Compact playback bar shown at the bottom of MainTabView when the TOS player
// has been minimized (TOSPlayerStateStore.presentation == .miniPlayer).
//
// Layout: [ ▶/⏸ ] [ thumbnail + title ] [ ✕ ]
//
// Actions:
//   play/pause button → vm.play() / vm.pause()
//   tap bar (thumbnail / title) → tosState.expand() → re-presents TOSPlayerView
//   swipe up on bar → tosState.expand(); swipe down on bar → tosState.stop()
//   drag bar (W8) → floating pop-up, snaps to nearest corner on release
//   ✕ button → tosState.stop() → releases WKWebView, hides mini-player

struct TOSMiniPlayerView: View {
    @Environment(TOSPlayerStateStore.self) private var tosState

    /// DeArrow-aware title/thumbnail fall back to the raw Video metadata when
    /// the view model has no cached community override (or DeArrow is off).
    private var displayTitle: String {
        tosState.vm?.displayTitle ?? tosState.currentVideo?.title ?? ""
    }

    private var displayThumbnailURL: URL? {
        tosState.vm?.displayThumbnailURL ?? tosState.currentVideo?.thumbnailURL
    }

    var body: some View {
        // Read the PiP flag here in body so Observation tracks it and SwiftUI
        // re-invokes TOSMiniPlayerLayerView.updateUIView when PiP ends (the closure
        // parameter passed below is only evaluated later, during updateUIView, so it
        // would not register a dependency; without this the webView could stay
        // unattached after PiP restore).
        let _ = tosState.vm?.isPictureInPictureActive
        HStack(spacing: 0) {
            // Play / pause
            Button {
                if tosState.vm?.playerState == .playing || tosState.vm?.playerState == .buffering {
                    tosState.vm?.pause()
                } else {
                    tosState.vm?.play()
                }
            } label: {
                let isPlaying = tosState.vm?.playerState == .playing || tosState.vm?.playerState == .buffering
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(DesignTokens.Typography.title)
                    .foregroundStyle(.primary)
                    .frame(width: 52, height: 62)
            }
            .accessibilityLabel(
                tosState.vm?.playerState == .playing || tosState.vm?.playerState == .buffering
                    ? Text("Pause") : Text("Play")
            )
            .accessibilityValue(
                tosState.vm?.playerState == .playing || tosState.vm?.playerState == .buffering
                    ? Text("Playing") : Text("Paused")
            )
            .accessibilityIdentifier(AccessibilityID.TOSPlayer.miniPlayerPlayPauseButton)

            // Thumbnail + title → tap to expand
            Button {
                tosState.expand()
            } label: {
                HStack(spacing: 10) {
                    if let webView = tosState.vm?.webView {
                        // Live thumbnail — transplants the same WKWebView that was hosting
                        // the full-screen player, so the embedded YouTube <video> stays
                        // attached to the window (visibilityState remains 'visible') and
                        // playback continues. See TOSMiniPlayerLayerView below.
                        // The video artwork is drawn on top of the live web view: YouTube's
                        // own embedded play/pause controls would otherwise show through next
                        // to our native button (a double play/pause control).
                        ZStack {
                            TOSMiniPlayerLayerView(
                                webView: webView,
                                isPictureInPictureActive: { tosState.vm?.isPictureInPictureActive == true })
                            miniPlayerArtwork()
                        }
                        .frame(width: 88, height: 50)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(DesignTokens.Overlay.onMediaText(opacity: 0.14), lineWidth: 0.75)
                        )
                        .accessibilityHidden(true)
                    } else if let thumb = displayThumbnailURL {
                        AsyncImage(url: thumb) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().scaledToFill()
                            default:
                                Color.gray.opacity(0.3)
                            }
                        }
                        .frame(width: 88, height: 50)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.gray.opacity(0.3))
                            .frame(width: 88, height: 50)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(displayTitle)
                            .font(DesignTokens.Typography.subheadlineSemibold)
                            .lineLimit(1)
                            .foregroundStyle(.primary)
                        if let channel = tosState.currentVideo?.channelTitle, !channel.isEmpty {
                            Text(channel)
                                .font(DesignTokens.Typography.caption)
                                .lineLimit(1)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()
                }
            }
            .accessibilityLabel("Expand player")
            .accessibilityHint(
                Text(
                    [
                        displayTitle,
                        tosState.currentVideo?.channelTitle ?? "",
                    ]
                    .filter { !$0.isEmpty }
                    .joined(separator: ", "))
            )
            .accessibilityIdentifier(AccessibilityID.TOSPlayer.miniPlayerExpandButton)

            // Dismiss
            Button {
                tosState.stop()
            } label: {
                Image(systemName: "xmark")
                    .font(DesignTokens.Typography.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 52, height: 62)
            }
            .accessibilityLabel("Close")
            .accessibilityIdentifier(AccessibilityID.TOSPlayer.miniPlayerCloseButton)
        }
        .padding(.horizontal, 6)
        .frame(height: 64)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(DesignTokens.Surface.border(opacity: 0.18), lineWidth: 1)
        )
        .shadow(color: DesignTokens.Overlay.mediaScrim(opacity: 0.45), radius: 14, y: 6)
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        // W7 swipe (up expands, down stops — same paths as the expand
        // button / ✕ above) kept intact, plus W8 popup drag: other drags
        // move the bar as a floating pop-up and snap it to the nearest
        // corner on release. The gesture is attached to this bar container —
        // never to TOSMiniPlayerLayerView — and the modifier's offset/scale
        // are render transforms, so the live WKWebView stays attached to its
        // container and playback is never interrupted. `resetID` is the
        // current video's id, so a new video re-docks the pop-up (existing
        // view identity — no store changes).
        .modifier(
            MiniPlayerSwipeModifier(
                onExpand: { tosState.expand() },
                onClose: { tosState.stop() },
                resetID: tosState.currentVideo?.id
            )
        )
        // Without this, SwiftUI flattens this HStack's accessibility tree so each
        // child Button (play/pause, expand, close) inherits THIS container's
        // identifier ("tosPlayer.miniPlayerBar") instead of its own — e.g.
        // app.buttons["tosPlayer.miniPlayer.closeButton"] is never found by
        // XCUITest. .contain keeps each child individually discoverable. Same
        // fix as MiniPlayerView.bar — see its comment for details.
        .accessibilityElement(children: .contain)
        // VoiceOver custom actions mirror the swipe-up / swipe-down gestures.
        .accessibilityAction(named: Text("Expand player")) { tosState.expand() }
        .accessibilityAction(named: Text("Close")) { tosState.stop() }
        .accessibilityIdentifier(AccessibilityID.TOSPlayer.miniPlayerBar)
    }

    /// Static video artwork drawn over the live web view in the mini player.
    /// Keeps YouTube's embedded controls (and its play/pause button) hidden.
    @ViewBuilder
    private func miniPlayerArtwork() -> some View {
        if let thumb = displayThumbnailURL {
            AsyncImage(url: thumb) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    DesignTokens.Overlay.mediaScrim(opacity: 1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            DesignTokens.Overlay.mediaScrim(opacity: 1)
        }
    }
}

// MARK: - TOSMiniPlayerLayerView

/// UIViewRepresentable that hosts the TOS player's WKWebView as a live thumbnail.
/// UIView.addSubview transplants the webView from the full-screen
/// YouTubeWebPlayerView's container automatically — no explicit removeFromSuperview
/// needed. Keeping the webView attached to the window keeps the embedded YouTube
/// <video> element's document.visibilityState == 'visible', so playback continues
/// while minimized. Mirrors MiniPlayerLayerView's transplant pattern for AVPlayer.
private struct TOSMiniPlayerLayerView: UIViewRepresentable {
    let webView: WKWebView
    /// Returns true while AVKit Picture-in-Picture owns the web view; neither
    /// `makeUIView` nor `updateUIView` may transplant it back into this container
    /// and kill the PiP window. Closure (not a Bool snapshot) so it always reads
    /// the current state, mirroring the full-screen call site.
    let isPictureInPictureActive: () -> Bool

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        // UIKit video-surface backdrop (not a SwiftUI scrim) — stays true black.
        container.backgroundColor = .black
        container.clipsToBounds = true
        if !isPictureInPictureActive() {
            attach(to: container)
        }
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        // Detach a previous vm's WKWebView if the mini-player is reused for a
        // different video — otherwise the old embed stays in the hierarchy and
        // its audio keeps playing alongside the current one.
        for subview in uiView.subviews {
            guard let stale = subview as? WKWebView, stale !== webView else { continue }
            stale.stopLoading()
            stale.removeFromSuperview()
            Task { @MainActor in
                await stale.pauseAllMediaPlayback()
            }
        }
        if isPictureInPictureActive() { return }
        if webView.superview !== uiView {
            attach(to: uiView)
        }
    }

    private func attach(to container: UIView) {
        // Disable interaction so taps fall through to the SwiftUI buttons
        // (expand / play-pause / close) overlaying this view, rather than being
        // captured by YouTube's native player controls inside the WKWebView.
        webView.isUserInteractionEnabled = false
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
    }
}
#endif  // os(iOS)
