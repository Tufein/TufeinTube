import Foundation
import OSLog
import Observation
import SmartTubeIOSCore

#if !os(tvOS)
import SwiftUI
import UniformTypeIdentifiers
#endif

#if canImport(Darwin)
import Darwin
#endif

private let diagnosticsLog = Logger(subsystem: appSubsystem, category: "Diagnostics")

// MARK: - DiagnosticsRedactor

/// Redacts credentials/PIN-like values from diagnostic log text before display
/// or sharing. Pure and synchronous so it is easy to unit-test.
public enum DiagnosticsRedactor {
    public static func redact(_ text: String) -> String {
        var result = text
        // Authorization: Bearer / MultiBearer tokens (including :gaiaId suffix).
        result = replacing(
            #"(?i)\b((?:multi)?bearer\s+)[A-Za-z0-9._~+/=:-]+"#,
            in: result,
            with: "$1[REDACTED]"
        )
        // SAPISIDHASH scheme: Authorization: SAPISIDHASH <timestamp>_<hash>.
        result = replacing(
            #"(?i)\b(sapisidhash\s+)[A-Za-z0-9._~+/=:-]+"#,
            in: result,
            with: "$1[REDACTED]"
        )
        // Cookie / Set-Cookie header values (may contain several auth cookies).
        result = replacing(
            #"(?i)\b((?:set-)?cookie)\b["']?\s*[:=]\s*["']?[^\r\n]+"#,
            in: result,
            with: "$1: [REDACTED]"
        )
        // Key/value secrets, including JSON/quoted keys, tokeninfo and cookie names.
        result = replacing(
            #"(?i)\b(token_?info|access_?token|refresh_?token|id_?token|token|authorization|sapisidhash|sapisid|__secure-[0-9a-z]+sid[0-9a-z]*|hsid|ssid|apisid|sid|sidcc|pin|password|passcode)\b["']?(\s*[:=]\s*)["']?[^\s,;"'}]+"#,
            in: result,
            with: "$1$2[REDACTED]"
        )
        return result
    }

    private static func replacing(_ pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }
}

// MARK: - WatchHistoryExportFormat / WatchHistoryExportDocument (W11)
//
// Export-file format for the Diagnostics "Export Watch History" actions.
// The pure JSON/CSV builders live in Core (`LocalWatchHistoryExporter`,
// cross-platform incl. tvOS); only the `FileDocument`/`UTType` glue below
// is unavailable on tvOS, where the export section is hidden.

public enum WatchHistoryExportFormat: Sendable, CaseIterable {
    case json
    case csv

    public var defaultFilename: String { "TufeinTube-Watch-History" }
}

#if !os(tvOS)
extension UTType {
    /// `public.comma-separated-values-text` without assuming a predefined constant.
    static var watchHistoryCSV: UTType { UTType(filenameExtension: "csv") ?? .plainText }
}

extension WatchHistoryExportFormat {
    var contentType: UTType {
        switch self {
        case .json: return .json
        case .csv: return .watchHistoryCSV
        }
    }
}

/// Minimal `FileDocument` carrying ready-built export bytes, mirroring
/// `SettingsExportDocument` in AboutSettingsSection.
public struct WatchHistoryExportDocument: FileDocument {
    public static var readableContentTypes: [UTType] { [.json, .watchHistoryCSV] }

    public var data: Data

    public init(data: Data) {
        self.data = data
    }

    public init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        data = contents
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
#endif

// MARK: - DiagnosticsCacheSummary

/// Snapshot of all observable app caches. Counts/bytes only — never keys/URLs.
public struct DiagnosticsCacheSummary: Sendable, Equatable {
    public let videoMemoryEntries: Int
    public let videoDiskFiles: Int
    public let videoDiskBytes: Int
    public let videoDiskMaxBytes: Int
    public let rydEntries: Int
    public let rydMaxEntries: Int
    public let hlsEntries: Int
    public let hlsMaxEntries: Int
    public let thumbnailEntries: Int
    public let thumbnailCostBytes: Int
    public let thumbnailHitCount: Int
    public let thumbnailMissCount: Int
    public let thumbnailCountLimit: Int
    public let thumbnailCostLimit: Int

    public init(
        videoMemoryEntries: Int,
        videoDiskFiles: Int,
        videoDiskBytes: Int,
        videoDiskMaxBytes: Int,
        rydEntries: Int,
        rydMaxEntries: Int,
        hlsEntries: Int,
        hlsMaxEntries: Int,
        thumbnailEntries: Int,
        thumbnailCostBytes: Int,
        thumbnailHitCount: Int,
        thumbnailMissCount: Int,
        thumbnailCountLimit: Int,
        thumbnailCostLimit: Int
    ) {
        self.videoMemoryEntries = videoMemoryEntries
        self.videoDiskFiles = videoDiskFiles
        self.videoDiskBytes = videoDiskBytes
        self.videoDiskMaxBytes = videoDiskMaxBytes
        self.rydEntries = rydEntries
        self.rydMaxEntries = rydMaxEntries
        self.hlsEntries = hlsEntries
        self.hlsMaxEntries = hlsMaxEntries
        self.thumbnailEntries = thumbnailEntries
        self.thumbnailCostBytes = thumbnailCostBytes
        self.thumbnailHitCount = thumbnailHitCount
        self.thumbnailMissCount = thumbnailMissCount
        self.thumbnailCountLimit = thumbnailCountLimit
        self.thumbnailCostLimit = thumbnailCostLimit
    }

    public var performanceSnapshot: PerformanceCacheSnapshot {
        PerformanceCacheSnapshot(
            videoMemoryEntries: videoMemoryEntries,
            videoDiskFiles: videoDiskFiles,
            videoDiskBytes: videoDiskBytes,
            rydEntries: rydEntries,
            hlsManifestEntries: hlsEntries,
            thumbnailEntries: thumbnailEntries,
            thumbnailCostBytes: thumbnailCostBytes,
            thumbnailHits: thumbnailHitCount,
            thumbnailMisses: thumbnailMissCount)
    }

    public func summaryLines() -> [String] {
        [
            "Video cache: \(videoMemoryEntries) memory entries, \(videoDiskFiles) disk files (\(DiagnosticsReportBuilder.formatBytes(videoDiskBytes)) / \(DiagnosticsReportBuilder.formatBytes(videoDiskMaxBytes)))",
            "Return YouTube Dislike cache: \(rydEntries) / \(rydMaxEntries) entries",
            "HLS manifest cache: \(hlsEntries) / \(hlsMaxEntries) entries",
            "Thumbnail cache: \(thumbnailEntries) images (\(DiagnosticsReportBuilder.formatBytes(thumbnailCostBytes)) / \(DiagnosticsReportBuilder.formatBytes(thumbnailCostLimit))), hits=\(thumbnailHitCount) misses=\(thumbnailMissCount) limit=\(thumbnailCountLimit)",
        ]
    }
}

// MARK: - DiagnosticsCacheGateway

/// Injectable seam around the real cache singletons so DiagnosticsService can
/// be tested without mutating global caches in parallel tests.
struct DiagnosticsCacheGateway: Sendable {
    let summary: @MainActor @Sendable () async -> DiagnosticsCacheSummary
    let clear: @MainActor @Sendable () async -> Void

    static let live = DiagnosticsCacheGateway(
        summary: {
            let video = await VideoPreloadCache.shared.cacheStats()
            let ryd = await ReturnYouTubeDislikeService.shared.cacheStats()
            let hls = HLSManifestCache.shared.stats()
            let thumbnail = ThumbnailImageCache.shared.stats()
            return DiagnosticsCacheSummary(
                videoMemoryEntries: video.totalMemoryEntries,
                videoDiskFiles: video.diskTotalFiles,
                videoDiskBytes: video.diskTotalBytes,
                videoDiskMaxBytes: video.diskMaxBytes,
                rydEntries: ryd.count,
                rydMaxEntries: ryd.maxEntries,
                hlsEntries: hls.count,
                hlsMaxEntries: hls.maxEntries,
                thumbnailEntries: thumbnail.entryCount,
                thumbnailCostBytes: thumbnail.totalCostBytes,
                thumbnailHitCount: thumbnail.hitCount,
                thumbnailMissCount: thumbnail.missCount,
                thumbnailCountLimit: thumbnail.countLimit,
                thumbnailCostLimit: thumbnail.totalCostLimit)
        },
        clear: {
            await ReturnYouTubeDislikeService.shared.clearCache()
            await VideoPreloadCache.shared.clearAllCaches()
            HLSManifestCache.shared.clearAll()
            ThumbnailImageCache.shared.clear()
        })
}

// MARK: - DiagnosticsMemoryFootprint

enum DiagnosticsMemoryFootprint {
    /// Current physical memory footprint (`phys_footprint`) in bytes.
    static func currentBytes() -> UInt64? {
        #if canImport(Darwin)
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPointer in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPointer, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return UInt64(info.phys_footprint)
        #else
        return nil
        #endif
    }
}

// MARK: - DiagnosticsReportSnapshot / Builder

/// Sendable, user-data-free input for off-main report assembly.
public struct DiagnosticsReportSnapshot: Sendable {
    public let generatedAt: Date
    public let appVersion: String
    public let osVersion: String
    public let logSubsystem: String
    public let analyticsDisabled: Bool
    public let themeName: String
    public let appLockEnabled: Bool
    public let logText: String
    public let logError: String?
    public let memoryFootprintBytes: UInt64?
    public let cacheSummary: DiagnosticsCacheSummary?
    public let performanceLines: [String]
    /// Pre-evaluated budget lines (ENG-04); empty when not evaluated.
    public let performanceBudgetLines: [String]

    public init(
        generatedAt: Date,
        appVersion: String,
        osVersion: String,
        logSubsystem: String,
        analyticsDisabled: Bool,
        themeName: String,
        appLockEnabled: Bool,
        logText: String,
        logError: String?,
        memoryFootprintBytes: UInt64?,
        cacheSummary: DiagnosticsCacheSummary?,
        performanceLines: [String],
        performanceBudgetLines: [String] = []
    ) {
        self.generatedAt = generatedAt
        self.appVersion = appVersion
        self.osVersion = osVersion
        self.logSubsystem = logSubsystem
        self.analyticsDisabled = analyticsDisabled
        self.themeName = themeName
        self.appLockEnabled = appLockEnabled
        self.logText = logText
        self.logError = logError
        self.memoryFootprintBytes = memoryFootprintBytes
        self.cacheSummary = cacheSummary
        self.performanceLines = performanceLines
        self.performanceBudgetLines = performanceBudgetLines
    }
}

/// Pure report assembly and redaction. Safe to run off the main actor.
public enum DiagnosticsReportBuilder {
    public static func build(snapshot: DiagnosticsReportSnapshot) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let analyticsState = snapshot.analyticsDisabled ? "Disabled" : "Enabled"
        var lines: [String] = [
            "TufeinTube Diagnostics",
            "Generated: \(formatter.string(from: snapshot.generatedAt))",
            "App Version: \(snapshot.appVersion)",
            "OS Version: \(snapshot.osVersion)",
            "Log Subsystem: \(snapshot.logSubsystem)",
            "Analytics & Crash Reporting: \(analyticsState)",
            "Theme: \(snapshot.themeName)",
            "App Lock: \(snapshot.appLockEnabled ? "Enabled" : "Disabled")",
            "Memory Footprint: \(formatMemory(snapshot.memoryFootprintBytes))",
        ]
        if let logError = snapshot.logError {
            lines.insert("Log Error: \(logError)", at: 6)
        }
        lines.append("")
        lines.append("Performance:")
        if snapshot.performanceLines.isEmpty {
            lines.append("(not recorded)")
        } else {
            lines.append(contentsOf: snapshot.performanceLines)
        }
        lines.append("")
        lines.append("Performance Budgets:")
        if snapshot.performanceBudgetLines.isEmpty {
            lines.append("(not evaluated)")
        } else {
            lines.append(contentsOf: snapshot.performanceBudgetLines)
        }
        lines.append("")
        lines.append("Caches:")
        if let cacheSummary = snapshot.cacheSummary {
            lines.append(contentsOf: cacheSummary.summaryLines())
        } else {
            lines.append("(not collected)")
        }
        lines.append("")
        lines.append("Recent Logs:")
        lines.append(snapshot.logText.isEmpty ? "(no logs loaded)" : snapshot.logText)
        return DiagnosticsRedactor.redact(lines.joined(separator: "\n"))
    }

    public static func formatMemory(_ bytes: UInt64?) -> String {
        guard let bytes else { return "Unavailable" }
        return String(format: "%.1f MB", Double(bytes) / 1_048_576.0)
    }

    public static func formatBytes(_ bytes: Int) -> String {
        if bytes >= 1_048_576 {
            return String(format: "%.1f MB", Double(bytes) / 1_048_576.0)
        }
        if bytes >= 1024 {
            return String(format: "%.1f KB", Double(bytes) / 1024.0)
        }
        return "\(bytes) B"
    }
}

// MARK: - DiagnosticsService

/// Collects app metadata and recent OSLog entries for the app subsystem, then
/// presents them redacted for troubleshooting/export.
@MainActor
@Observable
public final class DiagnosticsService {
    public private(set) var logText: String = ""
    public private(set) var isLoading = false
    public private(set) var errorMessage: String?
    public private(set) var cacheStatus: String?
    /// Cached, redacted report used by ShareLink so body evaluations stay cheap.
    public private(set) var reportText: String = ""
    public private(set) var cacheSummary: DiagnosticsCacheSummary?
    public private(set) var memoryFootprintBytes: UInt64?
    public private(set) var performanceSummaryLines: [String] = []
    /// Cached budget evaluation (ENG-04), refreshed together with the cache
    /// summary so views never rebuild it during body evaluation.
    public private(set) var performanceBudgets: [PerformanceBudgetResult] = []
    /// Bumped on refresh/clear so the view can regenerate the cached report.
    public private(set) var reportRevision: Int = 0

    private let memoryFootprintProvider: @Sendable () -> UInt64?
    private let cacheGateway: DiagnosticsCacheGateway
    private let performanceSignposts: PerformanceSignposts

    public convenience init() {
        self.init(
            memoryFootprintProvider: { DiagnosticsMemoryFootprint.currentBytes() },
            cacheGateway: .live,
            performanceSignposts: .shared)
    }

    init(
        memoryFootprintProvider: @escaping @Sendable () -> UInt64?,
        cacheGateway: DiagnosticsCacheGateway,
        performanceSignposts: PerformanceSignposts
    ) {
        self.memoryFootprintProvider = memoryFootprintProvider
        self.cacheGateway = cacheGateway
        self.performanceSignposts = performanceSignposts
    }

    public static var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(version) (\(build))"
    }

    public func refresh() {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        loadLogs()
        isLoading = false
        reportRevision += 1
    }

    /// Collects live cache counters via the injected gateway and forwards a
    /// low-cardinality snapshot to PerformanceSignposts (no keys/URLs).
    @discardableResult
    public func collectCacheSummary() async -> DiagnosticsCacheSummary {
        let summary = await cacheGateway.summary()
        cacheSummary = summary
        performanceSummaryLines = performanceSignposts.metrics.summaryLines()
        performanceBudgets = evaluatePerformanceBudgets(cacheSummary: summary)
        let overBudgetCount = performanceBudgets.count { $0.status == .overBudget }
        if overBudgetCount > 0 {
            diagnosticsLog.notice(
                "Performance budgets over budget (count=\(overBudgetCount, privacy: .public))"
            )
        }
        performanceSignposts.recordCacheStats(summary.performanceSnapshot)
        return summary
    }

    /// Pure budget evaluation over already-recorded metrics/counters only —
    /// no device identifiers, account data or secrets.
    private func evaluatePerformanceBudgets(
        cacheSummary: DiagnosticsCacheSummary?
    ) -> [PerformanceBudgetResult] {
        PerformanceBudgetEvaluator.evaluate(
            metrics: performanceSignposts.metrics,
            cacheSnapshot: cacheSummary?.performanceSnapshot)
    }

    /// Builds the report off the main actor from a Sendable snapshot and caches
    /// it in `reportText` for ShareLink.
    public func prepareReport(settings: AppSettings, generatedAt: Date = Date()) async {
        let summary = await collectCacheSummary()
        let footprintProvider = memoryFootprintProvider
        let appVersion = Self.appVersion
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let subsystem = appSubsystem
        let analyticsDisabled = settings.disableAnalytics
        let themeName = settings.themeName.rawValue
        let appLockEnabled = settings.appLockEnabled
        let logs = logText
        let logError = errorMessage
        let performanceLines = performanceSignposts.metrics.summaryLines()
        let performanceBudgetLines = performanceBudgets.map(\.summaryLine)

        let result = await Task.detached(priority: .utility) { () -> (String, UInt64?) in
            let footprint = footprintProvider()
            let snapshot = DiagnosticsReportSnapshot(
                generatedAt: generatedAt,
                appVersion: appVersion,
                osVersion: osVersion,
                logSubsystem: subsystem,
                analyticsDisabled: analyticsDisabled,
                themeName: themeName,
                appLockEnabled: appLockEnabled,
                logText: logs,
                logError: logError,
                memoryFootprintBytes: footprint,
                cacheSummary: summary,
                performanceLines: performanceLines,
                performanceBudgetLines: performanceBudgetLines)
            return (DiagnosticsReportBuilder.build(snapshot: snapshot), footprint)
        }.value

        reportText = result.0
        memoryFootprintBytes = result.1
        performanceSummaryLines = performanceLines
    }

    /// Synchronous compatibility report (used by tests and legacy callers).
    public func buildReport(settings: AppSettings, generatedAt: Date = Date()) -> String {
        let snapshot = DiagnosticsReportSnapshot(
            generatedAt: generatedAt,
            appVersion: Self.appVersion,
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            logSubsystem: appSubsystem,
            analyticsDisabled: settings.disableAnalytics,
            themeName: settings.themeName.rawValue,
            appLockEnabled: settings.appLockEnabled,
            logText: logText,
            logError: errorMessage,
            memoryFootprintBytes: memoryFootprintProvider(),
            cacheSummary: cacheSummary,
            performanceLines: performanceSignposts.metrics.summaryLines(),
            performanceBudgetLines: evaluatePerformanceBudgets(cacheSummary: cacheSummary)
                .map(\.summaryLine))
        return DiagnosticsReportBuilder.build(snapshot: snapshot)
    }

    /// Builds a watch-history export payload from explicit `entries`.
    ///
    /// Privacy (W11): only called from the explicit Diagnostics export tap
    /// — never automatically, and no analytics event is emitted. The payload
    /// contains only the allowlisted local-history fields built by the pure
    /// Core `LocalWatchHistoryExporter`; the signed-in account's server
    /// history is not included and no network request is made.
    public func watchHistoryExportData(
        format: WatchHistoryExportFormat,
        entries: [LocalWatchHistoryEntry],
        exportedAt: Date = Date()
    ) throws -> Data {
        switch format {
        case .json:
            return try LocalWatchHistoryExporter.jsonData(entries: entries, exportedAt: exportedAt)
        case .csv:
            return Data(LocalWatchHistoryExporter.csvString(entries: entries).utf8)
        }
    }

    /// Builds an export payload from the shared local watch-history store's
    /// snapshot, taken at call time (i.e. when the user tapped export).
    public func watchHistoryExportData(
        format: WatchHistoryExportFormat,
        exportedAt: Date = Date()
    ) throws -> Data {
        try watchHistoryExportData(
            format: format,
            entries: LocalWatchHistoryStore.shared.exportSnapshot(),
            exportedAt: exportedAt)
    }

    /// Imports a Google Takeout `watch-history.json` document into the
    /// shared local watch-history store.
    ///
    /// Explicit-user-action only (the About "Import Watch History…"
    /// button): the file is parsed fully before the store mutates, so a
    /// malformed file throws and leaves history unchanged. Import runs
    /// even while history recording is suppressed (incognito on / history
    /// disabled) — the result's `historyRecordingSuppressed` flag
    /// surfaces that context to the caller. No network access and no
    /// titles/ids are logged; only the resulting counts.
    public func importWatchHistory(
        data: Data,
        settings: AppSettings
    ) throws -> LocalWatchHistoryStore.ImportResult {
        try importWatchHistory(
            data: data,
            into: LocalWatchHistoryStore.shared,
            historyRecordingSuppressed: settings.isHistoryRecordingSuppressed)
    }

    /// Injectable-store overload of `importWatchHistory(data:settings:)`
    /// (tests pass an isolated store instead of `.shared`).
    public func importWatchHistory(
        data: Data,
        into historyStore: LocalWatchHistoryStore,
        historyRecordingSuppressed: Bool
    ) throws -> LocalWatchHistoryStore.ImportResult {
        let result = try historyStore.importTakeoutData(
            data, historyRecordingSuppressed: historyRecordingSuppressed)
        diagnosticsLog.notice(
            "Watch history imported (imported=\(result.imported, privacy: .public) skippedDuplicates=\(result.skippedDuplicates, privacy: .public) skippedInvalid=\(result.skippedInvalid, privacy: .public) historyRecordingSuppressed=\(result.historyRecordingSuppressed, privacy: .public))"
        )
        return result
    }

    /// Clears all app caches through their owning APIs (memory + disk) so
    /// cache queues/estimates stay consistent. No direct file deletion here.
    public func clearCaches() async {
        await cacheGateway.clear()
        let summary = await collectCacheSummary()
        cacheStatus =
            "Cleared video, thumbnail, HLS manifest, Return YouTube Dislike and SponsorBlock/DeArrow caches."
        diagnosticsLog.notice(
            "Caches cleared (videoMemory=\(summary.videoMemoryEntries, privacy: .public) videoDiskFiles=\(summary.videoDiskFiles, privacy: .public) thumbnailEntries=\(summary.thumbnailEntries, privacy: .public) hlsEntries=\(summary.hlsEntries, privacy: .public) rydEntries=\(summary.rydEntries, privacy: .public))"
        )
        reportRevision += 1
    }

    private func loadLogs() {
        do {
            let store = try OSLogStore(scope: .currentProcessIdentifier)
            let start = Date().addingTimeInterval(-2 * 60 * 60)
            let position = store.position(date: start)
            let entries = try store.getEntries(at: position)
            var lines: [String] = []
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            for case let entry as OSLogEntryLog in entries where entry.subsystem == appSubsystem {
                let line = "[\(formatter.string(from: entry.date))] [\(entry.category)] \(entry.composedMessage)"
                lines.append(DiagnosticsRedactor.redact(line))
                if lines.count >= 500 { break }
            }
            if lines.isEmpty {
                logText = "No log entries found for subsystem \(appSubsystem) in the last 2 hours."
            } else {
                logText = lines.joined(separator: "\n")
            }
        } catch {
            errorMessage = error.localizedDescription
            logText = "Unable to read OSLog entries: \(error.localizedDescription)"
        }
    }
}
