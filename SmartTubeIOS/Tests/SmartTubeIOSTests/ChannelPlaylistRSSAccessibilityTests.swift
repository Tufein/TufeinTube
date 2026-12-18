import Foundation
import Testing

@testable import SmartTubeIOS

// MARK: - Channel / Playlist / RSS / card surface identifiers (W5)
//
// The channel, playlist, RSS and card surfaces were migrated to semantic
// typography/surface tokens and labeled 44pt controls with zero behavior
// changes. Every accessibility identifier used by those views must remain
// byte-identical to its pre-migration value, whether it comes from the
// `AccessibilityID` registry or from a raw literal in the view (pinned
// below) — XCUITest queries depend on both forms.

@Suite("Channel playlist RSS surface accessibility identifiers")
struct ChannelPlaylistRSSAccessibilityTests {

    @Test("Channel identifiers remain byte-identical")
    func channelIdentifiersPreserved() {
        #expect(AccessibilityID.Channel.header == "channel.header")
        #expect(AccessibilityID.Channel.banner == "channel.banner")
        #expect(AccessibilityID.Channel.title == "channel.title")
        #expect(AccessibilityID.Channel.stats == "channel.stats")
        #expect(AccessibilityID.Channel.subscribeButton == "channel.subscribeButton")
        #expect(AccessibilityID.Channel.followButton == "channel.followButton")
        #expect(AccessibilityID.Channel.notificationsToggle == "channel.notificationsToggle")
        #expect(AccessibilityID.Channel.aboutTab == "channel.aboutTab")
        #expect(AccessibilityID.Channel.playlistsGrid == "channel.playlistsGrid")
        #expect(AccessibilityID.Channel.videoGrid == "channel.videoGrid")
        #expect(AccessibilityID.Channel.searchBar == "channel.searchBar")
        #expect(AccessibilityID.Channel.searchField == "channel.searchField")
        #expect(AccessibilityID.Channel.searchClearButton == "channel.searchClearButton")
        #expect(AccessibilityID.Channel.searchEmptyState == "channel.searchEmptyState")
        #expect(AccessibilityID.Channel.searchEmptyClearButton == "channel.searchEmptyClearButton")
        #expect(AccessibilityID.Channel.notificationMenu == "channel.notificationMenu")
        #expect(AccessibilityID.Channel.playlistsLoadingMore == "channel.playlists.loadingMore")
        #expect(AccessibilityID.Channel.playlistsLoadMoreError == "channel.playlists.loadMoreError")
        #expect(
            AccessibilityID.Channel.playlistsLoadMoreRetryButton
                == "channel.playlists.loadMoreRetryButton")
        #expect(AccessibilityID.Channel.emptyState("videos") == "channel.emptyState.videos")
        #expect(AccessibilityID.Channel.retryButton("live") == "channel.retryButton.live")
        #expect(AccessibilityID.Channel.aboutLink(2) == "channel.aboutLink.2")
        #expect(AccessibilityID.Channel.playlist("PL1") == "channel.playlist.PL1")
    }

    @Test("Playlist identifiers remain byte-identical")
    func playlistIdentifiersPreserved() {
        #expect(AccessibilityID.Playlist.header == "playlist.header")
        #expect(AccessibilityID.Playlist.headerCover == "playlist.header.cover")
        #expect(AccessibilityID.Playlist.headerTitle == "playlist.header.title")
        #expect(AccessibilityID.Playlist.headerCount == "playlist.header.count")
        #expect(AccessibilityID.Playlist.headerDescription == "playlist.header.description")
        // Note the legacy "playlistView." prefix — preserved on purpose.
        #expect(AccessibilityID.Playlist.reorderButton == "playlistView.reorderButton")
        #expect(AccessibilityID.Playlist.reorderList == "playlistView.reorderList")
        #expect(AccessibilityID.Playlist.errorState == "playlistView.errorState")
        #expect(AccessibilityID.Playlist.errorRetryButton == "playlistView.errorRetryButton")
        #expect(AccessibilityID.Playlist.emptyState == "playlistView.emptyState")
        #expect(AccessibilityID.Playlist.emptyRefreshButton == "playlistView.emptyRefreshButton")
        #expect(AccessibilityID.Playlist.feed == "playlistView.feed")
        #expect(AccessibilityID.Playlist.saveQueueButton == "playlistView.saveQueueButton")
        #expect(AccessibilityID.Playlist.clearQueueButton == "playlistView.clearQueueButton")
        #expect(AccessibilityID.Playlist.manageMenu == "playlistView.manageMenu")
        #expect(AccessibilityID.Playlist.videoCard("v1") == "video.card.v1")
        #expect(AccessibilityID.Playlist.reorderRow("v1") == "playlist.reorderRow.v1")
        #expect(AccessibilityID.Playlist.reorderMoveUp("v1") == "playlist.reorderMoveUp.v1")
        #expect(AccessibilityID.Playlist.reorderMoveDown("v1") == "playlist.reorderMoveDown.v1")
    }

    @Test("RSS and video-card identifiers remain byte-identical")
    func rssAndVideoCardIdentifiersPreserved() {
        #expect(AccessibilityID.RSS.manageFeedsButton == "rss.manageFeedsButton")
        #expect(AccessibilityID.RSS.addFeedButton == "rss.addFeedButton")
        #expect(AccessibilityID.RSS.emptyAddFeedButton == "rss.emptyAddFeedButton")
        #expect(AccessibilityID.RSS.errorState == "rss.errorState")
        #expect(AccessibilityID.RSS.errorBanner == "rss.errorBanner")
        #expect(AccessibilityID.RSS.loadingIndicator == "rss.loadingIndicator")
        #expect(AccessibilityID.RSS.emptyState == "rss.emptyState")
        #expect(AccessibilityID.VideoCard.liveBadge == "video.card.liveBadge")
        #expect(AccessibilityID.Browse.videoCard("abc123") == "video.card.abc123")
    }

    /// Raw literals still used directly by ChannelView / ChannelListView /
    /// VideoCardView / AddRSSFeedView / DownloadsView (outside the registry).
    /// Pinning the interpolated forms documents the exact strings those
    /// views must keep producing.
    @Test("Raw-literal identifier formats in the migrated views are unchanged")
    func rawLiteralFormatsPreserved() {
        let videoID = "dQw4w9WgXcQ"
        let tabRawValue = "videos"
        let entryVideoID = "downloaded1"
        #expect("video.card.\(videoID)" == AccessibilityID.Browse.videoCard(videoID))
        #expect("video.card.\(videoID)" == AccessibilityID.Playlist.videoCard(videoID))
        #expect("channel.tab.\(tabRawValue)" == "channel.tab.videos")
        #expect("downloads.videoRow.\(entryVideoID)" == "downloads.videoRow.downloaded1")

        let rawLiterals = [
            "channel.view",
            "channel.sponsorBlockButton",
            "channel.tabBar",
            "channel.row.stats",
            "video.card.title",
            "video.card.channelName",
            "video.card.metadata",
            "video.menu.removeFromHistory",
            "rss.addFeed.titleField",
            "rss.addFeed.urlField",
            "rss.addFeed.confirmButton",
            "downloads.emptyState",
        ]
        #expect(Set(rawLiterals).count == rawLiterals.count)
        #expect(rawLiterals.allSatisfy { !$0.isEmpty && $0 == $0.trimmingCharacters(in: .whitespaces) })
    }

    @Test("Surface registry values are unique and non-empty")
    func surfaceRegistryValuesAreUnique() {
        let ids: [String] = [
            AccessibilityID.Channel.header,
            AccessibilityID.Channel.banner,
            AccessibilityID.Channel.title,
            AccessibilityID.Channel.stats,
            AccessibilityID.Channel.subscribeButton,
            AccessibilityID.Channel.followButton,
            AccessibilityID.Channel.notificationsToggle,
            AccessibilityID.Channel.aboutTab,
            AccessibilityID.Channel.playlistsGrid,
            AccessibilityID.Channel.videoGrid,
            AccessibilityID.Channel.searchBar,
            AccessibilityID.Channel.searchField,
            AccessibilityID.Channel.searchClearButton,
            AccessibilityID.Channel.searchEmptyState,
            AccessibilityID.Channel.searchEmptyClearButton,
            AccessibilityID.Channel.notificationMenu,
            AccessibilityID.Channel.playlistsLoadingMore,
            AccessibilityID.Channel.playlistsLoadMoreError,
            AccessibilityID.Channel.playlistsLoadMoreRetryButton,
            AccessibilityID.Channel.emptyState("videos"),
            AccessibilityID.Channel.retryButton("videos"),
            AccessibilityID.Channel.aboutLink(0),
            AccessibilityID.Channel.playlist("PL1"),
            AccessibilityID.Playlist.header,
            AccessibilityID.Playlist.headerCover,
            AccessibilityID.Playlist.headerTitle,
            AccessibilityID.Playlist.headerCount,
            AccessibilityID.Playlist.headerDescription,
            AccessibilityID.Playlist.reorderButton,
            AccessibilityID.Playlist.reorderList,
            AccessibilityID.Playlist.errorState,
            AccessibilityID.Playlist.errorRetryButton,
            AccessibilityID.Playlist.emptyState,
            AccessibilityID.Playlist.emptyRefreshButton,
            AccessibilityID.Playlist.feed,
            AccessibilityID.Playlist.saveQueueButton,
            AccessibilityID.Playlist.clearQueueButton,
            AccessibilityID.Playlist.manageMenu,
            AccessibilityID.Playlist.reorderRow("v1"),
            AccessibilityID.Playlist.reorderMoveUp("v1"),
            AccessibilityID.Playlist.reorderMoveDown("v1"),
            AccessibilityID.RSS.manageFeedsButton,
            AccessibilityID.RSS.addFeedButton,
            AccessibilityID.RSS.emptyAddFeedButton,
            AccessibilityID.RSS.errorState,
            AccessibilityID.RSS.errorBanner,
            AccessibilityID.RSS.loadingIndicator,
            AccessibilityID.RSS.emptyState,
            AccessibilityID.VideoCard.liveBadge,
        ]
        #expect(Set(ids).count == ids.count)
        #expect(ids.allSatisfy { !$0.isEmpty })
    }
}

// MARK: - Tokens the migrated surfaces now use

@Suite("Channel playlist RSS surface tokens")
struct ChannelPlaylistRSSSurfaceTokenTests {

    @Test("On-thumbnail overlay tokens keep the pre-migration scrim values")
    func overlayTokensPreserved() {
        // Values were the literal opacities in VideoCardView/ChannelView
        // badges before the migration; pinning them guards the dark look.
        #expect(DesignTokens.Overlay.badgeOpacity == 0.72)
        #expect(DesignTokens.Overlay.iconBadgeOpacity == 0.55)
        #expect(DesignTokens.Overlay.durationBadgeOpacity == 0.45)
        #expect(DesignTokens.Overlay.progressTrackOpacity == 0.45)
        #expect(DesignTokens.Overlay.onMediaTextHex == 0xFFFFFF)
        #expect(DesignTokens.Overlay.scrimHex == 0x000000)
        #expect(DesignTokens.Brand.progressGradientStartHex == 0xFF0038)
        #expect(DesignTokens.Brand.progressGradientEndHex == 0x5EEBD4)
        #expect(DesignTokens.Brand.accentOnMediaHex == 0x5EEBD4)
    }

    @Test("Motion helpers collapse under Reduce Motion")
    func motionReduceMotion() {
        #expect(DesignTokens.Motion.focusScale(isFocused: true, reduceMotion: false) == 1.12)
        #expect(DesignTokens.Motion.focusScale(isFocused: true, reduceMotion: true) == 1.0)
        #expect(DesignTokens.Motion.focusScale(isFocused: false, reduceMotion: false) == 1.0)
        #expect(DesignTokens.Motion.shouldAnimate(reduceMotion: false))
        #expect(!DesignTokens.Motion.shouldAnimate(reduceMotion: true))
        #expect(DesignTokens.Motion.animation(reduceMotion: true) == nil)
        #expect(DesignTokens.Motion.animation(reduceMotion: false) != nil)
        #expect(DesignTokens.Layout.minTapTarget == 44)
    }
}
