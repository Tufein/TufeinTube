import SmartTubeIOSCore
import SwiftUI

// MARK: - DiagnosticsView

struct DiagnosticsView: View {
    @Environment(SettingsStore.self) private var store
    @State private var service = DiagnosticsService()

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
                Text("Tokens, passwords and PINs are redacted before logs are shown or shared.")
            }

            #if !os(tvOS)
            Section {
                ShareLink(item: service.buildReport(settings: store.settings)) {
                    Label("Share Diagnostics", systemImage: AppSymbol.share)
                }
                .accessibilityIdentifier(AccessibilityID.Diagnostics.shareButton)
            } footer: {
                Text("The report includes app/OS version, analytics state and the redacted log excerpt.")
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
                Text("Clears Return YouTube Dislike cached votes and the on-disk SponsorBlock/DeArrow cache.")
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
    }
}
