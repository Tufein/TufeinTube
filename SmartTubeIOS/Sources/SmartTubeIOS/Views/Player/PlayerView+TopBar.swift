import AVFoundation
import AVKit
import SmartTubeIOSCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

// MARK: - Top-bar controls (PlayerControlsOverlay)
//
// Extracted mechanically from PlayerView+ControlElements.swift: back button,
// title/channel, PiP, AirPlay and the more ("...") button cluster that forms
// the top row of PlayerControlsOverlay.body. No behaviour, layout or
// accessibility identifier changed; `body` in PlayerView+ControlElements.swift
// now references `topBar` where this row was inlined.

// MARK: - AVPlayer PiP pop-up decision (W8)
//
// Pure availability decision for swipe-down's primary outcome (W8 §1):
// start the system PiP pop-up when AVKit can, otherwise fall back to the
// in-app mini-player. Mirrors the preconditions the PiP button and its
// controller-creation path already use (the `isPlaying` observer in
// `PlayerView+Lifecycle.swift`, and the button in `topBar` below): PiP
// enabled in settings, supported on this device, a player attached to the
// layer, and not already active/starting.
enum AVPlayerPiPPopupDecision: Equatable, Sendable {
    case startPiP
    case fallBackToMini

    static func decide(
        pipEnabled: Bool,
        isSupported: Bool,
        hasPlayer: Bool,
        isActive: Bool,
        isControllerActive: Bool
    ) -> AVPlayerPiPPopupDecision {
        guard pipEnabled, isSupported, hasPlayer, !isActive, !isControllerActive else {
            return .fallBackToMini
        }
        return .startPiP
    }
}

extension PlayerControlsOverlay {

    var topBar: some View {
        // Top bar: back + title
        HStack {
            #if os(tvOS)
            tvOverlayControl(
                highlighted: highlightedControl == .back,
                scale: 1.5,
                shadowRadius: 12,
                identifier: AccessibilityID.Player.backButton,
                width: 64,
                height: 64
            ) {
                Image(systemName: AppSymbol.chevronLeft)
                    .font(.title2)
                    .foregroundStyle(DesignTokens.Overlay.onMediaText)
            }
            .accessibilityLabel("Back")
            #else
            Button {
                #if os(iOS)
                if store.settings.miniPlayerEnabled { playerState.minimize() } else { playerState.stop() }
                #else
                vm.stop()
                withAnimation(.none) { dismiss() }
                #endif
            } label: {
                Image(systemName: AppSymbol.chevronLeft)
                    .font(.title2)
                    .foregroundStyle(DesignTokens.Overlay.onMediaText)
                    .padding(12)
                    .background(DesignTokens.Overlay.mediaScrim(opacity: 0.4))
                    .clipShape(Circle())
                    .frame(
                        minWidth: DesignTokens.Layout.minTapTarget,
                        minHeight: DesignTokens.Layout.minTapTarget
                    )
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Back")
            .accessibilityIdentifier(AccessibilityID.Player.backButton)
            #endif
            VStack(alignment: .leading, spacing: 2) {
                Text(vm.playerInfo?.video.title ?? video.title)
                    .font(DesignTokens.Typography.headline)
                    .foregroundStyle(DesignTokens.Overlay.onMediaText)
                    .lineLimit(1)
                    .accessibilityIdentifier(AccessibilityID.Player.titleLabel)
                let channelId = vm.playerInfo?.video.channelId ?? video.channelId
                let channelTitle = vm.playerInfo?.video.channelTitle ?? video.channelTitle
                #if os(tvOS)
                tvOverlayControl(
                    highlighted: highlightedControl == .channel,
                    scale: 1.5,
                    shadowRadius: 12,
                    identifier: AccessibilityID.Player.channelName,
                    enabled: channelId?.isEmpty == false
                ) {
                    Text(channelTitle)
                        .font(DesignTokens.Typography.subheadline)
                        .foregroundStyle(DesignTokens.Overlay.onMediaText(opacity: 0.8))
                        .lineLimit(1)
                }
                .accessibilityLabel(channelTitle)
                #else
                Button {
                    guard let cid = channelId, !cid.isEmpty else { return }
                    #if os(iOS)
                    // PlayerView is presented via fullScreenCover — there is no
                    // NavigationStack, so setting channelDestination is a no-op.
                    // Post the shared notification instead (same path as VideoCardView),
                    // then dismiss the player so the parent can push ChannelView.
                    NotificationCenter.default.post(
                        name: .openChannel,
                        object: nil,
                        userInfo: ["channelId": cid]
                    )
                    dismiss()
                    #else
                    channelDestination = ChannelDestination(channelId: cid)
                    #endif
                } label: {
                    Text(channelTitle)
                        .font(DesignTokens.Typography.subheadline)
                        .foregroundStyle(DesignTokens.Overlay.onMediaText(opacity: 0.8))
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(channelTitle)
                .accessibilityHint("Open channel")
                .accessibilityIdentifier(AccessibilityID.Player.channelName)
                .disabled(channelId == nil || channelId?.isEmpty == true)
                #endif
            }
            Spacer()
            #if os(iOS)
            // Picture-in-Picture button — shown when PiP is enabled in settings and supported on this device
            if store.settings.pipEnabled, let pip = pipController {
                Button {
                    if isPiPActive {
                        pip.stopPictureInPicture()
                    } else {
                        pip.startPictureInPicture()
                    }
                } label: {
                    Image(systemName: isPiPActive ? "pip.exit" : "pip.enter")
                        .font(.system(size: barIconGlyphSize * controlScale))
                        .foregroundStyle(DesignTokens.Overlay.onMediaText)
                        .padding(8)
                        .background(DesignTokens.Overlay.mediaScrim(opacity: 0.4))
                        .clipShape(Circle())
                        .frame(
                            minWidth: DesignTokens.Layout.minTapTarget,
                            minHeight: DesignTokens.Layout.minTapTarget
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    isPiPActive
                        ? Text("Exit Picture in Picture") : Text("Enter Picture in Picture")
                )
                .accessibilityValue(isPiPActive ? Text("Active") : Text("Inactive"))
                .accessibilityIdentifier(AccessibilityID.Player.pipButton)
            }
            // AirPlay route picker — 44 pt hit target so it is reliable on Lock Screen
            // return / one-handed use and stays visible alongside PiP/more controls.
            AirPlayRoutePickerView()
                .frame(
                    width: DesignTokens.Layout.minTapTarget,
                    height: DesignTokens.Layout.minTapTarget
                )
                .accessibilityIdentifier(AccessibilityID.Player.airPlayButton)
                .accessibilityLabel("AirPlay")
            #endif
            // Share / Download menu
            #if os(tvOS)
            tvOverlayControl(
                highlighted: highlightedControl == .more,
                scale: 1.5,
                shadowRadius: 12,
                identifier: AccessibilityID.Player.moreButton,
                width: 64,
                height: 64
            ) {
                Image(systemName: "ellipsis")
                    .font(.system(size: barIconGlyphSize * controlScale))
                    .foregroundStyle(DesignTokens.Overlay.onMediaText)
            }
            .accessibilityLabel("More")
            #else
            Button {
                controlsLog.notice(
                    "[menu] ... button tapped — controlsVisible=\(vm.controlsVisible) showMoreMenu=\(showMoreMenu)")
                showMoreMenu = true
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: barIconGlyphSize * controlScale))
                    .foregroundStyle(DesignTokens.Overlay.onMediaText)
                    .padding(8)
                    .background(DesignTokens.Overlay.mediaScrim(opacity: 0.4))
                    .clipShape(Circle())
                    .frame(
                        minWidth: DesignTokens.Layout.minTapTarget,
                        minHeight: DesignTokens.Layout.minTapTarget
                    )
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("More")
            .accessibilityIdentifier(AccessibilityID.Player.moreButton)
            .buttonStyle(.plain)
            #endif
        }
        .padding(.horizontal, 20)
        #if os(tvOS)
        .padding(.top, 0)
        #else
        .padding(.top, max(safeAreaInsets.top, 20))
        #endif
    }
}

#if os(iOS)
extension PlayerView {

    /// W8: tries to open the PiP pop-up as swipe-down's primary outcome.
    ///
    /// Ensures the AVKit controller exists — creating it exactly like the
    /// `isPlaying` observer in `PlayerView+Lifecycle.swift` does (same
    /// `canStartPictureInPictureAutomaticallyFromInline` arming and the same
    /// `PiPDelegate` wiring) when the swipe lands before that observer
    /// fired — then starts it exactly once, like the PiP button above.
    /// Returns true when the start was issued; false means PiP cannot start
    /// here and the caller falls back to the mini-player.
    /// `startPictureInPicture()` is fire-and-forget in AVKit, so true means
    /// "attempt issued under valid preconditions", matching the PiP button.
    /// Nothing is stored when creation fails, so a failed attempt leaves no
    /// controller behind; a created controller is torn down by the existing
    /// rules (`isPiPActive` onChange / `onDisappear` in the Lifecycle file).
    func startPiPPopupIfPossible() -> Bool {
        let decision = AVPlayerPiPPopupDecision.decide(
            pipEnabled: store.settings.pipEnabled,
            isSupported: AVPictureInPictureController.isPictureInPictureSupported(),
            hasPlayer: playerLayer.player != nil,
            isActive: isPiPActive,
            isControllerActive: pipController?.isPictureInPictureActive ?? false
        )
        guard decision == .startPiP else { return false }
        let pip: AVPictureInPictureController
        if let existing = pipController {
            pip = existing
        } else {
            guard let created = AVPictureInPictureController(playerLayer: playerLayer) else { return false }
            created.canStartPictureInPictureAutomaticallyFromInline = true
            let delegate = PiPDelegate(
                onActiveChange: { active in isPiPActive = active },
                onDidStart: { vm.updateNowPlayingInfo() }
            )
            created.delegate = delegate
            pipDelegate = delegate
            pipController = created
            pip = created
        }
        pip.startPictureInPicture()
        return true
    }
}
#endif
