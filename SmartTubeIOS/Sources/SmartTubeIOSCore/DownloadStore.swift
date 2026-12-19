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

    public init(playlistId: String, title: String?, mode: DownloadMode, videoIds: [String]) {
        self.playlistId = playlistId
        self.title = title
        self.mode = mode
        self.videoIds = PlaylistDownloadPlanner.orderedUniqueVideoIds(videoIds)
    }

    public var totalCount: Int { videoIds.count }

    /// Items that reached any terminal state (done, failed or cancelled).
    public var finishedCount: Int {
        completedVideoIds.count + failedVideoIds.count + cancelledVideoIds.count
    }

    /// IDs not yet attempted (or not yet terminal), in enqueue order.
    public var pendingVideoIds: [String] {
        let finished = Set(completedVideoIds + failedVideoIds + cancelledVideoIds)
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
        if !completedVideoIds.contains(videoId) { completedVideoIds.append(videoId) }
    }

    public mutating func markFailed(_ videoId: String) {
        guard videoIds.contains(videoId) else { return }
        completedVideoIds.removeAll { $0 == videoId }
        cancelledVideoIds.removeAll { $0 == videoId }
        if !failedVideoIds.contains(videoId) { failedVideoIds.append(videoId) }
    }

    public mutating func markCancelled(_ videoId: String) {
        guard videoIds.contains(videoId) else { return }
        completedVideoIds.removeAll { $0 == videoId }
        failedVideoIds.removeAll { $0 == videoId }
        if !cancelledVideoIds.contains(videoId) { cancelledVideoIds.append(videoId) }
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

    private let baseDirectory: URL

    private var downloadsDirectory: URL { baseDirectory }

    private var manifestURL: URL {
        downloadsDirectory.appendingPathComponent("manifest.json")
    }

    private init() {
        baseDirectory = Self.defaultDownloadsDirectory
        loadManifest()
    }

    /// Test seam: a store rooted at an explicit directory (unique temp dir
    /// per test keeps parallel runs isolated; never the shared singleton).
    init(downloadsDirectory: URL) {
        baseDirectory = downloadsDirectory
        loadManifest()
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

    /// Entries downloaded as part of the given playlist (newest first is
    /// left to the caller; store order is insertion order).
    public func entries(playlistId: String) -> [DownloadedVideo] {
        entries.filter { $0.playlistId == playlistId }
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
}
#endif  // ENABLE_DOWNLOADS
