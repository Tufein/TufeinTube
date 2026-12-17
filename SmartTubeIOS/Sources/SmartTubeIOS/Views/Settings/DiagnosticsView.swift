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
