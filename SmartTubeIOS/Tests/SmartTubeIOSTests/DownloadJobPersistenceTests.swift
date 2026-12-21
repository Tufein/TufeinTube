import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - Playlist job persistence tests (W18)
//
// Covers the durable playlist aggregate:
//   - `PersistedPlaylistJob` / `PlaylistItemOptions` round-trip through
//     `DownloadStore`'s additive `playlist-jobs.json`, and an old store
//     without that file still loads (pending items unchanged).
//   - Launch reconciliation of a restored job against the pending queue:
//     terminal items stay terminal, queued items re-queue with their
//     persisted per-item options, a dead process's `.downloading` item is
//     paused-with-partial, and a failed item settles the aggregate while
//     staying retryable.
//   - A fully terminal record settles quietly (no legacy done alert).
//   - Cancelling a restored job removes its record and pending items.
//   - The finish summary (archive-skip tally) survives the automatic
//     `reset()` after `.done` and clears only on explicit dismissal.
//
// No network, no sleeps: the service runs with fake item handlers and
// asynchronous conditions are polled with `Task.yield`, stores use a unique
// temp directory per test.

// MARK: - Helpers

@MainActor
private func pollUntil(_ condition: @MainActor () -> Bool) async -> Bool {
    for _ in 0..<5_000_000 {
        if condition() { return true }
        await Task.yield()
    }
    return false
}

private func tempDirectory(_ name: String) -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
}

private func makePending(
    _ videoId: String,
    status: PendingDownloadStatus,
    playlistId: String? = "PL1",
    partialBytes: Int64 = 0
) -> PendingDownload {
    PendingDownload(
        videoId: videoId,
        title: "t-\(videoId)",
        channelTitle: "c",
        thumbnailURL: nil,
        duration: 10,
        mode: .videoAudio,
        status: status,
        partialBytes: partialBytes,
        playlistId: playlistId,
        playlistTitle: playlistId == nil ? nil : "Mix"
    )
}

/// Records each fake item's start and the format height the service passed.
private actor StartedItemsRecorder {
    private var heights: [String: Int] = [:]
    private var started: [String] = []

    func record(videoId: String, preferredHeight: Int?) {
        started.append(videoId)
        if let preferredHeight { heights[videoId] = preferredHeight }
    }

    func height(for videoId: String) -> Int? { heights[videoId] }
    func didStart(_ videoId: String) -> Bool { started.contains(videoId) }
}

/// Suspends a fake item until its own task is cancelled (no spinning, no
/// fixed delay). Waking is keyed by video ID so a later item never inherits
/// an earlier item's cancellation.
private actor CancellationGate {
    private var waiters: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var cancelled: Set<String> = []

    func wait(for videoId: String) async {
        if cancelled.contains(videoId) { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiters[videoId, default: []].append(continuation)
        }
    }

    func wake(_ videoId: String) {
        cancelled.insert(videoId)
        for continuation in waiters.removeValue(forKey: videoId) ?? [] {
            continuation.resume()
        }
    }
}

// MARK: - Store persistence

@Suite("Persisted playlist job storage")
struct PersistedPlaylistJobStorageTests {

    private func makeRecord() -> PersistedPlaylistJob {
        PersistedPlaylistJob(
            playlistId: "PL1",
            title: "Mix",
            mode: .audioOnly,
            videoIds: ["a", "b", "c"],
            completedVideoIds: ["a"],
            skippedVideoIds: ["b"],
            itemOptions: [
                "c": PlaylistItemOptions(
                    preferredHeight: 1080, mode: .audioOnly, includeSubtitles: false,
                    preferredCaptionLanguage: "nl")
            ],
            enqueuedAt: Date(timeIntervalSinceReferenceDate: 700_000_000))
    }

    @Test("record round-trips through the store's playlist manifest")
    func roundTrip() async throws {
        let directory = tempDirectory("PlaylistJobStore")
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = await DownloadStore(downloadsDirectory: directory)
        let record = makeRecord()
        await store.upsertPlaylistJob(record)

        let reloaded = await DownloadStore(downloadsDirectory: directory)
        #expect(await reloaded.playlistJobs == [record])
        #expect(await reloaded.playlistJob(playlistId: "PL1") == record)
        // The aggregate replays terminal marks and keeps pending order.
        let job = try #require(await reloaded.playlistJob(playlistId: "PL1")?.job)
        #expect(job.completedVideoIds == ["a"])
        #expect(job.skippedVideoIds == ["b"])
        #expect(job.pendingVideoIds == ["c"])
        #expect(job.skippedCount == 1)
    }

    @Test("an old store without playlist-jobs.json loads zero jobs and its pending items unchanged")
    func oldStoreDecodesUnchanged() async throws {
        let directory = tempDirectory("PlaylistJobLegacy")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let legacyPending = """
            [{"videoId":"abc123","title":"Old","channelTitle":"Channel",\
            "status":"paused","partialBytes":42}]
            """
        try Data(legacyPending.utf8)
            .write(to: directory.appendingPathComponent("pending-downloads.json"))

        let store = await DownloadStore(downloadsDirectory: directory)
        #expect(await store.playlistJobs.isEmpty)
        #expect(await store.pendingItems.count == 1)
        #expect(await store.pendingItems.first?.mode == .videoAudio)
        #expect(await store.pendingItems.first?.partialBytes == 42)
    }

    @Test("upsert replaces by playlist ID and removal persists")
    func upsertAndRemove() async throws {
        let directory = tempDirectory("PlaylistJobUpsert")
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = await DownloadStore(downloadsDirectory: directory)
        let first = PersistedPlaylistJob(
            playlistId: "PL1", title: nil, mode: .videoAudio, videoIds: ["a"])
        let second = PersistedPlaylistJob(
            playlistId: "PL1", title: "Renamed", mode: .audioOnly, videoIds: ["b"])
        await store.upsertPlaylistJob(first)
        await store.upsertPlaylistJob(second)
        #expect(await store.playlistJobs.count == 1)
        #expect(await store.playlistJob(playlistId: "PL1")?.videoIds == ["b"])

        await store.removePlaylistJob(playlistId: "PL1")
        #expect(await store.playlistJobs.isEmpty)
        let reloaded = await DownloadStore(downloadsDirectory: directory)
        #expect(await reloaded.playlistJobs.isEmpty)
    }

    @Test("a minimal legacy payload decodes with safe defaults")
    func minimalPayloadDecodes() throws {
        let minimal = """
            [{"playlistId":"PL1","videoIds":["a","b"]}]
            """
        let decoded = try JSONDecoder().decode(
            [PersistedPlaylistJob].self, from: Data(minimal.utf8))
        let record = try #require(decoded.first)
        #expect(record.mode == .videoAudio)
        #expect(record.title == nil)
        #expect(record.completedVideoIds.isEmpty)
        #expect(record.skippedVideoIds.isEmpty)
        #expect(record.itemOptions.isEmpty)
        #expect(record.job.videoIds == ["a", "b"])
    }

    @Test("per-item options decode field-by-field with defaults")
    func itemOptionsDecodeDefaults() throws {
        let decoded = try JSONDecoder().decode(
            PlaylistItemOptions.self, from: Data("{\"preferredHeight\":720}".utf8))
        #expect(decoded.preferredHeight == 720)
        #expect(decoded.mode == nil)
        #expect(decoded.includeSubtitles == nil)
        #expect(decoded.preferredCaptionLanguage == nil)
    }
}

// MARK: - Launch reconciliation

@Suite("Playlist job restore on launch")
struct PlaylistJobRestoreTests {

    @Test(
        "launch reconciles: terminal stays terminal, queued re-queues with options, active downgrades to paused, failed settles"
    )
    @MainActor
    func launchReconciliation() async throws {
        let directory = tempDirectory("PlaylistJobRestore")
        defer { try? FileManager.default.removeItem(at: directory) }

        let writer = DownloadStore(downloadsDirectory: directory)
        writer.upsertPending(makePending("queued1", status: .queued))
        writer.upsertPending(makePending("active1", status: .downloading, partialBytes: 512))
        writer.upsertPending(makePending("failed1", status: .failed))
        writer.upsertPlaylistJob(
            PersistedPlaylistJob(
                playlistId: "PL1", title: "Mix", mode: .videoAudio,
                videoIds: ["done1", "skipped1", "queued1", "active1", "failed1", "gone1"],
                completedVideoIds: ["done1"],
                skippedVideoIds: ["skipped1"],
                itemOptions: ["queued1": PlaylistItemOptions(preferredHeight: 1080)],
                enqueuedAt: Date(timeIntervalSinceReferenceDate: 700_000_000)))

        // Reload: the dead process's `.downloading` record downgrades.
        let store = DownloadStore(downloadsDirectory: directory)
        #expect(store.pendingItem(for: "active1")?.status == .paused)

        let recorder = StartedItemsRecorder()
        let service = VideoDownloadService(
            api: InnerTubeAPI(), downloadStore: store, maxConcurrentDownloads: { 1 })
        service.itemDownloadHandler = { request in
            await recorder.record(videoId: request.video.id, preferredHeight: request.preferredHeight)
            return .done
        }

        let restored = try #require(service.activePlaylistJob)
        #expect(restored.completedVideoIds == ["done1"])
        #expect(restored.skippedVideoIds == ["skipped1"])
        #expect(restored.failedVideoIds == ["failed1"])
        #expect(restored.cancelledVideoIds == ["gone1"])
        #expect(service.queueItems.first { $0.videoId == "active1" }?.status == .paused)
        #expect(service.queueItems.first { $0.videoId == "failed1" }?.status == .failed(message: "Download failed"))

        #expect(await pollUntil { service.activePlaylistJob == nil && store.playlistJobs.isEmpty })
        #expect(await recorder.height(for: "queued1") == 1080)
        #expect(await recorder.didStart("active1") == false)
        #expect(service.lastPlaylistSkippedCount == 1)
        // Quiet relaunch completion: no legacy done/failed alert state.
        #expect(service.state == .idle)
        #expect(store.pendingItem(for: "queued1") == nil)
        #expect(store.pendingItem(for: "active1")?.status == .paused)
        #expect(store.pendingItem(for: "failed1")?.status == .failed)
    }

    @Test("a fully terminal record settles quietly at launch and is removed")
    @MainActor
    func fullyTerminalSettlesQuietly() async throws {
        let directory = tempDirectory("PlaylistJobTerminal")
        defer { try? FileManager.default.removeItem(at: directory) }

        let writer = DownloadStore(downloadsDirectory: directory)
        writer.upsertPlaylistJob(
            PersistedPlaylistJob(
                playlistId: "PL2", title: nil, mode: .videoAudio, videoIds: ["a", "b"],
                completedVideoIds: ["a"], skippedVideoIds: ["b"]))
        let store = DownloadStore(downloadsDirectory: directory)

        let service = VideoDownloadService(
            api: InnerTubeAPI(), downloadStore: store, maxConcurrentDownloads: { 1 })
        #expect(service.activePlaylistJob != nil)

        #expect(await pollUntil { service.activePlaylistJob == nil && store.playlistJobs.isEmpty })
        #expect(service.state == .idle)
        #expect(service.lastPlaylistSkippedCount == 1)
        #expect(service.queueItems.isEmpty)
    }

    @Test("cancelling a restored job removes its record and pending items")
    @MainActor
    func cancellingRestoredJob() async throws {
        let directory = tempDirectory("PlaylistJobCancel")
        defer { try? FileManager.default.removeItem(at: directory) }

        let writer = DownloadStore(downloadsDirectory: directory)
        writer.upsertPending(makePending("a", status: .queued))
        writer.upsertPending(makePending("b", status: .queued))
        writer.upsertPlaylistJob(
            PersistedPlaylistJob(
                playlistId: "PL3", title: "Mix", mode: .videoAudio, videoIds: ["a", "b"]))
        let store = DownloadStore(downloadsDirectory: directory)

        let gate = CancellationGate()
        let service = VideoDownloadService(
            api: InnerTubeAPI(), downloadStore: store, maxConcurrentDownloads: { 1 })
        service.itemDownloadHandler = { request in
            let videoId = request.video.id
            await withTaskCancellationHandler {
                await gate.wait(for: videoId)
            } onCancel: {
                Task { await gate.wake(videoId) }
            }
            return Task.isCancelled ? .cancelled : .done
        }

        #expect(await pollUntil { service.queueItems.contains { $0.videoId == "a" && $0.isActive } })
        service.cancelActivePlaylist()

        #expect(await pollUntil { service.activePlaylistJob == nil && store.playlistJobs.isEmpty })
        #expect(service.queueItems.isEmpty)
        #expect(store.pendingItem(for: "a") == nil)
        #expect(store.pendingItem(for: "b") == nil)
    }
}

// MARK: - Finish summary

@Suite("Playlist finish summary")
struct PlaylistFinishSummaryTests {

    @Test("archive-skip tally survives the automatic reset after done, clears on dismissal")
    @MainActor
    func summarySurvivesReset() async throws {
        let directory = tempDirectory("PlaylistSummary")
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = DownloadStore(downloadsDirectory: directory)
        let fileURL = store.destinationURL(for: "old1", mode: .videoAudio)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("media".utf8).write(to: fileURL)
        store.add(
            DownloadedVideo(
                videoId: "old1", title: "Old", channelTitle: "C", thumbnailURL: nil,
                duration: 10, fileURL: fileURL, downloadedAt: Date()))

        let service = VideoDownloadService(
            api: InnerTubeAPI(), downloadStore: store, maxConcurrentDownloads: { 2 })
        service.itemDownloadHandler = { _ in .done }

        service.downloadPlaylist(
            videos: [
                Video(id: "old1", title: "Old", channelTitle: "C", thumbnailURL: nil),
                Video(id: "new1", title: "New", channelTitle: "C", thumbnailURL: nil),
            ],
            playlistId: "PL9", title: "Mix")

        #expect(await pollUntil { service.activePlaylistJob == nil && service.state == .done })
        #expect(service.lastPlaylistSkippedCount == 1)

        // RootView/PlayerView auto-reset on `.done`; the summary must stay.
        service.reset()
        #expect(service.lastPlaylistSkippedCount == 1)

        service.dismissPlaylistSkippedSummary()
        #expect(service.lastPlaylistSkippedCount == 0)
    }
}
