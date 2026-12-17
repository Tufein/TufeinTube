import SmartTubeIOSCore
import SwiftUI

// MARK: - DiagnosticsView

struct DiagnosticsView: View {
    @Environment(SettingsStore.self) private var store
    @State private var service = DiagnosticsService()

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
                    .font(.caption.monospaced())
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
                        .font(.footnote)
                        .foregroundStyle(.red)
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
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(service.performanceSummaryLines, id: \.self) { line in
                        Text(line)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let cacheSummary = service.cacheSummary {
                    ForEach(cacheSummary.summaryLines(), id: \.self) { line in
                        Text(line)
                            .font(.caption2)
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
                        .font(.caption)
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

            Section {
                Button("Clear Caches", role: .destructive) {
                    Task { await service.clearCaches() }
                }
                .accessibilityIdentifier(AccessibilityID.Diagnostics.clearCachesButton)
                if let cacheStatus = service.cacheStatus {
                    Text(cacheStatus)
                        .font(.footnote)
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
}

// MARK: - PerformanceBudgetRow (ENG-04)
//
// Shared by DiagnosticsView and ServiceHealthView. Renders one cached budget
// result; status is conveyed by icon, label and color (never color alone),
// and `.noData` uses a neutral question mark — never a failure glyph.

struct PerformanceBudgetRow: View {
    let result: PerformanceBudgetResult

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbolName)
                .foregroundStyle(symbolColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(result.budget.title)
                    .font(.subheadline)
                Text("Measured \(result.measuredText) \u{00B7} Budget \(result.budgetText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(result.status.displayLabel)
                .font(.caption.weight(.semibold))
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
        case .withinBudget: return .green
        case .overBudget: return .orange
        case .noData: return .secondary
        }
    }
}
