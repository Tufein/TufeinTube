#if os(iOS)
import Foundation
import SmartTubeIOSCore
import WidgetKit
import os

private let widgetLog = Logger(subsystem: "com.void.smarttube.app", category: "HomeWidget")

// MARK: - HomeWidgetPublisher (task #353)
//
// Writes the Home page's first videos plus Continue Watching items into the App Group
// snapshot the Home Screen widget reads (see HomeWidgetSnapshot.swift), then asks
// WidgetKit to reload it.
//
// Updates on:
//  - every Home load via BrowseViewModel.onHomeLoaded (shared with token refresh / sign-in),
//  - Continue Watching changes via the existing local history/progress notifications.
//
// The App Group container is optional (Personal Team builds lack the entitlement): when it
// is nil the widget renders its empty state with a `smarttube://section/home` deep link.

@MainActor
public enum HomeWidgetPublisher {
    private static var saveTask: Task<Void, Never>?
    private static var observerTasks: [Task<Void, Never>] = []
    /// Videos from the most recent successful Home load so Continue Watching progress
    /// notifications can refresh the snapshot without waiting for another Home fetch.
    private static var lastWidgetVideos: [Video] = []

    /// Hooks the publisher to `browseViewModel` so every Home load refreshes the widget.
    public static func attach(to browseViewModel: BrowseViewModel) {
        browseViewModel.onHomeLoaded = { videos in publish(videos) }
        guard observerTasks.isEmpty else { return }
        let center = NotificationCenter.default
        observerTasks.append(
            Task { @MainActor in
                for await _ in center.notifications(named: .localWatchHistoryDidChange) {
                    refreshContinueWatching()
                }
            })
        observerTasks.append(
            Task { @MainActor in
                for await _ in center.notifications(named: .videoProgressDidChange) {
                    refreshContinueWatching()
                }
            })
    }

    /// Clears the shared snapshot (sign-out). No-op when the App Group is unavailable.
    public static func clearSnapshot() {
        saveTask?.cancel()
        saveTask = nil
        lastWidgetVideos = []
        guard let store = HomeWidgetStore.shared else { return }
        let hadSnapshot = store.load() != nil
        store.clear()
        guard hadSnapshot else { return }
        widgetLog.notice("snapshot cleared on sign-out")
        WidgetCenter.shared.reloadTimelines(ofKind: HomeWidgetStore.widgetKind)
    }

    static func publish(_ videos: [Video]) {
        guard let store = HomeWidgetStore.shared else {
            widgetLog.error("App Group container unavailable — widget shows empty state with Home deep link")
            return
        }
        let widgetVideos = HomeWidgetStore.widgetVideos(from: videos)
        saveTask?.cancel()
        guard !widgetVideos.isEmpty else {
            // Signed out: show the widget's empty state instead of a stale personal feed.
            lastWidgetVideos = []
            guard store.load() != nil else { return }
            store.clear()
            widgetLog.notice("no Home videos (signed out) — snapshot cleared")
            WidgetCenter.shared.reloadTimelines(ofKind: HomeWidgetStore.widgetKind)
            return
        }
        lastWidgetVideos = widgetVideos
        scheduleSave(store: store, videos: widgetVideos)
    }

    private static func refreshContinueWatching() {
        guard let store = HomeWidgetStore.shared, !lastWidgetVideos.isEmpty else { return }
        saveTask?.cancel()
        scheduleSave(store: store, videos: lastWidgetVideos)
    }

    private static func scheduleSave(store: HomeWidgetStore, videos: [Video]) {
        saveTask = Task.detached(priority: .utility) {
            let continueWatching = await continueWatchingItems()
            guard !Task.isCancelled else { return }
            do {
                guard try await store.save(videos, continueWatching: continueWatching) else { return }
                widgetLog.notice(
                    "snapshot saved (\(videos.count) home, \(continueWatching.count) continue) — reloading widget")
                WidgetCenter.shared.reloadTimelines(ofKind: HomeWidgetStore.widgetKind)
            } catch {
                widgetLog.error("snapshot save failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Joins local watch history with saved resume positions off the main actor.
    nonisolated private static func continueWatchingItems() async -> [ContinueWatchingItem] {
        let entries = await MainActor.run { LocalWatchHistoryStore.shared.entries }
        let states = await VideoStateStore.shared.inProgress(limit: ContinueWatchingBuilder.maxItems)
        return ContinueWatchingBuilder.build(entries: entries, states: states)
    }
}
#endif
