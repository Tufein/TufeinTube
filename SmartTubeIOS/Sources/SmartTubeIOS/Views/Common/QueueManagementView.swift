import SmartTubeIOSCore
import SwiftUI

// MARK: - QueueManageButton

/// Library row's secondary "Manage Queue" button (44pt target).
struct QueueManageButton: View {
    @Environment(\.appTheme) private var appTheme
    @ScaledMetric(relativeTo: .title2) private var iconSize: CGFloat = 22
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: AppSymbol.sliderHorizontal).font(.system(size: iconSize))
                .foregroundStyle(appTheme.brandAccent)
                .frame(width: DesignTokens.Layout.minTapTarget, height: DesignTokens.Layout.minTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(Text("Manage Queue", bundle: .module))
        .accessibilityIdentifier(AccessibilityID.QueueManagement.libraryManageButton)
    }
}

// MARK: - QueuePlaylistSaver

/// Snapshot + save flow for turning the current queue into a guest-local
/// playlist (W17). The pure snapshot logic is split out so unit tests can
/// pin order/dedupe/snapshot semantics without driving SwiftUI.
///
/// No new store API is needed: `PlaylistBookmarksStore.createLocalPlaylist
/// (title:videoIds:)` already creates-and-persists atomically in one call
/// (trimming titles/IDs, deduping preserving order), so a save either
/// creates the whole playlist or nothing at all — never a partial one.
enum QueuePlaylistSaver {
    /// Pre-filled name for the save prompt, mirroring `PlaylistView`'s
    /// existing "Save Queue as Playlist" remote-save prompt.
    static let defaultTitle = "Current Queue"

    /// Immutable snapshot of the queue's video IDs at tap time: trimmed,
    /// empties dropped, deduped preserving first-occurrence order.
    ///
    /// `CurrentQueueStore` stores full `Video` models, so every entry
    /// contributes its `id` here; the guest-local playlist itself keeps
    /// IDs only, exactly like playlists created in Library.
    static func snapshotVideoIds(from videos: [Video]) -> [String] {
        snapshotVideoIds(videos.map(\.id))
    }

    static func snapshotVideoIds(_ videoIds: [String]) -> [String] {
        PlaylistDraftBuilder.deduplicatedVideoIds(
            videoIds.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        )
    }

    /// Creates the guest-local playlist from a tap-time snapshot.
    /// Returns `nil` — creating nothing — for an empty snapshot; a blank
    /// title is likewise rejected by the store. On success the returned
    /// playlist's `videoIds.count` is the exact number of videos saved.
    @MainActor
    static func save(
        title: String,
        snapshotVideoIds snapshot: [String],
        into store: PlaylistBookmarksStore
    ) -> LocalPlaylist? {
        let videoIds = snapshotVideoIds(snapshot)
        guard !videoIds.isEmpty else { return nil }
        return store.createLocalPlaylist(title: title, videoIds: videoIds)
    }
}

// MARK: - QueueDurationSummary

/// Pure total-runtime summary for the queue header (V5 library polish).
/// `Video.duration` is optional (live/upcoming/unfetched items carry `nil`);
/// only finite, non-negative durations count as known — everything else is
/// reported as unknown instead of silently contributing 0 to the total.
struct QueueDurationSummary: Equatable {
    let totalSeconds: TimeInterval
    let knownCount: Int
    let unknownCount: Int

    static func summarize(_ videos: [Video]) -> QueueDurationSummary {
        var total: TimeInterval = 0
        var known = 0
        var unknown = 0
        for video in videos {
            if let duration = video.duration, duration.isFinite, duration >= 0 {
                total += duration
                known += 1
            } else {
                unknown += 1
            }
        }
        return QueueDurationSummary(totalSeconds: total, knownCount: known, unknownCount: unknown)
    }

    /// Core `formatDuration` (`M:SS`, or `H:MM:SS` past an hour).
    var formattedTotal: String { formatDuration(totalSeconds) }

    var hasKnownDuration: Bool { knownCount > 0 }

    /// Header total-runtime line. An ellipsis marks a partial total (some
    /// durations unknown); the full split is in `accessibilityText`.
    /// New strings — flagged for the integrator i18n pass.
    var displayText: String {
        guard hasKnownDuration else {
            return String(localized: "Duration unknown", bundle: .module)
        }
        if unknownCount > 0 {
            return String(localized: "\(formattedTotal)… total", bundle: .module)
        }
        return String(localized: "\(formattedTotal) total", bundle: .module)
    }

    var accessibilityText: String {
        guard hasKnownDuration else {
            return String(localized: "Total duration unknown", bundle: .module)
        }
        if unknownCount > 0 {
            return String(
                localized:
                    "\(formattedTotal) total for \(knownCount) videos, \(unknownCount) with unknown duration",
                bundle: .module
            )
        }
        return String(localized: "\(formattedTotal) total", bundle: .module)
    }
}

// MARK: - QueueManagementView
//
// Real management for the playback queue (CurrentQueueStore only — never the
// system WL/LL playlists): reorder with up/down buttons, remove by swipe
// (iOS) or button (everywhere else), clear everything played before the
// current video, shuffle, and save the whole queue as a guest-local
// playlist. Presented from the Library "Current Queue"
// row's manage button; the row itself still opens the queue playlist.

public struct QueueManagementView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appTheme) private var appTheme

    /// Video ID of whatever is currently loaded in a player, if known. The
    /// first queue item with this ID is treated as "now playing" (matching
    /// `clearPlayed(keepingCurrentVideoId:)`). When nil, the view asks
    /// PlayerRemote on iOS; elsewhere clear-played stays disabled.
    private let currentVideoId: String?
    private let queueStore: CurrentQueueStore
    /// Called after every successful mutation so the presenter (Library) can
    /// refresh its queue count.
    private let onQueueChanged: (() -> Void)?
    /// Guest-local playlist store the queue is saved into. Injected for
    /// tests; production uses the shared store (the same instance Library
    /// reads its local playlists from).
    private let bookmarksStore: PlaylistBookmarksStore

    @State private var videos: [Video] = []
    @State private var isLoaded = false
    @State private var isMutating = false
    @State private var showClearPlayedConfirm = false
    @State private var showSaveQueueAlert = false
    @State private var saveQueueTitle = ""
    /// Video IDs captured when the save action was tapped. Deliberately a
    /// copy, so queue changes while the name prompt is open (playback
    /// advancing, external edits) cannot change what gets saved.
    @State private var pendingSaveVideoIds: [String] = []
    @State private var isSavingQueue = false
    @State private var savedPlaylistMessage: String?
    @State private var saveQueueErrorMessage: String?

    public init(
        currentVideoId: String? = nil,
        queueStore: CurrentQueueStore = .shared,
        onQueueChanged: (() -> Void)? = nil,
        bookmarksStore: PlaylistBookmarksStore = .shared
    ) {
        self.currentVideoId = currentVideoId
        self.queueStore = queueStore
        self.onQueueChanged = onQueueChanged
        self.bookmarksStore = bookmarksStore
    }

    /// Explicit ID wins; otherwise (iOS) ask PlayerRemote what is loaded.
    private var resolvedCurrentVideoId: String? {
        if let currentVideoId { return currentVideoId }
        #if os(iOS)
        return PlayerRemote.currentVideo?.id
        #else
        return nil
        #endif
    }

    /// First queue position of the currently playing video, if it is queued.
    private var currentIndex: Int? {
        guard let resolvedCurrentVideoId, !resolvedCurrentVideoId.isEmpty else { return nil }
        return videos.firstIndex { $0.id == resolvedCurrentVideoId }
    }

    private var playedCount: Int {
        currentIndex ?? 0
    }

    private var durationSummary: QueueDurationSummary {
        QueueDurationSummary.summarize(videos)
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            saveQueueBar
            if !isLoaded {
                LoadingStateView(accessibilityID: AccessibilityID.QueueManagement.loadingState)
            } else if videos.isEmpty {
                LoadStateView(
                    title: "Queue Is Empty",
                    systemImage: AppSymbol.stackLayers,
                    message: "Videos you queue will appear here.",
                    tone: .neutral,
                    accessibilityID: AccessibilityID.QueueManagement.emptyState
                )
            } else {
                actionsBar
                queueList
            }
        }
        .accessibilityIdentifier(AccessibilityID.QueueManagement.sheet)
        .task { await reloadFromStore() }
        .alert("Clear Played Videos?", isPresented: $showClearPlayedConfirm) {
            Button("Clear Played", role: .destructive) { clearPlayed() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "This removes the \(playedCount) video\(playedCount == 1 ? "" : "s") before the one now playing. The current and upcoming videos stay in the queue."
            )
        }
        .alert("Save Queue as Playlist", isPresented: $showSaveQueueAlert) {
            TextField("Playlist Name", text: $saveQueueTitle)
                .accessibilityIdentifier(AccessibilityID.QueueManagement.saveAsPlaylistTitleField)
            Button("Save") { saveQueueAsLocalPlaylist() }
                .disabled(
                    isSavingQueue || pendingSaveVideoIds.isEmpty
                        || saveQueueTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
                .accessibilityIdentifier(AccessibilityID.QueueManagement.saveAsPlaylistConfirmButton)
            Button("Cancel", role: .cancel) { pendingSaveVideoIds = [] }
        } message: {
            Text(
                "Saves \(pendingSaveVideoIds.count) video\(pendingSaveVideoIds.count == 1 ? "" : "s") to a new local playlist on this device."
            )
        }
        .alert(
            "Playlist Saved",
            isPresented: Binding(
                get: { savedPlaylistMessage != nil },
                set: { if !$0 { savedPlaylistMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { savedPlaylistMessage = nil }
        } message: {
            Text(savedPlaylistMessage ?? "")
        }
        .alert(
            "Could Not Save Playlist",
            isPresented: Binding(
                get: { saveQueueErrorMessage != nil },
                set: { if !$0 { saveQueueErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { saveQueueErrorMessage = nil }
        } message: {
            Text(saveQueueErrorMessage ?? "")
        }
        #if os(iOS)
        .presentationDetents([.large])
        #endif
    }

    // MARK: - Header & actions

    private var header: some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.md) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                Text("Current Queue", bundle: .module)
                    .font(DesignTokens.Typography.headline)
                Text("\(videos.count) video\(videos.count == 1 ? "" : "s")")
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(.secondary)
                if !videos.isEmpty {
                    Text(durationSummary.displayText)
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(Text(durationSummary.accessibilityText))
                        // swiftlint:disable:next raw_accessibility_identifier
                        .accessibilityIdentifier("queueManagement.totalDuration")
                }
            }
            Spacer(minLength: DesignTokens.Spacing.sm)
            Button {
                dismiss()
            } label: {
                Image(systemName: AppSymbol.xmark)
                    .frame(
                        width: DesignTokens.Layout.minTapTarget,
                        height: DesignTokens.Layout.minTapTarget
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Done", bundle: .module))
            .accessibilityIdentifier(AccessibilityID.QueueManagement.closeButton)
        }
        .padding(.horizontal, DesignTokens.Spacing.lg)
        .padding(.vertical, DesignTokens.Spacing.md)
    }

    private var actionsBar: some View {
        HStack(spacing: DesignTokens.Spacing.md) {
            Button(role: .destructive) {
                showClearPlayedConfirm = true
            } label: {
                Label {
                    Text("Clear Played", bundle: .module)
                } icon: {
                    Image(systemName: "trash")
                }
                .font(DesignTokens.Typography.buttonLabel)
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.bordered)
            .disabled(isMutating || playedCount == 0)
            .accessibilityValue(Text(clearPlayedValue))
            .accessibilityHint(Text(clearPlayedHint, bundle: .module))
            .accessibilityIdentifier(AccessibilityID.QueueManagement.clearPlayedButton)

            Button {
                shuffleQueue()
            } label: {
                Label {
                    Text("Shuffle Queue", bundle: .module)
                } icon: {
                    Image(systemName: "shuffle")
                }
                .font(DesignTokens.Typography.buttonLabel)
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.bordered)
            .disabled(isMutating || videos.count < 2)
            .accessibilityLabel(Text("Shuffle Queue", bundle: .module))
            .accessibilityIdentifier(AccessibilityID.QueueManagement.shuffleButton)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DesignTokens.Spacing.lg)
        .padding(.bottom, DesignTokens.Spacing.sm)
    }

    private var clearPlayedValue: String {
        if currentIndex == nil {
            return String(localized: "No current video", bundle: .module)
        }
        return String(
            localized: "\(playedCount) played before current",
            bundle: .module
        )
    }

    private var clearPlayedHint: LocalizedStringKey {
        if currentIndex == nil {
            return "Available while a queued video is playing"
        }
        if playedCount == 0 {
            return "Nothing played yet in this queue"
        }
        return "Removes videos before the one now playing"
    }

    // MARK: - List

    private var queueList: some View {
        List {
            ForEach(Array(videos.enumerated()), id: \.offset) { index, video in
                queueRow(index: index, video: video)
            }
        }
        .listStyle(.plain)
        .accessibilityIdentifier(AccessibilityID.QueueManagement.list)
    }

    private func rowThumbnail(video: Video) -> some View {
        ThumbnailFillView(primaryURL: video.thumbnailURL, fallbackURLs: video.thumbnailFallbackURLs)
            .frame(width: 72, height: 41)
            .clipShape(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.thumbnail, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.thumbnail, style: .continuous)
                    .strokeBorder(DesignTokens.Surface.border(opacity: 0.12), lineWidth: 1)
            )
            .accessibilityHidden(true)
    }

    private func rowText(index: Int, video: Video, isCurrent: Bool) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
            Text(video.title)
                .font(DesignTokens.Typography.subheadlineSemibold)
                .lineLimit(2)
            if !video.channelTitle.isEmpty {
                Text(video.channelTitle)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if isCurrent {
                Label {
                    Text("Now Playing", bundle: .module)
                } icon: {
                    Image(systemName: AppSymbol.volumeUp)
                }
                .font(DesignTokens.Typography.caption2Semibold)
                .foregroundStyle(appTheme.brandAccent)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(video.title))
        .accessibilityValue(
            Text(
                isCurrent
                    ? String(localized: "Now playing, \(index + 1) of \(videos.count)", bundle: .module)
                    : String(localized: "\(index + 1) of \(videos.count)", bundle: .module)
            )
        )
        .accessibilityAddTraits(isCurrent ? [.isSelected] : [])
    }

    @ViewBuilder
    private func rowControls(index: Int, video: Video) -> some View {
        Button {
            moveItem(at: index, by: -1)
        } label: {
            Image(systemName: AppSymbol.arrowUp)
                .frame(
                    width: DesignTokens.Layout.minTapTarget,
                    height: DesignTokens.Layout.minTapTarget
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isMutating || index == 0)
        .accessibilityLabel(Text("Move \(video.title) up", bundle: .module))
        .accessibilityIdentifier(AccessibilityID.QueueManagement.moveUpButton(video.id))

        Button {
            moveItem(at: index, by: 1)
        } label: {
            Image(systemName: AppSymbol.arrowDown)
                .frame(
                    width: DesignTokens.Layout.minTapTarget,
                    height: DesignTokens.Layout.minTapTarget
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isMutating || index + 1 >= videos.count)
        .accessibilityLabel(Text("Move \(video.title) down", bundle: .module))
        .accessibilityIdentifier(AccessibilityID.QueueManagement.moveDownButton(video.id))

        #if !os(iOS)
        // No swipe actions off iOS (tvOS/macOS): the button is the remove path.
        Button(role: .destructive) {
            removeItem(at: index)
        } label: {
            Image(systemName: "trash")
                .frame(
                    width: DesignTokens.Layout.minTapTarget,
                    height: DesignTokens.Layout.minTapTarget
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isMutating)
        .accessibilityLabel(Text("Remove \(video.title) from queue", bundle: .module))
        .accessibilityIdentifier(AccessibilityID.QueueManagement.removeButton(video.id))
        #endif
    }

    @ViewBuilder
    private func queueRow(index: Int, video: Video) -> some View {
        let isCurrent = currentIndex == index
        HStack(spacing: DesignTokens.Spacing.md) {
            Text("\(index + 1)")
                .font(DesignTokens.Typography.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 24, alignment: .trailing)
                .accessibilityHidden(true)

            rowThumbnail(video: video)

            rowText(index: index, video: video, isCurrent: isCurrent)

            Spacer(minLength: DesignTokens.Spacing.sm)

            rowControls(index: index, video: video)
        }
        .padding(.vertical, DesignTokens.Spacing.xs)
        .listRowBackground(isCurrent ? appTheme.surface : Color.clear)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.QueueManagement.row(video.id))
        #if os(iOS)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                removeItem(at: index)
            } label: {
                Label {
                    Text("Remove", bundle: .module)
                } icon: {
                    Image(systemName: "trash")
                }
            }
            .accessibilityLabel(Text("Remove \(video.title) from queue", bundle: .module))
        }
        #endif
    }

    // MARK: - Mutations
    //
    // Every mutation goes through `runMutation`, which reloads the visible
    // list, then replicates the existing queue-writer sync pattern
    // (PlayerRemote/AppEntry): `#if os(iOS) SpotlightIndexer.shared.syncCurrentQueue()`.

    private func reloadFromStore() async {
        let stored = await queueStore.videos
        DesignTokens.Motion.perform(
            reduceMotion: reduceMotion, animation: DesignTokens.Motion.standard
        ) {
            videos = stored
            isLoaded = true
        }
    }

    private func runMutation(_ operation: @escaping () async -> Void) {
        guard !isMutating else { return }
        isMutating = true
        Task { @MainActor in
            defer { isMutating = false }
            await operation()
            await reloadFromStore()
            #if os(iOS)
            await SpotlightIndexer.shared.syncCurrentQueue()
            #endif
            onQueueChanged?()
        }
    }

    private func moveItem(at index: Int, by delta: Int) {
        let destination = index + delta
        guard videos.indices.contains(index), videos.indices.contains(destination) else { return }
        runMutation { await queueStore.moveItem(from: index, to: destination) }
    }

    private func removeItem(at index: Int) {
        guard videos.indices.contains(index) else { return }
        runMutation { await queueStore.remove(at: index) }
    }

    private func shuffleQueue() {
        guard videos.count > 1 else { return }
        runMutation { await queueStore.shuffle(using: SystemRandomNumberGenerator()) }
    }

    private func clearPlayed() {
        guard let index = currentIndex, index > 0 else { return }
        runMutation { await queueStore.clearPlayed(beforeIndex: index) }
    }

}

// MARK: - Save queue as local playlist

private extension QueueManagementView {

    // Always visible (also above the empty state), so the disabled
    // empty-queue state stays reachable and explainable instead of the
    // action silently vanishing when the queue is empty. Its identifier
    // is a literal pending the integrator's AccessibilityID pass.
    var saveQueueBar: some View {
        HStack(spacing: DesignTokens.Spacing.md) {
            Button {
                beginSaveQueueAsPlaylist()
            } label: {
                Label {
                    Text("Save Queue as Playlist", bundle: .module)
                } icon: {
                    Image(systemName: "square.and.arrow.down")
                }
                .font(DesignTokens.Typography.buttonLabel)
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.bordered)
            .disabled(isMutating || isSavingQueue || !isLoaded || videos.isEmpty)
            .accessibilityLabel(Text("Save Queue as Playlist", bundle: .module))
            .accessibilityHint(Text(saveQueueHint, bundle: .module))
            .accessibilityIdentifier(AccessibilityID.QueueManagement.saveAsPlaylistButton)
            Spacer(minLength: DesignTokens.Spacing.sm)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DesignTokens.Spacing.lg)
        .padding(.bottom, DesignTokens.Spacing.sm)
    }

    var saveQueueHint: LocalizedStringKey {
        if !isLoaded {
            return "Loading queue"
        }
        if videos.isEmpty {
            return "Queue is empty"
        }
        return "Saves a local playlist with the current queue order"
    }

    /// Tapping Save snapshots the queue *now* (write-once copy), then
    /// presents the name prompt. The snapshot is read fresh from
    /// `CurrentQueueStore` rather than the last rendered list, because
    /// playback may have advanced the queue since this view reloaded;
    /// once taken, later queue mutations cannot affect the save.
    func beginSaveQueueAsPlaylist() {
        guard !isSavingQueue, !isMutating else { return }
        savedPlaylistMessage = nil
        saveQueueErrorMessage = nil
        Task { @MainActor in
            let snapshot = QueuePlaylistSaver.snapshotVideoIds(from: await queueStore.videos)
            guard !snapshot.isEmpty else {
                saveQueueErrorMessage = String(
                    localized: "Nothing was saved because the queue is empty.",
                    bundle: .module
                )
                return
            }
            pendingSaveVideoIds = snapshot
            saveQueueTitle = QueuePlaylistSaver.defaultTitle
            showSaveQueueAlert = true
        }
    }

    /// Creates the guest-local playlist from the tap-time snapshot in one
    /// atomic store call; failure creates nothing and is reported honestly.
    /// The result is presented from a Task so its alert does not race the
    /// prompt alert's dismissal (same pattern as Library's create flow).
    ///
    /// Navigation to the created playlist is intentionally not done here:
    /// `LocalPlaylistDetailView` is private to `LibraryView.swift` and this
    /// sheet has no route to it, so confirmation is the honest endpoint.
    func saveQueueAsLocalPlaylist() {
        let title = saveQueueTitle
        let snapshot = pendingSaveVideoIds
        pendingSaveVideoIds = []
        guard !isSavingQueue else { return }
        isSavingQueue = true
        Task { @MainActor in
            defer { isSavingQueue = false }
            if let created = QueuePlaylistSaver.save(
                title: title,
                snapshotVideoIds: snapshot,
                into: bookmarksStore
            ) {
                // `created.videoIds.count` is the exact saved count: the
                // store created and persisted the playlist atomically, so
                // there is no partial-save state to report differently.
                savedPlaylistMessage = String(
                    localized:
                        "\"\(created.title)\" saved with \(created.videoIds.count) video\(created.videoIds.count == 1 ? "" : "s") in your local playlists.",
                    bundle: .module
                )
            } else {
                saveQueueErrorMessage = String(
                    localized: "The playlist could not be created. Nothing was saved.",
                    bundle: .module
                )
            }
        }
    }
}
