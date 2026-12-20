// Downloading is compiled out (App Store guideline 5.2.3). Define ENABLE_DOWNLOADS to build it.
#if ENABLE_DOWNLOADS
import SmartTubeIOSCore
import SwiftUI

// MARK: - DownloadFormatPickerView (W17 per-download format choice)
//
// Sheet behind the card menu's "Download…" action, presented BEFORE any
// download starts. Rows come from
// `VideoDownloadService.fetchDownloadFormatOptions` (the same Web/Android
// player-info fetches the pipeline itself uses — see
// `DownloadFormatOptions` for how rows mirror today's selection order).
// Picking a video row calls the existing download entry with that
// height; picking audio-only calls it with `.audioOnly`. Cancelling
// dismisses without downloading. The card menu's instant "Download to
// Gallery" action is untouched and keeps its historic behavior.
//
// Accessibility identifiers below are literals on purpose, flagged for
// the integrator to register centrally in `AccessibilityID` (this file
// must not edit that registry).

struct DownloadFormatPickerView: View {
    let video: Video
    let downloadService: VideoDownloadService

    @Environment(\.dismiss) private var dismiss
    @State private var availability: DownloadFormatAvailability?
    @State private var isLoading = true

    private var videoOptions: [DownloadFormatOption] {
        availability?.options.filter { $0.height != nil } ?? []
    }

    private var audioOption: DownloadFormatOption? {
        availability?.options.first { $0.kind == .audioOnly }
    }

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView()
                } else if videoOptions.isEmpty && audioOption == nil {
                    ContentUnavailableView(
                        String(localized: "No Downloadable Formats", bundle: .module),
                        systemImage: AppSymbol.download,
                        description: Text(
                            String(
                                localized: "No downloadable stream is available for this video.",
                                bundle: .module))
                    )
                } else {
                    formatList
                }
            }
            .navigationTitle(String(localized: "Download Format", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel", bundle: .module)) { dismiss() }
                }
            }
        }
        // Literal flagged: integrator to register in AccessibilityID.
        .accessibilityIdentifier(AccessibilityID.DownloadFormat.picker)
        .task(id: video.id) {
            availability = await downloadService.fetchDownloadFormatOptions(videoId: video.id)
            isLoading = false
        }
    }

    private var formatList: some View {
        List {
            if !videoOptions.isEmpty {
                Section {
                    ForEach(videoOptions) { option in
                        optionRow(option)
                            // Literals flagged: integrator to register in AccessibilityID.
                            .accessibilityIdentifier(AccessibilityID.DownloadFormat.video(option.height ?? 0))
                    }
                } header: {
                    Text(String(localized: "Video", bundle: .module))
                } footer: {
                    subtitleFooter
                }
            }
            if let audioOption {
                Section {
                    optionRow(audioOption)
                        // Literal flagged: integrator to register in AccessibilityID.
                        .accessibilityIdentifier(AccessibilityID.DownloadFormat.audioOnly)
                } header: {
                    Text(String(localized: "Audio", bundle: .module))
                }
            }
        }
    }

    /// Existing subtitle behavior, stated honestly: video downloads save
    /// a best-effort `.vtt` sidecar when the resolved infos carry
    /// captions. Audio-only downloads never carry subtitles.
    @ViewBuilder
    private var subtitleFooter: some View {
        if availability?.hasSubtitleSidecar == true {
            Text(
                String(
                    localized: "A subtitle file will be saved alongside the video when available.",
                    bundle: .module))
        }
    }

    private func optionRow(_ option: DownloadFormatOption) -> some View {
        Button {
            select(option)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(optionTitle(option))
                    .font(DesignTokens.Typography.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                if let detail = optionDetail(option) {
                    Text(detail)
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(optionTitle(option)))
    }

    private func select(_ option: DownloadFormatOption) {
        switch option.kind {
        case .video(let height):
            downloadService.download(video: video, preferredHeight: height)
        case .audioOnly:
            downloadService.download(video: video, mode: .audioOnly)
        }
        dismiss()
    }

    private func optionTitle(_ option: DownloadFormatOption) -> String {
        switch option.kind {
        case .video(let height):
            return "\(height)p\(option.fps > 30 ? "\(option.fps)" : "")"
        case .audioOnly:
            return String(localized: "Audio Only", bundle: .module)
        }
    }

    /// Codec/mime/kind detail, plus the file size only when the format
    /// carries a known `contentLength` (see `DownloadFormatOption`).
    private func optionDetail(_ option: DownloadFormatOption) -> String? {
        var parts: [String] = []
        if !option.codecLabel.isEmpty {
            parts.append(option.codecLabel)
        }
        if option.mimeType.contains("mp4") {
            parts.append("MP4")
        } else if option.mimeType.contains("webm") {
            parts.append("WebM")
        }
        switch option.kind {
        case .video:
            parts.append(
                option.isMuxed
                    ? String(localized: "audio included", bundle: .module)
                    : String(localized: "audio track merged", bundle: .module))
        case .audioOnly:
            if let bitrate = option.bitrate, bitrate > 0 {
                parts.append("\(bitrate / 1000) kbps")
            }
        }
        if let contentLength = option.contentLength {
            parts.append(
                ByteCountFormatter.string(
                    fromByteCount: contentLength, countStyle: .file))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
#endif
