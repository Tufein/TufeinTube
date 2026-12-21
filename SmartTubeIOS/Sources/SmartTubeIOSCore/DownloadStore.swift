// Downloading is compiled out (App Store guideline 5.2.3). Define ENABLE_DOWNLOADS to build it.
#if ENABLE_DOWNLOADS
import Foundation
import Observation

// MARK: - DownloadMode

/// What kind of media a download stores. Recorded on every `DownloadedVideo`
/// so the downloads list can distinguish video files from audio-only files
/// saved years later, long after the downloading session ended.
public enum DownloadMode: String, Codable, Sendable, CaseIterable {
    case videoAudio
    case audioOnly

    /// File extension of the stored media. Audio-only downloads use `.m4a`:
    /// the adaptive audio stream is an ISO-MP4 container carrying only an
    /// `mp4a` track, so `.m4a` (not `.mp4`) describes it honestly and keeps
    /// it distinct from video files in the downloads directory.
    public var fileExtension: String {
        switch self {
        case .videoAudio: return "mp4"
        case .audioOnly: return "m4a"
        }
    }

    public var includesVideo: Bool {
        self == .videoAudio
    }

    /// Short user-facing label (the view localises presentation around it).
    public var label: String {
        switch self {
        case .videoAudio: return "Video"
        case .audioOnly: return "Audio only"
        }
    }

    /// The direct stream this mode downloads from a resolved `PlayerInfo`.
    /// - `.videoAudio` → best muxed MP4 (`PlayerInfo.bestMuxedDownloadURL`).
    ///   The service additionally falls back to merging adaptive video+audio
    ///   streams when no muxed URL exists; that fallback has no single URL,
    ///   so it is not represented here.
    /// - `.audioOnly` → best adaptive audio-only MP4
    ///   (`PlayerInfo.bestAdaptiveAudioURL`, highest bitrate `audio/mp4`).
    ///   When a video offers no `audio/mp4` rendition (e.g. WebM-only audio)
    ///   this is `nil` and audio-only download is honestly unavailable for
    ///   that video — there is no HLS-audio-rendition extraction fallback.
    public func streamURL(in info: PlayerInfo) -> URL? {
        switch self {
        case .videoAudio: return info.bestMuxedDownloadURL
        case .audioOnly: return info.bestAdaptiveAudioURL
        }
    }
}

// MARK: - DownloadFileNaming

/// Pure filename derivation shared by the store, the download service and
/// tests. Kept free of any `@MainActor` store state so naming can be
/// verified without touching the shared singleton or the filesystem.
public enum DownloadFileNaming {
    /// Percent-encodes the `videoId` to guarantee a 1-to-1 mapping between any
    /// video ID and its filename — avoids the theoretical collision that could
    /// occur when two IDs differ only in special characters stripped by a
    /// character-filter approach. For standard YouTube 11-char IDs
    /// (`[A-Za-z0-9_-]`) the result is identical to the raw ID apart from
    /// `-`/`_`, which percent-encoding keeps distinct (`%2D`/`%5F`-style).
    public static func encodedStem(for videoId: String) -> String {
        videoId.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? videoId
    }

    public static func mediaFileName(for videoId: String, mode: DownloadMode) -> String {
        "\(encodedStem(for: videoId)).\(mode.fileExtension)"
    }

    /// Sidecar subtitle filename: `<videoId>.vtt` next to the media file
    /// (same encoded stem, so subtitle and media always pair up).
    public static func subtitleFileName(for videoId: String) -> String {
        "\(encodedStem(for: videoId)).vtt"
    }

    /// In-progress (partial) media filename (W15): `<videoId>.partial`.
    /// A paused or failed download keeps its already-streamed bytes in this
    /// file next to the finished media; a successful download moves it to
    /// the temp destination, and cancel/retry-from-scratch delete it. The
    /// mode is recorded on the pending item, not the filename, so a video
    /// paused in one mode never resumes against another mode's stream.
    public static func partialFileName(for videoId: String) -> String {
        "\(encodedStem(for: videoId)).partial"
    }
}

// MARK: - DownloadSubtitleFiles

/// Pure subtitle helpers for downloads: which caption track to save and
/// whether a fetched payload really is WebVTT. Track *selection* reuses the
/// existing transcript selection (`InnerTubeAPI.selectTranscriptTrack`:
/// exact language → base-language match → first track; a nil preference
/// yields the first track) instead of inventing a second policy.
public enum DownloadSubtitleFiles {

    public static func selectTrack(
        tracks: [CaptionTrack], preferredLanguage: String?
    ) -> CaptionTrack? {
        InnerTubeAPI.selectTranscriptTrack(tracks: tracks, preferredLanguage: preferredLanguage)
    }

    public static func isValidVTT(_ data: Data) -> Bool {
        guard let text = String(data: data, encoding: .utf8) else { return false }
        return isValidVTT(text)
    }

    /// A saved sidecar must start with the WebVTT signature (after an
    /// optional BOM / leading whitespace). Anything else — an HTML error
    /// page, an empty body, a JSON payload — is rejected so a failed
    /// caption fetch never leaves a bogus `.vtt` recorded as downloaded.
    public static func isValidVTT(_ text: String) -> Bool {
        var rest = text
        if rest.hasPrefix("\u{FEFF}") { rest.removeFirst() }
        rest = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.hasPrefix("WEBVTT")
    }
}

// MARK: - PlaylistDownloadJob

/// In-memory progress for one sequential playlist download. The service owns
/// exactly one active job at a time (single-download discipline: one media
/// download at a time), and `DownloadsView` renders the aggregate from it.
public struct PlaylistDownloadJob: Sendable, Equatable, Identifiable {
    public var id: String { playlistId }

    public let playlistId: String
    public let title: String?
    public let mode: DownloadMode
    /// Ordered, de-duplicated video IDs to download (enqueue order).
    public let videoIds: [String]

    public private(set) var completedVideoIds: [String] = []
    public private(set) var failedVideoIds: [String] = []
    public private(set) var cancelledVideoIds: [String] = []
    /// Videos skipped because a finished download already existed in the
    /// store when their turn came (V4 download archive). Skipped items are
    /// terminal like completed ones — they must leave `pendingVideoIds` or
    /// the aggregate progress would stall below 1 forever.
    public private(set) var skippedVideoIds: [String] = []

    public init(playlistId: String, title: String?, mode: DownloadMode, videoIds: [String]) {
        self.playlistId = playlistId
        self.title = title
        self.mode = mode
        self.videoIds = PlaylistDownloadPlanner.orderedUniqueVideoIds(videoIds)
    }

    public var totalCount: Int { videoIds.count }

    /// Items that reached any terminal state (done, failed, cancelled or
    /// skipped as already downloaded).
    public var finishedCount: Int {
        completedVideoIds.count + failedVideoIds.count + cancelledVideoIds.count
            + skippedVideoIds.count
    }

    /// Items skipped because the video was already in the download archive
    /// (finished `DownloadStore` entry) when its turn came.
    public var skippedCount: Int { skippedVideoIds.count }

    /// IDs not yet attempted (or not yet terminal), in enqueue order.
    public var pendingVideoIds: [String] {
        let finished = Set(
            completedVideoIds + failedVideoIds + cancelledVideoIds + skippedVideoIds)
        return videoIds.filter { !finished.contains($0) }
    }

    public var isFinished: Bool { totalCount > 0 && pendingVideoIds.isEmpty }

    /// Aggregate completion over terminal items only (0...1).
    public var progress: Double {
        totalCount == 0 ? 0 : Double(finishedCount) / Double(totalCount)
    }

    /// Aggregate progress including the in-flight item's own fraction
    /// (clamped to 0...1). When nothing is pending the fraction is ignored.
    public func overallProgress(currentItemProgress: Double) -> Double {
        guard totalCount > 0 else { return 0 }
        let current = pendingVideoIds.isEmpty ? 0 : min(max(currentItemProgress, 0), 1)
        return min(1, (Double(finishedCount) + current) / Double(totalCount))
    }

    public mutating func markCompleted(_ videoId: String) {
        guard videoIds.contains(videoId) else { return }
        failedVideoIds.removeAll { $0 == videoId }
        cancelledVideoIds.removeAll { $0 == videoId }
        skippedVideoIds.removeAll { $0 == videoId }
        if !completedVideoIds.contains(videoId) { completedVideoIds.append(videoId) }
    }

    public mutating func markFailed(_ videoId: String) {
        guard videoIds.contains(videoId) else { return }
        completedVideoIds.removeAll { $0 == videoId }
        cancelledVideoIds.removeAll { $0 == videoId }
        skippedVideoIds.removeAll { $0 == videoId }
        if !failedVideoIds.contains(videoId) { failedVideoIds.append(videoId) }
    }

    public mutating func markCancelled(_ videoId: String) {
        guard videoIds.contains(videoId) else { return }
        completedVideoIds.removeAll { $0 == videoId }
        failedVideoIds.removeAll { $0 == videoId }
        skippedVideoIds.removeAll { $0 == videoId }
        if !cancelledVideoIds.contains(videoId) { cancelledVideoIds.append(videoId) }
    }

    /// Records a video that was not downloaded because a finished download
    /// already existed in the store (V4 archive skip). Moving between lists
    /// works like the other marks, so a re-mark can never double-count.
    public mutating func markSkipped(_ videoId: String) {
        guard videoIds.contains(videoId) else { return }
        completedVideoIds.removeAll { $0 == videoId }
        failedVideoIds.removeAll { $0 == videoId }
        cancelledVideoIds.removeAll { $0 == videoId }
        if !skippedVideoIds.contains(videoId) { skippedVideoIds.append(videoId) }
    }
}

// MARK: - PlaylistDownloadPlanner

/// Pure enqueue planning for playlist downloads: order preservation and
/// de-duplication, testable without any network or service instance.
public enum PlaylistDownloadPlanner {

    /// Trims whitespace, drops empties, de-duplicates — first occurrence
    /// wins so enqueue order matches the playlist's own order.
    public static func orderedUniqueVideoIds(_ videoIds: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in videoIds {
            let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, seen.insert(id).inserted else { continue }
            result.append(id)
        }
        return result
    }

    public static func orderedUniqueVideoIds(_ videos: [Video]) -> [String] {
        orderedUniqueVideoIds(videos.map(\.id))
    }

    /// Returns `nil` when there is nothing loadable to enqueue.
    public static func makeJob(
        playlistId: String, title: String?, mode: DownloadMode, videos: [Video]
    ) -> PlaylistDownloadJob? {
        makeJob(playlistId: playlistId, title: title, mode: mode, videoIds: videos.map(\.id))
    }

    public static func makeJob(
        playlistId: String, title: String?, mode: DownloadMode, videoIds: [String]
    ) -> PlaylistDownloadJob? {
        let ordered = orderedUniqueVideoIds(videoIds)
        guard !ordered.isEmpty else { return nil }
        return PlaylistDownloadJob(playlistId: playlistId, title: title, mode: mode, videoIds: ordered)
    }
}

// MARK: - PersistedPlaylistJob (W18 playlist persistence)

/// Per-item options a playlist job enqueued with: the format-picker height,
/// the media mode (`.audioOnly`), and the subtitle choices. Every field is
/// optional and decodes to `nil` when absent, so a record written by an older
/// build (or a later one with fewer fields) always loads.
public struct PlaylistItemOptions: Codable, Sendable, Equatable {
    public var preferredHeight: Int?
    public var mode: DownloadMode?
    public var includeSubtitles: Bool?
    public var preferredCaptionLanguage: String?

    public init(
        preferredHeight: Int? = nil,
        mode: DownloadMode? = nil,
        includeSubtitles: Bool? = nil,
        preferredCaptionLanguage: String? = nil
    ) {
        self.preferredHeight = preferredHeight
        self.mode = mode
        self.includeSubtitles = includeSubtitles
        self.preferredCaptionLanguage = preferredCaptionLanguage
    }

    private enum CodingKeys: String, CodingKey {
        case preferredHeight, mode, includeSubtitles, preferredCaptionLanguage
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        preferredHeight = try container.decodeIfPresent(Int.self, forKey: .preferredHeight)
        mode = try container.decodeIfPresent(DownloadMode.self, forKey: .mode)
        includeSubtitles = try container.decodeIfPresent(Bool.self, forKey: .includeSubtitles)
        preferredCaptionLanguage = try container.decodeIfPresent(
            String.self, forKey: .preferredCaptionLanguage)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(preferredHeight, forKey: .preferredHeight)
        try container.encodeIfPresent(mode, forKey: .mode)
        try container.encodeIfPresent(includeSubtitles, forKey: .includeSubtitles)
        try container.encodeIfPresent(preferredCaptionLanguage, forKey: .preferredCaptionLanguage)
    }
}

/// Durable snapshot of one playlist download job (`playlist-jobs.json` in the
/// downloads directory, W18). Written while a job runs so a relaunch can
/// rebuild the aggregate (ordered video IDs, terminal marks) and re-queue the
/// unfinished items with their original per-item options; removed when the
/// job settles or is cancelled. Additive-optional on disk: a store from
/// before W18 has no such file and loads zero jobs, and every field decodes
/// with a default so future/legacy payloads keep working.
public struct PersistedPlaylistJob: Codable, Sendable, Equatable, Identifiable {
    public var id: String { playlistId }

    public let playlistId: String
    public let title: String?
    public let mode: DownloadMode
    public let videoIds: [String]
    public var completedVideoIds: [String]
    public var failedVideoIds: [String]
    public var cancelledVideoIds: [String]
    public var skippedVideoIds: [String]
    /// Requested options per video ID (format height, mode, subtitles).
    public var itemOptions: [String: PlaylistItemOptions]
    public let enqueuedAt: Date

    public init(
        playlistId: String,
        title: String?,
        mode: DownloadMode,
        videoIds: [String],
        completedVideoIds: [String] = [],
        failedVideoIds: [String] = [],
        cancelledVideoIds: [String] = [],
        skippedVideoIds: [String] = [],
        itemOptions: [String: PlaylistItemOptions] = [:],
        enqueuedAt: Date = Date()
    ) {
        self.playlistId = playlistId
        self.title = title
        self.mode = mode
        self.videoIds = videoIds
        self.completedVideoIds = completedVideoIds
        self.failedVideoIds = failedVideoIds
        self.cancelledVideoIds = cancelledVideoIds
        self.skippedVideoIds = skippedVideoIds
        self.itemOptions = itemOptions
        self.enqueuedAt = enqueuedAt
    }

    /// Rebuilds the in-memory aggregate this record describes (terminal marks
    /// replayed through the job's own guards, so unknown IDs are ignored).
    public var job: PlaylistDownloadJob {
        var job = PlaylistDownloadJob(
            playlistId: playlistId, title: title, mode: mode, videoIds: videoIds)
        for videoId in completedVideoIds { job.markCompleted(videoId) }
        for videoId in failedVideoIds { job.markFailed(videoId) }
        for videoId in cancelledVideoIds { job.markCancelled(videoId) }
        for videoId in skippedVideoIds { job.markSkipped(videoId) }
        return job
    }

    private enum CodingKeys: String, CodingKey {
        case playlistId, title, mode, videoIds
        case completedVideoIds, failedVideoIds, cancelledVideoIds, skippedVideoIds
        case itemOptions, enqueuedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        playlistId = try container.decode(String.self, forKey: .playlistId)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        mode = try container.decodeIfPresent(DownloadMode.self, forKey: .mode) ?? .videoAudio
        videoIds = try container.decodeIfPresent([String].self, forKey: .videoIds) ?? []
        completedVideoIds =
            try container.decodeIfPresent([String].self, forKey: .completedVideoIds) ?? []
        failedVideoIds = try container.decodeIfPresent([String].self, forKey: .failedVideoIds) ?? []
        cancelledVideoIds =
            try container.decodeIfPresent([String].self, forKey: .cancelledVideoIds) ?? []
        skippedVideoIds = try container.decodeIfPresent([String].self, forKey: .skippedVideoIds) ?? []
        itemOptions =
            try container.decodeIfPresent([String: PlaylistItemOptions].self, forKey: .itemOptions)
            ?? [:]
        enqueuedAt = try container.decodeIfPresent(Date.self, forKey: .enqueuedAt) ?? Date()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(playlistId, forKey: .playlistId)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encode(mode, forKey: .mode)
        try container.encode(videoIds, forKey: .videoIds)
        try container.encode(completedVideoIds, forKey: .completedVideoIds)
        try container.encode(failedVideoIds, forKey: .failedVideoIds)
        try container.encode(cancelledVideoIds, forKey: .cancelledVideoIds)
        try container.encode(skippedVideoIds, forKey: .skippedVideoIds)
        try container.encode(itemOptions, forKey: .itemOptions)
        try container.encode(enqueuedAt, forKey: .enqueuedAt)
    }
}

// MARK: - PendingDownload (W15 queue state)

/// Lifecycle of one queued/active/paused/failed download (W15). Persisted
/// per pending item so a paused download survives an app restart; the
/// service downgrades `.downloading` to `.paused` when a store is reloaded
/// (the previous process died mid-flight — only the paused state is honest).
public enum PendingDownloadStatus: String, Codable, Sendable, CaseIterable {
    case queued
    case downloading
    case paused
    case failed
}

/// One in-flight download's persistent record (`pending-downloads.json` in
/// the downloads directory). Unlike `DownloadedVideo` (finished media only)
/// this tracks work the user can still pause/resume/retry/cancel. Stream
/// URLs are deliberately NOT stored (signed CDN URLs expire quickly); a
/// resume re-resolves the stream through the normal player-info path and
/// only appends the kept partial bytes after the Range policy verifies the
/// resumed response (206 + matching `Content-Range`) — see
/// `DownloadResumePolicy`.
public struct PendingDownload: Codable, Sendable, Equatable, Identifiable {
    public var id: String { videoId }

    public let videoId: String
    public let title: String
    public let channelTitle: String
    public let thumbnailURL: URL?
    public let duration: Double
    public let mode: DownloadMode
    public var status: PendingDownloadStatus
    /// Bytes already on disk in the `.partial` file (0 when the last attempt
    /// streamed nothing resumable, e.g. the adaptive-merge path).
    public var partialBytes: Int64
    /// Whether the initial (byte-0) response advertised `Accept-Ranges:
    /// bytes`. Range resume is attempted ONLY when this is `true` at the
    /// moment of resume — captured when the download first started.
    public var supportsRangeResume: Bool
    /// Full resource length from the initial response's `Content-Length`,
    /// when known. A resumed 206 whose `Content-Range` total disagrees is
    /// treated as a different rendition and restarted from scratch.
    public var expectedTotalBytes: Int64?
    /// Failure message for `.failed` items; cleared on retry/resume.
    public var errorMessage: String?
    public let playlistId: String?
    public let playlistTitle: String?
    public let includeSubtitles: Bool
    public let preferredCaptionLanguage: String?
    public let enqueuedAt: Date

    public init(
        videoId: String,
        title: String,
        channelTitle: String,
        thumbnailURL: URL?,
        duration: Double,
        mode: DownloadMode = .videoAudio,
        status: PendingDownloadStatus = .queued,
        partialBytes: Int64 = 0,
        supportsRangeResume: Bool = false,
        expectedTotalBytes: Int64? = nil,
        errorMessage: String? = nil,
        playlistId: String? = nil,
        playlistTitle: String? = nil,
        includeSubtitles: Bool = true,
        preferredCaptionLanguage: String? = nil,
        enqueuedAt: Date = Date()
    ) {
        self.videoId = videoId
        self.title = title
        self.channelTitle = channelTitle
        self.thumbnailURL = thumbnailURL
        self.duration = duration
        self.mode = mode
        self.status = status
        self.partialBytes = partialBytes
        self.supportsRangeResume = supportsRangeResume
        self.expectedTotalBytes = expectedTotalBytes
        self.errorMessage = errorMessage
        self.playlistId = playlistId
        self.playlistTitle = playlistTitle
        self.includeSubtitles = includeSubtitles
        self.preferredCaptionLanguage = preferredCaptionLanguage
        self.enqueuedAt = enqueuedAt
    }

    /// Rebuilds the `Video` value a fresh attempt downloads (no local file;
    /// the stream is re-resolved by the service).
    public var video: Video {
        Video(
            id: videoId,
            title: title,
            channelTitle: channelTitle,
            thumbnailURL: thumbnailURL,
            duration: duration
        )
    }

    // MARK: Codable (forward-compatible defaults, like `DownloadedVideo`)

    private enum CodingKeys: String, CodingKey {
        case videoId, title, channelTitle, thumbnailURL, duration, mode, status
        case partialBytes, supportsRangeResume, expectedTotalBytes, errorMessage
        case playlistId, playlistTitle, includeSubtitles, preferredCaptionLanguage, enqueuedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        videoId = try container.decode(String.self, forKey: .videoId)
        title = try container.decode(String.self, forKey: .title)
        channelTitle = try container.decode(String.self, forKey: .channelTitle)
        thumbnailURL = try container.decodeIfPresent(URL.self, forKey: .thumbnailURL)
        duration = try container.decodeIfPresent(Double.self, forKey: .duration) ?? 0
        mode = try container.decodeIfPresent(DownloadMode.self, forKey: .mode) ?? .videoAudio
        status = try container.decodeIfPresent(PendingDownloadStatus.self, forKey: .status) ?? .queued
        partialBytes = try container.decodeIfPresent(Int64.self, forKey: .partialBytes) ?? 0
        supportsRangeResume =
            try container.decodeIfPresent(Bool.self, forKey: .supportsRangeResume) ?? false
        expectedTotalBytes = try container.decodeIfPresent(Int64.self, forKey: .expectedTotalBytes)
        errorMessage = try container.decodeIfPresent(String.self, forKey: .errorMessage)
        playlistId = try container.decodeIfPresent(String.self, forKey: .playlistId)
        playlistTitle = try container.decodeIfPresent(String.self, forKey: .playlistTitle)
        includeSubtitles = try container.decodeIfPresent(Bool.self, forKey: .includeSubtitles) ?? true
        preferredCaptionLanguage = try container.decodeIfPresent(
            String.self, forKey: .preferredCaptionLanguage)
        enqueuedAt = try container.decodeIfPresent(Date.self, forKey: .enqueuedAt) ?? Date()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(videoId, forKey: .videoId)
        try container.encode(title, forKey: .title)
        try container.encode(channelTitle, forKey: .channelTitle)
        try container.encodeIfPresent(thumbnailURL, forKey: .thumbnailURL)
        try container.encode(duration, forKey: .duration)
        try container.encode(mode, forKey: .mode)
        try container.encode(status, forKey: .status)
        try container.encode(partialBytes, forKey: .partialBytes)
        try container.encode(supportsRangeResume, forKey: .supportsRangeResume)
        try container.encodeIfPresent(expectedTotalBytes, forKey: .expectedTotalBytes)
        try container.encodeIfPresent(errorMessage, forKey: .errorMessage)
        try container.encodeIfPresent(playlistId, forKey: .playlistId)
        try container.encodeIfPresent(playlistTitle, forKey: .playlistTitle)
        try container.encode(includeSubtitles, forKey: .includeSubtitles)
        try container.encodeIfPresent(preferredCaptionLanguage, forKey: .preferredCaptionLanguage)
        try container.encode(enqueuedAt, forKey: .enqueuedAt)
    }
}

// MARK: - DownloadQueueScheduler (pure FIFO + concurrency limit)

/// Pure FIFO scheduling for the download queue (W15): at most
/// `maxConcurrentDownloads` (clamped 1...4) IDs are active at once; the
/// rest wait in enqueue order and are handed out front-first as slots free
/// up (finish, fail, pause or cancel). Value-type and network-free so the
/// limit/FIFO behaviour is unit-testable with plain ID lists — the service
/// owns the actual tasks, this type only decides who may start next.
public struct DownloadQueueScheduler: Equatable, Sendable {
    public static let defaultMaxConcurrentDownloads = 2
    public static let maxConcurrentRange: ClosedRange<Int> = 1...4

    /// Clamps a requested concurrency into `maxConcurrentRange`.
    public static func clampedMaxConcurrentDownloads(_ value: Int) -> Int {
        min(max(value, maxConcurrentRange.lowerBound), maxConcurrentRange.upperBound)
    }

    public private(set) var maxConcurrentDownloads: Int
    /// Waiting IDs in FIFO (enqueue) order.
    public private(set) var pendingIds: [String] = []
    /// Started IDs, in start order.
    public private(set) var activeIds: [String] = []

    public init(maxConcurrentDownloads: Int = DownloadQueueScheduler.defaultMaxConcurrentDownloads) {
        self.maxConcurrentDownloads = Self.clampedMaxConcurrentDownloads(maxConcurrentDownloads)
    }

    /// Updates the live limit (also clamped); used when the user changes
    /// `AppSettings.downloadMaxConcurrentDownloads` between pumps. Lowering
    /// the limit never preempts running downloads — it only blocks new starts.
    public mutating func setMaxConcurrentDownloads(_ value: Int) {
        maxConcurrentDownloads = Self.clampedMaxConcurrentDownloads(value)
    }

    public var canStartMore: Bool { activeIds.count < maxConcurrentDownloads }

    public func contains(_ id: String) -> Bool {
        pendingIds.contains(id) || activeIds.contains(id)
    }

    /// Appends to the back of the FIFO. Duplicate enqueues (already pending
    /// or active) are ignored so a double-tap can never run one video twice.
    public mutating func enqueue(_ id: String) {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !contains(trimmed) else { return }
        pendingIds.append(trimmed)
    }

    /// Moves the front pending ID to active and returns it, or `nil` when
    /// the concurrency limit is reached / nothing is waiting.
    public mutating func dequeueNextToStart() -> String? {
        guard canStartMore, !pendingIds.isEmpty else { return nil }
        let next = pendingIds.removeFirst()
        activeIds.append(next)
        return next
    }

    /// Frees an active slot (completed, failed, paused or cancelled — the
    /// caller decides the item's next status). No-op for non-active IDs.
    public mutating func finish(_ id: String) {
        activeIds.removeAll { $0 == id }
    }

    /// Removes an ID from whichever list holds it (cancel / remove).
    public mutating func remove(_ id: String) {
        pendingIds.removeAll { $0 == id }
        activeIds.removeAll { $0 == id }
    }
}

// MARK: - DownloadResumePolicy (pure HTTP Range decisions)

/// Pure decisions for pause/resume Range requests (W15). The rule is strict:
/// a partial download is appended to ONLY when the server advertised
/// `Accept-Ranges: bytes` on the initial response AND the resume response
/// is a verified 206 whose `Content-Range` starts exactly at the partial
/// length (and whose total, when known, matches the original length).
/// Every other outcome restarts from byte 0 — appending to an unverified
/// response would corrupt the file.
public enum DownloadResumePolicy {

    /// How a resume attempt should begin.
    public enum ResumeAttempt: Equatable, Sendable {
        /// Send `Range: bytes=<offset>-` and append a verified 206 body.
        case append(offset: Int64)
        /// No (usable) partial bytes or no advertised support: start over.
        case restartFromScratch
    }

    /// How a Range resume response may be handled before any byte is written.
    public enum ResumeResponseDecision: Equatable, Sendable {
        case append
        case restart
        case reject
    }

    /// Whether the response headers advertise byte-range support
    /// (`Accept-Ranges: bytes`, case-insensitive key and value).
    public static func serverAdvertisesByteRanges(headers: [AnyHashable: Any]) -> Bool {
        for (key, value) in headers {
            let name: String? = {
                if let string = key as? String { return string }
                if let nsString = key as? NSString { return nsString as String }
                return nil
            }()
            guard let name, name.lowercased() == "accept-ranges" else { continue }
            let text: String? = {
                if let string = value as? String { return string }
                if let nsString = value as? NSString { return nsString as String }
                return nil
            }()
            if let text, text.lowercased().contains("bytes") { return true }
        }
        return false
    }

    /// Whether the response advertises byte-range support.
    public static func serverAdvertisesByteRanges(_ response: HTTPURLResponse) -> Bool {
        serverAdvertisesByteRanges(headers: response.allHeaderFields)
    }

    /// A parsed `Content-Range` byte range (`total` nil for `*`).
    public struct ContentRange: Equatable, Sendable {
        public let start: Int64
        public let end: Int64
        public let total: Int64?

        public init(start: Int64, end: Int64, total: Int64?) {
            self.start = start
            self.end = end
            self.total = total
        }
    }

    /// Parses a `Content-Range: bytes <start>-<end>/<total|*>` header.
    /// Returns nil for malformed/counted-in-bytes-only garbage.
    public static func parseContentRange(_ header: String?) -> ContentRange? {
        guard let header else { return nil }
        let trimmed = header.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("bytes ") else { return nil }
        let rest = trimmed.dropFirst("bytes ".count)
        let parts = rest.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let rangeParts = parts[0].split(separator: "-", omittingEmptySubsequences: false)
        guard rangeParts.count == 2,
            let start = Int64(rangeParts[0].trimmingCharacters(in: .whitespaces)),
            let end = Int64(rangeParts[1].trimmingCharacters(in: .whitespaces)),
            start >= 0, end >= start
        else { return nil }
        let totalText = parts[1].trimmingCharacters(in: .whitespaces)
        let total = totalText == "*" ? nil : Int64(totalText)
        if totalText != "*", total == nil { return nil }
        return ContentRange(start: start, end: end, total: total)
    }

    /// Decides, before any request is sent, whether a resume may attempt a
    /// Range append: only with a non-empty partial AND byte-range support
    /// advertised at the original download start.
    public static func resumeDecision(advertisedAtStart: Bool, partialBytes: Int64) -> ResumeAttempt {
        guard advertisedAtStart, partialBytes > 0 else { return .restartFromScratch }
        return .append(offset: partialBytes)
    }

    /// Verifies a resume response BEFORE appending: 206 with a
    /// `Content-Range` starting exactly at `expectedOffset` (and total
    /// matching `expectedTotalBytes` when both are known) appends; a 200
    /// (server ignored Range) or any mismatch restarts from scratch with a
    /// fresh request; non-success statuses are rejected outright.
    public static func responseDecision(
        statusCode: Int,
        contentRangeHeader: String?,
        expectedOffset: Int64,
        expectedTotalBytes: Int64?
    ) -> ResumeResponseDecision {
        switch statusCode {
        case 206:
            guard let range = parseContentRange(contentRangeHeader), range.start == expectedOffset
            else { return .restart }
            if let total = range.total, let expectedTotalBytes, total != expectedTotalBytes {
                return .restart
            }
            return .append
        case 200:
            return .restart
        case 200..<300:
            return .restart
        default:
            return .reject
        }
    }
}

// MARK: - DownloadedVideo

/// A record representing a video that has been downloaded to the device's local storage.
/// Persisted in `Documents/SmartTubeDownloads/manifest.json`.
public struct DownloadedVideo: Codable, Sendable, Equatable, Identifiable {
    public var id: String { videoId }
    public let videoId: String
    public let title: String
    public let channelTitle: String
    public let thumbnailURL: URL?
    public let duration: Double
    public let fileURL: URL
    public let downloadedAt: Date
    /// Media kind stored on disk (`.videoAudio` for pre-W12 records).
    public let mode: DownloadMode
    /// Sidecar subtitle file name (`<videoId>.vtt`) when a caption track was
    /// saved next to the media; `nil` when no usable track was available.
    public let subtitleFileName: String?
    /// Language code of the saved subtitle track, when present.
    public let subtitleLanguageCode: String?
    /// Playlist this download came from, when it was part of a playlist
    /// download; `nil` for single-video downloads.
    public let playlistId: String?
    public let playlistTitle: String?

    public var hasSubtitles: Bool { subtitleFileName != nil }

    public init(
        videoId: String,
        title: String,
        channelTitle: String,
        thumbnailURL: URL?,
        duration: Double,
        fileURL: URL,
        downloadedAt: Date,
        mode: DownloadMode = .videoAudio,
        subtitleFileName: String? = nil,
        subtitleLanguageCode: String? = nil,
        playlistId: String? = nil,
        playlistTitle: String? = nil
    ) {
        self.videoId = videoId
        self.title = title
        self.channelTitle = channelTitle
        self.thumbnailURL = thumbnailURL
        self.duration = duration
        self.fileURL = fileURL
        self.downloadedAt = downloadedAt
        self.mode = mode
        self.subtitleFileName = subtitleFileName
        self.subtitleLanguageCode = subtitleLanguageCode
        self.playlistId = playlistId
        self.playlistTitle = playlistTitle
    }

    // MARK: Codable (backward compatible)
    //
    // Pre-W12 manifests have no `mode`/`subtitle*`/`playlist*` keys. Decoding
    // therefore uses `decodeIfPresent` with `.videoAudio` / `nil` defaults so
    // existing downloads keep loading unchanged; encoding always writes
    // `mode` and the optional fields when present.

    private enum CodingKeys: String, CodingKey {
        case videoId, title, channelTitle, thumbnailURL, duration, fileURL, downloadedAt
        case mode, subtitleFileName, subtitleLanguageCode, playlistId, playlistTitle
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        videoId = try container.decode(String.self, forKey: .videoId)
        title = try container.decode(String.self, forKey: .title)
        channelTitle = try container.decode(String.self, forKey: .channelTitle)
        thumbnailURL = try container.decodeIfPresent(URL.self, forKey: .thumbnailURL)
        duration = try container.decode(Double.self, forKey: .duration)
        fileURL = try container.decode(URL.self, forKey: .fileURL)
        downloadedAt = try container.decode(Date.self, forKey: .downloadedAt)
        mode = try container.decodeIfPresent(DownloadMode.self, forKey: .mode) ?? .videoAudio
        subtitleFileName = try container.decodeIfPresent(String.self, forKey: .subtitleFileName)
        subtitleLanguageCode = try container.decodeIfPresent(String.self, forKey: .subtitleLanguageCode)
        playlistId = try container.decodeIfPresent(String.self, forKey: .playlistId)
        playlistTitle = try container.decodeIfPresent(String.self, forKey: .playlistTitle)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(videoId, forKey: .videoId)
        try container.encode(title, forKey: .title)
        try container.encode(channelTitle, forKey: .channelTitle)
        try container.encodeIfPresent(thumbnailURL, forKey: .thumbnailURL)
        try container.encode(duration, forKey: .duration)
        try container.encode(fileURL, forKey: .fileURL)
        try container.encode(downloadedAt, forKey: .downloadedAt)
        try container.encode(mode, forKey: .mode)
        try container.encodeIfPresent(subtitleFileName, forKey: .subtitleFileName)
        try container.encodeIfPresent(subtitleLanguageCode, forKey: .subtitleLanguageCode)
        try container.encodeIfPresent(playlistId, forKey: .playlistId)
        try container.encodeIfPresent(playlistTitle, forKey: .playlistTitle)
    }

    /// Synthesises a `Video` value with `localFileURL` set to `fileURL`,
    /// suitable for handing to `PlaybackViewModel.load(video:)`.
    public var video: Video {
        var v = Video(
            id: videoId,
            title: title,
            channelTitle: channelTitle,
            thumbnailURL: thumbnailURL,
            duration: duration
        )
        v.localFileURL = fileURL
        return v
    }
}

// MARK: - DownloadStore

/// Persistent in-app registry of downloaded videos.
///
/// Downloaded MP4s are stored under `Documents/SmartTubeDownloads/<videoId>.mp4`
/// (audio-only downloads as `<videoId>.m4a`, subtitle sidecars as
/// `<videoId>.vtt`). A JSON manifest (`manifest.json` in the same directory)
/// records metadata for each download so the `DownloadsView` can display
/// title, thumbnail, and duration without opening each MP4.
///
/// `VideoDownloadService` calls `add(_:)` after a successful save.
/// `DownloadsView` calls `remove(videoId:)` when the user swipes to delete.
/// `PlaybackViewModel+Loading` reads `Video.localFileURL` (populated by
/// `DownloadedVideo.video`) to skip the network fetch entirely.
@Observable
@MainActor
public final class DownloadStore {
    public static let shared = DownloadStore()

    public private(set) var entries: [DownloadedVideo] = []

    /// In-flight (queued/downloading/paused/failed) downloads, in enqueue
    /// order (W15). Persisted separately from `entries` so unfinished work
    /// survives an app restart without ever looking like a finished download.
    public private(set) var pendingItems: [PendingDownload] = []

    /// Playlist jobs persisted while they run (W18). At most one job is
    /// active at a time; a record is removed when its job settles or is
    /// cancelled. An old store has no such file and simply loads none.
    public private(set) var playlistJobs: [PersistedPlaylistJob] = []

    private let baseDirectory: URL

    private var downloadsDirectory: URL { baseDirectory }

    private var manifestURL: URL {
        downloadsDirectory.appendingPathComponent("manifest.json")
    }

    private var pendingManifestURL: URL {
        downloadsDirectory.appendingPathComponent("pending-downloads.json")
    }

    private var playlistJobsURL: URL {
        downloadsDirectory.appendingPathComponent("playlist-jobs.json")
    }

    private init() {
        baseDirectory = Self.defaultDownloadsDirectory
        loadManifest()
        loadPendingManifest()
        loadPlaylistJobs()
    }

    /// Test seam: a store rooted at an explicit directory (unique temp dir
    /// per test keeps parallel runs isolated; never the shared singleton).
    init(downloadsDirectory: URL) {
        baseDirectory = downloadsDirectory
        loadManifest()
        loadPendingManifest()
        loadPlaylistJobs()
    }

    private static var defaultDownloadsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SmartTubeDownloads")
    }

    // MARK: - Public API

    /// The on-disk destination for a downloaded video (video+audio `.mp4`).
    public func destinationURL(for videoId: String) -> URL {
        destinationURL(for: videoId, mode: .videoAudio)
    }

    /// The on-disk destination for a download in the given mode.
    /// Percent-encodes the `videoId` (see `DownloadFileNaming`) to guarantee
    /// a 1-to-1 mapping between any video ID and its filename. For standard
    /// YouTube IDs the result derives directly from the raw ID.
    public func destinationURL(for videoId: String, mode: DownloadMode) -> URL {
        downloadsDirectory.appendingPathComponent(
            DownloadFileNaming.mediaFileName(for: videoId, mode: mode))
    }

    /// The sidecar subtitle destination (`<videoId>.vtt` next to the media).
    public func subtitleURL(for videoId: String) -> URL {
        downloadsDirectory.appendingPathComponent(
            DownloadFileNaming.subtitleFileName(for: videoId))
    }

    /// The partial-download destination (`<videoId>.partial`) holding the
    /// already-streamed bytes of an unfinished download (W15).
    public func partialURL(for videoId: String, mode: DownloadMode) -> URL {
        downloadsDirectory.appendingPathComponent(
            DownloadFileNaming.partialFileName(for: videoId))
    }

    /// The pending (unfinished) item for a video, when one is tracked.
    public func pendingItem(for videoId: String) -> PendingDownload? {
        pendingItems.first { $0.videoId == videoId }
    }

    /// Adds or replaces a pending item (matched by `videoId`, position
    /// preserved) and persists the pending manifest.
    public func upsertPending(_ item: PendingDownload) {
        if let index = pendingItems.firstIndex(where: { $0.videoId == item.videoId }) {
            pendingItems[index] = item
        } else {
            pendingItems.append(item)
        }
        savePendingManifest()
    }

    /// Drops a pending item (finished, cancelled or removed) and persists.
    /// Does not touch the partial file — callers delete it when the item is
    /// cancelled/finished and keep it for paused/failed items.
    public func removePending(videoId: String) {
        pendingItems.removeAll { $0.videoId == videoId }
        savePendingManifest()
    }

    /// The persisted playlist job for a playlist, when one is stored.
    public func playlistJob(playlistId: String) -> PersistedPlaylistJob? {
        playlistJobs.first { $0.playlistId == playlistId }
    }

    /// Adds or replaces a persisted playlist job (matched by `playlistId`)
    /// and writes the playlist manifest.
    public func upsertPlaylistJob(_ job: PersistedPlaylistJob) {
        if let index = playlistJobs.firstIndex(where: { $0.playlistId == job.playlistId }) {
            playlistJobs[index] = job
        } else {
            playlistJobs.append(job)
        }
        savePlaylistJobs()
    }

    /// Drops a persisted playlist job (settled or cancelled) and persists.
    public func removePlaylistJob(playlistId: String) {
        let before = playlistJobs.count
        playlistJobs.removeAll { $0.playlistId == playlistId }
        if playlistJobs.count != before { savePlaylistJobs() }
    }

    /// Entries downloaded as part of the given playlist (newest first is
    /// left to the caller; store order is insertion order).
    public func entries(playlistId: String) -> [DownloadedVideo] {
        entries.filter { $0.playlistId == playlistId }
    }

    /// Whether a *finished* download of this video is already in the store
    /// (V4 download archive). Finished entries only: pending (queued /
    /// downloading / paused / failed) items never count, and a removed
    /// entry stops counting immediately — the store, not the filesystem,
    /// is the source of truth. The check is mode-agnostic, mirroring how
    /// `add(_:)` keys the store by video ID (one finished record per video).
    public func isAlreadyDownloaded(videoId: String) -> Bool {
        entries.contains { $0.videoId == videoId }
    }

    /// Adds or replaces a download record and persists the manifest.
    public func add(_ entry: DownloadedVideo) {
        entries.removeAll { $0.videoId == entry.videoId }
        entries.append(entry)
        saveManifest()
    }

    /// Deletes the media file (and its subtitle sidecar, when present) and
    /// removes the record from the manifest.
    public func remove(videoId: String) {
        if let entry = entries.first(where: { $0.videoId == videoId }) {
            try? FileManager.default.removeItem(at: entry.fileURL)
            if entry.hasSubtitles {
                try? FileManager.default.removeItem(at: subtitleURL(for: videoId))
            }
        }
        entries.removeAll { $0.videoId == videoId }
        saveManifest()
    }

    // MARK: - Persistence

    private func loadManifest() {
        guard let data = try? Data(contentsOf: manifestURL),
            let decoded = try? JSONDecoder().decode([DownloadedVideo].self, from: data)
        else {
            return
        }
        // Migrate entries whose stored fileURL no longer exists on disk.
        // The old destinationURL used a character-filter sanitiser; the new one uses
        // percent-encoding. For standard YouTube IDs these are identical, but migrate
        // any edge-case entries by trying the new path (mode-aware) before dropping them.
        let fm = FileManager.default
        var migrated: [DownloadedVideo] = []
        for entry in decoded {
            if fm.fileExists(atPath: entry.fileURL.path) {
                migrated.append(entry)
            } else {
                let newURL = destinationURL(for: entry.videoId, mode: entry.mode)
                if fm.fileExists(atPath: newURL.path) {
                    migrated.append(
                        DownloadedVideo(
                            videoId: entry.videoId,
                            title: entry.title,
                            channelTitle: entry.channelTitle,
                            thumbnailURL: entry.thumbnailURL,
                            duration: entry.duration,
                            fileURL: newURL,
                            downloadedAt: entry.downloadedAt,
                            mode: entry.mode,
                            subtitleFileName: entry.subtitleFileName,
                            subtitleLanguageCode: entry.subtitleLanguageCode,
                            playlistId: entry.playlistId,
                            playlistTitle: entry.playlistTitle
                        ))
                }
                // If neither path exists, the file was deleted — drop the entry.
            }
        }
        entries = migrated
    }

    private func saveManifest() {
        let fm = FileManager.default
        try? fm.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: manifestURL, options: .atomic)
    }

    private func loadPendingManifest() {
        guard let data = try? Data(contentsOf: pendingManifestURL),
            let decoded = try? JSONDecoder().decode([PendingDownload].self, from: data)
        else {
            return
        }
        // An item still marked `.downloading` belonged to a previous process
        // that died mid-flight: downgrade it to `.paused` (partial bytes are
        // kept on disk, but nothing is running). Never auto-resume silently.
        var changed = false
        pendingItems = decoded.map { item in
            guard item.status == .downloading else { return item }
            changed = true
            var copy = item
            copy.status = .paused
            return copy
        }
        if changed { savePendingManifest() }
    }

    private func savePendingManifest() {
        let fm = FileManager.default
        try? fm.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(pendingItems) else { return }
        try? data.write(to: pendingManifestURL, options: .atomic)
    }

    private func loadPlaylistJobs() {
        guard let data = try? Data(contentsOf: playlistJobsURL),
            let decoded = try? JSONDecoder().decode([PersistedPlaylistJob].self, from: data)
        else {
            return
        }
        playlistJobs = decoded
    }

    private func savePlaylistJobs() {
        let fm = FileManager.default
        try? fm.createDirectory(at: downloadsDirectory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(playlistJobs) else { return }
        try? data.write(to: playlistJobsURL, options: .atomic)
    }
}
#endif  // ENABLE_DOWNLOADS
