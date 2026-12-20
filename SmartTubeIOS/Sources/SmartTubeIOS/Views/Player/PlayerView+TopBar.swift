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
//
// W12: on iOS/macOS the trailing cluster (PiP / AirPlay / More) renders the
// user-customized `PlayerButtonLayout` — visible subsequence in configured
// order, hidden buttons skipped. Back and title/channel stay anchored and
// always visible. tvOS keeps its existing controls untouched.

// MARK: - AVPlayer PiP pop-up decision (W8)
//
// Pure availability decision for swipe-down's primary outcome (W8 §1):
// start the system PiP pop-up when AVKit can, otherwise fall back to the
// in-app mini-player. Mirrors the preconditions the PiP button and its
// controller-creation path already use (the `isPlaying` observer in
// `PlayerView+Lifecycle.swift`, and the button in `topBar` below): PiP
// enabled in settings, supported on this device, a player attached to the
// layer, and not already active/starting.
/// Why a swipe-down PiP pop-up attempt cannot start (W9 §1 fallback log).
/// Raw values are the stable log tokens named in the fallback log line.
enum AVPlayerPiPPopupUnavailableReason: String, Equatable, Sendable {
    case pipDisabled = "pip-disabled"
    case unsupported = "unsupported"
    case noPlayer = "no-player"
    case alreadyActive = "already-active"
    case controllerCreationFailed = "controller-creation-failed"
}

enum AVPlayerPiPPopupDecision: Equatable, Sendable {
    case startPiP
    case fallBackToMini

    /// First failing precondition, in the same order `decide` has always
    /// checked them; nil when a PiP start may be attempted.
    static func unavailableReason(
        pipEnabled: Bool,
        isSupported: Bool,
        hasPlayer: Bool,
        isActive: Bool,
        isControllerActive: Bool
    ) -> AVPlayerPiPPopupUnavailableReason? {
        if !pipEnabled { return .pipDisabled }
        if !isSupported { return .unsupported }
        if !hasPlayer { return .noPlayer }
        if isActive || isControllerActive { return .alreadyActive }
        return nil
    }

    static func decide(
        pipEnabled: Bool,
        isSupported: Bool,
        hasPlayer: Bool,
        isActive: Bool,
        isControllerActive: Bool
    ) -> AVPlayerPiPPopupDecision {
        unavailableReason(
            pipEnabled: pipEnabled,
            isSupported: isSupported,
            hasPlayer: hasPlayer,
            isActive: isActive,
            isControllerActive: isControllerActive
        ) == nil ? .startPiP : .fallBackToMini
    }
}

/// Outcome of one `startPiPPopup...` attempt (W9): started, or why not.
enum AVPlayerPiPPopupStartOutcome: Equatable, Sendable {
    case started
    case unavailable(AVPlayerPiPPopupUnavailableReason)
}

/// One follow-up step after a successful swipe-down release (W9 §1).
enum AVPlayerSwipeDownHomeAction: Equatable, Sendable {
    case minimize
    case goHome
}

/// W9 §1 pure order/decision for AVPlayer swipe-down.
///
/// A release past threshold (`eligibleRelease`) always ends in exactly one
/// `minimize` followed by exactly one `goHome` — whether the PiP pop-up
/// started or the mini-player is the fallback. A non-eligible release
/// (spring-back / no vertical intent / release-time guard failure) is a
/// `noAction`: no minimize, no navigation, no log. The PiP attempt itself
/// happens before this decision is formed (see
/// `startPiPPopupOrReportUnavailable()`), while the fullscreen hierarchy
/// the player layer is attached to is still intact.
enum AVPlayerSwipeDownHomeDecision: Equatable, Sendable {
    case openPopupMinimizeAndGoHome
    case fallBackToMiniAndGoHome(reason: AVPlayerPiPPopupUnavailableReason)
    case noAction

    /// Ordered follow-ups: minimize first (dismisses the fullscreen cover,
    /// reveals the tab bar / mini-player underneath), then go Home
    /// (`.smartTubeOpenSection` receiver selects the Home tab). Empty for
    /// `noAction`.
    var orderedActions: [AVPlayerSwipeDownHomeAction] {
        switch self {
        case .openPopupMinimizeAndGoHome, .fallBackToMiniAndGoHome:
            return [.minimize, .goHome]
        case .noAction:
            return []
        }
    }

    static func decide(
        eligibleRelease: Bool,
        popup: AVPlayerPiPPopupStartOutcome
    ) -> AVPlayerSwipeDownHomeDecision {
        guard eligibleRelease else { return .noAction }
        switch popup {
        case .started:
            return .openPopupMinimizeAndGoHome
        case .unavailable(let reason):
            return .fallBackToMiniAndGoHome(reason: reason)
        }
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
            #if os(tvOS)
            // tvOS overlay controls are untouched by the W12 layout: the
            // Siri Remote focus navigator routes by fixed rows/columns, so
            // the layout applies to the iOS/macOS AVPlayer views only.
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
            // W12: the iOS/macOS top-bar cluster renders the configured
            // layout — the top area's visible subsequence, hidden buttons
            // skipped — in order. The default layout is exactly today's
            // PiP / AirPlay / More order with every button visible.
            ForEach(playerButtonLayout.visibleButtons(in: .topBar), id: \.self) { button in
                topBarButton(button)
            }
            #if os(iOS)
            // V3 cast-send: Chromecast button next to the PiP / AirPlay /
            // More cluster. iOS-only (the Cast SDK ships no macOS/tvOS
            // slices); it also hides itself whenever CastController
            // reports unavailable, so it can never render as a dead
            // action. AirPlay above is untouched and independent.
            CastButtonView(iconSize: barIconGlyphSize * controlScale) {
                castPendingMedia
            }
            #endif
            #endif
        }
        .padding(.horizontal, 20)
        #if os(tvOS)
        .padding(.top, 0)
        #else
        .padding(.top, max(safeAreaInsets.top, 20))
        #endif
    }

    /// W12 customizable-button layout, read from the shared store. Reading
    /// the `@Observable` store's `layout` during the view update tracks it,
    /// so changes made in Settings re-render the player controls.
    var playerButtonLayout: PlayerButtonLayout {
        PlayerButtonLayoutStore.shared.layout
    }

    /// V3 cast-send: the media handed to a Cast receiver from the
    /// AVPlayer path, resolved at picker-selection time (not when
    /// the controls render, so the playhead position is current).
    /// Prefers the current item's asset URL — converted from the
    /// phone-only `ytwebhls://` proxy scheme back to https by
    /// `CastMediaURLPolicy` — and falls back to the WKWebView-HLS
    /// master URL / InnerTube HLS URL when the asset URL is not
    /// receiver-fetchable. Nil while nothing castable is loaded.
    var castPendingMedia: CastPendingMedia? {
        // `wkHLSMasterURL` only exists where WebKit does (not tvOS);
        // the cast button itself is iOS-only, this just keeps tvOS
        // compiling.
        #if canImport(WebKit)
        let webHLSURL = vm.wkHLSMasterURL
        #else
        let webHLSURL: URL? = nil
        #endif
        guard
            let url = CastMediaURLPolicy.castableURL(
                assetURL: (vm.player.currentItem?.asset as? AVURLAsset)?.url,
                webHLSURL: webHLSURL,
                hlsURL: vm.playerInfo?.hlsURL)
        else { return nil }
        return CastPendingMedia(
            url: url,
            title: vm.playerInfo?.video.title ?? video.title,
            subtitle: vm.playerInfo?.video.channelTitle ?? video.channelTitle,
            thumbnailURL: video.thumbnailURL,
            startPosition: vm.currentTime)
    }

    /// One iOS/macOS top-bar cluster button (W12). Each case is today's
    /// button verbatim — same glyph, modifiers, accessibility label/value
    /// and identifier — so the default layout renders exactly as before.
    /// Only ever called from the non-tvOS branch above.
    @ViewBuilder
    func topBarButton(_ button: PlayerControlButton) -> some View {
        switch button {
        case .pictureInPicture:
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
            #else
            EmptyView()
            #endif
        case .airPlay:
            #if os(iOS)
            // AirPlay route picker — 44 pt hit target so it is reliable on Lock Screen
            // return / one-handed use and stays visible alongside PiP/more controls.
            AirPlayRoutePickerView()
                .frame(
                    width: DesignTokens.Layout.minTapTarget,
                    height: DesignTokens.Layout.minTapTarget
                )
                .accessibilityIdentifier(AccessibilityID.Player.airPlayButton)
                .accessibilityLabel("AirPlay")
            #else
            EmptyView()
            #endif
        case .more:
            // Share / Download menu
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
        default:
            // Bottom-row buttons never render in the top bar.
            EmptyView()
        }
    }
}

// MARK: - Chromecast button + device picker (V3 cast-send)
//
// SF Symbol note: `AppSymbol` has no cast/airplay entry and that
// file is out of this task's scope, so the symbol names below are
// literals flagged for central registration: "airplayvideo"
// (idle) / "airplayvideo.circle.fill" (casting). Same for the
// accessibility identifiers ("player.castButton", "cast.device.…",
// …) — literals pending `AccessibilityID` registration by the
// integrator, never invented IDs in the catalog.
#if os(iOS)
private struct CastButtonView: View {
    let iconSize: CGFloat
    let mediaProvider: @MainActor () -> CastPendingMedia?

    @State private var castController = CastController.shared
    @State private var showDevicePicker = false

    var body: some View {
        if castController.isAvailable {
            Button {
                showDevicePicker = true
            } label: {
                Image(
                    systemName: castController.state.isActiveSession
                        ? "airplayvideo.circle.fill" : "airplayvideo"
                )
                .font(.system(size: iconSize))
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
            .accessibilityLabel("Cast")
            .accessibilityValue(
                castController.state.isActiveSession ? Text("Casting") : Text("Not casting")
            )
            // swiftlint:disable:next raw_accessibility_identifier
            .accessibilityIdentifier("player.castButton")
            .sheet(isPresented: $showDevicePicker) {
                CastDevicePickerView(controller: castController, mediaProvider: mediaProvider)
            }
        } else {
            EmptyView()
        }
    }
}

/// Device picker + remote session controls, presented as a sheet
/// from the cast button. Discovery starts when the sheet appears
/// (not at app launch) and the session controls appear as soon as
/// a session is connecting/connected.
private struct CastDevicePickerView: View {
    let controller: CastController
    let mediaProvider: @MainActor () -> CastPendingMedia?

    @Environment(\.dismiss) private var dismiss
    @State private var seekPosition: Double = 0
    @State private var isSeeking = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Chromecast")
                    .font(DesignTokens.Typography.headline)
                Spacer()
                Button("Done") { dismiss() }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            Divider()
            List {
                if controller.state.isActiveSession {
                    sessionSection
                } else {
                    if case .failed(let message) = controller.state {
                        Section {
                            Label(message, systemImage: AppSymbol.warning)
                                // swiftlint:disable:next raw_accessibility_identifier
                                .accessibilityIdentifier("cast.errorLabel")
                        }
                    }
                    devicesSection
                }
            }
            .listStyle(.insetGrouped)
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            controller.startDiscovery()
            seekPosition = controller.remotePosition
        }
        .onChange(of: controller.remotePosition) { _, newPosition in
            if !isSeeking { seekPosition = newPosition }
        }
    }

    @ViewBuilder
    private var devicesSection: some View {
        Section {
            if controller.devices.isEmpty {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Looking for devices…")
                }
                // swiftlint:disable:next raw_accessibility_identifier
                .accessibilityIdentifier("cast.searchingRow")
                Text("Make sure your Chromecast is on the same Wi-Fi network as this device.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(controller.devices) { device in
                    Button {
                        cast(to: device)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: AppSymbol.tvPlay)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(device.displayName)
                                if let modelName = device.modelName, !modelName.isEmpty {
                                    Text(modelName)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                        }
                    }
                    // swiftlint:disable:next raw_accessibility_identifier
                    .accessibilityIdentifier("cast.device.\(device.id)")
                }
            }
            if mediaProvider() == nil {
                Text("This video has no castable stream yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    // swiftlint:disable:next raw_accessibility_identifier
                    .accessibilityIdentifier("cast.noMediaLabel")
            }
        } header: {
            Text("Devices")
        }
        .disabled(mediaProvider() == nil)
    }

    @ViewBuilder
    private var sessionSection: some View {
        Section {
            if let device = controller.activeDevice {
                Label(device.displayName, systemImage: "airplayvideo")
                    // swiftlint:disable:next raw_accessibility_identifier
                    .accessibilityIdentifier("cast.sessionDeviceLabel")
            }
            if case .connecting = controller.state {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Connecting…")
                }
            } else {
                Button {
                    if controller.isRemotePlaying {
                        controller.pause()
                    } else {
                        controller.play()
                    }
                } label: {
                    Label(
                        controller.isRemotePlaying ? "Pause" : "Play",
                        systemImage: controller.isRemotePlaying ? "pause.fill" : "play.fill")
                }
                // swiftlint:disable:next raw_accessibility_identifier
                .accessibilityIdentifier("cast.playPauseButton")
                if controller.remoteDuration > 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        Slider(
                            value: $seekPosition,
                            in: 0...controller.remoteDuration,
                            onEditingChanged: { editing in
                                isSeeking = editing
                                if !editing {
                                    controller.seek(to: seekPosition)
                                }
                            }
                        )
                        // swiftlint:disable:next raw_accessibility_identifier
                        .accessibilityIdentifier("cast.seekSlider")
                        Text(seekTimeLabel(seekPosition))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Button(role: .destructive) {
                    controller.stopPlayback()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
                // swiftlint:disable:next raw_accessibility_identifier
                .accessibilityIdentifier("cast.stopButton")
            }
            Button(role: .destructive) {
                controller.disconnect()
                dismiss()
            } label: {
                Label("Stop Casting", systemImage: "airplayvideo")
            }
            // swiftlint:disable:next raw_accessibility_identifier
            .accessibilityIdentifier("cast.disconnectButton")
        } header: {
            Text("Now casting")
        }
    }

    private func cast(to device: CastDeviceInfo) {
        if let media = mediaProvider() {
            controller.castCurrent(media)
        }
        controller.connect(to: device)
        dismiss()
    }

    private func seekTimeLabel(_ position: Double) -> String {
        let total = Int(position.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }
}
#endif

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
        startPiPPopupOrReportUnavailable() == .started
    }

    /// W9: the same single start attempt as `startPiPPopupIfPossible()`,
    /// but reporting why PiP is unavailable when it cannot start, so the
    /// swipe-down caller can log the reason once and still minimize +
    /// navigate Home exactly once. The PiP button and auto-PiP paths are
    /// untouched — this only changes what the attempt returns.
    func startPiPPopupOrReportUnavailable() -> AVPlayerPiPPopupStartOutcome {
        if let reason = AVPlayerPiPPopupDecision.unavailableReason(
            pipEnabled: store.settings.pipEnabled,
            isSupported: AVPictureInPictureController.isPictureInPictureSupported(),
            hasPlayer: playerLayer.player != nil,
            isActive: isPiPActive,
            isControllerActive: pipController?.isPictureInPictureActive ?? false
        ) {
            return .unavailable(reason)
        }
        let pip: AVPictureInPictureController
        if let existing = pipController {
            pip = existing
        } else {
            guard let created = AVPictureInPictureController(playerLayer: playerLayer) else {
                return .unavailable(.controllerCreationFailed)
            }
            created.canStartPictureInPictureAutomaticallyFromInline = true
            let delegate = PiPDelegate(
                onActiveChange: { active in isPiPActive = active },
                onDidStart: { vm.updateNowPlayingInfo() },
                onRestore: { playerState.expand() }
            )
            created.delegate = delegate
            pipDelegate = delegate
            pipController = created
            pip = created
        }
        // W10 failback arming (swipe starts only — this helper is the only
        // swipe-start site): arm the delegate's failure handler and origin
        // flag immediately before issuing the start, on whichever delegate
        // the controller already has (the Lifecycle `isPlaying` observer
        // usually created it). The handler consults the shared pure
        // `PiPStartFailurePolicy`: normally the W9 caller in
        // `PlayerView+Lifecycle.swift` has already minimized + gone Home
        // synchronously by the time this async failure arrives
        // (`.alreadyLanded`, nothing extra — in particular no second
        // navigation and no yanking a re-expanded player back down); only
        // a failure that finds the store still `.fullScreen` lands here
        // with `minimize()` + go Home. Manual-button and background
        // auto-start failures never set the flag, so `PiPDelegate` drops
        // them silently, preserving their existing behavior. One log line
        // per swipe-origin failure.
        if let delegate = pipDelegate {
            delegate.onFailedToStart = { error in
                let phase: PopupRestorePhase =
                    switch playerState.presentation {
                    case .fullScreen: .fullScreen
                    case .miniPlayer: .miniPlayer
                    case .hidden: .hidden
                    }
                let landing = PiPStartFailurePolicy.landing(
                    origin: .swipeDownPopUp, phase: phase)
                controlsLog.notice(
                    "[pip] avplayer failedToStart origin=swipe-down landing=\(landing.logLabel) error=\(error.localizedDescription)"
                )
                if landing == .landOnMiniPlayerAndHome {
                    playerState.minimize()
                    PopupHomeNavigator.shared.goHome(source: .avPlayer)
                }
            }
            delegate.isSwipeDownStartInFlight = true
        }
        pip.startPictureInPicture()
        return .started
    }
}
#endif
