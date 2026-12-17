#if !os(tvOS)
import Foundation
import SmartTubeIOSCore
import SwiftUI

// MARK: - TOSSpeedEditorOverlay
//
// Custom playback-speed editor opened from the TOS speed menu (VX-06).
// Lives outside the SwiftUI `Menu` because a TextField cannot be hosted inside
// a menu on iOS/macOS. Uses the shared AppSettings/PlaybackSpeedFormatter
// helpers and updates the TOS view model live.

struct TOSSpeedEditorOverlay: View {
    let vm: TOSPlayerViewModel
    let onDismiss: () -> Void

    @Environment(SettingsStore.self) private var store
    @State private var customSpeedInput = ""
    @State private var errorMessage: String?

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.5)
                .ignoresSafeArea()
                .onTapGesture { onDismiss() }

            VStack(spacing: 0) {
                HStack {
                    Button("Cancel") { onDismiss() }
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
                        ForEach(store.settings.allAvailableSpeeds, id: \.self) { speed in
                            speedRow(speed)
                            Divider()
                        }
                        customSpeedEditor
                    }
                }
                .frame(maxHeight: 360)
            }
            .frame(maxWidth: 420)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .accessibilityIdentifier(AccessibilityID.TOSPlayer.speedEditor)
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
        .ignoresSafeArea()
    }

    private func speedRow(_ speed: Double) -> some View {
        HStack(spacing: 0) {
            Button {
                apply(speed)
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

            if !store.settings.isBuiltInPlaybackSpeed(speed) {
                Button {
                    removeCustomSpeed(speed)
                } label: {
                    Image(systemName: AppSymbol.minusCircle)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove custom speed")
                .accessibilityIdentifier(AccessibilityID.TOSPlayer.speedEditorRemoveButton(speed))
            }
        }
    }

    private var customSpeedEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("Custom speed (0.25–3.0)", text: $customSpeedInput)
                    .textFieldStyle(.roundedBorder)
                    #if os(iOS)
                .keyboardType(.decimalPad)
                    #endif
                    .accessibilityIdentifier(AccessibilityID.TOSPlayer.speedEditorAddField)
                Button("Add") {
                    addCustomSpeed()
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier(AccessibilityID.TOSPlayer.speedEditorAddButton)
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier(AccessibilityID.TOSPlayer.speedEditorError)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
    }

    private func apply(_ speed: Double) {
        store.settings.setPlaybackSpeed(speed, forChannelId: vm.channelId)
        vm.applyPlaybackSpeed(speed)
        vm.updateSettings(store.settings)
        onDismiss()
    }

    private func removeCustomSpeed(_ speed: Double) {
        var updated = store.settings
        guard updated.removeCustomPlaybackSpeed(speed) else { return }
        if abs(updated.playbackSpeed - speed) < 0.001 {
            updated.playbackSpeed = 1.0
        }
        if let channelId = vm.channelId,
            let channelSpeed = updated.channelPlaybackSpeeds[channelId],
            abs(channelSpeed - speed) < 0.001
        {
            updated.channelPlaybackSpeeds.removeValue(forKey: channelId)
        }
        store.settings = updated
        vm.updateSettings(store.settings)
    }

    private func addCustomSpeed() {
        let normalized = customSpeedInput.replacingOccurrences(of: ",", with: ".")
        guard let value = Double(normalized), value.isFinite, value >= 0.25, value <= 3.0 else {
            errorMessage = String(localized: "Enter a speed between 0.25 and 3.0.", bundle: .module)
            return
        }
        var updated = store.settings
        guard updated.addCustomPlaybackSpeed(value) else {
            errorMessage = String(localized: "That speed is already available.", bundle: .module)
            return
        }
        store.settings = updated
        vm.updateSettings(store.settings)
        customSpeedInput = ""
        errorMessage = nil
    }
}
#endif
