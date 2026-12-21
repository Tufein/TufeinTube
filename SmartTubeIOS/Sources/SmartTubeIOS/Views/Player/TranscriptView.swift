import SmartTubeIOSCore
import SwiftUI

#if os(macOS)
import AppKit
#endif

// MARK: - TranscriptView (V2)
//
// Searchable transcript sheet for the TOS watch page. Segments come from
// the timedtext `json3` fetch for the selected caption track; tapping a
// line seeks the TOS player and moves the local highlight. Errors stay
// inside the sheet — playback is never interrupted. A loaded transcript
// can be copied as plain text or exported as `.srt` (see CaptionExport).
//
// V5 language picker: the sheet first loads the video's caption tracks
// (`InnerTubeAPI.fetchPlayerInfo`), builds picker options exactly like the
// AVPlayer caption picker (`CaptionTranslation.pickerGroups` — native
// tracks plus auto-translated `tlang` variants, de-duplicated against the
// native languages), and defaults to the preferred caption language when
// set, otherwise the device language. Switching language re-fetches and
// reparses that variant's timedtext segments. Copy/export always operate
// on the currently loaded transcript, i.e. the current language's events.
//
// W18 persistence: an explicit picker choice is stored in
// `AppSettings.transcriptLanguageCode` (session-only no longer). On the
// next presentation the stored code wins when it resolves to an available
// option (exact, then base-language match, `tlang` variants included);
// otherwise the V5 rules above apply unchanged. The picker's "Follow
// preferred/device" option clears the stored code back to `nil`, and a
// code no track on the current video matches is left stored (the next
// video may offer it) — reset lives in the menu only, so no new Settings
// row is needed for this free-form per-user preference.
//
// Accessibility identifiers flagged as literals below are pending central
// registration in `AccessibilityID` (integrator pass), like the other
// V2/V5 additions in this file.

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
    /// Reads/writes `settings.transcriptLanguageCode` (W18); the sheet is
    /// presented from `TOSWatchPageView` inside the app environment where
    /// `SettingsStore` is already injected.
    @Environment(SettingsStore.self) private var store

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
    /// Picker options built from the video's caption tracks (native plus
    /// auto-translated `tlang` variants); nil until the player info loads.
    @State private var pickerGroups: CaptionPickerGroups?
    /// The id of the selected picker option, nil until the default is
    /// picked on load (see the file header for the W18 persistence rules;
    /// an explicit selection also writes `transcriptLanguageCode`).
    @State private var selectedTrackID: String?
    /// Monotonic load counter: only the latest fetch may publish state, so
    /// a slow fetch for a previously selected language cannot overwrite a
    /// newer language's transcript.
    @State private var loadGeneration = 0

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

    /// The currently selected picker option, if a default/choice exists.
    /// (`Self.allOptions` lives in the language-options extension below.)
    private var selectedTrack: CaptionTrack? {
        guard let pickerGroups, let selectedTrackID else { return nil }
        return Self.allOptions(in: pickerGroups).first { $0.id == selectedTrackID }
    }

    // MARK: - Body

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            languagePicker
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

    // MARK: - Language picker (V5)

    /// Menu over the picker options (native tracks first, then the
    /// auto-translated variants whose names carry the "(translated)"
    /// suffix) — the same grouping and checkmark treatment as the AVPlayer
    /// caption picker. Hidden until the tracks load and when there is only
    /// one option, so it never offers a choice that changes nothing. The
    /// leading "Follow preferred/device" option clears the persisted
    /// `transcriptLanguageCode` (W18) and reloads the V5 default; an
    /// explicit track choice persists its code instead (see the file
    /// header). Accessibility identifiers below are literals pending
    /// central registration in `AccessibilityID` (integrator pass).
    @ViewBuilder
    private var languagePicker: some View {
        if let pickerGroups, Self.allOptions(in: pickerGroups).count > 1 {
            HStack(spacing: 0) {
                Menu {
                    followPreferredOption
                    Divider()
                    ForEach(pickerGroups.native) { track in
                        languageOption(track)
                    }
                    ForEach(pickerGroups.translated) { track in
                        languageOption(track)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(selectedTrack?.name ?? "Transcript language")
                            .font(DesignTokens.Typography.subheadlineSemibold)
                            .lineLimit(1)
                        Image(systemName: AppSymbol.chevronDown)
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: DesignTokens.Layout.minTapTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(Text("Transcript language"))
                .accessibilityValue(Text(selectedTrack?.name ?? ""))
                .accessibilityIdentifier(AccessibilityID.Transcript.languagePicker)
                Spacer(minLength: 0)
            }
        }
    }

    /// Reset-to-default menu entry (W18): clears the persisted transcript
    /// language so the V5 rules (preferred caption language, then device
    /// language) drive the next presentation again. Checkmarked exactly
    /// while nothing is stored. The identifier is a literal pending
    /// central registration in `AccessibilityID` (integrator pass), in the
    /// established `transcript.<name>` form.
    private var followPreferredOption: some View {
        let followsDefault = store.settings.transcriptLanguageCode == nil
        return Button {
            followPreferredLanguage()
        } label: {
            if followsDefault {
                Label("Follow preferred/device", systemImage: AppSymbol.checkmark)
            } else {
                Text("Follow preferred/device")
            }
        }
        .accessibilityValue(followsDefault ? Text("Selected") : Text(""))
        .accessibilityIdentifier(AccessibilityID.Transcript.followPreferredOption)
    }

    private func languageOption(_ track: CaptionTrack) -> some View {
        let isSelected = track.id == selectedTrackID
        return Button {
            selectLanguage(track)
        } label: {
            if isSelected {
                Label(track.name, systemImage: AppSymbol.checkmark)
            } else {
                Text(track.name)
            }
        }
        .accessibilityValue(isSelected ? Text("Selected") : Text(""))
        .accessibilityIdentifier(AccessibilityID.Transcript.languageOption(track.id))
    }

    /// Switches the transcript language and persists the choice (W18):
    /// the track's `languageCode` (a `tlang` variant's target language for
    /// translated options) becomes `transcriptLanguageCode`, written on
    /// select through `SettingsStore`'s normal save path.
    private func selectLanguage(_ track: CaptionTrack) {
        // Persist even when the picked option is already showing (e.g. the
        // V5 default was accepted explicitly): choosing it pins it. Only the
        // reload is skipped in that case.
        store.settings.transcriptLanguageCode = AppSettings.normalizedTranscriptLanguageCode(
            track.languageCode)
        guard track.id != selectedTrackID else { return }
        switchLanguage(to: track)
    }

    /// Clears the persisted transcript language (W18) and reloads the V5
    /// default track for the already-loaded options. When the sheet is
    /// already showing that default (e.g. the stored code matched nothing
    /// on this video), only the stored value changes — no reload.
    private func followPreferredLanguage() {
        store.settings.transcriptLanguageCode = nil
        guard let pickerGroups,
            let track = Self.defaultTranscriptTrack(
                in: pickerGroups,
                preferredLanguage: preferredLanguage,
                devicePreferredLanguages: Locale.preferredLanguages)
        else { return }
        guard track.id != selectedTrackID else { return }
        switchLanguage(to: track)
    }

    /// Applies a language switch: resets the search text and the
    /// copy/export state like a fresh load, then re-fetches and reparses
    /// the chosen variant's segments. The playhead position is kept — it
    /// indexes the same video, and the segment text is all that changes.
    private func switchLanguage(to track: CaptionTrack) {
        selectedTrackID = track.id
        searchText = ""
        srtFileURL = nil
        didCopyTranscript = false
        Task { await loadTranscript(for: track) }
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
                onRetry: { Task { await retryLoad() } },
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
                // A new language is a new transcript: recreating the list
                // resets its scroll position to the top.
                .id(transcript.track.id)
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
    // shares the temp file prepared in `loadTranscript(for:)`. Both export the full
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
            .accessibilityIdentifier(AccessibilityID.Transcript.copyButton)

            if let srtFileURL {
                ShareLink(item: srtFileURL) {
                    Label("Export .srt", systemImage: AppSymbol.share)
                        .font(DesignTokens.Typography.subheadlineSemibold)
                        .frame(minHeight: DesignTokens.Layout.minTapTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(Text("Export .srt"))
                .accessibilityIdentifier(AccessibilityID.Transcript.exportSRTButton)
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

    /// Retries the current language's segment fetch when one is selected
    /// (keeping the user's picker choice); only a failure before any track
    /// was picked (e.g. the player fetch itself) repeats the full load.
    private func retryLoad() async {
        if let selectedTrack {
            await loadTranscript(for: selectedTrack)
        } else {
            await load()
        }
    }

    /// Initial load: resolves the video's caption tracks from the player
    /// response (the same source `fetchTranscript(videoId:)` used), builds
    /// the picker options, picks the default track, then fetches that
    /// track's segments. A video with no caption tracks at all is `.empty`
    /// with no picker; a track whose segments come back empty is `.empty`
    /// but keeps the picker so another language can be tried.
    private func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        loadState = .loading
        searchText = ""
        srtFileURL = nil
        didCopyTranscript = false
        pickerGroups = nil
        selectedTrackID = nil
        do {
            let info = try await api.fetchPlayerInfo(videoId: videoId)
            guard !Task.isCancelled, generation == loadGeneration else { return }
            // W18: the stored transcript language seeds the picker options
            // (so its tlang variant is offered) and wins the default
            // resolution when it matches an available option; with nothing
            // stored this is exactly the V5 behaviour. Loading never
            // writes the setting — only an explicit picker choice does.
            let storedLanguageCode = store.settings.transcriptLanguageCode
            let groups = Self.transcriptPickerGroups(
                from: info.captionTracks,
                preferredLanguage: preferredLanguage,
                devicePreferredLanguages: Locale.preferredLanguages,
                storedLanguageCode: storedLanguageCode)
            pickerGroups = groups
            guard
                let track = Self.defaultTranscriptTrack(
                    in: groups,
                    preferredLanguage: preferredLanguage,
                    devicePreferredLanguages: Locale.preferredLanguages,
                    storedLanguageCode: storedLanguageCode)
            else {
                loadState = .empty
                return
            }
            selectedTrackID = track.id
            await loadTranscript(for: track)
        } catch is CancellationError {
            // Sheet went away mid-fetch; nothing to surface.
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            loadState = .failed(error.localizedDescription)
        }
    }

    /// Fetches and parses one track's timedtext `json3` segments (the
    /// existing `fetchTranscript(for:)` path; a translated variant's
    /// `tlang` rides along in its baseURL and survives the `fmt=json3`
    /// rewrite). Resets the copy/export state for the new language;
    /// export/copy therefore always act on this loaded transcript.
    /// Results from superseded fetches are dropped via `loadGeneration`.
    private func loadTranscript(for track: CaptionTrack) async {
        loadGeneration += 1
        let generation = loadGeneration
        loadState = .loading
        srtFileURL = nil
        didCopyTranscript = false
        do {
            let segments = try await api.fetchTranscript(for: track)
            guard !Task.isCancelled, generation == loadGeneration else { return }
            if !segments.isEmpty {
                let result = VideoTranscript(track: track, segments: segments)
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
            guard !Task.isCancelled, generation == loadGeneration else { return }
            loadState = .failed(error.localizedDescription)
        }
    }
}

// MARK: - Language options (V5, pure)

extension TranscriptView {

    /// Ordered language hints for building transcript picker options: the
    /// stored transcript language (`AppSettings.transcriptLanguageCode`,
    /// W18) first when set — so its `tlang` variant is offered even when
    /// it is neither the preferred caption language nor a device language —
    /// then the preferred caption language (the `preferredLanguage` passed
    /// in from `AppSettings.preferredCaptionLanguage`, read-only here),
    /// then the device languages. With nothing stored this is exactly the
    /// V5 ordering. `CaptionTranslation.targetLanguages` de-duplicates by
    /// base language and caps the preferred prefix, so prepending cannot
    /// duplicate a device language that matches an earlier entry.
    nonisolated static func effectivePreferredLanguages(
        preferredLanguage: String?,
        devicePreferredLanguages: [String],
        storedLanguageCode: String? = nil
    ) -> [String] {
        var result: [String] = []
        if let stored = AppSettings.normalizedTranscriptLanguageCode(storedLanguageCode) {
            result.append(stored)
        }
        let preferred = preferredLanguage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !preferred.isEmpty { result.append(preferred) }
        return result + devicePreferredLanguages
    }

    /// Picker options for a video's caption tracks, built exactly like the
    /// AVPlayer caption picker: `CaptionTranslation.pickerGroups` over the
    /// native tracks (language code + name, in server order), deriving
    /// auto-translated `tlang` variants from a single base track toward the
    /// effective languages (stored transcript language first when set,
    /// then the preferred caption language, then the device languages).
    /// No target is offered for a language already available natively.
    nonisolated static func transcriptPickerGroups(
        from tracks: [CaptionTrack],
        preferredLanguage: String?,
        devicePreferredLanguages: [String],
        storedLanguageCode: String? = nil,
        locale: Locale = .current
    ) -> CaptionPickerGroups {
        CaptionTranslation.pickerGroups(
            from: tracks,
            preferredLanguages: effectivePreferredLanguages(
                preferredLanguage: preferredLanguage,
                devicePreferredLanguages: devicePreferredLanguages,
                storedLanguageCode: storedLanguageCode),
            locale: locale)
    }

    /// Every picker option in presentation order: native tracks first,
    /// then the auto-translated variants.
    nonisolated static func allOptions(in groups: CaptionPickerGroups) -> [CaptionTrack] {
        groups.native + groups.translated
    }

    /// The option a stored transcript language code resolves to (W18),
    /// or `nil` when it resolves to nothing: exact case-insensitive match
    /// over *all* options (native tracks and `tlang` variants alike, whose
    /// `languageCode` is their target), then base-language match in either
    /// direction (`en` ↔ `en-US`). Unlike `selectTranscriptTrack` there is
    /// deliberately no first-track fallback here — an unresolved stored
    /// code must degrade to the V5 defaulting rules, not silently pick
    /// whatever happens to be first. A nil/blank stored code resolves to
    /// nothing.
    nonisolated static func storedTranscriptTrack(
        in groups: CaptionPickerGroups,
        storedLanguageCode: String?
    ) -> CaptionTrack? {
        let stored = AppSettings.normalizedTranscriptLanguageCode(storedLanguageCode) ?? ""
        guard !stored.isEmpty else { return nil }
        let options = allOptions(in: groups)
        if let exact = options.first(where: {
            $0.languageCode.caseInsensitiveCompare(stored) == .orderedSame
        }) {
            return exact
        }
        func baseLanguage(_ code: String) -> String {
            code.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init)?.lowercased() ?? ""
        }
        let storedBase = baseLanguage(stored)
        guard !storedBase.isEmpty else { return nil }
        return options.first(where: { baseLanguage($0.languageCode) == storedBase })
    }

    /// The track a fresh sheet loads, in resolution order (W18): the
    /// stored transcript language when it resolves to an available option
    /// (see `storedTranscriptTrack`), otherwise the V5 default —
    /// `selectTranscriptTrack` (exact match, then base-language match,
    /// then first track) over *all* options, for the preferred caption
    /// language when set, otherwise the first device language. Because
    /// translated variants carry their target as `languageCode`, a
    /// preference with no native track resolves to that language's
    /// `tlang` variant instead of falling back to the first native track;
    /// with neither setting nor device language, the first option wins —
    /// the pre-V5 behaviour. With nothing stored this is exactly the V5
    /// resolution.
    nonisolated static func defaultTranscriptTrack(
        in groups: CaptionPickerGroups,
        preferredLanguage: String?,
        devicePreferredLanguages: [String],
        storedLanguageCode: String? = nil
    ) -> CaptionTrack? {
        if let stored = storedTranscriptTrack(in: groups, storedLanguageCode: storedLanguageCode) {
            return stored
        }
        let options = allOptions(in: groups)
        guard !options.isEmpty else { return nil }
        let preferred = preferredLanguage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let effectiveDefault: String?
        if !preferred.isEmpty {
            effectiveDefault = preferred
        } else {
            effectiveDefault = devicePreferredLanguages.first {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }
        return InnerTubeAPI.selectTranscriptTrack(tracks: options, preferredLanguage: effectiveDefault)
    }
}
