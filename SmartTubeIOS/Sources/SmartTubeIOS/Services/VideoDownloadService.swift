// Downloading is compiled out (App Store guideline 5.2.3). Define ENABLE_DOWNLOADS to build it.
#if ENABLE_DOWNLOADS
import AVFoundation
import Foundation
import Observation
import SmartTubeIOSCore
import os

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

    public private(set) var state: DownloadState = .idle

    /// Active playlist download (aggregate progress), or `nil` for single
    /// downloads / when idle. Read by `DownloadsView` for its group header.
    public private(set) var activePlaylistJob: PlaylistDownloadJob?

    /// Video currently being downloaded (single or playlist item).
    public private(set) var currentVideoId: String?
    public private(set) var currentVideoTitle: String?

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
        let playlistId: String?
        let playlistTitle: String?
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

    public init(api: InnerTubeAPI = InnerTubeAPI()) {
        self.api = api
    }

    // MARK: - Public

    /// Downloads one video. Existing call sites (`download(video:)`) keep
    /// compiling: defaults are video+audio with a best-effort subtitle
    /// sidecar. `mode: .audioOnly` stores only the adaptive audio track
    /// (`.m4a`, no Photos save); see `DownloadMode.streamURL(in:)`.
    public func download(
        video: Video,
        mode: DownloadMode = .videoAudio,
        includeSubtitles: Bool = true,
        preferredCaptionLanguage: String? = nil
    ) {
        guard !state.isActive, activePlaylistJob == nil else { return }
        state = .fetching
        currentVideoId = video.id
        currentVideoTitle = video.title
        #if os(iOS)
        if #available(iOS 16.1, *) {
            startLiveActivity(video: video)
        }
        #endif
        let request = DownloadRequest(
            video: video,
            mode: mode,
            includeSubtitles: includeSubtitles,
            preferredCaptionLanguage: preferredCaptionLanguage,
            playlistId: nil,
            playlistTitle: nil
        )
        downloadTask = Task { [weak self] in
            guard let self else { return }
            let outcome = await performItemDownload(request)
            currentVideoId = nil
            currentVideoTitle = nil
            switch outcome {
            case .done:
                state = .done
                #if os(iOS)
                if #available(iOS 16.1, *) { await endLiveActivity(phase: .done) }
                #endif
            case .failed(let message):
                state = .failed(message)
                #if os(iOS)
                if #available(iOS 16.1, *) { await endLiveActivity(phase: .failed) }
                #endif
            case .cancelled:
                state = .idle
                #if os(iOS)
                if #available(iOS 16.1, *) { await endLiveActivity(phase: .failed) }
                #endif
            }
        }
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
        guard !state.isActive, activePlaylistJob == nil else { return }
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
        guard !state.isActive, activePlaylistJob == nil,
            let job = PlaylistDownloadPlanner.makeJob(
                playlistId: playlistId, title: title, mode: mode, videos: videos)
        else { return }
        var byId: [String: Video] = [:]
        for video in videos where byId[video.id] == nil { byId[video.id] = video }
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
        }
    }

    /// Cancels only the in-flight video. In a playlist download the item is
    /// recorded as cancelled and the next item starts; for a single
    /// download this is equivalent to `reset()`.
    public func cancelCurrentVideo() {
        if let currentItemTask {
            currentItemTask.cancel()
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

    public func reset() {
        currentItemTask?.cancel()
        currentItemTask = nil
        downloadTask?.cancel()
        downloadTask = nil
        activePlaylistJob = nil
        currentVideoId = nil
        currentVideoTitle = nil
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

            if let (tempURL, captionTracks) = await tryDirectDownload(videoId: video.id) {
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
            guard let videoURL = androidInfo.bestAdaptiveVideoURL,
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
        registerDownload(request: request, sourceFileURL: sourceFileURL, subtitle: subtitle)
        return .done
    }

    /// Audio-only item: the adaptive audio/mp4 track, stored in the
    /// DownloadStore as `.m4a`. Deliberately no Photos save (an audio-only
    /// file is not a Photos video asset, and Photos permission must not
    /// gate an audio download) and no subtitle sidecar (captions describe
    /// the absent video track).
    private func performAudioOnlyItem(_ request: DownloadRequest) async -> ItemOutcome {
        let video = request.video
        guard let (tempURL, _) = await tryAudioOnlyDownload(videoId: video.id) else {
            return .failed("No audio-only stream available for this video")
        }
        registerDownload(request: request, sourceFileURL: tempURL, subtitle: nil)
        try? FileManager.default.removeItem(at: tempURL)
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
                playlistId: job.playlistId,
                playlistTitle: job.title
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
        if Task.isCancelled {
            state = .idle
            #if os(iOS)
            if #available(iOS 16.1, *) { await endLiveActivity(phase: .failed) }
            #endif
        } else if finishedJob?.completedVideoIds.isEmpty == true {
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
    private func tryDirectDownload(videoId: String) async -> (tempURL: URL, captionTracks: [CaptionTrack])? {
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
            guard let muxedURL = info.bestMuxedDownloadURL else {
                downloadLog.notice("[download] \(label) — no muxed MP4, trying next")
                continue
            }
            downloadLog.notice("[download] \(label) ✅ muxed URL found, downloading")
            state = .downloading(progress: 0)
            #if os(iOS)
            if #available(iOS 16.1, *) { await updateLiveActivity(phase: .downloading, progress: 0) }
            #endif
            if let tempURL = try? await downloadToTemp(url: muxedURL, videoId: videoId, userAgent: clientUA) {
                let size = (try? FileManager.default.attributesOfItem(atPath: tempURL.path)[.size] as? Int) ?? 0
                downloadLog.notice("[download] \(label) download complete bytes=\(size)")
                guard size > 0 else {
                    downloadLog.notice("[download] \(label) — 0 bytes, YouTube rejected URL, trying next")
                    try? FileManager.default.removeItem(at: tempURL)
                    continue
                }
                return (tempURL: tempURL, captionTracks: info.captionTracks)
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
    private func tryAudioOnlyDownload(videoId: String) async -> (tempURL: URL, captionTracks: [CaptionTrack])? {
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
            if let tempURL = try? await downloadToTemp(
                url: audioURL, videoId: videoId, userAgent: clientUA, fileExtension: "m4a")
            {
                let size = (try? FileManager.default.attributesOfItem(atPath: tempURL.path)[.size] as? Int) ?? 0
                downloadLog.notice("[download] audio-only \(label) download complete bytes=\(size)")
                guard size > 0 else {
                    downloadLog.notice("[download] audio-only \(label) — 0 bytes, trying next")
                    try? FileManager.default.removeItem(at: tempURL)
                    continue
                }
                return (tempURL: tempURL, captionTracks: info.captionTracks)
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
        let store = DownloadStore.shared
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
        downloadLog.notice("[download] registered in DownloadStore \(video.id)")
    }

    private func downloadToTemp(
        url: URL, videoId: String, userAgent: String = InnerTubeClients.iOS.userAgent,
        fileExtension: String = "mp4"
    ) async throws -> URL {
        let req = VideoDownloadService.cdnRequest(for: url, userAgent: userAgent)
        let (tempURL, response) = try await VideoDownloadService.cdnSession.download(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let size = (try? FileManager.default.attributesOfItem(atPath: tempURL.path)[.size] as? Int) ?? 0
        downloadLog.notice("[download] downloadToTemp status=\(status) bytes=\(size)")
        let destURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(videoId).\(fileExtension)")
        try? FileManager.default.removeItem(at: destURL)
        try FileManager.default.moveItem(at: tempURL, to: destURL)
        return destURL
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
}
#endif  // ENABLE_DOWNLOADS
