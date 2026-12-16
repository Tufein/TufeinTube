import Foundation
import OSLog
import Observation
import SmartTubeIOSCore

private let diagnosticsLog = Logger(subsystem: appSubsystem, category: "Diagnostics")

// MARK: - DiagnosticsRedactor

/// Redacts credentials/PIN-like values from diagnostic log text before display
/// or sharing. Pure and synchronous so it is easy to unit-test.
public enum DiagnosticsRedactor {
    public static func redact(_ text: String) -> String {
        var result = text
        result = replacing(
            #"(?i)\b(bearer\s+)[A-Za-z0-9._~+/=-]+"#,
            in: result,
            with: "$1[REDACTED]"
        )
        result = replacing(
            #"(?i)\b(access_?token|refresh_?token|id_?token|token|authorization|sapisid|pin|password|passcode)\b(\s*[:=]\s*)["']?[^\s,;"'}]+"#,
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

    public init() {}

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
    }

    /// Full text report suitable for ShareLink or saving to a file.
    public func buildReport(settings: AppSettings, generatedAt: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let analyticsState = settings.disableAnalytics ? "Disabled" : "Enabled"
        var lines: [String] = [
            "TufeinTube Diagnostics",
            "Generated: \(formatter.string(from: generatedAt))",
            "App Version: \(Self.appVersion)",
            "OS Version: \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Log Subsystem: \(appSubsystem)",
            "Analytics & Crash Reporting: \(analyticsState)",
            "Theme: \(settings.themeName.rawValue)",
            "App Lock: \(settings.appLockEnabled ? "Enabled" : "Disabled")",
            "",
            "Recent Logs:",
            logText.isEmpty ? "(no logs loaded)" : logText,
        ]
        if let errorMessage {
            lines.insert("Log Error: \(errorMessage)", at: 6)
        }
        return DiagnosticsRedactor.redact(lines.joined(separator: "\n"))
    }

    /// Clears Return YouTube Dislike memory cache and the on-disk SponsorBlock /
    /// DeArrow branding cache (st-video-cache). In-memory SponsorBlock/DeArrow
    /// entries expire on their normal TTL because VideoPreloadCache exposes no
    /// public clear API for those sub-caches.
    public func clearCaches() async {
        await ReturnYouTubeDislikeService.shared.clearCache()
        var removed = 0
        if let cachesURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            let cacheDir = cachesURL.appendingPathComponent("st-video-cache", isDirectory: true)
            if let files = try? FileManager.default.contentsOfDirectory(
                at: cacheDir,
                includingPropertiesForKeys: nil
            ) {
                for file in files {
                    do {
                        try FileManager.default.removeItem(at: file)
                        removed += 1
                    } catch {
                        diagnosticsLog.error(
                            "Failed to remove cache file: \(error.localizedDescription, privacy: .public)"
                        )
                    }
                }
            }
        }
        cacheStatus = "Cleared Return YouTube Dislike cache and \(removed) cached SponsorBlock/DeArrow file(s)."
        diagnosticsLog.notice("Caches cleared (files=\(removed, privacy: .public))")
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
