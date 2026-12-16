import SmartTubeIOSCore
import SwiftUI

// MARK: - WatchPageSettingsSection

struct WatchPageSettingsSection: View {
    @Environment(SettingsStore.self) private var store
    let filter: SettingsSearchFilter
    let onReset: () -> Void

    private let section = SettingsFormSection.watchPage

    var body: some View {
        @Bindable var store = store
        Section {
            if filter.includes(section, row: "Show Action Buttons") {
                Toggle("Show Action Buttons", isOn: $store.settings.watchPageShowActions)
            }
            if filter.includes(section, row: "Show Chapters") {
                Toggle("Show Chapters", isOn: $store.settings.watchPageShowChapters)
            }
            if filter.includes(section, row: "Show Comments") {
                Toggle("Show Comments", isOn: $store.settings.watchPageShowComments)
            }
            if filter.includes(section, row: "Show Up Next") {
                Toggle("Show Up Next", isOn: $store.settings.watchPageShowRelated)
            }
            if filter.includes(section, row: "Show SponsorBlock Info") {
                Toggle("Show SponsorBlock Info", isOn: $store.settings.watchPageShowSponsorInfo)
            }
            if filter.includes(section, row: "Show Description") {
                Toggle("Show Description", isOn: $store.settings.watchPageShowDescription)
                    .accessibilityIdentifier(AccessibilityID.Settings.watchPageShowDescriptionToggle)
            }
            if filter.includes(section, row: "Haptics") {
                Toggle("Haptics", isOn: $store.settings.hapticsEnabled)
            }
            SettingsResetButton(section: .watchPage, action: onReset)
        } header: {
            Text(section.title)
        } footer: {
            Text("Controls what the YouTube-style video page shows below the player in portrait.")
        }
    }
}
