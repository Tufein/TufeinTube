import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - Playlist parallel download tests (V5)
//
// Drives a real `VideoDownloadService` (injected temp-directory store, no
// network) whose item downloads are replaced by gated fake closures via
// the `itemDownloadHandler` seam. Pins:
//   - starts follow playlist order, at most the concurrency cap runs at
//     once (and parallelism really happens: the cap is reached),
//   - the cap is clamped 1...4 as today,
//   - archive-skip counting (`lastPlaylistSkippedCount`) under parallelism,
//   - cancel-all stops pending starts and cancels active items,
//   - per-item pause/resume through the queue while a job is active.
//
// No sleeps: item starts are awaited as gate events, service-state
// waits poll with `Task.yield`, and fake items block on an explicit
// release gate (or task cancellation).

/// Gate/recorder for fake playlist item downloads. Items suspend on a
/// continuation until released or woken by cancellation — no spinning,
/// so parallel test-suite load cannot starve the gate.
private actor PlaylistItemGate {
    private(set) var startedIds: [String] = []
    private(set) var maxActive = 0
    private var active = 0
    private var released: Set<String> = []
    private var releasedAll = false
    /// Transient wakes (cancellation) that arrived before the item
    /// registered its waiter; consumed by the next `wait` for that ID.
    private var woken: Set<String> = []
    private var waiters: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var startedWaiters: [(threshold: Int, continuation: CheckedContinuation<Void, Never>)] = []

    func begin(_ videoId: String) {
        startedIds.append(videoId)
        active += 1
        maxActive = max(maxActive, active)
        let reached = startedWaiters.filter { $0.threshold <= startedIds.count }
        startedWaiters.removeAll { $0.threshold <= startedIds.count }
        for waiter in reached {
            waiter.continuation.resume()
        }
    }

    /// Suspends until at least `count` items have started (event-driven,
    /// so the test does not spin the main actor waiting for starts).
    func waitUntilStarted(_ count: Int) async {
        guard startedIds.count < count else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            startedWaiters.append((threshold: count, continuation: continuation))
        }
    }

    func end(_ videoId: String) {
        active -= 1
    }

    func release(_ videoId: String) {
        released.insert(videoId)
        resumeWaiters(for: videoId)
    }

    func releaseAll() {
        releasedAll = true
        for videoId in Array(waiters.keys) {
            resumeWaiters(for: videoId)
        }
    }

    /// Wakes a waiter without releasing it (cancellation hop).
    func wake(_ videoId: String) {
        if waiters[videoId] == nil {
            woken.insert(videoId)
        }
        resumeWaiters(for: videoId)
    }

    func wait(for videoId: String) async {
        if releasedAll || released.contains(videoId) || woken.remove(videoId) != nil {
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiters[videoId, default: []].append(continuation)
        }
    }

    private func resumeWaiters(for videoId: String) {
        guard let pending = waiters.removeValue(forKey: videoId) else { return }
        for continuation in pending {
            continuation.resume()
        }
    }
}

@Suite("Playlist parallel downloads (V5)")
struct PlaylistParallelDownloadTests {

    private func tempDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("DownloadPlaylistParallel-\(UUID().uuidString)", isDirectory: true)
    }

    private func videos(_ ids: [String]) -> [Video] {
        ids.map { Video(id: $0, title: "t-\($0)", channelTitle: "c", thumbnailURL: nil) }
    }

    /// Polls a condition with yields (never a fixed delay); returns false
    /// when the condition never held within the bound. The bound is large
    /// because the full suite runs hundreds of suites in parallel and this
    /// test may wait behind many other main-actor tasks for its turns.
    private func pollUntil(_ condition: @MainActor () async -> Bool) async -> Bool {
        for _ in 0..<5_000_000 {
            if await condition() { return true }
            await Task.yield()
        }
        return false
    }

    /// Builds a service wired to the gate: each fake item records its
    /// start, suspends until released (or cancelled), then finishes.
    @MainActor
    private func makeService(
        store: DownloadStore, gate: PlaylistItemGate, cap: @escaping @Sendable () -> Int
    ) -> VideoDownloadService {
        let service = VideoDownloadService(
            api: InnerTubeAPI(), downloadStore: store, maxConcurrentDownloads: cap)
        service.itemDownloadHandler = { request in
            let videoId = request.video.id
            await gate.begin(videoId)
            if !Task.isCancelled {
                await withTaskCancellationHandler {
                    await gate.wait(for: videoId)
                } onCancel: {
                    Task { await gate.wake(videoId) }
                }
            }
            await gate.end(videoId)
            return Task.isCancelled ? .cancelled : .done
        }
        return service
    }

    @Test("starts follow playlist order up to the cap; freeing a slot starts the next item")
    @MainActor
    func fifoOrderAndCap() async throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let gate = PlaylistItemGate()
        let service = makeService(
            store: DownloadStore(downloadsDirectory: directory), gate: gate, cap: { 2 })

        service.downloadPlaylist(videos: videos(["a", "b", "c", "d", "e"]), playlistId: "PL1", title: "Mix")

        // Cap reached immediately with the first two playlist items,
        // nothing beyond it. (Order within a simultaneously-started
        // batch is scheduler-dependent; FIFO pins which item takes a
        // freed slot — asserted below.)
        await gate.waitUntilStarted(2)
        #expect(Set(await gate.startedIds) == ["a", "b"])
        #expect(await gate.maxActive == 2)

        // Completing either active item starts the FIFO head (c) next.
        await gate.release("b")
        await gate.waitUntilStarted(3)
        #expect(await gate.startedIds.last == "c")
        #expect(Set(await gate.startedIds) == ["a", "b", "c"])
        #expect(await gate.maxActive <= 2)

        await gate.releaseAll()
        #expect(await pollUntil { service.activePlaylistJob == nil && service.state == .done })
        #expect(Set(await gate.startedIds) == ["a", "b", "c", "d", "e"])
        #expect(await gate.maxActive == 2)
        #expect(service.lastPlaylistSkippedCount == 0)
        #expect(service.queueItems.isEmpty)
    }

    @Test("concurrency provider is clamped into 1...4 (99 behaves as 4)")
    @MainActor
    func capClampedToFour() async throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let gate = PlaylistItemGate()
        let service = makeService(
            store: DownloadStore(downloadsDirectory: directory), gate: gate, cap: { 99 })

        service.downloadPlaylist(videos: videos(["a", "b", "c", "d", "e", "f"]), playlistId: "PL1")

        await gate.waitUntilStarted(4)
        #expect(Set(await gate.startedIds) == ["a", "b", "c", "d"])
        await gate.releaseAll()
        #expect(await pollUntil { service.activePlaylistJob == nil && service.state == .done })
        #expect(await gate.maxActive == 4)
    }

    @Test("archive-skip counts skipped items under parallelism without starting them")
    @MainActor
    func archiveSkipUnderParallelism() async throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = DownloadStore(downloadsDirectory: directory)
        // Pre-archive "old1" with a real media file (manifest drops missing files).
        let fileURL = store.destinationURL(for: "old1", mode: .videoAudio)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("media".utf8).write(to: fileURL)
        store.add(
            DownloadedVideo(
                videoId: "old1", title: "Old", channelTitle: "C", thumbnailURL: nil,
                duration: 10, fileURL: fileURL, downloadedAt: Date()))

        let gate = PlaylistItemGate()
        let service = makeService(store: store, gate: gate, cap: { 2 })

        service.downloadPlaylist(videos: videos(["old1", "a", "b", "c"]), playlistId: "PL1")

        // old1 is skipped at its start turn; a and b fill the two slots.
        await gate.waitUntilStarted(2)
        #expect(Set(await gate.startedIds) == ["a", "b"])
        await gate.releaseAll()
        #expect(await pollUntil { service.activePlaylistJob == nil && service.state == .done })
        #expect(Set(await gate.startedIds) == ["a", "b", "c"])
        #expect(service.lastPlaylistSkippedCount == 1)
        #expect(store.isAlreadyDownloaded(videoId: "old1"))
    }

    @Test("cancel-all stops pending starts and cancels active items")
    @MainActor
    func cancelStopsPending() async throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let gate = PlaylistItemGate()
        let service = makeService(
            store: DownloadStore(downloadsDirectory: directory), gate: gate, cap: { 2 })

        service.downloadPlaylist(videos: videos(["a", "b", "c", "d"]), playlistId: "PL1")
        await gate.waitUntilStarted(2)
        #expect(Set(await gate.startedIds) == ["a", "b"])

        service.cancelActivePlaylist()

        #expect(await pollUntil { service.activePlaylistJob == nil && service.state == .idle })
        // c and d never started; their pending records are gone too.
        #expect(Set(await gate.startedIds) == ["a", "b"])
        #expect(service.queueItems.isEmpty)
    }

    @Test("a single enqueued before the job starts waits behind it instead of deadlocking it")
    @MainActor
    func singleEnqueuedDuringFetchWaitsBehindJob() async throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let gate = PlaylistItemGate()
        let service = makeService(
            store: DownloadStore(downloadsDirectory: directory), gate: gate, cap: { 1 })

        // The playlist run starts on its own task; enqueueing a single in
        // the same synchronous turn puts it in the FIFO before the job
        // (and its items) exist — the fetch-phase window.
        service.downloadPlaylist(videos: videos(["a"]), playlistId: "PL1")
        service.download(video: Video(id: "s", title: "t-s", channelTitle: "c", thumbnailURL: nil))

        // The job item starts despite the earlier single; the single waits.
        await gate.waitUntilStarted(1)
        #expect(await gate.startedIds == ["a"])
        await gate.release("a")
        // Job over (its terminal legacy state is immediately superseded by
        // the held single starting, which legitimately shows `.fetching` —
        // so only the job clearing is asserted here).
        #expect(await pollUntil { service.activePlaylistJob == nil })

        // Job over: the held single now starts (wrapper pump), then finishes.
        await gate.waitUntilStarted(2)
        #expect(await gate.startedIds == ["a", "s"])
        await gate.release("s")
        #expect(await pollUntil { service.queueItems.isEmpty && service.state == .done })
    }

    @Test("pausing an active playlist item keeps it resumable while the job completes the rest")
    @MainActor
    func pauseAndResumeWithinPlaylist() async throws {
        let directory = tempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let gate = PlaylistItemGate()
        let service = makeService(
            store: DownloadStore(downloadsDirectory: directory), gate: gate, cap: { 1 })

        service.downloadPlaylist(videos: videos(["a", "b"]), playlistId: "PL1")
        await gate.waitUntilStarted(1)
        #expect(await gate.startedIds == ["a"])

        // Pause a: it leaves the run paused (snapshot kept), b takes the slot.
        service.pauseDownload(videoId: "a")
        await gate.waitUntilStarted(2)
        #expect(await gate.startedIds == ["a", "b"])

        await gate.release("b")
        #expect(await pollUntil { service.activePlaylistJob == nil && service.state == .done })
        #expect(service.queueItems.first?.videoId == "a")
        #expect(service.queueItems.first?.status == .paused)

        // Resume re-downloads a as ordinary queue work to completion.
        service.resumeDownload(videoId: "a")
        await gate.waitUntilStarted(3)
        #expect(await gate.startedIds == ["a", "b", "a"])
        await gate.release("a")
        #expect(await pollUntil { service.queueItems.isEmpty })
    }
}
