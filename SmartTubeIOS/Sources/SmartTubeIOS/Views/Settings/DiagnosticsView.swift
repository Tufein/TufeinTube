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

    // W11 integrator: AccessibilityID.swift is owned by another wave agent;
    // move these literals into AccessibilityID.Diagnostics on integration.
    private static let exportHistoryJSONButtonID = "settings.diagnostics.exportHistoryJSONButton"
    private static let exportHistoryCSVButtonID = "settings.diagnostics.exportHistoryCSVButton"

    #if !os(tvOS)
    @State private var showHistoryExporter = false
    @State private var historyExportDocument: WatchHistoryExportDocument?
    @State private var historyExportContentType: UTType = .json
    @State private var historyExportFilename = WatchHistoryExportFormat.json.defaultFilename
    @State private var historyExportError: String?
    #endif

    private var historyEntries: [LocalWatchHistoryEntry] {
        LocalWatchHistoryStore.shared.entries
    }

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
