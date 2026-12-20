import OSLog
import SmartTubeIOSCore
import SwiftUI

private let rootLog = Logger(subsystem: appSubsystem, category: "RootView")

// MARK: - RootView
//
// Entry point that decides whether to show the main tab UI or the
// sign-in screen.  On macOS it uses a sidebar-based navigation.

public struct RootView: View {
    @Environment(AuthService.self) private var auth
    @Environment(SettingsStore.self) private var store
    @Environment(BrowseViewModel.self) private var browseVM
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Shared download service — observed here so the completion alert is shown
    /// at a stable level unaffected by context menu dismiss animations on cards.
    #if ENABLE_DOWNLOADS
    @Environment(VideoDownloadService.self) private var cardDownloadService
    #endif
    @State private var cardDownloadAlertItem: DownloadAlertItem?
    @State private var isLandscapeLayout = false
    /// `nil` until the cold-start lock decision has run, preventing a flash of
    /// unlocked content before `onAppear` evaluates the app lock.
    @State private var isAppLocked: Bool?
    @State private var wasBackgrounded = false
    @State private var showOnboarding = false
    #if os(iOS)
    @State private var showIntro = true
    #endif

    public init() {}

    private var theme: AppTheme {
        AppTheme.resolve(themeName: store.settings.themeName, systemScheme: colorScheme)
    }

    private var suppressesOnboardingForUITesting: Bool {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--uitesting-show-onboarding") || args.contains("--show-onboarding") {
            return false
        }
        if args.contains("--uitesting") || args.contains(where: { $0.hasPrefix("--uitesting-") }) {
            return true
        }
        let env = ProcessInfo.processInfo.environment
        if env["XCTestConfigurationFilePath"] != nil
            || env["XCTestBundlePath"] != nil
            || env["XCTestSessionIdentifier"] != nil
        {
            return true
        }
        return false
    }

    public var body: some View {
        // Explicitly read cardDownloadService.state in body so SwiftUI's
        // @Observable tracking engine registers this view as a subscriber.
        // Without this, onChange(of: cardDownloadService.state) may not fire
        // when the state changes on an environment-injected @Observable object.
        #if ENABLE_DOWNLOADS
        let _ = cardDownloadService.state
        #endif
        Group {
            if isAppLocked == true {
                AppLockView(expectedHash: store.settings.settingsPINHash ?? "") {
                    DesignTokens.Motion.perform(
                        reduceMotion: reduceMotion,
                        animation: .easeInOut(duration: 0.2)
                    ) {
                        isAppLocked = false
                    }
                }
            } else if isAppLocked == false {
                rootContent
            } else {
                theme.background.ignoresSafeArea()
            }
        }
        .tint(store.settings.accentColor.color)
        .environment(\.appTheme, theme)
        .preferredColorScheme(store.settings.themeName.colorScheme)
        .background(theme.background.ignoresSafeArea())
        .onAppear {
            if isAppLocked == nil {
                isAppLocked = AppLockPolicy.shouldLockOnColdStart(
                    appLockEnabled: store.settings.appLockEnabled,
                    pinHash: store.settings.settingsPINHash
                )
            }
            if isAppLocked == false, !store.settings.hasCompletedOnboarding, !suppressesOnboardingForUITesting {
                showOnboarding = true
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .background:
                wasBackgrounded = true
            case .active:
                if wasBackgrounded {
                    wasBackgrounded = false
                    if AppLockPolicy.shouldLockOnActivation(
                        appLockEnabled: store.settings.appLockEnabled,
                        pinHash: store.settings.settingsPINHash,
                        wasBackgrounded: true
                    ) {
                        isAppLocked = true
                    }
                }
            default:
                break
            }
        }
        .onChange(of: isAppLocked) { _, locked in
            if locked == false, !store.settings.hasCompletedOnboarding, !suppressesOnboardingForUITesting {
                showOnboarding = true
            }
        }
        .onChange(of: store.settings.hasCompletedOnboarding) { _, completed in
            if !completed, isAppLocked == false, !suppressesOnboardingForUITesting {
                showOnboarding = true
            }
        }
        #if os(macOS)
        .sheet(isPresented: $showOnboarding) {
            OnboardingView {
                showOnboarding = false
            }
            .environment(store)
            .frame(minWidth: 560, minHeight: 620)
        }
        #else
        .fullScreenCover(isPresented: $showOnboarding) {
            OnboardingView {
                showOnboarding = false
            }
            .environment(store)
        }
        #endif
        #if !os(tvOS) && ENABLE_DOWNLOADS
        .onChange(of: cardDownloadService.state) { _, newState in
            switch newState {
            case .done:
                cardDownloadAlertItem = DownloadAlertItem(
                    title: String(localized: "Saved to Gallery", bundle: .module),
                    message: String(localized: "Video has been saved to your Photos library.", bundle: .module)
                )
                cardDownloadService.reset()
            case .failed(let reason):
                cardDownloadAlertItem = DownloadAlertItem(
                    title: String(localized: "Download Failed", bundle: .module),
                    message: reason
                )
                cardDownloadService.reset()
            default:
                break
            }
        }
        .alert(
            cardDownloadAlertItem?.title ?? "",
            isPresented: Binding(
                get: { cardDownloadAlertItem != nil },
                set: { if !$0 { cardDownloadAlertItem = nil } }
            ),
            presenting: cardDownloadAlertItem
        ) { _ in
            Button("OK") { cardDownloadAlertItem = nil }
        } message: { item in
            Text(item.message)
        }
        #endif
    }

    @ViewBuilder
    private var rootContent: some View {
        @Bindable var browseVM = browseVM
        Group {
            #if os(tvOS)
            MainTVTabView()
            #elseif os(macOS)
            MainSidebarView()
            #else
            MainTabView()
            #endif
        }
        .environment(\.isLandscapeLayout, isLandscapeLayout)
        .onGeometryChange(for: Bool.self) {
            $0.size.width > $0.size.height
        } action: {
            isLandscapeLayout = $0
        }
        #if os(iOS)
        .overlay { introOverlay }
        // Deep link is handled by MainTabView.onChange(of: browseVM.deepLinkedVideo)
        // which calls playerRouter.open(video:api:). No landscapePlayerCover needed here.
        #elseif !os(macOS) && !os(tvOS)
        .fullScreenCover(item: $browseVM.deepLinkedVideo) { video in
            PlayerView(video: video, api: api)
            .environment(store)
            .environment(auth)
        }
        #endif
    }

    #if os(iOS)
    /// Geanimeerde meerfasige Liquid Glass intro bij het opstarten (tikken = direct overslaan).
    private var introOverlay: some View {
        Group {
            if showIntro {
                TufeinAnimatedSplashView(
                    background: theme.background
                ) {
                    DesignTokens.Motion.perform(
                        reduceMotion: reduceMotion,
                        animation: .easeInOut(duration: 0.42)
                    ) {
                        showIntro = false
                    }
                }
                .transition(.opacity.combined(with: .scale(scale: 1.08)))
            }
        }
    }
    #endif

}

// MARK: - AppSection

enum AppSection: String, CaseIterable, Identifiable {
    case home = "Home"
    case search = "Search"
    case library = "Library"
    case settings = "Settings"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .home: return AppSymbol.home
        case .search: return AppSymbol.search
        case .library: return AppSymbol.library
        case .settings: return AppSymbol.settings
        }
    }

    @MainActor @ViewBuilder
    func destination(api: InnerTubeAPI) -> some View {
        switch self {
        case .home: HomeView(api: api)
        case .search: SearchView()
        case .library: LibraryView()
        case .settings: SettingsView()
        }
    }
}

// MARK: - Tab keyboard shortcuts (UX-07)

extension AppSection {
    /// Hardware-keyboard tab shortcut in tab order: ⌘1 Home, ⌘2 Search,
    /// ⌘3 Library, ⌘4 Settings. Command-only, so typing digits or "f" into a
    /// text field (e.g. Search) is never intercepted.
    var tabShortcutKey: Character {
        switch self {
        case .home: return "1"
        case .search: return "2"
        case .library: return "3"
        case .settings: return "4"
        }
    }

    /// Inverse of `tabShortcutKey`; `nil` for any key that is not a tab shortcut.
    static func section(forTabShortcutKey key: Character) -> AppSection? {
        allCases.first { $0.tabShortcutKey == key }
    }
}

// MARK: - MainTabView  (iOS / iPadOS)

// Propagates the bottom safe-area inset (tab bar + home indicator) from inside a
// NavigationStack tab to the enclosing MainTabView so the mini player overlay can
// be positioned exactly at the top of the tab bar without hard-coding its height.
private struct TabBarBottomInsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// UX-07: adopt the system adaptive tab style where the OS provides it.
/// `.sidebarAdaptable` renders a sidebar in regular width (iPad / Stage
/// Manager) and a tab bar in compact width (iPhone), so iPhone layout is
/// unchanged. Deployment targets are iOS 17 / macOS 14 / tvOS 17, where the
/// style does not exist — the guard keeps the plain TabView there (iPad on
/// iOS 17 keeps today's bottom tab bar). This deliberately stays a `TabView`
/// (no parallel NavigationSplitView root) so selection, `.tag`s, tab
/// accessibility identifiers and UI-test navigation state are identical in
/// both styles.
private struct AdaptiveSidebarTabStyle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, tvOS 18.0, *) {
            content.tabViewStyle(.sidebarAdaptable)
        } else {
            content
        }
    }
}

/// Invisible ⌘1–⌘4 / ⌘F shortcut buttons (UX-07).
///
/// Zero-frame, hit-testing-disabled and accessibility-hidden, so they never
/// appear in the accessibility tree or affect UI-test element queries. They
/// only register hardware-keyboard equivalents. All shortcuts use the
/// Command modifier alone, so plain typing (including in the Search field)
/// is unaffected. `keyboardShortcut` is unavailable on tvOS, where this
/// shell is not used anyway (`MainTVTabView` has its own navigation), so the
/// buttons compile out there.
private struct TabKeyboardShortcutButtons: View {
    var onSelectSection: (AppSection) -> Void
    var onSearch: () -> Void

    var body: some View {
        #if os(tvOS)
        EmptyView()
        #else
        Group {
            ForEach(AppSection.allCases) { section in
                Button {
                    onSelectSection(section)
                } label: {
                    EmptyView()
                }
                .keyboardShortcut(KeyEquivalent(section.tabShortcutKey), modifiers: .command)
                .accessibilityHidden(true)
            }
            Button {
                onSearch()
            } label: {
                EmptyView()
            }
            .keyboardShortcut("f", modifiers: .command)
            .accessibilityHidden(true)
        }
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        #endif
    }
}

// Pipeline exclusivity for the two full-screen covers lives in
// TOSPlayerStateStore.swift (`PlayerPipelineExclusivityPolicy` +
// `MainTabView.stopOtherPipelineIfNeeded`) — see the `onChange` guards
// next to the covers below for why it exists.

struct MainTabView: View {
    @State private var searchVM = SearchViewModel()
    @State private var selectedTab: AppSection = .home
    @State private var tabBarBottomInset: CGFloat = 0
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(SettingsStore.self) private var store
    #if os(iOS)
    @Environment(PlayerStateStore.self) private var playerState
    @Environment(TOSPlayerStateStore.self) private var tosState
    @Environment(PlayerRouter.self) private var playerRouter
    @Environment(BrowseViewModel.self) private var browseVM
    #endif

    // `maximumSidebarBottomInset` / `resolvedMiniPlayerBottomInset` live in
    // the MainTabView extension in TOSPlayerStateStore.swift (pure section).

    /// Mini-player spacer height. In compact width (and on iOS 17 fallback,
    /// where regular-width iPad still shows a bottom tab bar) this is the
    /// captured tab-bar inset unchanged. In sidebar mode it is the capped
    /// home-indicator inset, so the mini player sits at the safe-area bottom
    /// of the detail column with no phantom tab-bar space. Needs a device
    /// check on iPadOS 18+ sidebar / split-view widths (see limitations).
    private var effectiveTabBarBottomInset: CGFloat {
        let sidebarAdaptableAvailable: Bool = {
            if #available(iOS 18.0, macOS 15.0, tvOS 18.0, *) { return true }
            return false
        }()
        return Self.resolvedMiniPlayerBottomInset(
            captured: tabBarBottomInset,
            isRegularWidth: horizontalSizeClass == .regular,
            sidebarAdaptableAvailable: sidebarAdaptableAvailable)
    }

    var body: some View {
        #if os(iOS)
        // Read these in body so SwiftUI's @Observable tracker registers the dependency.
        // If only accessed inside the Binding.get closure, changes won't trigger a body re-render
        // and updateUIViewController won't be called, so the cover never dismisses.
        let fullScreenVideo: Video? = playerState.presentation == .fullScreen ? playerState.currentVideo : nil
        let _ = rootLog.notice(
            "[MainTabView] body re-render — presentation=\(String(describing: playerState.presentation)) fullScreenVideo=\(fullScreenVideo?.id ?? "nil")"
        )
        let fullScreenBinding = Binding<Video?>(
            get: { fullScreenVideo },
            set: { newValue in
                // Only transition to mini player when the cover is dismissed while
                // presentation is still .fullScreen. If stop() already moved us to
                // .hidden, the async onDismiss callback must not resurrect the mini
                // player by calling minimize() — that is the race condition that
                // caused the mini-player X button to unexpectedly restore fullscreen.
                guard newValue == nil, playerState.presentation == .fullScreen else { return }
                playerState.minimize()
            }
        )
        // TOS full-screen cover binding — mirrors the AVPlayer binding above.
        // When the user swipes down or the system dismisses the cover while TOS is
        // still in .fullScreen, this setter calls minimize() so audio continues in
        // TOSMiniPlayerView. If tosState.stop() already moved us to .hidden the
        // setter is a no-op (guard prevents spurious minimize).
        let tosFullScreenVideo: Video? = tosState.presentation == .fullScreen ? tosState.currentVideo : nil
        let tosFullScreenBinding = Binding<Video?>(
            get: { tosFullScreenVideo },
            set: { newValue in
                guard newValue == nil, tosState.presentation == .fullScreen else { return }
                tosState.minimize()
            }
        )
        #endif
        TabView(selection: $selectedTab) {
            ForEach(AppSection.allCases) { section in
                NavigationStack { section.destination(api: api) }
                    // Capture the bottom safe-area inset as seen from inside the tab
                    // (UITabBarController sets this to tab-bar height + home-indicator).
                    // The value is propagated up to tabBarBottomInset via PreferenceKey
                    // so the mini-player overlay can be positioned above the tab bar.
                    .background {
                        GeometryReader { geo in
                            Color.clear
                                .preference(
                                    key: TabBarBottomInsetKey.self,
                                    value: geo.safeAreaInsets.bottom
                                )
                        }
                    }
                    // In sidebar mode (UX-07) the captured inset collapses to the
                    // home-indicator inset only — `effectiveTabBarBottomInset`
                    // additionally caps any stale tab-bar-sized value.
                    .tabItem {
                        Label {
                            Text(LocalizedStringKey(section.rawValue), bundle: .module)
                        } icon: {
                            Image(systemName: section.icon)
                        }
                    }
                    .tag(section)
                    .accessibilityIdentifier(AccessibilityID.MainTab.section(section.rawValue))
            }
        }
        // UX-07: sidebar in regular width / tab bar in compact width on
        // iOS 18+; plain TabView below that (see AdaptiveSidebarTabStyle).
        // `TabBarLiquidGlassConfigurator` below simply finds no UITabBar in
        // sidebar mode and no-ops; it applies again when compact width returns.
        .modifier(AdaptiveSidebarTabStyle())
        .onPreferenceChange(TabBarBottomInsetKey.self) { tabBarBottomInset = $0 }
        #if os(iOS)
        .background(TabBarLiquidGlassConfigurator(disableLiquidGlass: store.settings.disableLiquidGlass))
        #endif
        // UX-07 keyboard navigation (⌘1–⌘4, ⌘F): tab shortcuts set the same
        // `selectedTab` selection the `.navigateToSearch` / `.smartTubeOpenSection`
        // receivers below use; ⌘F goes through the existing `.navigateToSearch`
        // notification path (posted by HomeView/LibraryView buttons) rather
        // than a parallel route. Safe while search is focused: Command-only.
        .background {
            TabKeyboardShortcutButtons(
                onSelectSection: { selectedTab = $0 },
                onSearch: {
                    NotificationCenter.default.post(name: .navigateToSearch, object: nil)
                })
        }
        .animation(
            DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeInOut(duration: 0.25)),
            value: selectedTab
        )
        .environment(searchVM)
        .onReceive(NotificationCenter.default.publisher(for: .navigateToSearch)) { _ in
            selectedTab = .search
        }
        .onReceive(NotificationCenter.default.publisher(for: .activeChannelDidChange)) { _ in
            selectedTab = .home
        }
        #if os(iOS)
        // App Intents / Spotlight (see AppEntry.handleOpenURL).
        .onReceive(NotificationCenter.default.publisher(for: .smartTubeOpenSearch)) { note in
            guard let query = note.userInfo?["query"] as? String else { return }
            selectedTab = .search
            searchVM.query = query
            // W15 integrator fix: Spotlight/App Intents submits respect Incognito too.
            searchVM.search(recordInHistory: !store.settings.incognitoModeEnabled)
        }
        // HomeView picks the section itself (it owns the chip selection).
        .onReceive(NotificationCenter.default.publisher(for: .smartTubeOpenSection)) { _ in
            selectedTab = .home
        }
        // Reserve vertical space so scrollable tab content is not hidden under the
        // mini player. Uses a transparent placeholder rather than the real MiniPlayerView
        // to avoid duplicating the PersistentPlayerHostView UIKit layer across tabs.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Reserve vertical space for whichever mini-player is visible so
            // scrollable content is not obscured (only one can be active at a time).
            // W8: kept unconditional on mini visibility — the mini views report
            // no docked/floating state, so a floating bar keeps this harmless
            // 72pt scroll padding instead of risking content under the docked bar.
            if playerState.presentation == .miniPlayer || tosState.presentation == .miniPlayer {
                Color.clear.frame(height: 72)
            }
        }
        // Render the single visible MiniPlayerView above the tab bar.
        // tabBarBottomInset = tab-bar height + home-indicator (e.g. 83 pt on Face ID
        // iPhones), read from inside the NavigationStack where UITabBarController has
        // already baked it into the safe area. The transparent passthrough spacer below
        // the mini player ensures tab-bar items remain tappable.
        // UX-07 sidebar mode has no bottom tab bar: `effectiveTabBarBottomInset`
        // (capped home-indicator inset) keeps the mini player at the safe-area
        // bottom of the detail column instead of floating over a phantom inset.
        //
        // W8 popup-host audit (layout-only; no docked/floating state lives here):
        // - The host is a full-area passthrough container, not a bottom slice
        //   sized to the bar. The bar VStack stays bottom-aligned inside it, so
        //   docked geometry is unchanged (bar directly above the inset spacer),
        //   while a bar that offsets itself internally (popup-drag) remains
        //   inside the host frame — and its hit region — at any on-screen
        //   position instead of rendering outside the old slice. `.clipped(false)`
        //   keeps an offset bar (and its shadow) from being cut at host bounds;
        //   the window edge remains the only clip. The container is always
        //   present and only its bar VStack is conditional, so the existing
        //   insertion/removal transitions still fire on the VStack itself.
        // - Passthrough: the full-area `Color.clear` layer and the inset spacer
        //   below the bar both have hit testing disabled and are siblings of
        //   the bar, so the bar stays hittable while tab content above it and
        //   tab-bar items below it remain tappable, exactly as before.
        // - Compact (tab bar, incl. Stage Manager narrow windows): spacer is
        //   the captured tab-bar inset. Regular sidebar (iOS 18+): spacer is
        //   the capped home-indicator inset via `resolvedMiniPlayerBottomInset`.
        //   Resizing across size classes re-docks the bar on the next pass; any
        //   drag offset is the child's own state and survives the resize.
        // - Fullscreen covers are applied after this overlay and still cover
        //   the host; the `presentation == .miniPlayer` guards render no bar
        //   while a player is full-screen, unchanged.
        // - The mini views report no docked/floating state (no environment or
        //   preference), so the 72pt bottom reservation above stays whenever a
        //   mini-player is visible, docked or floating. Contract for popup-drag:
        //   offsets are relative to this docked bottom-centre anchor (full-width
        //   today); releasing the reservation while floating would require the
        //   child to report that state here.
        // - W9: after a swipe-down pop-up start the app also selects the
        //   Home tab while the mini bar stays up (the pop-up start sites
        //   post `.smartTubeOpenSection`; the receiver above switches).
        //   The overlay is tab-independent — it hangs off MainTabView, not
        //   a per-tab NavigationStack — so the bar (and the 72pt
        //   reservation) keep working on Home, and a later expand presents
        //   the player cover over whichever tab is selected. Restore
        //   never forces a tab switch back.
        .overlay {
            ZStack(alignment: .bottom) {
                Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity).allowsHitTesting(false)
                // Only one mini-player can be active at a time: AVPlayer and TOS are
                // mutually exclusive (onChange stops the other before starting the new one).
                if playerState.presentation == .miniPlayer {
                    VStack(spacing: 0) {
                        MiniPlayerView()
                        Color.clear.frame(height: effectiveTabBarBottomInset).allowsHitTesting(false)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .animation(
                        DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeInOut(duration: 0.2)),
                        value: playerState.presentation
                    )
                } else if tosState.presentation == .miniPlayer {
                    VStack(spacing: 0) {
                        TOSMiniPlayerView()
                        Color.clear.frame(height: effectiveTabBarBottomInset).allowsHitTesting(false)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .animation(
                        DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeInOut(duration: 0.2)),
                        value: tosState.presentation
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped(antialiased: false)
        }
        .landscapePlayerCover(item: fullScreenBinding, dismissStore: playerState) { video in
            PlayerView(video: video, api: api)
        }
        // TOS player full-screen cover — presented when tosState.presentation == .fullScreen.
        // TOSPlayerView reads tosState from the environment (injected via AppEntry) so the
        // WKWebView that was created by TOSPlayerStateStore.play(video:api:) is reused here.
        //
        // onFallback (2026-07-12): AVPlayer is disabled on iOS — the AVPlayer branch in
        // PlayerRouter is gone, so calling playerRouter.open() from here would either
        // re-enter TOS (the same embed that just failed) or be a no-op. Either way it
        // hides the error from the user. Just log; the YouTube IFrame renders its own
        // error UI inside the WKWebView. The user closes the player manually (back button
        // → tosState.minimize) and re-taps the video to retry the embed.
        //
        // TEST-ONLY: when `--uitesting-inline-tos` is in launch args, the helper
        // uses a direct SwiftUI `.overlay` instead of `landscapePlayerCover`'s UIKit
        // modal. The cover-present animation hides the WKWebView in the test
        // simulator long enough that YouTube's 5s player-config check times out
        // (error 153). The inline path is full-bleed and the WKWebView is visible
        // from frame 1.
        .landscapePlayerCover(item: tosFullScreenBinding, dismissStore: tosState) { video in
            TOSPlayerView(video: video, api: api) {
                // #158: YouTube's bot check asks to sign in inside the embed, which can't
                // work there. The standard player plays with the app's own sign-in, so
                // this one error still falls back to it on iOS.
                if tosState.vm?.playerError == .signInRequired {
                    rootLog.notice(
                        "[RootView] TOS sign-in required for videoId=\(video.id) — opening the standard player")
                    tosState.markFallback(videoId: video.id)
                    playerRouter.open(video: video, api: api)
                    return
                }
                rootLog.notice(
                    "[RootView] TOS onFallback for videoId=\(video.id) — AVPlayer disabled, not routing away. User must close + re-tap to retry."
                )
            }
        }
        // W9 restore/close coherence for the two covers above: whichever
        // pipeline just entered full-screen stops the other pipeline if it
        // is still mini/full-screen (`stopOtherPipelineIfNeeded` in
        // TOSPlayerStateStore.swift). PlayerRouter already stops the other
        // on its paths, but direct opens bypass it (DownloadsView plays
        // AVPlayer without stopping a TOS mini-player), which would leave
        // the other pipeline's audio playing underneath this cover. The
        // stopped pipeline lands on .hidden, which the policy answers
        // with nil, so the handlers cannot ping-pong. Tab selection is
        // never touched: after a pop-up landing on Home (W9 §1) the Home
        // tab simply stays selected behind the cover.
        .onChange(of: playerState.presentation) { _, _ in
            stopOtherPipelineIfNeeded(changedPipeline: .avPlayer, avStore: playerState, tosStore: tosState)
        }
        .onChange(of: tosState.presentation) { _, _ in
            stopOtherPipelineIfNeeded(changedPipeline: .tos, avStore: playerState, tosStore: tosState)
        }
        .onChange(of: browseVM.deepLinkedVideo) { _, video in
            guard let video else { return }
            playerRouter.open(video: video, api: api)
            browseVM.deepLinkedVideo = nil
        }
        // UI-testing only: invisible button that re-opens the deeplink video in the
        // same session after stop() so testSecondOpenAfterStopPlays can verify the fix.
        // Uses the same browseVM.deepLinkedVideo path as the production deeplink, so
        // the full playerRouter.open() code path is exercised.
        .overlay(alignment: .bottomLeading) {
            let isUITesting = ProcessInfo.processInfo.arguments.contains("--uitesting")
            let deeplinkArg = ProcessInfo.processInfo.arguments
            .first(where: { $0.hasPrefix("--uitesting-deeplink-video=") })
            let deeplinkID: String? =
                deeplinkArg.map {
                    let id = String($0.dropFirst("--uitesting-deeplink-video=".count))
                    return id.isEmpty ? nil : id
                } ?? nil
            if isUITesting, let id = deeplinkID,
                playerState.presentation == .hidden, tosState.presentation == .hidden
            {
                Button {
                    browseVM.deepLinkedVideo = Video(id: id, title: "", channelTitle: "")
                } label: {
                    Color.clear.frame(width: 44, height: 44)
                }
                .accessibilityIdentifier(AccessibilityID.MainTab.uitestingReopenDeeplink)
            }
        }
        #endif
    }
}

// MARK: - MainTVTabView  (tvOS)
// Top-bar TabView is the Apple-recommended navigation pattern for Apple TV.
// Each tab contains a NavigationStack so drill-down is available within each section.

#if os(tvOS)
struct MainTVTabView: View {
    @State private var searchVM = SearchViewModel()
    @State private var selectedTab: AppSection = .home
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TabView(selection: $selectedTab) {
            ForEach(AppSection.allCases) { section in
                NavigationStack { section.destination(api: api) }
                    .tabItem {
                        Label {
                            Text(LocalizedStringKey(section.rawValue), bundle: .module)
                        } icon: {
                            Image(systemName: section.icon)
                        }
                    }
                    .tag(section)
                    // Match MainTabView (iOS): stable per-tab identifier for UI tests.
                    .accessibilityIdentifier(AccessibilityID.MainTab.section(section.rawValue))
            }
        }
        .animation(
            DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeInOut(duration: 0.25)),
            value: selectedTab
        )
        .environment(searchVM)
        .onReceive(NotificationCenter.default.publisher(for: .activeChannelDidChange)) { _ in
            selectedTab = .home
        }
        // W6 tvOS focus audit: Home/Library empty-state Search buttons post
        // `.navigateToSearch` on tvOS too (HomeView.feedEmptyState,
        // LibraryView.emptyLibraryView), but this shell never received it —
        // the buttons were dead ends. Mirror MainTabView's receiver.
        // No `.smartTubeOpenSearch`/`.smartTubeOpenSection` receivers here:
        // their only poster is AppEntry.handleOpenURL, which the tvOS scene
        // does not wire up (no onOpenURL), so there is no reachable defect.
        // Default focus needs no help either: the native tvOS TabView puts
        // initial focus on the tab bar and each tab's content owns its
        // `.focusSection()`s (e.g. HomeView), so no `.focusable` is added.
        .onReceive(NotificationCenter.default.publisher(for: .navigateToSearch)) { _ in
            selectedTab = .search
        }
    }
}
#endif

// MARK: - MainSidebarView  (macOS)

struct MainSidebarView: View {
    @Environment(AuthService.self) private var auth
    @Environment(BrowseViewModel.self) private var browseVM
    @Environment(SettingsStore.self) private var store
    @Environment(\.innerTubeAPI) private var api
    @State private var searchVM = SearchViewModel()

    @State private var selectedSection: AppSection? = .home
    /// Set when the IFrame player hits a fatal embed error on the current video so we
    /// drop through to the standard PlayerView for that video only. Cleared when the
    /// video changes.
    @State private var tosPlayerFallbackVideoId: String? = nil

    var body: some View {
        @Bindable var browseVM = browseVM
        ZStack {
            NavigationSplitView {
                List(AppSection.allCases, selection: $selectedSection) { section in
                    Label {
                        Text(LocalizedStringKey(section.rawValue), bundle: .module)
                    } icon: {
                        Image(systemName: section.icon)
                    }
                    .tag(section)
                }
                .navigationTitle("SmartTube")
                if auth.isSignedIn {
                    Divider()
                    HStack {
                        AsyncImage(url: auth.accountAvatarURL) { img in
                            img.resizable()
                        } placeholder: {
                            Color.gray
                        }
                        .frame(width: 28, height: 28)
                        .clipShape(Circle())
                        Text(auth.accountName ?? "Account")
                            .font(.subheadline)
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                }
            } detail: {
                NavigationStack { (selectedSection ?? .home).destination(api: api) }
            }
            .environment(searchVM)
            .onReceive(NotificationCenter.default.publisher(for: .activeChannelDidChange)) { _ in
                selectedSection = .home
            }
            .onReceive(NotificationCenter.default.publisher(for: .navigateToSearch)) { _ in
                selectedSection = .search
            }

            // Full-window player overlay — avoids macOS sheet coordinate issues that
            // prevent XCUITest click events from reaching controls inside a popover window.
            if let video = browseVM.deepLinkedVideo {
                #if os(macOS)
                let shouldUseTOS =
                    store.settings.useTOSPlayerOnMac
                    && tosPlayerFallbackVideoId != video.id
                if shouldUseTOS {
                    // TOS-compliant IFrame player experiment (macOS only, opt-in).
                    // Falls back to the standard PlayerView on embedding-disabled videos.
                    TOSPlayerView(video: video, api: api) {
                        // Mark this video ID so the guard above drops to PlayerView.
                        tosPlayerFallbackVideoId = video.id
                    }
                    // Recreate the TOS view (and its @State VM) per video so
                    // macOS Next/Previous navigation via deepLinkedVideo works.
                    .id(video.id)
                    .environment(store)
                    .environment(auth)
                    .environment(browseVM)
                    .ignoresSafeArea()
                } else {
                    PlayerView(video: video, api: api)
                        .environment(store)
                        .environment(auth)
                        .environment(browseVM)
                        .ignoresSafeArea()
                }
                #else
                PlayerView(video: video, api: api)
                    .environment(store)
                    .environment(auth)
                    .environment(browseVM)
                    .ignoresSafeArea()
                #endif
            }
        }
        // When a different video is opened, clear the per-video fallback guard so
        // the next video gets a fresh attempt through the TOS player.
        .onChange(of: browseVM.deepLinkedVideo?.id) { _, newId in
            if newId != tosPlayerFallbackVideoId {
                tosPlayerFallbackVideoId = nil
            }
        }
        // UX-07 keyboard navigation (⌘1–⌘4, ⌘F), mirroring MainTabView iPad:
        // macOS sidebar selection is the existing tab-selection path here.
        .background {
            TabKeyboardShortcutButtons(
                onSelectSection: { selectedSection = $0 },
                onSearch: { selectedSection = .search })
        }
    }
}
