import SmartTubeIOSCore
import SwiftUI

// MARK: - SettingsView
//
// App preferences. Mirrors the Android settings presenters
// (PlayerData, MainUIData, SponsorBlockData, DeArrowData, AccountsData).
// Settings 2.0: searchable rows/sections, per-section reset, export/import and
// diagnostics. Section content lives in dedicated files under Views/Settings.

public struct SettingsView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.colorScheme) private var colorScheme

    @State private var searchText = ""
    @State private var showSignIn = false
    @State private var signInMode: AuthService.SignInMode = .signIn
    @State private var isUnlocked = false
    @State private var parentalControlsSheetMode: ParentalControlsMode?
    @State private var pendingEnableAppLock = false
    @State private var pendingResetSection: SettingsFormSection?

    public init() {}

    private var filter: SettingsSearchFilter {
        SettingsSearchFilter(query: searchText)
    }

    private var theme: AppTheme {
        AppTheme.resolve(themeName: store.settings.themeName, systemScheme: colorScheme)
    }

    private var visibleSectionCases: [SettingsFormSection] {
        #if os(macOS)
        SettingsFormSection.allCases
        #else
        SettingsFormSection.allCases.filter { $0 != .experimental }
        #endif
    }

    private var hasVisibleSections: Bool {
        visibleSectionCases.contains { filter.isSectionVisible($0) }
    }

    public var body: some View {
        Group {
            if let pinHash = store.settings.settingsPINHash, !isUnlocked {
                SettingsPINLockView(expectedHash: pinHash) { isUnlocked = true }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.background.ignoresSafeArea())
            } else {
                settingsForm
            }
        }
        .onDisappear {
            if store.settings.settingsPINHash != nil { isUnlocked = false }
        }
    }

    private var settingsForm: some View {
        let filter = self.filter
        return Form {
            searchSection

            if filter.isSectionVisible(.account) {
                AccountSettingsSection(showSignIn: $showSignIn, signInMode: $signInMode)
            }
            if filter.isSectionVisible(.player) {
                PlayerSettingsSection(filter: filter, onReset: { requestReset(.player) })
                // W12: customizable AVPlayer buttons. Gate piggybacks on
                // `.player` — see the registration note in
                // PlayerButtonsSettingsSection.swift for the dedicated
                // `SettingsFormSection` case wiring.
                PlayerButtonsSettingsSection(filter: filter)
            }
            if filter.isSectionVisible(.gestures) {
                GesturesSettingsSection(filter: filter, onReset: { requestReset(.gestures) })
            }
            if filter.isSectionVisible(.captions) {
                CaptionsSettingsSection(filter: filter, onReset: { requestReset(.captions) })
            }
            if filter.isSectionVisible(.general) {
                GeneralSettingsSection(filter: filter, onReset: { requestReset(.general) })
            }
            if filter.isSectionVisible(.privacy) {
                PrivacySettingsSection(filter: filter, onReset: { requestReset(.privacy) })
            }
            if filter.isSectionVisible(.interface) {
                InterfaceSettingsSection(filter: filter, onReset: { requestReset(.interface) })
            }
            if filter.isSectionVisible(.watchPage) {
                WatchPageSettingsSection(filter: filter, onReset: { requestReset(.watchPage) })
            }
            if filter.isSectionVisible(.returnYouTubeDislike) {
                ReturnYouTubeDislikeSettingsSection(filter: filter, onReset: { requestReset(.returnYouTubeDislike) })
            }
            if filter.isSectionVisible(.sponsorBlock) {
                SponsorBlockSettingsSection(filter: filter, onReset: { requestReset(.sponsorBlock) })
            }
            if filter.isSectionVisible(.deArrow) {
                DeArrowSettingsSection(filter: filter, onReset: { requestReset(.deArrow) })
            }
            if filter.isSectionVisible(.parentalControls) {
                ParentalControlsSection(
                    filter: filter,
                    onReset: { requestReset(.parentalControls) },
                    sheetMode: $parentalControlsSheetMode,
                    pendingEnableAppLock: $pendingEnableAppLock
                )
            }
            #if os(macOS)
            if filter.isSectionVisible(.experimental) {
                ExperimentalSettingsSection(filter: filter, onReset: { requestReset(.experimental) })
            }
            #endif
            if filter.isSectionVisible(.about) {
                AboutSettingsSection(filter: filter, onReset: { requestReset(.about) })
            }
            if !hasVisibleSections {
                Section {
                    ContentUnavailableView(
                        "No Settings Found",
                        systemImage: AppSymbol.search,
                        description: Text("Try a different search term.")
                    )
                }
            }
        }
        .accessibilityIdentifier(AccessibilityID.Settings.form)
        #if !os(tvOS)
        .scrollContentBackground(.hidden)
        #endif
        .background(theme.background.ignoresSafeArea())
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        // Hide the blank navigation bar on iOS and tvOS — a visible nav bar on tvOS
        // conflicts with the TabView tab bar scroll-hide animation (issue #102 / gh-34).
        // .navigationBar placement is unavailable on macOS.
        #if !os(macOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .sheet(isPresented: $showSignIn) { SignInView(mode: signInMode) }
        .sheet(item: $parentalControlsSheetMode, onDismiss: handleParentalSheetDismiss) { mode in
            ParentalControlsSheet(mode: mode)
        }
        .alert(item: $pendingResetSection) { section in
            Alert(
                title: Text("Reset \(section.title) Settings?"),
                message: Text("This restores only the settings in this section to their defaults."),
                primaryButton: .destructive(Text("Reset")) {
                    if let resetSection = section.resetSection {
                        store.resetSection(resetSection)
                    }
                },
                secondaryButton: .cancel()
            )
        }
    }

    private var searchSection: some View {
        Section {
            HStack(spacing: DesignTokens.Spacing.sm) {
                Image(systemName: AppSymbol.search)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Search settings", text: $searchText)
                    .accessibilityIdentifier(AccessibilityID.Settings.searchField)
                    #if os(iOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                    #endif
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: AppSymbol.xmarkCircle)
                            .frame(
                                minWidth: DesignTokens.Layout.minTapTarget,
                                minHeight: DesignTokens.Layout.minTapTarget
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Clear search")
                    .accessibilityIdentifier(AccessibilityID.Settings.searchClearButton)
                }
            }
        }
    }

    private func requestReset(_ section: SettingsFormSection) {
        pendingResetSection = section
    }

    private func handleParentalSheetDismiss() {
        if pendingEnableAppLock {
            if store.settings.settingsPINHash != nil {
                store.settings.appLockEnabled = true
            }
            pendingEnableAppLock = false
        }
    }
}

// MARK: - SectionsSettingsView

/// Lets the user configure which sections appear in the sidebar / tab bar.
/// Mirrors Android's `MainUIData` section ordering/enabling UI.
struct SectionsSettingsView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.appTheme) private var theme

    private let allSections = BrowseSection.allSections

    /// #156: visible sections in the user's own order (drag-to-reorder below), each
    /// resolved back to its `BrowseSection` for a title/icon.
    private var visibleSections: [BrowseSection] {
        store.settings.enabledSections.compactMap { type in allSections.first { $0.type == type } }
    }

    private var hiddenSections: [BrowseSection] {
        allSections.filter { !store.settings.enabledSections.contains($0.type) }
    }

    var body: some View {
        @Bindable var store = store
        List {
            Section {
                ForEach(visibleSections) { section in
                    HStack {
                        Text(section.title)
                        Spacer()
                        Button {
                            // Don't allow disabling the last section.
                            guard store.settings.enabledSections.count > 1 else { return }
                            store.settings.enabledSections.removeAll { $0 == section.type }
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .foregroundStyle(theme.error)
                                .frame(
                                    minWidth: DesignTokens.Layout.minTapTarget,
                                    minHeight: DesignTokens.Layout.minTapTarget
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(store.settings.enabledSections.count <= 1)
                        .accessibilityLabel("Hide \(section.title)")
                    }
                }
                .onMove { offsets, destination in
                    store.settings.enabledSections.move(fromOffsets: offsets, toOffset: destination)
                }
            } header: {
                Text("Visible — drag to reorder")
            }

            if !hiddenSections.isEmpty {
                Section("Hidden") {
                    ForEach(hiddenSections) { section in
                        Button {
                            // Append to the end of the user's current order, rather than
                            // recomputing from canonical order, so re-enabling a section
                            // doesn't discard any reordering already done above.
                            store.settings.enabledSections.append(section.type)
                        } label: {
                            HStack {
                                Text(section.title).foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "plus.circle.fill").foregroundStyle(theme.success)
                                    .accessibilityHidden(true)
                            }
                            .frame(minHeight: DesignTokens.Layout.minTapTarget)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Show \(section.title)")
                    }
                }
            }
        }
        .navigationTitle("Visible Sections")
        #if os(iOS)
        .toolbar(.visible, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

// MARK: - SponsorBlockExcludedChannelsView

/// Lists channels excluded from SponsorBlock processing.
/// Channels can be added from ChannelView and removed here via swipe-to-delete.
struct SponsorBlockExcludedChannelsView: View {
    @Environment(SettingsStore.self) private var store

    var body: some View {
        @Bindable var store = store
        let sortedChannels = store.settings.sponsorBlockExcludedChannels
            .sorted { $0.value.localizedCompare($1.value) == .orderedAscending }
        return List {
            if sortedChannels.isEmpty {
                ContentUnavailableView(
                    "No Excluded Channels",
                    systemImage: "person.crop.circle.badge.minus",
                    description: Text(
                        "Open a channel and tap \u{201C}Exclude from SponsorBlock\u{201D} to add it here.")
                )
            } else {
                ForEach(sortedChannels, id: \.key) { _, title in
                    Text(title)
                }
                .onDelete { indices in
                    let ids = indices.map { sortedChannels[$0].key }
                    ids.forEach { store.settings.sponsorBlockExcludedChannels.removeValue(forKey: $0) }
                }
            }
        }
        .navigationTitle("Excluded Channels")
        #if os(iOS)
        .toolbar(.visible, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            EditButton()
        }
        #endif
    }
}
