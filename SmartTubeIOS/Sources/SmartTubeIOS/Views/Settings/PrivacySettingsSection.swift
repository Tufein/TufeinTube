import SmartTubeIOSCore
import SwiftUI

// MARK: - PrivacySettingsSection

struct PrivacySettingsSection: View {
    @Environment(SettingsStore.self) private var store
    let filter: SettingsSearchFilter
    let onReset: () -> Void

    var body: some View {
        @Bindable var store = store
        let section = SettingsFormSection.privacy
        Section {
            if filter.includes(section, row: "Incognito Mode") {
                Toggle("Incognito Mode", isOn: $store.settings.incognitoModeEnabled)
                    .accessibilityIdentifier(AccessibilityID.Settings.incognitoModeToggle)
            }
            if filter.includes(section, row: "Content Filters") {
                Toggle("Content Filters", isOn: $store.settings.contentFiltersEnabled)
                    .accessibilityIdentifier(AccessibilityID.Settings.contentFiltersToggle)
            }
            if filter.includes(section, row: "Blocked Keywords") {
                NavigationLink {
                    BlockedKeywordsView()
                } label: {
                    LabeledContent("Blocked Keywords", value: "\(store.settings.blockedKeywords.count)")
                }
                .accessibilityIdentifier(AccessibilityID.Settings.blockedKeywordsLink)
            }
            SettingsResetButton(section: .privacy, action: onReset)
        } header: {
            Text(section.title)
        } footer: {
            Text(
                "Incognito Mode stops watch-history writes on this device. Content Filters hide videos whose title, channel or description matches a blocked keyword."
            )
        }
    }
}
