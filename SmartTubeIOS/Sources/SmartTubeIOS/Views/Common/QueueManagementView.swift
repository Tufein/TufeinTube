import SmartTubeIOSCore
import SwiftUI

// MARK: - QueueManagementAccessibilityID
//
// Accessibility identifiers for the queue-management sheet. Literals live here
// (instead of AccessibilityID.swift, which is owned by another W11 agent this
// wave) — the integrator migrates them into AccessibilityID.Library later.

enum QueueManagementAccessibilityID {
    static let libraryManageButton = "library.currentQueue.manageButton"
    static let sheet = "queueManagement.sheet"
    static let list = "queueManagement.list"
    static let emptyState = "queueManagement.emptyState"
    static let loadingState = "queueManagement.loadingState"
    static let closeButton = "queueManagement.closeButton"
    static let clearPlayedButton = "queueManagement.clearPlayedButton"
    static let shuffleButton = "queueManagement.shuffleButton"

    static func row(_ videoId: String) -> String { "queueManagement.row.\(videoId)" }
    static func moveUpButton(_ videoId: String) -> String { "queueManagement.moveUp.\(videoId)" }
    static func moveDownButton(_ videoId: String) -> String { "queueManagement.moveDown.\(videoId)" }
    static func removeButton(_ videoId: String) -> String { "queueManagement.remove.\(videoId)" }
}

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
        .accessibilityIdentifier(QueueManagementAccessibilityID.libraryManageButton)
    }
}

// MARK: - QueueManagementView
//
// Real management for the playback queue (CurrentQueueStore only — never the
// system WL/LL playlists): reorder with up/down buttons, remove by swipe
// (iOS) or button (everywhere else), clear everything played before the
// current video, and shuffle. Presented from the Library "Current Queue"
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

    @State private var videos: [Video] = []
    @State private var isLoaded = false
    @State private var isMutating = false
    @State private var showClearPlayedConfirm = false

    public init(
        currentVideoId: String? = nil,
        queueStore: CurrentQueueStore = .shared,
        onQueueChanged: (() -> Void)? = nil
    ) {
        self.currentVideoId = currentVideoId
        self.queueStore = queueStore
        self.onQueueChanged = onQueueChanged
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

    public var body: some View {
        VStack(spacing: 0) {
            header
            if !isLoaded {
                LoadingStateView(accessibilityID: QueueManagementAccessibilityID.loadingState)
            } else if videos.isEmpty {
                LoadStateView(
                    title: "Queue Is Empty",
                    systemImage: AppSymbol.stackLayers,
                    message: "Videos you queue will appear here.",
                    tone: .neutral,
                    accessibilityID: QueueManagementAccessibilityID.emptyState
                )
            } else {
                actionsBar
                queueList
            }
        }
        .accessibilityIdentifier(QueueManagementAccessibilityID.sheet)
        .task { await reloadFromStore() }
        .alert("Clear Played Videos?", isPresented: $showClearPlayedConfirm) {
            Button("Clear Played", role: .destructive) { clearPlayed() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "This removes the \(playedCount) video\(playedCount == 1 ? "" : "s") before the one now playing. The current and upcoming videos stay in the queue."
            )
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
            .accessibilityIdentifier(QueueManagementAccessibilityID.closeButton)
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
            .accessibilityIdentifier(QueueManagementAccessibilityID.clearPlayedButton)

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
            .accessibilityIdentifier(QueueManagementAccessibilityID.shuffleButton)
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
        .accessibilityIdentifier(QueueManagementAccessibilityID.list)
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
        .accessibilityIdentifier(QueueManagementAccessibilityID.moveUpButton(video.id))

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
        .accessibilityIdentifier(QueueManagementAccessibilityID.moveDownButton(video.id))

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
        .accessibilityIdentifier(QueueManagementAccessibilityID.removeButton(video.id))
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
        .accessibilityIdentifier(QueueManagementAccessibilityID.row(video.id))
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
