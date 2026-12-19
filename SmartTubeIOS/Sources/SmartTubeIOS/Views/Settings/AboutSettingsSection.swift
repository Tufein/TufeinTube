import SmartTubeIOSCore
import SwiftUI

#if !os(tvOS)
import UniformTypeIdentifiers
#endif

// MARK: - AboutSettingsSection

struct AboutSettingsSection: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.appTheme) private var theme
    @Environment(\.openURL) private var openURL
    let filter: SettingsSearchFilter
    let onReset: () -> Void

    private let section = SettingsFormSection.about

    private enum ActiveAlert: Identifiable {
        case resetAll
        case transfer(title: String, message: String)

        var id: String {
            switch self {
            case .resetAll: return "resetAll"
            case .transfer(let title, _): return "transfer-\(title)"
            }
        }
    }

    @State private var reportSent = false
    @State private var activeAlert: ActiveAlert?
    // W12 update check: owned by this view only — no caching beyond this
    // state, no background check, no launch prompt. Check runs on demand.
    @State private var updateChecker = UpdateChecker()
    #if os(tvOS)
    @State private var showGithubQR = false
    @State private var showReleaseQR = false
    #endif
    #if !os(tvOS)
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var showHistoryImporter = false
    @State private var exportDocument: SettingsExportDocument?
    #endif

    var body: some View {
        @Bindable var store = store
        Section {
            brandingRows
            infoRows
            updateRows
            transferRows
            analyticsRows
            supportRows
            resetRows
        } header: {
            Text(section.title)
        }
        .alert(item: $activeAlert) { item in
            switch item {
            case .resetAll:
                return Alert(
                    title: Text("Reset All Settings?"),
                    message: Text("This restores every setting to its default value."),
                    primaryButton: .destructive(Text("Reset All")) { store.reset() },
                    secondaryButton: .cancel()
                )
            case .transfer(let title, let message):
                return Alert(
                    title: Text(title),
                    message: Text(message),
                    dismissButton: .default(Text("OK"))
                )
            }
        }
        #if os(tvOS)
        .sheet(isPresented: $showGithubQR) {
            GitHubQRView()
        }
        .sheet(isPresented: $showReleaseQR) {
            if case .updateAvailable(_, let url) = updateChecker.state {
                UpdateReleaseQRView(url: url)
            }
        }
        #endif
        #if !os(tvOS)
        .fileExporter(
            isPresented: $showExporter,
            document: exportDocument,
            contentType: .json,
            defaultFilename: "TufeinTube-Settings"
        ) { result in
            handleExportResult(result)
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.json]
        ) { result in
            handleImportResult(result)
        }
        .fileImporter(
            isPresented: $showHistoryImporter,
            allowedContentTypes: [.json]
        ) { result in
            handleHistoryImportResult(result)
        }
        #endif
    }

    private var brandingRows: some View {
        Group {
            if filter.includes(section, row: "Version") || !filter.isActive {
                HStack {
                    Image(systemName: "play.rectangle.fill")
                        .foregroundStyle(DesignTokens.Brand.playCapsuleGradientStart)
                        .accessibilityHidden(true)
                    Text("TufeinTube").font(DesignTokens.Typography.headline)
                    Spacer()
                    Text("Native YouTube client").font(DesignTokens.Typography.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("TufeinTube, native YouTube client")
            }
        }
    }

    private var infoRows: some View {
        @Bindable var store = store
        return Group {
            if filter.includes(section, row: "Version") {
                LabeledContent("Version", value: DiagnosticsService.appVersion)
            }
            if filter.includes(section, row: "License") {
                LabeledContent("License", value: "GPL-3.0")
            }
            if filter.includes(section, row: "Diagnostics") {
                NavigationLink("Diagnostics") {
                    DiagnosticsView()
                }
                .accessibilityIdentifier(AccessibilityID.Settings.diagnosticsLink)
            }
            if filter.includes(section, row: "Privacy Policy") {
                NavigationLink("Privacy Policy") {
                    PrivacyPolicyView()
                }
                .accessibilityIdentifier(AccessibilityID.Settings.privacyPolicyLink)
            }
            if filter.includes(section, row: "Replay Onboarding") {
                Button("Replay Onboarding") {
                    store.settings.hasCompletedOnboarding = false
                }
                .accessibilityIdentifier(AccessibilityID.Settings.replayOnboardingButton)
            }
        }
    }

    // W12 update check. Accessibility literals below are flagged for
    // AccessibilityID registration on integration, and "Check for Updates"
    // must be added to SettingsFormSection.about.rows (SettingsSection.swift)
    // so full-label settings search can surface this section — both files are
    // outside this task's ownership.
    @ViewBuilder
    private var updateRows: some View {
        if filter.includes(section, row: "Check for Updates") {
            Button {
                Task { await updateChecker.check() }
            } label: {
                Label("Check for Updates", systemImage: "arrow.down.circle")
            }
            .disabled(updateChecker.isChecking)
            // Literal flagged for AccessibilityID registration on integration.
            .accessibilityIdentifier(AccessibilityID.Settings.checkForUpdatesButton)

            switch updateChecker.state {
            case .idle:
                EmptyView()
            case .checking:
                HStack(spacing: DesignTokens.Spacing.sm) {
                    ProgressView()
                    Text("Checking for updates…")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                }
            case .upToDate:
                Text("TufeinTube is up to date (\(updateChecker.currentVersion)).")
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(.secondary)
            case .updateAvailable(let version, let url):
                Text("TufeinTube \(version) is available.")
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(.secondary)
                Button {
                    openRelease(url)
                } label: {
                    Label("Open Release", systemImage: "arrow.up.forward.square")
                }
                // Literal flagged for AccessibilityID registration on integration.
                .accessibilityIdentifier(AccessibilityID.Settings.openReleaseButton)
                Text("TufeinTube is sideloaded, so the update is installed manually from the release page.")
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(.secondary)
            case .failed(let message):
                Text(message)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(theme.error)
                Button {
                    Task { await updateChecker.check() }
                } label: {
                    Label("Try Again", systemImage: "arrow.clockwise")
                }
                // Literal flagged for AccessibilityID registration on integration.
                .accessibilityIdentifier(AccessibilityID.Settings.retryUpdateCheckButton)
            }
        }
    }

    /// Opens the release page: `openURL` on iOS/macOS (the About file's
    /// `Link` destinations are browser-opened there too); tvOS has no
    /// browser, so it shows the release URL as a QR code, mirroring the
    /// tvOS GitHub row above.
    private func openRelease(_ url: URL) {
        #if os(tvOS)
        showReleaseQR = true
        #else
        openURL(url)
        #endif
    }

    @ViewBuilder
    private var transferRows: some View {
        #if !os(tvOS)
        if filter.includes(section, row: "Export Settings") {
            Button("Export Settings") { prepareExport() }
                .accessibilityIdentifier(AccessibilityID.Settings.exportSettingsButton)
        }
        if filter.includes(section, row: "Import Settings") {
            Button("Import Settings...") { showImporter = true }
                .accessibilityIdentifier(AccessibilityID.Settings.importSettingsButton)
        }
        if filter.includes(section, row: "Import Watch History") {
            Button("Import Watch History...") { showHistoryImporter = true }
                // Literal flagged for AccessibilityID registration on integration
                // (mirrors the W11 DiagnosticsView export literals).
                .accessibilityIdentifier("settings.importWatchHistoryButton")
        }
        #endif
    }

    private var analyticsRows: some View {
        @Bindable var store = store
        return Group {
            if filter.includes(section, row: "Disable Analytics & Crash Reporting") {
                Toggle("Disable Analytics & Crash Reporting", isOn: $store.settings.disableAnalytics)
                    .accessibilityIdentifier(AccessibilityID.Settings.disableAnalyticsToggle)
                Text("Restart the app for this to take effect.")
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var supportRows: some View {
        Group {
            #if os(tvOS)
            if filter.includes(section, row: "TufeinTube on GitHub") {
                Button {
                    showGithubQR = true
                } label: {
                    Label("View on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                }
            }
            #else
            if filter.includes(section, row: "TufeinTube on GitHub"),
                let githubURL = URL(string: "https://github.com/Tufein/TufeinTube")
            {
                Link(destination: githubURL) {
                    Label("TufeinTube on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                }
            }
            if filter.includes(section, row: "SmartTubeIOS (upstream)"),
                let upstreamURL = URL(string: "https://github.com/milika/SmartTubeIOS")
            {
                Link(destination: upstreamURL) {
                    Label("SmartTubeIOS (upstream)", systemImage: "arrow.up.forward.square")
                }
            }
            #endif
            if filter.includes(section, row: "Version") || !filter.isActive {
                Text("Based on SmartTubeIOS by milika · SponsorBlock data by sponsor.ajay.app")
                    .font(DesignTokens.Typography.caption).foregroundStyle(.secondary)
            }
            if filter.includes(section, row: "Send Diagnostic Report") {
                Button {
                    CrashlyticsLogger.sendDiagnosticReport()
                    reportSent = true
                } label: {
                    if reportSent {
                        Label("Report Sent", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(theme.success)
                    } else {
                        Label("Send Diagnostic Report", systemImage: "ladybug")
                    }
                }
                .disabled(reportSent || store.settings.disableAnalytics)
                .accessibilityIdentifier(AccessibilityID.Settings.sendDiagnosticReportButton)
            }
        }
    }

    @ViewBuilder
    private var resetRows: some View {
        if filter.includes(section, row: "Reset All Settings") {
            Button("Reset All Settings", role: .destructive) {
                activeAlert = .resetAll
            }
            .accessibilityIdentifier(AccessibilityID.Settings.resetAllButton)
        }
        SettingsResetButton(section: .about, action: onReset)
    }

    #if !os(tvOS)
    private func prepareExport() {
        do {
            let data = try store.exportSettingsData()
            exportDocument = SettingsExportDocument(data: data)
            showExporter = true
        } catch {
            activeAlert = .transfer(title: "Export Failed", message: error.localizedDescription)
        }
    }

    private func handleExportResult(_ result: Result<URL, Error>) {
        switch result {
        case .success:
            activeAlert = .transfer(
                title: "Settings Exported",
                message: "Your settings backup was saved. The parental-control PIN was not included."
            )
        case .failure(let error):
            activeAlert = .transfer(title: "Export Failed", message: error.localizedDescription)
        }
    }

    private func handleImportResult(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let didStart = url.startAccessingSecurityScopedResource()
            defer {
                if didStart { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try Data(contentsOf: url)
                try store.importSettingsData(data)
                activeAlert = .transfer(
                    title: "Settings Imported",
                    message: "Your settings were restored. Your PIN and app lock were kept unchanged."
                )
            } catch {
                activeAlert = .transfer(title: "Import Failed", message: error.localizedDescription)
            }
        case .failure(let error):
            if (error as? CocoaError)?.code == .userCancelled { return }
            activeAlert = .transfer(title: "Import Failed", message: error.localizedDescription)
        }
    }

    /// Imports a Google Takeout `watch-history.json` into the local watch
    /// history via the DiagnosticsService bridge (parse-fully-before-mutate,
    /// so a bad file leaves history unchanged). Runs even while history
    /// recording is suppressed — the result message says so.
    private func handleHistoryImportResult(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let didStart = url.startAccessingSecurityScopedResource()
            defer {
                if didStart { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try Data(contentsOf: url)
                let importResult = try DiagnosticsService()
                    .importWatchHistory(data: data, settings: store.settings)
                activeAlert = .transfer(
                    title: "Watch History Imported",
                    message: historyImportMessage(importResult))
            } catch {
                activeAlert = .transfer(title: "Import Failed", message: error.localizedDescription)
            }
        case .failure(let error):
            if (error as? CocoaError)?.code == .userCancelled { return }
            activeAlert = .transfer(title: "Import Failed", message: error.localizedDescription)
        }
    }

    private func historyImportMessage(_ result: LocalWatchHistoryStore.ImportResult) -> String {
        func counted(_ count: Int, _ singular: String, _ plural: String) -> String {
            "\(count) \(count == 1 ? singular : plural)"
        }
        var message =
            "Imported \(counted(result.imported, "video", "videos")) into your local watch history."
        if result.skippedDuplicates > 0 {
            message +=
                " Skipped \(counted(result.skippedDuplicates, "duplicate", "duplicates"))."
        }
        if result.skippedInvalid > 0 {
            message += " Skipped \(counted(result.skippedInvalid, "invalid entry", "invalid entries"))."
        }
        if result.historyRecordingSuppressed {
            message +=
                " History recording is currently paused or disabled, but this explicit import was still added."
        }
        return message
    }
    #endif
}

// MARK: - SettingsExportDocument

#if !os(tvOS)
struct SettingsExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        data = contents
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
#endif

#if os(tvOS)
// MARK: - GitHubQRView (tvOS)

private struct GitHubQRView: View {
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .largeTitle) private var iconSize: CGFloat = 56

    private let githubURL = "https://github.com/milika/SmartTubeIOS"

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.85).ignoresSafeArea()

            VStack(spacing: DesignTokens.Spacing.xxl) {
                VStack(spacing: DesignTokens.Spacing.md) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: iconSize))
                        .foregroundStyle(DesignTokens.Overlay.onMediaText)
                        .accessibilityHidden(true)

                    Text("SmartTube on GitHub")
                        .font(.largeTitle).fontWeight(.bold)

                    Text("Scan the QR code with your phone to view the project on GitHub.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                QRCodeView(content: githubURL)
                    .frame(width: 280, height: 280)
                    .padding(DesignTokens.Spacing.lg)
                    .background(.white)
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.large))

                Text(githubURL)
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .padding(60)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Button {
                dismiss()
            } label: {
                Label("Close", systemImage: "xmark")
                    .font(DesignTokens.Typography.headline)
                    .frame(
                        minWidth: DesignTokens.Layout.minTapTarget,
                        minHeight: DesignTokens.Layout.minTapTarget
                    )
                    .contentShape(Rectangle())
            }
            .padding(40)
        }
    }
}

// tvOS has no browser to open the release page in, so "Open Release" shows
// the release URL as a QR code instead (same pattern as GitHubQRView above).
private struct UpdateReleaseQRView: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.opacity(0.85).ignoresSafeArea()

            VStack(spacing: DesignTokens.Spacing.xxl) {
                Text("TufeinTube Update")
                    .font(.largeTitle).fontWeight(.bold)

                Text("Scan the QR code with your phone to open the release page.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                QRCodeView(content: url.absoluteString)
                    .frame(width: 280, height: 280)
                    .padding(DesignTokens.Spacing.lg)
                    .background(.white)
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.large))

                Text(url.absoluteString)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(60)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Button {
                dismiss()
            } label: {
                Label("Close", systemImage: "xmark")
                    .font(DesignTokens.Typography.headline)
                    .frame(
                        minWidth: DesignTokens.Layout.minTapTarget,
                        minHeight: DesignTokens.Layout.minTapTarget
                    )
                    .contentShape(Rectangle())
            }
            .padding(40)
        }
    }
}
#endif
