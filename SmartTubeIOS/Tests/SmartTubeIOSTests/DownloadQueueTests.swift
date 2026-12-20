import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - Download queue tests (W15)
//
// Covers the pure seams of the downloads-queue feature:
//   - DownloadQueueScheduler FIFO order + max-concurrent limit (1...4)
//   - DownloadResumePolicy Accept-Ranges / Content-Range decisions
//   - AppSettings.downloadMaxConcurrentDownloads decode/clamp/reset/export
//   - PendingDownload persistence + .partial naming in DownloadStore
//
// No network, no sleeps, no shared-singleton mutation: store tests use a
// unique temp directory per test (same discipline as DownloadsPlusTests).
// This file is intentionally not `#if ENABLE_DOWNLOADS`-guarded: the types
// live in SmartTubeIOSCore, built with the define, like DownloadsPlusTests.

// MARK: - Scheduler

@Suite("DownloadQueueScheduler")
struct DownloadQueueSchedulerTests {

    @Test("max concurrent is clamped to 1...4, default 2")
    func clamping() {
        #expect(DownloadQueueScheduler().maxConcurrentDownloads == 2)
        #expect(DownloadQueueScheduler(maxConcurrentDownloads: 0).maxConcurrentDownloads == 1)
        #expect(DownloadQueueScheduler(maxConcurrentDownloads: -3).maxConcurrentDownloads == 1)
        #expect(DownloadQueueScheduler(maxConcurrentDownloads: 99).maxConcurrentDownloads == 4)
        #expect(DownloadQueueScheduler.clampedMaxConcurrentDownloads(3) == 3)
    }

    @Test("at most N active at once; the rest wait FIFO until a slot frees")
    func limitAndFifo() {
        var scheduler = DownloadQueueScheduler(maxConcurrentDownloads: 2)
        for id in ["a", "b", "c", "d", "e"] { scheduler.enqueue(id) }

        #expect(scheduler.dequeueNextToStart() == "a")
        #expect(scheduler.dequeueNextToStart() == "b")
        // Limit reached: nothing else starts.
        #expect(scheduler.dequeueNextToStart() == nil)
        #expect(scheduler.activeIds.count == 2)

        // A finish (done/failed/paused/cancelled all free the slot via finish)
        // starts the FIFO head next, in order.
        scheduler.finish("a")
        #expect(scheduler.dequeueNextToStart() == "c")
        scheduler.finish("b")
        #expect(scheduler.dequeueNextToStart() == "d")
        #expect(scheduler.dequeueNextToStart() == nil)

        scheduler.finish("c")
        #expect(scheduler.dequeueNextToStart() == "e")
        scheduler.finish("d")
        scheduler.finish("e")
        #expect(scheduler.pendingIds.isEmpty)
        #expect(scheduler.activeIds.isEmpty)
    }

    @Test("limit 1 runs strictly one at a time in enqueue order")
    func limitOne() {
        var scheduler = DownloadQueueScheduler(maxConcurrentDownloads: 1)
        scheduler.enqueue("x")
        scheduler.enqueue("y")
        #expect(scheduler.dequeueNextToStart() == "x")
        #expect(scheduler.dequeueNextToStart() == nil)
        scheduler.finish("x")
        #expect(scheduler.dequeueNextToStart() == "y")
    }

    @Test("duplicate enqueues are ignored; remove works from both lists")
    func dedupeAndRemove() {
        var scheduler = DownloadQueueScheduler(maxConcurrentDownloads: 2)
        scheduler.enqueue("a")
        scheduler.enqueue("a")
        scheduler.enqueue("  ")
        scheduler.enqueue("b")
        #expect(scheduler.pendingIds == ["a", "b"])
        #expect(scheduler.dequeueNextToStart() == "a")
        scheduler.enqueue("a")  // already active: still ignored
        #expect(scheduler.pendingIds == ["b"])
        scheduler.remove("a")
        #expect(scheduler.activeIds.isEmpty)
        scheduler.remove("b")
        #expect(scheduler.pendingIds.isEmpty)
        #expect(!scheduler.contains("a"))
    }

    @Test("lowering the limit blocks new starts without preempting runners")
    func limitChange() {
        var scheduler = DownloadQueueScheduler(maxConcurrentDownloads: 4)
        for id in ["a", "b", "c"] { scheduler.enqueue(id) }
        #expect(scheduler.dequeueNextToStart() == "a")
        #expect(scheduler.dequeueNextToStart() == "b")
        scheduler.setMaxConcurrentDownloads(1)
        #expect(scheduler.maxConcurrentDownloads == 1)
        #expect(scheduler.dequeueNextToStart() == nil)
        scheduler.finish("a")
        // Still at (above) the lowered limit — no new start until below it.
        #expect(scheduler.dequeueNextToStart() == nil)
        scheduler.finish("b")
        #expect(scheduler.dequeueNextToStart() == "c")
    }
}

// MARK: - Resume policy

@Suite("DownloadResumePolicy")
struct DownloadResumePolicyTests {

    @Test("Accept-Ranges advertisement is detected case-insensitively")
    func advertisesByteRanges() {
        #expect(DownloadResumePolicy.serverAdvertisesByteRanges(headers: ["Accept-Ranges": "bytes"]))
        #expect(DownloadResumePolicy.serverAdvertisesByteRanges(headers: ["accept-ranges": "Bytes"]))
        #expect(DownloadResumePolicy.serverAdvertisesByteRanges(headers: ["Accept-Ranges": "none"]) == false)
        #expect(DownloadResumePolicy.serverAdvertisesByteRanges(headers: ["Content-Type": "video/mp4"]) == false)
        #expect(DownloadResumePolicy.serverAdvertisesByteRanges(headers: [:]) == false)
    }

    @Test("resume only attempts Range with advertised support and a partial")
    func resumeDecision() {
        #expect(
            DownloadResumePolicy.resumeDecision(advertisedAtStart: true, partialBytes: 500)
                == .append(offset: 500))
        // No advertised support at start -> honest restart from scratch.
        #expect(
            DownloadResumePolicy.resumeDecision(advertisedAtStart: false, partialBytes: 500)
                == .restartFromScratch)
        // Nothing downloaded yet -> nothing to append.
        #expect(
            DownloadResumePolicy.resumeDecision(advertisedAtStart: true, partialBytes: 0)
                == .restartFromScratch)
    }

    @Test("206 with matching Content-Range start appends; everything else restarts or rejects")
    func responseDecision() {
        // Verified continuation.
        #expect(
            DownloadResumePolicy.responseDecision(
                statusCode: 206, contentRangeHeader: "bytes 500-999/1000",
                expectedOffset: 500, expectedTotalBytes: 1000) == .append)
        // Total unknown on either side: start match alone is enough.
        #expect(
            DownloadResumePolicy.responseDecision(
                statusCode: 206, contentRangeHeader: "bytes 500-999/*",
                expectedOffset: 500, expectedTotalBytes: nil) == .append)
        // Server ignored Range (200 full body): MUST restart, never append.
        #expect(
            DownloadResumePolicy.responseDecision(
                statusCode: 200, contentRangeHeader: nil,
                expectedOffset: 500, expectedTotalBytes: 1000) == .restart)
        // Wrong start offset.
        #expect(
            DownloadResumePolicy.responseDecision(
                statusCode: 206, contentRangeHeader: "bytes 0-999/1000",
                expectedOffset: 500, expectedTotalBytes: 1000) == .restart)
        // Total mismatch = different rendition: restart.
        #expect(
            DownloadResumePolicy.responseDecision(
                statusCode: 206, contentRangeHeader: "bytes 500-1499/1500",
                expectedOffset: 500, expectedTotalBytes: 1000) == .restart)
        // 206 without a parseable Content-Range: restart.
        #expect(
            DownloadResumePolicy.responseDecision(
                statusCode: 206, contentRangeHeader: nil,
                expectedOffset: 500, expectedTotalBytes: 1000) == .restart)
        // Errors are rejected outright.
        #expect(
            DownloadResumePolicy.responseDecision(
                statusCode: 404, contentRangeHeader: nil,
                expectedOffset: 500, expectedTotalBytes: 1000) == .reject)
        #expect(
            DownloadResumePolicy.responseDecision(
                statusCode: 416, contentRangeHeader: nil,
                expectedOffset: 500, expectedTotalBytes: 1000) == .reject)
    }

    @Test("Content-Range parsing handles totals, star totals and garbage")
    func parseContentRange() {
        let parsed = DownloadResumePolicy.parseContentRange("bytes 100-199/200")
        #expect(parsed?.start == 100)
        #expect(parsed?.end == 199)
        #expect(parsed?.total == 200)
        #expect(DownloadResumePolicy.parseContentRange("bytes 100-199/*")?.total == nil)
        #expect(DownloadResumePolicy.parseContentRange("bytes 100-199/*")?.start == 100)
        #expect(DownloadResumePolicy.parseContentRange(nil) == nil)
        #expect(DownloadResumePolicy.parseContentRange("") == nil)
        #expect(DownloadResumePolicy.parseContentRange("items 0-1/2") == nil)
        #expect(DownloadResumePolicy.parseContentRange("bytes abc-def/ghi") == nil)
        #expect(DownloadResumePolicy.parseContentRange("bytes 200-100/300") == nil)
    }
}

// MARK: - AppSettings.downloadMaxConcurrentDownloads

@Suite("AppSettings download concurrency")
struct DownloadConcurrencySettingTests {

    @Test("default is 2")
    func defaultIsTwo() {
        #expect(AppSettings().downloadMaxConcurrentDownloads == 2)
        #expect(AppSettings().clampedDownloadMaxConcurrentDownloads == 2)
    }

    @Test("missing key decodes to the default (old payloads keep working)")
    func missingKeyDefaults() throws {
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(decoded.downloadMaxConcurrentDownloads == 2)
    }

    @Test("out-of-range persisted values are clamped at decode")
    func decodeClamps() throws {
        func decode(_ value: Int) throws -> Int {
            let json = "{\"downloadMaxConcurrentDownloads\":\(value)}"
            return try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
                .downloadMaxConcurrentDownloads
        }
        #expect(try decode(0) == 1)
        #expect(try decode(-2) == 1)
        #expect(try decode(1) == 1)
        #expect(try decode(3) == 3)
        #expect(try decode(99) == 4)
    }

    @Test("value round-trips through Codable and Settings export/import")
    func roundTripAndExport() throws {
        var settings = AppSettings()
        settings.downloadMaxConcurrentDownloads = 4
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(decoded.downloadMaxConcurrentDownloads == 4)

        let exported = try SettingsTransferCodec.encodeExport(settings: settings, date: Date())
        let imported = try SettingsTransferCodec.decodeImport(exported, preservingPINHash: nil)
        #expect(imported.downloadMaxConcurrentDownloads == 4)
    }

    @Test("player-section reset restores the default")
    func resetInPlayerSection() {
        var settings = AppSettings()
        settings.downloadMaxConcurrentDownloads = 4
        settings.reset(.player)
        #expect(settings.downloadMaxConcurrentDownloads == 2)
    }
}

// MARK: - PendingDownload persistence

@Suite("PendingDownload persistence")
struct PendingDownloadPersistenceTests {

    private func tempDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("DownloadQueueTests-\(UUID().uuidString)", isDirectory: true)
    }

    private func samplePending(status: PendingDownloadStatus) -> PendingDownload {
        PendingDownload(
            videoId: "abc123",
            title: "Title",
            channelTitle: "Channel",
            thumbnailURL: nil,
            duration: 61,
            mode: .audioOnly,
            status: status,
            partialBytes: 12345,
            supportsRangeResume: true,
            expectedTotalBytes: 99999,
            errorMessage: status == .failed ? "boom" : nil,
            playlistId: nil,
            playlistTitle: nil,
            includeSubtitles: true,
            preferredCaptionLanguage: "en",
            enqueuedAt: Date(timeIntervalSinceReferenceDate: 700_000_000)
        )
    }

    @Test("partial file naming pairs with the media stem")
    func partialNaming() {
        #expect(DownloadFileNaming.partialFileName(for: "dQw4w9WgXcQ") == "dQw4w9WgXcQ.partial")
        #expect(
            DownloadFileNaming.partialFileName(for: "abc-123")
                != DownloadFileNaming.partialFileName(for: "abc123"))
    }

    @Test("pending manifest round-trips; upsert replaces by videoId")
    func pendingRoundTrip() async throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let store = await DownloadStore(downloadsDirectory: directory)
        let paused = samplePending(status: .paused)
        await store.upsertPending(paused)

        var resumed = paused
        resumed.status = .queued
        resumed.errorMessage = "stale"
        await store.upsertPending(resumed)

        let reloaded = await DownloadStore(downloadsDirectory: directory)
        let items = await reloaded.pendingItems
        #expect(items.count == 1)
        let restored = try #require(items.first)
        #expect(restored.videoId == "abc123")
        #expect(restored.status == .queued)
        #expect(restored.partialBytes == 12345)
        #expect(restored.supportsRangeResume)
        #expect(restored.expectedTotalBytes == 99999)
        #expect(restored.mode == .audioOnly)
        #expect(restored.preferredCaptionLanguage == "en")
        #expect(await reloaded.pendingItem(for: "abc123")?.videoId == "abc123")
        let partial = await reloaded.partialURL(for: "abc123", mode: .audioOnly)
        #expect(partial.lastPathComponent == "abc123.partial")
    }

    @Test("a reload downgrades a dead process's downloading item to paused")
    func downloadingDowngradesOnReload() async throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let store = await DownloadStore(downloadsDirectory: directory)
        await store.upsertPending(samplePending(status: .downloading))

        let reloaded = await DownloadStore(downloadsDirectory: directory)
        let items = await reloaded.pendingItems
        #expect(items.first?.status == .paused)
        // Partial facts survive the downgrade for an honest resume decision.
        #expect(items.first?.partialBytes == 12345)
        #expect(items.first?.supportsRangeResume == true)
    }

    @Test("removePending clears the item and persists the removal")
    func removePendingPersists() async throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let store = await DownloadStore(downloadsDirectory: directory)
        await store.upsertPending(samplePending(status: .failed))
        await store.removePending(videoId: "abc123")
        #expect(await store.pendingItems.isEmpty)

        let reloaded = await DownloadStore(downloadsDirectory: directory)
        #expect(await reloaded.pendingItems.isEmpty)
    }

    @Test("legacy pending payloads decode with safe defaults")
    func legacyPendingDecodes() throws {
        let legacy = """
            [{"videoId":"abc123","title":"Old","channelTitle":"Channel",\
            "status":"paused","partialBytes":42}]
            """
        let decoded = try JSONDecoder().decode([PendingDownload].self, from: Data(legacy.utf8))
        let item = try #require(decoded.first)
        #expect(item.mode == .videoAudio)
        #expect(item.partialBytes == 42)
        #expect(item.supportsRangeResume == false)
        #expect(item.expectedTotalBytes == nil)
        #expect(item.includeSubtitles == true)
    }
}
