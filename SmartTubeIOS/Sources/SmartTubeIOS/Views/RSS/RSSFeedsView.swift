import SmartTubeIOSCore
import SwiftUI

// MARK: - RSSFeedsView

/// Shows videos from all active user-added RSS feed subscriptions.
/// Mimics the queue/playlist layout (compact card list, newest-first).

struct RSSFeedsView: View {
    @Environment(SettingsStore.self) private var store
    @State private var vm = RSSFeedsViewModel()
    @State private var showAddFeed = false
    @State private var showManageFeeds = false
    // Large decorative glyph: no Typography role above title2, so it stays
    // @ScaledMetric (Dynamic Type-scaled, look unchanged); already a11y-hidden.
    @ScaledMetric(relativeTo: .largeTitle) private var emptyStateIconSize: CGFloat = 56

    #if os(iOS)
    @Environment(PlayerRouter.self) private var playerRouter
    #else
    @State private var selectedVideo: Video?
    #endif
    @Environment(\.innerTubeAPI) private var api

    var body: some View {
        VStack(spacing: 0) {
            #if os(iOS)
            // Inline header — shown because LibraryView hides the navigation bar globally.
            HStack {
                Text("RSS Feeds", bundle: .module)
                    .font(DesignTokens.Typography.headline)
                Spacer()
                Button {
                    showManageFeeds = true
                } label: {
                    Image(systemName: "list.bullet.indent")
                        .frame(
                            width: DesignTokens.Layout.minTapTarget,
                            height: DesignTokens.Layout.minTapTarget
                        )
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text("Manage RSS Feeds", bundle: .module))
                .accessibilityIdentifier(AccessibilityID.RSS.manageFeedsButton)
                Button {
                    showAddFeed = true
                } label: {
                    Image(systemName: "plus")
                        .frame(
                            width: DesignTokens.Layout.minTapTarget,
                            height: DesignTokens.Layout.minTapTarget
                        )
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text("Add RSS Feed", bundle: .module))
                .accessibilityIdentifier(AccessibilityID.RSS.addFeedButton)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            Divider()
            #endif

            Group {
                if vm.isLoading && vm.videos.isEmpty {
                    LoadingStateView(accessibilityID: AccessibilityID.RSS.loadingIndicator)
                } else if let error = vm.error, vm.videos.isEmpty {
                    LoadStateView(
                        title: "Couldn't Load RSS Feeds",
                        systemImage: AppSymbol.warning,
                        message: error.localizedDescription,
                        onRetry: { vm.load() },
                        onDismiss: { vm.error = nil },
                        accessibilityID: AccessibilityID.RSS.errorState
                    )
                } else if vm.videos.isEmpty {
                    emptyState
                } else {
                    videoList
                }
            }
        }
        .sheet(isPresented: $showAddFeed, onDismiss: { vm.load() }) {
            AddRSSFeedView()
        }
        .sheet(isPresented: $showManageFeeds, onDismiss: { vm.load() }) {
            ManageRSSFeedsView()
        }
        #if os(tvOS)
        .navigationDestination(item: $selectedVideo) { video in
            PlayerView(video: video, api: api)
        }
        #endif
        .task {
            vm.load()
        }
        .refreshable {
            vm.load()
        }
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: emptyStateIconSize))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("No RSS Feeds", bundle: .module)
                .font(DesignTokens.Typography.title)
            Text("Add a YouTube channel RSS feed to see videos here.", bundle: .module)
                .font(DesignTokens.Typography.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button {
                showAddFeed = true
            } label: {
                Label {
                    Text("Add RSS Feed", bundle: .module)
                } icon: {
                    Image(systemName: "plus")
                }
                .font(DesignTokens.Typography.buttonLabel)
            }
            .buttonStyle(.borderedProminent)
            .frame(minHeight: DesignTokens.Layout.minTapTarget)
            .accessibilityIdentifier(AccessibilityID.RSS.emptyAddFeedButton)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.RSS.emptyState)
    }

    // MARK: - Video List

    private var videoList: some View {
        let settings = store.settings
        let hideShorts = settings.hideShorts
        let hideLiveShorts = settings.hideLiveShorts
        let hideVideoPremieres = settings.hideVideoPremieres
        let filterPolicy = ContentFilterPolicy(settings: settings)
        let displayVideos = vm.videos
            .filter { !hideShorts || !$0.isShort }
            .filter { !hideLiveShorts || !($0.isLive && $0.isShort) }
            .filter { !hideVideoPremieres || !$0.isUpcoming }
            .filter { !filterPolicy.shouldHide($0) }
        return ScrollView {
            if let error = vm.error {
                InlineErrorView(
                    title: "Couldn't Update RSS Feeds",
                    message: error.localizedDescription,
                    onRetry: { vm.load() },
                    onDismiss: { vm.error = nil },
                    accessibilityID: AccessibilityID.RSS.errorBanner
                )
                .padding(.horizontal, DesignTokens.Spacing.lg)
                .padding(.top, DesignTokens.Spacing.sm)
            }
            VideoGridSection(
                videos: displayVideos,
                onSelect: { video in
                    #if os(iOS)
                    playerRouter.open(video: video, api: api)
                    #else
                    selectedVideo = video
                    #endif
                }
            )
            if vm.isLoading {
                ProgressView {
                    Text("Loading…", bundle: .module)
                        .font(DesignTokens.Typography.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(DesignTokens.Spacing.lg)
                .accessibilityIdentifier(AccessibilityID.RSS.loadingIndicator)
            }
        }
    }
}
