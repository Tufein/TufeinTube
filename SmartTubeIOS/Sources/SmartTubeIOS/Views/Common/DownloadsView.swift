// Downloading is compiled out (App Store guideline 5.2.3). Define ENABLE_DOWNLOADS to build it.
#if ENABLE_DOWNLOADS
import SmartTubeIOSCore
import SwiftUI

// MARK: - DownloadsView

/// Shows videos that have been downloaded to the device via VideoDownloadService.
/// Each row displays the thumbnail, title, channel, duration, file size, and
/// download date, plus an audio-only badge, a subtitle badge (when a `.vtt`
/// sidecar was saved) and the source playlist name when applicable. While a
/// download is active, a section at the top shows its progress — for a
/// playlist download, the aggregate group header with per-video cancel and
/// cancel-all. Tapping a row plays the video from the local file (no network
/// required). Swipe-to-delete removes the media file, its subtitle sidecar,
/// and the DownloadStore record.
///
/// Most accessibility identifiers in this file are string literals on purpose
/// (pre-existing convention, baseline-covered); the W15 queue identifiers are
/// centralised in `AccessibilityID.Downloads` by the integrator.

struct DownloadsView: View {
    // Large decorative glyph: no Typography role above title2, so it stays
    // @ScaledMetric (Dynamic Type-scaled, look unchanged).
    @ScaledMetric(relativeTo: .largeTitle) private var emptyStateIconSize: CGFloat = 52
    @Environment(DownloadStore.self) private var downloadStore
    @Environment(VideoDownloadService.self) private var downloadService

    #if os(iOS)
    @Environment(PlayerStateStore.self) private var playerState
    #else
    @State private var selectedVideo: Video?
    #endif

    @State private var deleteConfirmationVideoId: String?

    var body: some View {
        #if os(iOS)
        iOSBody
        #else
        tvOSBody
        #endif
    }

    #if os(iOS)
    private var iOSBody: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Downloads")
                    .font(DesignTokens.Typography.headline)
                Spacer()
            }
            .padding(.horizontal)
            .padding(.vertical, 12)

            // An active download keeps the list visible even before the
            // first item lands in the store, so its progress/cancel
            // controls are reachable during a playlist download.
            if downloadStore.entries.isEmpty && !downloadService.state.isActive
                && downloadService.activePlaylistJob == nil && downloadService.queueItems.isEmpty
                && downloadService.lastPlaylistSkippedCount == 0
            {
                emptyState
            } else {
                List {
                    activeDownloadSection
                    queueSection

                    ForEach(downloadStore.entries.sorted { $0.downloadedAt > $1.downloadedAt }) { entry in
                        DownloadedVideoRow(entry: entry)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                playerState.play(video: entry.video)
                            }
                            .accessibilityIdentifier("downloads.videoRow.\(entry.videoId)")
                    }
                    .onDelete { indexSet in
                        let sorted = downloadStore.entries.sorted { $0.downloadedAt > $1.downloadedAt }
                        for idx in indexSet {
                            deleteConfirmationVideoId = sorted[idx].videoId
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .alert(
            "Delete Download",
            isPresented: Binding(
                get: { deleteConfirmationVideoId != nil },
                set: { if !$0 { deleteConfirmationVideoId = nil } }
            )
        ) {
            Button("Delete", role: .destructive) {
                if let vid = deleteConfirmationVideoId {
                    downloadStore.remove(videoId: vid)
                }
                deleteConfirmationVideoId = nil
            }
            Button("Cancel", role: .cancel) {
                deleteConfirmationVideoId = nil
            }
        } message: {
            Text("This video will be removed from your device. You can re-download it from the player.")
        }
    }

    /// Live download progress at the top of the list: aggregate playlist
    /// group header (count, overall progress, cancel current video,
    /// cancel whole playlist) during a playlist download, or a single
    /// active download with its own cancel. Renders nothing when idle.
    @ViewBuilder
    private var activeDownloadSection: some View {
        if let job = downloadService.activePlaylistJob {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label(job.title ?? "Playlist", systemImage: AppSymbol.stackLayers)
                        .font(DesignTokens.Typography.subheadline)
                        .lineLimit(1)
                    Text("\(job.finishedCount) of \(job.totalCount) downloaded")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                    if job.skippedCount > 0 {
                        // i18n: new literal (archive-skip tally) — catalog
                        // entry to be added by the integrator.
                        Text("\(job.skippedCount) already downloaded", bundle: .module)
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                    ProgressView(value: downloadService.playlistOverallProgress)
                        .accessibilityIdentifier("downloads.playlist.progress")
                    if !job.pendingVideoIds.isEmpty {
                        HStack {
                            Text(
                                downloadService.currentVideoTitle.map { "Downloading: \($0)" }
                                    ?? "Downloading…"
                            )
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            Spacer()
                            Button("Cancel video", role: .destructive) {
                                downloadService.cancelCurrentVideo()
                            }
                            .font(DesignTokens.Typography.caption)
                            .accessibilityIdentifier("downloads.playlist.cancelCurrent")
                        }
                        Button("Cancel playlist", role: .destructive) {
                            downloadService.cancelActivePlaylist()
                        }
                        .font(DesignTokens.Typography.caption)
                        .accessibilityIdentifier("downloads.playlist.cancelAll")
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("downloads.playlistHeader")
            } header: {
                Text("Downloading playlist")
            }
        } else if downloadService.state.isActive {
            Section {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(downloadService.currentVideoTitle ?? "Downloading…")
                            .font(DesignTokens.Typography.subheadline)
                            .lineLimit(1)
                        Text(activePhaseDescription)
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let videoId = downloadService.currentVideoId {
                        Button("Pause") {
                            downloadService.pauseDownload(videoId: videoId)
                        }
                        .font(DesignTokens.Typography.caption)
                        .accessibilityIdentifier(AccessibilityID.Downloads.pauseCurrent)
                    }
                    Button("Cancel", role: .destructive) {
                        downloadService.cancelCurrentVideo()
                    }
                    .font(DesignTokens.Typography.caption)
                    .accessibilityIdentifier("downloads.cancelCurrent")
                }
                .accessibilityIdentifier("downloads.activeDownload")
            } header: {
                Text("Downloading")
            }
        } else if downloadService.lastPlaylistSkippedCount > 0 {
            // Finish summary of the last playlist run: the aggregate job is
            // gone, so the archive-skip tally is read from the service's
            // published count (kept until dismissed or superseded).
            Section {
                HStack(spacing: 12) {
                    Label(
                        // i18n: new literal (archive-skip tally) — catalog
                        // entry to be added by the integrator.
                        String(
                            localized: "\(downloadService.lastPlaylistSkippedCount) already downloaded",
                            bundle: .module),
                        systemImage: AppSymbol.checkmark
                    )
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(.secondary)
                    Spacer()
                    Button(String(localized: "Dismiss", bundle: .module)) {
                        downloadService.dismissPlaylistSkippedSummary()
                    }
                    .font(DesignTokens.Typography.caption)
                }
            } header: {
                Text("Download summary", bundle: .module)
            }
        }
    }

    /// W15 per-download queue rows: every queued/active/paused/failed item
    /// with the controls its state allows (pause/resume/retry/cancel).
    /// Paused rows state honestly whether resume continues via HTTP Range
    /// or restarts from byte 0, mirroring `DownloadResumePolicy` — no fake
    /// pause: items whose path kept no partial bytes (e.g. adaptive merge)
    /// are labelled as restarting.
    @ViewBuilder
    private var queueSection: some View {
        if !downloadService.queueItems.isEmpty {
            Section {
                ForEach(downloadService.queueItems) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(item.title)
                                .font(DesignTokens.Typography.subheadline)
                                .lineLimit(1)
                            Spacer()
                            Text(queueStatusText(item))
                                .font(DesignTokens.Typography.caption)
                                .foregroundStyle(.secondary)
                        }
                        if case .active(let progress) = item.status {
                            ProgressView(value: progress)
                        }
                        if let note = queueNote(item) {
                            Text(note)
                                .font(DesignTokens.Typography.caption2)
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 16) {
                            queueButtons(item)
                        }
                    }
                    .accessibilityIdentifier(AccessibilityID.Downloads.queueRow(item.videoId))
                }
            } header: {
                Text("Download queue")
            }
        }
    }

    private func queueStatusText(_ item: VideoDownloadService.QueueItemSnapshot) -> String {
        switch item.status {
        case .queued: return "Waiting"
        case .active(let progress): return "Downloading… \(Int(progress * 100))%"
        case .paused: return "Paused"
        case .failed: return "Failed"
        }
    }

    private func queueNote(_ item: VideoDownloadService.QueueItemSnapshot) -> String? {
        switch item.status {
        case .paused:
            let size = queuePartialSizeDescription(item.partialBytes)
            if item.partialBytes > 0, item.supportsRangeResume {
                return "Paused · \(size) downloaded — resume continues."
            }
            return "Paused · \(size) downloaded — resume restarts from the beginning."
        case .failed(let message):
            return message
        case .queued, .active:
            return nil
        }
    }

    private func queuePartialSizeDescription(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_000_000
        return String(format: "%.0f MB", mb)
    }

    @ViewBuilder
    private func queueButtons(_ item: VideoDownloadService.QueueItemSnapshot) -> some View {
        switch item.status {
        case .active:
            Button("Pause") {
                downloadService.pauseDownload(videoId: item.videoId)
            }
            .font(DesignTokens.Typography.caption)
            .accessibilityIdentifier(AccessibilityID.Downloads.queuePause(item.videoId))
            Button("Cancel", role: .destructive) {
                downloadService.cancelDownload(videoId: item.videoId)
            }
            .font(DesignTokens.Typography.caption)
            .accessibilityIdentifier(AccessibilityID.Downloads.queueCancel(item.videoId))
        case .queued:
            Button("Cancel", role: .destructive) {
                downloadService.cancelDownload(videoId: item.videoId)
            }
            .font(DesignTokens.Typography.caption)
            .accessibilityIdentifier(AccessibilityID.Downloads.queueCancel(item.videoId))
        case .paused:
            Button("Resume") {
                downloadService.resumeDownload(videoId: item.videoId)
            }
            .font(DesignTokens.Typography.caption)
            .accessibilityIdentifier(AccessibilityID.Downloads.queueResume(item.videoId))
            Button("Cancel", role: .destructive) {
                downloadService.cancelDownload(videoId: item.videoId)
            }
            .font(DesignTokens.Typography.caption)
            .accessibilityIdentifier(AccessibilityID.Downloads.queueCancel(item.videoId))
        case .failed:
            Button("Retry") {
                downloadService.retryDownload(videoId: item.videoId)
            }
            .font(DesignTokens.Typography.caption)
            .accessibilityIdentifier(AccessibilityID.Downloads.queueRetry(item.videoId))
            Button("Cancel", role: .destructive) {
                downloadService.cancelDownload(videoId: item.videoId)
            }
            .font(DesignTokens.Typography.caption)
            .accessibilityIdentifier(AccessibilityID.Downloads.queueCancel(item.videoId))
        }
    }

    private var activePhaseDescription: String {
        switch downloadService.state {
        case .fetching: return "Fetching stream…"
        case .downloading(let progress): return "Downloading… \(Int(progress * 100))%"
        case .saving: return "Saving…"
        case .idle, .done, .failed: return ""
        }
    }
    #else
    private var tvOSBody: some View {
        emptyState
    }
    #endif

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "arrow.down.to.line.circle")
                .font(.system(size: emptyStateIconSize))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("No Downloaded Videos")
                .font(DesignTokens.Typography.title)
                .foregroundStyle(.secondary)
            Text("Download a video from the player to watch it offline.")
                .font(DesignTokens.Typography.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("downloads.emptyState")
    }
}

// MARK: - DownloadedVideoRow

private struct DownloadedVideoRow: View {
    let entry: DownloadedVideo

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f
    }()

    private var fileSizeDescription: String {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: entry.fileURL.path),
            let bytes = attrs[.size] as? Int64
        else { return "" }
        let gb = Double(bytes) / 1_000_000_000
        if gb >= 1 { return String(format: "%.1f GB", gb) }
        let mb = Double(bytes) / 1_000_000
        return String(format: "%.0f MB", mb)
    }

    private var subtitleBadgeText: String {
        guard let code = entry.subtitleLanguageCode, !code.isEmpty else { return "Subtitles" }
        return "Subtitles · \(code.uppercased())"
    }

    private var durationDescription: String {
        guard entry.duration > 0 else { return "" }
        let mins = Int(entry.duration) / 60
        let secs = Int(entry.duration) % 60
        return String(format: "%d:%02d", mins, secs)
    }

    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: entry.thumbnailURL) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(contentMode: .fill)
                default:
                    Rectangle().foregroundStyle(.secondary.opacity(0.3))
                }
            }
            .frame(width: 100, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title)
                    .font(DesignTokens.Typography.subheadline)
                    .lineLimit(2)
                Text(entry.channelTitle)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    if !durationDescription.isEmpty {
                        Text(durationDescription)
                            .font(DesignTokens.Typography.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if !fileSizeDescription.isEmpty {
                        Text(fileSizeDescription)
                            .font(DesignTokens.Typography.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Text(Self.dateFormatter.string(from: entry.downloadedAt))
                        .font(DesignTokens.Typography.caption2)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    if entry.mode == .audioOnly {
                        Label(entry.mode.label, systemImage: AppSymbol.audioOnly)
                            .font(DesignTokens.Typography.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("downloads.audioBadge.\(entry.videoId)")
                    }
                    if entry.hasSubtitles {
                        Text(subtitleBadgeText)
                            .font(DesignTokens.Typography.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("downloads.subtitleBadge.\(entry.videoId)")
                    }
                    if let playlistTitle = entry.playlistTitle, !playlistTitle.isEmpty {
                        Text(playlistTitle)
                            .font(DesignTokens.Typography.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }
}
#endif  // ENABLE_DOWNLOADS
