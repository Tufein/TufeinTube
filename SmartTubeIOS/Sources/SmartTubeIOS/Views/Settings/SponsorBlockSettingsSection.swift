import SmartTubeIOSCore
import SwiftUI

// MARK: - SponsorBlockSettingsSection

struct SponsorBlockSettingsSection: View {
    @Environment(SettingsStore.self) private var store
    let filter: SettingsSearchFilter
    let onReset: () -> Void

    private let section = SettingsFormSection.sponsorBlock

    var body: some View {
        @Bindable var store = store
        Section {
            if filter.includes(section, row: "Enable SponsorBlock") {
                Toggle("Enable SponsorBlock", isOn: $store.settings.sponsorBlockEnabled)
                    .accessibilityIdentifier(AccessibilityID.Settings.sponsorBlockToggle)
            }
            if store.settings.sponsorBlockEnabled && filter.isSectionVisible(section) {
                if !filter.isActive || filter.includes(section, row: "Enable SponsorBlock") {
                    ForEach(SponsorSegment.Category.allCases, id: \.self) { cat in
                        HStack {
                            Circle()
                                .fill(cat.color)
                                .frame(width: 10, height: 10)
                                .accessibilityHidden(true)
                            Picker(
                                cat.displayName,
                                selection: Binding(
                                    get: { store.settings.sponsorBlockActions[cat] ?? .nothing },
                                    set: { store.settings.sponsorBlockActions[cat] = $0 }
                                )
                            ) {
                                Text("Skip").tag(AppSettings.SponsorBlockAction.skip)
                                Text("Show Toast").tag(AppSettings.SponsorBlockAction.showToast)
                                Text("Mute").tag(AppSettings.SponsorBlockAction.mute)
                                Text("Nothing").tag(AppSettings.SponsorBlockAction.nothing)
                            }
                            .accessibilityIdentifier(AccessibilityID.Settings.sponsorBlockCategory(cat.rawValue))
                        }
                    }
                }
                if filter.includes(section, row: "Min. Segment Length") {
                    Picker("Min. Segment Length", selection: $store.settings.sponsorBlockMinSegmentDuration) {
                        Text("Off").tag(0.0)
                        Text("1s").tag(1.0)
                        Text("2s").tag(2.0)
                        Text("5s").tag(5.0)
                        Text("10s").tag(10.0)
                    }
                }
                if filter.includes(section, row: "Excluded Channels") {
                    NavigationLink("Excluded Channels (\(store.settings.sponsorBlockExcludedChannels.count))") {
                        SponsorBlockExcludedChannelsView()
                    }
                    .accessibilityIdentifier(AccessibilityID.Settings.sponsorBlockExcludedChannels)
                }
            }
            if filter.includes(section, row: "Hide SponsorBlock Toasts") {
                Toggle("Hide SponsorBlock Toasts", isOn: $store.settings.hideSponsorToasts)
                    .accessibilityIdentifier(AccessibilityID.Settings.hideSponsorToastsToggle)
            }
            SettingsResetButton(section: .sponsorBlock, action: onReset)
        } header: {
            Text(section.title)
        } footer: {
            Text(
                "Skip \u{2014} auto-skips. Show Toast \u{2014} shows a skip button. Mute \u{2014} plays the segment silently. Nothing \u{2014} plays through."
            )
        }
    }
}

// MARK: - DeArrowSettingsSection

struct DeArrowSettingsSection: View {
    @Environment(SettingsStore.self) private var store
    let filter: SettingsSearchFilter
    let onReset: () -> Void

    private let section = SettingsFormSection.deArrow

    var body: some View {
        @Bindable var store = store
        Section {
            if filter.includes(section, row: "Enable DeArrow") {
                Toggle("Enable DeArrow", isOn: $store.settings.deArrowEnabled)
            }
            SettingsResetButton(section: .deArrow, action: onReset)
        } header: {
            Text(section.title)
        } footer: {
            Text("Replace clickbait titles and thumbnails with community-sourced alternatives.")
        }
    }
}

#if os(macOS)
// MARK: - ExperimentalSettingsSection

struct ExperimentalSettingsSection: View {
    @Environment(SettingsStore.self) private var store
    let filter: SettingsSearchFilter
    let onReset: () -> Void

    private let section = SettingsFormSection.experimental
    private let rowTitle = "IFrame Player (TOS-compliant, shows ads)"

    var body: some View {
        @Bindable var store = store
        Section {
            if filter.includes(section, row: rowTitle) {
                Toggle(rowTitle, isOn: $store.settings.useTOSPlayerOnMac)
                    .accessibilityIdentifier(AccessibilityID.Settings.useTOSPlayerOnMacToggle)
            }
            SettingsResetButton(section: .experimental, action: onReset)
        } header: {
            Text(section.title)
        } footer: {
            Text(
                "Uses YouTube's official embedded player instead of the direct stream pipeline. Quality selection is unavailable. Ads will play. Useful for videos that refuse to play via the standard path."
            )
        }
    }
}
#endif
