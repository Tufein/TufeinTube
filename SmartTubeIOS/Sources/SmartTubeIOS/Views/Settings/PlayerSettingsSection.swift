import SmartTubeIOSCore
import SwiftUI

// MARK: - PlayerSettingsSection

struct PlayerSettingsSection: View {
    @Environment(SettingsStore.self) private var store
    let filter: SettingsSearchFilter
    let onReset: () -> Void

    private let section = SettingsFormSection.player

    var body: some View {
        Section {
            playbackRows
            seekRows
            toggleRows
            advancedRows
            SettingsResetButton(section: .player, action: onReset)
        } header: {
            Text(section.title)
        } footer: {
            Text(
                "Both Fit and Fill keep the whole video visible. Fit shows black bars when the video doesn't match your screen; Fill fills the area around the video with a blurred backdrop. "
                    + "Audio-only mode loads just the audio stream and shows the video thumbnail."
            )
        }
    }

    private var playbackRows: some View {
        @Bindable var store = store
        return Group {
            if filter.includes(section, row: "Playback Speed") {
                Picker("Playback Speed", selection: $store.settings.playbackSpeed) {
                    ForEach(store.settings.allAvailableSpeeds, id: \.self) { speed in
                        Text(speed == 1.0 ? "Normal" : "\(speed, specifier: "%.2g")×").tag(speed)
                    }
                }
                .accessibilityIdentifier(AccessibilityID.Settings.playbackSpeedPicker)
            }
            #if !os(iOS)
            if filter.includes(section, row: "Default Quality") {
                Picker("Default Quality", selection: $store.settings.preferredQuality) {
                    ForEach(AppSettings.VideoQuality.allCases, id: \.self) { quality in
                        Text(quality.rawValue.capitalized).tag(quality)
                    }
                }
                .accessibilityIdentifier(AccessibilityID.Settings.preferredQualityPicker)
            }
            #endif
            if filter.includes(section, row: "Preferred Audio Language") {
                Picker("Preferred Audio Language", selection: $store.settings.preferredAudioLanguage) {
                    Text("System Default").tag(nil as String?)
                    Divider()
                    Text("English").tag("en" as String?)
                    Text("Spanish").tag("es" as String?)
                    Text("French").tag("fr" as String?)
                    Text("German").tag("de" as String?)
                    Text("Japanese").tag("ja" as String?)
                    Text("Korean").tag("ko" as String?)
                    Text("Portuguese (Brazil)").tag("pt-BR" as String?)
                    Text("Chinese (Simplified)").tag("zh-Hans" as String?)
                    Divider()
                    Text("Original Track Only").tag("original" as String?)
                }
                .accessibilityIdentifier(AccessibilityID.Settings.preferredAudioLanguageRow)
            }
        }
    }

    @ViewBuilder
    private var seekRows: some View {
        @Bindable var store = store
        #if os(tvOS) || os(iOS)
        if filter.includes(section, row: "Seek Back") {
            Picker("Seek Back", selection: $store.settings.seekBackSeconds) {
                ForEach(AppSettings.availableSeekOptions, id: \.self) { seconds in
                    Text("\(seconds) s").tag(seconds)
                }
            }
            .accessibilityIdentifier(AccessibilityID.Settings.seekBackRow)
        }
        if filter.includes(section, row: "Seek Forward") {
            Picker("Seek Forward", selection: $store.settings.seekForwardSeconds) {
                ForEach(AppSettings.availableSeekOptions, id: \.self) { seconds in
                    Text("\(seconds) s").tag(seconds)
                }
            }
            .accessibilityIdentifier(AccessibilityID.Settings.seekForwardRow)
        }
        #elseif os(macOS)
        if filter.includes(section, row: "Seek Back") {
            Stepper(
                "Seek Back: \(store.settings.seekBackSeconds) s",
                value: $store.settings.seekBackSeconds,
                in: 5...60,
                step: 5
            )
            .accessibilityIdentifier(AccessibilityID.Settings.seekBackRow)
        }
        if filter.includes(section, row: "Seek Forward") {
            Stepper(
                "Seek Forward: \(store.settings.seekForwardSeconds) s",
                value: $store.settings.seekForwardSeconds,
                in: 5...60,
                step: 5
            )
            .accessibilityIdentifier(AccessibilityID.Settings.seekForwardRow)
        }
        #endif

        #if !os(iOS)
        if filter.includes(section, row: "Hide Controls After") {
            Picker("Hide Controls After", selection: $store.settings.controlsHideTimeout) {
                Text("2s").tag(2)
                Text("3s").tag(3)
                Text("4s").tag(4)
                Text("5s").tag(5)
                Text("8s").tag(8)
                Text("10s").tag(10)
            }
        }
        #endif
        if filter.includes(section, row: "Video Fit") {
            Picker("Video Fit", selection: $store.settings.videoFitMode) {
                Text("Fit").tag(AppSettings.VideoFitMode.fit)
                Text("Fill").tag(AppSettings.VideoFitMode.fill)
            }
            // No dedicated AccessibilityID.Settings constant exists for
            // this picker yet; use the literal in the established
            // "settings.<name>Picker" form until one is registered.
            // swiftlint:disable:next raw_accessibility_identifier
            .accessibilityIdentifier(AccessibilityID.Settings.videoFitPicker)
        }
    }

    @ViewBuilder
    private var toggleRows: some View {
        @Bindable var store = store
        if filter.includes(section, row: "Loop Video") {
            Toggle("Loop Video", isOn: $store.settings.loopEnabled)
        }
        if filter.includes(section, row: "Shuffle") {
            Toggle("Shuffle", isOn: $store.settings.shuffleEnabled)
        }
        if filter.includes(section, row: "Autoplay next video") {
            Toggle("Autoplay next video", isOn: $store.settings.autoplayEnabled)
        }
        if filter.includes(section, row: "Background Playback") {
            Toggle("Background Playback", isOn: $store.settings.backgroundPlaybackEnabled)
        }
        #if os(iOS)
        if filter.includes(section, row: "Picture in Picture") {
            Toggle("Picture in Picture", isOn: $store.settings.pipEnabled)
                .accessibilityIdentifier(AccessibilityID.Settings.pipEnabledToggle)
        }
        #endif
        if filter.includes(section, row: "Keep Screen On While Playing") {
            Toggle("Keep Screen On While Playing", isOn: $store.settings.keepScreenOnEnabled)
                .accessibilityIdentifier(AccessibilityID.Settings.keepScreenOnToggle)
        }
        #if !os(iOS)
        // V5: codec preference picker replaces the "Prefer H.264 Codec" toggle
        // (same platform gate as the toggle: TOS on iOS never reads it).
        // Integrator: register `settings.codecPreferencePicker` in
        // AccessibilityID (literal flagged per V5 wave rules).
        if filter.includes(section, row: "Codec Preference") {
            Picker("Codec Preference", selection: $store.settings.codecPreference) {
                ForEach(AppSettings.CodecPreference.allCases, id: \.self) { preference in
                    Text(preference.title).tag(preference)
                }
            }
            // swiftlint:disable:next raw_accessibility_identifier
            .accessibilityIdentifier("settings.codecPreferencePicker")
        }
        #endif
        #if os(iOS)
        // V5: cellular data cap — only meaningful on WWAN-capable iOS.
        // Integrator: register `settings.cellularQualityCapPicker` in
        // AccessibilityID (literal flagged per V5 wave rules).
        if filter.includes(section, row: "Cellular Quality Cap") {
            Picker("Cellular Quality Cap", selection: $store.settings.cellularQualityCap) {
                ForEach(AppSettings.CellularQualityCap.allCases, id: \.self) { cap in
                    Text(cap.title).tag(cap)
                }
            }
            // swiftlint:disable:next raw_accessibility_identifier
            .accessibilityIdentifier("settings.cellularQualityCapPicker")
        }
        #endif
        if filter.includes(section, row: "Hide Player Top Controls") {
            Toggle("Hide Player Top Controls", isOn: $store.settings.hidePlayerTopControls)
                .accessibilityIdentifier(AccessibilityID.Settings.hidePlayerTopControlsToggle)
        }
        if filter.includes(section, row: "Audio-Only Mode") {
            Toggle("Audio-Only Mode", isOn: $store.settings.audioOnlyMode)
                .accessibilityIdentifier(AccessibilityID.Settings.audioOnlyModeToggle)
        }
    }

    @ViewBuilder
    private var advancedRows: some View {
        @Bindable var store = store
        if filter.includes(section, row: "Remember Quality per Channel") {
            Toggle("Remember Quality per Channel", isOn: $store.settings.rememberQualityPerChannel)
                .accessibilityIdentifier(AccessibilityID.Settings.rememberQualityPerChannelToggle)
        }
        if filter.includes(section, row: "Custom Playback Speeds") {
            NavigationLink {
                CustomPlaybackSpeedsView()
            } label: {
                LabeledContent("Custom Playback Speeds", value: "\(store.settings.customPlaybackSpeeds.count)")
            }
            .accessibilityIdentifier(AccessibilityID.Settings.customPlaybackSpeedsLink)
        }
        if filter.includes(section, row: "Queue Repeat") {
            Picker("Queue Repeat", selection: $store.settings.queueRepeatMode) {
                Text("Off").tag(AppSettings.QueueRepeatMode.off)
                Text("Repeat One").tag(AppSettings.QueueRepeatMode.one)
                Text("Repeat All").tag(AppSettings.QueueRepeatMode.all)
            }
            .accessibilityIdentifier(AccessibilityID.Settings.queueRepeatModePicker)
        }
        if filter.includes(section, row: "Sleep Timer Fade-Out") {
            Toggle("Sleep Timer Fade-Out", isOn: $store.settings.sleepTimerFadeOutEnabled)
                .accessibilityIdentifier(AccessibilityID.Settings.sleepTimerFadeOutToggle)
        }
        // W15 integrator wiring: concurrency setting from downloads-queue.
        if filter.includes(section, row: "Simultaneous Downloads") {
            Picker("Simultaneous Downloads", selection: $store.settings.downloadMaxConcurrentDownloads) {
                ForEach(1...4, id: \.self) { count in
                    Text("\(count)").tag(count)
                }
            }
            .accessibilityIdentifier(AccessibilityID.Settings.downloadConcurrencyPicker)
        }
    }
}

// MARK: - CustomPlaybackSpeedsView

struct CustomPlaybackSpeedsView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.appTheme) private var theme
    @State private var newSpeedText = ""
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                HStack(spacing: DesignTokens.Spacing.sm) {
                    TextField("e.g. 1.15", text: $newSpeedText)
                        .accessibilityLabel("New playback speed")
                        .accessibilityIdentifier(AccessibilityID.CustomSpeeds.addField)
                        #if os(iOS)
                    .keyboardType(.decimalPad)
                        #endif
                    Button("Add", action: addSpeed)
                        .accessibilityIdentifier(AccessibilityID.CustomSpeeds.addButton)
                }
                if let errorMessage {
                    Text(errorMessage)
                        .font(DesignTokens.Typography.footnote)
                        .foregroundStyle(theme.error)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } footer: {
                Text("Add speeds between 0.25× and 3.0×. Built-in speeds are always available.")
            }

            Section("Custom Speeds") {
                if store.settings.customPlaybackSpeeds.isEmpty {
                    Text("No custom speeds added.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.settings.customPlaybackSpeeds, id: \.self) { speed in
                        Text("\(speed, specifier: "%.2g")×")
                    }
                    .onDelete { offsets in
                        store.settings.customPlaybackSpeeds.remove(atOffsets: offsets)
                    }
                }
            }
        }
        .navigationTitle("Custom Playback Speeds")
        #if os(iOS)
        .toolbar(.visible, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
        #elseif os(macOS)
        .formStyle(.grouped)
        #endif
    }

    private func addSpeed() {
        let normalized = newSpeedText.replacingOccurrences(of: ",", with: ".")
        guard let speed = Double(normalized), speed >= 0.25, speed <= 3.0 else {
            errorMessage = "Enter a speed between 0.25 and 3.0."
            return
        }
        let rounded = (speed * 100).rounded() / 100
        let isBuiltIn = AppSettings.availableSpeeds.contains { abs($0 - rounded) < 0.001 }
        let isDuplicate = store.settings.customPlaybackSpeeds.contains { abs($0 - rounded) < 0.001 }
        guard !isBuiltIn, !isDuplicate else {
            errorMessage = "That speed is already available."
            return
        }
        store.settings.customPlaybackSpeeds.append(rounded)
        store.settings.customPlaybackSpeeds.sort()
        newSpeedText = ""
        errorMessage = nil
    }
}
