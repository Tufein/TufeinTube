import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - Download archive skip tests (V4)
//
// Covers the archive seam introduced in V4:
//   - `DownloadStore.isAlreadyDownloaded` counts finished entries only
//     (pending/paused/failed items and removed entries never count —
//     the store is the source of truth).
//   - `PlaylistDownloadJob` skipped counting (terminal like completed).
//   - The queue pump's dequeue-time skip for restored queue work,
//     exercised against a real `VideoDownloadService` with an injected
//     temp-directory store (no network: the skipped item never starts).
//
// No sleeps: asynchronous pump completion is polled with `Task.yield`.

// MARK: - Store-backed archive check

@Suite("DownloadStore archive check")
struct DownloadArchiveStoreTests {

    private func tempDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("DownloadArchiveSkipTests-\(UUID().uuidString)", isDirectory: true)
    }

    /// Adds a finished entry whose media file really exists (the store's
    /// manifest loader drops entries with missing files on reload).
    private func addFinishedEntry(to store: DownloadStore, videoId: String) async throws {
        let fileURL = await store.destinationURL(for: videoId, mode: .videoAudio)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("media".utf8).write(to: fileURL)
        await store.add(
            DownloadedVideo(
                videoId: videoId,
                title: "Title \(videoId)",
                channelTitle: "Channel",
                thumbnailURL: nil,
                duration: 42,
                fileURL: fileURL,
                downloadedAt: Date(timeIntervalSinceReferenceDate: 700_000_100),
                mode: .videoAudio,
                subtitleFileName: nil,
                subtitleLanguageCode: nil,
                playlistId: nil,
                playlistTitle: nil))
    }

    @Test("finished entries count; unknown videos do not")
    func finishedEntriesCount() async throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = await DownloadStore(downloadsDirectory: directory)

        #expect(await store.isAlreadyDownloaded(videoId: "abc123") == false)
        try await addFinishedEntry(to: store, videoId: "abc123")
        #expect(await store.isAlreadyDownloaded(videoId: "abc123"))
        #expect(await store.isAlreadyDownloaded(videoId: "other1") == false)
    }

    @Test("pending items never count as already downloaded")
    func pendingDoesNotCount() async throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = await DownloadStore(downloadsDirectory: directory)

        for status in [PendingDownloadStatus.queued, .downloading, .paused, .failed] {
            await store.upsertPending(
                PendingDownload(
                    videoId: "pended1", title: "T", channelTitle: "C", thumbnailURL: nil,
                    duration: 5, mode: .videoAudio, status: status))
            #expect(
                await store.isAlreadyDownloaded(videoId: "pended1") == false,
                "status \(status.rawValue) must not count as downloaded")
            await store.removePending(videoId: "pended1")
        }
    }

    @Test("a removed entry stops counting immediately (store is source of truth)")
    func removedEntryStopsCounting() async throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = await DownloadStore(downloadsDirectory: directory)

        try await addFinishedEntry(to: store, videoId: "abc123")
        #expect(await store.isAlreadyDownloaded(videoId: "abc123"))
        await store.remove(videoId: "abc123")
        #expect(await store.isAlreadyDownloaded(videoId: "abc123") == false)
    }

    @Test("the archive check survives a store reload via the manifest")
    func survivesReload() async throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = await DownloadStore(downloadsDirectory: directory)
        try await addFinishedEntry(to: store, videoId: "abc123")

        let reloaded = await DownloadStore(downloadsDirectory: directory)
        #expect(await reloaded.isAlreadyDownloaded(videoId: "abc123"))
    }
}

// MARK: - Playlist job skipped counting

@Suite("PlaylistDownloadJob archive skip")
struct PlaylistArchiveSkipJobTests {

    @Test("skipped items are terminal: finished count, pending list and progress")
    func skippedIsTerminal() throws {
        var job = try #require(
            PlaylistDownloadPlanner.makeJob(
                playlistId: "PL1", title: "Mix", mode: .videoAudio,
                videoIds: ["a", "b", "c", "d"]))

        job.markSkipped("b")
        #expect(job.skippedVideoIds == ["b"])
        #expect(job.skippedCount == 1)
        #expect(job.finishedCount == 1)
        #expect(job.pendingVideoIds == ["a", "c", "d"])
        #expect(job.progress == 0.25)
        #expect(!job.isFinished)

        job.markCompleted("a")
        job.markFailed("c")
        job.markCancelled("d")
        #expect(job.isFinished)
        #expect(job.finishedCount == 4)
        #expect(job.overallProgress(currentItemProgress: 0.5) == 1)
    }

    @Test("re-marking moves an item between lists without double-counting")
    func remarkMovesLists() throws {
        var job = try #require(
            PlaylistDownloadPlanner.makeJob(
                playlistId: "PL1", title: nil, mode: .audioOnly,
                videoIds: ["a", "b"]))

        job.markSkipped("a")
        job.markSkipped("a")  // duplicate mark: no-op
        #expect(job.skippedVideoIds == ["a"])
        #expect(job.finishedCount == 1)

        job.markCompleted("a")
        #expect(job.skippedVideoIds.isEmpty)
        #expect(job.completedVideoIds == ["a"])
        #expect(job.finishedCount == 1)

        job.markSkipped("a")
        #expect(job.completedVideoIds.isEmpty)
        #expect(job.skippedVideoIds == ["a"])
        #expect(job.finishedCount == 1)

        job.markSkipped("unknown")  // no-op: not part of the job
        #expect(job.finishedCount == 1)
        #expect(job.pendingVideoIds == ["b"])
    }
}

// MARK: - Playlist decision composition (planner + store + job)
//
// The service's playlist loop decides per item, at its turn, with the live
// store. The network-driven loop itself has no fake seam in the existing
// patterns, so this suite pins the pure composition the loop performs:
// ordered-unique IDs, then `isAlreadyDownloaded` per remaining ID —
// including a video finished earlier in the same run.

@Suite("Playlist archive decision composition")
struct PlaylistArchiveDecisionTests {

    private func tempDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("DownloadArchiveDecision-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("already-archived videos are skipped, in-flight duplicates deduped by the planner")
    func decisionComposition() async throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = await DownloadStore(downloadsDirectory: directory)
        let archivedURL = await store.destinationURL(for: "old1", mode: .videoAudio)
        try FileManager.default.createDirectory(
            at: archivedURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("media".utf8).write(to: archivedURL)
        await store.add(
            DownloadedVideo(
                videoId: "old1", title: "Old", channelTitle: "C", thumbnailURL: nil,
                duration: 1, fileURL: archivedURL, downloadedAt: Date()))

        var job = try #require(
            PlaylistDownloadPlanner.makeJob(
                playlistId: "PL1", title: nil, mode: .videoAudio,
                videoIds: ["old1", "new1", "old1", "new2"]))
        #expect(job.videoIds == ["old1", "new1", "new2"])

        // The loop's per-turn decision, replayed against the live store.
        for videoId in job.videoIds {
            guard await store.isAlreadyDownloaded(videoId: videoId) else { continue }
            job.markSkipped(videoId)
        }
        #expect(job.skippedVideoIds == ["old1"])
        #expect(job.pendingVideoIds == ["new1", "new2"])

        // A video finished earlier in the same run is archived for any
        // later duplicate decision (store check is live, not snapshotted).
        let freshURL = await store.destinationURL(for: "new1", mode: .videoAudio)
        try Data("media".utf8).write(to: freshURL)
        await store.add(
            DownloadedVideo(
                videoId: "new1", title: "New", channelTitle: "C", thumbnailURL: nil,
                duration: 1, fileURL: freshURL, downloadedAt: Date()))
        #expect(await store.isAlreadyDownloaded(videoId: "new1"))
    }
}

// MARK: - Queue pump dequeue skip (real service, injected store)

@Suite("VideoDownloadService queue archive skip")
struct QueueArchiveSkipServiceTests {

    private func tempDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("DownloadQueueArchive-\(UUID().uuidString)", isDirectory: true)
    }

    @Test("a restored queued item whose video is already archived is skipped at dequeue")
    @MainActor
    func restoredQueuedItemSkippedAtDequeue() async throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DownloadStore(downloadsDirectory: directory)
        let fileURL = store.destinationURL(for: "archived1", mode: .videoAudio)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("media".utf8).write(to: fileURL)
        store.add(
            DownloadedVideo(
                videoId: "archived1", title: "Archived", channelTitle: "C", thumbnailURL: nil,
                duration: 10, fileURL: fileURL, downloadedAt: Date()))
        // Restored queue work: a queued pending item for the same video.
        store.upsertPending(
            PendingDownload(
                videoId: "archived1", title: "Archived", channelTitle: "C", thumbnailURL: nil,
                duration: 10, mode: .videoAudio, status: .queued))

        let service = VideoDownloadService(
            api: InnerTubeAPI(), downloadStore: store, maxConcurrentDownloads: { 1 })

        // The restore pump runs on an unstructured task; poll the outcome
        // with yields instead of any fixed delay.
        var skipped = false
        for _ in 0..<1_000 {
            if service.queueSkippedCount == 1 {
                skipped = true
                break
            }
            await Task.yield()
        }
        #expect(skipped)
        #expect(store.pendingItem(for: "archived1") == nil)
        #expect(service.queueItems.isEmpty)
        #expect(service.state == .done)
        // The finished archive entry itself is untouched by the skip.
        #expect(store.isAlreadyDownloaded(videoId: "archived1"))
    }
}
