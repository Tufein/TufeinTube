import Foundation
import OSLog
import SmartTubeIOSCore

#if !os(tvOS)
import SwiftUI
import UniformTypeIdentifiers
#endif

private let backupLog = Logger(subsystem: appSubsystem, category: "Backup")

// MARK: - Backup format v1 (W12 backup-restore)
//
// One store-only `.zip` (no compression, no external dependencies) holding
// canonical-JSON payloads (entries sorted by file name):
//
//   manifest.json       format/formatVersion/exportedAt/appVersion + sections
//   settings.json       SettingsTransferCodec export (PIN hash always stripped)
//   history.json        LocalWatchHistoryExporter.Document (allowlisted fields)
//   subscriptions.json  local channels + remote (account) channel ids
//   queue.json          [Video] with per-fetch tokens stripped
//   downloads.json      download *index* only (metadata, never media files)
//
// `settings.json` is the existing codec's output verbatim; its
// dictionary-backed `sponsorBlockActions` order can vary between encodes,
// so whole-archive byte determinism holds only modulo that inherited
// quirk. Parsing/restoring is order-insensitive regardless.
//
// Restore: parse + validate fully first (zero mutation on failure), then —
// after the user confirms the preview — settings are replaced wholesale
// (local PIN preserved), history/subscriptions merge with dedupe, the
// queue is replaced, and download entries register only when the media
// file exists on this device.

public enum BackupError: Error, Equatable, Sendable {
    case invalidZip(String)
    case unsupportedCompression(String)
    case crcMismatch(String)
    case duplicateEntry(String)
    case missingEntry(String)
    case invalidManifest(String)
    case unsupportedVersion(Int)
    case invalidSection(String, String)
    case countMismatch(String, Int, Int)
}

extension BackupError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidZip(let detail):
            return "This file is not a valid TufeinTube backup archive. \(detail)"
        case .unsupportedCompression(let entry):
            return
                "Backup entry \u{201C}\(entry)\u{201D} uses compression this app cannot read. TufeinTube backups are stored uncompressed."
        case .crcMismatch(let entry):
            return "Backup entry \u{201C}\(entry)\u{201D} is corrupted (checksum mismatch)."
        case .duplicateEntry(let entry):
            return "Backup contains the entry \u{201C}\(entry)\u{201D} more than once."
        case .missingEntry(let entry):
            return "Backup is missing the required entry \u{201C}\(entry)\u{201D}."
        case .invalidManifest(let detail):
            return "This backup's manifest is not valid. \(detail)"
        case .unsupportedVersion(let version):
            return "This backup uses format version \(version), which is not supported by this app version."
        case .invalidSection(let file, let detail):
            return "Backup section \u{201C}\(file)\u{201D} could not be read. \(detail)"
        case .countMismatch(let section, let manifestCount, let actualCount):
            return
                "Backup section \u{201C}\(section)\u{201D} declares \(manifestCount) items but contains \(actualCount)."
        }
    }
}

// MARK: - Manifest and payload DTOs

public enum BackupSectionKind: String, CaseIterable, Sendable {
    case settings
    case history
    case subscriptions
    case queue
    case downloads

    public var fileName: String { "\(rawValue).json" }
}

public struct BackupManifest: Codable, Equatable, Sendable {
    public static let formatIdentifier = "tufeintube-backup"
    public static let currentFormatVersion = 1
    public static let manifestFileName = "manifest.json"

    public struct Section: Codable, Equatable, Sendable {
        public let name: String
        public let file: String
        /// Item count for list sections; `nil` for settings. For
        /// subscriptions this is local channels + remote ids combined.
        public let count: Int?
        public let byteCount: Int
    }

    public let format: String
    public let formatVersion: Int
    public let exportedAt: String
    public let appVersion: String
    public let sections: [Section]

}

public struct BackupLocalChannel: Codable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let thumbnailURL: String?
    public let addedAt: String

    public func toLocalChannel() -> LocalChannel {
        var channel = LocalChannel(
            id: id, title: title, thumbnailURL: thumbnailURL.flatMap(URL.init(string:)))
        channel.addedAt = BackupISO8601.date(from: addedAt) ?? .distantPast
        return channel
    }
}

extension BackupLocalChannel {
    init(channel: LocalChannel) {
        self.init(
            id: channel.id, title: channel.title,
            thumbnailURL: channel.thumbnailURL?.absoluteString,
            addedAt: BackupISO8601.string(from: channel.addedAt))
    }
}

public struct BackupSubscriptionsPayload: Codable, Equatable, Sendable {
    public var local: [BackupLocalChannel]
    /// Account (remote) subscription ids from the local notification
    /// snapshot at export time — no network fetch is made.
    public var remoteChannelIds: [String]

    public var totalCount: Int { local.count + remoteChannelIds.count }
}

/// Download *index* entry. Only the media file's base name is stored;
/// a full path from another device would be meaningless (and unsafe) here.
public struct BackupDownloadEntry: Codable, Equatable, Sendable {
    public let videoId: String
    public let title: String
    public let channelTitle: String
    public let thumbnailURL: String?
    public let duration: Double
    public let fileName: String
    public let downloadedAt: String

    public var downloadedDate: Date {
        BackupISO8601.date(from: downloadedAt) ?? .distantPast
    }

}

#if ENABLE_DOWNLOADS
extension BackupDownloadEntry {
    init(video: DownloadedVideo) {
        self.init(
            videoId: video.videoId, title: video.title, channelTitle: video.channelTitle,
            thumbnailURL: video.thumbnailURL?.absoluteString, duration: video.duration,
            fileName: video.fileURL.lastPathComponent,
            downloadedAt: BackupISO8601.string(from: video.downloadedAt))
    }

    public func toDownloadedVideo(fileURL: URL) -> DownloadedVideo {
        DownloadedVideo(
            videoId: videoId, title: title, channelTitle: channelTitle,
            thumbnailURL: thumbnailURL.flatMap(URL.init(string:)), duration: duration,
            fileURL: fileURL, downloadedAt: downloadedDate)
    }
}
#endif

// MARK: - Preview and restore result

public struct BackupPreview: Equatable, Sendable {
    public let exportedAt: String
    public let appVersion: String
    public let settingsIncluded: Bool
    public let historyCount: Int?
    public let localSubscriptionCount: Int?
    public let remoteSubscriptionCount: Int?
    public let queueCount: Int?
    public let downloadCount: Int?

    public var summaryText: String {
        var lines = ["Backup from \(exportedAt) (app \(appVersion)). Restoring will:"]
        lines.append(
            settingsIncluded
                ? "• Replace current settings (your PIN and app lock are kept)"
                : "• Leave settings unchanged (not included)")
        lines.append(sectionLine("Merge", historyCount, "watch-history entries"))
        let subscriptionsIncluded = localSubscriptionCount != nil || remoteSubscriptionCount != nil
        lines.append(
            subscriptionsIncluded
                ? "• Merge \(localSubscriptionCount ?? 0) local + \(remoteSubscriptionCount ?? 0) remote subscriptions (duplicates skipped)"
                : "• Leave subscriptions unchanged (not included)")
        lines.append(sectionLine("Replace the queue with", queueCount, "videos"))
        lines.append(sectionLine("Register", downloadCount, "download entries whose files exist on this device"))
        return lines.joined(separator: "\n")
    }

    private func sectionLine(_ verb: String, _ count: Int?, _ noun: String) -> String {
        guard let count else { return "• Leave this section unchanged (not included)" }
        return "• \(verb) \(count) \(noun)"
    }
}

public struct BackupRestoreResult: Equatable, Sendable {
    public var settingsRestored = false
    public var historyImported = 0
    public var historySkippedDuplicates = 0
    public var historySkippedInvalid = 0
    public var subscriptionsAdded = 0
    public var subscriptionsSkipped = 0
    public var queueReplaced = false
    public var queueCount = 0
    public var downloadsRegistered = 0
    public var downloadsSkipped = 0

    public var summaryText: String {
        var lines = ["Backup restored:"]
        lines.append(settingsRestored ? "• Settings replaced (PIN kept)" : "• Settings unchanged")
        lines.append(
            "• History: \(historyImported) added, \(historySkippedDuplicates) duplicates skipped, \(historySkippedInvalid) invalid skipped"
        )
        lines.append("• Subscriptions: \(subscriptionsAdded) added, \(subscriptionsSkipped) already present")
        lines.append(queueReplaced ? "• Queue replaced with \(queueCount) videos" : "• Queue unchanged")
        lines.append(
            "• Downloads: \(downloadsRegistered) registered, \(downloadsSkipped) skipped (file not on this device)")
        return lines.joined(separator: "\n")
    }
}

// MARK: - Parsed archive

/// Fully decoded and validated backup, produced by
/// `BackupService.parseArchive` before any store is mutated.
public struct BackupParsedArchive: Sendable {
    public let manifest: BackupManifest
    var settingsData: Data?
    var historyEntryCount: Int?
    var historyRecords: [GoogleTakeoutWatchHistoryParser.Record]?
    var historySkippedInvalid = 0
    var subscriptions: BackupSubscriptionsPayload?
    var queue: [Video]?
    var downloads: [BackupDownloadEntry]?

    public var exportedDate: Date? { BackupISO8601.date(from: manifest.exportedAt) }

    public var preview: BackupPreview {
        BackupPreview(
            exportedAt: manifest.exportedAt, appVersion: manifest.appVersion,
            settingsIncluded: settingsData != nil, historyCount: historyEntryCount,
            localSubscriptionCount: subscriptions?.local.count,
            remoteSubscriptionCount: subscriptions?.remoteChannelIds.count,
            queueCount: queue?.count, downloadCount: downloads?.count)
    }
}

// MARK: - ISO8601 / canonical JSON helpers

enum BackupISO8601 {
    static func string(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    static func date(from string: String) -> Date? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: trimmed) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: trimmed)
    }
}

private enum BackupJSON {
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }

    static func encode<T: Encodable>(_ value: T) throws -> Data {
        try encoder().encode(value)
    }
}

/// Inputs for the pure archive builder (keeps the call site readable and
/// the parameter list short).
public struct BackupArchiveInput {
    let settingsData: Data
    let historyEntries: [LocalWatchHistoryEntry]
    let localChannels: [LocalChannel]
    let remoteChannelIds: [String]
    let queueVideos: [Video]
    let downloads: [BackupDownloadEntry]
    let exportedAt: Date
    let appVersion: String
}

// MARK: - BackupService

public enum BackupService {

    public static let defaultFilename = "TufeinTube-Backup"

    private struct Payload {
        let kind: BackupSectionKind
        let data: Data
        let count: Int?
    }

    /// Builds a v1 backup archive from collected payload values.
    /// `settingsData` must be a `SettingsTransferCodec` export (PIN already
    /// stripped); it is re-validated so an invalid payload is never archived.
    public static func makeArchiveData(input: BackupArchiveInput) throws -> Data {
        do {
            _ = try SettingsTransferCodec.decodeImport(input.settingsData, preservingPINHash: nil)
        } catch {
            throw BackupError.invalidSection(BackupSectionKind.settings.fileName, error.localizedDescription)
        }
        let historyData = try LocalWatchHistoryExporter.jsonData(
            entries: input.historyEntries, exportedAt: input.exportedAt)
        let subscriptions = sanitizedSubscriptions(
            local: input.localChannels, remoteChannelIds: input.remoteChannelIds)
        let subscriptionsData = try BackupJSON.encode(subscriptions)
        let queueData = try BackupJSON.encode(input.queueVideos.map(sanitizedForBackup))
        let downloads = deduplicatedDownloads(input.downloads)
        let downloadsData = try BackupJSON.encode(downloads)
        let payloads = [
            Payload(kind: .settings, data: input.settingsData, count: nil),
            Payload(
                kind: .history, data: historyData, count: LocalWatchHistoryExporter.sorted(input.historyEntries).count),
            Payload(kind: .subscriptions, data: subscriptionsData, count: subscriptions.totalCount),
            Payload(kind: .queue, data: queueData, count: input.queueVideos.count),
            Payload(kind: .downloads, data: downloadsData, count: downloads.count),
        ]
        let manifest = BackupManifest(
            format: BackupManifest.formatIdentifier,
            formatVersion: BackupManifest.currentFormatVersion,
            exportedAt: BackupISO8601.string(from: input.exportedAt),
            appVersion: input.appVersion,
            sections: payloads.map {
                BackupManifest.Section(
                    name: $0.kind.rawValue, file: $0.kind.fileName, count: $0.count, byteCount: $0.data.count)
            })
        var entries = payloads.map { BackupZipCodec.Entry(name: $0.kind.fileName, data: $0.data) }
        entries.append(
            BackupZipCodec.Entry(name: BackupManifest.manifestFileName, data: try BackupJSON.encode(manifest)))
        return try BackupZipCodec.write(entries: entries, modifiedAt: input.exportedAt)
    }

    /// Builds a backup from the live stores. Remote subscription ids come
    /// from the persisted channel-notification snapshot (minus local
    /// follows); no network fetch is made and the snapshot may be empty.
    @MainActor
    public static func makeArchiveData(
        settingsStore: SettingsStore, historyStore: LocalWatchHistoryStore,
        subscriptionStore: LocalSubscriptionStore, queueStore: CurrentQueueStore,
        appVersion: String
    ) async throws -> Data {
        let settingsData = try settingsStore.exportSettingsData()
        let localChannels = await subscriptionStore.allChannels()
        let localIDs = Set(localChannels.map(\.id))
        let remoteChannelIds = ChannelNotificationSubscriptionStore.load()
            .map(\.id).filter { !localIDs.contains($0) }
        let input = BackupArchiveInput(
            settingsData: settingsData, historyEntries: historyStore.exportSnapshot(),
            localChannels: localChannels, remoteChannelIds: remoteChannelIds,
            queueVideos: await queueStore.videos, downloads: liveDownloadEntries(),
            exportedAt: Date(), appVersion: appVersion)
        return try makeArchiveData(input: input)
    }

    @MainActor
    private static func liveDownloadEntries() -> [BackupDownloadEntry] {
        #if ENABLE_DOWNLOADS
        return DownloadStore.shared.entries.map { BackupDownloadEntry(video: $0) }
        #else
        return []
        #endif
    }

    /// Strips per-fetch tokens and cached overrides before a queue video is
    /// archived; identity/display fields are kept so the queue restores as-is.
    private static func sanitizedForBackup(_ video: Video) -> Video {
        var copy = video
        for keyPath in [
            \Video.notInterestedToken, \Video.dontLikeToken, \Video.hideChannelToken, \Video.setVideoId,
            \Video.deArrowTitle,
        ] {
            copy[keyPath: keyPath] = nil
        }
        copy.deArrowThumbnailTimestamp = nil
        return copy
    }

    private static func sanitizedSubscriptions(
        local: [LocalChannel], remoteChannelIds: [String]
    ) -> BackupSubscriptionsPayload {
        var seen = Set<String>()
        let channels = local.map(BackupLocalChannel.init(channel:))
            .sorted { ($0.id, $0.title, $0.addedAt) < ($1.id, $1.title, $1.addedAt) }
            .filter { channel in
                !channel.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && seen.insert(channel.id).inserted
            }
        let localIDs = Set(channels.map(\.id))
        var seenRemote = Set<String>()
        let remote =
            remoteChannelIds
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !localIDs.contains($0) && seenRemote.insert($0).inserted }
            .sorted()
        return BackupSubscriptionsPayload(local: channels, remoteChannelIds: remote)
    }

    static func deduplicatedDownloads(_ entries: [BackupDownloadEntry]) -> [BackupDownloadEntry] {
        mergedDownloads(existing: [], backup: entries)
    }

    // MARK: Parsing (validate fully before any mutation)

    public static func parseArchive(data: Data) throws -> BackupParsedArchive {
        var byName: [String: Data] = [:]
        for entry in try BackupZipCodec.read(data) {
            byName[entry.name] = entry.data
        }
        guard let manifestData = byName[BackupManifest.manifestFileName] else {
            throw BackupError.missingEntry(BackupManifest.manifestFileName)
        }
        let manifest = try decodeManifest(manifestData)
        var parsed = BackupParsedArchive(manifest: manifest)
        for section in manifest.sections {
            guard let kind = BackupSectionKind(rawValue: section.name) else {
                throw BackupError.invalidManifest("Unknown section \u{201C}\(section.name)\u{201D}.")
            }
            guard let payload = byName[section.file] else {
                throw BackupError.missingEntry(section.file)
            }
            guard payload.count == section.byteCount else {
                throw BackupError.invalidSection(
                    section.file, "Declared \(section.byteCount) bytes but found \(payload.count).")
            }
            try parseSection(kind, payload: payload, manifestSection: section, into: &parsed)
        }
        return parsed
    }

    private static func decodeManifest(_ data: Data) throws -> BackupManifest {
        let manifest: BackupManifest
        do {
            manifest = try BackupJSON.decode(BackupManifest.self, from: data)
        } catch {
            throw BackupError.invalidManifest(error.localizedDescription)
        }
        guard manifest.format == BackupManifest.formatIdentifier else {
            throw BackupError.invalidManifest("Unrecognised format \u{201C}\(manifest.format)\u{201D}.")
        }
        guard manifest.formatVersion >= 1, manifest.formatVersion <= BackupManifest.currentFormatVersion else {
            throw BackupError.unsupportedVersion(manifest.formatVersion)
        }
        var seenNames = Set<String>()
        for section in manifest.sections {
            guard let kind = BackupSectionKind(rawValue: section.name), section.file == kind.fileName,
                seenNames.insert(section.name).inserted
            else {
                throw BackupError.invalidManifest(
                    "Section \u{201C}\(section.name)\u{201D} is duplicated or inconsistent.")
            }
        }
        return manifest
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data, file: String) throws -> T {
        do {
            return try BackupJSON.decode(type, from: data)
        } catch {
            throw BackupError.invalidSection(file, error.localizedDescription)
        }
    }

    private static func parseSection(
        _ kind: BackupSectionKind, payload: Data, manifestSection: BackupManifest.Section,
        into parsed: inout BackupParsedArchive
    ) throws {
        switch kind {
        case .settings:
            // Validate with a nil preserved PIN; the decoded value is
            // discarded — restore re-decodes via SettingsStore so the
            // device's own PIN hash is preserved.
            do {
                _ = try SettingsTransferCodec.decodeImport(payload, preservingPINHash: nil)
            } catch {
                throw BackupError.invalidSection(kind.fileName, error.localizedDescription)
            }
            parsed.settingsData = payload
        case .history:
            let document: LocalWatchHistoryExporter.Document = try decode(
                LocalWatchHistoryExporter.Document.self, from: payload, file: kind.fileName)
            guard document.scope == LocalWatchHistoryExporter.exportScope else {
                throw BackupError.invalidSection(kind.fileName, "Unexpected scope \u{201C}\(document.scope)\u{201D}.")
            }
            try checkCount(kind, manifestSection: manifestSection, actual: document.entries.count)
            var skippedInvalid = 0
            parsed.historyRecords = document.entries.compactMap { entry in
                guard let watchedAt = BackupISO8601.date(from: entry.watchedAt) else {
                    skippedInvalid += 1
                    return nil
                }
                return GoogleTakeoutWatchHistoryParser.Record(
                    videoId: entry.videoId, title: entry.title, channelTitle: entry.channelTitle,
                    channelId: entry.channelId, watchedAt: watchedAt, isShort: entry.isShort)
            }
            parsed.historyEntryCount = document.entries.count
            parsed.historySkippedInvalid = skippedInvalid
        case .subscriptions:
            let value: BackupSubscriptionsPayload = try decode(
                BackupSubscriptionsPayload.self, from: payload, file: kind.fileName)
            try checkCount(kind, manifestSection: manifestSection, actual: value.totalCount)
            parsed.subscriptions = value
        case .queue:
            let videos: [Video] = try decode([Video].self, from: payload, file: kind.fileName)
            try checkCount(kind, manifestSection: manifestSection, actual: videos.count)
            parsed.queue = videos
        case .downloads:
            let downloads: [BackupDownloadEntry] = try decode(
                [BackupDownloadEntry].self, from: payload, file: kind.fileName)
            try checkCount(kind, manifestSection: manifestSection, actual: downloads.count)
            parsed.downloads = downloads
        }
    }

    private static func checkCount(
        _ kind: BackupSectionKind, manifestSection: BackupManifest.Section, actual: Int
    ) throws {
        if let declared = manifestSection.count, declared != actual {
            throw BackupError.countMismatch(kind.rawValue, declared, actual)
        }
    }

    // MARK: Merge rules (pure)

    public struct SubscriptionMergeResult: Equatable, Sendable {
        public let toAdd: [LocalChannel]
        public let skipped: Int
    }

    /// Merge rule: existing follows (and earlier backup rows) win by channel
    /// id; nothing already followed is overwritten. Remote ids not already
    /// followed become minimal local follows titled with the channel id and
    /// `addedAt` set to the backup's export date, so a signed-out restore
    /// recreates the subscriptions.
    public static func mergedLocalChannels(
        existing: [LocalChannel], payload: BackupSubscriptionsPayload, restoredAt: Date
    ) -> SubscriptionMergeResult {
        var known = Set(existing.map(\.id))
        var toAdd: [LocalChannel] = []
        var skipped = 0
        for channel in payload.local {
            let id = channel.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !known.contains(id) else {
                skipped += 1
                continue
            }
            known.insert(id)
            toAdd.append(channel.toLocalChannel())
        }
        for rawID in payload.remoteChannelIds {
            let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !known.contains(id) else {
                skipped += 1
                continue
            }
            known.insert(id)
            var channel = LocalChannel(id: id, title: id)
            channel.addedAt = restoredAt
            toAdd.append(channel)
        }
        return SubscriptionMergeResult(toAdd: toAdd, skipped: skipped)
    }

    /// Merge rule for the download index: unique by video id, newest
    /// `downloadedAt` wins; result sorted by video id for determinism.
    public static func mergedDownloads(
        existing: [BackupDownloadEntry], backup: [BackupDownloadEntry]
    ) -> [BackupDownloadEntry] {
        var byID: [String: BackupDownloadEntry] = [:]
        for entry in existing where !entry.videoId.isEmpty {
            if byID[entry.videoId] == nil { byID[entry.videoId] = entry }
        }
        for entry in backup where !entry.videoId.isEmpty {
            if let current = byID[entry.videoId], entry.downloadedDate > current.downloadedDate {
                byID[entry.videoId] = entry
            } else if byID[entry.videoId] == nil {
                byID[entry.videoId] = entry
            }
        }
        return byID.values.sorted { $0.videoId < $1.videoId }
    }
}

extension BackupService {

    // MARK: Restoring

    /// Applies a fully parsed archive. Settings go first (the only throwing
    /// step, already validated during parsing) so a failure there leaves
    /// every other store untouched.
    @MainActor
    public static func restore(
        _ parsed: BackupParsedArchive, settingsStore: SettingsStore,
        historyStore: LocalWatchHistoryStore, subscriptionStore: LocalSubscriptionStore,
        queueStore: CurrentQueueStore,
        registerDownloads: @MainActor ([BackupDownloadEntry]) -> (registered: Int, skipped: Int) = { entries in
            BackupService.liveRegisterDownloads(entries)
        }
    ) async throws -> BackupRestoreResult {
        var result = BackupRestoreResult()
        let historySuppressed = settingsStore.settings.isHistoryRecordingSuppressed

        if let settingsData = parsed.settingsData {
            do {
                try settingsStore.importSettingsData(settingsData)
                result.settingsRestored = true
            } catch {
                throw BackupError.invalidSection(
                    BackupSectionKind.settings.fileName, error.localizedDescription)
            }
        }
        if let records = parsed.historyRecords {
            let importResult = historyStore.`import`(
                entries: records, skippedInvalid: parsed.historySkippedInvalid,
                historyRecordingSuppressed: historySuppressed)
            result.historyImported = importResult.imported
            result.historySkippedDuplicates = importResult.skippedDuplicates
            result.historySkippedInvalid = importResult.skippedInvalid
        }
        if let payload = parsed.subscriptions {
            let existing = await subscriptionStore.allChannels()
            let merge = mergedLocalChannels(
                existing: existing, payload: payload, restoredAt: parsed.exportedDate ?? Date())
            for channel in merge.toAdd {
                await subscriptionStore.follow(channel)
            }
            result.subscriptionsAdded = merge.toAdd.count
            result.subscriptionsSkipped = merge.skipped
        }
        if let queue = parsed.queue {
            await queueStore.replaceAll(with: queue)
            result.queueReplaced = true
            result.queueCount = queue.count
        }
        if let downloads = parsed.downloads {
            let outcome = registerDownloads(downloads)
            result.downloadsRegistered = outcome.registered
            result.downloadsSkipped = outcome.skipped
        }
        backupLog.notice(
            "Backup restored (settings=\(result.settingsRestored, privacy: .public) historyImported=\(result.historyImported, privacy: .public) subscriptionsAdded=\(result.subscriptionsAdded, privacy: .public) queueReplaced=\(result.queueReplaced, privacy: .public) queueCount=\(result.queueCount, privacy: .public) downloadsRegistered=\(result.downloadsRegistered, privacy: .public))"
        )
        return result
    }

    /// Registers index entries whose media file exists at this device's
    /// download destination; entries without a local file are skipped.
    @MainActor
    public static func liveRegisterDownloads(
        _ entries: [BackupDownloadEntry]
    ) -> (registered: Int, skipped: Int) {
        #if ENABLE_DOWNLOADS
        let store = DownloadStore.shared
        var registered = 0
        var skipped = 0
        for entry in deduplicatedDownloads(entries) {
            let destination = store.destinationURL(for: entry.videoId)
            guard FileManager.default.fileExists(atPath: destination.path) else {
                skipped += 1
                continue
            }
            store.add(entry.toDownloadedVideo(fileURL: destination))
            registered += 1
        }
        return (registered, skipped)
        #else
        return (0, entries.count)
        #endif
    }
}

// MARK: - FileDocument glue (non-tvOS)

#if !os(tvOS)
extension UTType {
    /// Local alias so call sites read like the other export formats; the
    /// system `.zip` type is predefined since iOS 14.
    static var tufeinTubeBackup: UTType { .zip }
}

/// Minimal `FileDocument` carrying ready-built backup bytes, mirroring
/// `WatchHistoryExportDocument` / `SettingsExportDocument`.
public struct BackupExportDocument: FileDocument {
    public static var readableContentTypes: [UTType] { [.tufeinTubeBackup] }

    public var data: Data

    public init(data: Data) { self.data = data }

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
