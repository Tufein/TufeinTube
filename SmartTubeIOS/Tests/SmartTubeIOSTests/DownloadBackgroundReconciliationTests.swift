import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - Background download reconciliation tests (V5)
//
// Covers the pure seams of background-URLSession downloads:
//   - BackgroundDownloadTaskKey identifier encode/parse + staging names
//   - BackgroundDownloadReconciler: reattach (never duplicate), orphan
//     cancel, staged-direct finalize, staged-leg dedupe, loss -> paused
//   - PendingDescriptor mapping from persisted PendingDownload records
// No network, no sleeps, no shared-singleton mutation: live suspension
// behaviour is device-smoke territory (documented on
// DownloadBackgroundTransferCoordinator), so only descriptor-level logic
// is asserted here.
// The types live in SmartTubeIOS (built with ENABLE_DOWNLOADS), so this
// file is intentionally not `#if ENABLE_DOWNLOADS`-guarded.

@Suite("BackgroundDownloadTaskKey")
struct BackgroundDownloadTaskKeyTests {

    @Test("identifier round-trips video id, leg and append offset")
    func roundTrip() {
        for key in [
            BackgroundDownloadTaskKey(videoId: "dQw4w9WgXcQ", leg: .direct, appendOffset: 0),
            BackgroundDownloadTaskKey(videoId: "dQw4w9WgXcQ", leg: .direct, appendOffset: 12345),
            BackgroundDownloadTaskKey(videoId: "abc-XYZ_09", leg: .adaptiveVideo, appendOffset: 0),
            BackgroundDownloadTaskKey(videoId: "abc-XYZ_09", leg: .adaptiveAudio, appendOffset: 0),
        ] {
            #expect(BackgroundDownloadTaskKey.parse(identifier: key.identifier) == key)
        }
    }

    @Test("ids with separator-like characters cannot collide or break parsing")
    func hostileIds() {
        // Percent-encoded stems keep "." and "%" out of the identifier, so a
        // hostile id parses back to itself and never to another video's key.
        let dotted = BackgroundDownloadTaskKey(videoId: "a.b%c", leg: .direct, appendOffset: 7)
        #expect(BackgroundDownloadTaskKey.parse(identifier: dotted.identifier) == dotted)
        let other = BackgroundDownloadTaskKey(videoId: "a", leg: .direct, appendOffset: 7)
        #expect(dotted.identifier != other.identifier)
    }

    @Test("foreign or malformed identifiers do not parse")
    func rejectsGarbage() {
        #expect(BackgroundDownloadTaskKey.parse(identifier: "") == nil)
        #expect(BackgroundDownloadTaskKey.parse(identifier: "com.tufein.tube.app.downloads") == nil)
        #expect(BackgroundDownloadTaskKey.parse(identifier: "v5bg1.abc.direct") == nil)
        #expect(BackgroundDownloadTaskKey.parse(identifier: "v5bg1.abc.bogus.0") == nil)
        #expect(BackgroundDownloadTaskKey.parse(identifier: "v5bg1.abc.direct.-1") == nil)
        #expect(BackgroundDownloadTaskKey.parse(identifier: "v5bg1.abc.direct.x") == nil)
        #expect(BackgroundDownloadTaskKey.parse(identifier: "v5bg2.abc.direct.0") == nil)
        // Plaintext (unencoded) stem: the re-encode check must reject it.
        #expect(BackgroundDownloadTaskKey.parse(identifier: "v5bg1.a-b.direct.0") == nil)
    }

    @Test("staging filenames are deterministic and leg-specific")
    func stagingNames() {
        let video = BackgroundDownloadTaskKey(videoId: "vid1", leg: .adaptiveVideo, appendOffset: 0)
        let audio = BackgroundDownloadTaskKey(videoId: "vid1", leg: .adaptiveAudio, appendOffset: 0)
        let direct = BackgroundDownloadTaskKey(videoId: "vid1", leg: .direct, appendOffset: 99)
        #expect(
            BackgroundDownloadTaskKey.stagingFileName(for: video)
                != BackgroundDownloadTaskKey.stagingFileName(for: audio))
        // Offset is not part of the staging name: a retry overwrites in place.
        let directRetry = BackgroundDownloadTaskKey(videoId: "vid1", leg: .direct, appendOffset: 0)
        #expect(
            BackgroundDownloadTaskKey.stagingFileName(for: direct)
                == BackgroundDownloadTaskKey.stagingFileName(for: directRetry))
        #expect(BackgroundDownloadTaskKey.stagingFileName(for: direct).hasSuffix(".staged"))
    }

    @Test("task state mapping")
    func stateMapping() {
        #expect(BackgroundTaskDescriptor.State(.running) == .running)
        #expect(BackgroundTaskDescriptor.State(.suspended) == .suspended)
        #expect(BackgroundTaskDescriptor.State(.canceling) == .canceling)
    }
}

@Suite("BackgroundDownloadReconciler")
struct BackgroundDownloadReconcilerTests {

    private func pending(
        _ videoId: String,
        status: PendingDownloadStatus,
        partialBytes: Int64 = 0,
        supportsRangeResume: Bool = false
    ) -> BackgroundDownloadReconciler.PendingDescriptor {
        BackgroundDownloadReconciler.PendingDescriptor(
            videoId: videoId, status: status,
            partialBytes: partialBytes, supportsRangeResume: supportsRangeResume)
    }

    private func task(
        _ videoId: String, leg: DownloadBackgroundLeg = .direct, offset: Int64 = 0,
        state: BackgroundTaskDescriptor.State = .running
    ) -> BackgroundTaskDescriptor {
        BackgroundTaskDescriptor(
            key: BackgroundDownloadTaskKey(videoId: videoId, leg: leg, appendOffset: offset),
            state: state, bytesReceived: 10, bytesExpected: 100)
    }

    private func key(
        _ videoId: String, leg: DownloadBackgroundLeg = .direct, offset: Int64 = 0
    ) -> BackgroundDownloadTaskKey {
        BackgroundDownloadTaskKey(videoId: videoId, leg: leg, appendOffset: offset)
    }

    @Test("a live task for a pending item reattaches — and is never duplicated")
    func reattach() {
        let actions = BackgroundDownloadReconciler.actions(
            pending: [pending("v1", status: .paused, partialBytes: 50, supportsRangeResume: true)],
            discovered: [task("v1", offset: 50)],
            completedKeys: [])
        #expect(actions == [.reattachTask(key: key("v1", offset: 50))])
    }

    @Test("both adaptive legs reattach for one pending item")
    func reattachBothLegs() {
        let actions = BackgroundDownloadReconciler.actions(
            pending: [pending("v1", status: .downloading)],
            discovered: [
                task("v1", leg: .adaptiveAudio),
                task("v1", leg: .adaptiveVideo),
            ],
            completedKeys: [])
        #expect(actions.contains(.reattachTask(key: key("v1", leg: .adaptiveVideo))))
        #expect(actions.contains(.reattachTask(key: key("v1", leg: .adaptiveAudio))))
        #expect(actions.count == 2)
    }

    @Test("tasks without a live pending item are cancelled as orphans")
    func orphanTasksCancelled() {
        // No pending record at all (finished/removed while we were dead).
        #expect(
            BackgroundDownloadReconciler.actions(
                pending: [], discovered: [task("gone")], completedKeys: [])
                == [.cancelOrphanedTask(key: key("gone"))])
        // Failed pending item: its bytes must not resurrect without a retry.
        #expect(
            BackgroundDownloadReconciler.actions(
                pending: [pending("v1", status: .failed)],
                discovered: [task("v1")], completedKeys: [])
                == [.cancelOrphanedTask(key: key("v1"))])
    }

    @Test("a completed direct transfer finalizes from staging; legs wait for resume")
    func completedStaging() {
        let direct = BackgroundDownloadReconciler.actions(
            pending: [pending("v1", status: .paused)],
            discovered: [],
            completedKeys: [key("v1", offset: 50)])
        #expect(direct == [.finalizeStagedDirect(key: key("v1", offset: 50))])

        let legs = BackgroundDownloadReconciler.actions(
            pending: [pending("v1", status: .paused)],
            discovered: [],
            completedKeys: [key("v1", leg: .adaptiveVideo), key("v1", leg: .adaptiveAudio)])
        // One deduped action per video, never a finalize.
        #expect(legs == [.stagedLegsAwaitingResume(videoId: "v1")])
    }

    @Test("completed staging for a failed/missing item is dropped, not finalized")
    func completedOrphanDropped() {
        #expect(
            BackgroundDownloadReconciler.actions(
                pending: [pending("v1", status: .failed)],
                discovered: [], completedKeys: [key("v1")])
                == [.cancelOrphanedTask(key: key("v1"))])
    }

    @Test("lost tasks leave paused-with-partial; queued and failed stay silent")
    func lossFallsBackToExistingRules() {
        let actions = BackgroundDownloadReconciler.actions(
            pending: [
                pending("paused", status: .paused, partialBytes: 500, supportsRangeResume: true),
                pending("noRange", status: .paused, partialBytes: 500),
                pending("dead", status: .downloading, partialBytes: 5),
                pending("queued", status: .queued),
                pending("failed", status: .failed),
            ],
            discovered: [],
            completedKeys: [])
        #expect(actions.contains(.awaitResumeAfterLoss(videoId: "paused")))
        #expect(actions.contains(.awaitResumeAfterLoss(videoId: "noRange")))
        #expect(actions.contains(.awaitResumeAfterLoss(videoId: "dead")))
        // Queued items are pumped by restorePendingItems; failed await retry.
        #expect(!actions.contains(.awaitResumeAfterLoss(videoId: "queued")))
        #expect(!actions.contains(.awaitResumeAfterLoss(videoId: "failed")))
    }

    @Test("a pending item covered by a task gets no loss action")
    func coveredItemNotLost() {
        let actions = BackgroundDownloadReconciler.actions(
            pending: [pending("v1", status: .paused, partialBytes: 10)],
            discovered: [task("v1", state: .suspended)],
            completedKeys: [])
        #expect(actions == [.reattachTask(key: key("v1"))])
    }

    @Test("empty inputs produce no actions")
    func empty() {
        #expect(
            BackgroundDownloadReconciler.actions(pending: [], discovered: [], completedKeys: [])
                .isEmpty)
    }

    @Test("descriptor mapping carries the persisted resume facts")
    func descriptorMapping() {
        let record = PendingDownload(
            videoId: "v9", title: "T", channelTitle: "C", thumbnailURL: nil, duration: 1,
            mode: .audioOnly, status: .paused, partialBytes: 777,
            supportsRangeResume: true, expectedTotalBytes: 1000)
        let descriptor = BackgroundDownloadReconciler.PendingDescriptor(record)
        #expect(descriptor.videoId == "v9")
        #expect(descriptor.status == .paused)
        #expect(descriptor.partialBytes == 777)
        #expect(descriptor.supportsRangeResume)
    }
}
