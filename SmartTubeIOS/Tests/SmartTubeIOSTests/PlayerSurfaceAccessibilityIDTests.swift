import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - Player surface identifier registry (W5 / UX-01 / UX-06)
//
// Every constant added for the player surfaces must reproduce the raw literal
// it replaced byte-for-byte — XCUITest identifier queries depend on it.

@Suite("Player surface accessibility identifiers")
struct PlayerSurfaceAccessibilityIDTests {

    @Test("Watch page identifiers remain byte-identical to legacy literals")
    func watchPageIdentifiersPreserved() {
        #expect(AccessibilityID.WatchPage.incognitoBadge == "tosWatchPage.incognitoBadge")
        #expect(AccessibilityID.WatchPage.channelSubtitle == "tosWatchPage.channelSubtitle")
        #expect(AccessibilityID.WatchPage.subscribeButton == "tosWatchPage.subscribeButton")
        #expect(AccessibilityID.WatchPage.commentSortMenu == "tosWatchPage.commentSortMenu")
        #expect(AccessibilityID.WatchPage.loadMoreComments == "tosWatchPage.loadMoreComments")
        #expect(AccessibilityID.WatchPage.startRadioButton == "tosWatchPage.startRadioButton")
        #expect(AccessibilityID.WatchPage.radioEmptyMessage == "tosWatchPage.radioEmptyMessage")
        #expect(AccessibilityID.WatchPage.likeButton == "tosWatchPage.likeButton")
        #expect(AccessibilityID.WatchPage.dislikeButton == "tosWatchPage.dislikeButton")
        #expect(AccessibilityID.WatchPage.rydPercentage == "tosWatchPage.rydPercentage")
        #expect(AccessibilityID.WatchPage.rydRatioPill == "tosWatchPage.rydRatioPill")
        #expect(AccessibilityID.WatchPage.dislikeRatioBar == "tosWatchPage.dislikeRatioBar")
        #expect(AccessibilityID.WatchPage.relatedRow("v1") == "tosWatchPage.relatedRow.v1")
        #expect(AccessibilityID.WatchPage.playNextButton("v1") == "tosWatchPage.playNextButton.v1")
        #expect(AccessibilityID.WatchPage.replyButton("c1") == "tosWatchPage.replyButton.c1")
        #expect(AccessibilityID.WatchPage.loadMoreReplies("c1") == "tosWatchPage.loadMoreReplies.c1")
        #expect(AccessibilityID.WatchPage.repliesToggle("c1") == "tosWatchPage.repliesToggle.c1")
    }

    @Test("Watch page composer identifiers match the legacy idPrefix interpolations")
    func watchPageComposerIdentifiersPreserved() {
        // Legacy values came from "\(idPrefix)Field" / "\(idPrefix)PostButton" /
        // "\(idPrefix)Error" with prefixes "tosWatchPage.commentComposer" and
        // "tosWatchPage.replyComposer".
        #expect(AccessibilityID.WatchPage.commentComposerField == "tosWatchPage.commentComposerField")
        #expect(AccessibilityID.WatchPage.commentComposerPostButton == "tosWatchPage.commentComposerPostButton")
        #expect(AccessibilityID.WatchPage.commentComposerError == "tosWatchPage.commentComposerError")
        #expect(AccessibilityID.WatchPage.replyComposerField == "tosWatchPage.replyComposerField")
        #expect(AccessibilityID.WatchPage.replyComposerPostButton == "tosWatchPage.replyComposerPostButton")
        #expect(AccessibilityID.WatchPage.replyComposerError == "tosWatchPage.replyComposerError")
    }

    @Test("More-menu identifiers remain byte-identical to legacy literals")
    func moreMenuIdentifiersPreserved() {
        #expect(AccessibilityID.Player.moreMenuScrollView == "player.moreMenu.scrollView")
        #expect(AccessibilityID.Player.moreMenuSpeedRow == "player.moreMenu.speedRow")
        #expect(AccessibilityID.Player.moreMenuQualityRow == "player.moreMenu.qualityRow")
        #expect(AccessibilityID.Player.moreMenuLikeRow == "player.moreMenu.likeRow")
        #expect(AccessibilityID.Player.moreMenuDislikeRow == "player.moreMenu.dislikeRow")
        #expect(AccessibilityID.Player.moreMenuSleepTimerRow == "player.moreMenu.sleepTimerRow")
        #expect(AccessibilityID.Player.moreMenuAudioOnlyRow == "player.moreMenu.audioOnlyRow")
        #expect(AccessibilityID.Player.moreMenuQueueShuffleRow == "player.moreMenu.queueShuffleRow")
        #expect(AccessibilityID.Player.moreMenuDownloadButton == "player.moreMenu.downloadButton")
        #expect(AccessibilityID.Player.moreMenuShareRow == "player.moreMenu.shareRow")
        #expect(AccessibilityID.Player.moreMenuCaptionsRow == "player.moreMenu.captionsRow")
        #expect(AccessibilityID.Player.moreMenuAudioTrackRow == "player.moreMenu.audioTrackRow")
        #expect(AccessibilityID.Player.moreMenuDescriptionRow == "player.moreMenu.descriptionRow")
        #expect(AccessibilityID.Player.moreMenuCommentsRow == "player.moreMenu.commentsRow")
        #expect(AccessibilityID.Player.moreMenuStatsForNerds == "player.moreMenu.statsForNerds")
        #expect(AccessibilityID.Player.moreMenuCancel == "player.moreMenu.cancel")
    }

    @Test("Caption, stats, HUD and comment identifiers remain byte-identical")
    func miscPlayerIdentifiersPreserved() {
        #expect(AccessibilityID.Player.captionCue == "player.captionCue")
        #expect(AccessibilityID.Player.statsSelectedQuality == "stats.selectedQuality")
        #expect(AccessibilityID.TOSPlayer.statsOverlay == "tosPlayer.statsOverlay")
        #expect(AccessibilityID.TOSPlayer.moreMenuPlaybackStatsRow == "tosPlayer.moreMenu.playbackStatsRow")
        #expect(AccessibilityID.TOSPlayer.brightnessHUD == "tosPlayer.brightnessHUD")
        #expect(AccessibilityID.TOSPlayer.volumeHUD == "tosPlayer.volumeHUD")
        #expect(AccessibilityID.TOSPlayer.seekHUD == "tosPlayer.seekHUD")
        #expect(AccessibilityID.TOSPlayer.speedHUD == "tosPlayer.speedHUD")
        #expect(AccessibilityID.Comments.likeButton("c1") == "comment.likeButton.c1")
        #expect(AccessibilityID.Comments.dislikeButton("c1") == "comment.dislikeButton.c1")
    }

    @Test("W5 player-surface registry values are unique and non-empty")
    func w5RegistryValuesAreUnique() {
        let ids: [String] = [
            AccessibilityID.WatchPage.incognitoBadge,
            AccessibilityID.WatchPage.channelSubtitle,
            AccessibilityID.WatchPage.subscribeButton,
            AccessibilityID.WatchPage.commentSortMenu,
            AccessibilityID.WatchPage.loadMoreComments,
            AccessibilityID.WatchPage.startRadioButton,
            AccessibilityID.WatchPage.radioEmptyMessage,
            AccessibilityID.WatchPage.likeButton,
            AccessibilityID.WatchPage.dislikeButton,
            AccessibilityID.WatchPage.rydPercentage,
            AccessibilityID.WatchPage.rydRatioPill,
            AccessibilityID.WatchPage.dislikeRatioBar,
            AccessibilityID.WatchPage.commentComposerField,
            AccessibilityID.WatchPage.commentComposerPostButton,
            AccessibilityID.WatchPage.commentComposerError,
            AccessibilityID.WatchPage.replyComposerField,
            AccessibilityID.WatchPage.replyComposerPostButton,
            AccessibilityID.WatchPage.replyComposerError,
            AccessibilityID.WatchPage.relatedRow("v1"),
            AccessibilityID.WatchPage.playNextButton("v1"),
            AccessibilityID.WatchPage.replyButton("c1"),
            AccessibilityID.WatchPage.loadMoreReplies("c1"),
            AccessibilityID.WatchPage.repliesToggle("c1"),
            AccessibilityID.Player.moreMenuScrollView,
            AccessibilityID.Player.moreMenuSpeedRow,
            AccessibilityID.Player.moreMenuQualityRow,
            AccessibilityID.Player.moreMenuLikeRow,
            AccessibilityID.Player.moreMenuDislikeRow,
            AccessibilityID.Player.moreMenuSleepTimerRow,
            AccessibilityID.Player.moreMenuAudioOnlyRow,
            AccessibilityID.Player.moreMenuQueueShuffleRow,
            AccessibilityID.Player.moreMenuDownloadButton,
            AccessibilityID.Player.moreMenuShareRow,
            AccessibilityID.Player.moreMenuCaptionsRow,
            AccessibilityID.Player.moreMenuAudioTrackRow,
            AccessibilityID.Player.moreMenuDescriptionRow,
            AccessibilityID.Player.moreMenuCommentsRow,
            AccessibilityID.Player.moreMenuStatsForNerds,
            AccessibilityID.Player.moreMenuCancel,
            AccessibilityID.Player.captionCue,
            AccessibilityID.Player.statsSelectedQuality,
            AccessibilityID.TOSPlayer.statsOverlay,
            AccessibilityID.TOSPlayer.moreMenuPlaybackStatsRow,
            AccessibilityID.TOSPlayer.brightnessHUD,
            AccessibilityID.TOSPlayer.volumeHUD,
            AccessibilityID.TOSPlayer.seekHUD,
            AccessibilityID.TOSPlayer.speedHUD,
            AccessibilityID.Comments.likeButton("c1"),
            AccessibilityID.Comments.dislikeButton("c1"),
            // Pre-existing registry values these must not collide with.
            AccessibilityID.Player.backButton,
            AccessibilityID.Player.playPauseButton,
            AccessibilityID.Player.progressBar,
            AccessibilityID.TOSPlayer.backButton,
            AccessibilityID.TOSPlayer.moreButton,
            AccessibilityID.TOSPlayer.miniPlayerBar,
            AccessibilityID.WatchPage.liveBadge,
            AccessibilityID.WatchPage.playlistPanel,
            AccessibilityID.Comments.watchPageRetryButton,
            AccessibilityID.MiniPlayer.bar,
        ]
        #expect(Set(ids).count == ids.count)
        #expect(ids.allSatisfy { !$0.isEmpty })
    }
}
