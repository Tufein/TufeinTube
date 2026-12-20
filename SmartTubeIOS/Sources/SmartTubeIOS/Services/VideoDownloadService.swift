// Downloading is compiled out (App Store guideline 5.2.3). Define ENABLE_DOWNLOADS to build it.
#if ENABLE_DOWNLOADS
import AVFoundation
import Foundation
import Observation
import SmartTubeIOSCore
import os

#if canImport(ImageIO)
import ImageIO
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

#if os(iOS)
import Photos
#endif
#if os(iOS)
@preconcurrency import ActivityKit
#endif

private let downloadLog = CrashlyticsLogger(category: "Download")

// MARK: - VideoDownloadService
//
// Downloads a YouTube video stream to the device's Photos library (and,
// for audio-only mode, only to the in-app DownloadStore as .m4a).
// Uses InnerTubeAPI to resolve the best stream URL, then downloads the
// file to a temp location before saving it via PHPhotoLibrary. Video
// downloads also save the preferred caption track as a `<videoId>.vtt`
// sidecar next to the stored media, and whole playlists can be queued
// sequentially via `downloadPlaylist(...)`. Trigger buttons for the
// playlist/audio-only entry points live in playlist/player/card views
// (outside this file's scope); the APIs here are ready for them.

@MainActor
@Observable
public final class VideoDownloadService {

    // MARK: - State

    public enum DownloadState: Equatable {
        case idle
        case fetching
        case downloading(progress: Double)
        case saving
        case done
        case failed(String)

        public var isActive: Bool {
            switch self {
            case .fetching, .downloading, .saving: return true
            default: return false
            }
        }
    }

    /// Observable per-download queue row (W15): one entry per pending item
    /// (queued, active, paused or failed), in enqueue order. `DownloadsView`
    /// renders pause/resume/retry/cancel controls from these snapshots; the
    /// authoritative record (including across app restarts) is the matching
    /// `PendingDownload` in `DownloadStore`.
    public struct QueueItemSnapshot: Identifiable, Equatable, Sendable {
        public enum Status: Equatable, Sendable {
            case queued
            case active(progress: Double)
            case paused
            case failed(message: String)
        }

        public var id: String { videoId }
        public let videoId: String
        public let title: String
        public let mode: DownloadMode
        public var status: Status
        /// Bytes kept in the `.partial` file for this item (paused/failed).
        public var partialBytes: Int64
        /// Whether a resume may attempt an HTTP Range append (the initial
        /// response advertised `Accept-Ranges: bytes`). `false` = resume
        /// honestly restarts from byte 0.
        public var supportsRangeResume: Bool

        public var isActive: Bool {
            if case .active = status { return true }
            return false
        }
    }

    /// Current queue rows (queued/active/paused/failed), enqueue order.
    public private(set) var queueItems: [QueueItemSnapshot] = []

    public private(set) var state: DownloadState = .idle

    /// Active playlist download (aggregate progress), or `nil` for single
    /// downloads / when idle. Read by `DownloadsView` for its group header.
    public private(set) var activePlaylistJob: PlaylistDownloadJob?

    /// Video currently being downloaded (single or playlist item).
    public private(set) var currentVideoId: String?
    public private(set) var currentVideoTitle: String?

    /// How many videos the most recently finished playlist job skipped
    /// because they were already in the download archive (V4). The job
    /// itself carries the per-item list while it runs; this published
    /// count is the finish-time summary surface (the job is cleared when
    /// the run ends). `reset()` clears it with the other legacy state.
    public private(set) var lastPlaylistSkippedCount = 0

    /// Cumulative queue items skipped at dequeue time because a finished
    /// download already existed (V4, restored/re-queued work only — fresh
    /// single downloads are never skipped). Diagnostic/integrator surface.
    public private(set) var queueSkippedCount = 0

    /// Aggregate playlist progress (0...1), including the in-flight item's
    /// own fraction; 0 when no playlist download is active.
    public var playlistOverallProgress: Double {
        guard let job = activePlaylistJob else { return 0 }
        let current: Double
        switch state {
        case .downloading(let progress): current = progress
        case .saving: current = 1
        default: current = 0
        }
        return job.overallProgress(currentItemProgress: current)
    }

    // MARK: - Private

    /// One video's worth of work, shared by the single-download and
    /// playlist paths so both get identical stream/subtitle/store handling.
    private struct DownloadRequest: Sendable {
        let video: Video
        let mode: DownloadMode
        let includeSubtitles: Bool
        let preferredCaptionLanguage: String?
        /// Per-download format choice (W17): the exact video height the
        /// user picked in the format picker, or nil for the historic
        /// selection (best muxed, else best adaptive merge). In-memory
        /// only — the persisted `PendingDownload` record is unchanged, so
        /// a pause/resume or app-restart retry re-resolves with default
        /// selection rather than resurrecting a stale rendition choice.
        let preferredHeight: Int?
        let playlistId: String?
        let playlistTitle: String?
        /// V4 archive skip: when true, the queue pump skips this item at
        /// dequeue time if a finished download already exists in the store.
        /// Only queue-originated work (restored/re-queued pending items and
        /// playlist items) sets this; a fresh single-video `download(...)`
        /// keeps today's behaviour and re-downloads even when an entry
        /// already exists.
        var skipIfAlreadyDownloaded = false
    }

    private enum ItemOutcome: Sendable, Equatable {
        case done
        case failed(String)
        case cancelled
    }

    /// One client whose player info may yield a downloadable stream.
    private struct ClientCandidate: Sendable {
        let label: String
        let userAgent: String
        let fetch: @Sendable () async throws -> PlayerInfo
    }

    private let api: InnerTubeAPI

    /// Store receiving finished downloads and tracking pending queue items.
    /// Injected so tests never touch the shared singleton (parallel-safe).
    private let downloadStore: DownloadStore

    /// Live concurrency limit source, re-read on every pump so a Settings
    /// change applies without restarting the service. Default reads
    /// `AppSettings.load().downloadMaxConcurrentDownloads`, clamped 1...4
    /// by the scheduler at use time.
    private let maxConcurrentDownloadsProvider: @Sendable () -> Int

    /// FIFO + concurrency decisions (pure logic in Core); this service owns
    /// the tasks, the scheduler only decides who may start next.
    private var scheduler = DownloadQueueScheduler()

    /// Requests waiting for a free slot, keyed by video ID.
    private var waitingRequests: [String: DownloadRequest] = [:]

    /// Running single-download tasks, keyed by video ID. A playlist job
    /// instead occupies `downloadTask` (`playlistActive`) and blocks the
    /// pump. NOTE: enforcement is per service instance — the app builds a
    /// small number of instances (player + card service); downloads started
    /// through different instances are not jointly bounded.
    private var activeItemTasks: [String: Task<ItemOutcome, Never>] = [:]

    /// IDs the user paused: a `.cancelled` outcome for one of these is a
    /// pause (partial kept), not a cancel (partial deleted).
    private var pauseRequestedIds: Set<String> = []

    /// Last single-item outcome, republished as legacy `state` only once
    /// the queue fully drains — publishing `.done`/`.failed` mid-queue would
    /// trigger RootView/PlayerView alert+`reset()` and cancel the rest.
    private var lastDrainedOutcome: ItemOutcome?

    /// Whether a playlist job currently occupies the service (pump blocked).
    private var playlistActive = false

    private var downloadTask: Task<Void, Never>?

    /// In-flight playlist item, cancellable independently of the loop task
    /// so "cancel this video" skips one item while "cancel playlist" (which
    /// also cancels `downloadTask`) stops the whole job.
    @ObservationIgnored
    private var currentItemTask: Task<ItemOutcome, Never>?

    #if os(iOS)
    @available(iOS 16.1, *)
    @ObservationIgnored
    private var liveActivity: Activity<DownloadActivityAttributes>?
    #endif

    /// URLSession used for all YouTube CDN downloads.
    /// httpAdditionalHeaders cannot override User-Agent on iOS — must use URLRequest.setValue.
    private static let cdnSession = URLSession(configuration: .default)

    /// Builds a URLRequest for a YouTube CDN URL.
    /// - `alr=yes` signals the CDN to respond with the full stream rather than an
    ///   initial probe chunk. Without it, adaptive-stream URLs often return 403.
    /// - `userAgent` must match the client that signed the URL (`c=` parameter):
    ///   Web → desktop Chrome, TV-auth → Cobalt, iOS → native iOS app UA.
    nonisolated private static func cdnRequest(
        for url: URL, userAgent: String = InnerTubeClients.iOS.userAgent
    ) -> URLRequest {
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var queryItems = components?.queryItems ?? []
        if !queryItems.contains(where: { $0.name == "alr" }) {
            queryItems.append(URLQueryItem(name: "alr", value: "yes"))
        }
        components?.queryItems = queryItems
        let finalURL = components?.url ?? url
        var req = URLRequest(url: finalURL)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return req
    }

    // MARK: - Init

    public init(
        api: InnerTubeAPI = InnerTubeAPI(),
        downloadStore: DownloadStore? = nil,
        maxConcurrentDownloads: (@Sendable () -> Int)? = nil
    ) {
        self.api = api
        self.downloadStore = downloadStore ?? .shared
        self.maxConcurrentDownloadsProvider =
            maxConcurrentDownloads ?? { AppSettings.load().clampedDownloadMaxConcurrentDownloads }
        restorePendingItems()
    }

    // MARK: - Public

    /// Downloads one video. Existing call sites (`download(video:)`) keep
    /// compiling: defaults are video+audio with a best-effort subtitle
    /// sidecar. `mode: .audioOnly` stores only the adaptive audio track
    /// (`.m4a`, no Photos save); see `DownloadMode.streamURL(in:)`.
    ///
    /// `preferredHeight` (W17, default nil) is the per-download format
    /// picker's choice: stream selection is constrained to that exact
    /// height (muxed first, then the adaptive merge at that height),
    /// instead of the historic best-available pick. Nil keeps today's
    /// behavior byte-for-byte, and `.audioOnly` ignores the height.
    public func download(
        video: Video,
        mode: DownloadMode = .videoAudio,
        includeSubtitles: Bool = true,
        preferredCaptionLanguage: String? = nil,
        preferredHeight: Int? = nil
    ) {
        // Single-video semantics are deliberately unchanged by the V4
        // archive skip: an explicit single download of an already-downloaded
        // video still downloads again (replacing the store entry), exactly
        // as before. Only playlist items and restored/re-queued queue work
        // skip (see `skipIfAlreadyDownloaded` on `DownloadRequest`).
        let request = DownloadRequest(
            video: video,
            mode: mode,
            includeSubtitles: includeSubtitles,
            preferredCaptionLanguage: preferredCaptionLanguage,
            preferredHeight: preferredHeight,
            playlistId: nil,
            playlistTitle: nil,
            skipIfAlreadyDownloaded: false
        )
        enqueue(request)
    }

    /// Resolves the format picker's options for one video (W17) using the
    /// same player-info fetches the download pipeline itself uses — Web
    /// (`fetchPlayerInfoForDownload`, the direct-muxed candidate) and
    /// Android (`fetchPlayerInfoAndroid`, the adaptive-merge and
    /// audio-only candidate). No new network shapes. A client that fails
    /// simply contributes no formats; when neither resolves, the result
    /// is honestly empty and the picker shows its unavailable state.
    public func fetchDownloadFormatOptions(videoId: String) async -> DownloadFormatAvailability {
        async let webInfo = try? api.fetchPlayerInfoForDownload(videoId: videoId)
        async let androidInfo = try? api.fetchPlayerInfoAndroid(videoId: videoId)
        let (web, android) = await (webInfo, androidInfo)
        return DownloadFormatOptions.availability(webInfo: web, androidInfo: android)
    }

    /// Outcome of `saveThumbnailToPhotos(video:)`, surfaced to the card
    /// menu's alert (same pattern as the Watch Later actions).
    public enum ThumbnailSaveOutcome: Equatable, Sendable {
        case saved
        case failed(String)
    }

    /// Saves the video's best thumbnail (existing thumbnail pipeline /
    /// cache chain, see `DownloadMetadataEmbedder.artworkJPEGData`) to
    /// the Photos library. Never touches the download queue/store.
    public func saveThumbnailToPhotos(video: Video) async -> ThumbnailSaveOutcome {
        guard await requestPhotoAddAccess() else {
            return .failed("Photo library access is required to save the thumbnail")
        }
        guard let artworkData = await DownloadMetadataEmbedder.artworkJPEGData(for: video) else {
            return .failed("No thumbnail available for this video")
        }
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(video.id)-thumbnail.jpg")
        do {
            try artworkData.write(to: fileURL, options: .atomic)
            try await saveImageToPhotoLibrary(fileURL: fileURL)
            try? FileManager.default.removeItem(at: fileURL)
            downloadLog.notice("[download] ✅ thumbnail saved to Photos \(video.id)")
            return .saved
        } catch {
            try? FileManager.default.removeItem(at: fileURL)
            let nsErr = error as NSError
            downloadLog.error(
                "[download] ❌ thumbnail save failed: domain=\(nsErr.domain) code=\(nsErr.code) desc=\(nsErr.localizedDescription)"
            )
            if nsErr.domain == "PHPhotosErrorDomain" {
                return .failed(
                    "Could not save to Photos. Please check Settings → Privacy & Security → Photos and allow SmartTube to add photos."
                )
            }
            return .failed(error.localizedDescription)
        }
    }

    /// Adds (or re-queues, for a paused/failed item) one download at the
    /// back of the FIFO and pumps: it starts immediately when a concurrency
    /// slot is free, otherwise when one frees up. A pending record is
    /// persisted first so the item is resumable across an app restart;
    /// already queued/active IDs are ignored (no double downloads).
    private func enqueue(_ request: DownloadRequest) {
        let videoId = request.video.id
        if scheduler.contains(videoId) { return }
        let existing = downloadStore.pendingItem(for: videoId)
        downloadStore.upsertPending(
            PendingDownload(
                videoId: videoId,
                title: request.video.title,
                channelTitle: request.video.channelTitle,
                thumbnailURL: request.video.thumbnailURL,
                duration: request.video.duration ?? 0,
                mode: request.mode,
                status: .queued,
                partialBytes: existing?.partialBytes ?? 0,
                supportsRangeResume: existing?.supportsRangeResume ?? false,
                expectedTotalBytes: existing?.expectedTotalBytes,
                errorMessage: nil,
                playlistId: request.playlistId,
                playlistTitle: request.playlistTitle,
                includeSubtitles: request.includeSubtitles,
                preferredCaptionLanguage: request.preferredCaptionLanguage,
                enqueuedAt: existing?.enqueuedAt ?? Date()
            ))
        waitingRequests[videoId] = request
        scheduler.enqueue(videoId)
        upsertSnapshot(
            videoId: videoId, title: request.video.title, mode: request.mode, status: .queued)
        pumpQueue()
    }

    /// Starts waiting downloads while slots are free (and no playlist job
    /// occupies the service). When the last active item settles with nothing
    /// waiting, the aggregate outcome is published to legacy `state`.
    private func pumpQueue() {
        scheduler.setMaxConcurrentDownloads(maxConcurrentDownloadsProvider())
        if !playlistActive {
            while scheduler.canStartMore, let videoId = scheduler.dequeueNextToStart(),
                let request = waitingRequests.removeValue(forKey: videoId)
            {
                // V4 archive skip, decided at dequeue time: restored /
                // re-queued work whose video meanwhile reached the store as
                // a finished download has nothing left to do. The pending
                // record, snapshot and any stale partial are consumed like
                // a completed item; the drained outcome is `.done` (the
                // archive goal state), and the freed slot starts the next
                // waiting item. Fresh single downloads never reach this
                // branch (`skipIfAlreadyDownloaded` is false for them).
                if request.skipIfAlreadyDownloaded,
                    downloadStore.isAlreadyDownloaded(videoId: videoId)
                {
                    scheduler.finish(videoId)
                    deletePartialFile(videoId: videoId)
                    downloadStore.removePending(videoId: videoId)
                    removeSnapshot(videoId: videoId)
                    queueSkippedCount += 1
                    lastDrainedOutcome = .done
                    downloadLog.notice(
                        "[download] queue item skipped (already downloaded) \(videoId)")
                    continue
                }
                startItem(request)
            }
        }
        syncLegacyCurrentVideo()
        if !playlistActive, activeItemTasks.isEmpty, scheduler.pendingIds.isEmpty {
            publishDrainedOutcomeIfNeeded()
        }
    }

    /// Legacy single-download surface (`currentVideoId`/`currentVideoTitle`)
    /// tracks the longest-running active item; `state` keeps its historic
    /// meaning for the alert/reset observers in RootView/PlayerView.
    private func syncLegacyCurrentVideo() {
        let headId = scheduler.activeIds.first
        currentVideoId = headId
        currentVideoTitle = headId.flatMap { id in queueItems.first { $0.videoId == id }?.title }
        if let headId, !state.isActive {
            state = .fetching
            _ = headId
        }
    }

    private func publishDrainedOutcomeIfNeeded() {
        guard let outcome = lastDrainedOutcome else { return }
        lastDrainedOutcome = nil
        switch outcome {
        case .done:
            state = .done
            #if os(iOS)
            if #available(iOS 16.1, *) {
                Task { [weak self] in await self?.endLiveActivity(phase: .done) }
            }
            #endif
        case .failed(let message):
            state = .failed(message)
            #if os(iOS)
            if #available(iOS 16.1, *) {
                Task { [weak self] in await self?.endLiveActivity(phase: .failed) }
            }
            #endif
        case .cancelled:
            state = .idle
            #if os(iOS)
            if #available(iOS 16.1, *) {
                Task { [weak self] in await self?.endLiveActivity(phase: .failed) }
            }
            #endif
        }
    }

    /// Runs one dequeued item and routes its outcome through `finishItem`.
    private func startItem(_ request: DownloadRequest) {
        let videoId = request.video.id
        let isFirstActive = activeItemTasks.isEmpty
        setPendingStatus(videoId: videoId, status: .downloading, errorMessage: nil)
        let pending = downloadStore.pendingItem(for: videoId)
        upsertSnapshot(
            videoId: videoId, title: request.video.title, mode: request.mode,
            status: .active(progress: 0),
            partialBytes: pending?.partialBytes ?? 0,
            supportsRangeResume: pending?.supportsRangeResume ?? false)
        if isFirstActive {
            #if os(iOS)
            if #available(iOS 16.1, *) {
                startLiveActivity(video: request.video)
            }
            #endif
        }
        let task = Task { [weak self] () -> ItemOutcome in
            guard let self else { return .cancelled }
            let outcome = await performItemDownload(request)
            finishItem(videoId: videoId, outcome: outcome)
            return outcome
        }
        activeItemTasks[videoId] = task
    }

    /// Terminal bookkeeping for one item: frees its slot, records
    /// done/failed/paused/cancelled honestly (pause keeps the partial file,
    /// cancel deletes it), then pumps the next waiting download.
    private func finishItem(videoId: String, outcome: ItemOutcome) {
        activeItemTasks[videoId] = nil
        scheduler.finish(videoId)
        let wasPauseRequested = pauseRequestedIds.remove(videoId) != nil
        switch outcome {
        case .done:
            downloadStore.removePending(videoId: videoId)
            deletePartialFile(videoId: videoId)
            removeSnapshot(videoId: videoId)
            lastDrainedOutcome = .done
        case .failed(let message):
            setPendingStatus(videoId: videoId, status: .failed, errorMessage: message)
            if var item = downloadStore.pendingItem(for: videoId) {
                item.status = .failed
                item.errorMessage = message
                upsertSnapshot(
                    videoId: videoId, title: item.title, mode: item.mode,
                    status: .failed(message: message),
                    partialBytes: item.partialBytes,
                    supportsRangeResume: item.supportsRangeResume)
            }
            lastDrainedOutcome = .failed(message)
        case .cancelled where wasPauseRequested:
            // Stream playback stopped here: the `.partial` file and its
            // recorded byte count stay on disk for a later resume.
            if let item = downloadStore.pendingItem(for: videoId) {
                var paused = item
                paused.status = .paused
                paused.errorMessage = nil
                downloadStore.upsertPending(paused)
                upsertSnapshot(
                    videoId: videoId, title: paused.title, mode: paused.mode, status: .paused,
                    partialBytes: paused.partialBytes,
                    supportsRangeResume: paused.supportsRangeResume)
            }
            lastDrainedOutcome = .cancelled
        case .cancelled:
            downloadStore.removePending(videoId: videoId)
            deletePartialFile(videoId: videoId)
            removeSnapshot(videoId: videoId)
            lastDrainedOutcome = .cancelled
        }
        pumpQueue()
    }

    // MARK: Queue controls (pause / resume / retry / cancel)

    /// Pauses one download. Active items are cancelled cooperatively: the
    /// stream loop flushes and keeps the `.partial` file plus a persisted
    /// `.paused` record (with whether Range resume is possible). Waiting
    /// items are simply held out of the FIFO. Pausing an adaptive-merge
    /// download keeps no media bytes (that path downloads via
    /// `URLSession.download`, whose temp file is deleted on cancel) —
    /// resume then honestly restarts that item from byte 0.
    public func pauseDownload(videoId: String) {
        if scheduler.pendingIds.contains(videoId) {
            scheduler.remove(videoId)
            waitingRequests[videoId] = nil
            if let item = downloadStore.pendingItem(for: videoId) {
                var paused = item
                paused.status = .paused
                downloadStore.upsertPending(paused)
                upsertSnapshot(
                    videoId: videoId, title: paused.title, mode: paused.mode, status: .paused,
                    partialBytes: paused.partialBytes,
                    supportsRangeResume: paused.supportsRangeResume)
            }
            pumpQueue()
        } else if let task = activeItemTasks[videoId] {
            pauseRequestedIds.insert(videoId)
            task.cancel()
        }
    }

    /// Resumes a paused download: re-queues it (back of the FIFO). The fresh
    /// attempt re-resolves the stream URL, then appends to the kept partial
    /// ONLY via a verified Range response (see `DownloadResumePolicy`);
    /// otherwise it restarts from byte 0 with an honest fresh progress.
    public func resumeDownload(videoId: String) {
        requeue(videoId: videoId)
    }

    /// Retries a failed (or paused) download: clears the failure state and
    /// re-queues it at the back of the FIFO, keeping any partial bytes a
    /// verified Range resume can reuse.
    public func retryDownload(videoId: String) {
        requeue(videoId: videoId)
    }

    /// Cancels one download by ID: waiting items are removed outright
    /// (pending record + partial file deleted); active items are cancelled
    /// and `finishItem` removes their records. The freed slot starts the
    /// next waiting download.
    public func cancelDownload(videoId: String) {
        pauseRequestedIds.remove(videoId)
        if let task = activeItemTasks[videoId] {
            task.cancel()
            return
        }
        scheduler.remove(videoId)
        waitingRequests[videoId] = nil
        downloadStore.removePending(videoId: videoId)
        deletePartialFile(videoId: videoId)
        removeSnapshot(videoId: videoId)
        pumpQueue()
    }

    private func requeue(videoId: String) {
        guard !scheduler.contains(videoId), activeItemTasks[videoId] == nil,
            let item = downloadStore.pendingItem(for: videoId)
        else { return }
        pauseRequestedIds.remove(videoId)
        var queued = item
        queued.status = .queued
        queued.errorMessage = nil
        downloadStore.upsertPending(queued)
        waitingRequests[videoId] = DownloadRequest(
            video: item.video,
            mode: item.mode,
            includeSubtitles: item.includeSubtitles,
            preferredCaptionLanguage: item.preferredCaptionLanguage,
            preferredHeight: nil,
            playlistId: item.playlistId,
            playlistTitle: item.playlistTitle,
            // Re-queued work is queue work, not a fresh single download:
            // the pump may skip it when the video reached the archive
            // while this item waited (V4).
            skipIfAlreadyDownloaded: true)
        scheduler.enqueue(videoId)
        upsertSnapshot(
            videoId: videoId, title: item.title, mode: item.mode, status: .queued,
            partialBytes: item.partialBytes, supportsRangeResume: item.supportsRangeResume)
        pumpQueue()
    }

    /// Restores persisted pending items on init: queued items re-enter the
    /// FIFO and pump (slots may be free), paused/failed items are shown
    /// resumable. Items left `.downloading` by a dead process were already
    /// downgraded to `.paused` by `DownloadStore` on load.
    private func restorePendingItems() {
        for item in downloadStore.pendingItems {
            switch item.status {
            case .queued:
                waitingRequests[item.videoId] = DownloadRequest(
                    video: item.video,
                    mode: item.mode,
                    includeSubtitles: item.includeSubtitles,
                    preferredCaptionLanguage: item.preferredCaptionLanguage,
                    preferredHeight: nil,
                    playlistId: item.playlistId,
                    playlistTitle: item.playlistTitle,
                    skipIfAlreadyDownloaded: true)
                scheduler.enqueue(item.videoId)
                upsertSnapshot(
                    videoId: item.videoId, title: item.title, mode: item.mode, status: .queued,
                    partialBytes: item.partialBytes,
                    supportsRangeResume: item.supportsRangeResume)
            case .downloading, .paused:
                upsertSnapshot(
                    videoId: item.videoId, title: item.title, mode: item.mode, status: .paused,
                    partialBytes: item.partialBytes,
                    supportsRangeResume: item.supportsRangeResume)
            case .failed:
                upsertSnapshot(
                    videoId: item.videoId, title: item.title, mode: item.mode,
                    status: .failed(message: item.errorMessage ?? "Download failed"),
                    partialBytes: item.partialBytes,
                    supportsRangeResume: item.supportsRangeResume)
            }
        }
        if !scheduler.pendingIds.isEmpty {
            Task { [weak self] in self?.pumpQueue() }
        }
    }

    // MARK: Queue bookkeeping helpers

    private func setPendingStatus(
        videoId: String, status: PendingDownloadStatus, errorMessage: String?
    ) {
        guard var item = downloadStore.pendingItem(for: videoId) else { return }
        item.status = status
        item.errorMessage = errorMessage
        downloadStore.upsertPending(item)
    }

    /// Persists stream metadata captured from a live response (Accept-Ranges
    /// support, total length, bytes flushed so far) so pause/resume after a
    /// cancel/restart uses only values the server actually advertised.
    private func updatePendingStreamMeta(
        videoId: String,
        partialBytes: Int64,
        supportsRangeResume: Bool,
        expectedTotalBytes: Int64?
    ) {
        guard var item = downloadStore.pendingItem(for: videoId) else { return }
        item.partialBytes = partialBytes
        item.supportsRangeResume = supportsRangeResume
        item.expectedTotalBytes = expectedTotalBytes
        downloadStore.upsertPending(item)
        if let index = queueItems.firstIndex(where: { $0.videoId == videoId }) {
            queueItems[index].partialBytes = partialBytes
            queueItems[index].supportsRangeResume = supportsRangeResume
        }
    }

    private func updateItemProgress(videoId: String, progress: Double) {
        if let index = queueItems.firstIndex(where: { $0.videoId == videoId }) {
            queueItems[index].status = .active(progress: min(max(progress, 0), 1))
        }
        if currentVideoId == videoId {
            state = .downloading(progress: min(max(progress, 0), 1))
        }
    }

    private func upsertSnapshot(
        videoId: String,
        title: String,
        mode: DownloadMode,
        status: QueueItemSnapshot.Status,
        partialBytes: Int64 = 0,
        supportsRangeResume: Bool = false
    ) {
        let snapshot = QueueItemSnapshot(
            videoId: videoId, title: title, mode: mode, status: status,
            partialBytes: partialBytes, supportsRangeResume: supportsRangeResume)
        if let index = queueItems.firstIndex(where: { $0.videoId == videoId }) {
            queueItems[index] = snapshot
        } else {
            queueItems.append(snapshot)
        }
    }

    private func removeSnapshot(videoId: String) {
        queueItems.removeAll { $0.videoId == videoId }
    }

    private func deletePartialFile(videoId: String) {
        let mode = downloadStore.pendingItem(for: videoId)?.mode ?? .videoAudio
        try? FileManager.default.removeItem(at: downloadStore.partialURL(for: videoId, mode: mode))
    }

    /// Downloads every currently-loadable video in a playlist, sequentially
    /// (one active at a time — the same discipline as a single download),
    /// following `fetchPlaylistVideos` continuations up to a safety cap.
    /// Aggregate progress is published via `activePlaylistJob` /
    /// `playlistOverallProgress`; per-item failures are recorded on the job
    /// and never stop the remaining items.
    public func downloadPlaylist(
        playlistId: String,
        title: String? = nil,
        mode: DownloadMode = .videoAudio,
        includeSubtitles: Bool = true,
        preferredCaptionLanguage: String? = nil
    ) {
        guard activePlaylistJob == nil, !playlistActive, activeItemTasks.isEmpty,
            scheduler.pendingIds.isEmpty
        else { return }
        playlistActive = true
        state = .fetching
        #if os(iOS)
        if #available(iOS 16.1, *) {
            startLiveActivity(title: title ?? "Playlist")
        }
        #endif
        downloadTask = Task { [weak self] in
            guard let self else { return }
            await performPlaylistDownload(
                playlistId: playlistId,
                title: title,
                mode: mode,
                includeSubtitles: includeSubtitles,
                preferredCaptionLanguage: preferredCaptionLanguage
            )
            playlistActive = false
            pumpQueue()
        }
    }

    /// Same as `downloadPlaylist(playlistId:...)` but enqueues an already
    /// loaded video list (e.g. a playlist page the caller already fetched)
    /// without re-fetching it.
    public func downloadPlaylist(
        videos: [Video],
        playlistId: String,
        title: String? = nil,
        mode: DownloadMode = .videoAudio,
        includeSubtitles: Bool = true,
        preferredCaptionLanguage: String? = nil
    ) {
        guard activePlaylistJob == nil, !playlistActive, activeItemTasks.isEmpty,
            scheduler.pendingIds.isEmpty,
            let job = PlaylistDownloadPlanner.makeJob(
                playlistId: playlistId, title: title, mode: mode, videos: videos)
        else { return }
        var byId: [String: Video] = [:]
        for video in videos where byId[video.id] == nil { byId[video.id] = video }
        playlistActive = true
        state = .fetching
        #if os(iOS)
        if #available(iOS 16.1, *) {
            startLiveActivity(title: title ?? "Playlist")
        }
        #endif
        downloadTask = Task { [weak self] in
            guard let self else { return }
            await runPlaylist(
                job: job,
                videosById: byId,
                includeSubtitles: includeSubtitles,
                preferredCaptionLanguage: preferredCaptionLanguage
            )
            playlistActive = false
            pumpQueue()
        }
    }

    /// Cancels only the in-flight video. In a playlist download the item is
    /// recorded as cancelled and the next item starts; for queued downloads
    /// the longest-running active item is cancelled (its slot starts the
    /// next waiting download); with nothing active this is equivalent to
    /// `reset()` for the playlist loop.
    public func cancelCurrentVideo() {
        if let currentItemTask {
            currentItemTask.cancel()
        } else if let videoId = scheduler.activeIds.first {
            pauseRequestedIds.remove(videoId)
            activeItemTasks[videoId]?.cancel()
        } else {
            downloadTask?.cancel()
        }
    }

    /// Cancels the in-flight item and stops the whole playlist job.
    /// Already-finished items stay downloaded; the active job is cleared.
    public func cancelActivePlaylist() {
        currentItemTask?.cancel()
        downloadTask?.cancel()
    }

    /// Cancels everything running and clears the waiting queue (queued
    /// pending records and their partial files are removed). Paused/failed
    /// items stay listed so they can be resumed/retried — `reset()` is the
    /// alert-dismiss path for the legacy single-download surface and must
    /// not destroy resumable state.
    public func reset() {
        currentItemTask?.cancel()
        currentItemTask = nil
        downloadTask?.cancel()
        downloadTask = nil
        playlistActive = false
        for task in activeItemTasks.values { task.cancel() }
        activeItemTasks.removeAll()
        pauseRequestedIds.removeAll()
        lastDrainedOutcome = nil
        for videoId in scheduler.pendingIds {
            downloadStore.removePending(videoId: videoId)
            deletePartialFile(videoId: videoId)
        }
        scheduler = DownloadQueueScheduler(maxConcurrentDownloads: scheduler.maxConcurrentDownloads)
        waitingRequests.removeAll()
        queueItems = queueItems.filter { snapshot in
            switch snapshot.status {
            case .queued, .active: return false
            case .paused, .failed: return true
            }
        }
        activePlaylistJob = nil
        currentVideoId = nil
        currentVideoTitle = nil
        lastPlaylistSkippedCount = 0
        state = .idle
    }

    // MARK: - Private implementation

    // MARK: Live Activity helpers

    #if os(iOS)
    @available(iOS 16.1, *)
    private func startLiveActivity(video: Video) {
        startLiveActivity(title: video.title)
    }

    @available(iOS 16.1, *)
    private func startLiveActivity(title: String) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attrs = DownloadActivityAttributes(videoTitle: title)
        let state = DownloadActivityAttributes.DownloadContentState(progress: 0, phase: .fetching)
        do {
            liveActivity = try Activity<DownloadActivityAttributes>.request(
                attributes: attrs,
                content: .init(state: state, staleDate: nil),
                pushType: nil
            )
        } catch {
            downloadLog.notice("[download] Live Activity unavailable: \(error.localizedDescription)")
        }
    }

    @available(iOS 16.1, *)
    private func updateLiveActivity(
        phase: DownloadActivityAttributes.DownloadContentState.Phase,
        progress: Double = 0
    ) async {
        guard let activity = liveActivity else { return }
        let newState = DownloadActivityAttributes.DownloadContentState(progress: progress, phase: phase)
        // Activity<T> is a Sendable struct; dispatch the await via a nonisolated helper to
        // satisfy Swift 6 region isolation — the value is safely copied out of the @MainActor region.
        await Self.sendActivityUpdate(activity, state: newState)
    }

    @available(iOS 16.1, *)
    private func endLiveActivity(phase: DownloadActivityAttributes.DownloadContentState.Phase) async {
        guard let activity = liveActivity else { return }
        let finalState = DownloadActivityAttributes.DownloadContentState(progress: 1, phase: phase)
        liveActivity = nil  // nil out on @MainActor before sending the value across the boundary
        await Self.sendActivityEnd(activity, state: finalState)
    }

    /// Dispatches `Activity.update` from a nonisolated context.
    /// `Activity<T>` is a `Sendable` struct so transferring it via `sending` is safe.
    @available(iOS 16.1, *)
    nonisolated private static func sendActivityUpdate(
        _ activity: sending Activity<DownloadActivityAttributes>,
        state: DownloadActivityAttributes.DownloadContentState
    ) async {
        await activity.update(ActivityContent(state: state, staleDate: nil))
    }

    /// Dispatches `Activity.end` from a nonisolated context. See `sendActivityUpdate` for rationale.
    @available(iOS 16.1, *)
    nonisolated private static func sendActivityEnd(
        _ activity: sending Activity<DownloadActivityAttributes>,
        state: DownloadActivityAttributes.DownloadContentState
    ) async {
        await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .after(.now + 4))
    }
    #endif

    // MARK: Download orchestration

    /// Downloads one video's media (+ best-effort subtitle sidecar) and
    /// registers it. Returns the outcome instead of publishing terminal
    /// `state`: the single-download wrapper maps it to `.done`/`.failed`
    /// (RootView alerts on those), while the playlist loop records it on
    /// the job and moves on — a per-item terminal state would otherwise
    /// fire RootView's alert/reset mid-playlist.
    private func performItemDownload(_ request: DownloadRequest) async -> ItemOutcome {
        let video = request.video
        do {
            if request.mode == .audioOnly {
                return await performAudioOnlyItem(request)
            }

            guard await requestPhotoAddAccess() else {
                return .failed("Photo library access is required to save the video")
            }

            if let (tempURL, captionTracks) = await tryDirectDownload(
                videoId: video.id, mode: request.mode, preferredHeight: request.preferredHeight)
            {
                downloadLog.notice("[download] remuxing for Photos compatibility")
                #if os(iOS)
                if #available(iOS 16.1, *) { await updateLiveActivity(phase: .saving, progress: 1) }
                #endif
                let photosURL = try await passthroughRemux(inputURL: tempURL, videoId: video.id, suffix: "muxed")
                try? FileManager.default.removeItem(at: tempURL)
                state = .saving
                try await saveToPhotoLibrary(fileURL: photosURL)
                // Subtitles are best-effort: a caption failure never fails
                // the (already saved) video download — see fetchSubtitleSidecar.
                let outcome = await finishDownloadedVideo(
                    request, sourceFileURL: photosURL, captionTracks: captionTracks)
                try? FileManager.default.removeItem(at: photosURL)
                if outcome == .done {
                    downloadLog.notice("[download] ✅ saved to Photos \(video.id)")
                }
                return outcome
            }

            downloadLog.notice("[download] direct download failed, trying adaptive merge fallback")
            #if os(iOS)
            if #available(iOS 16.1, *) { await updateLiveActivity(phase: .downloading, progress: 0.1) }
            #endif
            let androidInfo = try await api.fetchPlayerInfoAndroid(videoId: video.id)
            downloadLog.notice("[download] adaptive fallback formats=\(androidInfo.formats.count)")
            for (i, fmt) in androidInfo.formats.enumerated() {
                downloadLog.notice(
                    "[download]   [\(i)] mime=\(fmt.mimeType) label=\(fmt.label) hasURL=\(fmt.url != nil) bitrate=\(fmt.bitrate ?? 0)"
                )
            }
            guard
                let videoURL = DownloadFormatOptions.adaptiveVideoURL(
                    in: androidInfo, preferredHeight: request.preferredHeight),
                let audioURL = androidInfo.bestAdaptiveAudioURL
            else {
                downloadLog.error("[download] ❌ no adaptive video/audio streams found")
                return .failed("No downloadable stream found for this video")
            }
            downloadLog.notice("[download] merging adaptive videoURL prefix=\(videoURL.absoluteString.prefix(60))")
            downloadLog.notice("[download] merging adaptive audioURL prefix=\(audioURL.absoluteString.prefix(60))")
            state = .downloading(progress: 0)
            let mergedURL = try await mergeAdaptiveStreams(
                videoURL: videoURL, audioURL: audioURL, videoId: video.id,
                userAgent: InnerTubeClients.Android.userAgent)
            state = .saving
            #if os(iOS)
            if #available(iOS 16.1, *) { await updateLiveActivity(phase: .saving, progress: 1) }
            #endif
            try await saveToPhotoLibrary(fileURL: mergedURL)
            let outcome = await finishDownloadedVideo(
                request, sourceFileURL: mergedURL, captionTracks: androidInfo.captionTracks)
            try? FileManager.default.removeItem(at: mergedURL)
            if outcome == .done {
                downloadLog.notice("[download] ✅ adaptive merge saved to Photos \(video.id)")
            }
            return outcome
        } catch is CancellationError {
            return .cancelled
        } catch {
            let nsErr = error as NSError
            downloadLog.error(
                "[download] ❌ failed: domain=\(nsErr.domain) code=\(nsErr.code) desc=\(nsErr.localizedDescription)")
            let userMessage: String
            if nsErr.domain == "PHPhotosErrorDomain" {
                userMessage =
                    "Could not save to Photos. Please check Settings → Privacy & Security → Photos and allow SmartTube to add photos."
            } else if let urlErr = error as? URLError, urlErr.code == .fileDoesNotExist {
                userMessage = "Download failed — the video file was removed before saving. Please try again."
            } else {
                userMessage = error.localizedDescription
            }
            return .failed(userMessage)
        }
    }

    /// Shared tail of both video paths once media is saved to Photos:
    /// best-effort subtitle sidecar, then DownloadStore registration.
    /// Subtitles never fail this step (see `fetchSubtitleSidecar`); a
    /// cancellation landing here reports `.cancelled` and registers nothing.
    private func finishDownloadedVideo(
        _ request: DownloadRequest,
        sourceFileURL: URL,
        captionTracks: [CaptionTrack]
    ) async -> ItemOutcome {
        let subtitle = await fetchSubtitleSidecar(
            tracks: captionTracks, videoId: request.video.id,
            preferredLanguage: request.preferredCaptionLanguage,
            includeSubtitles: request.includeSubtitles)
        guard !Task.isCancelled else { return .cancelled }
        // Best-effort tagged copy for the DownloadStore: metadata +
        // embedded WebVTT subtitle track (see DownloadMetadataEmbedder).
        // The Photos-bound source file was already saved above and is
        // never rewritten; any rewrite failure registers that original
        // file, and the .vtt sidecar is written either way.
        let embeddedURL = await embedMetadataAndSubtitles(
            sourceFileURL: sourceFileURL, request: request, subtitle: subtitle)
        registerDownload(
            request: request, sourceFileURL: embeddedURL ?? sourceFileURL, subtitle: subtitle)
        if let embeddedURL {
            try? FileManager.default.removeItem(at: embeddedURL)
        }
        return .done
    }

    /// Audio-only item: the adaptive audio/mp4 track, stored in the
    /// DownloadStore as `.m4a`. Deliberately no Photos save (an audio-only
    /// file is not a Photos video asset, and Photos permission must not
    /// gate an audio download) and no subtitle sidecar (captions describe
    /// the absent video track).
    private func performAudioOnlyItem(_ request: DownloadRequest) async -> ItemOutcome {
        let video = request.video
        guard let (tempURL, _) = await tryAudioOnlyDownload(videoId: video.id, mode: request.mode) else {
            return .failed("No audio-only stream available for this video")
        }
        // Tag the .m4a with title/channel-title/artwork before registering
        // (Seal/mutagen parity). The rewrite goes to a sibling temp file
        // and only replaces the download staging file on full success —
        // any failure keeps the untagged original (see embedAudioMetadata).
        let taggedURL = await embedAudioMetadata(inputURL: tempURL, video: video)
        registerDownload(request: request, sourceFileURL: taggedURL ?? tempURL, subtitle: nil)
        try? FileManager.default.removeItem(at: tempURL)
        if let taggedURL {
            try? FileManager.default.removeItem(at: taggedURL)
        }
        guard !Task.isCancelled else { return .cancelled }
        downloadLog.notice("[download] ✅ audio-only saved \(video.id)")
        return .done
    }

    // MARK: Playlist download

    private func performPlaylistDownload(
        playlistId: String,
        title: String?,
        mode: DownloadMode,
        includeSubtitles: Bool,
        preferredCaptionLanguage: String?
    ) async {
        do {
            let videos = try await loadAllPlaylistVideos(playlistId: playlistId)
            guard
                let job = PlaylistDownloadPlanner.makeJob(
                    playlistId: playlistId, title: title, mode: mode, videos: videos)
            else {
                state = .failed("This playlist has no downloadable videos")
                #if os(iOS)
                if #available(iOS 16.1, *) { await endLiveActivity(phase: .failed) }
                #endif
                return
            }
            var byId: [String: Video] = [:]
            for video in videos where byId[video.id] == nil { byId[video.id] = video }
            await runPlaylist(
                job: job, videosById: byId,
                includeSubtitles: includeSubtitles,
                preferredCaptionLanguage: preferredCaptionLanguage)
        } catch is CancellationError {
            activePlaylistJob = nil
            currentVideoId = nil
            currentVideoTitle = nil
            state = .idle
            #if os(iOS)
            if #available(iOS 16.1, *) { await endLiveActivity(phase: .failed) }
            #endif
        } catch {
            activePlaylistJob = nil
            currentVideoId = nil
            currentVideoTitle = nil
            state = .failed(error.localizedDescription)
            #if os(iOS)
            if #available(iOS 16.1, *) { await endLiveActivity(phase: .failed) }
            #endif
        }
    }

    /// Every page `fetchPlaylistVideos` currently returns, following
    /// continuations. Safety-capped (pages and total) so a pathological
    /// continuation cannot enqueue unbounded work; hitting the cap simply
    /// downloads what was loadable so far.
    private func loadAllPlaylistVideos(playlistId: String) async throws -> [Video] {
        let maxPages = 25
        let maxVideos = 500
        var videos: [Video] = []
        var token: String?
        var page = 0
        while page < maxPages {
            let group = try await api.fetchPlaylistVideos(
                playlistId: playlistId, continuationToken: token)
            videos.append(contentsOf: group.videos)
            page += 1
            token = group.nextPageToken
            guard let token, !token.isEmpty, videos.count < maxVideos, !Task.isCancelled else { break }
        }
        return videos
    }

    /// Sequential loop: one item task at a time. Per-item cancel marks that
    /// item cancelled and continues; cancelling the loop task (cancel-all)
    /// stops after the in-flight item settles. Publishing per-item terminal
    /// `state` is deliberately avoided — only the final aggregate state is
    /// terminal, so RootView's done/failed alert fires once per playlist.
    private func runPlaylist(
        job: PlaylistDownloadJob,
        videosById: [String: Video],
        includeSubtitles: Bool,
        preferredCaptionLanguage: String?
    ) async {
        activePlaylistJob = job
        for videoId in job.videoIds {
            guard !Task.isCancelled else { break }
            // V4 archive skip, checked live at each item's turn: a finished
            // store entry (including one registered earlier in this very
            // run) means this video needs no download. The item is recorded
            // as skipped on the job — terminal, so aggregate progress and
            // the finished count stay honest — and no stream work happens.
            if downloadStore.isAlreadyDownloaded(videoId: videoId) {
                activePlaylistJob?.markSkipped(videoId)
                downloadLog.notice(
                    "[download] playlist item skipped (already downloaded) \(videoId)")
                continue
            }
            guard let video = videosById[videoId] else {
                activePlaylistJob?.markFailed(videoId)
                continue
            }
            currentVideoId = video.id
            currentVideoTitle = video.title
            state = .fetching
            let request = DownloadRequest(
                video: video,
                mode: job.mode,
                includeSubtitles: includeSubtitles,
                preferredCaptionLanguage: preferredCaptionLanguage,
                preferredHeight: nil,
                playlistId: job.playlistId,
                playlistTitle: job.title,
                skipIfAlreadyDownloaded: true
            )
            let itemTask = Task { await performItemDownload(request) }
            currentItemTask = itemTask
            let outcome = await itemTask.value
            currentItemTask = nil
            switch outcome {
            case .done: activePlaylistJob?.markCompleted(videoId)
            case .failed: activePlaylistJob?.markFailed(videoId)
            case .cancelled: activePlaylistJob?.markCancelled(videoId)
            }
            if Task.isCancelled { break }
        }
        let finishedJob = activePlaylistJob
        activePlaylistJob = nil
        currentVideoId = nil
        currentVideoTitle = nil
        // Finish-time archive summary (V4): the job is cleared above, so
        // publish its skipped count for the summary surfaces and log the
        // full tally. Cancelled runs keep their historic `.idle` ending
        // below; the count still describes the items skipped before cancel.
        lastPlaylistSkippedCount = finishedJob?.skippedCount ?? 0
        downloadLog.notice(
            "[download] playlist finished completed=\(finishedJob?.completedVideoIds.count ?? 0) skipped=\(finishedJob?.skippedCount ?? 0) failed=\(finishedJob?.failedVideoIds.count ?? 0) cancelled=\(finishedJob?.cancelledVideoIds.count ?? 0)"
        )
        if Task.isCancelled {
            state = .idle
            #if os(iOS)
            if #available(iOS 16.1, *) { await endLiveActivity(phase: .failed) }
            #endif
        } else if finishedJob?.completedVideoIds.isEmpty == true
            && finishedJob?.skippedVideoIds.isEmpty == true
        {
            // Nothing was downloaded and nothing was already archived:
            // the honest failure this state has always reported. A run
            // whose every item was already downloaded is a success (the
            // archive already holds the whole playlist), not this failure.
            state = .failed("No videos from this playlist could be downloaded")
            #if os(iOS)
            if #available(iOS 16.1, *) { await endLiveActivity(phase: .failed) }
            #endif
        } else {
            state = .done
            #if os(iOS)
            if #available(iOS 16.1, *) { await endLiveActivity(phase: .done) }
            #endif
        }
    }

    /// Tries Web client then Android client for a direct muxed MP4 download.
    /// Returns the temp file URL and that client's caption tracks on
    /// success, nil if no muxed stream could be found.
    /// Note: TVHTML5-signed CDN URLs always return 403 when fetched without session cookies,
    /// so the Android client (c=ANDROID URLs) is used as the reliable fallback.
    private func tryDirectDownload(
        videoId: String, mode: DownloadMode, preferredHeight: Int? = nil
    ) async -> (tempURL: URL, captionTracks: [CaptionTrack])? {
        let candidates: [ClientCandidate] = [
            ClientCandidate(
                label: "Web", userAgent: InnerTubeClients.Web.userAgent,
                fetch: { [self] in try await api.fetchPlayerInfoForDownload(videoId: videoId) }),
            ClientCandidate(
                label: "Android", userAgent: InnerTubeClients.Android.userAgent,
                fetch: { [self] in try await api.fetchPlayerInfoAndroid(videoId: videoId) }),
        ]
        for candidate in candidates {
            let label = candidate.label
            let clientUA = candidate.userAgent
            let fetch = candidate.fetch
            guard let info = try? await fetch() else {
                downloadLog.notice("[download] \(label) client failed or UNPLAYABLE, trying next")
                continue
            }
            downloadLog.notice("[download] \(label) formats=\(info.formats.count) hlsURL=\(info.hlsURL != nil)")
            for (i, fmt) in info.formats.enumerated() {
                downloadLog.notice(
                    "[download]   [\(i)] mime=\(fmt.mimeType) label=\(fmt.label) hasURL=\(fmt.url != nil) bitrate=\(fmt.bitrate ?? 0)"
                )
            }
            guard
                let muxedURL = DownloadFormatOptions.muxedURL(in: info, preferredHeight: preferredHeight)
            else {
                downloadLog.notice("[download] \(label) — no muxed MP4, trying next")
                continue
            }
            downloadLog.notice("[download] \(label) ✅ muxed URL found, downloading")
            state = .downloading(progress: 0)
            #if os(iOS)
            if #available(iOS 16.1, *) { await updateLiveActivity(phase: .downloading, progress: 0) }
            #endif
            do {
                let streamed = try await streamDownloadToTemp(
                    url: muxedURL, videoId: videoId, userAgent: clientUA, mode: mode)
                let tempURL = streamed.fileURL
                downloadLog.notice("[download] \(label) download complete bytes=\(streamed.bytesWritten)")
                guard streamed.bytesWritten > 0 else {
                    downloadLog.notice("[download] \(label) — 0 bytes, YouTube rejected URL, trying next")
                    try? FileManager.default.removeItem(at: tempURL)
                    discardPartialForFreshAttempt(videoId: videoId)
                    continue
                }
                return (tempURL: tempURL, captionTracks: info.captionTracks)
            } catch {
                if Task.isCancelled { return nil }
                downloadLog.notice("[download] \(label) stream failed: \(error.localizedDescription)")
                // A fresh attempt via another client may resolve a different
                // rendition: never append another client's bytes to this
                // partial. (Pause keeps it — cancellation returns above.)
                discardPartialForFreshAttempt(videoId: videoId)
                continue
            }
        }
        return nil
    }

    /// Audio-only variant of the direct download: Android client first
    /// (reliable `c=ANDROID` CDN URLs, same rationale as the muxed path),
    /// then Web. Picks `PlayerInfo.bestAdaptiveAudioURL` (highest-bitrate
    /// `audio/mp4`) — the audio-only stream the existing resolution already
    /// exposes for the adaptive merge. Returns nil when no client offers
    /// an `audio/mp4` rendition; there is no HLS audio-rendition fallback,
    /// so such videos honestly report "no audio-only stream".
    private func tryAudioOnlyDownload(
        videoId: String, mode: DownloadMode
    ) async -> (tempURL: URL, captionTracks: [CaptionTrack])? {
        let candidates: [ClientCandidate] = [
            ClientCandidate(
                label: "Android", userAgent: InnerTubeClients.Android.userAgent,
                fetch: { [self] in try await api.fetchPlayerInfoAndroid(videoId: videoId) }),
            ClientCandidate(
                label: "Web", userAgent: InnerTubeClients.Web.userAgent,
                fetch: { [self] in try await api.fetchPlayerInfoForDownload(videoId: videoId) }),
        ]
        for candidate in candidates {
            let label = candidate.label
            let clientUA = candidate.userAgent
            let fetch = candidate.fetch
            guard let info = try? await fetch() else {
                downloadLog.notice("[download] audio-only \(label) client failed, trying next")
                continue
            }
            guard let audioURL = DownloadMode.audioOnly.streamURL(in: info) else {
                downloadLog.notice("[download] audio-only \(label) — no audio/mp4 rendition, trying next")
                continue
            }
            downloadLog.notice("[download] audio-only \(label) ✅ audio URL found, downloading")
            state = .downloading(progress: 0)
            #if os(iOS)
            if #available(iOS 16.1, *) { await updateLiveActivity(phase: .downloading, progress: 0) }
            #endif
            do {
                let streamed = try await streamDownloadToTemp(
                    url: audioURL, videoId: videoId, userAgent: clientUA,
                    fileExtension: "m4a", mode: mode)
                downloadLog.notice("[download] audio-only \(label) download complete bytes=\(streamed.bytesWritten)")
                guard streamed.bytesWritten > 0 else {
                    downloadLog.notice("[download] audio-only \(label) — 0 bytes, trying next")
                    try? FileManager.default.removeItem(at: streamed.fileURL)
                    discardPartialForFreshAttempt(videoId: videoId)
                    continue
                }
                return (tempURL: streamed.fileURL, captionTracks: info.captionTracks)
            } catch {
                if Task.isCancelled { return nil }
                downloadLog.notice("[download] audio-only \(label) stream failed: \(error.localizedDescription)")
                discardPartialForFreshAttempt(videoId: videoId)
                continue
            }
        }
        return nil
    }

    /// Best-effort subtitle sidecar payload for a finished video download.
    /// Track selection reuses `DownloadSubtitleFiles.selectTrack` (the
    /// existing transcript selection); the track's `baseURL` is already a
    /// WebVTT URL (`fmt=vtt` forced by the player parser). Any failure —
    /// no tracks, HTTP error, non-VTT payload, cancellation — yields `nil`
    /// and never fails the video download.
    private func fetchSubtitleSidecar(
        tracks: [CaptionTrack],
        videoId: String,
        preferredLanguage: String?,
        includeSubtitles: Bool
    ) async -> (data: Data, languageCode: String)? {
        guard includeSubtitles else { return nil }
        var usableTracks = tracks
        if usableTracks.isEmpty {
            // The resolving client returned no captions; try the iOS-client
            // player fetch (the same source `fetchTranscript` uses) once,
            // best-effort.
            if let info = try? await api.fetchPlayerInfo(videoId: videoId) {
                usableTracks = info.captionTracks
            }
        }
        guard
            let track = DownloadSubtitleFiles.selectTrack(
                tracks: usableTracks, preferredLanguage: preferredLanguage)
        else {
            downloadLog.notice("[download] no caption track for \(videoId), skipping subtitle sidecar")
            return nil
        }
        do {
            var request = URLRequest(url: track.baseURL)
            request.setValue("text/vtt, */*", forHTTPHeaderField: "Accept")
            let (data, response) = try await Self.cdnSession.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status), DownloadSubtitleFiles.isValidVTT(data) else {
                downloadLog.notice(
                    "[download] subtitle fetch rejected status=\(status) bytes=\(data.count) \(track.languageCode)")
                return nil
            }
            downloadLog.notice(
                "[download] subtitle fetched lang=\(track.languageCode) bytes=\(data.count)")
            return (data: data, languageCode: track.languageCode)
        } catch {
            downloadLog.notice("[download] subtitle fetch failed: \(error.localizedDescription)")
            return nil
        }
    }

    /// Remuxes an MP4 file into a new container using passthrough (no re-encoding).
    /// Fixes PHPhotosErrorDomain 3302 caused by moov-at-end MP4 containers from YouTube.
    private nonisolated func passthroughRemux(inputURL: URL, videoId: String, suffix: String) async throws -> URL {
        let destURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(videoId)-\(suffix)-remux.mp4")
        try? FileManager.default.removeItem(at: destURL)
        let asset = AVURLAsset(url: inputURL)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw URLError(.badServerResponse)
        }
        session.outputURL = destURL
        session.outputFileType = .mp4
        await session.export()
        if let error = session.error {
            downloadLog.error("[download] passthrough remux error: \(error.localizedDescription)")
            throw error
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: destURL.path)[.size] as? Int) ?? 0
        downloadLog.notice("[download] passthrough remux done bytes=\(size)")
        return destURL
    }

    /// Downloads best adaptive video-only and audio-only MP4 streams concurrently,
    /// then merges them into a single MP4 using AVAssetWriter for true passthrough
    /// (sample-level copy, no re-encode of codec data).
    private nonisolated func mergeAdaptiveStreams(
        videoURL: URL, audioURL: URL, videoId: String,
        userAgent: String = InnerTubeClients.iOS.userAgent
    ) async throws -> URL {
        // Download both streams concurrently with explicit UA per-request
        let videoReq = VideoDownloadService.cdnRequest(for: videoURL, userAgent: userAgent)
        let audioReq = VideoDownloadService.cdnRequest(for: audioURL, userAgent: userAgent)
        async let videoTemp = VideoDownloadService.cdnSession.download(for: videoReq)
        async let audioTemp = VideoDownloadService.cdnSession.download(for: audioReq)
        let (videoResult, audioResult) = try await (videoTemp, audioTemp)

        let videoStatus = (videoResult.1 as? HTTPURLResponse)?.statusCode ?? 0
        let audioStatus = (audioResult.1 as? HTTPURLResponse)?.statusCode ?? 0
        let videoFile = FileManager.default.temporaryDirectory.appendingPathComponent("\(videoId)-vid.mp4")
        let audioFile = FileManager.default.temporaryDirectory.appendingPathComponent("\(videoId)-aud.mp4")
        try? FileManager.default.removeItem(at: videoFile)
        try? FileManager.default.removeItem(at: audioFile)
        try FileManager.default.moveItem(at: videoResult.0, to: videoFile)
        try FileManager.default.moveItem(at: audioResult.0, to: audioFile)

        let videoSize = (try? FileManager.default.attributesOfItem(atPath: videoFile.path)[.size] as? Int) ?? 0
        let audioSize = (try? FileManager.default.attributesOfItem(atPath: audioFile.path)[.size] as? Int) ?? 0
        downloadLog.notice(
            "[download] adaptive downloaded videoStatus=\(videoStatus) video=\(videoSize)B audioStatus=\(audioStatus) audio=\(audioSize)B"
        )

        defer {
            try? FileManager.default.removeItem(at: videoFile)
            try? FileManager.default.removeItem(at: audioFile)
        }

        guard videoSize > 0, audioSize > 0 else {
            throw URLError(.zeroByteResource)
        }

        let destURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(videoId)-merged.mp4")
        try? FileManager.default.removeItem(at: destURL)

        // Use AVAssetWriter for true passthrough mux — reads compressed samples directly
        // from the source tracks and writes them to the new container without decoding.
        let videoAsset = AVURLAsset(url: videoFile)
        let audioAsset = AVURLAsset(url: audioFile)

        let videoTrackSrc = try await videoAsset.loadTracks(withMediaType: .video).first
        let audioTrackSrc = try await audioAsset.loadTracks(withMediaType: .audio).first
        guard let videoTrackSrc, let audioTrackSrc else {
            throw URLError(.badServerResponse)
        }

        let videoFmt = try await videoTrackSrc.load(.formatDescriptions).first!
        let audioFmt = try await audioTrackSrc.load(.formatDescriptions).first!
        let duration = try await videoAsset.load(.duration)

        let writer = try AVAssetWriter(outputURL: destURL, fileType: .mp4)
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: videoFmt)
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: audioFmt)
        videoInput.expectsMediaDataInRealTime = false
        audioInput.expectsMediaDataInRealTime = false
        writer.add(videoInput)
        writer.add(audioInput)

        let videoReader = try AVAssetReader(asset: videoAsset)
        let audioReader = try AVAssetReader(asset: audioAsset)
        let videoOut = AVAssetReaderTrackOutput(track: videoTrackSrc, outputSettings: nil)
        let audioOut = AVAssetReaderTrackOutput(track: audioTrackSrc, outputSettings: nil)
        videoOut.alwaysCopiesSampleData = false
        audioOut.alwaysCopiesSampleData = false
        videoReader.add(videoOut)
        audioReader.add(audioOut)

        writer.startWriting()
        videoReader.startReading()
        audioReader.startReading()
        writer.startSession(atSourceTime: .zero)

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let group = DispatchGroup()
            let queue = DispatchQueue(label: "com.smarttube.merge", qos: .userInitiated)
            nonisolated(unsafe) let videoInput = videoInput
            nonisolated(unsafe) let videoOut = videoOut
            nonisolated(unsafe) let audioInput = audioInput
            nonisolated(unsafe) let audioOut = audioOut
            nonisolated(unsafe) let writer = writer

            group.enter()
            videoInput.requestMediaDataWhenReady(on: queue) {
                while videoInput.isReadyForMoreMediaData {
                    if let buf = videoOut.copyNextSampleBuffer() {
                        videoInput.append(buf)
                    } else {
                        videoInput.markAsFinished()
                        group.leave()
                        return
                    }
                }
            }

            group.enter()
            audioInput.requestMediaDataWhenReady(on: queue) {
                while audioInput.isReadyForMoreMediaData {
                    if let buf = audioOut.copyNextSampleBuffer() {
                        audioInput.append(buf)
                    } else {
                        audioInput.markAsFinished()
                        group.leave()
                        return
                    }
                }
            }

            group.notify(queue: queue) {
                writer.finishWriting {
                    if let err = writer.error {
                        cont.resume(throwing: err)
                    } else {
                        cont.resume()
                    }
                }
            }
        }

        let mergedSize = (try? FileManager.default.attributesOfItem(atPath: destURL.path)[.size] as? Int) ?? 0
        downloadLog.notice("[download] adaptive merge done bytes=\(mergedSize)")
        _ = duration  // suppress unused warning
        return destURL
    }

    private func requestPhotoAddAccess() async -> Bool {
        #if os(iOS)
        let current = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        switch current {
        case .authorized, .limited:
            downloadLog.notice("[download] Photos access already authorized")
            return true
        case .notDetermined:
            downloadLog.notice("[download] Requesting Photos add-only permission")
            let granted = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            let result = granted == .authorized || granted == .limited
            downloadLog.notice("[download] Photos permission result: \(result ? "granted" : "denied")")
            return result
        case .denied:
            downloadLog.error(
                "[download] ❌ Photos access denied — user must enable in Settings → Privacy & Security → Photos")
            return false
        case .restricted:
            downloadLog.error("[download] ❌ Photos access restricted by device policy")
            return false
        @unknown default:
            downloadLog.error("[download] ❌ Unknown Photos authorization status")
            return false
        }
        #else
        return false
        #endif
    }

    /// Copies the finished media file to the DownloadStore destination
    /// (mode-aware extension), writes the subtitle sidecar when one was
    /// fetched, and registers the download with its mode/subtitle/playlist
    /// metadata. If the media copy fails (e.g. disk full) the Photos save
    /// is unaffected — this is best-effort, as before. A subtitle write
    /// failure only drops the subtitle fields, never the media record.
    private func registerDownload(
        request: DownloadRequest,
        sourceFileURL: URL,
        subtitle: (data: Data, languageCode: String)?
    ) {
        let video = request.video
        let store = downloadStore
        let destURL = store.destinationURL(for: video.id, mode: request.mode)
        let fm = FileManager.default
        try? fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            // Remove a stale file from a previous download of the same video.
            try? fm.removeItem(at: destURL)
            try fm.copyItem(at: sourceFileURL, to: destURL)
        } catch {
            downloadLog.notice("[download] DownloadStore copy failed for \(video.id): \(error.localizedDescription)")
            return
        }

        var subtitleFileName: String?
        var subtitleLanguageCode: String?
        let subtitleURL = store.subtitleURL(for: video.id)
        if let subtitle {
            do {
                try subtitle.data.write(to: subtitleURL, options: .atomic)
                subtitleFileName = subtitleURL.lastPathComponent
                subtitleLanguageCode = subtitle.languageCode
            } catch {
                downloadLog.notice(
                    "[download] subtitle sidecar write failed for \(video.id): \(error.localizedDescription)")
            }
        }
        if subtitleFileName == nil {
            // No sidecar this run: clear any stale one so files on disk
            // always match the recorded metadata.
            try? fm.removeItem(at: subtitleURL)
        }

        store.add(
            DownloadedVideo(
                videoId: video.id,
                title: video.title,
                channelTitle: video.channelTitle,
                thumbnailURL: video.thumbnailURL,
                duration: video.duration ?? 0,
                fileURL: destURL,
                downloadedAt: Date(),
                mode: request.mode,
                subtitleFileName: subtitleFileName,
                subtitleLanguageCode: subtitleLanguageCode,
                playlistId: request.playlistId,
                playlistTitle: request.playlistTitle
            ))
        // Finished: the pending queue record is consumed (finishItem also
        // removes it; belt and braces so a playlist item never lingers).
        store.removePending(videoId: video.id)
        downloadLog.notice("[download] registered in DownloadStore \(video.id)")
    }

    /// Deletes the kept partial and resets its recorded stream metadata.
    /// Used when a fresh attempt (another client/rendition) must never
    /// append onto bytes streamed from a different rendition.
    private func discardPartialForFreshAttempt(videoId: String) {
        deletePartialFile(videoId: videoId)
        updatePendingStreamMeta(
            videoId: videoId, partialBytes: 0, supportsRangeResume: false, expectedTotalBytes: nil)
    }

    private struct StreamedDownload: Sendable {
        let fileURL: URL
        let supportsRangeResume: Bool
        let totalBytes: Int64?
        let bytesWritten: Int64
    }

    private struct OpenDownloadStream {
        let bytes: URLSession.AsyncBytes
        /// Byte offset the stream appends at (0 when starting over).
        let offset: Int64
        let appending: Bool
        let supportsRangeResume: Bool
        let totalBytes: Int64?
    }

    /// Opens the byte stream for one attempt, negotiating Range resume:
    /// sends `Range: bytes=<partial>-` only when the pending record captured
    /// `Accept-Ranges: bytes` at the original start and a partial exists;
    /// a verified 206 appends, anything else (200, wrong offset/total)
    /// re-opens from byte 0 before a single byte is written.
    private func negotiateDownloadStream(
        url: URL,
        userAgent: String,
        videoId: String,
        recordedPartial: Int64,
        pending: PendingDownload?
    ) async throws -> OpenDownloadStream {
        func makeRequest(rangeOffset: Int64?) -> URLRequest {
            var req = VideoDownloadService.cdnRequest(for: url, userAgent: userAgent)
            if let rangeOffset {
                req.setValue("bytes=\(rangeOffset)-", forHTTPHeaderField: "Range")
            }
            return req
        }
        func openStream(rangeOffset: Int64?) async throws -> (URLSession.AsyncBytes, URLResponse) {
            try await VideoDownloadService.cdnSession.bytes(for: makeRequest(rangeOffset: rangeOffset))
        }

        var offset: Int64 = 0
        var attemptRange = false
        if recordedPartial > 0, pending?.supportsRangeResume == true {
            if case .append(let resumeOffset) = DownloadResumePolicy.resumeDecision(
                advertisedAtStart: true, partialBytes: recordedPartial)
            {
                offset = resumeOffset
                attemptRange = true
            }
        }

        var (bytes, response) = try await openStream(rangeOffset: attemptRange ? offset : nil)
        var http = response as? HTTPURLResponse
        var appending = false
        if attemptRange {
            let decision = DownloadResumePolicy.responseDecision(
                statusCode: http?.statusCode ?? 0,
                contentRangeHeader: http?.value(forHTTPHeaderField: "Content-Range"),
                expectedOffset: offset,
                expectedTotalBytes: pending?.expectedTotalBytes)
            switch decision {
            case .append:
                appending = true
            case .restart:
                downloadLog.notice(
                    "[download] Range resume rejected (status=\(http?.statusCode ?? 0)), restarting \(videoId)")
                (bytes, response) = try await openStream(rangeOffset: nil)
                http = response as? HTTPURLResponse
                offset = 0
            case .reject:
                throw URLError(.badServerResponse)
            }
        }
        let statusCode = http?.statusCode ?? 0
        guard (200..<300).contains(statusCode) else {
            throw URLError(.badServerResponse)
        }

        let advertisedNow = http.map(DownloadResumePolicy.serverAdvertisesByteRanges) ?? false
        let supportsRange = appending ? (pending?.supportsRangeResume ?? advertisedNow) : advertisedNow
        let contentLength = http?.expectedContentLength ?? -1
        let totalBytes: Int64?
        if contentLength >= 0 {
            totalBytes = appending ? offset + contentLength : contentLength
        } else {
            totalBytes = appending ? pending?.expectedTotalBytes : nil
        }
        downloadLog.notice(
            "[download] stream start status=\(statusCode) append=\(appending) range=\(supportsRange) total=\(totalBytes.map(String.init) ?? "?")"
        )
        return OpenDownloadStream(
            bytes: bytes, offset: offset, appending: appending,
            supportsRangeResume: supportsRange, totalBytes: totalBytes)
    }

    /// Streams a CDN resource to the per-video `.partial` file (W15),
    /// replacing the old all-at-once `URLSession.download` temp file:
    ///
    /// - The initial response's `Accept-Ranges` advertisement and total
    ///   length are captured into the pending record BEFORE streaming.
    /// - On a later attempt, a Range request is sent ONLY when that capture
    ///   said `bytes` is supported and a partial exists; the response must
    ///   verify as 206 with `Content-Range` starting at the partial length
    ///   (total matching when known) before a single byte is appended —
    ///   otherwise the partial is truncated and the download restarts from
    ///   byte 0 (`DownloadResumePolicy` decides, unit-tested pure logic).
    /// - Cancellation (pause/cancel) flushes buffered bytes, records the
    ///   true on-disk partial size, and rethrows: pause keeps the file,
    ///   cancel deletes it in `finishItem`.
    ///
    /// Limitation: rendition identity across re-resolved signed URLs is
    /// inferred from the total-length match only. A same-length different
    /// encode would theoretically pass verification; the total check makes
    /// this a narrow, documented risk rather than silent appending.
    private func streamDownloadToTemp(
        url: URL,
        videoId: String,
        userAgent: String = InnerTubeClients.iOS.userAgent,
        fileExtension: String = "mp4",
        mode: DownloadMode
    ) async throws -> StreamedDownload {
        let partialURL = downloadStore.partialURL(for: videoId, mode: mode)
        let pending = downloadStore.pendingItem(for: videoId)
        let fm = FileManager.default
        let recordedPartial: Int64 =
            ((try? fm.attributesOfItem(atPath: partialURL.path)[.size] as? NSNumber)?.int64Value) ?? 0

        let opened = try await negotiateDownloadStream(
            url: url, userAgent: userAgent, videoId: videoId,
            recordedPartial: recordedPartial, pending: pending)
        let bytes = opened.bytes
        let offset = opened.offset
        let appending = opened.appending
        let supportsRange = opened.supportsRangeResume
        let totalBytes = opened.totalBytes

        // Persist the captured advertisement/total BEFORE streaming so a
        // pause during the stream resumes against verified facts.
        updatePendingStreamMeta(
            videoId: videoId,
            partialBytes: appending ? offset : 0,
            supportsRangeResume: supportsRange,
            expectedTotalBytes: totalBytes)

        try? fm.createDirectory(at: partialURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if !appending {
            try? fm.removeItem(at: partialURL)
            fm.createFile(atPath: partialURL.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: partialURL)
        if appending {
            _ = try handle.seekToEndOfFile()
        }
        var flushedBytes: Int64 = appending ? offset : 0
        var buffer = Data()
        buffer.reserveCapacity(64 * 1024)
        do {
            for try await byte in bytes {
                buffer.append(byte)
                if buffer.count >= 64 * 1024 {
                    try handle.write(contentsOf: buffer)
                    flushedBytes += Int64(buffer.count)
                    buffer.removeAll(keepingCapacity: true)
                    if let totalBytes, totalBytes > 0 {
                        updateItemProgress(
                            videoId: videoId, progress: Double(flushedBytes) / Double(totalBytes))
                    }
                }
            }
            if !buffer.isEmpty {
                try handle.write(contentsOf: buffer)
                flushedBytes += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
            }
        } catch {
            // Pause/cancel/error: keep exactly what reached disk and record
            // its true size; buffered-but-unwritten bytes are dropped so the
            // recorded offset always matches the file's last byte.
            let onDisk = (try? handle.seekToEndOfFile()).map(Int64.init) ?? flushedBytes
            try? handle.close()
            updatePendingStreamMeta(
                videoId: videoId,
                partialBytes: onDisk,
                supportsRangeResume: supportsRange,
                expectedTotalBytes: totalBytes)
            if let totalBytes, totalBytes > 0 {
                updateItemProgress(videoId: videoId, progress: Double(onDisk) / Double(totalBytes))
            }
            throw error
        }
        try? handle.close()

        let destURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(videoId).\(fileExtension)")
        try? fm.removeItem(at: destURL)
        try fm.moveItem(at: partialURL, to: destURL)
        updatePendingStreamMeta(
            videoId: videoId, partialBytes: 0,
            supportsRangeResume: supportsRange, expectedTotalBytes: totalBytes)
        return StreamedDownload(
            fileURL: destURL, supportsRangeResume: supportsRange,
            totalBytes: totalBytes, bytesWritten: flushedBytes)
    }

    // MARK: - Metadata / subtitle embedding (V3)

    /// Tags a downloaded audio-only `.m4a` (title = video title, artist /
    /// album-artist = channel title, cover artwork = video thumbnail)
    /// via a passthrough rewrite to a sibling temp file. Returns the
    /// tagged file only on complete success; every failure (no artwork
    /// candidates resolve, unsupported input, writer error, cancellation)
    /// returns nil and the caller registers the original file untouched —
    /// embedding must never lose a download. Missing artwork alone does
    /// NOT skip the embed: it degrades to text-only tags, because the
    /// atomic temp-then-register flow makes that safe and maxresdefault
    /// 404s are common enough that requiring artwork would skip tagging
    /// for most SD videos.
    private func embedAudioMetadata(inputURL: URL, video: Video) async -> URL? {
        let artworkData = await DownloadMetadataEmbedder.artworkJPEGData(for: video)
        let items = DownloadMetadataEmbedder.metadataItems(
            title: video.title, channelTitle: video.channelTitle, artworkData: artworkData)
        guard !items.isEmpty else {
            downloadLog.notice("[download] metadata embed skipped (nothing to tag) \(video.id)")
            return nil
        }
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(video.id)-tagged.m4a")
        try? FileManager.default.removeItem(at: outputURL)
        do {
            try await DownloadMetadataEmbedder.rewritePassthrough(
                .init(
                    inputURL: inputURL, outputURL: outputURL, fileType: .m4a,
                    metadataItems: items))
            downloadLog.notice(
                "[download] audio metadata embedded \(video.id) artwork=\(artworkData != nil)")
            return outputURL
        } catch {
            downloadLog.notice(
                "[download] audio metadata embed failed, keeping original \(video.id): \(error.localizedDescription)")
            try? FileManager.default.removeItem(at: outputURL)
            return nil
        }
    }

    /// Video-mode counterpart of `embedAudioMetadata`: passthrough-rewrites
    /// the (already Photos-saved) source file into a tagged `.mp4` for the
    /// DownloadStore copy, embedding the fetched WebVTT sidecar as a timed
    /// text track when one was fetched. Returns nil on any failure; the
    /// caller then registers the original file and still writes the `.vtt`
    /// sidecar, so subtitle delivery never depends on the embed succeeding.
    private func embedMetadataAndSubtitles(
        sourceFileURL: URL,
        request: DownloadRequest,
        subtitle: (data: Data, languageCode: String)?
    ) async -> URL? {
        let video = request.video
        let artworkData = await DownloadMetadataEmbedder.artworkJPEGData(for: video)
        let items = DownloadMetadataEmbedder.metadataItems(
            title: video.title, channelTitle: video.channelTitle, artworkData: artworkData)
        guard !items.isEmpty || subtitle != nil else {
            downloadLog.notice("[download] metadata/subtitle embed skipped \(video.id)")
            return nil
        }
        var subtitleURL: URL?
        if let subtitle {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(video.id)-embed.vtt")
            do {
                try subtitle.data.write(to: url, options: .atomic)
                subtitleURL = url
            } catch {
                downloadLog.notice(
                    "[download] subtitle embed temp write failed \(video.id): \(error.localizedDescription)")
            }
        }
        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(video.id)-embedded.mp4")
        try? FileManager.default.removeItem(at: outputURL)
        do {
            try await DownloadMetadataEmbedder.rewritePassthrough(
                .init(
                    inputURL: sourceFileURL, outputURL: outputURL, fileType: .mp4,
                    metadataItems: items, subtitleVTTURL: subtitleURL,
                    subtitleLanguageCode: subtitle?.languageCode))
            downloadLog.notice(
                "[download] video metadata/subtitles embedded \(video.id) artwork=\(artworkData != nil) subtitle=\(subtitle != nil)"
            )
            if let subtitleURL {
                try? FileManager.default.removeItem(at: subtitleURL)
            }
            return outputURL
        } catch {
            downloadLog.notice(
                "[download] video metadata/subtitle embed failed, keeping original \(video.id): \(error.localizedDescription)"
            )
            try? FileManager.default.removeItem(at: outputURL)
            if let subtitleURL {
                try? FileManager.default.removeItem(at: subtitleURL)
            }
            return nil
        }
    }

    // nonisolated so the closures passed to performChanges carry no @MainActor
    // isolation — Photos calls them on its own serial queue and would crash if
    // the closures were actor-isolated (libdispatch queue assertion).
    private nonisolated func saveToPhotoLibrary(fileURL: URL) async throws {
        #if os(iOS)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            let desc = "Video file was removed before saving to Photos: \(fileURL.lastPathComponent)"
            downloadLog.error("[download] ❌ \(desc)")
            throw URLError(.fileDoesNotExist, userInfo: [NSLocalizedDescriptionKey: desc])
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges(
                {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: fileURL)
                },
                completionHandler: { success, error in
                    if let error {
                        let nsErr = error as NSError
                        downloadLog.error(
                            "[download] ❌ PHPhotoLibrary save error: domain=\(nsErr.domain) code=\(nsErr.code) desc=\(nsErr.localizedDescription)"
                        )
                        continuation.resume(throwing: error)
                    } else if success {
                        continuation.resume()
                    } else {
                        // success=false, error=nil means permission was denied or restricted at save time
                        let desc =
                            "Could not save to Photos. Please check Settings → Privacy & Security → Photos and allow SmartTube to add photos."
                        downloadLog.error(
                            "[download] ❌ PHPhotoLibrary performChanges returned success=false with no error — likely permission denied"
                        )
                        let permissionError = NSError(
                            domain: "PHPhotosErrorDomain",
                            code: PHPhotosError.accessRestricted.rawValue,
                            userInfo: [NSLocalizedDescriptionKey: desc]
                        )
                        continuation.resume(throwing: permissionError)
                    }
                })
        }
        #else
        throw URLError(.unsupportedURL)
        #endif
    }

    /// Image counterpart of `saveToPhotoLibrary(fileURL:)` (thumbnail save):
    /// same performChanges continuation + permission-error surfacing.
    private nonisolated func saveImageToPhotoLibrary(fileURL: URL) async throws {
        #if os(iOS)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            let desc = "Thumbnail file was removed before saving to Photos: \(fileURL.lastPathComponent)"
            downloadLog.error("[download] ❌ \(desc)")
            throw URLError(.fileDoesNotExist, userInfo: [NSLocalizedDescriptionKey: desc])
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges(
                {
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: fileURL)
                },
                completionHandler: { success, error in
                    if let error {
                        let nsErr = error as NSError
                        downloadLog.error(
                            "[download] ❌ PHPhotoLibrary thumbnail save error: domain=\(nsErr.domain) code=\(nsErr.code) desc=\(nsErr.localizedDescription)"
                        )
                        continuation.resume(throwing: error)
                    } else if success {
                        continuation.resume()
                    } else {
                        let desc =
                            "Could not save to Photos. Please check Settings → Privacy & Security → Photos and allow SmartTube to add photos."
                        downloadLog.error(
                            "[download] ❌ PHPhotoLibrary thumbnail performChanges returned success=false with no error — likely permission denied"
                        )
                        let permissionError = NSError(
                            domain: "PHPhotosErrorDomain",
                            code: PHPhotosError.accessRestricted.rawValue,
                            userInfo: [NSLocalizedDescriptionKey: desc]
                        )
                        continuation.resume(throwing: permissionError)
                    }
                })
        }
        #else
        throw URLError(.unsupportedURL)
        #endif
    }
}

// MARK: - Download format options (W17 per-download format picker)
//
// Pure derivation of the picker's rows from the same PlayerInfo formats
// the pipeline already selects from, mirroring today's preference order
// exactly instead of inventing a new one:
//   - Per client, the representative format at a height is the
//     highest-bitrate eligible format — the same sort
//     `PlayerInfo.bestMuxedDownloadURL` / `bestAdaptiveVideoURL` use.
//   - A height offered as muxed when either client (Web first, then
//     Android — `tryDirectDownload`'s candidate order) has a muxed MP4
//     at that height; the pipeline tries the direct muxed download
//     before the adaptive merge, so muxed wins the row when both exist.
//   - A height offered as adaptive-merge only from the Android info
//     (the pipeline's adaptive fallback client) and only when that info
//     also has an `audio/mp4` partner to merge with.
//   - Audio-only follows `tryAudioOnlyDownload`'s order (Android, then
//     Web) and exists only when an `audio/mp4` rendition is present.
// Eligibility itself is the pipeline's own: `video/mp4` (+ URL) for
// video, split muxed (two codecs, `", "`) vs adaptive (one codec), and
// `audio/mp4` (+ URL) for audio. WebM/other renditions the MP4-only
// pipeline cannot save to Photos are never offered.
//
// `contentLength` is carried on the option but `VideoFormat` has no
// such field today (the parser drops the payload's `contentLength`),
// so production rows have no size until Core carries it; the
// `contentLengths` map is the seam for that follow-up, and rows
// without a known length simply show no size.

/// One selectable row in the download format picker.
public struct DownloadFormatOption: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case video(height: Int)
        case audioOnly
    }

    public let kind: Kind
    public let mimeType: String
    /// Short codec name from the format (`VideoFormat.codecShortLabel`).
    public let codecLabel: String
    public let fps: Int
    public let bitrate: Int?
    /// True when the representative format is a direct muxed MP4;
    /// false for adaptive-merge video and for audio-only.
    public let isMuxed: Bool
    /// Total bytes when known; nil means the row shows no size.
    public let contentLength: Int64?

    public init(
        kind: Kind,
        mimeType: String,
        codecLabel: String,
        fps: Int = 0,
        bitrate: Int? = nil,
        isMuxed: Bool = false,
        contentLength: Int64? = nil
    ) {
        self.kind = kind
        self.mimeType = mimeType
        self.codecLabel = codecLabel
        self.fps = fps
        self.bitrate = bitrate
        self.isMuxed = isMuxed
        self.contentLength = contentLength
    }

    public var id: String {
        switch kind {
        case .video(let height): return "video-\(height)"
        case .audioOnly: return "audio-only"
        }
    }

    public var height: Int? {
        if case .video(let height) = kind { return height }
        return nil
    }
}

/// What the picker resolved for one video: the offered rows plus
/// whether a subtitle sidecar is expected (any resolved info carries
/// caption tracks — the pipeline's existing best-effort sidecar).
public struct DownloadFormatAvailability: Equatable, Sendable {
    public let options: [DownloadFormatOption]
    public let hasSubtitleSidecar: Bool

    public init(options: [DownloadFormatOption], hasSubtitleSidecar: Bool) {
        self.options = options
        self.hasSubtitleSidecar = hasSubtitleSidecar
    }

    public var isEmpty: Bool { options.isEmpty }
}

public enum DownloadFormatOptions {

    /// Derives picker rows from the Web and Android player infos. Either
    /// info may be nil (fetch failed); heights are de-duplicated (best
    /// format per height), sorted descending, audio-only last.
    public static func availability(
        webInfo: PlayerInfo?,
        androidInfo: PlayerInfo?,
        contentLengths: [UUID: Int64] = [:]
    ) -> DownloadFormatAvailability {
        let hasSubtitleSidecar = [webInfo, androidInfo].contains {
            $0?.captionTracks.isEmpty == false
        }

        // Muxed representatives per height, Web client first (the direct
        // candidate order in `tryDirectDownload`).
        var muxedByHeight: [Int: VideoFormat] = [:]
        for info in [webInfo, androidInfo].compactMap({ $0 }) {
            for format in info.formats where isMuxedMP4(format) && format.height > 0 {
                guard muxedByHeight[format.height] == nil,
                    let best = bestFormat(atHeight: format.height, among: info.formats, where: isMuxedMP4)
                else { continue }
                muxedByHeight[format.height] = best
            }
        }

        // Adaptive representatives per height, Android only (the merge
        // fallback client), and only with an audio partner to merge.
        var adaptiveByHeight: [Int: VideoFormat] = [:]
        if let androidInfo, androidInfo.bestAdaptiveAudioURL != nil {
            var seenHeights: Set<Int> = []
            for format in androidInfo.formats where isAdaptiveVideoMP4(format) && format.height > 0 {
                guard seenHeights.insert(format.height).inserted,
                    let best = bestFormat(
                        atHeight: format.height, among: androidInfo.formats, where: isAdaptiveVideoMP4)
                else { continue }
                adaptiveByHeight[format.height] = best
            }
        }

        var options: [DownloadFormatOption] = []
        for height in Set(muxedByHeight.keys).union(adaptiveByHeight.keys).sorted(by: >) {
            let muxed = muxedByHeight[height]
            guard let representative = muxed ?? adaptiveByHeight[height] else { continue }
            options.append(
                DownloadFormatOption(
                    kind: .video(height: height),
                    mimeType: representative.mimeType,
                    codecLabel: representative.codecShortLabel,
                    fps: representative.fps,
                    bitrate: representative.bitrate,
                    isMuxed: muxed != nil,
                    contentLength: contentLengths[representative.id]))
        }

        // Audio-only, Android first (the `tryAudioOnlyDownload` order);
        // an info without an audio rendition falls through to the next.
        let audioRepresentative = [androidInfo, webInfo].compactMap({ $0 })
            .lazy
            .compactMap(bestAudioFormat(in:))
            .first
        if let audio = audioRepresentative {
            options.append(
                DownloadFormatOption(
                    kind: .audioOnly,
                    mimeType: audio.mimeType,
                    codecLabel: audio.codecShortLabel,
                    bitrate: audio.bitrate,
                    contentLength: contentLengths[audio.id]))
        }

        return DownloadFormatAvailability(options: options, hasSubtitleSidecar: hasSubtitleSidecar)
    }

    /// Muxed download URL for a height-constrained download; a nil
    /// height delegates to `bestMuxedDownloadURL` (today's selection).
    static func muxedURL(in info: PlayerInfo, preferredHeight: Int?) -> URL? {
        guard let preferredHeight else { return info.bestMuxedDownloadURL }
        return bestFormat(atHeight: preferredHeight, among: info.formats, where: isMuxedMP4)?.url
    }

    /// Adaptive video URL for the merge fallback; a nil height delegates
    /// to `bestAdaptiveVideoURL` (today's selection).
    static func adaptiveVideoURL(in info: PlayerInfo, preferredHeight: Int?) -> URL? {
        guard let preferredHeight else { return info.bestAdaptiveVideoURL }
        return bestFormat(atHeight: preferredHeight, among: info.formats, where: isAdaptiveVideoMP4)?.url
    }

    /// Highest-bitrate eligible format at a height — the existing
    /// `PlayerInfo` selection sort (`bitrate` descending, nil as 0).
    private static func bestFormat(
        atHeight height: Int,
        among formats: [VideoFormat],
        where eligible: (VideoFormat) -> Bool
    ) -> VideoFormat? {
        formats
            .filter { eligible($0) && $0.height == height }
            .sorted { ($0.bitrate ?? 0) > ($1.bitrate ?? 0) }
            .first
    }

    /// Highest-bitrate `audio/mp4` rendition, mirroring
    /// `bestAdaptiveAudioURL`'s selection.
    private static func bestAudioFormat(in info: PlayerInfo) -> VideoFormat? {
        info.formats
            .filter { $0.mimeType.hasPrefix("audio/mp4") && $0.url != nil }
            .sorted { ($0.bitrate ?? 0) > ($1.bitrate ?? 0) }
            .first
    }

    private static func isMuxedMP4(_ format: VideoFormat) -> Bool {
        format.mimeType.hasPrefix("video/mp4") && format.mimeType.contains(", ") && format.url != nil
    }

    private static func isAdaptiveVideoMP4(_ format: VideoFormat) -> Bool {
        format.mimeType.hasPrefix("video/mp4") && !format.mimeType.contains(", ") && format.url != nil
    }
}

// MARK: - Download metadata embedding (V3)
//
// Passthrough rewrite (AVAssetReader -> AVAssetWriter, sample-level copy,
// no re-encode) that adds file-level metadata and, for video files, an
// embedded subtitle track to a finished download. Callers always write
// to a NEW temp file and only register it on complete success, so the
// original download is preserved byte-for-byte on any failure.
//
// Findings behind this shape (verified empirically on this Mac's
// AVFCore with a generated tone + 2-cue WebVTT probe, 2026-12-20):
// - A standalone `.vtt` file loads via AVURLAsset as a single `.text`
//   track whose format subtype is `wvtt`. AVAssetWriterInput with
//   mediaType `.text` + that track's format hint passthrough-muxes its
//   samples into an `.mp4` writer, producing a `wvtt`/`text`-handler
//   track with the cues intact (ffprobe shows it as a data/wvtt stream;
//   AVFoundation loads it back as a `.text` track). So subtitle
//   embedding IS honestly possible for our mp4 downloads — no burn-in,
//   no fake muxing. The `.text` input is required (a `.subtitle` input
//   throws: the hint's media type must match), and every AVAssetReader
//   must stay alive for the whole pump (releasing one makes
//   copyNextSampleBuffer throw).
// - Metadata identifiers: use the iTunes space (©nam/©ART/aART/covr).
//   Common identifiers (title/artist/artwork) translated fine for
//   `.m4a` output in the probe but were silently dropped for `.mp4`
//   except when already iTunes keys; iTunes keys persisted in both
//   containers and read back as common metadata too.
// - Scope: audio-only `.m4a` gets metadata (the Seal/mutagen case);
//   video `.mp4` gets metadata + embedded subtitles on the
//   DownloadStore copy only. The Photos-bound file is never rewritten
//   (Photos already saved it before this runs), and the `.vtt` sidecar
//   is still written alongside — players that ignore `wvtt` tracks
//   keep working, and a failed rewrite loses nothing.
// - Chapters (V4 probe, this Mac's AVFCore, 2026-12-20 — NOT shipped):
//   no AVAssetWriter passthrough route produces a real chapter track
//   our readers can see, so downloads carry no chapter metadata.
//   What was probed, with a generated 6 s tone/testsrc source and
//   chapters at 0/2/4 s:
//   * Timed-metadata input (mediaType `.metadata`, format hint from
//     `AVTimedMetadataGroup(item identifier .commonIdentifierTitle)`):
//     `writer.canAdd` is FALSE for `.m4a` and `.m4v` output — adding the
//     input unchecked throws an uncatchable NSException ("AVAssetWriter
//     does not support passthrough for media type meta to
//     com.apple.m4a-audio") and terminates the process, so our `.m4a`
//     audio downloads can never use it. For `.mp4`/`.mov` it is
//     addable, but the output is a `meta`/`mebx` *data* track: the cues
//     read back only through a timed-metadata reader, while
//     `loadChapterMetadataGroups` returns none, `availableChapterLocales`
//     is empty, asset `.metadata` has no chapter items, and ffprobe
//     shows a data stream with no chapters — no player presents it as
//     chapters. Appending without honouring `isReadyForMoreMediaData`
//     also throws ("readyForMoreMediaData is NO") on the third group.
//   * File-level `writer.metadata` with `.quickTimeUserDataChapter`:
//     silently dropped on write; readback has no chapter items and the
//     chapters API stays empty (only the ©nam title persisted).
//   * A plain text/`wvtt` track carrying cue titles is not chapters
//     either (chapters API empty) — real chapters need the track
//     association AVAssetWriter cannot express (no `chpl`/track-
//     reference API exists in its headers).
//   * Positive control: ffmpeg-muxed Nero-chapter MP4 *does* read back
//     through the chapters API (AVFoundation synthesises a `text`
//     chapter track; groups appear under the asset's own locale). The
//     reader understands chapters; the writer simply cannot create
//     them. Embedding chapters would need a non-AVAssetWriter muxer
//     (out of scope here), so the honest boundary is: no chapter embed.

enum DownloadMetadataEmbedder {

    /// Thumbnail URLs tried for artwork / thumbnail save, best first,
    /// de-duplicated: maxres (1280×720, 404s for SD uploads) → the
    /// API-provided thumbnail → the always-available CDN chain.
    static func artworkCandidates(for video: Video) -> [URL] {
        var seen: Set<URL> = []
        var candidates: [URL] = []
        for url in [
            video.maxResThumbnailURL, video.thumbnailURL, video.sdThumbnailURL,
            video.highQualityThumbnailURL, video.mqThumbnailURL,
        ] {
            guard let url, seen.insert(url).inserted else { continue }
            candidates.append(url)
        }
        return candidates
    }

    /// Pure mapping from video fields to file metadata items:
    /// title → ©nam, channel title → ©ART + aART (artist/album-artist),
    /// artwork data → covr. Empty/whitespace strings and missing or
    /// empty artwork are omitted (degraded, never failing).
    static func metadataItems(
        title: String,
        channelTitle: String,
        artworkData: Data?
    ) -> [AVMetadataItem] {
        func stringItem(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value as NSString
            return item
        }
        var items: [AVMetadataItem] = []
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty {
            items.append(stringItem(.iTunesMetadataSongName, trimmedTitle))
        }
        let trimmedChannel = channelTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedChannel.isEmpty {
            items.append(stringItem(.iTunesMetadataArtist, trimmedChannel))
            items.append(stringItem(.iTunesMetadataAlbumArtist, trimmedChannel))
        }
        if let artworkData, !artworkData.isEmpty {
            let artwork = AVMutableMetadataItem()
            artwork.identifier = .iTunesMetadataCoverArt
            artwork.value = artworkData as NSData
            items.append(artwork)
        }
        return items
    }

    /// JPEG-encodes a decoded thumbnail for embedding/saving.
    static func jpegData(from cgImage: CGImage) -> Data? {
        #if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
        let data = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(
            destination, cgImage,
            [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination), data.length > 0 else { return nil }
        return data as Data
        #else
        return nil
        #endif
    }

    private static func cgImage(from image: CachedPlatformImage) -> CGImage? {
        #if canImport(UIKit)
        return image.cgImage
        #elseif canImport(AppKit)
        var rect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        #else
        return nil
        #endif
    }

    /// Best available thumbnail as JPEG data, through the existing
    /// thumbnail pipeline/cache only (no new fetcher): cache hit at the
    /// default bucket first, then the coalesced `ThumbnailPipeline`
    /// fetch (which also populates the cache). Tries each candidate in
    /// order; returns nil when none resolves.
    static func artworkJPEGData(for video: Video) async -> Data? {
        for url in artworkCandidates(for: video) {
            if Task.isCancelled { return nil }
            if let cached = ThumbnailImageCache.shared.image(for: url),
                let cgImage = cgImage(from: cached),
                let data = jpegData(from: cgImage)
            {
                return data
            }
            let key = ThumbnailCacheKey(url: url)
            do {
                let cgImage = try await ThumbnailPipeline.coalescer.value(for: key) {
                    try await ThumbnailPipeline.fetchAndCache(url: url, key: key)
                }
                if let data = jpegData(from: cgImage) {
                    return data
                }
            } catch {
                if Task.isCancelled { return nil }
                downloadLog.notice(
                    "[download] artwork fetch failed for \(url.lastPathComponent): \(error.localizedDescription)")
                continue
            }
        }
        return nil
    }

    /// Passthrough-rewrites `inputURL` to `outputURL`, copying the first
    /// video/audio tracks sample-for-sample and adding `metadataItems`
    /// plus an embedded WebVTT subtitle track when `subtitleVTTURL`
    /// loads as a text track. Throws on unsupported input, writer
    /// failure, empty output, a missing subtitle track after a claimed
    /// subtitle embed, or cancellation; on throw the output file may be
    /// absent or partial and callers must discard it (the input file is
    /// never modified).
    struct RewriteRequest {
        let inputURL: URL
        let outputURL: URL
        let fileType: AVFileType
        let metadataItems: [AVMetadataItem]
        let subtitleVTTURL: URL?
        let subtitleLanguageCode: String?

        init(
            inputURL: URL,
            outputURL: URL,
            fileType: AVFileType,
            metadataItems: [AVMetadataItem],
            subtitleVTTURL: URL? = nil,
            subtitleLanguageCode: String? = nil
        ) {
            self.inputURL = inputURL
            self.outputURL = outputURL
            self.fileType = fileType
            self.metadataItems = metadataItems
            self.subtitleVTTURL = subtitleVTTURL
            self.subtitleLanguageCode = subtitleLanguageCode
        }
    }

    /// One track to passthrough-copy: source track + its asset + writer media type.
    private struct TrackSpec {
        let track: AVAssetTrack
        let sourceAsset: AVURLAsset
        let mediaType: AVMediaType
        let languageTag: String?
    }

    private struct BuiltTrack {
        let reader: AVAssetReader
        let pair: TrackPair
    }

    private typealias TrackPair = (input: AVAssetWriterInput, output: AVAssetReaderTrackOutput)

    static func rewritePassthrough(_ request: RewriteRequest) async throws {
        let inputURL = request.inputURL
        let outputURL = request.outputURL
        let fileType = request.fileType
        let metadataItems = request.metadataItems
        guard FileManager.default.fileExists(atPath: inputURL.path) else {
            throw URLError(.fileDoesNotExist)
        }
        if Task.isCancelled { throw CancellationError() }

        let asset = AVURLAsset(url: inputURL)
        let videoTrack = try await asset.loadTracks(withMediaType: .video).first
        let audioTrack = try await asset.loadTracks(withMediaType: .audio).first
        guard videoTrack != nil || audioTrack != nil else {
            throw URLError(.badServerResponse)
        }

        // Optional subtitle source: the .vtt sidecar file loads as one
        // .text/wvtt track. If it doesn't, skip the subtitle input (the
        // sidecar still ships) rather than failing the metadata embed.
        var subtitle: (asset: AVURLAsset, track: AVAssetTrack)?
        if let subtitleVTTURL = request.subtitleVTTURL {
            subtitle = await subtitleSource(url: subtitleVTTURL)
        }

        try? FileManager.default.removeItem(at: outputURL)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: fileType)
        if !metadataItems.isEmpty {
            writer.metadata = metadataItems
        }

        // Readers are retained in this array for the entire pump:
        // releasing a reader makes its output's copyNextSampleBuffer throw.
        var readers: [AVAssetReader] = []
        var pairs: [TrackPair] = []

        func addTrack(
            _ track: AVAssetTrack, _ sourceAsset: AVURLAsset, _ mediaType: AVMediaType,
            _ languageTag: String?
        ) async throws {
            guard let format = try await track.load(.formatDescriptions).first else {
                throw URLError(.badServerResponse)
            }
            let built = try passthroughPair(
                writer: writer, format: format,
                spec: TrackSpec(
                    track: track, sourceAsset: sourceAsset, mediaType: mediaType,
                    languageTag: languageTag))
            readers.append(built.reader)
            pairs.append(built.pair)
        }

        if let videoTrack {
            try await addTrack(videoTrack, asset, .video, nil)
        }
        if let audioTrack {
            try await addTrack(audioTrack, asset, .audio, nil)
        }
        if let subtitle {
            try await addTrack(
                subtitle.track, subtitle.asset, .text, request.subtitleLanguageCode)
        }
        guard !pairs.isEmpty else {
            throw URLError(.badServerResponse)
        }

        guard writer.startWriting() else {
            throw writer.error ?? URLError(.badServerResponse)
        }
        for reader in readers {
            guard reader.startReading() else {
                throw reader.error ?? URLError(.badServerResponse)
            }
        }
        writer.startSession(atSourceTime: .zero)

        try await pump(pairs: pairs, writer: writer)

        if let failure = await integrityFailure(
            writer: writer, outputURL: outputURL, subtitleEmbedded: subtitle != nil)
        {
            try? FileManager.default.removeItem(at: outputURL)
            throw failure
        }
        _ = readers  // keep readers alive until here (see above)
    }

    /// Loads a `.vtt` file's single `.text` track + format description,
    /// or nil (logged) when it doesn't load as one.
    private static func subtitleSource(url: URL) async -> (asset: AVURLAsset, track: AVAssetTrack)? {
        let asset = AVURLAsset(url: url)
        do {
            let track = try await asset.loadTracks(withMediaType: .text).first
            let formats = try await track?.load(.formatDescriptions) ?? []
            guard let track, !formats.isEmpty else {
                downloadLog.notice(
                    "[download] subtitle embed skipped (no text track in \(url.lastPathComponent))")
                return nil
            }
            return (asset: asset, track: track)
        } catch {
            downloadLog.notice(
                "[download] subtitle embed skipped (\(url.lastPathComponent)): \(error.localizedDescription)")
            return nil
        }
    }

    /// Builds one passthrough writer input + reader output pair for a track.
    private static func passthroughPair(
        writer: AVAssetWriter,
        format: CMFormatDescription,
        spec: TrackSpec
    ) throws -> BuiltTrack {
        let input = AVAssetWriterInput(
            mediaType: spec.mediaType, outputSettings: nil, sourceFormatHint: format)
        input.expectsMediaDataInRealTime = false
        if let languageTag = spec.languageTag, !languageTag.isEmpty {
            input.extendedLanguageTag = languageTag
        }
        writer.add(input)
        let reader = try AVAssetReader(asset: spec.sourceAsset)
        let output = AVAssetReaderTrackOutput(track: spec.track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        return BuiltTrack(reader: reader, pair: (input: input, output: output))
    }

    /// Pumps every pair's samples reader -> writer until all inputs finish,
    /// then finishes writing. Mirrors the adaptive-merge pump above.
    private static func pump(pairs: [TrackPair], writer: AVAssetWriter) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let group = DispatchGroup()
            let queue = DispatchQueue(label: "com.smarttube.embed", qos: .userInitiated)
            nonisolated(unsafe) let unsafeWriter = writer
            for pair in pairs {
                group.enter()
                nonisolated(unsafe) let input = pair.input
                nonisolated(unsafe) let output = pair.output
                input.requestMediaDataWhenReady(on: queue) {
                    while input.isReadyForMoreMediaData {
                        if let buf = output.copyNextSampleBuffer() {
                            input.append(buf)
                        } else {
                            input.markAsFinished()
                            group.leave()
                            return
                        }
                    }
                }
            }
            group.notify(queue: queue) {
                unsafeWriter.finishWriting {
                    if let err = unsafeWriter.error {
                        cont.resume(throwing: err)
                    } else {
                        cont.resume()
                    }
                }
            }
        }
    }

    /// Post-write integrity gate: nil only when the writer completed
    /// cleanly, the output is non-empty, a claimed subtitle embed
    /// produced a real text track, and the task wasn't cancelled.
    private static func integrityFailure(
        writer: AVAssetWriter,
        outputURL: URL,
        subtitleEmbedded: Bool
    ) async -> Error? {
        if Task.isCancelled { return CancellationError() }
        if writer.status != .completed || writer.error != nil {
            return writer.error ?? URLError(.badServerResponse)
        }
        let outputSize =
            ((try? FileManager.default.attributesOfItem(atPath: outputURL.path)[.size] as? NSNumber)?.int64Value) ?? 0
        if outputSize <= 0 { return URLError(.zeroByteResource) }
        if subtitleEmbedded {
            let outputAsset = AVURLAsset(url: outputURL)
            let textTracks = (try? await outputAsset.loadTracks(withMediaType: .text)) ?? []
            if textTracks.isEmpty { return URLError(.badServerResponse) }
        }
        return nil
    }
}
#endif  // ENABLE_DOWNLOADS
