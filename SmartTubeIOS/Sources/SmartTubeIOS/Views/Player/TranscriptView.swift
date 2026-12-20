import SmartTubeIOSCore
import SwiftUI

#if os(macOS)
import AppKit
#endif

// MARK: - TranscriptView (V2)
//
// Searchable transcript sheet for the TOS watch page. Segments come from
// `InnerTubeAPI.fetchTranscript(videoId:preferredLanguage:)` (timedtext json3);
// tapping a line seeks the TOS player and moves the local highlight. Errors
// stay inside the sheet — playback is never interrupted. A loaded transcript
// can be copied as plain text or exported as `.srt` (see CaptionExport).
//
// Accessibility identifiers below are literals pending central registration in
// `AccessibilityID` (integrator pass), like other V2 additions.

struct TranscriptView: View {
    /// SF Symbol for the Transcript button; single literal definition so the
    /// central `AppSymbol` registration has exactly one place to move.
    static let transcriptSymbol = "text.quote"

    let videoId: String
    let api: InnerTubeAPI
    let preferredLanguage: String?
    let onSeek: @MainActor (Double) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var appTheme

    @State private var searchText = ""
    /// Local playhead: seeded from the player's position at presentation and
    /// updated on tap-to-seek, so the active-line highlight follows seeks made
    /// inside the sheet. It does not track playback while the sheet is open.
    @State private var playhead: Double
    @State private var loadState: LoadState = .loading
    /// Temp `.srt` file prepared on load for the share sheet; nil hides
    /// the Export button (write failure, or nothing survived cleaning).
    @State private var srtFileURL: URL?
    /// Set once the transcript is on the pasteboard; swaps the Copy
    /// button's label to "Copied" until the next load.
    @State private var didCopyTranscript = false

    private enum LoadState {
        case loading
        case loaded(VideoTranscript)
        case empty
        case failed(String)
    }

    init(
        videoId: String,
        api: InnerTubeAPI,
        preferredLanguage: String?,
        initialPosition: Double,
        onSeek: @escaping @MainActor (Double) -> Void
    ) {
        self.videoId = videoId
        self.api = api
        self.preferredLanguage = preferredLanguage
        self.onSeek = onSeek
        _playhead = State(initialValue: initialPosition)
    }

    // MARK: - Pure helpers (tested)

    /// Case-insensitive substring filter over segment text; a blank query
    /// returns every segment in order.
    nonisolated static func filteredSegments(_ segments: [TranscriptSegment], query: String) -> [TranscriptSegment] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return segments }
        return segments.filter { $0.text.lowercased().contains(needle) }
    }

    /// Formats seconds as `m:ss` or `h:mm:ss` for row timestamps.
    nonisolated static func timestampText(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    // MARK: - Body

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            content
        }
        .padding()
        .task { await load() }
        .accessibilityIdentifier(AccessibilityID.Transcript.sheet)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Transcript")
                    .font(DesignTokens.Typography.headline)
                if case .loaded(let transcript) = loadState {
                    Text("\(transcript.track.name) \u{00B7} \(transcript.segments.count) lines")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Button("Done", role: .cancel) { dismiss() }
                .font(DesignTokens.Typography.subheadlineSemibold)
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .accessibilityLabel(Text("Done"))
                .accessibilityIdentifier(AccessibilityID.Transcript.doneButton)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch loadState {
        case .loading:
            LoadingStateView(title: "Loading transcript…", accessibilityID: AccessibilityID.Transcript.loading)
        case .failed(let message):
            LoadStateView(
                title: "Couldn't load transcript",
                systemImage: AppSymbol.warning,
                message: message,
                tone: .error,
                onRetry: { Task { await load() } },
                accessibilityID: AccessibilityID.Transcript.error)
        case .empty:
            LoadStateView(
                title: "No transcript available",
                systemImage: AppSymbol.questionCircle,
                message: "This video doesn't have captions that can be shown as a transcript.",
                tone: .neutral,
                accessibilityID: AccessibilityID.Transcript.empty)
        case .loaded(let transcript):
            transcriptList(transcript)
        }
    }

    private func transcriptList(_ transcript: VideoTranscript) -> some View {
        let filtered = Self.filteredSegments(transcript.segments, query: searchText)
        let activeId = TranscriptSegment.segment(at: playhead, in: transcript.segments)?.id
        return VStack(alignment: .leading, spacing: 10) {
            #if !os(tvOS)
            exportControls(transcript)
            #endif
            searchField
            if filtered.isEmpty {
                Text("No matching lines")
                    .font(DesignTokens.Typography.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .accessibilityIdentifier(AccessibilityID.Transcript.searchEmpty)
            } else {
                List(filtered) { segment in
                    row(segment, isActive: segment.id == activeId)
                }
                .listStyle(.plain)
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: AppSymbol.search)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search transcript", text: $searchText)
                .accessibilityLabel(Text("Search transcript"))
                .accessibilityIdentifier(AccessibilityID.Transcript.searchField)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: AppSymbol.xmark)
                }
                .buttonStyle(.plain)
                .frame(width: DesignTokens.Layout.minTapTarget, height: DesignTokens.Layout.minTapTarget)
                .accessibilityLabel(Text("Clear search"))
                .accessibilityIdentifier(AccessibilityID.Transcript.clearSearchButton)
            }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: DesignTokens.Layout.minTapTarget)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(DesignTokens.Surface.border(opacity: 0.12), lineWidth: 0.8)
        )
    }

    private func row(_ segment: TranscriptSegment, isActive: Bool) -> some View {
        Button {
            playhead = segment.start
            onSeek(segment.start)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Text(Self.timestampText(segment.start))
                    .font(DesignTokens.Typography.caption.monospacedDigit())
                    .foregroundStyle(isActive ? appTheme.brandAccent : Color.secondary)
                    .frame(width: 56, alignment: .leading)
                Text(segment.text)
                    .font(
                        isActive
                            ? DesignTokens.Typography.subheadlineSemibold : DesignTokens.Typography.subheadline
                    )
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(isActive ? appTheme.brandAccent.opacity(0.14) : Color.clear)
        .accessibilityLabel(Text("\(Self.timestampText(segment.start)), \(segment.text)"))
        .accessibilityHint(Text("Seek to this point in the video"))
        .accessibilityIdentifier(AccessibilityID.Transcript.row(segment.id))
    }

    // MARK: - Export (W17)
    //
    // Copy puts the plain-text transcript on the pasteboard; Export .srt
    // shares the temp file prepared in `load()`. Both export the full
    // transcript (the search filter only affects the list). They exist
    // only for a loaded, non-empty transcript — `transcriptList` is only
    // built for `.loaded`, so loading/empty/failed states show no
    // buttons — and only where the platform has a pasteboard/share
    // sheet (tvOS has neither, like LibraryView's export controls).
    // Accessibility identifiers below are literals pending central
    // registration in `AccessibilityID` (integrator pass).

    #if !os(tvOS)
    private func exportControls(_ transcript: VideoTranscript) -> some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Button {
                copyTranscript(transcript)
            } label: {
                Label(
                    didCopyTranscript ? "Copied" : "Copy Transcript",
                    systemImage: didCopyTranscript ? AppSymbol.checkmark : AppSymbol.copyDoc
                )
                .font(DesignTokens.Typography.subheadlineSemibold)
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.bordered)
            .accessibilityLabel(Text("Copy Transcript"))
            // swiftlint:disable:next raw_accessibility_identifier
            .accessibilityIdentifier("transcript.copyButton")

            if let srtFileURL {
                ShareLink(item: srtFileURL) {
                    Label("Export .srt", systemImage: AppSymbol.share)
                        .font(DesignTokens.Typography.subheadlineSemibold)
                        .frame(minHeight: DesignTokens.Layout.minTapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(Text("Export .srt"))
                // swiftlint:disable:next raw_accessibility_identifier
                .accessibilityIdentifier("transcript.exportSRTButton")
            }
            Spacer(minLength: 0)
        }
    }

    private func copyTranscript(_ transcript: VideoTranscript) {
        let text = CaptionExport.plainText(segments: transcript.segments)
        guard !text.isEmpty else { return }
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
        didCopyTranscript = true
    }

    /// Writes the SRT export to a temp file for ShareLink, mirroring the
    /// subscription export in LibraryView. A failed write (or an export
    /// that cleans down to nothing) leaves `srtFileURL` nil, hiding the
    /// Export button instead of sharing an absent file.
    private func prepareSRTFile(for transcript: VideoTranscript) {
        let srt = CaptionExport.srt(segments: transcript.segments)
        guard !srt.isEmpty else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(CaptionExport.fileName(videoId: videoId))
        do {
            try srt.write(to: url, atomically: true, encoding: .utf8)
            srtFileURL = url
        } catch {
            srtFileURL = nil
        }
    }
    #endif

    // MARK: - Loading

    private func load() async {
        loadState = .loading
        srtFileURL = nil
        didCopyTranscript = false
        do {
            let result = try await api.fetchTranscript(
                videoId: videoId, preferredLanguage: preferredLanguage)
            guard !Task.isCancelled else { return }
            if let result, !result.segments.isEmpty {
                loadState = .loaded(result)
                #if !os(tvOS)
                prepareSRTFile(for: result)
                #endif
            } else {
                loadState = .empty
            }
        } catch is CancellationError {
            // Sheet went away mid-fetch; nothing to surface.
        } catch {
            guard !Task.isCancelled else { return }
            loadState = .failed(error.localizedDescription)
        }
    }
}
