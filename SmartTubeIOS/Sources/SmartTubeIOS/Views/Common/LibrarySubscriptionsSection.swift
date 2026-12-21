// Subscription import/export UI and helpers for LibraryView, extracted
// to a separate file (W18 mechanical split).
import SmartTubeIOSCore
import SwiftUI

#if !os(tvOS)
import UniformTypeIdentifiers
#endif

extension LibraryView {
    // MARK: - Subscription import/export (V3)
    //
    // Import applies through the exact paths `ChannelView` uses for a manual
    // subscribe: signed-in → `InnerTubeAPI.subscribe(channelId:)`; signed-out
    // → `LocalSubscriptionStore.follow`. Export is the union of local follows
    // and account subscriptions as displayed, written to temp files once and
    // handed to the share sheet (`ShareLink`), mirroring the Diagnostics and
    // player share patterns. Accessibility identifiers below are literals —
    // integrator: centralize them in `AccessibilityID.Library`.

    @ViewBuilder var subscriptionTransferControls: some View {
        #if !os(tvOS)
        if selectedSection == .subscriptions {
            HStack(spacing: DesignTokens.Spacing.sm) {
                Button {
                    showSubscriptionImporter = true
                } label: {
                    Label("Import", systemImage: "square.and.arrow.down")
                        .font(DesignTokens.Typography.captionSemibold)
                        .frame(minHeight: DesignTokens.Layout.minTapTarget)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(Text("Import Subscriptions", bundle: .module))
                .accessibilityIdentifier(AccessibilityID.Library.subscriptionsImportButton)

                if let opmlURL = subscriptionExportOPMLURL {
                    ShareLink(item: opmlURL) {
                        Label("Export OPML", systemImage: AppSymbol.share)
                            .font(DesignTokens.Typography.captionSemibold)
                            .frame(minHeight: DesignTokens.Layout.minTapTarget)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(Text("Export Subscriptions as OPML", bundle: .module))
                    .accessibilityIdentifier(AccessibilityID.Library.subscriptionsExportOPMLButton)
                }
                if let csvURL = subscriptionExportCSVURL {
                    ShareLink(item: csvURL) {
                        Label("Export CSV", systemImage: AppSymbol.share)
                            .font(DesignTokens.Typography.captionSemibold)
                            .frame(minHeight: DesignTokens.Layout.minTapTarget)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(Text("Export Subscriptions as CSV", bundle: .module))
                    .accessibilityIdentifier(AccessibilityID.Library.subscriptionsExportCSVButton)
                }
                if subscriptionExportOPMLURL == nil {
                    Text("No subscriptions to export yet")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, DesignTokens.Spacing.sm)
            .task { refreshSubscriptionExportFiles() }
        }
        #endif
    }

    #if !os(tvOS)
    /// Union of local follows and account subscriptions (as displayed):
    /// local store first, then the already-loaded subscribed list, then a
    /// fresh account fetch when signed in, then the persisted notification
    /// snapshot. Titles prefer a real name over a bare channel id.
    private func currentSubscriptionExportEntries() async -> [SubscriptionTransfer.ExportEntry] {
        var byID: [String: SubscriptionTransfer.ExportEntry] = [:]
        func add(_ channelId: String, _ title: String) {
            let id = channelId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard SubscriptionTransfer.isValidChannelID(id) else { return }
            let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if let existing = byID[id] {
                if existing.title == id || existing.title.isEmpty, !name.isEmpty, name != id {
                    byID[id] = SubscriptionTransfer.ExportEntry(channelId: id, title: name)
                }
            } else {
                byID[id] = SubscriptionTransfer.ExportEntry(channelId: id, title: name.isEmpty ? id : name)
            }
        }
        for channel in await LocalSubscriptionStore.shared.allChannels() {
            add(channel.id, channel.title)
        }
        for channel in browseVM.subscribedChannels {
            add(channel.id, channel.title)
        }
        if auth.isSignedIn, let accountChannels = try? await api.fetchSubscribedChannels() {
            for channel in accountChannels {
                add(channel.id, channel.title)
            }
        }
        for channel in ChannelNotificationSubscriptionStore.load() {
            add(channel.id, channel.title)
        }
        return byID.values.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    func refreshSubscriptionExportFiles() {
        Task { @MainActor in
            let entries = await currentSubscriptionExportEntries()
            guard !entries.isEmpty else {
                subscriptionExportOPMLURL = nil
                subscriptionExportCSVURL = nil
                return
            }
            let directory = FileManager.default.temporaryDirectory
            let opmlURL = directory.appendingPathComponent("TufeinTube-Subscriptions.opml")
            let csvURL = directory.appendingPathComponent("TufeinTube-Subscriptions.csv")
            try? SubscriptionTransfer.exportOPML(entries: entries)
                .write(to: opmlURL, atomically: true, encoding: .utf8)
            try? SubscriptionTransfer.exportCSV(entries: entries)
                .write(to: csvURL, atomically: true, encoding: .utf8)
            subscriptionExportOPMLURL = opmlURL
            subscriptionExportCSVURL = csvURL
        }
    }

    func handleSubscriptionImportResult(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let didStart = url.startAccessingSecurityScopedResource()
            defer {
                if didStart { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try Data(contentsOf: url)
                Task { @MainActor in
                    do {
                        let parsed = try SubscriptionTransfer.parse(data: data)
                        let existingIDs = await existingSubscriptionChannelIDs()
                        subscriptionImportPreview = SubscriptionTransfer.preview(
                            parsed, existingChannelIDs: existingIDs)
                    } catch {
                        subscriptionTransferError = error.localizedDescription
                    }
                }
            } catch {
                subscriptionTransferError = error.localizedDescription
            }
        case .failure(let error):
            if (error as? CocoaError)?.code == .userCancelled { return }
            subscriptionTransferError = error.localizedDescription
        }
    }

    private func existingSubscriptionChannelIDs() async -> Set<String> {
        var ids = Set<String>()
        for channel in await LocalSubscriptionStore.shared.allChannels() {
            ids.insert(channel.id)
        }
        for channel in browseVM.subscribedChannels {
            ids.insert(channel.id)
        }
        if auth.isSignedIn, let accountChannels = try? await api.fetchSubscribedChannels() {
            for channel in accountChannels {
                ids.insert(channel.id)
            }
        }
        for channel in ChannelNotificationSubscriptionStore.load() {
            ids.insert(channel.id)
        }
        return ids
    }
    #endif
}

// MARK: - SubscriptionImportPreviewView (V3)

#if !os(tvOS)
extension UTType {
    /// OPML subscription files have no predefined system type.
    static var subscriptionsOPML: UTType { UTType(filenameExtension: "opml") ?? .xml }
}

/// File importer + preview sheet + error alert for subscription import,
/// extracted as its own modifier so `LibraryView.body` stays within the
/// type-checker's limits (the file already hosts several sections).
struct SubscriptionTransferModifier: ViewModifier {
    @Binding var showImporter: Bool
    @Binding var preview: SubscriptionTransfer.Preview?
    @Binding var transferError: String?
    let onImportResult: (Result<URL, Error>) -> Void
    let onApplied: () -> Void

    func body(content: Content) -> some View {
        content
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.commaSeparatedText, .xml, .plainText, .subscriptionsOPML]
            ) { result in
                onImportResult(result)
            }
            .sheet(
                isPresented: Binding(
                    get: { preview != nil },
                    set: { if !$0 { preview = nil } })
            ) {
                if let preview {
                    SubscriptionImportPreviewView(preview: preview, onApplied: onApplied)
                }
            }
            .alert(
                "Subscription Import Failed",
                isPresented: Binding(
                    get: { transferError != nil },
                    set: { if !$0 { transferError = nil } })
            ) {
                Button("OK", role: .cancel) { transferError = nil }
            } message: {
                Text(transferError ?? "")
            }
    }
}

/// Preview sheet shown before any subscription is applied. Apply mirrors
/// `ChannelView` exactly: signed-in imports call
/// `InnerTubeAPI.subscribe(channelId:)` per channel; signed-out imports
/// follow via `LocalSubscriptionStore`. `@handle` candidates are resolved
/// first through `InnerTubeAPI.resolveChannelHandle`. Per-item failures
/// are collected and reported instead of aborting the whole import.
/// Accessibility identifiers below are literals — integrator: centralize
/// them in `AccessibilityID.Library`.
private struct SubscriptionImportPreviewView: View {
    @Environment(AuthService.self) private var auth
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.dismiss) private var dismiss

    let preview: SubscriptionTransfer.Preview
    let onApplied: () -> Void

    @State private var isApplying = false
    @State private var completedCount = 0
    @State private var importedCount = 0
    @State private var failures: [String] = []
    @State private var didApply = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Import Subscriptions", bundle: .module)
                    .font(DesignTokens.Typography.headline)
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .disabled(isApplying)
                    .accessibilityIdentifier(AccessibilityID.Library.subscriptionsImportCancelButton)
            }
            .padding(.horizontal)
            .padding(.vertical, DesignTokens.Spacing.sm)

            Text(
                "\(preview.toImport.count) to import · \(preview.alreadySubscribed.count) already subscribed · \(preview.skipped.count) skipped"
            )
            .font(DesignTokens.Typography.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .accessibilityIdentifier(AccessibilityID.Library.subscriptionsImportSummary)

            if isApplying {
                HStack(spacing: DesignTokens.Spacing.sm) {
                    ProgressView(value: Double(completedCount), total: Double(max(preview.toImport.count, 1)))
                    Text("Importing \(completedCount) of \(preview.toImport.count)…")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal)
                .padding(.vertical, DesignTokens.Spacing.sm)
                .accessibilityIdentifier(AccessibilityID.Library.subscriptionsImportProgress)
            }

            List {
                if !preview.toImport.isEmpty {
                    Section("To Import (\(preview.toImport.count))") {
                        ForEach(preview.toImport) { candidate in
                            candidateRow(candidate)
                        }
                    }
                }
                if !preview.alreadySubscribed.isEmpty {
                    Section("Already Subscribed (\(preview.alreadySubscribed.count))") {
                        ForEach(preview.alreadySubscribed) { candidate in
                            candidateRow(candidate)
                        }
                    }
                }
                if !preview.skipped.isEmpty {
                    Section("Skipped (\(preview.skipped.count))") {
                        ForEach(Array(preview.skipped.enumerated()), id: \.offset) { _, skipped in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(skipped.source.isEmpty ? skipped.reason : skipped.source)
                                    .font(DesignTokens.Typography.caption)
                                    .lineLimit(2)
                                Text(skipped.reason)
                                    .font(DesignTokens.Typography.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if didApply {
                    Section("Result") {
                        Text("Imported \(importedCount) subscription\(importedCount == 1 ? "" : "s").")
                            .font(DesignTokens.Typography.subheadline)
                        ForEach(Array(failures.enumerated()), id: \.offset) { _, failure in
                            Text(failure)
                                .font(DesignTokens.Typography.caption)
                                .foregroundStyle(.red)
                        }
                    }
                    .accessibilityIdentifier(AccessibilityID.Library.subscriptionsImportResult)
                }
            }

            if didApply {
                Button("Done") {
                    onApplied()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .padding(.bottom, DesignTokens.Spacing.md)
                .accessibilityIdentifier(AccessibilityID.Library.subscriptionsImportDoneButton)
            } else {
                Button("Import \(preview.toImport.count) Subscription\(preview.toImport.count == 1 ? "" : "s")") {
                    apply()
                }
                .buttonStyle(.borderedProminent)
                .disabled(isApplying || preview.toImport.isEmpty)
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .padding(.bottom, DesignTokens.Spacing.md)
                .accessibilityIdentifier(AccessibilityID.Library.subscriptionsImportApplyButton)
            }
        }
        .accessibilityIdentifier(AccessibilityID.Library.subscriptionsImportPreview)
    }

    private func candidateRow(_ candidate: SubscriptionTransfer.Candidate) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(candidate.displayName)
                .font(DesignTokens.Typography.subheadlineSemibold)
                .lineLimit(2)
            Text(candidate.channelId ?? candidate.handle ?? "")
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func resolvedChannelID(for candidate: SubscriptionTransfer.Candidate) async throws -> String {
        if let channelId = candidate.channelId { return channelId }
        guard let handle = candidate.handle else {
            throw APIError.unavailable("This entry has no channel ID or handle.")
        }
        let resolved = try await api.resolveChannelHandle(handle)
        guard SubscriptionTransfer.isValidChannelID(resolved) else {
            throw APIError.unavailable("Couldn't resolve \(handle) to a channel.")
        }
        return resolved
    }

    private func apply() {
        guard !isApplying, !didApply else { return }
        isApplying = true
        completedCount = 0
        Task { @MainActor in
            var succeeded = 0
            var collectedFailures: [String] = []
            for candidate in preview.toImport {
                do {
                    let channelId = try await resolvedChannelID(for: candidate)
                    if auth.isSignedIn {
                        try await api.subscribe(channelId: channelId)
                    } else {
                        await LocalSubscriptionStore.shared.follow(
                            LocalChannel(id: channelId, title: candidate.displayName))
                    }
                    succeeded += 1
                } catch {
                    collectedFailures.append("\(candidate.displayName): \(error.localizedDescription)")
                }
                completedCount += 1
            }
            importedCount = succeeded
            failures = collectedFailures
            didApply = true
            isApplying = false
        }
    }
}
#endif
