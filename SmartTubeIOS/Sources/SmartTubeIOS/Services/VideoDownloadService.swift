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
// via `downloadPlaylist(...)` (parallel up to the concurrency setting,
// V5). Trigger buttons for the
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
    /// Internal (not private) so tests can name the type in the
    /// `itemDownloadHandler` seam below.
    struct DownloadRequest: Sendable {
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
        /// W18: chapter markers known by the caller (the player's parsed
        /// chapters), embedded into the DownloadStore copy in the same
        /// passthrough rewrite as metadata/subtitles. Empty for card
        /// downloads, which have no chapter context.
        var chapters: [Chapter] = []
    }

    enum ItemOutcome: Sendable, Equatable {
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

    /// Items whose already-transferred bytes are being finalized after a
    /// background relaunch (V5 orphan completion). Resume/retry/enqueue for
    /// these IDs is ignored until finalization settles, so the same video
    /// can never be finalized and re-downloaded concurrently.
    private var recoveringFinalizeIds: Set<String> = []

    /// Last single-item outcome, republished as legacy `state` only once
    /// the queue fully drains — publishing `.done`/`.failed` mid-queue would
    /// trigger RootView/PlayerView alert+`reset()` and cancel the rest.
    private var lastDrainedOutcome: ItemOutcome?

    /// Whether a playlist job currently occupies the service (the pump
    /// starts only this job's items while it is set — see `pumpQueue`).
    private var playlistActive = false

    /// Per-item requested options of the active playlist job, keyed by video
    /// ID (W18). Filled when a job starts, persisted with its job record and
    /// consulted when restored/re-queued work is rebuilt. `preferredHeight`
    /// has no other persisted home (`PendingDownload` deliberately omits it),
    /// so this map is what carries a format choice across a relaunch.
    private var playlistItemOptions: [String: PlaylistItemOptions] = [:]

    /// Enqueue timestamp of the active playlist job, kept stable across
    /// persisted updates (the record's recency decides which job restores).
    private var playlistEnqueuedAt: Date?

    /// Monotonic playlist-run generation, bumped per `runPlaylist` so a
    /// stale cancellation hop can never resume a later job's waiter.
    private var playlistGeneration = 0

    /// Continuation `runPlaylist` suspends on until its job settles (every
    /// item terminal or paused). Resumed (and nilled) by
    /// `signalPlaylistWaiterIfSettled` or on cancellation.
    private var playlistWaiter: (generation: Int, continuation: CheckedContinuation<Void, Never>)?

    /// Test seam: when set, replaces the network download for queued items
    /// (`startItem` — singles and, since V5, playlist items alike) so tests
    /// can drive FIFO/cap/skip/cancel behaviour with fake closures and no
    /// network. Production never sets it.
    var itemDownloadHandler: (@Sendable (DownloadRequest) async -> ItemOutcome)?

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

    /// Whether transfers may use the background URLSession (V5). iOS only:
    /// macOS/tvOS keep the historic foreground paths byte-for-byte below
    /// (`URLSession.bytes` streaming / `download(for:)` on `.default`).
    nonisolated static var usesBackgroundTransfers: Bool {
        #if os(iOS)
        return true
        #else
        return false
        #endif
    }

    /// AppDelegate entry point for
    /// `application(_:handleEventsForBackgroundURLSession:completionHandler:)`
    /// (V5). Recreating the background session with the same identifier is
    /// what lets the system deliver finished-transfer events to a relaunched
    /// app; the stored completion handler fires from
    /// `urlSessionDidFinishEvents`. Unknown identifiers are completed
    /// immediately (they are not ours to serve).
    public static func handleBackgroundEvents(
        identifier: String, completionHandler: @escaping () -> Void
    ) {
        DownloadBackgroundTransferCoordinator.shared.handleBackgroundEvents(
            identifier: identifier, completionHandler: completionHandler)
    }

    public init(
        api: InnerTubeAPI = InnerTubeAPI(),
        downloadStore: DownloadStore? = nil,
        maxConcurrentDownloads: (@Sendable () -> Int)? = nil
    ) {
        self.api = api
        self.downloadStore = downloadStore ?? .shared
        self.maxConcurrentDownloadsProvider =
            maxConcurrentDownloads ?? { AppSettings.load().clampedDownloadMaxConcurrentDownloads }
        restorePlaylistJob()
        restorePendingItems()
        configureBackgroundTransfers()
    }

    /// Points the shared background-transfer coordinator at this store's
    /// downloads directory (staging files live next to `.partial`), wires
    /// the orphan-completion hook, and reconciles any tasks the system still
    /// holds for this app against the persisted pending records.
    private func configureBackgroundTransfers() {
        guard Self.usesBackgroundTransfers else { return }
        let coordinator = DownloadBackgroundTransferCoordinator.shared
        coordinator.configure(
            stagingDirectory: downloadStore.partialURL(for: "staging", mode: .videoAudio)
                .deletingLastPathComponent())
        coordinator.setOrphanCompletionHandler { [weak self] key, _ in
            Task { @MainActor [weak self] in
                await self?.handleOrphanedCompletion(key: key)
            }
        }
        Task { [weak self] in await self?.reconcileBackgroundTasks() }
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
        preferredHeight: Int? = nil,
        chapters: [Chapter] = []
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
            skipIfAlreadyDownloaded: false,
            chapters: chapters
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
        if scheduler.contains(videoId) || recoveringFinalizeIds.contains(videoId) { return }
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

    /// Starts waiting downloads while slots are free. FIFO order is the
    /// scheduler's; the concurrency cap is re-read from settings on every
    /// pump (clamped 1...4 by the scheduler). While a playlist job occupies
    /// the service, only that job's items may start — singles enqueued
    /// meanwhile wait behind them (V5: playlist items ride this same queue,
    /// so they get per-item pause/resume/retry/cancel for free). When the
    /// last active item settles with nothing waiting, the aggregate outcome
    /// is published to legacy `state` (never mid-playlist: the job owns the
    /// terminal state there).
    private func pumpQueue() {
        scheduler.setMaxConcurrentDownloads(maxConcurrentDownloadsProvider())
        // While a playlist job occupies the service only its items may
        // start. Non-job items ahead of them in the FIFO (e.g. a single
        // enqueued during the job's fetch phase, before the job existed)
        // are held aside for this pump and re-enqueued, in order, behind
        // whatever remains — breaking on them instead would deadlock the
        // job against work that itself waits for the job to end.
        var heldNonJobIds: [String] = []
        while scheduler.canStartMore, let nextId = scheduler.pendingIds.first {
            if playlistActive,
                activePlaylistJob?.videoIds.contains(nextId) != true
            {
                scheduler.remove(nextId)
                heldNonJobIds.append(nextId)
                continue
            }
            guard let videoId = scheduler.dequeueNextToStart(),
                let request = waitingRequests.removeValue(forKey: videoId)
            else { break }
            // V4 archive skip, decided at dequeue time (i.e. at this item's
            // start turn, including under parallelism): restored /
            // re-queued / playlist work whose video meanwhile reached the
            // store as a finished download has nothing left to do. The
            // pending record, snapshot and any stale partial are consumed
            // like a completed item; for a playlist item the job records
            // the skip (its own tally, `lastPlaylistSkippedCount` at job
            // end), otherwise the drained outcome is `.done` (the archive
            // goal state). The freed slot starts the next waiting item.
            // Fresh single downloads never reach this branch
            // (`skipIfAlreadyDownloaded` is false for them).
            if request.skipIfAlreadyDownloaded,
                downloadStore.isAlreadyDownloaded(videoId: videoId)
            {
                scheduler.finish(videoId)
                deletePartialFile(videoId: videoId)
                downloadStore.removePending(videoId: videoId)
                removeSnapshot(videoId: videoId)
                if activePlaylistJob?.videoIds.contains(videoId) == true {
                    activePlaylistJob?.markSkipped(videoId)
                    persistActivePlaylistJob()
                } else {
                    queueSkippedCount += 1
                    lastDrainedOutcome = .done
                }
                downloadLog.notice(
                    "[download] queue item skipped (already downloaded) \(videoId)")
                continue
            }
            startItem(request)
        }
        for videoId in heldNonJobIds {
            scheduler.enqueue(videoId)
        }
        syncLegacyCurrentVideo()
        signalPlaylistWaiterIfSettled()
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
        // A playlist job already started a Live Activity under its own
        // title; per-item activities would only overwrite it.
        if isFirstActive, activePlaylistJob == nil {
            #if os(iOS)
            if #available(iOS 16.1, *) {
                startLiveActivity(video: request.video)
            }
            #endif
        }
        let task = Task { [weak self] () -> ItemOutcome in
            guard let self else { return .cancelled }
            let outcome: ItemOutcome
            if let itemDownloadHandler {
                outcome = await itemDownloadHandler(request)
            } else {
                outcome = await performItemDownload(request)
            }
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
        // Playlist items (V5) record their terminal outcome on the job
        // instead of the legacy drained outcome: the job owns the single
        // terminal `state` publish for the whole run. A paused playlist
        // item is NOT terminal — it stays pending on the job (and settled
        // for this run) with its paused snapshot resumable via the queue.
        let isPlaylistItem = activePlaylistJob?.videoIds.contains(videoId) == true
        switch outcome {
        case .done:
            downloadStore.removePending(videoId: videoId)
            deletePartialFile(videoId: videoId)
            removeSnapshot(videoId: videoId)
            if isPlaylistItem {
                activePlaylistJob?.markCompleted(videoId)
            } else {
                lastDrainedOutcome = .done
            }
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
            if isPlaylistItem {
                activePlaylistJob?.markFailed(videoId)
            } else {
                lastDrainedOutcome = .failed(message)
            }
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
            if !isPlaylistItem {
                lastDrainedOutcome = .cancelled
            }
        case .cancelled:
            if Self.usesBackgroundTransfers {
                // Any suspended/reattached background task and its staged
                // bytes die with the item; pause (above) deliberately keeps
                // both so resume continues the very same task.
                DownloadBackgroundTransferCoordinator.shared.cancelTasks(videoId: videoId)
                DownloadBackgroundTransferCoordinator.shared.removeStagedFiles(videoId: videoId)
            }
            downloadStore.removePending(videoId: videoId)
            deletePartialFile(videoId: videoId)
            removeSnapshot(videoId: videoId)
            if isPlaylistItem {
                activePlaylistJob?.markCancelled(videoId)
            } else {
                lastDrainedOutcome = .cancelled
            }
        }
        if isPlaylistItem { persistActivePlaylistJob() }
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
            if Self.usesBackgroundTransfers {
                // V5: suspend (don't cancel) the background transfer task and
                // detach its awaiter — cancelling the Swift item task below
                // then surfaces as `.cancelled` for `finishItem` while the
                // system task stays suspended, resumable by the very same
                // task on resume (no Range re-request, no duplicate).
                DownloadBackgroundTransferCoordinator.shared.markDetached(videoId: videoId)
            }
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
        if Self.usesBackgroundTransfers {
            // Covers paused items whose suspended background task is not in
            // `activeItemTasks` anymore: cancel it and drop its staged bytes
            // so a later reconcile can never resurrect a cancelled download.
            let coordinator = DownloadBackgroundTransferCoordinator.shared
            coordinator.cancelTasks(videoId: videoId)
            coordinator.removeStagedFiles(videoId: videoId)
        }
        if let task = activeItemTasks[videoId] {
            task.cancel()
            return
        }
        scheduler.remove(videoId)
        waitingRequests[videoId] = nil
        downloadStore.removePending(videoId: videoId)
        deletePartialFile(videoId: videoId)
        removeSnapshot(videoId: videoId)
        // A waiting playlist item cancelled here is terminal for the job
        // (it will never start); the pump below re-evaluates settlement.
        if activePlaylistJob?.videoIds.contains(videoId) == true {
            activePlaylistJob?.markCancelled(videoId)
            persistActivePlaylistJob()
        }
        pumpQueue()
    }

    private func requeue(videoId: String) {
        guard !scheduler.contains(videoId), activeItemTasks[videoId] == nil,
            !recoveringFinalizeIds.contains(videoId),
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
            // A playlist item keeps the format height persisted with its job
            // (W18); `PendingDownload` itself has no height field.
            preferredHeight: item.playlistId == nil
                ? nil : playlistItemOptions[videoId]?.preferredHeight,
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

    /// Restores the playlist job that was running when the process died
    /// (W18). The persisted record is the aggregate authority: terminal marks
    /// are replayed, items with no queue record are reconciled against the
    /// archive (skipped when already downloaded, cancelled otherwise), and a
    /// failed queue item becomes terminal so the job can settle. Pending
    /// records are then restored by `restorePendingItems` with the job's
    /// per-item options; a settling task clears the record and publishes the
    /// finish summary without firing the legacy done/failed alert.
    private func restorePlaylistJob() {
        guard activePlaylistJob == nil, !playlistActive else { return }
        guard
            let record = downloadStore.playlistJobs.sorted(by: { $0.enqueuedAt > $1.enqueuedAt })
                .first
        else { return }
        // One job runs at a time. Older records cannot be resumed coherently;
        // their pending items still restore as ordinary queue work.
        for stale in downloadStore.playlistJobs where stale.playlistId != record.playlistId {
            downloadLog.notice("[download] dropping unreachable persisted playlist job \(stale.playlistId)")
            downloadStore.removePlaylistJob(playlistId: stale.playlistId)
        }
        var job = record.job
        playlistItemOptions = record.itemOptions
        playlistEnqueuedAt = record.enqueuedAt
        for videoId in job.pendingVideoIds {
            if let pending = downloadStore.pendingItem(for: videoId) {
                // A failed item stays retryable in the queue but is terminal
                // for the aggregate, exactly as the live run recorded it.
                if pending.status == .failed { job.markFailed(videoId) }
                continue
            }
            if downloadStore.isAlreadyDownloaded(videoId: videoId) {
                job.markSkipped(videoId)
            } else {
                // No queue record and no archive entry: nothing can still
                // download this item, so cancel it to let the job settle.
                job.markCancelled(videoId)
            }
        }
        activePlaylistJob = job
        playlistActive = true
        playlistGeneration += 1
        let generation = playlistGeneration
        persistActivePlaylistJob()
        downloadLog.notice(
            "[download] playlist job restored pending=\(job.pendingVideoIds.count) completed=\(job.completedVideoIds.count) skipped=\(job.skippedCount)"
        )
        downloadTask = Task { [weak self] in
            guard let self else { return }
            await self.waitForPlaylistSettlement(generation: generation)
            await self.finishPlaylistRun(generation: generation, publishesLegacyState: false)
            guard self.playlistGeneration == generation else { return }
            self.playlistActive = false
            self.pumpQueue()
        }
    }

    /// Restores persisted pending items on init: queued items re-enter the
    /// FIFO and pump (slots may be free), paused/failed items are shown
    /// resumable. Items left `.downloading` by a dead process were already
    /// downgraded to `.paused` by `DownloadStore` on load. Items belonging to
    /// a restored playlist job use that job's persisted per-item options
    /// (format height has no home on `PendingDownload`).
    private func restorePendingItems() {
        for item in downloadStore.pendingItems {
            // A playlist item the restored job already records as terminal
            // (completed/skipped/cancelled) is stale queue residue from a
            // crash between the mark and the pending removal: keep the
            // terminal mark and drop the record. Failed items stay
            // retryable on purpose.
            if let job = activePlaylistJob, job.videoIds.contains(item.videoId),
                !job.pendingVideoIds.contains(item.videoId),
                !job.failedVideoIds.contains(item.videoId)
            {
                deletePartialFile(videoId: item.videoId)
                downloadStore.removePending(videoId: item.videoId)
                continue
            }
            let options: PlaylistItemOptions? =
                activePlaylistJob?.videoIds.contains(item.videoId) == true
                ? playlistItemOptions[item.videoId] : nil
            switch item.status {
            case .queued:
                waitingRequests[item.videoId] = DownloadRequest(
                    video: item.video,
                    mode: options?.mode ?? item.mode,
                    includeSubtitles: options?.includeSubtitles ?? item.includeSubtitles,
                    preferredCaptionLanguage: options?.preferredCaptionLanguage
                        ?? item.preferredCaptionLanguage,
                    preferredHeight: options?.preferredHeight,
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

    /// Writes the live playlist aggregate (terminal marks + per-item options)
    /// to the store so a relaunch can rebuild it. No-op when no job is active.
    private func persistActivePlaylistJob() {
        guard let job = activePlaylistJob else { return }
        downloadStore.upsertPlaylistJob(
            PersistedPlaylistJob(
                playlistId: job.playlistId,
                title: job.title,
                mode: job.mode,
                videoIds: job.videoIds,
                completedVideoIds: job.completedVideoIds,
                failedVideoIds: job.failedVideoIds,
                cancelledVideoIds: job.cancelledVideoIds,
                skippedVideoIds: job.skippedVideoIds,
                itemOptions: playlistItemOptions,
                enqueuedAt: playlistEnqueuedAt ?? Date()))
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

    /// Downloads every currently-loadable video in a playlist, in parallel
    /// up to the `downloadMaxConcurrentDownloads` setting (clamped 1...4)
    /// via the shared FIFO queue (V5), following `fetchPlaylistVideos`
    /// continuations up to a safety cap. Start order is playlist order.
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

    /// Cancels only the in-flight video. In a playlist download the
    /// longest-running active item is recorded as cancelled and the next
    /// pending item starts in its slot; for queued downloads the same
    /// longest-running active item is cancelled; with nothing active this
    /// is equivalent to `reset()` for the playlist loop.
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

    /// Cancels every active playlist item and stops pending starts, then
    /// stops the whole playlist job. Already-finished items stay downloaded;
    /// the active job is cleared by the run when it settles. Pending items
    /// are removed through `cancelDownload` (recorded cancelled on the job)
    /// in playlist order — the synchronous loop means a slot freed by an
    /// earlier removal can only start the next pending item, which the
    /// loop then cancels in turn, so nothing new survives the call.
    public func cancelActivePlaylist() {
        currentItemTask?.cancel()
        if let job = activePlaylistJob {
            for videoId in job.videoIds {
                guard let task = activeItemTasks[videoId] else { continue }
                pauseRequestedIds.remove(videoId)
                task.cancel()
            }
            for videoId in job.videoIds where scheduler.pendingIds.contains(videoId) {
                cancelDownload(videoId: videoId)
            }
        }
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
        resumePlaylistWaiter(generation: playlistGeneration)
        playlistActive = false
        if Self.usesBackgroundTransfers {
            for videoId in activeItemTasks.keys {
                DownloadBackgroundTransferCoordinator.shared.cancelTasks(videoId: videoId)
                DownloadBackgroundTransferCoordinator.shared.removeStagedFiles(videoId: videoId)
            }
        }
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
        if let job = activePlaylistJob {
            downloadStore.removePlaylistJob(playlistId: job.playlistId)
        }
        activePlaylistJob = nil
        currentVideoId = nil
        currentVideoTitle = nil
        // `lastPlaylistSkippedCount` deliberately survives: it is the finish
        // summary shown by DownloadsView after the job clears (auto-reset on
        // `.done` must not wipe it). The next playlist run replaces it and
        // `dismissPlaylistSkippedSummary()` clears it explicitly.
        state = .idle
    }

    /// Dismisses the finish summary of the last playlist run (the archive
    /// skip count shown by DownloadsView). Never touches queue/store state.
    public func dismissPlaylistSkippedSummary() {
        lastPlaylistSkippedCount = 0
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

    /// Parallel run over the shared queue (V5): every item is enqueued in
    /// playlist order, the FIFO pump starts them up to the concurrency cap
    /// (archive-skip decided at each item's start turn in the pump), and
    /// this run suspends until every item is terminal (done/failed/
    /// cancelled/skipped) or paused — the job is terminal exactly then.
    /// Per-item pause/resume/retry/cancel work through the queue UI because
    /// items are ordinary queue work items now. Cancelling the run task
    /// (cancel-all) wakes the wait and stops pending starts (already
    /// removed by `cancelActivePlaylist`); active items cancelled by that
    /// call are awaited below so their cancelled marks land before the
    /// finish tally. Publishing per-item terminal `state` is deliberately
    /// avoided — only the final aggregate state is terminal, so RootView's
    /// done/failed alert fires once per playlist.
    private func runPlaylist(
        job: PlaylistDownloadJob,
        videosById: [String: Video],
        includeSubtitles: Bool,
        preferredCaptionLanguage: String?
    ) async {
        playlistGeneration += 1
        let generation = playlistGeneration
        activePlaylistJob = job
        // A new run supersedes the previous finish summary.
        lastPlaylistSkippedCount = 0
        playlistEnqueuedAt = Date()
        playlistItemOptions = [:]
        for videoId in job.videoIds {
            playlistItemOptions[videoId] = PlaylistItemOptions(
                preferredHeight: nil,
                mode: job.mode,
                includeSubtitles: includeSubtitles,
                preferredCaptionLanguage: preferredCaptionLanguage)
        }
        for videoId in job.videoIds {
            guard !Task.isCancelled else { break }
            guard let video = videosById[videoId] else {
                activePlaylistJob?.markFailed(videoId)
                continue
            }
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
            // Enqueue pumps immediately: up to the cap starts now (in
            // playlist order), the rest wait FIFO. The pump's dequeue-time
            // archive skip records already-downloaded items as skipped on
            // the job without any stream work.
            enqueue(request)
        }
        // Every item now has a queue record; the job snapshot can rebuild
        // this run (and its per-item options) after a relaunch.
        persistActivePlaylistJob()
        await waitForPlaylistSettlement(generation: generation)
        await finishPlaylistRun(generation: generation, publishesLegacyState: true)
    }

    /// Shared tail of a playlist run, live or restored: lets cancelled active
    /// items settle so their marks land, clears the aggregate, removes the
    /// persisted record, publishes the finish summary and (for live runs) the
    /// legacy terminal state. A restored run publishes no legacy state, so a
    /// relaunch never fires the done/failed alert.
    private func finishPlaylistRun(generation: Int, publishesLegacyState: Bool) async {
        guard playlistGeneration == generation else { return }
        if Task.isCancelled {
            // Let cancelled active items settle (their `finishItem` marks
            // land on the job) before capturing the finish tally, as the
            // old sequential loop did by awaiting its single item task.
            let outstanding =
                activePlaylistJob.map { job in
                    job.videoIds.compactMap { activeItemTasks[$0] }
                } ?? []
            for task in outstanding {
                _ = await task.value
            }
        }
        // A reset/new job may have taken over while awaiting the items.
        guard playlistGeneration == generation else { return }
        let finishedJob = activePlaylistJob
        activePlaylistJob = nil
        currentVideoId = nil
        currentVideoTitle = nil
        if let finishedJob {
            downloadStore.removePlaylistJob(playlistId: finishedJob.playlistId)
        }
        // Finish-time archive summary (V4): the job is cleared above, so
        // publish its skipped count for the summary surfaces and log the
        // full tally. Cancelled runs keep their historic `.idle` ending
        // below; the count still describes the items skipped before cancel.
        // Only a job that actually finished may replace the summary: a
        // cancelled settling task after `reset()` finds no job and must not
        // wipe a previous run's summary.
        if let finishedJob {
            lastPlaylistSkippedCount = finishedJob.skippedCount
        }
        downloadLog.notice(
            "[download] playlist finished completed=\(finishedJob?.completedVideoIds.count ?? 0) skipped=\(finishedJob?.skippedCount ?? 0) failed=\(finishedJob?.failedVideoIds.count ?? 0) cancelled=\(finishedJob?.cancelledVideoIds.count ?? 0)"
        )
        guard publishesLegacyState else {
            // Relaunch restore: never fire the done/failed alert for work
            // that finished (or settled) in a previous process. Clear the
            // transient fetching state the restored pump may have set.
            state = .idle
            return
        }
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

    /// Whether the active playlist job has settled for this run: every
    /// item reached a terminal mark (completed/failed/cancelled/skipped)
    /// or is paused (non-terminal, resumable via the queue — the run ends
    /// and the paused item continues as ordinary queue work). With no
    /// active job the run is trivially settled.
    private func isPlaylistSettled() -> Bool {
        guard let job = activePlaylistJob else { return true }
        let terminal = Set(
            job.completedVideoIds + job.failedVideoIds + job.cancelledVideoIds
                + job.skippedVideoIds)
        let paused = Set(
            queueItems.compactMap { snapshot -> String? in
                if case .paused = snapshot.status { return snapshot.videoId }
                return nil
            })
        return job.videoIds.allSatisfy { terminal.contains($0) || paused.contains($0) }
    }

    /// Resumes the suspended `runPlaylist` when the job has settled (called
    /// from the pump, which every finish/pause/cancel path funnels through).
    private func signalPlaylistWaiterIfSettled() {
        guard let waiter = playlistWaiter, isPlaylistSettled() else { return }
        playlistWaiter = nil
        waiter.continuation.resume()
    }

    /// Resumes the suspended `runPlaylist` for one generation (cancellation
    /// hop / `reset()`); a no-op when that generation already resumed.
    private func resumePlaylistWaiter(generation: Int) {
        guard let waiter = playlistWaiter, waiter.generation == generation else { return }
        playlistWaiter = nil
        waiter.continuation.resume()
    }

    /// Suspends until the playlist job settles or the enclosing task is
    /// cancelled. Cancellation hops back to the main actor guarded by the
    /// run generation, so it can never resume a later job's waiter.
    private func waitForPlaylistSettlement(generation: Int) async {
        guard !isPlaylistSettled(), !Task.isCancelled else { return }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                playlistWaiter = (generation: generation, continuation: continuation)
                // Settlement may have raced ahead while enqueueing (e.g.
                // every item archive-skipped synchronously in the pump,
                // before this waiter existed).
                signalPlaylistWaiterIfSettled()
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.resumePlaylistWaiter(generation: generation)
            }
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

    /// Fetches both adaptive legs concurrently with explicit UA per-request
    /// and returns their source files + HTTP statuses. V5: on iOS the legs
    /// run as background-session download tasks (delegate-moved into
    /// deterministic staging files) so they keep progressing while the app
    /// is suspended; legs staged by a previous process are reused instead of
    /// re-downloaded. macOS/tvOS keep the historic foreground
    /// `download(for:)` legs.
    private struct AdaptiveLegSources {
        let videoSourceURL: URL
        let audioSourceURL: URL
        let videoStatus: Int
        let audioStatus: Int
    }

    nonisolated private func downloadAdaptiveLegs(
        videoURL: URL, audioURL: URL, videoId: String, userAgent: String
    ) async throws -> AdaptiveLegSources {
        let videoReq = VideoDownloadService.cdnRequest(for: videoURL, userAgent: userAgent)
        let audioReq = VideoDownloadService.cdnRequest(for: audioURL, userAgent: userAgent)
        let videoKey = BackgroundDownloadTaskKey(videoId: videoId, leg: .adaptiveVideo, appendOffset: 0)
        let audioKey = BackgroundDownloadTaskKey(videoId: videoId, leg: .adaptiveAudio, appendOffset: 0)
        let coordinator = DownloadBackgroundTransferCoordinator.shared
        let videoStaged = coordinator.stagingURL(for: videoKey)
        let audioStaged = coordinator.stagingURL(for: audioKey)
        func stagedSize(_ url: URL) -> Int64 {
            ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value) ?? 0
        }
        if VideoDownloadService.usesBackgroundTransfers, stagedSize(videoStaged) > 0,
            stagedSize(audioStaged) > 0
        {
            downloadLog.notice("[download] adaptive legs reused from background staging \(videoId)")
            return AdaptiveLegSources(
                videoSourceURL: videoStaged, audioSourceURL: audioStaged, videoStatus: 200, audioStatus: 200)
        }
        if VideoDownloadService.usesBackgroundTransfers {
            async let videoLeg = coordinator.download(
                request: videoReq, key: videoKey, rangeVerification: nil, progress: nil)
            async let audioLeg = coordinator.download(
                request: audioReq, key: audioKey, rangeVerification: nil, progress: nil)
            let (videoResult, audioResult) = try await (videoLeg, audioLeg)
            guard (200..<300).contains(videoResult.statusCode),
                (200..<300).contains(audioResult.statusCode)
            else {
                throw URLError(.badServerResponse)
            }
            return AdaptiveLegSources(
                videoSourceURL: videoResult.stagingURL, audioSourceURL: audioResult.stagingURL,
                videoStatus: videoResult.statusCode, audioStatus: audioResult.statusCode)
        }
        async let videoTemp = VideoDownloadService.cdnSession.download(for: videoReq)
        async let audioTemp = VideoDownloadService.cdnSession.download(for: audioReq)
        let (videoResult, audioResult) = try await (videoTemp, audioTemp)
        return AdaptiveLegSources(
            videoSourceURL: videoResult.0, audioSourceURL: audioResult.0,
            videoStatus: (videoResult.1 as? HTTPURLResponse)?.statusCode ?? 0,
            audioStatus: (audioResult.1 as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// Downloads best adaptive video-only and audio-only MP4 streams concurrently,
    /// then merges them into a single MP4 using AVAssetWriter for true passthrough
    /// (sample-level copy, no re-encode of codec data).
    private nonisolated func mergeAdaptiveStreams(
        videoURL: URL, audioURL: URL, videoId: String,
        userAgent: String = InnerTubeClients.iOS.userAgent
    ) async throws -> URL {
        let legs = try await downloadAdaptiveLegs(
            videoURL: videoURL, audioURL: audioURL, videoId: videoId, userAgent: userAgent)
        let videoSourceURL = legs.videoSourceURL
        let audioSourceURL = legs.audioSourceURL
        let videoStatus = legs.videoStatus
        let audioStatus = legs.audioStatus

        let videoFile = FileManager.default.temporaryDirectory.appendingPathComponent("\(videoId)-vid.mp4")
        let audioFile = FileManager.default.temporaryDirectory.appendingPathComponent("\(videoId)-aud.mp4")
        try? FileManager.default.removeItem(at: videoFile)
        try? FileManager.default.removeItem(at: audioFile)
        try FileManager.default.moveItem(at: videoSourceURL, to: videoFile)
        try FileManager.default.moveItem(at: audioSourceURL, to: audioFile)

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
        return try await muxAdaptiveFiles(videoFile: videoFile, audioFile: audioFile, destURL: destURL)
    }

    /// AVAssetWriter passthrough mux of the two downloaded leg files (moved
    /// verbatim out of `mergeAdaptiveStreams` for the length gate): reads
    /// compressed samples directly from the source tracks and writes them
    /// to the new container without decoding.
    nonisolated private func muxAdaptiveFiles(videoFile: URL, audioFile: URL, destURL: URL) async throws -> URL {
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
        if Self.usesBackgroundTransfers {
            // V5: iOS transfers run on the background URLSession below; the
            // `bytes()` implementation in this function remains the macOS/
            // tvOS path (and the reference semantics it mirrors).
            return try await backgroundDownloadToTemp(
                url: url, videoId: videoId, userAgent: userAgent,
                fileExtension: fileExtension, mode: mode)
        }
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

    // MARK: - Background transfers (V5, iOS)

    /// Background-session counterpart of the `bytes()` streaming path above,
    /// with identical outcomes: returns the finished temp file the callers
    /// already expect, assembled through the same `.partial` file and the
    /// same `DownloadResumePolicy` Range rules. The differences are where
    /// the bytes live while in flight (a system temp file owned by the
    /// background task, moved to a deterministic staging file by the
    /// delegate) and what pause means (task suspended + awaiter detached,
    /// instead of the stream loop being cancelled mid-write).
    ///
    /// - Fresh attempt (no usable partial): plain background download task.
    /// - Resume with a partial the server advertised ranges for: `Range`
    ///   header + `didCompleteWithResponse` verification in the coordinator.
    ///   A verified 206 appends its staging file to `.partial`; a 200 (Range
    ///   ignored) replaces `.partial` with the full body; a mismatched 206
    ///   cancels and retries fresh exactly once here.
    /// - Reattach: a suspended task left by pause, or rediscovered after a
    ///   relaunch (`taskDescription` key match), is resumed and awaited —
    ///   never duplicated.
    /// - Cancellation (pause-detach, cancel, error): the `.partial` file is
    ///   untouched by the background task, so the recorded truth is simply
    ///   its on-disk size plus any response facts the coordinator captured.
    private func backgroundDownloadToTemp(
        url: URL,
        videoId: String,
        userAgent: String,
        fileExtension: String,
        mode: DownloadMode
    ) async throws -> StreamedDownload {
        let partialURL = downloadStore.partialURL(for: videoId, mode: mode)
        let fm = FileManager.default
        let coordinator = DownloadBackgroundTransferCoordinator.shared
        var forceFresh = false
        var attempt = 0
        while true {
            attempt += 1
            let pending = downloadStore.pendingItem(for: videoId)
            let recordedPartial: Int64 =
                ((try? fm.attributesOfItem(atPath: partialURL.path)[.size] as? NSNumber)?.int64Value) ?? 0

            var key = BackgroundDownloadTaskKey(videoId: videoId, leg: .direct, appendOffset: 0)
            var rangeVerification: DownloadBackgroundTransferCoordinator.RangeVerification?
            var offset: Int64 = 0
            if !forceFresh, let existingKey = coordinator.knownKey(videoId: videoId, leg: .direct) {
                key = existingKey
                offset = existingKey.appendOffset
            } else if !forceFresh, recordedPartial > 0, pending?.supportsRangeResume == true,
                case .append(let resumeOffset) = DownloadResumePolicy.resumeDecision(
                    advertisedAtStart: true, partialBytes: recordedPartial)
            {
                offset = resumeOffset
                key = BackgroundDownloadTaskKey(videoId: videoId, leg: .direct, appendOffset: offset)
                rangeVerification = .init(
                    offset: offset, expectedTotalBytes: pending?.expectedTotalBytes)
            }

            var request = Self.cdnRequest(for: url, userAgent: userAgent)
            if rangeVerification != nil {
                request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range")
            }
            let expectedTotal = pending?.expectedTotalBytes
            let attemptOffset = offset
            let result: DownloadBackgroundTransferCoordinator.TransferResult
            do {
                result = try await coordinator.download(
                    request: request, key: key, rangeVerification: rangeVerification,
                    progress: { [weak self] written, expected in
                        Task { @MainActor [weak self] in
                            guard let self,
                                let total = expectedTotal ?? (expected > 0 ? attemptOffset + expected : nil),
                                total > 0
                            else { return }
                            self.updateItemProgress(
                                videoId: videoId,
                                progress: Double(attemptOffset + written) / Double(total))
                        }
                    })
            } catch DownloadBackgroundTransferCoordinator.BackgroundTransferError.rangeVerificationFailed {
                // Unusable 206 slice: the staging body is discarded by the
                // coordinator contract (never assembled); retry fresh once.
                guard attempt == 1 else { throw URLError(.badServerResponse) }
                downloadLog.notice(
                    "[download] background Range verification failed, retrying fresh \(videoId)")
                forceFresh = true
                continue
            } catch {
                let onDisk: Int64 =
                    ((try? fm.attributesOfItem(atPath: partialURL.path)[.size] as? NSNumber)?.int64Value) ?? 0
                let info = coordinator.responseInfo(forKey: key)
                updatePendingStreamMeta(
                    videoId: videoId, partialBytes: onDisk,
                    supportsRangeResume: info.supportsRangeResume ?? pending?.supportsRangeResume ?? false,
                    expectedTotalBytes: info.totalBytes ?? pending?.expectedTotalBytes)
                throw error
            }

            return try assembleBackgroundTransfer(
                result: result, partialURL: partialURL, videoId: videoId,
                fileExtension: fileExtension)
        }
    }

    /// Moves a finished background staging file through the `.partial`
    /// pipeline to the temp destination the callers expect (append for a
    /// verified 206, replace otherwise), mirroring the streaming path's
    /// final step and pending-meta bookkeeping.
    private func assembleBackgroundTransfer(
        result: DownloadBackgroundTransferCoordinator.TransferResult,
        partialURL: URL,
        videoId: String,
        fileExtension: String
    ) throws -> StreamedDownload {
        let fm = FileManager.default
        guard (200..<300).contains(result.statusCode) else {
            throw URLError(.badServerResponse)
        }
        try? fm.createDirectory(
            at: partialURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if result.appendOffset > 0 {
            guard fm.fileExists(atPath: partialURL.path) else {
                // Verified-206 slice with nothing to append to would
                // corrupt; fail like the bytes path's bad-response arm.
                throw URLError(.badServerResponse)
            }
            try appendFileContents(at: result.stagingURL, to: partialURL)
            try? fm.removeItem(at: result.stagingURL)
        } else {
            try? fm.removeItem(at: partialURL)
            try fm.moveItem(at: result.stagingURL, to: partialURL)
        }
        let destURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(videoId).\(fileExtension)")
        try? fm.removeItem(at: destURL)
        try fm.moveItem(at: partialURL, to: destURL)
        let finalSize: Int64 =
            ((try? fm.attributesOfItem(atPath: destURL.path)[.size] as? NSNumber)?.int64Value) ?? 0
        updatePendingStreamMeta(
            videoId: videoId, partialBytes: 0,
            supportsRangeResume: result.supportsRangeResume,
            expectedTotalBytes: result.totalBytes)
        return StreamedDownload(
            fileURL: destURL, supportsRangeResume: result.supportsRangeResume,
            totalBytes: result.totalBytes, bytesWritten: finalSize)
    }

    /// Chunked append of a finished staging file onto the `.partial` file
    /// (Range-verified 206 body). Never loads a whole video into memory.
    private func appendFileContents(at source: URL, to destination: URL) throws {
        let reader = try FileHandle(forReadingFrom: source)
        defer { try? reader.close() }
        let writer = try FileHandle(forWritingTo: destination)
        defer { try? writer.close() }
        _ = try writer.seekToEndOfFile()
        while true {
            guard let chunk = try reader.read(upToCount: 256 * 1024), !chunk.isEmpty else { break }
            try writer.write(contentsOf: chunk)
        }
    }

    /// Launch reconciliation (V5): rediscover background tasks, rebuild the
    /// coordinator registry from them, then apply the pure reconciler's
    /// decisions against the persisted pending records (`DownloadStore`
    /// already downgraded dead `.downloading` records to `.paused`).
    /// Reattached tasks are NOT started or duplicated here: a suspended one
    /// resumes only when the user resumes its item; a running one keeps
    /// going under the system and completes into staging. A direct/audio
    /// transfer that already completed while the app was dead is finalized
    /// from staging (local work only — no re-download).
    private func reconcileBackgroundTasks() async {
        guard Self.usesBackgroundTransfers else { return }
        let coordinator = DownloadBackgroundTransferCoordinator.shared
        let discovered = await coordinator.discoveredTasks()
        let pendings = downloadStore.pendingItems.map {
            BackgroundDownloadReconciler.PendingDescriptor(
                videoId: $0.videoId, status: $0.status,
                partialBytes: $0.partialBytes, supportsRangeResume: $0.supportsRangeResume)
        }
        coordinator.updateRangeExpectedTotals(
            Dictionary(
                uniqueKeysWithValues: downloadStore.pendingItems.compactMap { item in
                    item.expectedTotalBytes.map { (item.videoId, $0) }
                }))
        let actions = BackgroundDownloadReconciler.actions(
            pending: pendings, discovered: discovered, completedKeys: coordinator.completedKeys())
        for action in actions {
            switch action {
            case .reattachTask(let key):
                downloadLog.notice(
                    "[download] background task reattached \(key.identifier) state-preserved, no duplicate started"
                )
            case .finalizeStagedDirect(let key):
                downloadLog.notice("[download] finalizing background-completed transfer \(key.videoId)")
                await finalizeRecoveredDirectDownload(key: key)
            case .stagedLegsAwaitingResume(let videoId):
                downloadLog.notice(
                    "[download] adaptive legs staged in background; resume reuses them \(videoId)")
            case .awaitResumeAfterLoss(let videoId):
                downloadLog.notice(
                    "[download] background task lost; item stays paused-with-partial \(videoId)")
            case .cancelOrphanedTask(let key):
                downloadLog.notice("[download] cancelling orphaned background task \(key.identifier)")
                coordinator.cancel(key: key)
                coordinator.removeStagedFile(forKey: key)
            }
        }
    }

    /// A transfer finished with no awaiter (the system woke a relaunched
    /// app). Direct/audio stagings finalize immediately; adaptive legs stay
    /// staged until the item is resumed (their merge needs the item flow).
    private func handleOrphanedCompletion(key: BackgroundDownloadTaskKey) async {
        switch key.leg {
        case .direct:
            await finalizeRecoveredDirectDownload(key: key)
        case .adaptiveVideo, .adaptiveAudio:
            downloadLog.notice(
                "[download] adaptive leg completed in background, staged for merge \(key.videoId)")
        }
    }

    /// Finalizes a direct/audio transfer whose bytes already reached the
    /// staging file (V5): the same remux/Photos/metadata tail as the live
    /// paths, driven from the persisted pending record (caption tracks are
    /// re-fetched best-effort by `finishDownloadedVideo`'s existing
    /// empty-tracks fallback). Any failure settles the item failed honestly
    /// and drops the staging file, so a relaunch never loops on it.
    private func finalizeRecoveredDirectDownload(key: BackgroundDownloadTaskKey) async {
        let videoId = key.videoId
        guard !recoveringFinalizeIds.contains(videoId),
            let pending = downloadStore.pendingItem(for: videoId),
            pending.status != .failed
        else { return }
        recoveringFinalizeIds.insert(videoId)
        defer { recoveringFinalizeIds.remove(videoId) }
        let coordinator = DownloadBackgroundTransferCoordinator.shared
        _ = coordinator.claimCompletedResult(forKey: key)
        let stagingURL = coordinator.stagingURL(for: key)
        let stagingSize: Int64 =
            ((try? FileManager.default.attributesOfItem(atPath: stagingURL.path)[.size] as? NSNumber)?.int64Value) ?? 0
        guard stagingSize > 0 else { return }
        let request = DownloadRequest(
            video: pending.video,
            mode: pending.mode,
            includeSubtitles: pending.includeSubtitles,
            preferredCaptionLanguage: pending.preferredCaptionLanguage,
            preferredHeight: nil,
            playlistId: pending.playlistId,
            playlistTitle: pending.playlistTitle,
            skipIfAlreadyDownloaded: true)
        if pending.mode == .audioOnly {
            let taggedURL = await embedAudioMetadata(inputURL: stagingURL, video: pending.video)
            registerDownload(
                request: request, sourceFileURL: taggedURL ?? stagingURL, subtitle: nil)
            try? FileManager.default.removeItem(at: stagingURL)
            if let taggedURL { try? FileManager.default.removeItem(at: taggedURL) }
            finishItem(videoId: videoId, outcome: .done)
            return
        }
        guard await requestPhotoAddAccess() else {
            try? FileManager.default.removeItem(at: stagingURL)
            finishItem(
                videoId: videoId,
                outcome: .failed("Photo library access is required to save the video"))
            return
        }
        do {
            let photosURL = try await passthroughRemux(
                inputURL: stagingURL, videoId: videoId, suffix: "muxed")
            try await saveToPhotoLibrary(fileURL: photosURL)
            let outcome = await finishDownloadedVideo(
                request, sourceFileURL: photosURL, captionTracks: [])
            try? FileManager.default.removeItem(at: photosURL)
            try? FileManager.default.removeItem(at: stagingURL)
            finishItem(videoId: videoId, outcome: outcome)
        } catch {
            try? FileManager.default.removeItem(at: stagingURL)
            finishItem(videoId: videoId, outcome: .failed(error.localizedDescription))
        }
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
                    subtitleLanguageCode: subtitle?.languageCode,
                    chapters: request.chapters))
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
// `contentLength` is carried on the option from the representative
// format's own parsed `contentLength` (V5: the Core parser now decodes
// the payload's string field into `VideoFormat.contentLength`). The
// `contentLengths` map remains as an explicit override seam (map wins
// when present for the representative). Rows without a known length
// simply show no size. Muxed rows use their single file's length;
// adaptive-merge rows (W18) sum the video track and the audio partner
// the merge will also download, staying absent when either is unknown.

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
        let audioPartner = androidInfo.flatMap(bestAudioFormat(in:))
        for height in Set(muxedByHeight.keys).union(adaptiveByHeight.keys).sorted(by: >) {
            let muxed = muxedByHeight[height]
            guard let representative = muxed ?? adaptiveByHeight[height] else { continue }
            let contentLength: Int64?
            if muxed != nil {
                // Muxed rows carry the one file's own length, unchanged.
                contentLength = contentLengths[representative.id] ?? representative.contentLength
            } else {
                // Adaptive-merge rows download the video track AND the audio
                // partner, so the honest total is both lengths; unknown on
                // either side stays unknown.
                contentLength = mergedContentLength(
                    video: representative, audio: audioPartner,
                    contentLengths: contentLengths)
            }
            options.append(
                DownloadFormatOption(
                    kind: .video(height: height),
                    mimeType: representative.mimeType,
                    codecLabel: representative.codecShortLabel,
                    fps: representative.fps,
                    bitrate: representative.bitrate,
                    isMuxed: muxed != nil,
                    contentLength: contentLength))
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
                    contentLength: contentLengths[audio.id] ?? audio.contentLength))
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

    /// Total bytes of an adaptive-merge row: the video track plus the audio
    /// partner the merge downloads. Unknown on either side stays unknown
    /// (the picker shows no size rather than a half-truth); a sum that
    /// overflows `Int64` is treated as unknown too. The explicit
    /// `contentLengths` override map wins per leg, like muxed rows.
    private static func mergedContentLength(
        video: VideoFormat, audio: VideoFormat?, contentLengths: [UUID: Int64]
    ) -> Int64? {
        guard let videoLength = contentLengths[video.id] ?? video.contentLength,
            let audio, let audioLength = contentLengths[audio.id] ?? audio.contentLength
        else { return nil }
        let (sum, overflow) = videoLength.addingReportingOverflow(audioLength)
        return overflow ? nil : sum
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
//     them.
// - Chapters (W18, SHIPPED as a post-pass): ablating ffmpeg's chaptered
//   MP4 isolated the reader's actual requirement: the Nero `chpl` box
//   alone is ignored, while the chapter text track + its `tref/chap`
//   association is both necessary and sufficient. So AVAssetWriter
//   output is fixed up after writing: `MP4ChapterTrackInjector` appends
//   a tx3g chapter track (one length-prefixed title sample per chapter)
//   to `moov`, its samples to `mdat`, and `tref/chap` to the video/audio
//   tracks. Verified reading back via `loadChapterMetadataGroups` and
//   ffprobe for both `.mp4` and `.m4a`; existing tracks/durations stay
//   intact and any failure leaves today's output untouched.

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
        /// Chapter markers to embed as a chapter text track after the
        /// writer finishes (W18, see `MP4ChapterTrackInjector`). Empty
        /// keeps today's output byte-for-byte.
        let chapters: [Chapter]

        init(
            inputURL: URL,
            outputURL: URL,
            fileType: AVFileType,
            metadataItems: [AVMetadataItem],
            subtitleVTTURL: URL? = nil,
            subtitleLanguageCode: String? = nil,
            chapters: [Chapter] = []
        ) {
            self.inputURL = inputURL
            self.outputURL = outputURL
            self.fileType = fileType
            self.metadataItems = metadataItems
            self.subtitleVTTURL = subtitleVTTURL
            self.subtitleLanguageCode = subtitleLanguageCode
            self.chapters = chapters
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
        if !request.chapters.isEmpty {
            // Best effort inside the already-committed rewrite: a failed
            // injection leaves the metadata/subtitle output as today and
            // never fails the download.
            let duration = (try? await asset.load(.duration).seconds) ?? 0
            MP4ChapterTrackInjector.inject(
                into: outputURL, chapters: request.chapters, duration: duration)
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

/// Pure-Swift MP4 chapter-track injector (W18).
///
/// AVAssetWriter cannot express a chapter track (no track-reference or
/// chapter API, see the V4 findings above), but AVFoundation's MP4
/// *reader* does read QuickTime-style chapters: a `text`-handler track
/// referenced from a media track through `tref/chap`, whose samples are
/// length-prefixed UTF-8 titles. W18 probes on this Mac's AVFCore showed:
/// - Nero `chpl` alone is ignored (`availableChapterLocales` stays empty);
/// - the text track + `tref/chap` is both necessary and sufficient -
///   with it, `loadChapterMetadataGroups` synthesises the groups and
///   ffprobe lists the same chapters;
/// - a `tx3g` sample entry with plain `[u16 length][UTF-8]` samples reads
///   back fine (no QuickTime `text`/`gmhd`/font table needed, no `chpl`).
///
/// So after AVAssetWriter has finished, `inject` appends exactly that
/// structure to the finished file:
/// - one chapter title sample per chapter appended at the end of `mdat`;
/// - a new `trak` (tx3g sample entry, media timescale 1000) appended to
///   `moov`;
/// - `tref/chap` pointing at it from the video/audio tracks.
///
/// The supported layout is the one AVAssetWriter itself produces (`moov`
/// last, immediately after `mdat`); anything else returns `false` and
/// leaves the file untouched, so chapters degrade but the download never
/// does. All table offsets are absolute file offsets and only bytes after
/// `mdat` are rewritten, so existing `stco`/`co64` entries stay valid.
enum MP4ChapterTrackInjector {

    /// One box header located inside a `Data` buffer or a file.
    struct BoxHeader: Equatable {
        let type: UInt32
        let start: Int
        let headerSize: Int
        let size: Int

        var end: Int { start + size }
        var payloadStart: Int { start + headerSize }
    }

    /// One chapter rendered as a chapter-track sample.
    struct ChapterSample: Equatable {
        let startMilliseconds: UInt32
        let durationMilliseconds: UInt32
        let title: String

        /// tx3g sample: 16-bit big-endian byte length + UTF-8 text.
        var payload: Data {
            let text = Data(title.utf8)
            var data = Data()
            data.append(u16Data(UInt16(text.count)))
            data.append(text)
            return data
        }
    }

    private enum FourCC {
        static let moov = code("moov")
        static let mdat = code("mdat")
        static let mvhd = code("mvhd")
        static let trak = code("trak")
        static let tkhd = code("tkhd")
        static let edts = code("edts")
        static let tref = code("tref")
        static let chap = code("chap")
        static let mdia = code("mdia")
        static let hdlr = code("hdlr")
        static let minf = code("minf")
        static let stbl = code("stbl")
        static let stsd = code("stsd")
        static let stts = code("stts")
        static let stsc = code("stsc")
        static let stsz = code("stsz")
        static let stco = code("stco")
        static let co64 = code("co64")
        static let dinf = code("dinf")
        static let dref = code("dref")
        static let url = code("url ")
        static let mdhd = code("mdhd")
        static let udta = code("udta")
        static let tx3g = code("tx3g")
        static let text = code("text")
        static let video = code("vide")
        static let audio = code("soun")

        static func code(_ value: String) -> UInt32 {
            var result: UInt32 = 0
            for byte in value.utf8.prefix(4) {
                result = (result << 8) | UInt32(byte)
            }
            return result
        }
    }

    // MARK: Entry point

    /// Embeds `chapters` into the finished writer output at `url`.
    /// Returns false - file untouched - for fewer than two usable
    /// chapters, an unsupported layout, or any I/O failure.
    @discardableResult
    static func inject(into url: URL, chapters: [Chapter], duration: TimeInterval) -> Bool {
        let samples = chapterSamples(from: chapters, duration: duration)
        guard samples.count >= 2 else { return false }
        do {
            return try performInjection(into: url, samples: samples)
        } catch {
            downloadLog.notice(
                "[download] chapter track skipped \(url.lastPathComponent): \(error.localizedDescription)")
            return false
        }
    }

    /// Sorted, de-duplicated, duration-clamped chapter samples. The first
    /// chapter is pinned to 0 because the chapter track's timeline starts
    /// there (AVFoundation would stretch it backwards anyway); empty
    /// titles and starts at/after the media duration are dropped. Returns
    /// fewer than two samples when there is nothing worth a chapter track.
    static func chapterSamples(from chapters: [Chapter], duration: TimeInterval) -> [ChapterSample] {
        guard duration.isFinite, duration > 0 else { return [] }
        let durationMilliseconds = UInt32(
            min((duration * 1000).rounded(), Double(UInt32.max)))
        guard durationMilliseconds > 0 else { return [] }
        var starts: [UInt32] = []
        var titles: [String] = []
        for chapter in chapters.sorted(by: { $0.startTime < $1.startTime }) {
            let title = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, chapter.startTime.isFinite, chapter.startTime < duration else { continue }
            var start = UInt32(min((max(chapter.startTime, 0) * 1000).rounded(), Double(UInt32.max)))
            if starts.isEmpty { start = 0 }
            guard start < durationMilliseconds, !starts.contains(start) else { continue }
            starts.append(start)
            titles.append(truncatedTitle(title))
        }
        guard starts.count >= 2 else { return [] }
        var samples: [ChapterSample] = []
        for index in starts.indices {
            let end = index + 1 < starts.count ? starts[index + 1] : durationMilliseconds
            guard end > starts[index] else { continue }
            samples.append(
                ChapterSample(
                    startMilliseconds: starts[index],
                    durationMilliseconds: end - starts[index],
                    title: titles[index]))
        }
        return samples.count >= 2 ? samples : []
    }

    /// Keeps the UTF-8 byte count inside the 16-bit tx3g length field
    /// without splitting a character.
    private static func truncatedTitle(_ title: String) -> String {
        var result = ""
        for character in title {
            let candidate = result + String(character)
            if candidate.utf8.count > Int(UInt16.max) { break }
            result = candidate
        }
        return result
    }
}

// The surgery and box plumbing live in extensions so each declaration
// stays within the linted body-length budget.
extension MP4ChapterTrackInjector {

    // MARK: File surgery

    private static func performInjection(into url: URL, samples: [ChapterSample]) throws -> Bool {
        let sampleData = samples.reduce(into: Data()) { $0.append($1.payload) }
        let handle = try FileHandle(forUpdating: url)
        defer { try? handle.close() }
        let fileLength = Int(try handle.seekToEnd())
        guard
            let boxes = try fileBoxHeaders(handle: handle, fileLength: fileLength),
            let moov = boxes.last, moov.type == FourCC.moov, moov.end == fileLength,
            let mdat = boxes.first(where: { $0.type == FourCC.mdat }),
            mdat.end == moov.start
        else { return false }

        try handle.seek(toOffset: UInt64(moov.start))
        guard
            let moovData = try handle.read(upToCount: moov.size),
            moovData.count == moov.size,
            let moovChildren = childBoxes(of: moovData),
            let mvhd = moovChildren.first(where: { $0.type == FourCC.mvhd }),
            let movieTimescale = u32(moovData, at: mvhd.payloadStart + 12),
            movieTimescale > 0
        else { return false }
        let mvhdVersion = moovData[mvhd.payloadStart]
        let movieDuration =
            u32(moovData, at: mvhd.payloadStart + (mvhdVersion == 1 ? 24 : 16)) ?? 0
        guard
            let nextTrackID = u32(moovData, at: mvhd.payloadStart + (mvhdVersion == 1 ? 108 : 96))
        else { return false }

        var maxTrackID: UInt32 = 0
        for child in moovChildren where child.type == FourCC.trak {
            let trakData = moovData.subdata(in: child.start..<child.end)
            if let id = trackID(inTrak: trakData) { maxTrackID = max(maxTrackID, id) }
        }
        let chapterTrackID = max(maxTrackID + 1, nextTrackID)

        let chapterTrak = chapterTrakData(
            trackID: chapterTrackID,
            movieTimescale: movieTimescale,
            movieDuration: movieDuration,
            samples: samples,
            chunkOffset: UInt64(mdat.end))
        let newMoov = moovWithChapterTrack(
            moovData: moovData, children: moovChildren, mvhdVersion: mvhdVersion,
            chapterTrackID: chapterTrackID, chapterTrak: chapterTrak)

        // Only the mdat size field and the tail (mdat end -> EOF) change.
        let sizeFieldOffset = mdat.headerSize == 16 ? mdat.start + 8 : mdat.start
        let originalSizeField =
            mdat.headerSize == 16 ? u64Data(UInt64(mdat.size)) : u32Data(UInt32(mdat.size))
        // Only the chapter samples join mdat; the new moov follows it.
        let appended = UInt64(sampleData.count)
        if mdat.headerSize == 16 {
            guard appended <= UInt64.max - UInt64(mdat.size) else { return false }
        } else {
            guard appended <= UInt64(UInt32.max) - UInt64(mdat.size) else { return false }
        }
        let patchedSizeField =
            mdat.headerSize == 16
            ? u64Data(UInt64(mdat.size) + appended) : u32Data(UInt32(UInt64(mdat.size) + appended))

        do {
            try handle.seek(toOffset: UInt64(sizeFieldOffset))
            try handle.write(contentsOf: patchedSizeField)
            try handle.seek(toOffset: UInt64(mdat.end))
            try handle.write(contentsOf: sampleData)
            try handle.write(contentsOf: newMoov)
            try handle.truncate(atOffset: UInt64(mdat.end + sampleData.count + newMoov.count))
        } catch {
            // Restore the exact original file: drop the appended tail and
            // put the old moov + mdat size field back.
            try? handle.truncate(atOffset: UInt64(fileLength))
            try? handle.seek(toOffset: UInt64(mdat.end))
            try? handle.write(contentsOf: moovData)
            try? handle.seek(toOffset: UInt64(sizeFieldOffset))
            try? handle.write(contentsOf: originalSizeField)
            throw error
        }
        return true
    }

    /// Rebuilds `moov`: inserts the chapter trak (before udta when present),
    /// bumps mvhd's next-track ID, and adds `tref/chap` to the video/audio
    /// traks.
    private static func moovWithChapterTrack(
        moovData: Data,
        children: [BoxHeader],
        mvhdVersion: UInt8,
        chapterTrackID: UInt32,
        chapterTrak: Data
    ) -> Data {
        var newMoov = Data()
        var insertedChapterTrak = false
        for child in children {
            if !insertedChapterTrak && child.type == FourCC.udta {
                newMoov.append(chapterTrak)
                insertedChapterTrak = true
            }
            var childData = moovData.subdata(in: child.start..<child.end)
            if child.type == FourCC.mvhd {
                let offset = (child.payloadStart - child.start) + (mvhdVersion == 1 ? 108 : 96)
                patchU32(&childData, at: offset, value: chapterTrackID + 1)
            } else if child.type == FourCC.trak {
                let handler = mediaHandler(inTrak: childData)
                if handler == FourCC.video || handler == FourCC.audio {
                    childData = addingChapterReference(
                        toTrak: childData, chapterTrackID: chapterTrackID)
                }
            }
            newMoov.append(childData)
        }
        if !insertedChapterTrak { newMoov.append(chapterTrak) }
        return box(FourCC.moov, newMoov)
    }

    /// Top-level box headers of the file, re-read from disk so large media
    /// never enters memory. Nil when any box is malformed or truncated.
    private static func fileBoxHeaders(handle: FileHandle, fileLength: Int) throws -> [BoxHeader]? {
        var headers: [BoxHeader] = []
        var offset = 0
        while offset + 8 <= fileLength {
            try handle.seek(toOffset: UInt64(offset))
            guard let header = try handle.read(upToCount: 16), header.count >= 8,
                let size32 = u32(header, at: 0), let type = u32(header, at: 4)
            else { return nil }
            var headerSize = 8
            var size = Int(size32)
            if size == 1 {
                guard header.count >= 16, let size64 = u64(header, at: 8),
                    size64 <= UInt64(Int.max)
                else { return nil }
                size = Int(size64)
                headerSize = 16
            } else if size == 0 {
                size = fileLength - offset
            }
            guard size >= headerSize, offset + size <= fileLength else { return nil }
            headers.append(BoxHeader(type: type, start: offset, headerSize: headerSize, size: size))
            offset += size
        }
        return offset == fileLength ? headers : nil
    }

    // MARK: Box tree helpers

    /// Child box headers of `data` inside `range`; nil when malformed.
    static func parseBoxHeaders(_ data: Data, in range: Range<Int>) -> [BoxHeader]? {
        var headers: [BoxHeader] = []
        var offset = range.lowerBound
        while offset + 8 <= range.upperBound {
            guard let size32 = u32(data, at: offset), let type = u32(data, at: offset + 4) else {
                return nil
            }
            var headerSize = 8
            var size = Int(size32)
            if size == 1 {
                guard offset + 16 <= range.upperBound, let size64 = u64(data, at: offset + 8),
                    size64 <= UInt64(Int.max)
                else { return nil }
                size = Int(size64)
                headerSize = 16
            } else if size == 0 {
                size = range.upperBound - offset
            }
            guard size >= headerSize, offset + size <= range.upperBound else { return nil }
            headers.append(BoxHeader(type: type, start: offset, headerSize: headerSize, size: size))
            offset += size
        }
        return offset == range.upperBound ? headers : nil
    }

    /// Child box headers of a single box stored at the start of `data`.
    static func childBoxes(of data: Data) -> [BoxHeader]? {
        guard let container = parseBoxHeaders(data, in: 0..<data.count)?.first else {
            return nil
        }
        return parseBoxHeaders(data, in: container.headerSize..<data.count)
    }

    /// tkhd track ID (v0 at payload+12, v1 at payload+20).
    static func trackID(inTrak trak: Data) -> UInt32? {
        guard let children = childBoxes(of: trak),
            let tkhd = children.first(where: { $0.type == FourCC.tkhd }),
            tkhd.payloadStart < trak.count
        else { return nil }
        let version = trak[tkhd.payloadStart]
        return u32(trak, at: tkhd.payloadStart + (version == 1 ? 20 : 12))
    }

    /// mdia/hdlr handler type of a trak.
    static func mediaHandler(inTrak trak: Data) -> UInt32? {
        guard let children = childBoxes(of: trak),
            let mdia = children.first(where: { $0.type == FourCC.mdia })
        else { return nil }
        let mdiaData = trak.subdata(in: mdia.start..<mdia.end)
        guard let mdiaChildren = childBoxes(of: mdiaData),
            let hdlr = mdiaChildren.first(where: { $0.type == FourCC.hdlr })
        else { return nil }
        return u32(mdiaData, at: hdlr.payloadStart + 8)
    }

    /// Copies a trak and inserts `tref/chap` after tkhd/edts. A trak that
    /// already has a tref is returned unchanged.
    private static func addingChapterReference(toTrak trak: Data, chapterTrackID: UInt32) -> Data {
        guard let children = childBoxes(of: trak),
            !children.contains(where: { $0.type == FourCC.tref })
        else { return trak }
        let reference = box(FourCC.tref, box(FourCC.chap, u32Data(chapterTrackID)))
        var output = Data()
        var inserted = false
        for (index, child) in children.enumerated() {
            output.append(trak.subdata(in: child.start..<child.end))
            let nextType = index + 1 < children.count ? children[index + 1].type : 0
            if !inserted
                && (child.type == FourCC.edts || (child.type == FourCC.tkhd && nextType != FourCC.edts))
            {
                output.append(reference)
                inserted = true
            }
        }
        if !inserted { output.append(reference) }
        return box(FourCC.trak, output)
    }

    /// The chapter `trak`: tkhd, mdia/mdhd, text hdlr, minf/dinf + stbl
    /// (tx3g stsd, stts, stsc, stsz, stco/co64). No edts, no gmhd - both
    /// were proven unnecessary by the W18 probes.
    private static func chapterTrakData(
        trackID: UInt32,
        movieTimescale: UInt32,
        movieDuration: UInt32,
        samples: [ChapterSample],
        chunkOffset: UInt64
    ) -> Data {
        let mediaTimescale: UInt32 = 1000
        let mediaDuration = samples.reduce(UInt32(0)) { $0 &+ $1.durationMilliseconds }
        let scaledDuration = UInt32(
            (Double(mediaDuration) / Double(mediaTimescale) * Double(movieTimescale)).rounded())
        let trackDuration = movieDuration > 0 ? min(movieDuration, scaledDuration) : scaledDuration

        var tkhdPayload = Data()
        tkhdPayload.append(u32Data(0))  // creation time
        tkhdPayload.append(u32Data(0))  // modification time
        tkhdPayload.append(u32Data(trackID))
        tkhdPayload.append(u32Data(0))  // reserved
        tkhdPayload.append(u32Data(trackDuration))
        tkhdPayload.append(Data(repeating: 0, count: 8))  // reserved
        tkhdPayload.append(u16Data(0))  // layer
        tkhdPayload.append(u16Data(0))  // alternate group
        tkhdPayload.append(u16Data(0))  // volume
        tkhdPayload.append(u16Data(0))  // reserved
        for value: UInt32 in [0x0001_0000, 0, 0, 0, 0x0001_0000, 0, 0, 0, 0x4000_0000] {
            tkhdPayload.append(u32Data(value))
        }
        tkhdPayload.append(u32Data(0))  // width
        tkhdPayload.append(u32Data(0))  // height
        let tkhd = fullBox(FourCC.tkhd, version: 0, flags: 0x0000_0003, payload: tkhdPayload)

        var mdhdPayload = Data()
        mdhdPayload.append(u32Data(0))  // creation time
        mdhdPayload.append(u32Data(0))  // modification time
        mdhdPayload.append(u32Data(mediaTimescale))
        mdhdPayload.append(u32Data(mediaDuration))
        mdhdPayload.append(u16Data(0x55C4))  // language: und
        mdhdPayload.append(u16Data(0))  // quality
        let mdhd = fullBox(FourCC.mdhd, version: 0, flags: 0, payload: mdhdPayload)

        var hdlrPayload = u32Data(0)  // pre_defined
        hdlrPayload.append(u32Data(FourCC.text))
        hdlrPayload.append(Data(repeating: 0, count: 12))
        hdlrPayload.append(Data("SubtitleHandler".utf8))
        hdlrPayload.append(0)
        let hdlr = fullBox(FourCC.hdlr, version: 0, flags: 0, payload: hdlrPayload)

        let stbl = chapterSampleTable(samples: samples, chunkOffset: chunkOffset)

        let urlBox = fullBox(FourCC.url, version: 0, flags: 1, payload: Data())
        let dref = fullBox(FourCC.dref, version: 0, flags: 0, payload: u32Data(1) + urlBox)
        let dinf = box(FourCC.dinf, dref)
        let minf = box(FourCC.minf, dinf + stbl)
        let mdia = box(FourCC.mdia, mdhd + hdlr + minf)
        return box(FourCC.trak, tkhd + mdia)
    }

    /// stbl for the chapter track: tx3g stsd, one stts entry per sample,
    /// a single chunk, and stco/co64 for the chunk offset.
    private static func chapterSampleTable(samples: [ChapterSample], chunkOffset: UInt64) -> Data {
        var tx3gPayload = Data(repeating: 0, count: 6)  // reserved
        tx3gPayload.append(u16Data(1))  // data reference index
        tx3gPayload.append(u32Data(0))  // display flags
        tx3gPayload.append(contentsOf: [1, 1])  // horizontal/vertical justification
        tx3gPayload.append(Data(repeating: 0, count: 4))  // background color
        tx3gPayload.append(Data(repeating: 0, count: 8))  // box record
        tx3gPayload.append(u16Data(0))  // style start char
        tx3gPayload.append(u16Data(0))  // style end char
        tx3gPayload.append(u16Data(1))  // font ID
        tx3gPayload.append(0)  // face style flags
        tx3gPayload.append(12)  // font size
        tx3gPayload.append(contentsOf: [255, 255, 255, 255])  // text color
        let stsd = fullBox(
            FourCC.stsd, version: 0, flags: 0,
            payload: u32Data(1) + box(FourCC.tx3g, tx3gPayload))

        var sttsPayload = u32Data(UInt32(samples.count))
        for sample in samples {
            sttsPayload.append(u32Data(1))
            sttsPayload.append(u32Data(sample.durationMilliseconds))
        }
        let stts = fullBox(FourCC.stts, version: 0, flags: 0, payload: sttsPayload)
        let stsc = fullBox(
            FourCC.stsc, version: 0, flags: 0,
            payload: u32Data(1) + u32Data(1) + u32Data(UInt32(samples.count)) + u32Data(1))
        var stszPayload = u32Data(0)
        stszPayload.append(u32Data(UInt32(samples.count)))
        for sample in samples {
            stszPayload.append(u32Data(UInt32(sample.payload.count)))
        }
        let stsz = fullBox(FourCC.stsz, version: 0, flags: 0, payload: stszPayload)
        let chunk: Data
        if chunkOffset <= UInt64(UInt32.max) {
            chunk = fullBox(
                FourCC.stco, version: 0, flags: 0,
                payload: u32Data(1) + u32Data(UInt32(chunkOffset)))
        } else {
            chunk = fullBox(
                FourCC.co64, version: 0, flags: 0,
                payload: u32Data(1) + u64Data(chunkOffset))
        }
        return box(FourCC.stbl, stsd + stts + stsc + stsz + chunk)
    }
}

extension MP4ChapterTrackInjector {

    // MARK: Byte helpers

    static func u16(_ data: Data, at offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= data.count else { return nil }
        return data.withUnsafeBytes {
            UInt16(bigEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
        }
    }

    static func u32(_ data: Data, at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        return data.withUnsafeBytes {
            UInt32(bigEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
        }
    }

    static func u64(_ data: Data, at offset: Int) -> UInt64? {
        guard offset >= 0, offset + 8 <= data.count else { return nil }
        return data.withUnsafeBytes {
            UInt64(bigEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt64.self))
        }
    }

    static func u16Data(_ value: UInt16) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    static func u32Data(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    static func u64Data(_ value: UInt64) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }

    private static func patchU32(_ data: inout Data, at offset: Int, value: UInt32) {
        guard offset >= 0, offset + 4 <= data.count else { return }
        data.replaceSubrange(offset..<(offset + 4), with: u32Data(value))
    }

    static func box(_ type: UInt32, _ payload: Data) -> Data {
        var data = u32Data(UInt32(8 + payload.count))
        data.append(u32Data(type))
        data.append(payload)
        return data
    }

    private static func fullBox(
        _ type: UInt32, version: UInt8, flags: UInt32, payload: Data
    ) -> Data {
        var body = Data([version])
        body.append(contentsOf: [
            UInt8((flags >> 16) & 0xFF), UInt8((flags >> 8) & 0xFF), UInt8(flags & 0xFF),
        ])
        body.append(payload)
        return box(type, body)
    }
}

// MARK: - Background download transfers (V5)

/// Which transfer leg a background task belongs to. `direct` covers both
/// the muxed-video and audio-only byte streams (one pending item per video,
/// mode lives on the pending record); the adaptive legs merge later.
enum DownloadBackgroundLeg: String, Sendable, Equatable, CaseIterable {
    case direct
    case adaptiveVideo = "adaptive-video"
    case adaptiveAudio = "adaptive-audio"
}

/// Stable identity of one background transfer, persisted by the system in
/// the task's `taskDescription`. Encoding it there (instead of adding a
/// `DownloadStore` schema field) is what lets a relaunched process match
/// `getAllTasks` results back to pending items without duplicating work:
/// `v5bg1.<encodedVideoId>.<leg>.<appendOffset>`. Video IDs are encoded with
/// the store's own stem encoding (alphanumerics only, so the separator can
/// never appear inside a component).
struct BackgroundDownloadTaskKey: Equatable, Sendable, Hashable {
    let videoId: String
    let leg: DownloadBackgroundLeg
    /// Byte offset this attempt appends at: 0 = fresh/replace assembly,
    /// >0 = verified-Range append onto the `.partial` file.
    let appendOffset: Int64

    var identifier: String {
        "v5bg1.\(DownloadFileNaming.encodedStem(for: videoId)).\(leg.rawValue).\(appendOffset)"
    }

    /// Deterministic staging filename (next to `.partial` files): the
    /// delegate moves the system temp file here before returning, so a
    /// completed transfer survives suspension/process death on disk.
    static func stagingFileName(for key: BackgroundDownloadTaskKey) -> String {
        "\(DownloadFileNaming.encodedStem(for: key.videoId))-bg-\(key.leg.rawValue).staged"
    }

    static func parse(identifier: String) -> BackgroundDownloadTaskKey? {
        let parts = identifier.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[0] == "v5bg1",
            let leg = DownloadBackgroundLeg(rawValue: String(parts[2])),
            let offset = Int64(parts[3]), offset >= 0,
            let videoId = String(parts[1]).removingPercentEncoding,
            !videoId.isEmpty
        else { return nil }
        // Re-encode byte-identity check: reject foreign strings that merely
        // look similar (e.g. unencoded separators or plaintext stems).
        let candidate = BackgroundDownloadTaskKey(videoId: videoId, leg: leg, appendOffset: offset)
        guard candidate.identifier == identifier else { return nil }
        return candidate
    }
}

/// One rediscovered system task, as plain data (fakes in tests). Progress
/// counters are the task's own (this-attempt bytes), mirroring
/// `URLSessionTask.countOfBytesReceived/ExpectedToReceive`.
struct BackgroundTaskDescriptor: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case running
        case suspended
        case canceling

        init(_ state: URLSessionTask.State) {
            switch state {
            case .running: self = .running
            case .suspended: self = .suspended
            case .canceling, .completed: self = .canceling
            @unknown default: self = .canceling
            }
        }
    }

    let key: BackgroundDownloadTaskKey
    let state: State
    let bytesReceived: Int64
    let bytesExpected: Int64
}

/// Pure launch-reconciliation decisions (V5): given persisted pending
/// records, tasks the system still holds, and transfers that completed into
/// staging with no awaiter, decide what the service must do — without ever
/// starting a second download for work a live task already covers. The
/// rules preserve W15's downgrade (`DownloadStore` already turned dead
/// `.downloading` records into `.paused` by the time records are read):
/// paused items stay paused until the user resumes; only already-complete
/// direct transfers finalize automatically, because their bytes are done
/// and finalizing is purely local work.
enum BackgroundDownloadReconciler {

    struct PendingDescriptor: Equatable, Sendable {
        let videoId: String
        let status: PendingDownloadStatus
        let partialBytes: Int64
        let supportsRangeResume: Bool

        init(_ pending: PendingDownload) {
            videoId = pending.videoId
            status = pending.status
            partialBytes = pending.partialBytes
            supportsRangeResume = pending.supportsRangeResume
        }

        init(
            videoId: String, status: PendingDownloadStatus,
            partialBytes: Int64, supportsRangeResume: Bool
        ) {
            self.videoId = videoId
            self.status = status
            self.partialBytes = partialBytes
            self.supportsRangeResume = supportsRangeResume
        }
    }

    enum Action: Equatable, Sendable {
        /// Alive task matches this pending item: register/reattach it; the
        /// transfer continues (or stays suspended) — never start a duplicate.
        case reattachTask(key: BackgroundDownloadTaskKey)
        /// A direct/audio transfer finished into staging while no process
        /// was awaiting it: finalize from the staged bytes.
        case finalizeStagedDirect(key: BackgroundDownloadTaskKey)
        /// Adaptive leg(s) finished into staging: kept for the merge path
        /// when the item resumes (which then sees both staged legs).
        case stagedLegsAwaitingResume(videoId: String)
        /// No task and no staged completion: the existing paused-with-partial
        /// snapshot stands; resume re-decides Range via `DownloadResumePolicy`.
        case awaitResumeAfterLoss(videoId: String)
        /// Task/staging with no (non-failed) pending item: cancel + drop so
        /// stale bytes can never resurrect a finished/removed download.
        case cancelOrphanedTask(key: BackgroundDownloadTaskKey)
    }

    static func actions(
        pending: [PendingDescriptor],
        discovered: [BackgroundTaskDescriptor],
        completedKeys: [BackgroundDownloadTaskKey]
    ) -> [Action] {
        var byVideoId: [String: PendingDescriptor] = [:]
        for item in pending where byVideoId[item.videoId] == nil {
            byVideoId[item.videoId] = item
        }
        func isLive(_ item: PendingDescriptor?) -> Bool {
            guard let item else { return false }
            return item.status != .failed
        }

        var result: [Action] = []
        // Live tasks first, deterministic order.
        for task in discovered.sorted(by: { $0.key.identifier < $1.key.identifier }) {
            if isLive(byVideoId[task.key.videoId]) {
                result.append(.reattachTask(key: task.key))
            } else {
                result.append(.cancelOrphanedTask(key: task.key))
            }
        }
        // Transfers that completed with no awaiter.
        var stagedLegVideoIds: Set<String> = []
        for key in completedKeys.sorted(by: { $0.identifier < $1.identifier }) {
            guard isLive(byVideoId[key.videoId]) else {
                result.append(.cancelOrphanedTask(key: key))
                continue
            }
            switch key.leg {
            case .direct:
                result.append(.finalizeStagedDirect(key: key))
            case .adaptiveVideo, .adaptiveAudio:
                if stagedLegVideoIds.insert(key.videoId).inserted {
                    result.append(.stagedLegsAwaitingResume(videoId: key.videoId))
                }
            }
        }
        // Paused/downloading records with neither a task nor a staging:
        // honest paused-with-partial (queued records are pumped by the
        // existing restore path; failed records await explicit retry).
        let coveredVideoIds = Set(
            discovered.map(\.key.videoId) + completedKeys.map(\.videoId))
        for item in pending
        where item.status == .paused || item.status == .downloading {
            if !coveredVideoIds.contains(item.videoId) {
                result.append(.awaitResumeAfterLoss(videoId: item.videoId))
            }
        }
        return result
    }
}

/// Owns the app-wide background `URLSession` and bridges its delegate
/// events to the async transfer calls in `VideoDownloadService`.
///
/// Why a singleton: the session's delegate must outlive any single service
/// instance (and exist before the system-relauched app has built one), and
/// `handleEventsForBackgroundURLSession` recreates the session by
/// identifier. All mutable state is lock-guarded; progress hops from the
/// serial delegate queue to the `@MainActor` service via the caller's
/// closure. The session is created lazily so macOS/tvOS (which never call
/// `download`) never instantiate a background session.
///
/// Device-smoke checklist (cannot be unit-tested — live suspension):
/// 1. Start a large direct download on device; press Home mid-transfer.
///    Expected: transfer keeps progressing (progress existed pre-lock);
///    relaunching shows continued progress, then normal remux/Photos save.
/// 2. Start a download, force-quit the app while it runs (iOS cancels host
///    background tasks on force-quit): relaunch shows the item paused with
///    its partial bytes; Resume continues via the existing Range policy.
/// 3. Background the app until a transfer completes untouched: on next
///    launch (or via the wake itself) the video is finalized from staging
///    with metadata/sidecar intact — no second media download occurs
///    (verify with request logs / airplane-mode-after-start attempt).
/// 4. Pause a backgrounded-capable download, background the app, resume:
///    the suspended system task resumes (no new Range request needed).
final class DownloadBackgroundTransferCoordinator: NSObject, URLSessionDownloadDelegate,
    @unchecked Sendable
{

    static let sessionIdentifier = "com.tufein.tube.app.downloads"
    static let shared = DownloadBackgroundTransferCoordinator()

    enum BackgroundTransferError: Error {
        /// A Range attempt's 206 failed `DownloadResumePolicy` verification
        /// (wrong offset/total): the slice body must be discarded and the
        /// caller retries fresh. Distinct from transport errors.
        case rangeVerificationFailed
    }

    struct RangeVerification: Sendable {
        let offset: Int64
        let expectedTotalBytes: Int64?
    }

    struct TransferResult: Sendable {
        let key: BackgroundDownloadTaskKey
        let stagingURL: URL
        let statusCode: Int
        let supportsRangeResume: Bool
        let totalBytes: Int64?
        /// >0 only for a verified 206 appended onto `.partial`; 0 = the
        /// staging file replaces `.partial` (fresh or Range-ignored 200).
        let appendOffset: Int64
    }

    struct ResponseInfo: Sendable {
        let supportsRangeResume: Bool?
        let totalBytes: Int64?
    }

    private enum VerificationOutcome {
        case notVerified
        case appendVerified
        case replaceFullBody
        case mismatch
        case rejected
    }

    private struct Entry {
        let key: BackgroundDownloadTaskKey
        var task: URLSessionDownloadTask?
        var continuation: CheckedContinuation<TransferResult, Error>?
        var progress: (@Sendable (Int64, Int64) -> Void)?
        var rangeVerification: RangeVerification?
        var verificationOutcome: VerificationOutcome = .notVerified
        var responseStatus: Int?
        var responseSupportsRange: Bool?
        var computedTotalBytes: Int64?
        var stagedURL: URL?
        var completedResult: TransferResult?
        /// Pause detached the awaiter: Swift-cancellation resumes the
        /// continuation with `CancellationError` but leaves the (suspended)
        /// system task alive for a later reattach.
        var detached = false
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var cancelledBeforeContinuation: Set<String> = []
    private var stagingDirectory: URL
    private var backgroundSession: URLSession?
    private var backgroundCompletionHandler: (() -> Void)?
    private var orphanCompletionHandler: (@Sendable (BackgroundDownloadTaskKey, TransferResult) -> Void)?

    override init() {
        // Default matches `DownloadStore`'s standard directory so staging
        // resolves correctly even in the window between a background wake
        // (AppDelegate hook) and the first service init configuring it.
        let documents =
            FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        stagingDirectory = documents.appendingPathComponent("SmartTubeDownloads", isDirectory: true)
        super.init()
    }

    // MARK: Configuration / session lifecycle

    func configure(stagingDirectory: URL) {
        lock.lock()
        self.stagingDirectory = stagingDirectory
        lock.unlock()
    }

    func setOrphanCompletionHandler(
        _ handler: @escaping @Sendable (BackgroundDownloadTaskKey, TransferResult) -> Void
    ) {
        lock.lock()
        orphanCompletionHandler = handler
        lock.unlock()
    }

    func stagingURL(for key: BackgroundDownloadTaskKey) -> URL {
        lock.lock()
        let directory = stagingDirectory
        lock.unlock()
        return directory.appendingPathComponent(BackgroundDownloadTaskKey.stagingFileName(for: key))
    }

    /// `URLSession` created for this identifier — creating it is also what
    /// reattaches to system-held tasks after a relaunch.
    private func ensureSession() -> URLSession {
        lock.lock()
        defer { lock.unlock() }
        if let backgroundSession { return backgroundSession }
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        configuration.isDiscretionary = false
        #if os(iOS)
        configuration.sessionSendsLaunchEvents = true
        #endif
        let queue = OperationQueue()
        queue.name = "com.tufein.tube.app.downloads.delegate"
        queue.maxConcurrentOperationCount = 1
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
        backgroundSession = session
        return session
    }

    /// AppDelegate hook (V5): foreign identifiers complete immediately;
    /// ours stores the handler (fired by `urlSessionDidFinishEvents`) and
    /// recreates the session so pending events can be delivered.
    func handleBackgroundEvents(identifier: String, completionHandler: @escaping () -> Void) {
        guard identifier == Self.sessionIdentifier else {
            completionHandler()
            return
        }
        lock.lock()
        backgroundCompletionHandler = completionHandler
        lock.unlock()
        _ = ensureSession()
    }

    // MARK: Async transfer bridge

    /// Downloads `request` as a background task for `key`, awaiting its
    /// delegate completion. Suspended/rediscovered tasks for the same key
    /// are resumed and awaited instead of duplicated; an already-completed
    /// orphan staging result is claimed and returned immediately.
    func download(
        request: URLRequest,
        key: BackgroundDownloadTaskKey,
        rangeVerification: RangeVerification?,
        progress: (@Sendable (Int64, Int64) -> Void)?
    ) async throws -> TransferResult {
        if let completed = claimCompletedResult(forKey: key) {
            return completed
        }
        let identifier = key.identifier
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<TransferResult, Error>) in
                self.registerContinuation(
                    continuation, request: request, key: key,
                    rangeVerification: rangeVerification, progress: progress)
            }
        } onCancel: {
            self.handleAwaiterCancellation(identifier: identifier)
        }
    }

    private func registerContinuation(
        _ continuation: CheckedContinuation<TransferResult, Error>,
        request: URLRequest,
        key: BackgroundDownloadTaskKey,
        rangeVerification: RangeVerification?,
        progress: (@Sendable (Int64, Int64) -> Void)?
    ) {
        let identifier = key.identifier
        lock.lock()
        if cancelledBeforeContinuation.remove(identifier) != nil {
            lock.unlock()
            continuation.resume(throwing: CancellationError())
            return
        }
        var entry = entries[identifier] ?? Entry(key: key)
        entry.continuation = continuation
        if let progress { entry.progress = progress }
        let isNewTask = entry.task == nil
        if isNewTask {
            entry.rangeVerification = rangeVerification
            entry.detached = false
        }
        entries[identifier] = entry
        lock.unlock()
        if isNewTask {
            let task = ensureSession().downloadTask(with: request)
            task.taskDescription = identifier
            lock.lock()
            if var current = entries[identifier] {
                current.task = task
                entries[identifier] = current
                let shouldResume = current.continuation != nil && !current.detached
                lock.unlock()
                if shouldResume {
                    task.resume()
                } else {
                    // Paused before the task existed: leave it suspended for
                    // a later reattach instead of running orphaned.
                    task.suspend()
                }
            } else {
                lock.unlock()
                task.suspend()
            }
        } else {
            entry.task?.resume()
        }
    }

    private func handleAwaiterCancellation(identifier: String) {
        lock.lock()
        guard var entry = entries[identifier] else {
            cancelledBeforeContinuation.insert(identifier)
            lock.unlock()
            return
        }
        guard entry.continuation != nil else {
            lock.unlock()
            return
        }
        if entry.detached {
            let continuation = entry.continuation
            entry.continuation = nil
            entry.progress = nil
            entries[identifier] = entry
            lock.unlock()
            continuation?.resume(throwing: CancellationError())
        } else {
            let task = entry.task
            lock.unlock()
            task?.cancel()
        }
    }

    // MARK: Pause / cancel / cleanup controls

    /// Suspends every live task for the video and detaches its awaiter, so
    /// the imminent Swift-task cancellation surfaces as pause (partial and
    /// suspended task both survive for resume).
    func markDetached(videoId: String) {
        lock.lock()
        var tasks: [URLSessionDownloadTask] = []
        for identifier in Array(entries.keys) {
            guard var entry = entries[identifier], entry.key.videoId == videoId else { continue }
            entry.detached = true
            entries[identifier] = entry
            if let task = entry.task { tasks.append(task) }
        }
        lock.unlock()
        tasks.forEach { $0.suspend() }
    }

    func cancel(key: BackgroundDownloadTaskKey) {
        lock.lock()
        let task = entries[key.identifier]?.task
        if entries[key.identifier]?.completedResult != nil {
            entries[key.identifier] = nil
        }
        lock.unlock()
        task?.cancel()
    }

    func cancelTasks(videoId: String) {
        lock.lock()
        var tasks: [URLSessionDownloadTask] = []
        for identifier in Array(entries.keys) {
            guard let entry = entries[identifier], entry.key.videoId == videoId else { continue }
            if let task = entry.task {
                tasks.append(task)
            } else if entry.completedResult != nil {
                entries[identifier] = nil
            }
        }
        lock.unlock()
        tasks.forEach { $0.cancel() }
    }

    func removeStagedFile(forKey key: BackgroundDownloadTaskKey) {
        try? FileManager.default.removeItem(at: stagingURL(for: key))
        lock.lock()
        if var entry = entries[key.identifier], entry.completedResult != nil, entry.task == nil {
            entry.completedResult = nil
            entries[key.identifier] = nil
        }
        lock.unlock()
    }

    func removeStagedFiles(videoId: String) {
        var keys = Set<BackgroundDownloadTaskKey>()
        for leg in DownloadBackgroundLeg.allCases {
            keys.insert(
                BackgroundDownloadTaskKey(videoId: videoId, leg: leg, appendOffset: 0))
        }
        lock.lock()
        for entry in entries.values where entry.key.videoId == videoId {
            keys.insert(entry.key)
        }
        lock.unlock()
        keys.forEach { removeStagedFile(forKey: $0) }
    }

    // MARK: Registry queries (launch reconciliation / reattach)

    /// Existing suspended/running/orphan-completed key for a video+leg,
    /// regardless of append offset (offsets are re-derived by callers only
    /// when no live task exists to reattach).
    func knownKey(videoId: String, leg: DownloadBackgroundLeg) -> BackgroundDownloadTaskKey? {
        lock.lock()
        defer { lock.unlock() }
        return entries.values
            .filter {
                $0.key.videoId == videoId && $0.key.leg == leg
                    && ($0.task != nil || $0.completedResult != nil)
            }
            .map(\.key)
            .sorted(by: { $0.identifier < $1.identifier })
            .first
    }

    func completedKeys() -> [BackgroundDownloadTaskKey] {
        lock.lock()
        defer { lock.unlock() }
        return entries.values.compactMap { $0.completedResult?.key }
            .sorted(by: { $0.identifier < $1.identifier })
    }

    func claimCompletedResult(forKey key: BackgroundDownloadTaskKey) -> TransferResult? {
        lock.lock()
        defer { lock.unlock() }
        guard var entry = entries[key.identifier], let result = entry.completedResult else {
            return nil
        }
        entry.completedResult = nil
        if entry.task == nil {
            entries[key.identifier] = nil
        } else {
            entries[key.identifier] = entry
        }
        return result
    }

    func responseInfo(forKey key: BackgroundDownloadTaskKey) -> ResponseInfo {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[key.identifier] else {
            return ResponseInfo(supportsRangeResume: nil, totalBytes: nil)
        }
        return ResponseInfo(
            supportsRangeResume: entry.responseSupportsRange, totalBytes: entry.computedTotalBytes)
    }

    /// Backfills Range verification totals for reattached entries (their
    /// response may already have fired in the previous process).
    func updateRangeExpectedTotals(_ totalsByVideoId: [String: Int64]) {
        guard !totalsByVideoId.isEmpty else { return }
        lock.lock()
        for identifier in Array(entries.keys) {
            guard var entry = entries[identifier], let verification = entry.rangeVerification,
                let total = totalsByVideoId[entry.key.videoId]
            else { continue }
            entry.rangeVerification = RangeVerification(
                offset: verification.offset, expectedTotalBytes: total)
            entries[identifier] = entry
        }
        lock.unlock()
    }

    /// Lists system-held download tasks, registers them for reattach, and
    /// returns plain descriptors for the pure reconciler. Unparseable
    /// task descriptions (foreign sessions sharing the identifier) are
    /// ignored — they can never be matched to a pending item, so starting
    /// fresh is the honest fallback.
    func discoveredTasks() async -> [BackgroundTaskDescriptor] {
        let tasks = await Self.allDownloadTasks(ensureSession())
        return registerDiscoveredTasks(tasks)
    }

    /// `getTasksWithCompletionHandler` bridged to async (no async
    /// `downloadTasks` property on every platform this package builds for).
    nonisolated private static func allDownloadTasks(
        _ session: URLSession
    ) async -> [URLSessionDownloadTask] {
        await withCheckedContinuation { (continuation: CheckedContinuation<[URLSessionDownloadTask], Never>) in
            session.getTasksWithCompletionHandler { _, _, downloadTasks in
                continuation.resume(returning: downloadTasks)
            }
        }
    }

    private func registerDiscoveredTasks(
        _ tasks: [URLSessionDownloadTask]
    ) -> [BackgroundTaskDescriptor] {
        var descriptors: [BackgroundTaskDescriptor] = []
        lock.lock()
        for task in tasks {
            guard let identifier = task.taskDescription,
                let key = BackgroundDownloadTaskKey.parse(identifier: identifier)
            else { continue }
            if entries[identifier] == nil {
                var entry = Entry(key: key)
                entry.task = task
                if key.appendOffset > 0 {
                    entry.rangeVerification = RangeVerification(
                        offset: key.appendOffset, expectedTotalBytes: nil)
                }
                entries[identifier] = entry
            }
            descriptors.append(
                BackgroundTaskDescriptor(
                    key: key, state: .init(task.state),
                    bytesReceived: task.countOfBytesReceived,
                    bytesExpected: task.countOfBytesExpectedToReceive))
        }
        lock.unlock()
        return descriptors
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let identifier = downloadTask.taskDescription else { return }
        lock.lock()
        let progress = entries[identifier]?.progress
        lock.unlock()
        progress?(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let identifier = downloadTask.taskDescription,
            let key = BackgroundDownloadTaskKey.parse(identifier: identifier)
        else { return }
        let staging = stagingURL(for: key)
        let fm = FileManager.default
        try? fm.createDirectory(at: staging.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: staging)
        do {
            try fm.moveItem(at: location, to: staging)
        } catch {
            // Cross-volume or racing cleanup: copy is equally durable here.
            try? fm.copyItem(at: location, to: staging)
        }
        lock.lock()
        var entry = entries[identifier] ?? Entry(key: key)
        entry.stagedURL = staging
        entries[identifier] = entry
        lock.unlock()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithResponse response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let identifier = task.taskDescription,
            let parsedKey = BackgroundDownloadTaskKey.parse(identifier: identifier)
        else {
            completionHandler(.allow)
            return
        }
        let http = response as? HTTPURLResponse
        let attemptTotal: Int64? =
            (http?.expectedContentLength ?? -1) >= 0
            ? http?.expectedContentLength : nil
        lock.lock()
        var entry = entries[identifier] ?? Entry(key: parsedKey)
        entry.responseStatus = http?.statusCode
        entry.responseSupportsRange = http.map(DownloadResumePolicy.serverAdvertisesByteRanges)
        var disposition: URLSession.ResponseDisposition = .allow
        if let verification = entry.rangeVerification {
            let decision = DownloadResumePolicy.responseDecision(
                statusCode: http?.statusCode ?? 0,
                contentRangeHeader: http?.value(forHTTPHeaderField: "Content-Range"),
                expectedOffset: verification.offset,
                expectedTotalBytes: verification.expectedTotalBytes)
            switch decision {
            case .append:
                entry.verificationOutcome = .appendVerified
                entry.computedTotalBytes =
                    attemptTotal.map { verification.offset + $0 }
                    ?? verification.expectedTotalBytes
            case .restart:
                if http?.statusCode == 200 {
                    // Full body in hand: assembly replaces `.partial`.
                    entry.verificationOutcome = .replaceFullBody
                    entry.computedTotalBytes = attemptTotal
                } else {
                    entry.verificationOutcome = .mismatch
                    disposition = .cancel
                }
            case .reject:
                entry.verificationOutcome = .rejected
                disposition = .cancel
            }
        } else {
            entry.computedTotalBytes = attemptTotal
        }
        entries[identifier] = entry
        lock.unlock()
        completionHandler(disposition)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let identifier = task.taskDescription else { return }
        lock.lock()
        guard var entry = entries[identifier] else {
            lock.unlock()
            return
        }
        let continuation = entry.continuation
        entry.continuation = nil
        entry.progress = nil

        var result: TransferResult?
        var failure: Error?
        switch entry.verificationOutcome {
        case .mismatch:
            failure = BackgroundTransferError.rangeVerificationFailed
        case .rejected:
            failure = URLError(.badServerResponse)
        case .notVerified, .appendVerified, .replaceFullBody:
            if let error {
                let nsError = error as NSError
                failure =
                    (nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled)
                    ? CancellationError() : error
            } else if let built = makeResult(entry: entry, task: task) {
                result = built
            } else {
                failure = BackgroundTransferError.rangeVerificationFailed
            }
        }

        var orphanHandler: (@Sendable (BackgroundDownloadTaskKey, TransferResult) -> Void)?
        if let result {
            if continuation != nil {
                entries[identifier] = nil
            } else {
                // No awaiter (system relaunch): keep the staged result for
                // launch reconciliation / the service orphan hook.
                entry.completedResult = result
                entry.task = nil
                entries[identifier] = entry
                orphanHandler = orphanCompletionHandler
            }
        } else {
            entries[identifier] = nil
        }
        lock.unlock()

        if let result {
            continuation?.resume(returning: result)
            orphanHandler?(result.key, result)
        } else if let failure {
            continuation?.resume(throwing: failure)
        }
    }

    /// Builds the transfer result at completion. Range attempts whose
    /// response event fired in a previous process (reattached mid-body)
    /// verify late against `task.response` — assembly has not happened yet,
    /// so an unverified slice can still be refused here, never appended.
    private func makeResult(entry: Entry, task: URLSessionTask) -> TransferResult? {
        guard let stagingURL = entry.stagedURL else { return nil }
        let http = task.response as? HTTPURLResponse
        let statusCode = entry.responseStatus ?? http?.statusCode ?? 200
        let supportsRange =
            entry.responseSupportsRange
            ?? http.map(DownloadResumePolicy.serverAdvertisesByteRanges) ?? false
        let attemptTotal: Int64? =
            (http?.expectedContentLength ?? -1) >= 0
            ? http?.expectedContentLength : nil
        let verification =
            entry.rangeVerification
            ?? (entry.key.appendOffset > 0
                ? RangeVerification(offset: entry.key.appendOffset, expectedTotalBytes: nil)
                : nil)
        switch entry.verificationOutcome {
        case .appendVerified:
            guard let verification else { return nil }
            return TransferResult(
                key: entry.key, stagingURL: stagingURL, statusCode: statusCode,
                supportsRangeResume: supportsRange,
                totalBytes: entry.computedTotalBytes
                    ?? attemptTotal.map { verification.offset + $0 },
                appendOffset: verification.offset)
        case .replaceFullBody:
            return TransferResult(
                key: entry.key, stagingURL: stagingURL, statusCode: statusCode,
                supportsRangeResume: supportsRange,
                totalBytes: entry.computedTotalBytes ?? attemptTotal, appendOffset: 0)
        case .notVerified:
            guard let verification else {
                return TransferResult(
                    key: entry.key, stagingURL: stagingURL, statusCode: statusCode,
                    supportsRangeResume: supportsRange,
                    totalBytes: attemptTotal, appendOffset: 0)
            }
            let decision = DownloadResumePolicy.responseDecision(
                statusCode: http?.statusCode ?? 0,
                contentRangeHeader: http?.value(forHTTPHeaderField: "Content-Range"),
                expectedOffset: verification.offset,
                expectedTotalBytes: verification.expectedTotalBytes)
            if decision == .append {
                return TransferResult(
                    key: entry.key, stagingURL: stagingURL, statusCode: statusCode,
                    supportsRangeResume: supportsRange,
                    totalBytes: attemptTotal.map { verification.offset + $0 }
                        ?? verification.expectedTotalBytes,
                    appendOffset: verification.offset)
            }
            if decision == .restart && http?.statusCode == 200 {
                return TransferResult(
                    key: entry.key, stagingURL: stagingURL, statusCode: statusCode,
                    supportsRangeResume: supportsRange,
                    totalBytes: attemptTotal, appendOffset: 0)
            }
            return nil
        case .mismatch, .rejected:
            return nil
        }
    }

    func urlSessionDidFinishEvents(for session: URLSession) {
        lock.lock()
        let handler = backgroundCompletionHandler
        backgroundCompletionHandler = nil
        lock.unlock()
        handler?()
    }
}
#endif  // ENABLE_DOWNLOADS
