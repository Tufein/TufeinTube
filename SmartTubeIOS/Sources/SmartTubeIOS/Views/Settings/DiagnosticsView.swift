import SmartTubeIOSCore
import SwiftUI

#if !os(tvOS)
import UniformTypeIdentifiers
#endif

// MARK: - DiagnosticsView

struct DiagnosticsView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.appTheme) private var theme
    @State private var service = DiagnosticsService()

    // W11/W12 integrator: AccessibilityID.swift is owned by another wave agent;
    // move these literals into AccessibilityID.Diagnostics on integration.
    private static let exportHistoryJSONButtonID = "settings.diagnostics.exportHistoryJSONButton"
    private static let exportHistoryCSVButtonID = "settings.diagnostics.exportHistoryCSVButton"
    private static let exportBackupButtonID = "settings.diagnostics.exportBackupButton"
    private static let restoreBackupButtonID = "settings.diagnostics.restoreBackupButton"

    #if !os(tvOS)
    @State private var showHistoryExporter = false
    @State private var historyExportDocument: WatchHistoryExportDocument?
    @State private var historyExportContentType: UTType = .json
    @State private var historyExportFilename = WatchHistoryExportFormat.json.defaultFilename
    @State private var historyExportError: String?
    @State private var showBackupExporter = false
    @State private var backupExportDocument: BackupExportDocument?
    @State private var showBackupImporter = false
    @State private var isBackupBusy = false
    @State private var pendingBackup: BackupParsedArchive?
    @State private var backupAlert: BackupAlert?
    #endif

    private var historyEntries: [LocalWatchHistoryEntry] {
        LocalWatchHistoryStore.shared.entries
    }

    #if !os(tvOS)
    private enum BackupAlert: Identifiable {
        case restorePreview
        case info(title: String, message: String)

        var id: String {
            switch self {
            case .restorePreview:
                return "backup.restorePreview"
            case .info(let title, _):
                return "backup.info.\(title)"
            }
        }
    }
    #endif

    private var reportInputKey: String {
        "\(service.reportRevision)|\(store.settings.disableAnalytics)|\(store.settings.themeName.rawValue)|\(store.settings.appLockEnabled)"
    }

    var body: some View {
        @Bindable var store = store
        Form {
            Section("App") {
                LabeledContent("Version", value: DiagnosticsService.appVersion)
                LabeledContent("OS", value: ProcessInfo.processInfo.operatingSystemVersionString)
                LabeledContent("Analytics", value: store.settings.disableAnalytics ? "Disabled" : "Enabled")
                LabeledContent("Report ID", value: CrashlyticsLogger.sessionReportID)
            }

            Section {
                Text(service.logText)
                    .font(DesignTokens.Typography.caption.monospaced())
                    #if !os(tvOS)
                .textSelection(.enabled)
                    #endif
                    .accessibilityIdentifier(AccessibilityID.Diagnostics.logsText)
                Button("Refresh Logs") {
                    service.refresh()
                }
                .accessibilityIdentifier(AccessibilityID.Diagnostics.refreshButton)
                if let errorMessage = service.errorMessage {
                    Text(errorMessage)
                        .font(DesignTokens.Typography.footnote)
                        .foregroundStyle(theme.error)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("Recent Logs")
            } footer: {
                Text(
                    "Tokens, passwords, PINs, cookies and authorization headers are redacted before logs are shown or shared."
                )
            }

            Section {
                LabeledContent(
                    "Memory Footprint",
                    value: DiagnosticsReportBuilder.formatMemory(service.memoryFootprintBytes))
                if service.performanceSummaryLines.isEmpty {
                    Text("Preparing performance summary…")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(service.performanceSummaryLines, id: \.self) { line in
                        Text(line)
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let cacheSummary = service.cacheSummary {
                    ForEach(cacheSummary.summaryLines(), id: \.self) { line in
                        Text(line)
                            .font(DesignTokens.Typography.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Performance & Caches")
            } footer: {
                Text("Durations and cache counters only — no video IDs, URLs or account data.")
            }

            Section {
                if service.performanceBudgets.isEmpty {
                    Text("Preparing performance budgets…")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(service.performanceBudgets) { result in
                        PerformanceBudgetRow(result: result)
                    }
                }
            } header: {
                Text("Performance Budgets")
            } footer: {
                Text(
                    "Evaluated from durations and cache counters recorded on this device. \u{201C}No data\u{201D} means the budget has not been measured yet — it is not a failure."
                )
            }

            #if !os(tvOS)
            Section {
                if service.reportText.isEmpty {
                    ProgressView()
                } else {
                    ShareLink(item: service.reportText) {
                        Label("Share Diagnostics", systemImage: AppSymbol.share)
                    }
                    .accessibilityIdentifier(AccessibilityID.Diagnostics.shareButton)
                }
            } footer: {
                Text(
                    "The report includes app/OS version, analytics state, memory footprint, performance/cache counters and the redacted log excerpt."
                )
            }
            #endif

            #if !os(tvOS)
            Section {
                if historyEntries.isEmpty {
                    Text("No local watch history to export yet.")
                        .font(DesignTokens.Typography.footnote)
                        .foregroundStyle(.secondary)
                }
                Button {
                    prepareHistoryExport(format: .json)
                } label: {
                    Label("Export Watch History as JSON", systemImage: AppSymbol.download)
                }
                .disabled(historyEntries.isEmpty)
                .accessibilityLabel(
                    historyEntries.isEmpty
                        ? "Export Watch History as JSON, unavailable because there is no local watch history"
                        : "Export Watch History as JSON"
                )
                .accessibilityIdentifier(Self.exportHistoryJSONButtonID)
                Button {
                    prepareHistoryExport(format: .csv)
                } label: {
                    Label("Export Watch History as CSV", systemImage: AppSymbol.download)
                }
                .disabled(historyEntries.isEmpty)
                .accessibilityLabel(
                    historyEntries.isEmpty
                        ? "Export Watch History as CSV, unavailable because there is no local watch history"
                        : "Export Watch History as CSV"
                )
                .accessibilityIdentifier(Self.exportHistoryCSVButtonID)
                if let historyExportError {
                    Text(historyExportError)
                        .font(DesignTokens.Typography.footnote)
                        .foregroundStyle(theme.error)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("Export Watch History")
            } footer: {
                Text(
                    "Exports only the watch history stored on this device (titles, channels and watch dates). Your YouTube account/server history is not included. Nothing is exported until you tap a format above."
                )
            }
            #endif

            #if !os(tvOS)
            Section {
                Button {
                    prepareBackupExport()
                } label: {
                    Label("Export Backup...", systemImage: AppSymbol.download)
                }
                .disabled(isBackupBusy)
                .accessibilityIdentifier(Self.exportBackupButtonID)
                Button {
                    showBackupImporter = true
                } label: {
                    Label("Restore Backup...", systemImage: AppSymbol.arrowClockwise)
                }
                .disabled(isBackupBusy)
                .accessibilityIdentifier(Self.restoreBackupButtonID)
                if isBackupBusy {
                    HStack(spacing: DesignTokens.Spacing.sm) {
                        ProgressView()
                        Text("Working…")
                            .font(DesignTokens.Typography.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Backup & Restore")
            } footer: {
                Text(
                    "One zip with settings (your PIN is never included), local watch history, local subscriptions plus account-subscription IDs, the queue and the download index. Restoring merges history and subscriptions, and replaces settings and queue only after you confirm the preview. Downloaded media files themselves are not included."
                )
            }
            #endif

            Section {
                Button("Clear Caches", role: .destructive) {
                    Task { await service.clearCaches() }
                }
                .accessibilityIdentifier(AccessibilityID.Diagnostics.clearCachesButton)
                if let cacheStatus = service.cacheStatus {
                    Text(cacheStatus)
                        .font(DesignTokens.Typography.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Caches")
            } footer: {
                Text(
                    "Clears video/preload caches (memory + disk), thumbnails, HLS manifests, Return YouTube Dislike votes and SponsorBlock/DeArrow data."
                )
            }
        }
        .accessibilityIdentifier(AccessibilityID.Diagnostics.view)
        #if !os(tvOS)
        .fileExporter(
            isPresented: $showHistoryExporter,
            document: historyExportDocument,
            contentType: historyExportContentType,
            defaultFilename: historyExportFilename
        ) { result in
            handleHistoryExportResult(result)
        }
        .fileExporter(
            isPresented: $showBackupExporter,
            document: backupExportDocument,
            contentType: .tufeinTubeBackup,
            defaultFilename: BackupService.defaultFilename
        ) { result in
            handleBackupExportResult(result)
        }
        .fileImporter(
            isPresented: $showBackupImporter,
            allowedContentTypes: [.tufeinTubeBackup]
        ) { result in
            handleBackupImportResult(result)
        }
        .alert(item: $backupAlert) { alert in
            switch alert {
            case .restorePreview:
                return Alert(
                    title: Text("Restore Backup?"),
                    message: Text(pendingBackup?.preview.summaryText ?? ""),
                    primaryButton: .destructive(Text("Restore")) {
                        performBackupRestore()
                    },
                    secondaryButton: .cancel(Text("Cancel")) {
                        pendingBackup = nil
                    })
            case .info(let title, let message):
                return Alert(
                    title: Text(title),
                    message: Text(message),
                    dismissButton: .default(Text("OK")))
            }
        }
        #endif
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .navigationTitle("Diagnostics")
        #if os(iOS)
        .toolbar(.visible, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task {
            if service.logText.isEmpty {
                service.refresh()
            }
        }
        .task(id: reportInputKey) {
            await service.prepareReport(settings: store.settings)
        }
    }

    #if !os(tvOS)
    // Privacy (W11): the export payload is built only here, on the explicit
    // export-button tap, from the current local-history snapshot. No
    // analytics event is emitted.
    private func prepareHistoryExport(format: WatchHistoryExportFormat) {
        historyExportError = nil
        do {
            let data = try service.watchHistoryExportData(format: format)
            historyExportDocument = WatchHistoryExportDocument(data: data)
            historyExportContentType = format.contentType
            historyExportFilename = format.defaultFilename
            showHistoryExporter = true
        } catch {
            historyExportError = error.localizedDescription
        }
    }

    private func handleHistoryExportResult(_ result: Result<URL, Error>) {
        if case .failure(let error) = result,
            (error as? CocoaError)?.code != .userCancelled
        {
            historyExportError = error.localizedDescription
        }
    }

    // MARK: Backup & Restore (W12)
    //
    // The archive is built only on the explicit export tap and parsed +
    // validated fully on import; nothing is restored until the user
    // confirms the preview alert. Invalid files leave every store untouched.

    private func prepareBackupExport() {
        isBackupBusy = true
        Task { @MainActor in
            do {
                let data = try await BackupService.makeArchiveData(
                    settingsStore: store,
                    historyStore: LocalWatchHistoryStore.shared,
                    subscriptionStore: LocalSubscriptionStore.shared,
                    queueStore: CurrentQueueStore.shared,
                    appVersion: DiagnosticsService.appVersion)
                backupExportDocument = BackupExportDocument(data: data)
                isBackupBusy = false
                showBackupExporter = true
            } catch {
                isBackupBusy = false
                backupAlert = .info(title: "Backup Failed", message: error.localizedDescription)
            }
        }
    }

    private func handleBackupExportResult(_ result: Result<URL, Error>) {
        switch result {
        case .success:
            backupAlert = .info(
                title: "Backup Exported",
                message: "Your backup was saved. The parental-control PIN was not included.")
        case .failure(let error):
            if (error as? CocoaError)?.code == .userCancelled { return }
            backupAlert = .info(title: "Backup Failed", message: error.localizedDescription)
        }
    }

    private func handleBackupImportResult(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let didStart = url.startAccessingSecurityScopedResource()
            defer {
                if didStart { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try Data(contentsOf: url)
                isBackupBusy = true
                Task { @MainActor in
                    do {
                        let parsed = try await Task.detached(priority: .userInitiated) {
                            try BackupService.parseArchive(data: data)
                        }.value
                        pendingBackup = parsed
                        isBackupBusy = false
                        backupAlert = .restorePreview
                    } catch {
                        isBackupBusy = false
                        backupAlert = .info(
                            title: "Restore Failed", message: error.localizedDescription)
                    }
                }
            } catch {
                backupAlert = .info(title: "Restore Failed", message: error.localizedDescription)
            }
        case .failure(let error):
            if (error as? CocoaError)?.code == .userCancelled { return }
            backupAlert = .info(title: "Restore Failed", message: error.localizedDescription)
        }
    }

    private func performBackupRestore() {
        guard let parsed = pendingBackup else { return }
        isBackupBusy = true
        Task { @MainActor in
            do {
                let result = try await BackupService.restore(
                    parsed,
                    settingsStore: store,
                    historyStore: LocalWatchHistoryStore.shared,
                    subscriptionStore: LocalSubscriptionStore.shared,
                    queueStore: CurrentQueueStore.shared)
                pendingBackup = nil
                isBackupBusy = false
                backupAlert = .info(title: "Backup Restored", message: result.summaryText)
            } catch {
                pendingBackup = nil
                isBackupBusy = false
                backupAlert = .info(title: "Restore Failed", message: error.localizedDescription)
            }
        }
    }
    #endif
}

// MARK: - PerformanceBudgetRow (ENG-04)
//
// Shared by DiagnosticsView and ServiceHealthView. Renders one cached budget
// result; status is conveyed by icon, label and color (never color alone),
// and `.noData` uses a neutral question mark — never a failure glyph.

struct PerformanceBudgetRow: View {
    @Environment(\.appTheme) private var theme

    let result: PerformanceBudgetResult

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.md) {
            Image(systemName: symbolName)
                .foregroundStyle(symbolColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                Text(result.budget.title)
                    .font(DesignTokens.Typography.subheadline)
                Text("Measured \(result.measuredText) \u{00B7} Budget \(result.budgetText)")
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Text(result.status.displayLabel)
                .font(DesignTokens.Typography.captionSemibold)
                .foregroundStyle(symbolColor)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.diagnostics.budget.\(result.budget.rawValue)")
    }

    private var symbolName: String {
        switch result.status {
        case .withinBudget: return AppSymbol.checkmark
        case .overBudget: return AppSymbol.warning
        case .noData: return AppSymbol.questionCircle
        }
    }

    private var symbolColor: Color {
        switch result.status {
        case .withinBudget: return theme.success
        case .overBudget: return theme.warning
        case .noData: return .secondary
        }
    }
}
