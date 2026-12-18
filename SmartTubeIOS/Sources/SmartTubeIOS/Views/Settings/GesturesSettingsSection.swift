import SmartTubeIOSCore
import SwiftUI

// MARK: - GesturesSettingsSection

struct GesturesSettingsSection: View {
    @Environment(SettingsStore.self) private var store
    let filter: SettingsSearchFilter
    let onReset: () -> Void

    private let section = SettingsFormSection.gestures
    private let edgeZones = Array(stride(from: 10, through: 40, by: 5))
    private let doubleTapZones: [Double] = [0.2, 0.25, 0.33, 0.4]
    private let holdRates: [Double] = [1.5, 2.0, 2.5, 3.0]

    var body: some View {
        Section {
            sensitivityAndEdgeRows
            doubleTapRows
            holdAndHUDRows
            hapticsRow
            SettingsResetButton(section: .gestures, action: onReset)
        } header: {
            Text(section.title)
        } footer: {
            Text("Gesture tuning applies to the iOS player overlays.")
        }
    }

    private var sensitivityAndEdgeRows: some View {
        @Bindable var store = store
        return Group {
            if filter.includes(section, row: "Gesture Sensitivity") {
                Picker("Gesture Sensitivity", selection: $store.settings.gestureSensitivity) {
                    Text("Tight").tag(AppSettings.GestureSensitivity.tight)
                    Text("Normal").tag(AppSettings.GestureSensitivity.normal)
                    Text("Loose").tag(AppSettings.GestureSensitivity.loose)
                }
                .accessibilityIdentifier(AccessibilityID.Settings.gestureSensitivityPicker)
            }
            if filter.includes(section, row: "Edge Swipe Zone") {
                Picker("Edge Swipe Zone", selection: $store.settings.gestureEdgeZoneFraction) {
                    ForEach(edgeZones, id: \.self) { percent in
                        Text("\(percent)%").tag(Double(percent) / 100)
                    }
                }
                .accessibilityIdentifier(AccessibilityID.Settings.gestureEdgeZonePicker)
            }
        }
    }

    private var doubleTapRows: some View {
        @Bindable var store = store
        return Group {
            if filter.includes(section, row: "Double-Tap to Seek") {
                Toggle("Double-Tap to Seek", isOn: $store.settings.doubleTapSeekEnabled)
                    .accessibilityIdentifier(AccessibilityID.Settings.doubleTapSeekToggle)
            }
            if filter.includes(section, row: "Double-Tap Seek Zone") {
                Picker("Double-Tap Seek Zone", selection: $store.settings.doubleTapSeekZoneFraction) {
                    ForEach(doubleTapZones, id: \.self) { fraction in
                        Text("\(Int((fraction * 100).rounded()))%").tag(fraction)
                    }
                }
                .accessibilityIdentifier(AccessibilityID.Settings.doubleTapSeekZonePicker)
            }
        }
    }

    private var holdAndHUDRows: some View {
        @Bindable var store = store
        return Group {
            if filter.includes(section, row: "Hold for Speed") {
                Toggle("Hold for Speed", isOn: $store.settings.holdForSpeedEnabled)
                    .accessibilityIdentifier(AccessibilityID.Settings.holdForSpeedToggle)
            }
            if filter.includes(section, row: "Hold for Speed Rate") {
                Picker("Hold for Speed Rate", selection: $store.settings.holdForSpeedRate) {
                    ForEach(holdRates, id: \.self) { rate in
                        Text("\(rate, specifier: "%.2g")×").tag(rate)
                    }
                }
                .accessibilityIdentifier(AccessibilityID.Settings.holdForSpeedRatePicker)
            }
            if filter.includes(section, row: "Gesture HUD Style") {
                Picker("Gesture HUD Style", selection: $store.settings.gestureHUDStyle) {
                    Text("Full").tag(AppSettings.GestureHUDStyle.full)
                    Text("Compact").tag(AppSettings.GestureHUDStyle.compact)
                    Text("Off").tag(AppSettings.GestureHUDStyle.off)
                }
                .accessibilityIdentifier(AccessibilityID.Settings.gestureHUDStylePicker)
            }
        }
    }

    private var hapticsRow: some View {
        @Bindable var store = store
        return Group {
            if filter.includes(section, row: "Haptics Strength") {
                Picker("Haptics Strength", selection: $store.settings.hapticsStrength) {
                    Text("Off").tag(AppSettings.HapticsStrength.off)
                    Text("Light").tag(AppSettings.HapticsStrength.light)
                    Text("Medium").tag(AppSettings.HapticsStrength.medium)
                    Text("Heavy").tag(AppSettings.HapticsStrength.heavy)
                }
                .accessibilityIdentifier(AccessibilityID.Settings.hapticsStrengthPicker)
            }
        }
    }
}

// MARK: - CaptionsSettingsSection

struct CaptionsSettingsSection: View {
    @Environment(SettingsStore.self) private var store
    let filter: SettingsSearchFilter
    let onReset: () -> Void

    private let section = SettingsFormSection.captions

    var body: some View {
        @Bindable var store = store
        Section {
            if filter.includes(section, row: "Caption Size") {
                Picker("Caption Size", selection: $store.settings.captionStyle.size) {
                    Text("Small").tag(AppSettings.CaptionStylePreference.CaptionSize.small)
                    Text("Medium").tag(AppSettings.CaptionStylePreference.CaptionSize.medium)
                    Text("Large").tag(AppSettings.CaptionStylePreference.CaptionSize.large)
                }
                .accessibilityIdentifier(AccessibilityID.Settings.captionSizePicker)
            }
            if filter.includes(section, row: "Caption Background Opacity") {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                    Text("Caption Background Opacity")
                        .font(DesignTokens.Typography.subheadline)
                    HStack(spacing: DesignTokens.Spacing.sm) {
                        #if os(tvOS)
                        Picker("Caption Background Opacity", selection: $store.settings.captionStyle.backgroundOpacity)
                        {
                            ForEach([0.2, 0.4, 0.6, 0.8, 1.0], id: \.self) { value in
                                Text("\(Int((value * 100).rounded()))%").tag(value)
                            }
                        }
                        .accessibilityIdentifier(AccessibilityID.Settings.captionOpacitySlider)
                        #else
                        Slider(
                            value: $store.settings.captionStyle.backgroundOpacity,
                            in: 0.2...1.0,
                            step: 0.05
                        )
                        .accessibilityLabel("Caption Background Opacity")
                        .accessibilityValue(
                            "\(Int((store.settings.captionStyle.backgroundOpacity * 100).rounded()))%"
                        )
                        .accessibilityIdentifier(AccessibilityID.Settings.captionOpacitySlider)
                        Text("\(Int((store.settings.captionStyle.backgroundOpacity * 100).rounded()))%")
                            .font(DesignTokens.Typography.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 40, alignment: .trailing)
                        #endif
                    }
                }
            }
            if filter.includes(section, row: "High Contrast Captions") {
                Toggle("High Contrast Captions", isOn: $store.settings.captionStyle.highContrast)
                    .accessibilityIdentifier(AccessibilityID.Settings.captionHighContrastToggle)
            }
            SettingsResetButton(section: .captions, action: onReset)
        } header: {
            Text(section.title)
        }
    }
}
