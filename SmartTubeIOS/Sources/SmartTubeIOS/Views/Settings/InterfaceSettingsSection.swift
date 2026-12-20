import Foundation
import SmartTubeIOSCore
import SwiftUI

// MARK: - InterfaceSettingsSection

struct InterfaceSettingsSection: View {
    @Environment(SettingsStore.self) private var store
    let filter: SettingsSearchFilter
    let onReset: () -> Void

    private let section = SettingsFormSection.interface

    private enum ThumbnailStyle: Hashable {
        case standard, highResolution, compact
    }

    /// UI-only view over the two independent `compactThumbnails` / `highResThumbnails` flags.
    private var thumbnailStyle: Binding<ThumbnailStyle> {
        Binding(
            get: {
                if store.settings.compactThumbnails { return .compact }
                return store.settings.highResThumbnails ? .highResolution : .standard
            },
            set: { style in
                store.settings.compactThumbnails = style == .compact
                store.settings.highResThumbnails = style == .highResolution
            }
        )
    }

    var body: some View {
        Section {
            appearanceRows
            feedRows
            watchedRows
            systemRows
            SettingsResetButton(section: .interface, action: onReset)
        } header: {
            Text(LocalizedStringKey(section.title), bundle: .module)
        } footer: {
            Text(
                "OLED turns backgrounds pure black. Density controls spacing in video grids.",
                bundle: .module)
        }
    }

    private var appearanceRows: some View {
        @Bindable var store = store
        return Group {
            if filter.includes(section, row: "Theme") {
                Picker("Theme", selection: $store.settings.themeName) {
                    ForEach(AppSettings.ThemeName.allCases, id: \.self) { theme in
                        Text(LocalizedStringKey(theme.rawValue), bundle: .module).tag(theme)
                    }
                }
                .accessibilityIdentifier(AccessibilityID.Settings.themeRow)
            }
            #if os(iOS)
            if filter.includes(section, row: "App Icon") {
                AppIconSettingsRow()
            }
            #endif
            if filter.includes(section, row: "Accent Color") {
                Picker("Accent Color", selection: $store.settings.accentColor) {
                    ForEach(AppSettings.AccentColorChoice.allCases, id: \.self) { choice in
                        Label {
                            Text(choice.displayName)
                        } icon: {
                            choice.swatch
                        }
                        .tag(choice)
                    }
                }
                .accessibilityIdentifier(AccessibilityID.Settings.accentColorPicker)
            }
            if filter.includes(section, row: "Thumbnails") {
                Picker("Thumbnails", selection: thumbnailStyle) {
                    Text("Standard").tag(ThumbnailStyle.standard)
                    Text("High Resolution").tag(ThumbnailStyle.highResolution)
                    Text("Compact").tag(ThumbnailStyle.compact)
                }
                .accessibilityIdentifier(AccessibilityID.Settings.thumbnailStylePicker)
            }
            #if !os(tvOS)
            if filter.includes(section, row: "Columns (Portrait)") {
                Picker("Columns (Portrait)", selection: $store.settings.gridColumnsPortrait) {
                    ForEach(AppSettings.availableGridColumnCounts, id: \.self) { count in
                        Text("\(count)").tag(count)
                    }
                }
                .disabled(store.settings.compactThumbnails)
                .accessibilityIdentifier(AccessibilityID.Settings.gridColumnsPortraitPicker)
            }
            if filter.includes(section, row: "Columns (Landscape)") {
                Picker("Columns (Landscape)", selection: $store.settings.gridColumnsLandscape) {
                    ForEach(AppSettings.availableGridColumnCounts, id: \.self) { count in
                        Text("\(count)").tag(count)
                    }
                }
                .disabled(store.settings.compactThumbnails)
                .accessibilityIdentifier(AccessibilityID.Settings.gridColumnsLandscapePicker)
            }
            #endif
            if filter.includes(section, row: "Density") {
                Picker("Density", selection: $store.settings.density) {
                    Text("Comfortable").tag(AppSettings.UIDensity.comfortable)
                    Text("Compact").tag(AppSettings.UIDensity.compact)
                }
                .accessibilityIdentifier(AccessibilityID.Settings.densityPicker)
            }
        }
    }

    private var feedRows: some View {
        @Bindable var store = store
        return Group {
            if filter.includes(section, row: "Focus Mode") {
                Picker("Focus Mode", selection: $store.settings.feedFocusMode) {
                    Text("All").tag(AppSettings.FeedFocusMode.all)
                    Text("No Shorts").tag(AppSettings.FeedFocusMode.noShorts)
                    Text("No Live").tag(AppSettings.FeedFocusMode.noLive)
                    Text("Calm").tag(AppSettings.FeedFocusMode.calm)
                }
                // No dedicated AccessibilityID.Settings constant exists for
                // this picker yet; use the literal in the established
                // "settings.<name>Picker" form until one is registered.
                // swiftlint:disable:next raw_accessibility_identifier
                .accessibilityIdentifier("settings.feedFocusModePicker")
                .onChange(of: store.settings.feedFocusMode) { _, newMode in
                    // SettingsStore has already persisted the new value
                    // (didSet save); notify open Home/Subscriptions feeds
                    // so they reload under the new mode immediately.
                    NotificationCenter.default.post(
                        name: .feedFocusModeDidChange,
                        object: nil,
                        userInfo: ["feedFocusMode": newMode.rawValue])
                }
            }
            if filter.includes(section, row: "Show Continue Watching Shelf") {
                Toggle("Show Continue Watching Shelf", isOn: $store.settings.showContinueWatchingShelf)
                    .accessibilityIdentifier(AccessibilityID.Settings.showContinueWatchingShelfToggle)
            }
            if filter.includes(section, row: "Hide Shorts") {
                Toggle("Hide Shorts", isOn: $store.settings.hideShorts)
                    .accessibilityIdentifier(AccessibilityID.Settings.hideShortsToggle)
            }
            if filter.includes(section, row: "Hide Shorts Row") {
                Toggle("Hide Shorts Row", isOn: $store.settings.hideShortsRow)
                    .accessibilityIdentifier(AccessibilityID.Settings.hideShortsRowToggle)
            }
            if filter.includes(section, row: "Hide Live Shorts") {
                Toggle("Hide Live Shorts", isOn: $store.settings.hideLiveShorts)
                    .accessibilityIdentifier(AccessibilityID.Settings.hideLiveShortsToggle)
            }
            if filter.includes(section, row: "Hide Video Premieres") {
                Toggle("Hide Video Premieres", isOn: $store.settings.hideVideoPremieres)
                    .accessibilityIdentifier(AccessibilityID.Settings.hideVideoPremieresToggle)
            }
            if filter.includes(section, row: "Per-Device Recommendations") {
                Toggle("Per-Device Recommendations", isOn: $store.settings.perDeviceRecommendationsEnabled)
                    .accessibilityIdentifier(AccessibilityID.Settings.perDeviceRecommendationsToggle)
            }
        }
    }

    private var watchedRows: some View {
        @Bindable var store = store
        return Group {
            if filter.includes(section, row: "Hide Watched Videos") {
                Toggle("Hide Watched Videos", isOn: $store.settings.hideWatchedVideos)
                    .accessibilityIdentifier(AccessibilityID.Settings.hideWatchedVideosToggle)
            }
            if store.settings.hideWatchedVideos && filter.includes(section, row: "Watched threshold") {
                #if os(tvOS)
                Picker("Watched threshold", selection: $store.settings.hideWatchedThreshold) {
                    ForEach(Array(stride(from: 50, through: 100, by: 5)), id: \.self) { percent in
                        Text("\(percent)%").tag(Double(percent) / 100)
                    }
                }
                .accessibilityIdentifier(AccessibilityID.Settings.hideWatchedThresholdStepper)
                #else
                Stepper(
                    "Watched threshold: \(Int(store.settings.hideWatchedThreshold * 100))%",
                    value: $store.settings.hideWatchedThreshold, in: 0.5...1.0, step: 0.05
                )
                .accessibilityIdentifier(AccessibilityID.Settings.hideWatchedThresholdStepper)
                #endif
            }
            if filter.includes(section, row: "Hide Most Relevant section") {
                Toggle("Hide Most Relevant section", isOn: $store.settings.hideMostRelevantSection)
                    .accessibilityIdentifier(AccessibilityID.Settings.hideMostRelevantSectionToggle)
            }
        }
    }

    @ViewBuilder
    private var systemRows: some View {
        @Bindable var store = store
        #if os(iOS)
        if #available(iOS 26.0, *) {
            if filter.includes(section, row: "Disable Liquid Glass") {
                Toggle("Disable Liquid Glass", isOn: $store.settings.disableLiquidGlass)
                    .accessibilityIdentifier(AccessibilityID.Settings.disableLiquidGlassToggle)
            }
        }
        #endif
        if filter.includes(section, row: "Visible Sections") {
            NavigationLink("Visible Sections") {
                SectionsSettingsView()
                    .environment(store)
            }
            .accessibilityIdentifier(AccessibilityID.Settings.visibleSectionsLink)
        }
    }
}

#if os(iOS)
// MARK: - AppIconSettingsRow
//
// Alternate icons require matching Info.plist/asset-catalog entries. Current builds
// don't ship alternate icon sets, so the picker stays disabled with an explanation.

private struct AppIconSettingsRow: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.appTheme) private var theme
    @State private var controller = AlternateAppIconController()

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            Picker("App Icon", selection: appIconSelection) {
                ForEach(AlternateAppIconOption.allCases) { option in
                    Text(option.titleKey, bundle: .module).tag(option.iconName)
                }
            }
            .disabled(!controller.supportsAlternateIcons || controller.isUpdating)
            .accessibilityIdentifier(AccessibilityID.Settings.appIconPicker)

            if !controller.supportsAlternateIcons {
                Text("Alternate app icons aren't available in this build.", bundle: .module)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AccessibilityID.Settings.appIconUnavailableNote)
            } else if let message = controller.lastErrorMessage {
                Text(message)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(theme.error)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task {
            controller.refresh()
        }
    }

    private var appIconSelection: Binding<String?> {
        Binding(
            // W16: normalize legacy persisted names (e.g. a pre-2.3.2 Midnight
            // alternate now resolves to the built-in default) so the picker
            // always has a matching tag.
            get: { AlternateAppIconOption.normalizedIconName(store.settings.appIconName) },
            set: { newValue in
                store.settings.appIconName = newValue
                Task { await controller.select(iconName: newValue) }
            }
        )
    }
}
#endif
