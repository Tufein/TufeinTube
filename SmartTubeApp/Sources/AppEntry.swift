// swiftlint:disable file_length
import FirebaseCore
import FirebaseCrashlytics
import SmartTubeIOS
import SmartTubeIOSCore
import SwiftUI
import os

#if canImport(UserNotifications)
import UserNotifications
#endif
#if os(iOS)
import BackgroundTasks
import CoreSpotlight
#endif

private let appEntryLog = os.Logger(subsystem: appSubsystem, category: "AppEntry")

/// Unified entry point for iOS, iPadOS and macOS.
@main
struct AppEntry: App {  // swiftlint:disable:this type_body_length
    #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    #endif

    // Declared without default values so that init() can call FirebaseApp.configure()
    // before any of these objects are instantiated. @State default values are evaluated
    // before init() runs, which would trigger Firebase before it is configured.
    @State private var api: InnerTubeAPI
    @State private var authService: AuthService
    @State private var browseViewModel: BrowseViewModel
    @State private var settingsStore: SettingsStore
    #if os(iOS)
    @State private var playerStateStore: PlayerStateStore
    @State private var tosPlayerStateStore: TOSPlayerStateStore
    @State private var playerRouter: PlayerRouter
    #endif
    @State private var deepLinkLaunchArgConsumed = false
    @State private var pendingVideoArgConsumed = false
    @State private var channelDeepLinkConsumed = false
    @State private var queueInjectConsumed = false
    /// Deferred launch work (ENG-04): a single cancellable utility-priority
    /// task started after the first `.active` scene phase. Re-scheduling
    /// cancels the previous run and bumps the generation so a superseded
    /// run can never finish late. See `scheduleDeferredLaunchWork()`.
    @State private var deferredLaunchTask: Task<Void, Never>?
    @State private var deferredLaunchGeneration = 0
    /// Shared download service for video cards. See SmartTubeIOS/RootView.swift.
    #if ENABLE_DOWNLOADS
    @State private var cardDownloadService: VideoDownloadService
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    #if os(iOS)
    @State private var watchLaterAlert: WatchLaterAlert?
    private struct WatchLaterAlert: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }
    #endif

    private static let appGroup = SharedAppGroup.identifier
    private static let pendingKey = SharedAppGroup.PendingKey.videoID
    private static let pendingWatchLaterKey = SharedAppGroup.PendingKey.watchLaterVideoID
    private static let pendingQueueKey = SharedAppGroup.PendingKey.queueVideoID
    private static let pendingRSSFeedKey = SharedAppGroup.PendingKey.rssFeedURL
    private static let deepLinkLog = os.Logger(subsystem: appSubsystem, category: "DeepLink")

    init() {
        PerformanceSignposts.shared.markAppLaunch()
        // #92: read the setting before configuring Firebase (and before constructing
        // anything below that might log through CrashlyticsLogger) so that when
        // analytics are disabled, FirebaseApp.configure() is never called at all —
        // no network calls at startup, fixing the delay some users saw when analytics
        // domains are DNS-blocked. CrashlyticsLogger.isEnabled must be set first so its
        // methods know to skip Crashlytics.crashlytics() instead of hitting the fatal
        // "default app not configured" error.
        let settingsStore = SettingsStore()
        CrashlyticsLogger.isEnabled = !settingsStore.settings.disableAnalytics
        if CrashlyticsLogger.isEnabled {
            FirebaseApp.configure()
        }
        let poTokenProvider: (any PoTokenProvider)? = {
            if let url = settingsStore.settings.poTokenServiceURL {
                return ServerPoTokenProvider(serviceURL: url)
            }
            return BotGuardClient()
        }()
        let api = InnerTubeAPI(authToken: nil, poTokenProvider: poTokenProvider)
        _api = State(initialValue: api)
        _authService = State(initialValue: AuthService())
        let browseViewModel = BrowseViewModel(api: api)
        _browseViewModel = State(initialValue: browseViewModel)
        _settingsStore = State(initialValue: settingsStore)
        #if os(iOS)
        let playerStateStore = PlayerStateStore(api: api)
        let tosPlayerStateStore = TOSPlayerStateStore()
        _playerStateStore = State(initialValue: playerStateStore)
        _tosPlayerStateStore = State(initialValue: tosPlayerStateStore)
        _playerRouter = State(
            initialValue: PlayerRouter(
                playerState: playerStateStore,
                tosState: tosPlayerStateStore,
                settingsStore: settingsStore
            ))
        #endif
        #if ENABLE_DOWNLOADS
        _cardDownloadService = State(initialValue: VideoDownloadService(api: api))
        #endif
        #if canImport(UserNotifications) && !os(tvOS)
        // Upload notifications: show banners in the foreground and forward taps
        // to the deep-link handling below.
        UNUserNotificationCenter.current().delegate = ChannelNotificationCenterDelegate.shared
        #endif
        #if os(iOS)
        // Player-control App Intents (play/pause, skip, next) act on these stores.
        // Attached synchronously here (two weak references): an intent can
        // cold-launch the app and ask for playback control before any scene
        // becomes active, so this must not wait for the deferred launch task.
        PlayerRemote.attach(playerState: playerStateStore, tosState: tosPlayerStateStore)
        // Task #353 widget publishing (HomeWidgetPublisher.attach) is deferred
        // to `scheduleDeferredLaunchWork()` after first active — see there.
        #endif

        // --uitesting-force-stream-method=<method>: restricts exhaustiveRetry to a
        // single named stream-fetching client.  Written here (main thread, before any
        // concurrent work) so the nonisolated(unsafe) static is safe to read later.
        if let arg = ProcessInfo.processInfo.arguments
            .first(where: { $0.hasPrefix("--uitesting-force-stream-method=") })
        {
            let method = String(arg.dropFirst("--uitesting-force-stream-method=".count))
            if !method.isEmpty {
                StreamMethodProbeSupport.forcedStreamMethod = method
            }
        }
    }

    /// When launched with `--uitesting-shorts` the app skips the full navigation
    /// stack and presents ShortsPlayerView directly with three stub videos so
    /// XCUITest can exercise swipe-up / swipe-down navigation without a network
    /// call or sign-in state.
    private var isShortsUITesting: Bool {
        ProcessInfo.processInfo.arguments.contains("--uitesting-shorts")
    }

    /// When launched with `--uitesting-enable-shorts`, ensure the Shorts section
    /// is present in `enabledSections` so Shorts chip tests can run without
    /// requiring the user to manually toggle it in Settings.
    private func enableShortsIfNeeded() {
        guard ProcessInfo.processInfo.arguments.contains("--uitesting-enable-shorts") else { return }
        if !settingsStore.settings.enabledSections.contains(.shorts) {
            let ordered = BrowseSection.allSections
                .filter { settingsStore.settings.enabledSections.contains($0.type) || $0.type == .shorts }
                .map(\.type)
            settingsStore.settings.enabledSections = ordered
        }
    }

    /// When launched with `--uitesting-sign-out`, clears the in-memory auth session
    /// so UI tests can verify signed-out UI on a simulator with a real account stored
    /// in the keychain. Keychain credentials are preserved and will be used again on
    /// the next cold start — this only affects the current app launch.
    private func signOutIfNeeded() {
        guard ProcessInfo.processInfo.arguments.contains("--uitesting-sign-out") else { return }
        authService.clearSession()
    }

    var body: some Scene {
        #if os(macOS)
        WindowGroup {
            RootView()
                .environment(authService)
                .environment(browseViewModel)
                .environment(settingsStore)
                .environment(\.innerTubeAPI, api)
                #if ENABLE_DOWNLOADS
            .environment(cardDownloadService)
                #endif
                .onChange(of: authService.accessToken, initial: true) { _, newToken in
                    Task {
                        await api.setAuthToken(newToken)
                        await browseViewModel.updateAuthToken(newToken)
                    }
                }
                .onChange(of: authService.sapisid, initial: true) { _, newSapisid in
                    Task { await api.setSAPISID(newSapisid) }
                }
                .onChange(of: settingsStore.settings.enabledSections) { _, newSections in
                    browseViewModel.configureSections(newSections)
                }
                .onChange(of: settingsStore.settings.historyState, initial: true) { _, newState in
                    browseViewModel.updateHistoryEnabled(newState == .enabled)
                }
                .onChange(of: settingsStore.settings.perDeviceRecommendationsEnabled) { _, enabled in
                    Task {
                        if !enabled { await api.resetVisitorData() }
                        browseViewModel.loadContent(refresh: true, source: "perDeviceRecommendationsChanged")
                    }
                }
                .onOpenURL { url in handleOpenURL(url) }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active {
                        PerformanceSignposts.shared.markFirstActive()
                        consumeQueueInjectFromLaunchArgs()
                        consumeDeepLinkFromLaunchArgs()
                        Task { await authService.refreshIfNeeded() }
                        authService.handleForeground()
                        browseViewModel.refreshIfStale()
                        scheduleDeferredLaunchWork()
                        updateBackgroundNotificationRefreshSchedule()
                    } else if phase == .background {
                        cancelDeferredLaunchWork()
                        Task { await persistNotificationChannelsFromSources() }
                        updateBackgroundNotificationRefreshSchedule()
                    }
                }
                .onChange(of: browseViewModel.subscribedChannels) { _, _ in
                    Task { await persistNotificationChannelsFromSources() }
                }
                .onChange(of: settingsStore.settings.channelNotificationsEnabled) { _, _ in
                    updateBackgroundNotificationRefreshSchedule()
                }
                .onReceive(NotificationCenter.default.publisher(for: .activeAccountDidChange)) { _ in
                    handleActiveAccountChange()
                }
                .onAppear {
                    enableShortsIfNeeded()
                    signOutIfNeeded()
                }
        }
        .defaultSize(width: 1280, height: 800)
        // W6 macOS navigation commands (UX-07 follow-up): discoverable menu
        // entries for the sidebar sections. No keyboard shortcuts here on
        // purpose — MainSidebarView already registers ⌘1–⌘4/⌘F via
        // TabKeyboardShortcutButtons, and duplicating them on menu items
        // risks shadowing those working shortcuts; ⌘, Settings is provided
        // by the Settings scene below. The Navigation items above remain
        // shortcut-free and every pre-existing shortcut elsewhere in the
        // app remains Command-only, so text-field typing is never
        // intercepted; the W11 Playback items below are the one ⌥⌘
        // exception, for the reasons given there.
        //
        // Reachability notes (verified against MainSidebarView):
        // - Home posts `.activeChannelDidChange`, the only navigation
        //   notification the sidebar observes (→ `.home`). Its other
        //   observers (Browse/Home view models) reload the feed, so picking
        //   Home also refreshes it. `selectedSection` itself is private
        //   `@State` in MainSidebarView and unreachable from here.
        // - Search posts the existing `.navigateToSearch` path (literal name:
        //   the constant is internal to SmartTubeIOS). MainTabView receives
        //   it on iOS; MainSidebarView does not yet, so this click is a
        //   macOS no-op until a receiver is added there — ⌘F already works.
        // - Library/Settings items are omitted: no existing notification
        //   reaches the sidebar for Library, and Settings has the ⌘, scene.
        // - Playback commands (W11): the macOS players own their view
        //   models as private `@State` and PlayerRemote is iOS-only (this
        //   branch never attaches the player stores it acts on), so the
        //   menu posts MacPlaybackCommands notifications instead; each
        //   mounted player observes them (PlayerView+Lifecycle for the
        //   AVPlayer, TOSPlayerView for the embed). AppEntry cannot
        //   observe playback state from this scene, so the items stay
        //   always-enabled — with no player mounted a post is a no-op.
        //   Shortcuts all carry ⌥⌘ (never plain ⌘): plain Space activates
        //   the focused control, plain ⌘←/→ moves text caret to line
        //   ends, and ⌘1–⌘4/⌘F (MainSidebarView) plus ⌘, (Settings scene)
        //   stay untouched. Next/Previous use ⌥⌘↓/⌥⌘↑.
        .commands {
            CommandMenu("Navigation") {
                Button("Home") {
                    NotificationCenter.default.post(name: .activeChannelDidChange, object: nil)
                }
                Button("Search") {
                    NotificationCenter.default.post(
                        name: Notification.Name("com.smarttube.navigateToSearch"), object: nil)
                }
            }
            CommandMenu("Playback") {
                Button("Play/Pause") {
                    MacPlaybackCommands.postToggle()
                }
                .keyboardShortcut(" ", modifiers: [.command, .option])
                Button("Seek Backward") {
                    MacPlaybackCommands.postSeekBackward()
                }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                Button("Seek Forward") {
                    MacPlaybackCommands.postSeekForward()
                }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                Divider()
                Button("Next Video") {
                    MacPlaybackCommands.postNext()
                }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                Button("Previous Video") {
                    MacPlaybackCommands.postPrevious()
                }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            }
        }

        Settings {
            SettingsView()
                .environment(authService)
                .environment(browseViewModel)
                .environment(settingsStore)
                .tint(settingsStore.settings.accentColor.color)
                .frame(minWidth: 480)
        }
        #elseif os(tvOS)
        // tvOS: no Share Extension, no Settings scene, no App Group pending video.
        // The device-code + QR sign-in flow works natively on Apple TV.
        WindowGroup {
            RootView()
                .environment(authService)
                .environment(browseViewModel)
                .environment(settingsStore)
                .environment(\.innerTubeAPI, api)
                #if ENABLE_DOWNLOADS
            .environment(cardDownloadService)
                #endif
                .onChange(of: authService.accessToken, initial: true) { _, newToken in
                    Task {
                        await api.setAuthToken(newToken)
                        await browseViewModel.updateAuthToken(newToken)
                    }
                }
                .onChange(of: authService.sapisid, initial: true) { _, newSapisid in
                    Task { await api.setSAPISID(newSapisid) }
                }
                .onChange(of: settingsStore.settings.enabledSections) { _, newSections in
                    browseViewModel.configureSections(newSections)
                }
                .onChange(of: settingsStore.settings.historyState, initial: true) { _, newState in
                    browseViewModel.updateHistoryEnabled(newState == .enabled)
                }
                .onChange(of: settingsStore.settings.perDeviceRecommendationsEnabled) { _, enabled in
                    Task {
                        if !enabled { await api.resetVisitorData() }
                        browseViewModel.loadContent(refresh: true, source: "perDeviceRecommendationsChanged")
                    }
                }
                .onChange(of: browseViewModel.subscribedChannels) { _, _ in
                    Task { await persistNotificationChannelsFromSources() }
                }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active {
                        PerformanceSignposts.shared.markFirstActive()
                        Task { await authService.refreshIfNeeded() }
                        authService.handleForeground()
                        updateBackgroundNotificationRefreshSchedule()
                    } else if phase == .background {
                        Task { await persistNotificationChannelsFromSources() }
                        updateBackgroundNotificationRefreshSchedule()
                    }
                }
                .onChange(of: settingsStore.settings.channelNotificationsEnabled) { _, _ in
                    updateBackgroundNotificationRefreshSchedule()
                }
                .onReceive(NotificationCenter.default.publisher(for: .activeAccountDidChange)) { _ in
                    handleActiveAccountChange()
                }
        }
        #else
        WindowGroup {
            if isShortsUITesting {
                ShortsPlayerView(videos: AppEntry.shortsForUITesting(), startIndex: 0, api: api)
                    .environment(authService)
                    .environment(settingsStore)
                    .environment(\.innerTubeAPI, api)
                    .environment(playerStateStore)
                    #if ENABLE_DOWNLOADS
                .environment(cardDownloadService)
                    #endif
            } else {
                RootView()
                    .environment(authService)
                    .environment(browseViewModel)
                    .environment(settingsStore)
                    .environment(\.innerTubeAPI, api)
                    .preferredColorScheme(settingsStore.settings.themeName.colorScheme)
                    .tint(settingsStore.settings.accentColor.color)
                    .background(settingsStore.settings.themeName.background(scheme: colorScheme).ignoresSafeArea())
                    #if ENABLE_DOWNLOADS
                .environment(cardDownloadService)
                    #endif
                    #if os(iOS)
                .environment(playerStateStore)
                .environment(tosPlayerStateStore)
                .environment(playerRouter)
                #endif
                .onChange(of: authService.accessToken, initial: true) { _, newToken in
                    #if os(iOS)
                    playerStateStore.vm.updateAuthToken(newToken)
                    #endif
                    Task {
                        await api.setAuthToken(newToken)
                        await browseViewModel.updateAuthToken(newToken)
                    }
                }
                .onChange(of: authService.sapisid, initial: true) { _, newSapisid in
                    #if os(iOS)
                    playerStateStore.vm.updateSAPISID(newSapisid)
                    #endif
                    Task { await api.setSAPISID(newSapisid) }
                }
                .onChange(of: settingsStore.settings.enabledSections) { _, newSections in
                    browseViewModel.configureSections(newSections)
                }
                .onChange(of: settingsStore.settings.historyState, initial: true) { _, newState in
                    browseViewModel.updateHistoryEnabled(newState == .enabled)
                }
                .onChange(of: settingsStore.settings.perDeviceRecommendationsEnabled) { _, enabled in
                    Task {
                        if !enabled { await api.resetVisitorData() }
                        browseViewModel.loadContent(refresh: true, source: "perDeviceRecommendationsChanged")
                    }
                }
                .onOpenURL { url in handleOpenURL(url) }
                #if os(iOS)
                // Spotlight: tapping a video or channel result opens it.
                .onContinueUserActivity(CSSearchableItemActionType) { activity in
                    guard let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
                        let route = SpotlightIndexer.route(forIdentifier: id)
                    else { return }
                    handleOpenURL(route.url)
                }
                // Spotlight: recently watched videos (removed when history is off or cleared)
                // and subscribed channels (removed on sign-out). The initial
                // launch sync runs inside the deferred launch task
                // (`scheduleDeferredLaunchWork()`) instead of synchronously
                // on first appear; later changes still sync immediately.
                .onChange(of: LocalWatchHistoryStore.shared.entries.map(\.video.id)) { _, _ in
                    syncSpotlightHistory()
                }
                .onChange(of: settingsStore.settings.historyState) { _, _ in syncSpotlightHistory() }
                .onChange(of: browseViewModel.subscribedChannels) { _, channels in
                    if !channels.isEmpty { SpotlightIndexer.shared.syncChannels(channels) }
                    Task { await persistNotificationChannelsFromSources() }
                }
                .onChange(of: authService.isSignedIn) { _, signedIn in
                    if !signedIn {
                        SpotlightIndexer.shared.syncChannels([])
                        SpotlightIndexer.shared.syncWatchLater([])
                        SpotlightIndexer.shared.syncQueue([])
                        syncSpotlightHistory()
                        HomeWidgetPublisher.clearSnapshot()
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: .watchLaterDidChange)) { _ in
                    syncSpotlightWatchLaterAndQueue()
                }
                #endif
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active {
                        PerformanceSignposts.shared.markFirstActive()
                        consumePendingVideoID()
                        consumePendingVideoFromLaunchArgs()
                        consumeDeepLinkFromLaunchArgs()
                        consumeChannelDeepLinkFromLaunchArgs()
                        consumeQueueInjectFromLaunchArgs()
                        consumeBotGuardProbeFromLaunchArgs()
                        Task { await authService.refreshIfNeeded() }
                        authService.handleForeground()
                        browseViewModel.refreshIfStale()
                        scheduleDeferredLaunchWork()
                        updateBackgroundNotificationRefreshSchedule()
                        consumePendingRSSFeedURL()
                        #if os(iOS)
                        consumePendingWatchLaterID()
                        consumePendingQueueVideoID()
                        if playerStateStore.presentation == .miniPlayer {
                            playerStateStore.vm.handleForeground()
                        }
                        #endif
                    } else if phase == .background {
                        cancelDeferredLaunchWork()
                        Task { await persistNotificationChannelsFromSources() }
                        updateBackgroundNotificationRefreshSchedule()
                        #if os(iOS)
                        if playerStateStore.presentation == .miniPlayer {
                            playerStateStore.vm.handleBackground()
                        }
                        #endif
                    }
                }
                .onChange(of: settingsStore.settings.channelNotificationsEnabled) { _, _ in
                    updateBackgroundNotificationRefreshSchedule()
                }
                .onReceive(NotificationCenter.default.publisher(for: .activeAccountDidChange)) { _ in
                    handleActiveAccountChange()
                }
                .onAppear {
                    enableShortsIfNeeded()
                    signOutIfNeeded()
                }
                .onReceive(NotificationCenter.default.publisher(for: .tufeinOpenVideoFromNotification)) { note in
                    guard let videoId = note.userInfo?["videoId"] as? String, !videoId.isEmpty else { return }
                    openVideo(Video(id: videoId, title: "", channelTitle: ""))
                }
                #if os(iOS)
                .alert(item: $watchLaterAlert) { item in
                    Alert(
                        title: Text(item.title),
                        message: Text(item.message),
                        dismissButton: .default(Text("OK"))
                    )
                }
                #endif
            }
        }
        #endif
    }

    // MARK: - URL handling

    @MainActor
    private func handleOpenURL(_ url: URL) {
        // smarttube://video/ID and smarttube://watch?v=ID come from the Share Extension, the
        // widget and hand-built links (#84); the other routes from App Intents and Spotlight.
        // See SmartTubeRoute for the full list.
        guard let route = SmartTubeRoute(url: url) else { return }
        Self.deepLinkLog.notice("handleOpenURL \(url.absoluteString, privacy: .public)")
        switch route {
        case .video(let videoID):
            // Use video ID as placeholder title during UI testing so player.titleLabel
            // has non-empty text and is visible to XCTest in the AX tree from the moment
            // the player opens, before the API call returns the real title.
            let isUITesting = ProcessInfo.processInfo.arguments.contains("--uitesting")
            openVideo(Video(id: videoID, title: isUITesting ? videoID : "", channelTitle: ""))
        case .channel(let channelID):
            leaveFullScreenPlayer()
            NotificationCenter.default.post(
                name: Notification.Name("com.smarttube.openChannel"), object: nil,
                userInfo: ["channelId": channelID, "channelTitle": ""])
        case .search(let query):
            leaveFullScreenPlayer()
            NotificationCenter.default.post(name: .smartTubeOpenSearch, object: nil, userInfo: ["query": query])
        case .section(let type):
            leaveFullScreenPlayer()
            NotificationCenter.default.post(
                name: .smartTubeOpenSection, object: nil, userInfo: ["section": type.rawValue])
        case .playWatchLater:
            Task { @MainActor in
                // Needs a signed-in account; otherwise show the Watch Later section, which
                // explains that.
                guard let first = try? await api.fetchPlaylistVideos(playlistId: "WL").videos.first else {
                    handleOpenURL(SmartTubeRoute.section(.watchLater).url)
                    return
                }
                var video = first
                video.playlistId = "WL"
                video.playlistIndex = 0
                openVideo(video)
            }
        case .continueWatching:
            // The player resumes from the saved position (VideoStateStore).
            if let last = LocalWatchHistoryStore.shared.videos.first {
                openVideo(last)
            } else {
                handleOpenURL(SmartTubeRoute.section(.history).url)
            }
        case .addToWatchLater(let videoID):
            clearPendingHandoffKey(Self.pendingWatchLaterKey)
            performAddToWatchLater(videoID: videoID)
        case .addToQueue(let videoID):
            clearPendingHandoffKey(Self.pendingQueueKey)
            performAddToQueue(videoID: videoID)
        case .addRSSFeed(let feedURL):
            clearPendingHandoffKey(Self.pendingRSSFeedKey)
            performAddRSSFeed(feedURL)
        }
    }

    @MainActor
    private func openVideo(_ video: Video) {
        #if os(iOS)
        // While a full-screen player is up, UIKit has removed the main SwiftUI view from the
        // window and its updates are paused, so MainTabView's onChange(of: deepLinkedVideo)
        // would not run until the player closed: a widget / Share Extension link opened
        // while watching did nothing. Route straight to the player instead.
        if playerStateStore.presentation == .fullScreen || tosPlayerStateStore.presentation == .fullScreen {
            playerRouter.open(video: video, api: api)
        } else {
            browseViewModel.deepLinkedVideo = video
        }
        #else
        browseViewModel.deepLinkedVideo = video
        #endif

        // Clear the pending key (App Group + standard fallback) so consumePendingVideoID()
        // does not replay this video on the next cold start. When the app is already active,
        // scenePhase never transitions to .active, so the onChange handler never fires —
        // handleOpenURL is the only thing that runs, and it must clean up the key itself.
        SharedAppGroup.clearPendingValue(forKey: Self.pendingKey)
    }

    // MARK: - Handoff actions (Share Extension / App Intents)

    /// Clears a legacy App Group pending value once the equivalent URL action route is
    /// handled, so a fallback write cannot replay the same action on the next activation.
    @MainActor
    private func clearPendingHandoffKey(_ key: String) {
        guard let defaults = UserDefaults(suiteName: Self.appGroup) else { return }
        defaults.removeObject(forKey: key)
        defaults.synchronize()
    }

    @MainActor
    private func performAddToWatchLater(videoID: String) {
        let token = authService.accessToken
        guard let token else {
            #if os(iOS)
            watchLaterAlert = WatchLaterAlert(
                title: "Sign In Required",
                message: "Please sign in to save videos to Watch Later."
            )
            #endif
            return
        }
        Task {
            // On cold start the authService onChange Task that calls api.setAuthToken
            // may not have run yet. Set the token explicitly here so the API call
            // always has credentials regardless of Task scheduling order.
            await api.setAuthToken(token)
            do {
                try await api.addToWatchLater(videoId: videoID)
                WatchLaterMembershipStore.shared.markSaved(videoID)
                #if os(iOS)
                watchLaterAlert = WatchLaterAlert(
                    title: "Saved to Watch Later",
                    message: "The video was added to your Watch Later playlist."
                )
                #endif
            } catch {
                #if os(iOS)
                watchLaterAlert = WatchLaterAlert(
                    title: "Could Not Save",
                    message: error.localizedDescription
                )
                #endif
                Self.deepLinkLog.error(
                    "addToWatchLater failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    @MainActor
    private func performAddToQueue(videoID: String) {
        Task {
            await CurrentQueueStore.shared.append(Video(id: videoID, title: "", channelTitle: ""))
            #if os(iOS)
            await SpotlightIndexer.shared.syncCurrentQueue()
            #endif
        }
    }

    @MainActor
    private func performAddRSSFeed(_ feedURL: URL) {
        Task {
            let title = RSSFeedInfo.channelId(from: feedURL).map { "Channel \($0)" } ?? "RSS Feed"
            let feed = RSSFeedInfo(title: title, feedURL: feedURL)
            await RSSFeedStore.shared.addFeed(feed)
        }
    }

    #if os(iOS)
    @MainActor
    private func syncSpotlightHistory() {
        let enabled = settingsStore.settings.historyState == .enabled
        SpotlightIndexer.shared.syncHistory(enabled ? LocalWatchHistoryStore.shared.videos : [])
    }

    @MainActor
    private func syncSpotlightWatchLaterAndQueue() {
        let watchLater = WatchLaterMembershipStore.shared.recentlySavedVideos(within: .greatestFiniteMagnitude)
        SpotlightIndexer.shared.syncWatchLater(watchLater)
        Task { @MainActor in
            await SpotlightIndexer.shared.syncCurrentQueue()
        }
    }
    #endif

    /// Search, section and channel routes navigate the tabs underneath the player, so a
    /// full-screen player shrinks to the mini player (playback continues).
    @MainActor
    private func leaveFullScreenPlayer() {
        #if os(iOS)
        if tosPlayerStateStore.presentation == .fullScreen { tosPlayerStateStore.minimize() }
        if playerStateStore.presentation == .fullScreen { playerStateStore.minimize() }
        #endif
    }

    // MARK: - App Group pending video (from Share Extension)

    @MainActor
    private func consumePendingVideoID() {
        // Consumes from the App Group container or the standard UserDefaults
        // fallback (when the App Group entitlement/container is unavailable) and
        // clears both so a cold-start notification tap cannot open the video twice.
        guard let videoID = SharedAppGroup.consumePendingValue(forKey: Self.pendingKey) else {
            return
        }
        browseViewModel.deepLinkedVideo = Video(id: videoID, title: "", channelTitle: "")
    }

    // MARK: - App Group Watch Later queue (from Share Extension)

    #if os(iOS)
    @MainActor
    private func consumePendingWatchLaterID() {
        guard let defaults = UserDefaults(suiteName: Self.appGroup),
            let videoID = defaults.string(forKey: Self.pendingWatchLaterKey),
            !videoID.isEmpty
        else { return }

        defaults.removeObject(forKey: Self.pendingWatchLaterKey)
        defaults.synchronize()
        performAddToWatchLater(videoID: videoID)
    }

    @MainActor
    private func consumePendingQueueVideoID() {
        guard let defaults = UserDefaults(suiteName: Self.appGroup),
            let videoID = defaults.string(forKey: Self.pendingQueueKey),
            !videoID.isEmpty
        else { return }

        defaults.removeObject(forKey: Self.pendingQueueKey)
        defaults.synchronize()
        performAddToQueue(videoID: videoID)
    }
    #endif

    // MARK: - App Group pending RSS feed (from Share Extension)

    @MainActor
    private func consumePendingRSSFeedURL() {
        guard let defaults = UserDefaults(suiteName: Self.appGroup),
            let urlString = defaults.string(forKey: Self.pendingRSSFeedKey),
            !urlString.isEmpty,
            let feedURL = URL(string: urlString)
        else { return }

        defaults.removeObject(forKey: Self.pendingRSSFeedKey)
        defaults.synchronize()
        performAddRSSFeed(feedURL)
    }

    /// Handles `--uitesting-deeplink-video=<id>` launch argument.
    ///
    /// Simulates `OpenYouTubeVideoIntent.perform()` firing `smarttube://video/<id>`
    /// by re-opening the URL through `UIApplication.shared.open(_:)`. This goes through
    /// the registered `onOpenURL` handler, which fires after the view hierarchy is
    /// fully set up — avoiding the timing issue of setting `deepLinkedVideo` directly
    /// during the initial scene-phase `.active` callback.
    @MainActor
    private func consumeDeepLinkFromLaunchArgs() {
        guard !deepLinkLaunchArgConsumed else { return }
        let args = ProcessInfo.processInfo.arguments
        guard let arg = args.first(where: { $0.hasPrefix("--uitesting-deeplink-video=") }) else { return }
        let videoID = String(arg.dropFirst("--uitesting-deeplink-video=".count))
        guard !videoID.isEmpty, let deepLink = URL(string: "smarttube://video/\(videoID)") else { return }
        deepLinkLaunchArgConsumed = true
        #if os(iOS)
        Task { @MainActor in
            // If the user is signed in but the access token is still being refreshed
            // (expired on cold start), wait up to 5 s for the proactive refresh to
            // finish before opening the video URL. Without this wait, exhaustiveRetry
            // runs with hasAuthToken=false and falls back to muxed-only quality,
            // causing DASH quality-switch tests to fail even on an authenticated simulator.
            if authService.isSignedIn, authService.accessToken == nil {
                for _ in 0..<50 {
                    try? await Task.sleep(nanoseconds: 100_000_000)  // 100 ms
                    if authService.accessToken != nil { break }
                }
            }
            let isUITesting = ProcessInfo.processInfo.arguments.contains("--uitesting")
            if isUITesting {
                // On cold-start simulator launches, UIApplication.shared.open() can
                // race against the view hierarchy not yet being fully mounted, causing
                // the URL to be silently dropped.  Set deepLinkedVideo directly instead,
                // with a brief 0.5 s settling delay so landscapePlayerCover is registered.
                // Use the video ID as the placeholder title so player.titleLabel has
                // non-empty text immediately (empty Text is pruned from the AX tree).
                try? await Task.sleep(nanoseconds: 500_000_000)  // 0.5 s
                browseViewModel.deepLinkedVideo = Video(id: videoID, title: videoID, channelTitle: "")
            } else {
                await UIApplication.shared.open(deepLink)
            }
        }
        #endif
    }

    // MARK: - Deferred launch work (ENG-04 startup fluidity)
    //
    // Non-critical work that used to block the launch / first-active path:
    // Home widget publisher attach side-effects, Spotlight re-indexing and
    // foreground notification polling. It now runs in a single cancellable
    // utility-priority task started after the scene first becomes active,
    // so the first interaction never waits behind it. Re-scheduling cancels
    // the previous run and bumps `deferredLaunchGeneration`; every step
    // re-checks the generation so a superseded or backgrounded run drops
    // out instead of finishing late. Backgrounding cancels the task.
    //
    // Deliberately NOT deferred (unchanged, synchronous where they were):
    // Firebase gating and auth token propagation (init + token onChanges),
    // UNUserNotificationCenter delegate setup (init), PlayerRemote.attach
    // (init; App Intents can cold-launch without an active scene), pending
    // deep-link/App Group consumption and BGTask scheduling (scenePhase
    // handler), and all sign-out Spotlight/widget clearing.
    //
    // Note: PerformanceSignposts has no generic deferred-work finish mark
    // (only launch→first-active, playback-first-frame, thumbnail and cache
    // events), so completion is recorded with an os.Logger note here
    // instead of abusing an unrelated signpost.

    @MainActor
    private func scheduleDeferredLaunchWork() {
        deferredLaunchTask?.cancel()
        deferredLaunchGeneration += 1
        let generation = deferredLaunchGeneration
        appEntryLog.notice(
            "deferred launch work scheduled (generation \(generation, privacy: .public))")
        deferredLaunchTask = Task(priority: .utility) { @MainActor in
            #if os(iOS)
            // Attach first so a Home load completing during the remaining
            // deferred steps still publishes to the widget. `attach(to:)` is
            // idempotent (its notification observers are registered once),
            // so re-scheduling on later foregroundings is safe.
            HomeWidgetPublisher.attach(to: browseViewModel)
            guard isDeferredLaunchWorkCurrent(generation) else { return }
            syncSpotlightHistory()
            syncSpotlightWatchLaterAndQueue()
            guard isDeferredLaunchWorkCurrent(generation) else { return }
            #endif
            await pollChannelNotifications(generation: generation)
            guard isDeferredLaunchWorkCurrent(generation) else { return }
            appEntryLog.notice(
                "deferred launch work completed (generation \(generation, privacy: .public))")
        }
    }

    @MainActor
    private func cancelDeferredLaunchWork() {
        guard deferredLaunchTask != nil else { return }
        deferredLaunchTask?.cancel()
        deferredLaunchTask = nil
        deferredLaunchGeneration += 1
        appEntryLog.notice("deferred launch work cancelled (backgrounding)")
    }

    @MainActor
    private func isDeferredLaunchWorkCurrent(_ generation: Int) -> Bool {
        !Task.isCancelled && generation == deferredLaunchGeneration
    }

    /// Foreground upload check (opt-in setting): polls subscribed + locally
    /// followed channels via RSS and posts local notifications for new videos.
    /// Runs as the last step of the deferred launch task; the
    /// generation/cancellation guards drop the run if the app backgrounded
    /// or a newer schedule superseded it while awaiting.
    @MainActor
    private func pollChannelNotifications(generation: Int) async {
        let local = await LocalSubscriptionStore.shared.allChannels()
        guard isDeferredLaunchWorkCurrent(generation) else { return }
        var channels = browseViewModel.subscribedChannels.map { (id: $0.id, title: $0.title) }
        for channel in local where !channels.contains(where: { $0.id == channel.id }) {
            channels.append((id: channel.id, title: channel.title))
        }
        if channels.isEmpty {
            // Subscriptions may not be loaded yet on cold start — fall back to the
            // persisted list so background polling has a usable channel snapshot.
            channels = ChannelNotificationSubscriptionStore.load().map { (id: $0.id, title: $0.title) }
        } else {
            ChannelNotificationSubscriptionStore.save(
                channels.map { ChannelNotificationChannel(id: $0.id, title: $0.title) })
        }
        await ChannelNotificationService.pollIfNeeded(
            channels: channels,
            enabled: settingsStore.settings.channelNotificationsEnabled
        )
        guard isDeferredLaunchWorkCurrent(generation) else { return }
        updateBackgroundNotificationRefreshSchedule()
    }

    /// Persists the current subscribed + local channel list for background refresh.
    @MainActor
    private func persistNotificationChannelsFromSources() async {
        let local = await LocalSubscriptionStore.shared.allChannels()
        var channels = browseViewModel.subscribedChannels.map {
            ChannelNotificationChannel(id: $0.id, title: $0.title)
        }
        var seen = Set(channels.map(\.id))
        for channel in local where seen.insert(channel.id).inserted {
            channels.append(ChannelNotificationChannel(id: channel.id, title: channel.title))
        }
        if !channels.isEmpty {
            ChannelNotificationSubscriptionStore.save(channels)
        }
    }

    /// Schedules or cancels the iOS BGAppRefreshTask based on settings, permission,
    /// persisted channels and the 15-minute throttle.
    @MainActor
    private func updateBackgroundNotificationRefreshSchedule() {
        #if os(iOS)
        let enabled = settingsStore.settings.channelNotificationsEnabled
        Task { @MainActor in
            let identifier = ChannelNotificationService.backgroundRefreshTaskIdentifier
            guard enabled else {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
                return
            }
            let plan = await ChannelNotificationService.backgroundRefreshPlan(enabled: true)
            guard plan.shouldSchedule, let earliest = plan.earliestBeginDate else {
                BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
                return
            }
            let request = BGAppRefreshTaskRequest(identifier: identifier)
            request.earliestBeginDate = earliest
            do {
                try BGTaskScheduler.shared.submit(request)
            } catch {
                appEntryLog.error(
                    "BGAppRefreshTask submit failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        #endif
    }

    /// Keeps the shared API/session-dependent surfaces in step when AuthService
    /// switches the active Google account (or falls back after sign-out).
    @MainActor
    private func handleActiveAccountChange() {
        Task { @MainActor in
            let token = authService.accessToken
            let sapisid = authService.sapisid
            #if os(iOS)
            playerStateStore.vm.updateAuthToken(token)
            SpotlightIndexer.shared.syncChannels([])
            SpotlightIndexer.shared.syncWatchLater([])
            SpotlightIndexer.shared.syncQueue([])
            HomeWidgetPublisher.publish([])
            #endif
            await api.setAuthToken(token)
            await api.setSAPISID(sapisid)
            await browseViewModel.updateAuthToken(token)
            #if os(iOS)
            if authService.isSignedIn, !browseViewModel.subscribedChannels.isEmpty {
                SpotlightIndexer.shared.syncChannels(browseViewModel.subscribedChannels)
            }
            syncSpotlightWatchLaterAndQueue()
            #endif
            // Reload HomeView/BrowseView feed VMs and return to Home after the API
            // token is in place (keeps activeChannelDidChange behavior).
            NotificationCenter.default.post(name: .activeChannelDidChange, object: nil)
        }
    }

    /// Handles `--uitesting-inject-queue-video-ids=<id1,id2,...>` launch argument.
    ///
    /// Populates `CurrentQueueStore` with the given video IDs in order so UI tests
    /// can exercise queue auto-advance and prefetch behaviour without navigating
    /// through the full Library UI. The first video is also opened via deeplink
    /// so the player starts automatically. Fires only once per launch.
    private func consumeQueueInjectFromLaunchArgs() {
        guard !queueInjectConsumed else { return }
        let args = ProcessInfo.processInfo.arguments
        guard let arg = args.first(where: { $0.hasPrefix("--uitesting-inject-queue-video-ids=") }) else { return }
        let raw = String(arg.dropFirst("--uitesting-inject-queue-video-ids=".count))
        let ids = raw.split(separator: ",").map(String.init).filter { !$0.isEmpty }
        guard !ids.isEmpty else { return }
        queueInjectConsumed = true
        Task {
            // Use the video ID as a placeholder title so player.titleLabel is non-empty
            // from the moment each video starts loading. This allows UI tests to detect
            // video transitions via title changes (prevLabel != currentLabel) even before
            // the real title arrives from the /player API response.
            let videos = ids.map { Video(id: $0, title: $0, channelTitle: "") }
            await CurrentQueueStore.shared.replaceAll(with: videos)
            // Use videoAt(index: 0) so the Video carries the queue playlistId and
            // playlistIndex — required for the prefetch trigger in load(video:).
            if let firstQueued = await CurrentQueueStore.shared.videoAt(index: 0) {
                await MainActor.run {
                    browseViewModel.deepLinkedVideo = firstQueued
                }
            }
        }
    }

    /// Handles `--uitesting-pending-video=<id>` launch argument.
    ///
    /// Simulates the App Group path: `consumePendingVideoID()` reads `pendingVideoID`
    /// from `UserDefaults(suiteName: appGroup)` after the Share Extension writes it.
    /// In XCUITest the test process cannot write to a shared app group container, so
    /// this launch argument exercises the same `browseViewModel.deepLinkedVideo` code
    /// path without touching UserDefaults at all. Fires only once per launch.
    @MainActor
    private func consumePendingVideoFromLaunchArgs() {
        guard !pendingVideoArgConsumed else { return }
        let args = ProcessInfo.processInfo.arguments
        guard let arg = args.first(where: { $0.hasPrefix("--uitesting-pending-video=") }) else { return }
        let videoID = String(arg.dropFirst("--uitesting-pending-video=".count))
        guard !videoID.isEmpty else { return }
        pendingVideoArgConsumed = true
        browseViewModel.deepLinkedVideo = Video(id: videoID, title: "", channelTitle: "")
    }

    /// Handles `--uitesting-deeplink-channel=<channelId>` launch argument.
    ///
    /// Posts `.openChannel` via NotificationCenter so the active navigation host
    /// (HomeView, BrowseView, or PlaylistView) pushes `ChannelView` directly,
    /// bypassing the need to navigate through the player or search results.
    /// Fires only once per launch so repeated `.active` transitions are no-ops.
    @MainActor
    private func consumeChannelDeepLinkFromLaunchArgs() {
        guard !channelDeepLinkConsumed else { return }
        let args = ProcessInfo.processInfo.arguments
        guard let arg = args.first(where: { $0.hasPrefix("--uitesting-deeplink-channel=") }) else { return }
        let channelID = String(arg.dropFirst("--uitesting-deeplink-channel=".count))
        guard !channelID.isEmpty else { return }
        channelDeepLinkConsumed = true
        // Wrap in a Task to yield one run-loop tick so the HomeView's
        // onReceive(.openChannel) handler is registered before the notification fires.
        Task { @MainActor in
            NotificationCenter.default.post(
                name: Notification.Name("com.smarttube.openChannel"),
                object: nil,
                userInfo: ["channelId": channelID, "channelTitle": ""]
            )
        }
    }

    /// Handles `--uitesting-botguard-probe=<videoId>` launch argument.
    ///
    /// Runs the full BotGuardClient pipeline (Phases 1-5) for the given videoId in a
    /// background task and logs the result. Intended for testing the WAA Create
    /// descramble fix (Option A) without wiring BotGuardClient into the production
    /// playback path.
    ///
    /// Log signatures to look for (AGENT-POST-RUN-CHECK):
    ///   Phase 1 ✅  "[BotGuard] challenge ok, globalName='...' jsLen=..."
    ///   Full ✅     "[BotGuardProbe] ✅ PIPELINE COMPLETE tokenLen=... videoId=..."
    ///   Full ❌     "[BotGuardProbe] ❌ PIPELINE FAILED error=... videoId=..."
    @MainActor
    private func consumeBotGuardProbeFromLaunchArgs() {
        let args = ProcessInfo.processInfo.arguments
        guard let arg = args.first(where: { $0.hasPrefix("--uitesting-botguard-probe=") }) else { return }
        let videoID = String(arg.dropFirst("--uitesting-botguard-probe=".count))
        guard !videoID.isEmpty else { return }
        // Use fully-qualified os.Logger to avoid type ambiguity with SmartTubeIOS imports.
        let probeLog = os.Logger(subsystem: appSubsystem, category: "BotGuardProbe")
        probeLog.notice("[BotGuardProbe] 🔵 starting probe for videoId=\(videoID)")
        Task.detached {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            let resultURL = docs?.appendingPathComponent("bg_probe_result.txt")
            // Write "started" immediately so we know the task launched.
            try? "STARTED\nvideoId=\(videoID)\n".write(to: resultURL!, atomically: true, encoding: .utf8)
            let client = BotGuardClient()
            do {
                let token = try await client.token(for: videoID)
                let hasMinter = client.lastRunHasMinter
                let itLen = client.lastRunIntegrityTokenLen
                probeLog.notice(
                    "[BotGuardProbe] ✅ PIPELINE COMPLETE tokenLen=\(token.count) hasMinter=\(hasMinter) integrityTokenLen=\(itLen) videoId=\(videoID)"
                )
                if let url = resultURL {
                    let result =
                        "SUCCESS\ntokenLen=\(token.count)\nhasMinter=\(hasMinter)\nintegrityTokenLen=\(itLen)\nvideoId=\(videoID)\n"
                    try? result.write(to: url, atomically: true, encoding: .utf8)
                }
            } catch {
                probeLog.notice(
                    "[BotGuardProbe] ❌ PIPELINE FAILED error=\(String(describing: error)) videoId=\(videoID)")
                if let url = resultURL {
                    let result = "FAILED\nerror=\(error)\nvideoId=\(videoID)\n"
                    try? result.write(to: url, atomically: true, encoding: .utf8)
                }
            }
        }
    }

    // MARK: - Stub data for UI testing

    /// Resolves the `[Video]` list used when launched with `--uitesting-shorts`.
    ///
    /// If the launch argument `--uitesting-shorts-ids=ID1,ID2,ID3` is present the
    /// returned videos use those real YouTube Short video IDs, allowing tests that
    /// verify actual playback (e.g. no error banner) to load real streams without
    /// navigating through the full app.
    ///
    /// If no custom IDs are provided the default `stubShorts` (fake IDs) are used,
    /// which is fine for tests that only exercise player UI (index label, swipes,
    /// controls overlay) and don't care about real video loading.
    static func shortsForUITesting() -> [Video] {
        let args = ProcessInfo.processInfo.arguments
        guard let idsArg = args.first(where: { $0.hasPrefix("--uitesting-shorts-ids=") }) else {
            return stubShorts
        }
        let raw = String(idsArg.dropFirst("--uitesting-shorts-ids=".count))
        let ids = raw.split(separator: ",").map(String.init).filter { !$0.isEmpty }
        guard !ids.isEmpty else { return stubShorts }
        return ids.enumerated().map { idx, id in
            Video(
                id: id, title: "Short \(idx + 1)", channelTitle: "Test Channel",
                channelId: "UCBcRF18a7Qf58cCRy5xuWwQ", isShort: true)
        }
    }

    static let stubShorts: [Video] = [
        Video(id: "short-1", title: "Short One", channelTitle: "Channel A", isShort: true),
        Video(id: "short-2", title: "Short Two", channelTitle: "Channel B", isShort: true),
        Video(id: "short-3", title: "Short Three", channelTitle: "Channel C", isShort: true),
    ]
}
