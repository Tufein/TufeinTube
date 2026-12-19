import AVFoundation
import AVKit
import SmartTubeIOSCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

let controlsLog = CrashlyticsLogger(category: "Player")

// MARK: - PlayerControlsOverlay
//
// Dedicated view for the interactive transport controls overlaid on the player.
// Extracted from PlayerView.body to reduce the compiled function size and
// the Swift generic type tree depth in __swift5_typeref.

struct PlayerControlsOverlay: View {
    let size: CGSize
    let safeAreaInsets: EdgeInsets
    let video: Video
    let controlScale: CGFloat
    @Binding var showMoreMenu: Bool
    @Binding var channelDestination: ChannelDestination?

    #if os(iOS)
    @Binding var pipController: AVPictureInPictureController?
    @Binding var isPiPActive: Bool
    @Binding var isLandscapeLocked: Bool
    @Environment(PlayerStateStore.self) var playerState
    var vm: PlaybackViewModel { playerState.vm }
    #else
    let vm: PlaybackViewModel
    #endif
    #if !os(tvOS)
    @Binding var showQualityPicker: Bool
    @Binding var showSpeedPicker: Bool
    @Binding var showAudioTrackPicker: Bool
    @Binding var showSleepTimerPicker: Bool
    #endif
    #if os(tvOS)
    @Binding var highlightedControl: PlayerView.TVPlayerControl?
    #endif
    @Environment(SettingsStore.self) var store
    @Environment(\.dismiss) var dismiss
    /// Dynamic Type-adaptive glyph size for the small top/bottom bar icons.
    /// Equals 18pt at the default (Large) content size, so the default layout
    /// is unchanged; the centre play/seek glyphs keep fixed sizes because
    /// scaling them could overflow the immersive overlay at AX sizes.
    @ScaledMetric(relativeTo: .body) var barIconGlyphSize: CGFloat = 18
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    var body: some View {
        VStack {
            topBar

            Spacer()

            centreTransportControls

            Spacer()

            bottomTransportControls
        }
        .background(
            LinearGradient(
                colors: [
                    DesignTokens.Overlay.mediaScrim(opacity: 0.6), .clear, .clear,
                    DesignTokens.Overlay.mediaScrim(opacity: 0.6),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .contentShape(Rectangle())
            .onTapGesture {
                controlsLog.notice("[menu] gradient background tap — controlsVisible=\(vm.controlsVisible)")
                vm.toggleControls()
            }
        )
        #if os(tvOS)
        // Controls overlay is not a focus section — the outer view handles all input.
        .onTapGesture { vm.toggleControls() }
        #endif
    }
}

// MARK: - Control element views

extension PlayerControlsOverlay {

    #if os(tvOS)
    /// The outer player routes remote input; labels avoid tvOS 26's forced Liquid Glass button chrome.
    func tvOverlayControl<Content: View>(
        highlighted: Bool,
        scale: CGFloat,
        shadowOpacity: Double = 0.85,
        shadowRadius: CGFloat,
        identifier: String,
        enabled: Bool = true,
        width: CGFloat? = nil,
        height: CGFloat? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .frame(width: width, height: height)
            .scaleEffect(highlighted ? scale : 1)
            .shadow(
                color: highlighted ? DesignTokens.Overlay.onMediaText(opacity: shadowOpacity) : .clear,
                radius: shadowRadius
            )
            .animation(
                DesignTokens.Motion.animation(reduceMotion: reduceMotion, DesignTokens.Motion.focus), value: highlighted
            )
            .disabled(!enabled)
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(identifier)
    }
    #endif

}

// MARK: - Slide transition + toast/error (PlayerView extension)

extension PlayerView {

    // MARK: - Slide transition

    /// Animates the current content off-screen in `direction` (-1 = left, +1 = right),
    /// runs `action` to load the next/previous video, then slides the new content in
    /// from the opposite side.
    func performHorizontalTransition(direction: CGFloat, screenWidth: CGFloat, action: @escaping () -> Void) {
        // Set the re-entry guard synchronously so any concurrent gesture event
        // arriving before the Task runs still sees isTransitioning == true.
        isTransitioning = true
        // Defer ALL SwiftUI state mutations (incl. the initial slide-out animation)
        // into the async Task so none of them execute synchronously inside UIKit's
        // touch-event delivery pass. On iOS 26 the UpdateCycle framework throws when
        // @Observable/@State mutations happen synchronously during event dispatch.
        Task { @MainActor in
            withAnimation(.easeIn(duration: 0.2)) {
                slideOffset = direction * screenWidth
            }
            try? await Task.sleep(for: .milliseconds(220))
            action()  // load new video, clears AVPlayer
            slideOffset = -direction * screenWidth  // snap to opposite side (off-screen)
            withAnimation(.easeOut(duration: 0.25)) {
                slideOffset = 0  // slide new content in
            }
            try? await Task.sleep(for: .milliseconds(270))
            isTransitioning = false
        }
    }

    // MARK: - Toast / error

    var sponsorSkipToast: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                if InterfaceClutterPolicy.showsSponsorToasts(settings: store.settings) {
                    VStack(alignment: .trailing, spacing: 8) {
                        if let seg = vm.recentAutoSkip {
                            undoAutoSkipToast(seg)
                        }
                        if let seg = vm.currentToastSegment {
                            skipToast(seg)
                        }
                    }
                    .padding()
                    .transition(.move(edge: .trailing))
                }
            }
        }
        .animation(.easeInOut, value: vm.currentToastSegment?.id)
        .animation(.easeInOut, value: vm.recentAutoSkip?.id)
    }

    private func skipToast(_ seg: SponsorSegment) -> some View {
        HStack(spacing: 8) {
            reportSegmentButton(seg)
            Button("Skip \(seg.category.displayName)") {
                vm.skipToastSegment()
            }
            .buttonStyle(.borderedProminent)
            .tint(seg.category.color)
            .frame(minHeight: DesignTokens.Layout.minTapTarget)
            .accessibilityLabel("Skip \(seg.category.displayName)")
            #if os(tvOS)
            // When the skip-toast button is focused, D-pad left/right must still
            // seek. Without this modifier the move event is consumed by the button
            // and the ConditionalMoveCommand on the player body never fires
            // (it is intentionally disabled while the toast is active so that the
            // focus engine can see the button). Adding onMoveCommand here gives
            // the button a way to pass the direction through to seeking.
            .onMoveCommand { direction in
                switch direction {
                case .left:
                    vm.seekRelative(seconds: -Double(store.settings.seekBackSeconds))
                case .right:
                    vm.seekRelative(seconds: Double(store.settings.seekForwardSeconds))
                default:
                    break
                }
            }
            .focused($skipToastButtonFocused)
            #endif
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.Player.skipToast)
    }

    private func undoAutoSkipToast(_ seg: SponsorSegment) -> some View {
        HStack(spacing: 8) {
            reportSegmentButton(seg)
            Button("Skipped \(seg.category.displayName) — Undo") {
                vm.undoAutoSkip()
            }
            .buttonStyle(.borderedProminent)
            .tint(seg.category.color)
            .frame(minHeight: DesignTokens.Layout.minTapTarget)
            .accessibilityLabel("Skipped \(seg.category.displayName) — Undo")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.Player.undoAutoSkipToast)
    }

    private func reportSegmentButton(_ seg: SponsorSegment) -> some View {
        Button {
            reportSegment(seg)
        } label: {
            Image(systemName: AppSymbol.flag)
        }
        .buttonStyle(.bordered)
        .frame(
            minWidth: DesignTokens.Layout.minTapTarget,
            minHeight: DesignTokens.Layout.minTapTarget
        )
        .accessibilityLabel("Report Incorrect Segment")
        .accessibilityIdentifier(AccessibilityID.Player.reportSegmentButton)
    }

    private func reportSegment(_ seg: SponsorSegment) {
        Task { @MainActor in
            let ok = await vm.reportIncorrectSegment(seg)
            sponsorReportAlertItem = DownloadAlertItem(
                title: ok ? "Reported" : "Could Not Report",
                message: ok
                    ? "Thanks for the feedback — this segment has been reported to SponsorBlock."
                    : "The report couldn't be sent. Please try again later."
            )
        }
    }

    // Returns true when the error is an IP/VPN block (APIError.ipBlocked).
    // Extracted to a separate function so the Swift type-checker does not have to
    // resolve a closure-in-body pattern while simultaneously inferring `some View`.
    private func isIPBlockError(_ err: Error) -> Bool {
        if let apiError = err as? APIError, case .ipBlocked = apiError { return true }
        return false
    }

    // Returns true when the error requires the user to sign in (APIError.signInRequired).
    // Retrying is futile — show a "Sign In" button instead of "Try Again".
    private func isSignInRequiredError(_ err: Error) -> Bool {
        if let apiError = err as? APIError, case .signInRequired = apiError { return true }
        return false
    }

    @ViewBuilder
    func errorBanner(_ err: Error) -> some View {
        // IP-block errors show a specific message and no retry button — retrying
        // with the same IP will also fail and may extend the YouTube block duration.
        let isIPBlock = isIPBlockError(err)
        let isSignInRequired = isSignInRequiredError(err)
        VStack(spacing: 12) {
            HStack {
                Image(systemName: AppSymbol.warning)
                    .foregroundStyle(.yellow)
                Text(err.localizedDescription)
                    .font(DesignTokens.Typography.callout)
                    .foregroundStyle(DesignTokens.Overlay.onMediaText)
            }
            if !isIPBlock && !isSignInRequired {
                Button {
                    vm.retryLoad()
                } label: {
                    Text("Try Again")
                        .font(DesignTokens.Typography.callout.weight(.semibold))
                        .foregroundStyle(DesignTokens.Overlay.mediaScrim(opacity: 1))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        .background(DesignTokens.Overlay.onMediaText)
                        .clipShape(Capsule())
                }
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .accessibilityLabel("Try Again")
                .accessibilityIdentifier(AccessibilityID.Player.retryButton)
            }
            if isSignInRequired {
                SignInButtonView()
            }
        }
        .padding()
        .background(DesignTokens.Overlay.mediaScrim(opacity: 0.75))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding()
        .accessibilityIdentifier(
            isIPBlock ? AccessibilityID.Player.ipBlockBanner : AccessibilityID.Player.errorBanner)
    }
}

#if !os(tvOS)
// MARK: - Quick-access row (iOS and macOS)
//
// Compact pill buttons giving one-tap access to speed, quality, audio track,
// and sleep-timer pickers without opening the 3-dot more menu.
// Surfaced directly below the progress bar as requested in GitHub issue #52.
extension PlayerControlsOverlay {

    @ViewBuilder var quickAccessButtonRow: some View {
        HStack(spacing: 8) {
            quickAccessButton(
                systemImage: "speedometer",
                label: speedLabel,
                accessibilityLabel: "Playback speed, \(speedLabel)",
                accessibilityId: AccessibilityID.Player.quickAccessSpeed
            ) { showSpeedPicker = true }

            if !vm.isAudioOnlyMode {
                quickAccessButton(
                    systemImage: "film.stack",
                    label: qualityLabel,
                    accessibilityLabel: "Video quality, \(qualityLabel)",
                    accessibilityId: AccessibilityID.Player.quickAccessQuality
                ) { showQualityPicker = true }
                .disabled(vm.availableFormats.isEmpty)
                .opacity(vm.availableFormats.isEmpty ? 0.4 : 1)
            }

            if vm.availableAudioTracks.count > 1 {
                quickAccessButton(
                    systemImage: "waveform",
                    label: audioTrackLabel,
                    accessibilityLabel: "Audio track, \(audioTrackLabel)",
                    accessibilityId: AccessibilityID.Player.quickAccessAudioTrack
                ) { showAudioTrackPicker = true }
            }

            quickAccessButton(
                systemImage: "moon.zzz",
                label: sleepTimerLabel,
                accessibilityLabel: "Sleep timer, \(sleepTimerLabel)",
                accessibilityId: AccessibilityID.Player.quickAccessSleepTimer
            ) { showSleepTimerPicker = true }
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.Player.quickAccessRow)
    }

    // MARK: - Quick-access label helpers

    private var speedLabel: String {
        PlaybackSpeedFormatter.shortLabel(for: vm.settings.playbackSpeed)
    }

    private var qualityLabel: String {
        vm.selectedFormat?.qualityLabel
            ?? (vm.pendingQualityLabel.isEmpty ? "Auto" : vm.pendingQualityLabel)
    }

    private var audioTrackLabel: String {
        vm.selectedAudioTrack.map { $0.languageCode } ?? "Auto"
    }

    private var sleepTimerLabel: String {
        vm.sleepTimerCountdownLabel ?? "Off"
    }

    // MARK: - Single pill button

    @ViewBuilder
    private func quickAccessButton(
        systemImage: String,
        label: String,
        accessibilityLabel: String,
        accessibilityId: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(label, systemImage: systemImage)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .font(DesignTokens.Typography.caption.weight(.medium))
                .foregroundStyle(DesignTokens.Overlay.onMediaText)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(DesignTokens.Overlay.onMediaText(opacity: 0.18))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        // Transparent hit-area expansion to 44pt; the visible pill is unchanged.
        .frame(minHeight: DesignTokens.Layout.minTapTarget)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityId)
    }
}
#endif

// MARK: - Sign-in button (age-restricted / login-required errors)
//
// Isolated into its own view so the @State sheet-presentation flag lives in a
// dedicated scope.  PlayerControlsOverlay cannot hold its own mutable @State in
// the extension methods where this is used, so we delegate to this tiny helper.
private struct SignInButtonView: View {
    @State private var showSignIn = false

    var body: some View {
        Button {
            showSignIn = true
        } label: {
            Text("Sign In")
                .font(DesignTokens.Typography.callout.weight(.semibold))
                .foregroundStyle(DesignTokens.Overlay.mediaScrim(opacity: 1))
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(DesignTokens.Overlay.onMediaText)
                .clipShape(Capsule())
        }
        .frame(minHeight: DesignTokens.Layout.minTapTarget)
        .accessibilityLabel("Sign In")
        .accessibilityIdentifier(AccessibilityID.Player.signInButton)
        .sheet(isPresented: $showSignIn) { SignInView() }
    }
}
