import SmartTubeIOSCore
import SwiftUI

// MARK: - ServiceHealthView (VX-04)
//
// Standalone Settings sub-screen showing the health of the community-data
// services (Return YouTube Dislike, SponsorBlock, DeArrow), their last
// attempt/success/error timestamps, and the in-memory/disk caches with
// per-type and global clear actions. A successful-but-empty response (for
// example SponsorBlock reporting no segments for a video) shows as
// "No data yet" in the neutral info style — never as a red failure; only
// genuine failures (5xx/timeout/network) show as Failing with Retry enabled.
//
// UX integration: link from SettingsView with
//   NavigationLink("Service Health") { ServiceHealthView() }
// (or push via NavigationStack). No initializer arguments are required; the
// view reads SettingsStore from the environment and ServiceHealthStore.shared.

private enum ServiceHealthA11y {
    static func status(_ kind: ServiceKind) -> String { "serviceHealth.status.\(kind.rawValue)" }
    static func error(_ kind: ServiceKind) -> String { "serviceHealth.error.\(kind.rawValue)" }
    static func retry(_ kind: ServiceKind) -> String { "serviceHealth.retry.\(kind.rawValue)" }
    static func clearCache(_ name: String) -> String { "serviceHealth.clearCache.\(name)" }
    static let clearAllVideoCache = "serviceHealth.clearAllVideoCache"
    static let clearRYDCache = "serviceHealth.clearRYDCache"
}

public struct ServiceHealthView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(\.appTheme) private var theme
    @State private var healthStore = ServiceHealthStore.shared
    @State private var videoStats: VideoPreloadCacheStats?
    @State private var rydStats: ReturnYouTubeDislikeCacheStats?
    @State private var retryingKind: ServiceKind?
    @State private var lastActionMessage: String?
    @State private var performanceBudgets: [PerformanceBudgetResult] = []

    public init() {}

    public var body: some View {
        Form {
            servicesSection
            videoCacheSection
            rydCacheSection
            performanceBudgetsSection
            if let lastActionMessage {
                Section {
                    Text(lastActionMessage)
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Service Health")
        #if os(macOS)
        .formStyle(.grouped)
        #endif
        .task { await refreshCaches() }
    }

    // MARK: - Services

    private var servicesSection: some View {
        Section {
            ForEach(ServiceKind.allCases) { kind in
                serviceHealthBlock(kind)
            }
        } header: {
            Text("Services")
        } footer: {
            Text(
                "\"No data yet\" is healthy, not a failure: the service responded successfully but had nothing for the last video (for example, no SponsorBlock segments or no DeArrow branding). Real failures (5xx, timeouts, network errors) show as Failing, are never cached as empty results, and are the only state where Retry is enabled. Retry uses the most recent video requested for community services."
            )
        }
    }

    @ViewBuilder
    private func serviceHealthBlock(_ kind: ServiceKind) -> some View {
        let health = healthStore.health(for: kind)
        let status = healthStore.status(for: kind)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                Image(systemName: statusSymbol(status))
                    .font(DesignTokens.Typography.captionSemibold)
                    .foregroundStyle(statusColor(status))
                    .frame(width: 16)
                    .accessibilityHidden(true)
                Text(kind.displayName)
                    .font(DesignTokens.Typography.subheadlineSemibold)
                Spacer()
                Text(status.label)
                    .font(DesignTokens.Typography.captionSemibold)
                    .foregroundStyle(statusColor(status))
                    .accessibilityIdentifier(ServiceHealthA11y.status(kind))
            }

            if status.isHealthyEmpty {
                Text("Healthy \u{2014} nothing to report for the last video checked.")
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let lastAttempt = health.lastAttemptAt {
                healthDateRow("Last attempt", date: lastAttempt)
            } else {
                healthTextRow("Last attempt", value: "Never")
            }
            if let lastSuccess = health.lastSuccessAt {
                healthDateRow("Last success", date: lastSuccess)
            }
            if let itemCount = health.lastItemCount {
                healthTextRow("Last result", value: resultDescription(for: kind, count: itemCount))
            }
            if let lastFailure = health.lastFailureAt {
                healthDateRow("Last failure", date: lastFailure)
            }
            if status.isFailure, let error = health.lastError, !error.isEmpty {
                Text(error)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(theme.error)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(ServiceHealthA11y.error(kind))
            }

            HStack(spacing: DesignTokens.Spacing.md) {
                Button {
                    Task { await retry(kind) }
                } label: {
                    Group {
                        if retryingKind == kind {
                            ProgressView().controlSize(.small)
                        } else {
                            Label("Retry", systemImage: AppSymbol.arrowClockwise)
                        }
                    }
                    .frame(minHeight: DesignTokens.Layout.minTapTarget)
                    .contentShape(Rectangle())
                }
                .disabled(retryingKind != nil || !healthStore.canManuallyRetry(for: kind))
                .accessibilityIdentifier(ServiceHealthA11y.retry(kind))

                if let videoId = health.lastVideoId {
                    Text(videoId)
                        .font(DesignTokens.Typography.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text("No request recorded yet")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func healthTextRow(_ label: String, value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Text(value)
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func healthDateRow(_ label: String, date: Date) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Text(date.formatted(date: .abbreviated, time: .shortened))
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func resultDescription(for kind: ServiceKind, count: Int) -> String {
        switch kind {
        case .returnYouTubeDislike:
            return "\(count) votes"
        case .sponsorBlock:
            return count == 1 ? "1 segment" : "\(count) segments"
        case .deArrow:
            return count > 0 ? "Branding available" : "No branding"
        case .innerTube:
            return count == 1 ? "1 request" : "\(count) requests"
        case .botGuard:
            return count > 0 ? "Token ready" : "No token"
        }
    }

    private func statusColor(_ status: ServiceHealthStatus) -> Color {
        switch status {
        case .unknown: return .secondary
        case .healthy: return theme.success
        case .noData: return theme.info
        case .failing: return theme.error
        }
    }

    private func statusSymbol(_ status: ServiceHealthStatus) -> String {
        switch status {
        case .unknown: return AppSymbol.questionCircle
        case .healthy: return AppSymbol.checkmark
        case .noData: return AppSymbol.minusCircle
        case .failing: return AppSymbol.xmarkCircle
        }
    }

    // MARK: - Video cache

    private var videoCacheSection: some View {
        Section {
            if let stats = videoStats {
                ForEach(CachedVideoData.DataType.allCases, id: \.self) { type in
                    let typeStats = stats.stats(for: type)
                    HStack {
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                            Text(cacheTypeName(type))
                                .font(DesignTokens.Typography.subheadline)
                            Text(
                                "\(typeStats.memoryEntries) in memory \u{00B7} \(typeStats.diskEntries) on disk (\u{2009}\(byteText(typeStats.diskBytes)))"
                            )
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Clear", role: .destructive) {
                            Task { await clearVideoCache(types: [type]) }
                        }
                        .buttonStyle(.borderless)
                        .frame(minHeight: DesignTokens.Layout.minTapTarget)
                        .accessibilityIdentifier(ServiceHealthA11y.clearCache(cacheTypeName(type)))
                    }
                }
                HStack {
                    Text("Total disk usage")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(byteText(stats.diskTotalBytes)) / \(byteText(stats.diskMaxBytes))")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                }
                Button("Clear All Video Cache", role: .destructive) {
                    Task { await clearVideoCache(types: Set(CachedVideoData.DataType.allCases), clearAll: true) }
                }
                .accessibilityIdentifier(ServiceHealthA11y.clearAllVideoCache)
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        } header: {
            Text("Video Cache")
        } footer: {
            Text("Clearing a type removes both its in-memory entries and its JSON files from disk.")
        }
    }

    private func cacheTypeName(_ type: CachedVideoData.DataType) -> String {
        switch type {
        case .nextInfo: return "Related / Next info"
        case .endCards: return "End cards"
        case .sponsorSegments: return "SponsorBlock segments"
        case .deArrowBranding: return "DeArrow branding"
        }
    }

    private func byteText(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    // MARK: - RYD cache

    private var rydCacheSection: some View {
        Section {
            if let stats = rydStats {
                HStack {
                    Text("Cached votes")
                        .font(DesignTokens.Typography.subheadline)
                    Spacer()
                    Text("\(stats.count) / \(stats.maxEntries)")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text("Cache TTL")
                        .font(DesignTokens.Typography.subheadline)
                    Spacer()
                    Text("\(Int(stats.ttl / 3600)) h")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
            Button("Clear RYD Cache", role: .destructive) {
                Task { await clearRYDCache() }
            }
            .accessibilityIdentifier(ServiceHealthA11y.clearRYDCache)
        } header: {
            Text("Return YouTube Dislike Cache")
        } footer: {
            Text("RYD votes are cached in memory with a time-to-live and a bounded entry count.")
        }
    }

    // MARK: - Performance budgets (ENG-04)

    private var performanceBudgetsSection: some View {
        Section {
            if performanceBudgets.isEmpty {
                Text("Preparing performance budgets…")
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(performanceBudgets) { result in
                    PerformanceBudgetRow(result: result)
                }
            }
        } header: {
            Text("Performance Budgets")
        } footer: {
            Text(
                "Same Definition-of-Awesome budgets as Diagnostics, evaluated from durations and cache counters recorded on this device. \u{201C}No data\u{201D} is not a failure."
            )
        }
    }

    // MARK: - Actions

    @MainActor
    private func refreshCaches() async {
        videoStats = await VideoPreloadCache.shared.cacheStats()
        rydStats = await ReturnYouTubeDislikeService.shared.cacheStats()
        performanceBudgets = PerformanceBudgetEvaluator.evaluate(metrics: PerformanceMetricsStore.shared.metrics)
    }

    private func clearVideoCache(types: Set<CachedVideoData.DataType>, clearAll: Bool = false) async {
        if clearAll {
            await VideoPreloadCache.shared.clearAllCaches()
            lastActionMessage = "Cleared all video caches"
        } else {
            await VideoPreloadCache.shared.clearCache(types: types)
            lastActionMessage = "Cleared selected video cache"
        }
        await refreshCaches()
    }

    private func clearRYDCache() async {
        await ReturnYouTubeDislikeService.shared.clearCache()
        lastActionMessage = "Cleared RYD cache"
        await refreshCaches()
    }

    @MainActor
    private func retry(_ kind: ServiceKind) async {
        guard retryingKind == nil else { return }
        guard healthStore.canManuallyRetry(for: kind) else { return }
        guard let videoId = healthStore.health(for: kind).lastVideoId, !videoId.isEmpty else { return }
        retryingKind = kind
        defer { retryingKind = nil }
        switch kind {
        case .returnYouTubeDislike:
            _ = await ReturnYouTubeDislikeService.shared.fetchVoteResult(for: videoId)
        case .sponsorBlock:
            let active = store.settings.activeSponsorCategories
            let categories: Set<SponsorSegment.Category> = active.isEmpty ? [.sponsor] : active
            _ = try? await SponsorBlockService().fetchSegments(videoId: videoId, categories: categories)
        case .deArrow:
            _ = try? await DeArrowService().fetchBranding(videoId: videoId)
        case .innerTube, .botGuard:
            lastActionMessage = "\(kind.displayName) is retried automatically by playback"
            return
        }
        lastActionMessage = "Retried \(kind.displayName)"
    }
}
