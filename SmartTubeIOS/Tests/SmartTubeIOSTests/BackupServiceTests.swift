import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

#if !os(tvOS)
import UniformTypeIdentifiers
#endif

// MARK: - BackupService tests (W12 backup-restore)

private let backupNow = Date(timeIntervalSince1970: 1_700_000_100)
private let backupAppVersion = "2.0.1 (42)"

private func backupVideo(_ id: String, title: String = "Title") -> Video {
    Video(id: id, title: title, channelTitle: "Channel \(id)")
}

private func backupSettingsData(pin: String?, hideShorts: Bool) throws -> Data {
    var settings = AppSettings()
    settings.settingsPINHash = pin
    settings.hideShorts = hideShorts
    // The existing settings codec encodes `sponsorBlockActions` (a
    // dictionary) in iteration order, so its output is not byte-stable
    // across instances. Pin it empty here so archive determinism can be
    // asserted; restore decoding is order-insensitive either way.
    settings.sponsorBlockActions = [:]
    return try SettingsTransferCodec.encodeExport(settings: settings, date: backupNow)
}

private func backupChannel(id: String, title: String, addedAt: Date) -> LocalChannel {
    var channel = LocalChannel(
        id: id, title: title, thumbnailURL: URL(string: "https://example.com/\(id).jpg"))
    channel.addedAt = addedAt
    return channel
}

private func backupDownloadEntry(
    videoId: String, title: String, downloadedAt: Date
) -> BackupDownloadEntry {
    BackupDownloadEntry(
        videoId: videoId, title: title, channelTitle: "Channel", thumbnailURL: nil,
        duration: 60, fileName: "\(videoId).mp4",
        downloadedAt: BackupISO8601.string(from: downloadedAt))
}

private func makeArchive(
    settingsData: Data, historyEntries: [LocalWatchHistoryEntry] = [],
    localChannels: [LocalChannel] = [], remoteChannelIds: [String] = [],
    queueVideos: [Video] = [], downloads: [BackupDownloadEntry] = []
) throws -> Data {
    try BackupService.makeArchiveData(
        input: BackupArchiveInput(
            settingsData: settingsData, historyEntries: historyEntries,
            localChannels: localChannels, remoteChannelIds: remoteChannelIds,
            queueVideos: queueVideos, downloads: downloads,
            exportedAt: backupNow, appVersion: backupAppVersion))
}

private func makeGoodArchive() throws -> Data {
    try makeArchive(
        settingsData: backupSettingsData(pin: "backup-secret-pin-hash", hideShorts: true),
        historyEntries: [
            LocalWatchHistoryEntry(video: backupVideo("h1"), watchedAt: Date(timeIntervalSince1970: 100)),
            LocalWatchHistoryEntry(video: backupVideo("h2"), watchedAt: Date(timeIntervalSince1970: 200)),
        ],
        localChannels: [
            backupChannel(id: "UC1", title: "One", addedAt: Date(timeIntervalSince1970: 10)),
            backupChannel(id: "UC2", title: "Two", addedAt: Date(timeIntervalSince1970: 20)),
        ],
        remoteChannelIds: ["UC-remote"],
        queueVideos: [backupVideo("q1"), backupVideo("q2")],
        downloads: [
            backupDownloadEntry(videoId: "d1", title: "Download One", downloadedAt: Date(timeIntervalSince1970: 50))
        ])
}

private func archiveEntries(_ data: Data) throws -> [BackupZipCodec.Entry] {
    try BackupZipCodec.read(data)
}

private func rezip(_ entries: [BackupZipCodec.Entry]) throws -> Data {
    try BackupZipCodec.write(entries: entries, modifiedAt: backupNow)
}

private func manifest(in entries: [BackupZipCodec.Entry]) throws -> BackupManifest {
    guard let entry = entries.first(where: { $0.name == BackupManifest.manifestFileName }) else {
        Issue.record("archive is missing manifest.json")
        return BackupManifest(
            format: BackupManifest.formatIdentifier,
            formatVersion: BackupManifest.currentFormatVersion,
            exportedAt: "", appVersion: "", sections: [])
    }
    return try JSONDecoder().decode(BackupManifest.self, from: entry.data)
}

private func rebuiltManifest(_ manifest: BackupManifest, sections: [BackupManifest.Section]) -> BackupManifest {
    BackupManifest(
        format: manifest.format, formatVersion: manifest.formatVersion,
        exportedAt: manifest.exportedAt, appVersion: manifest.appVersion, sections: sections)
}

private func encodedManifest(_ manifest: BackupManifest) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(manifest)
}

/// Rebuilds an archive whose manifest was mutated (payloads untouched).
private func archiveWithMutatedManifest(_ mutate: (BackupManifest) -> BackupManifest) throws -> Data {
    let entries = try archiveEntries(makeGoodArchive())
    let newData = try encodedManifest(mutate(try manifest(in: entries)))
    return try rezip(
        entries.map { entry in
            entry.name == BackupManifest.manifestFileName
                ? BackupZipCodec.Entry(name: entry.name, data: newData)
                : entry
        })
}

// MARK: - Archive build + parse

@Suite("Backup archive build/parse (W12)")
struct BackupArchiveTests {

    @Test("Round-trip: preview counts and manifest match the inputs")
    func roundTripPreview() throws {
        let parsed = try BackupService.parseArchive(data: makeGoodArchive())

        #expect(parsed.manifest.format == BackupManifest.formatIdentifier)
        #expect(parsed.manifest.formatVersion == 1)
        #expect(parsed.manifest.appVersion == backupAppVersion)
        #expect(parsed.manifest.exportedAt == BackupISO8601.string(from: backupNow))

        let preview = parsed.preview
        #expect(preview.settingsIncluded)
        #expect(preview.historyCount == 2)
        #expect(preview.localSubscriptionCount == 2)
        #expect(preview.remoteSubscriptionCount == 1)
        #expect(preview.queueCount == 2)
        #expect(preview.downloadCount == 1)
        #expect(preview.summaryText.contains("Replace current settings"))
        #expect(preview.summaryText.contains("PIN"))

        #expect(parsed.historyRecords?.map(\.videoId) == ["h2", "h1"])  // newest first
        #expect(parsed.queue?.map(\.id) == ["q1", "q2"])
        #expect(parsed.subscriptions?.remoteChannelIds == ["UC-remote"])
        #expect(parsed.downloads?.first?.videoId == "d1")
    }

    @Test("Manifest byte counts match the payload entries in the zip")
    func manifestByteCounts() throws {
        let entries = try archiveEntries(makeGoodArchive())
        let manifest = try manifest(in: entries)
        #expect(manifest.sections.count == 5)
        for section in manifest.sections {
            let entry = entries.first { $0.name == section.file }
            #expect(entry?.data.count == section.byteCount, "byteCount for \(section.file)")
        }
    }

    @Test("Building twice from the same inputs is byte-identical (settings fixture pinned)")
    func deterministicBuild() throws {
        #expect(try makeGoodArchive() == makeGoodArchive())
    }

    @Test("The settings PIN hash never reaches the archive")
    func pinRedaction() throws {
        let entries = try archiveEntries(makeGoodArchive())
        let settingsEntry = entries.first { $0.name == "settings.json" }
        let raw = String(bytes: settingsEntry?.data ?? Data(), encoding: .utf8) ?? ""
        #expect(!raw.contains("backup-secret-pin-hash"))
        #expect(!raw.contains("settingsPINHash"))
    }

    @Test("Per-fetch tokens are stripped from archived queue videos")
    func queueTokensStripped() throws {
        var video = backupVideo("qt")
        video.notInterestedToken = "secret-not-interested"
        video.dontLikeToken = "secret-dont-like"
        video.hideChannelToken = "secret-hide-channel"
        video.setVideoId = "secret-set-video"

        let data = try makeArchive(
            settingsData: backupSettingsData(pin: nil, hideShorts: false),
            queueVideos: [video])
        let entries = try archiveEntries(data)
        let queueRaw =
            String(
                bytes: entries.first { $0.name == "queue.json" }?.data ?? Data(), encoding: .utf8) ?? ""
        for secret in ["secret-not-interested", "secret-dont-like", "secret-hide-channel", "secret-set-video"] {
            #expect(!queueRaw.contains(secret), "queue.json leaked \(secret)")
        }

        let parsed = try BackupService.parseArchive(data: data)
        #expect(parsed.queue?.first?.notInterestedToken == nil)
        #expect(parsed.queue?.first?.setVideoId == nil)
    }

    @Test("Invalid settings payload is refused at build time")
    func invalidSettingsRefused() {
        var caught = false
        do {
            _ = try makeArchive(settingsData: Data("junk".utf8))
        } catch BackupError.invalidSection("settings.json", _) {
            caught = true
        } catch {}
        #expect(caught)
    }
}

@Suite("Backup archive invalid inputs (W12)")
struct BackupArchiveInvalidTests {

    @Test("Non-zip data and empty data are rejected")
    func notAZip() {
        #expect(throws: BackupError.self) {
            _ = try BackupService.parseArchive(data: Data("nope".utf8))
        }
        #expect(throws: BackupError.self) {
            _ = try BackupService.parseArchive(data: Data())
        }
    }

    @Test("A zip without manifest.json is rejected")
    func missingManifest() throws {
        var caught = false
        do {
            _ = try BackupService.parseArchive(
                data: try rezip([
                    BackupZipCodec.Entry(name: "settings.json", data: Data("{}".utf8))
                ]))
        } catch BackupError.missingEntry("manifest.json") {
            caught = true
        } catch {}
        #expect(caught)
    }

    @Test("An unsupported manifest format version is rejected")
    func unsupportedVersion() throws {
        let data = try archiveWithMutatedManifest { manifest in
            BackupManifest(
                format: manifest.format, formatVersion: 2, exportedAt: manifest.exportedAt,
                appVersion: manifest.appVersion, sections: manifest.sections)
        }
        #expect(throws: BackupError.unsupportedVersion(2)) {
            _ = try BackupService.parseArchive(data: data)
        }
    }

    @Test("A manifest count that disagrees with its payload is rejected")
    func countMismatch() throws {
        let data = try archiveWithMutatedManifest { manifest in
            rebuiltManifest(
                manifest,
                sections: manifest.sections.map { section in
                    section.name == BackupSectionKind.history.rawValue
                        ? BackupManifest.Section(
                            name: section.name, file: section.file, count: 99, byteCount: section.byteCount)
                        : section
                })
        }
        #expect(throws: BackupError.countMismatch("history", 99, 2)) {
            _ = try BackupService.parseArchive(data: data)
        }
    }

    @Test("A corrupted settings payload is rejected during parsing")
    func corruptSettingsSection() throws {
        let entries = try archiveEntries(makeGoodArchive())
        let junk = Data("not-settings-json".utf8)
        let manifest = try manifest(in: entries)
        let newSections = manifest.sections.map { section in
            section.name == BackupSectionKind.settings.rawValue
                ? BackupManifest.Section(
                    name: section.name, file: section.file, count: section.count, byteCount: junk.count)
                : section
        }
        let newManifestData = try encodedManifest(rebuiltManifest(manifest, sections: newSections))
        let data = try rezip(
            entries.map { entry in
                if entry.name == BackupSectionKind.settings.fileName {
                    return BackupZipCodec.Entry(name: entry.name, data: junk)
                }
                if entry.name == BackupManifest.manifestFileName {
                    return BackupZipCodec.Entry(name: entry.name, data: newManifestData)
                }
                return entry
            })

        var caught = false
        do {
            _ = try BackupService.parseArchive(data: data)
        } catch BackupError.invalidSection("settings.json", _) {
            caught = true
        } catch {}
        #expect(caught)
    }

    @Test("A section listed in the manifest but absent from the zip is rejected")
    func missingSectionFile() throws {
        let entries = try archiveEntries(makeGoodArchive()).filter {
            $0.name != BackupSectionKind.queue.fileName
        }
        var caught = false
        do {
            _ = try BackupService.parseArchive(data: try rezip(entries))
        } catch BackupError.missingEntry("queue.json") {
            caught = true
        } catch {}
        #expect(caught)
    }
}

// MARK: - Merge rules (pure)

@Suite("Backup merge rules (W12)")
struct BackupMergeTests {

    @Test("Subscriptions: existing and earlier rows win; remote ids become minimal follows")
    func subscriptionMerge() {
        let existing = [backupChannel(id: "UC1", title: "Existing One", addedAt: Date(timeIntervalSince1970: 1))]
        let restoredAt = Date(timeIntervalSince1970: 5_000)
        let payload = BackupSubscriptionsPayload(
            local: [
                BackupLocalChannel(
                    id: "UC1", title: "Backup One", thumbnailURL: nil,
                    addedAt: BackupISO8601.string(from: Date(timeIntervalSince1970: 2))),
                BackupLocalChannel(
                    id: "UC2", title: "Two", thumbnailURL: "https://example.com/UC2.jpg",
                    addedAt: BackupISO8601.string(from: Date(timeIntervalSince1970: 3))),
                BackupLocalChannel(
                    id: "UC2", title: "Two Duplicate", thumbnailURL: nil,
                    addedAt: BackupISO8601.string(from: Date(timeIntervalSince1970: 4))),
            ],
            remoteChannelIds: ["UC2", "UC3", "", "UC1"])

        let merge = BackupService.mergedLocalChannels(
            existing: existing, payload: payload, restoredAt: restoredAt)

        #expect(merge.toAdd.map(\.id) == ["UC2", "UC3"])
        // Skipped: UC1 (already followed), UC2 duplicate row, UC2 remote,
        // the blank remote id, and UC1 remote.
        #expect(merge.skipped == 5)
        #expect(merge.toAdd.first?.title == "Two")
        #expect(merge.toAdd.first?.addedAt == Date(timeIntervalSince1970: 3))
        #expect(merge.toAdd.last?.title == "UC3")
        #expect(merge.toAdd.last?.addedAt == restoredAt)
    }

    @Test("Downloads: newest per video id wins, result sorted by video id")
    func downloadMerge() {
        let existing = [
            backupDownloadEntry(videoId: "v1", title: "Old V1", downloadedAt: Date(timeIntervalSince1970: 100)),
            backupDownloadEntry(videoId: "v2", title: "V2", downloadedAt: Date(timeIntervalSince1970: 100)),
        ]
        let backup = [
            backupDownloadEntry(videoId: "v1", title: "New V1", downloadedAt: Date(timeIntervalSince1970: 300)),
            backupDownloadEntry(videoId: "v1", title: "Mid V1", downloadedAt: Date(timeIntervalSince1970: 200)),
            backupDownloadEntry(videoId: "v3", title: "V3", downloadedAt: Date(timeIntervalSince1970: 50)),
            backupDownloadEntry(videoId: "", title: "Blank", downloadedAt: Date(timeIntervalSince1970: 999)),
        ]

        let merged = BackupService.mergedDownloads(existing: existing, backup: backup)

        #expect(merged.map(\.videoId) == ["v1", "v2", "v3"])
        #expect(merged.first?.title == "New V1")
        #expect(BackupService.deduplicatedDownloads(backup).map(\.videoId) == ["v1", "v3"])
    }
}

// MARK: - Restore integration

@MainActor
private final class BackupDownloadsBox {
    var received: [BackupDownloadEntry] = []
}

@MainActor
@Suite("Backup restore integration (W12)")
struct BackupRestoreIntegrationTests {

    private func makeDefaults() -> (defaults: UserDefaults, suite: String) {
        let suite = "BackupServiceTests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            Issue.record("Could not create isolated UserDefaults suite")
            return (defaults: .standard, suite: suite)
        }
        return (defaults: defaults, suite: suite)
    }

    @Test("Restore applies settings/history/subscriptions/queue/downloads with documented merge rules")
    func restoreAppliesAllSections() async throws {
        let (settingsDefaults, settingsSuite) = makeDefaults()
        let (historyDefaults, historySuite) = makeDefaults()
        defer {
            settingsDefaults.removePersistentDomain(forName: settingsSuite)
            historyDefaults.removePersistentDomain(forName: historySuite)
        }
        let settingsStore = SettingsStore(defaults: settingsDefaults)
        var targetSettings = settingsStore.settings
        targetSettings.hideShorts = true
        targetSettings.settingsPINHash = "target-pin-hash"
        settingsStore.settings = targetSettings

        let historyStore = LocalWatchHistoryStore(defaults: historyDefaults)
        historyStore.record(backupVideo("existing", title: "Stored Title"), at: Date(timeIntervalSince1970: 1_000))

        let subscriptionStore = LocalSubscriptionStore(suiteName: "BackupSubs-\(UUID().uuidString)")
        await subscriptionStore.follow(
            backupChannel(id: "UC-existing", title: "Stored Channel", addedAt: Date(timeIntervalSince1970: 1)))

        let queueStore = CurrentQueueStore(suiteName: "BackupQueue-\(UUID().uuidString)")
        await queueStore.replaceAll(with: [backupVideo("old-queue")])

        // Backup to restore: settings with hideShorts=false, a newer watch of
        // "existing" plus one new entry, subs incl. the existing channel,
        // a fresh queue and one download index entry.
        let downloads = [
            backupDownloadEntry(videoId: "d1", title: "Download One", downloadedAt: Date(timeIntervalSince1970: 50))
        ]
        let data = try makeArchive(
            settingsData: backupSettingsData(pin: "must-not-restore", hideShorts: false),
            historyEntries: [
                LocalWatchHistoryEntry(
                    video: backupVideo("existing", title: "Backup Title"),
                    watchedAt: Date(timeIntervalSince1970: 4_600)),
                LocalWatchHistoryEntry(
                    video: backupVideo("brand-new"), watchedAt: Date(timeIntervalSince1970: 500)),
            ],
            localChannels: [
                backupChannel(id: "UC-existing", title: "Backup Channel", addedAt: Date(timeIntervalSince1970: 2)),
                backupChannel(id: "UC-new", title: "New Channel", addedAt: Date(timeIntervalSince1970: 3)),
            ],
            remoteChannelIds: ["UC-remote", "UC-existing"],
            queueVideos: [backupVideo("q1"), backupVideo("q2")],
            downloads: downloads)
        let parsed = try BackupService.parseArchive(data: data)

        let box = BackupDownloadsBox()
        let result = try await BackupService.restore(
            parsed,
            settingsStore: settingsStore,
            historyStore: historyStore,
            subscriptionStore: subscriptionStore,
            queueStore: queueStore,
            registerDownloads: { entries in
                box.received = entries
                return (registered: 1, skipped: 0)
            })

        // Settings replaced wholesale, device PIN preserved.
        #expect(result.settingsRestored)
        #expect(settingsStore.settings.hideShorts == false)
        #expect(settingsStore.settings.settingsPINHash == "target-pin-hash")

        // History merged: newer backup watch replaced the stored entry,
        // the new video was added, newest first.
        #expect(result.historyImported == 2)
        #expect(historyStore.entries.map(\.video.id) == ["existing", "brand-new"])
        #expect(historyStore.entries.first?.video.title == "Backup Title")

        // Subscriptions merged: existing kept as-is, new local + remote added.
        #expect(result.subscriptionsAdded == 2)
        // Build-time sanitisation already dropped the remote "UC-existing"
        // duplicate of the local row, so only the local row is skipped here.
        #expect(result.subscriptionsSkipped == 1)
        let channels = await subscriptionStore.allChannels()
        #expect(Set(channels.map(\.id)) == ["UC-existing", "UC-new", "UC-remote"])
        #expect(channels.first { $0.id == "UC-existing" }?.title == "Stored Channel")

        // Queue replaced.
        #expect(result.queueReplaced)
        #expect(result.queueCount == 2)
        #expect(await queueStore.videos.map(\.id) == ["q1", "q2"])

        // Downloads handed to the registrar exactly once.
        #expect(result.downloadsRegistered == 1)
        #expect(result.downloadsSkipped == 0)
        #expect(box.received == downloads)
        #expect(result.summaryText.contains("Backup restored"))
    }

    @Test("A failed parse leaves every target store untouched")
    func failedParseLeavesStoresUntouched() async throws {
        let (settingsDefaults, settingsSuite) = makeDefaults()
        let (historyDefaults, historySuite) = makeDefaults()
        defer {
            settingsDefaults.removePersistentDomain(forName: settingsSuite)
            historyDefaults.removePersistentDomain(forName: historySuite)
        }
        let settingsStore = SettingsStore(defaults: settingsDefaults)
        var targetSettings = settingsStore.settings
        targetSettings.hideShorts = true
        settingsStore.settings = targetSettings

        let historyStore = LocalWatchHistoryStore(defaults: historyDefaults)
        historyStore.record(backupVideo("kept"), at: Date(timeIntervalSince1970: 10))

        let subscriptionStore = LocalSubscriptionStore(suiteName: "BackupSubsBad-\(UUID().uuidString)")
        await subscriptionStore.follow(
            backupChannel(id: "UC-kept", title: "Kept", addedAt: Date(timeIntervalSince1970: 1)))

        let queueStore = CurrentQueueStore(suiteName: "BackupQueueBad-\(UUID().uuidString)")
        await queueStore.replaceAll(with: [backupVideo("kept-q")])

        // Corrupt the good archive's settings payload, then prove parsing
        // (the gate before restore) rejects it and nothing changed.
        let entries = try archiveEntries(makeGoodArchive())
        guard var corrupted = entries.first(where: { $0.name == BackupSectionKind.settings.fileName })?.data,
            corrupted.count > 10
        else {
            Issue.record("fixture archive is missing its settings payload")
            return
        }
        corrupted[10] ^= 0xFF
        let data = try rezip(
            entries.map { entry in
                entry.name == BackupSectionKind.settings.fileName
                    ? BackupZipCodec.Entry(name: entry.name, data: corrupted)
                    : entry
            })

        var threw = false
        do {
            _ = try BackupService.parseArchive(data: data)
        } catch {
            threw = true
        }
        #expect(threw)
        #expect(settingsStore.settings.hideShorts == true)
        #expect(historyStore.entries.map(\.video.id) == ["kept"])
        #expect(await subscriptionStore.allChannels().map(\.id) == ["UC-kept"])
        #expect(await queueStore.videos.map(\.id) == ["kept-q"])
    }

    @Test("Live builder reads the injected stores and produces a parseable archive")
    func liveBuilder() async throws {
        let (settingsDefaults, settingsSuite) = makeDefaults()
        let (historyDefaults, historySuite) = makeDefaults()
        defer {
            settingsDefaults.removePersistentDomain(forName: settingsSuite)
            historyDefaults.removePersistentDomain(forName: historySuite)
        }
        let settingsStore = SettingsStore(defaults: settingsDefaults)
        let historyStore = LocalWatchHistoryStore(defaults: historyDefaults)
        historyStore.record(backupVideo("live-h"), at: Date(timeIntervalSince1970: 42))

        let subscriptionStore = LocalSubscriptionStore(suiteName: "BackupSubsLive-\(UUID().uuidString)")
        await subscriptionStore.follow(
            backupChannel(id: "UC-live", title: "Live", addedAt: Date(timeIntervalSince1970: 1)))

        let queueStore = CurrentQueueStore(suiteName: "BackupQueueLive-\(UUID().uuidString)")
        await queueStore.replaceAll(with: [backupVideo("live-q")])

        let data = try await BackupService.makeArchiveData(
            settingsStore: settingsStore,
            historyStore: historyStore,
            subscriptionStore: subscriptionStore,
            queueStore: queueStore,
            appVersion: backupAppVersion)
        let parsed = try BackupService.parseArchive(data: data)

        #expect(parsed.preview.settingsIncluded)
        #expect(parsed.preview.historyCount == 1)
        #expect(parsed.preview.localSubscriptionCount == 1)
        #expect(parsed.preview.queueCount == 1)
        // Download count comes from the host's DownloadStore; just require
        // the section to be present and parseable.
        #expect(parsed.downloads != nil)
    }
}

#if !os(tvOS)
@Suite("Backup export document (W12)")
struct BackupExportDocumentTests {

    @Test("Export document carries bytes and zips are the readable type")
    func exportDocument() {
        let document = BackupExportDocument(data: Data("PK".utf8))
        #expect(document.data == Data("PK".utf8))
        #expect(BackupExportDocument.readableContentTypes.contains(UTType.zip))
        #expect(BackupService.defaultFilename == "TufeinTube-Backup")
    }
}
#endif
