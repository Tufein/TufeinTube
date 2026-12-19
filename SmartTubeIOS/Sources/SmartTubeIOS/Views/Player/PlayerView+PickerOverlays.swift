// swiftlint:disable file_length
import AVKit
import SmartTubeIOSCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

private let pickerLog = CrashlyticsLogger(category: "PlayerMenu")

// MARK: - PlayerView picker overlays + share sheet
//
// Pure-SwiftUI bottom-sheet overlays for all media settings pickers.
// Rendered inside the player's ZStack — no UIKit sheet presentation fires
// onDisappear and tears down playback.
//
// Includes:
//   • qualityPickerOverlay       — video quality selection
//   • speedPickerOverlay         — playback speed selection
//   • sleepTimerPickerOverlay    — sleep timer duration
//   • captionPickerOverlay       — subtitle/caption track selection
//   • audioTrackPickerOverlay    — audio track selection
//   • presentShareSheet(url:)    — UIActivityViewController (iOS only)

extension PlayerView {

    /// VX-06: persists the picked quality per channel when the user enabled
    /// `rememberQualityPerChannel`, and refreshes the view model's effective settings.
    private func rememberQualityIfNeeded(_ quality: AppSettings.VideoQuality) {
        guard store.settings.rememberQualityPerChannel else { return }
        let channelId = vm.currentVideo?.channelId ?? video.channelId
        guard let channelId, !channelId.isEmpty else { return }
        var updated = store.settings
        updated.rememberQuality(quality, forChannelId: channelId)
        guard updated.channelPreferredQualities[channelId] != store.settings.channelPreferredQualities[channelId] else {
            return
        }
        store.settings = updated
        vm.updateSettings(updated)
    }

    // MARK: - Quality picker overlay

    var qualityPickerOverlay: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.5)
                .ignoresSafeArea()
                .onTapGesture { showQualityPicker = false }
            VStack(spacing: 0) {
                HStack {
                    Button("Cancel") { showQualityPicker = false }
                        #if os(tvOS)
                    .buttonStyle(PickerHeaderButtonStyle())
                        #endif
                        .padding()
                    Spacer()
                    Text("Quality")
                        .fontWeight(.semibold)
                    Spacer()
                    Color.clear.frame(width: 70, height: 44)
                }
                Divider()
                ScrollView {
                    VStack(spacing: 0) {
                        Button {
                            pickerLog.notice(
                                "[qualityPicker] selected Auto (was: \(vm.selectedFormat?.qualityLabel ?? "Auto"))")
                            vm.selectFormat(nil)
                            rememberQualityIfNeeded(.auto)
                            showQualityPicker = false
                            qualityToastMessage = "Auto quality"
                        } label: {
                            HStack {
                                Text("Auto")
                                    .foregroundStyle(.primary)
                                Spacer()
                                if vm.selectedFormat == nil {
                                    Image(systemName: AppSymbol.checkmark)
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .contentShape(Rectangle())
                            .padding(.horizontal)
                            .padding(.vertical, 12)
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(vm.selectedFormat == nil ? "Selected" : "")
                        #if os(tvOS)
                        .prefersDefaultFocus(in: qualityPickerNamespace)
                        #endif
                        Divider()
                        ForEach(vm.availableFormats) { fmt in
                            Button {
                                pickerLog.notice(
                                    "[qualityPicker] selected \(fmt.qualityLabel) (was: \(vm.selectedFormat?.qualityLabel ?? "Auto"))"
                                )
                                vm.selectFormat(fmt)
                                rememberQualityIfNeeded(AppSettings.VideoQuality.from(height: fmt.height) ?? .auto)
                                showQualityPicker = false
                                qualityToastMessage = "\(fmt.qualityLabel) · may take up to 30s"
                            } label: {
                                HStack {
                                    Text(fmt.qualityLabel)
                                        .foregroundStyle(.primary)
                                    if !fmt.codecShortLabel.isEmpty {
                                        Text(fmt.codecShortLabel)
                                            .foregroundStyle(.secondary)
                                            .font(.caption)
                                    }
                                    Spacer()
                                    if vm.selectedFormat?.id == fmt.id {
                                        Image(systemName: AppSymbol.checkmark)
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                .contentShape(Rectangle())
                                .padding(.horizontal)
                                .padding(.vertical, 12)
                            }
                            .buttonStyle(.plain)
                            // Explicit accessibility label keeps XCTest queries like
                            // `label BEGINSWITH "720p"` working even when the button HStack
                            // contains multiple Text views (e.g. the codec short label).
                            .accessibilityLabel(fmt.qualityLabel)
                            .accessibilityValue(
                                vm.selectedFormat?.id == fmt.id ? "Selected" : "")
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 320)
                #if os(tvOS)
                .prefersDefaultFocus(in: qualityPickerNamespace)
                .focused($qualityPickerFocused)
                #endif
            }
            .frame(maxWidth: moreMenuPortraitWidth)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .accessibilityIdentifier(AccessibilityID.Player.qualityPicker)
            .task {
                // Fix 2A: pre-warm all quality tiers the moment the picker opens so that
                // by the time the user taps a resolution, tracks are cached (< 100ms switch).
                await vm.prefetchAllQualityTracks()
            }
            #if os(tvOS)
            .focusScope(qualityPickerNamespace)
            .onExitCommand {
                pickerLog.notice("[qualityPicker] onExitCommand fired — dismissing")
                showQualityPicker = false
            }
            #endif
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
        .ignoresSafeArea()
    }

    // MARK: - Speed picker overlay

    var speedPickerOverlay: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.5)
                .ignoresSafeArea()
                .onTapGesture { showSpeedPicker = false }
            VStack(spacing: 0) {
                HStack {
                    Button("Cancel") { showSpeedPicker = false }
                        #if os(tvOS)
                    .buttonStyle(PickerHeaderButtonStyle())
                        #endif
                        .padding()
                    Spacer()
                    Text("Playback Speed")
                        .fontWeight(.semibold)
                    Spacer()
                    Color.clear.frame(width: 70, height: 44)
                }
                Divider()
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(store.settings.allAvailableSpeeds, id: \.self) { (speed: Double) in
                            HStack(spacing: 0) {
                                Button {
                                    let channelId = vm.currentVideo?.channelId ?? video.channelId
                                    store.settings.setPlaybackSpeed(speed, forChannelId: channelId)
                                    vm.updateSettings(store.settings)
                                    vm.setPlaybackSpeed(speed)
                                    showSpeedPicker = false
                                } label: {
                                    HStack {
                                        Text(PlaybackSpeedFormatter.label(for: speed))
                                            .foregroundStyle(.primary)
                                        Spacer()
                                        if abs(vm.settings.playbackSpeed - speed) < 0.01 {
                                            Image(systemName: AppSymbol.checkmark)
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                    .padding(.horizontal)
                                    .padding(.vertical, 12)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(PlaybackSpeedFormatter.label(for: speed))
                                .accessibilityValue(
                                    abs(vm.settings.playbackSpeed - speed) < 0.01
                                        ? "Selected" : "")
                                if !store.settings.isBuiltInPlaybackSpeed(speed) {
                                    Button {
                                        var updated = store.settings
                                        if updated.removeCustomPlaybackSpeed(speed) {
                                            store.settings = updated
                                            vm.updateSettings(store.settings)
                                        }
                                    } label: {
                                        Image(systemName: "minus.circle")
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 12)
                                            .frame(
                                                minWidth: DesignTokens.Layout.minTapTarget,
                                                minHeight: DesignTokens.Layout.minTapTarget
                                            )
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(
                                        "Remove \(PlaybackSpeedFormatter.label(for: speed))")
                                }
                            }
                            Divider()
                        }
                        #if !os(tvOS)
                        HStack(spacing: 8) {
                            TextField("Custom speed (0.25–3.0)", text: $customSpeedInput)
                                .textFieldStyle(.roundedBorder)
                                #if os(iOS)
                            .keyboardType(.decimalPad)
                                #endif
                            Button("Add") {
                                let normalized = customSpeedInput.replacingOccurrences(of: ",", with: ".")
                                guard let value = Double(normalized) else { return }
                                var updated = store.settings
                                if updated.addCustomPlaybackSpeed(value) {
                                    store.settings = updated
                                    vm.updateSettings(store.settings)
                                    customSpeedInput = ""
                                }
                            }
                            .buttonStyle(.borderless)
                            .frame(minHeight: DesignTokens.Layout.minTapTarget)
                            .accessibilityLabel("Add custom speed")
                        }
                        .padding(.horizontal)
                        .padding(.vertical, 10)
                        #endif
                    }
                }
                .frame(maxHeight: 360)
                #if os(tvOS)
                .prefersDefaultFocus(in: speedPickerNamespace)
                .focused($speedPickerFocused)
                #endif
            }
            .frame(maxWidth: moreMenuPortraitWidth)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .accessibilityIdentifier(AccessibilityID.Player.speedPicker)
            #if os(tvOS)
            .focusScope(speedPickerNamespace)
            .onExitCommand {
                pickerLog.notice("[speedPicker] onExitCommand fired — dismissing")
                showSpeedPicker = false
            }
            #endif
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
        .ignoresSafeArea()
    }

    // MARK: - Sleep timer picker overlay

    var sleepTimerPickerOverlay: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.5)
                .ignoresSafeArea()
                .onTapGesture { showSleepTimerPicker = false }
            VStack(spacing: 0) {
                HStack {
                    Button("Cancel") { showSleepTimerPicker = false }
                        #if os(tvOS)
                    .buttonStyle(PickerHeaderButtonStyle())
                        #endif
                        .padding()
                    Spacer()
                    Text("Sleep Timer")
                        .fontWeight(.semibold)
                    Spacer()
                    Color.clear.frame(width: 70, height: 44)
                }
                Divider()
                VStack(spacing: 0) {
                    if let countdown = vm.sleepTimerCountdownLabel {
                        Text(vm.sleepTimerMode == .endOfVideo ? "End of Video" : "Remaining \(countdown)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                        Divider()
                    }
                    Button {
                        vm.setSleepTimer(mode: nil)
                        showSleepTimerPicker = false
                    } label: {
                        HStack {
                            Text("Off")
                                .foregroundStyle(.primary)
                            Spacer()
                            if vm.sleepTimerMode == nil {
                                Image(systemName: AppSymbol.checkmark)
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                        .padding(.horizontal)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(vm.sleepTimerMode == nil ? "Selected" : "")
                    #if os(tvOS)
                    .prefersDefaultFocus(in: sleepTimerNamespace)
                    .focused($sleepTimerPickerFocused)
                    #endif
                    Divider()
                    Button {
                        vm.setSleepTimer(mode: .endOfVideo)
                        showSleepTimerPicker = false
                    } label: {
                        HStack {
                            Text("End of Video")
                                .foregroundStyle(.primary)
                            Spacer()
                            if vm.sleepTimerMode == .endOfVideo {
                                Image(systemName: AppSymbol.checkmark)
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                        .padding(.horizontal)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(
                        vm.sleepTimerMode == .endOfVideo ? "Selected" : "")
                    Divider()
                    ForEach(PlaybackViewModel.sleepTimerOptions, id: \.self) { mins in
                        Button {
                            vm.setSleepTimer(mode: .minutes(mins))
                            showSleepTimerPicker = false
                        } label: {
                            HStack {
                                Text("\(mins) min")
                                    .foregroundStyle(.primary)
                                Spacer()
                                if vm.sleepTimerMode == .minutes(mins) {
                                    Image(systemName: AppSymbol.checkmark)
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .contentShape(Rectangle())
                            .padding(.horizontal)
                            .padding(.vertical, 12)
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(
                            vm.sleepTimerMode == .minutes(mins) ? "Selected" : "")
                        Divider()
                    }
                }
                .frame(maxHeight: 360)
            }
            .frame(maxWidth: moreMenuPortraitWidth)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .accessibilityIdentifier(AccessibilityID.Player.sleepTimerPicker)
            #if os(tvOS)
            .focusScope(sleepTimerNamespace)
            .onExitCommand {
                pickerLog.notice("[sleepTimerPicker] onExitCommand fired — dismissing")
                showSleepTimerPicker = false
            }
            #endif
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
        .ignoresSafeArea()
    }

    // MARK: - Caption picker overlay

    /// Native tracks plus auto-translated (`tlang`) variants derived from them,
    /// grouped for presentation. Pure value computation over `availableCaptions`;
    /// selection still flows through `vm.selectCaption` below, unchanged.
    private var captionPickerGroups: CaptionPickerGroups {
        CaptionTranslation.pickerGroups(from: vm.availableCaptions)
    }

    var captionPickerOverlay: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.5)
                .ignoresSafeArea()
                .onTapGesture { showCaptionPicker = false }
            VStack(spacing: 0) {
                HStack {
                    Button("Cancel") { showCaptionPicker = false }
                        #if os(tvOS)
                    .buttonStyle(PickerHeaderButtonStyle())
                        #endif
                        .padding()
                    Spacer()
                    Text("Captions")
                        .fontWeight(.semibold)
                    Spacer()
                    Color.clear.frame(width: 70, height: 44)
                }
                Divider()
                ScrollView {
                    VStack(spacing: 0) {
                        // Off row
                        Button {
                            vm.selectCaption(nil)
                            showCaptionPicker = false
                        } label: {
                            HStack {
                                Text("Off")
                                    .foregroundStyle(.primary)
                                Spacer()
                                if vm.selectedCaption == nil {
                                    Image(systemName: AppSymbol.checkmark)
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .contentShape(Rectangle())
                            .padding(.horizontal)
                            .padding(.vertical, 12)
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(vm.selectedCaption == nil ? "Selected" : "")
                        .accessibilityIdentifier(AccessibilityID.Player.captionPickerOff)
                        #if os(tvOS)
                        .prefersDefaultFocus(in: captionPickerNamespace)
                        #endif
                        Divider()
                        ForEach(captionPickerGroups.native) { track in
                            Button {
                                vm.selectCaption(track)
                                showCaptionPicker = false
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(track.name)
                                            .foregroundStyle(.primary)
                                        if track.isAutoGenerated {
                                            Text("Auto-generated")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if vm.selectedCaption?.id == track.id {
                                        Image(systemName: AppSymbol.checkmark)
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                .contentShape(Rectangle())
                                .padding(.horizontal)
                                .padding(.vertical, 12)
                            }
                            .buttonStyle(.plain)
                            .accessibilityValue(
                                vm.selectedCaption?.id == track.id ? "Selected" : ""
                            )
                            .accessibilityIdentifier(AccessibilityID.Player.captionTrack(track.id))
                            Divider()
                        }
                        if !captionPickerGroups.translated.isEmpty {
                            // This picker is a plain VStack (no List/Section), so the
                            // translated group is headed by a caption row and every
                            // variant's name also carries a "(translated)" suffix.
                            Text("Translated")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal)
                                .padding(.top, 10)
                                .padding(.bottom, 2)
                            ForEach(captionPickerGroups.translated) { track in
                                Button {
                                    vm.selectCaption(track)
                                    showCaptionPicker = false
                                } label: {
                                    HStack {
                                        Text(track.name)
                                            .foregroundStyle(.primary)
                                        Spacer()
                                        if vm.selectedCaption?.id == track.id {
                                            Image(systemName: AppSymbol.checkmark)
                                                .foregroundStyle(Color.accentColor)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                    .padding(.horizontal)
                                    .padding(.vertical, 12)
                                }
                                .buttonStyle(.plain)
                                .accessibilityValue(
                                    vm.selectedCaption?.id == track.id ? "Selected" : ""
                                )
                                .accessibilityIdentifier(AccessibilityID.Player.captionTrack(track.id))
                                Divider()
                            }
                        }
                    }
                }
                .frame(maxHeight: 360)
                #if os(tvOS)
                .focused($captionPickerFocused)
                #endif
            }
            .frame(maxWidth: moreMenuPortraitWidth)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .accessibilityIdentifier(AccessibilityID.Player.captionPicker)
            #if os(tvOS)
            .focusScope(captionPickerNamespace)
            .onExitCommand { showCaptionPicker = false }
            #endif
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
        .ignoresSafeArea()
    }

    // MARK: - Audio track picker overlay

    var audioTrackPickerOverlay: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.5)
                .ignoresSafeArea()
                .onTapGesture { showAudioTrackPicker = false }
            VStack(spacing: 0) {
                HStack {
                    Button("Cancel") { showAudioTrackPicker = false }
                        #if os(tvOS)
                    .buttonStyle(PickerHeaderButtonStyle())
                        #endif
                        .padding()
                    Spacer()
                    Text("Audio Track")
                        .fontWeight(.semibold)
                    Spacer()
                    Color.clear.frame(width: 70, height: 44)
                }
                Divider()
                ScrollView {
                    VStack(spacing: 0) {
                        // "Auto" row — resets to HLS default and clears the saved preference
                        Button {
                            vm.selectAudioTrack(nil)
                            showAudioTrackPicker = false
                        } label: {
                            HStack {
                                Text("Auto")
                                    .foregroundStyle(.primary)
                                Spacer()
                                if vm.selectedAudioTrack == nil {
                                    Image(systemName: AppSymbol.checkmark)
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .contentShape(Rectangle())
                            .padding(.horizontal)
                            .padding(.vertical, 12)
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(vm.selectedAudioTrack == nil ? "Selected" : "")
                        .accessibilityIdentifier(AccessibilityID.Player.audioTrackPickerAuto)
                        #if os(tvOS)
                        .prefersDefaultFocus(in: audioTrackPickerNamespace)
                        #endif
                        Divider()
                        ForEach(vm.availableAudioTracks) { track in
                            Button {
                                vm.selectAudioTrack(track)
                                showAudioTrackPicker = false
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(track.name)
                                            .foregroundStyle(.primary)
                                        if track.isOriginal {
                                            Text("Original")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if vm.selectedAudioTrack?.id == track.id {
                                        Image(systemName: AppSymbol.checkmark)
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                .contentShape(Rectangle())
                                .padding(.horizontal)
                                .padding(.vertical, 12)
                            }
                            .buttonStyle(.plain)
                            .accessibilityValue(
                                vm.selectedAudioTrack?.id == track.id ? "Selected" : ""
                            )
                            .accessibilityIdentifier(AccessibilityID.Player.audioTrack(track.id))
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 360)
                #if os(tvOS)
                .focused($audioTrackPickerFocused)
                #endif
            }
            .frame(maxWidth: moreMenuPortraitWidth)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AccessibilityID.Player.audioTrackPicker)
            #if os(tvOS)
            .focusScope(audioTrackPickerNamespace)
            .onExitCommand { showAudioTrackPicker = false }
            #endif
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
        .ignoresSafeArea()
    }

    // MARK: - Share sheet

    #if os(iOS)
    func presentShareSheet(url: URL) {
        let wasPlaying = vm.isPlaying
        vm.suspend()
        let vc = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        vc.completionWithItemsHandler = { _, _, _, _ in
            if wasPlaying { vm.resume() }
        }
        guard
            let scene = UIApplication.shared.connectedScenes
                .first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene,
            let root = scene.windows.first(where: \.isKeyWindow)?.rootViewController
        else { return }
        var top = root
        while let presented = top.presentedViewController { top = presented }
        // On iPad, UIActivityViewController must have a popover source or UIKit crashes.
        if let popover = vc.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(
                x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0
            )
            popover.permittedArrowDirections = []
        }
        top.present(vc, animated: true)
    }
    #endif
}

#if os(tvOS)
// MARK: - PickerHeaderButtonStyle (tvOS)

/// Flat style for the Cancel button in picker sheet headers. The default tvOS
/// button style renders a bright white platter that clashes with the dark
/// sheet material; this shows a gray highlight when focused instead, matching
/// the more-menu row treatment.
struct PickerHeaderButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PickerHeaderButtonLabel(configuration: configuration)
    }

    private struct PickerHeaderButtonLabel: View {
        @Environment(\.isFocused) private var isFocused
        let configuration: ButtonStyle.Configuration

        var body: some View {
            configuration.label
                .foregroundStyle(.primary)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(isFocused ? Color.gray.opacity(0.35) : .clear)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }
}
#endif
