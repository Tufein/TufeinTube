import Foundation

// MARK: - AccessibilityID
//
// Central registry for accessibility identifiers. New and refactored views use
// these constants instead of raw string literals; existing raw values are kept
// byte-for-byte identical so XCUITest queries keep working.

public enum AccessibilityID {  // swiftlint:disable:this type_body_length

    public enum Settings {
        public static let form = "settings.form"
        public static let searchField = "settings.searchField"
        public static let searchClearButton = "settings.searchClearButton"

        public static let setPINButton = "settings.setPINButton"
        public static let changePINButton = "settings.changePINButton"
        public static let removePINButton = "settings.removePINButton"
        public static let channelLink = "settings.channelLink"
        public static let signInButton = "settings.signInButton"

        public static let playbackSpeedPicker = "settings.playbackSpeed"
        public static let preferredQualityPicker = "settings.preferredQualityPicker"
        public static let preferredAudioLanguageRow = "settings.preferredAudioLanguageRow"
        public static let seekBackRow = "settings.seekBackRow"
        public static let seekForwardRow = "settings.seekForwardRow"
        public static let pipEnabledToggle = "settings.pipEnabledToggle"
        public static let keepScreenOnToggle = "settings.keepScreenOnToggle"
        public static let preferH264Toggle = "settings.preferH264Toggle"
        public static let hidePlayerTopControlsToggle = "settings.hidePlayerTopControlsToggle"
        public static let audioOnlyModeToggle = "settings.audioOnlyModeToggle"
        public static let rememberQualityPerChannelToggle = "settings.rememberQualityPerChannelToggle"
        public static let customPlaybackSpeedsLink = "settings.customPlaybackSpeedsLink"
        public static let queueRepeatModePicker = "settings.queueRepeatModePicker"
        public static let sleepTimerFadeOutToggle = "settings.sleepTimerFadeOutToggle"

        public static let gestureSensitivityPicker = "settings.gestureSensitivityPicker"
        public static let gestureEdgeZonePicker = "settings.gestureEdgeZonePicker"
        public static let doubleTapSeekToggle = "settings.doubleTapSeekToggle"
        public static let doubleTapSeekZonePicker = "settings.doubleTapSeekZonePicker"
        public static let holdForSpeedToggle = "settings.holdForSpeedToggle"
        public static let holdForSpeedRatePicker = "settings.holdForSpeedRatePicker"
        public static let gestureHUDStylePicker = "settings.gestureHUDStylePicker"
        public static let hapticsStrengthPicker = "settings.hapticsStrengthPicker"

        public static let captionSizePicker = "settings.captionSizePicker"
        public static let captionOpacitySlider = "settings.captionOpacitySlider"
        public static let captionHighContrastToggle = "settings.captionHighContrastToggle"

        public static let clearLocalHistoryButton = "settings.clearLocalHistoryButton"
        public static let clearSearchHistoryButton = "settings.clearSearchHistoryButton"
        public static let iCloudSyncToggle = "settings.iCloudSyncToggle"
        public static let channelNotificationsToggle = "settings.channelNotificationsToggle"
        public static let notificationPermissionStatus = "settings.notificationPermissionStatus"
        public static let openNotificationSettingsButton = "settings.openNotificationSettingsButton"
        public static let channelNotificationsLink = "settings.channelNotificationsLink"
        public static let notificationHistoryLink = "settings.notificationHistoryLink"
        public static let searchRegionPicker = "settings.searchRegionPicker"
        public static let videoFitPicker = "settings.videoFitPicker"
        public static let downloadConcurrencyPicker = "settings.downloadConcurrencyPicker"
        public static let codecPreferencePicker = "settings.codecPreferencePicker"
        public static let cellularQualityCapPicker = "settings.cellularQualityCapPicker"
        public static let addAccountButton = "settings.account.addAccountButton"
        public static let signOutButton = "settings.account.signOutButton"

        public static func accountRow(_ accountID: String) -> String {
            "settings.account.row.\(accountID)"
        }

        public static func accountRemoveButton(_ accountID: String) -> String {
            "settings.account.remove.\(accountID)"
        }

        public static func accountReauthButton(_ accountID: String) -> String {
            "settings.account.reauth.\(accountID)"
        }

        public static func channelMuteToggle(_ channelID: String) -> String {
            "settings.channelNotifications.mute.\(channelID)"
        }

        public static let incognitoModeToggle = "settings.incognitoModeToggle"
        public static let contentFiltersToggle = "settings.contentFiltersToggle"
        public static let blockedKeywordsLink = "settings.blockedKeywordsLink"
        public static let safeModeToggle = "settings.safeModeToggle"

        public static let themeRow = "settings.themeRow"
        public static let accentColorPicker = "settings.accentColorPicker"
        public static let thumbnailStylePicker = "settings.thumbnailStylePicker"
        public static let gridColumnsPortraitPicker = "settings.gridColumnsPortraitPicker"
        public static let gridColumnsLandscapePicker = "settings.gridColumnsLandscapePicker"
        public static let densityPicker = "settings.densityPicker"
        public static let showContinueWatchingShelfToggle = "settings.showContinueWatchingShelfToggle"
        public static let hideShortsToggle = "settings.hideShortsToggle"
        public static let hideShortsRowToggle = "settings.hideShortsRowToggle"
        public static let hideLiveShortsToggle = "settings.hideLiveShortsToggle"
        public static let hideVideoPremieresToggle = "settings.hideVideoPremieresToggle"
        public static let perDeviceRecommendationsToggle = "settings.perDeviceRecommendationsToggle"
        public static let hideWatchedVideosToggle = "settings.hideWatchedVideosToggle"
        public static let hideMostRelevantSectionToggle = "settings.hideMostRelevantSectionToggle"
        public static let hideWatchedThresholdStepper = "settings.hideWatchedThresholdStepper"
        public static let disableLiquidGlassToggle = "settings.disableLiquidGlassToggle"
        public static let visibleSectionsLink = "settings.visibleSectionsLink"

        public static let appIconPicker = "settings.appIconPicker"
        public static let appIconUnavailableNote = "settings.appIconUnavailableNote"

        public static let watchPageShowDescriptionToggle = "settings.watchPageShowDescriptionToggle"

        public static let returnYouTubeDislikeToggle = "settings.returnYouTubeDislikeToggle"
        public static let rydShowExactCountsToggle = "settings.rydShowExactCountsToggle"
        public static let rydShowPercentageToggle = "settings.rydShowPercentageToggle"
        public static let rydRatioStylePicker = "settings.rydRatioStylePicker"

        public static let sponsorBlockToggle = "settings.sponsorBlockToggle"
        public static let sponsorBlockExcludedChannels = "settings.sponsorBlockExcludedChannels"
        public static let hideSponsorToastsToggle = "settings.hideSponsorToastsToggle"

        public static let appLockToggle = "settings.appLockToggle"
        public static let biometricsAppLockToggle = "settings.biometricsAppLockToggle"
        public static let biometricsSettingsLockToggle = "settings.biometricsSettingsLockToggle"

        public static let useTOSPlayerOnMacToggle = "settings.useTOSPlayerOnMacToggle"
        public static let diagnosticsLink = "settings.diagnosticsLink"
        public static let privacyPolicyLink = "settings.privacyPolicyLink"
        public static let replayOnboardingButton = "settings.replayOnboardingButton"
        public static let exportSettingsButton = "settings.exportSettingsButton"
        public static let importSettingsButton = "settings.importSettingsButton"
        public static let disableAnalyticsToggle = "settings.disableAnalyticsToggle"
        public static let sendDiagnosticReportButton = "settings.sendDiagnosticReportButton"
        public static let resetAllButton = "settings.resetAllButton"
        public static let checkForUpdatesButton = "settings.checkForUpdatesButton"
        public static let openReleaseButton = "settings.openReleaseButton"
        public static let retryUpdateCheckButton = "settings.retryUpdateCheckButton"

        public static func sponsorBlockCategory(_ rawValue: String) -> String {
            "settings.sponsorBlock.\(rawValue)"
        }

        public static func resetSectionButton(_ rawValue: String) -> String {
            "settings.resetSection.\(rawValue)"
        }
    }

    public enum PINKeypad {
        public static let dots = "pinKeypad.dots"
        public static let delete = "pinKeypad.delete"
        public static let errorMessage = "pinKeypad.errorMessage"
        public static let settingsLockView = "settingsPINLock"

        public static func digit(_ digit: Int) -> String {
            "pinKeypad.digit\(digit)"
        }
    }

    public enum ParentalControls {
        public static let verifyCurrent = "parentalControls.verifyCurrent"
        public static let enterNew = "parentalControls.enterNew"
        public static let confirmNew = "parentalControls.confirmNew"
        public static let biometricButton = "parentalControls.biometricButton"
    }

    public enum AppLock {
        public static let view = "appLock.view"
        public static let biometricButton = "appLock.biometricButton"
    }

    public enum Onboarding {
        public static let view = "onboarding.view"
        public static let skipButton = "onboarding.skipButton"
        public static let backButton = "onboarding.backButton"
        public static let continueButton = "onboarding.continueButton"
        public static let analyticsToggle = "onboarding.analyticsToggle"
        public static let privacyPolicyButton = "onboarding.privacyPolicyButton"
        public static let pageIndicator = "onboarding.pageIndicator"
    }

    public enum PrivacyPolicy {
        public static let view = "privacyPolicy.view"
        public static let onlineLink = "privacyPolicy.onlineLink"
    }

    public enum BlockedKeywords {
        public static let addField = "settings.blockedKeywords.addField"
        public static let addButton = "settings.blockedKeywords.addButton"
        public static let errorMessage = "settings.blockedKeywords.error"
        public static let emptyState = "settings.blockedKeywords.emptyState"
    }

    public enum Player {
        public static let statsOverlay = "player.statsOverlay"
        public static let skipToast = "player.skipToast"
        public static let undoAutoSkipToast = "player.undoAutoSkipToast"
        public static let reportSegmentButton = "player.reportSegmentButton"

        // MARK: - Transport controls (UX-06)
        //
        // Values are byte-for-byte identical to the raw literals they replaced
        // in PlayerView+ControlElements / PlayerView+PickerOverlays so existing
        // XCUITest identifier queries keep working.

        public static let backButton = "player.backButton"
        public static let titleLabel = "player.titleLabel"
        public static let channelName = "player.channelName"
        public static let pipButton = "player.pipButton"
        public static let airPlayButton = "player.airPlayButton"
        public static let moreButton = "player.moreButton"
        public static let prevButton = "player.prevBtn"
        public static let prevChapterButton = "player.prevChapterBtn"
        public static let currentTimeLabel = "player.currentTimeLabel"
        public static let durationLabel = "player.durationLabel"
        public static let nextChapterButton = "player.nextChapterBtn"
        public static let landscapeLockButton = "player.landscapeLockButton"
        public static let audioOnlyButton = "player.audioOnlyButton"
        public static let nextButton = "player.nextBtn"
        public static let playPauseButton = "player.playPauseButton"
        public static let seekBackButton = "player.seekBackButton"
        public static let seekForwardButton = "player.seekForwardButton"
        public static let progressBar = "player.progressBar"
        public static let retryButton = "player.retryButton"
        public static let errorBanner = "player.errorBanner"
        public static let ipBlockBanner = "player.ipBlockBanner"
        public static let signInButton = "player.signInButton"

        // MARK: - Quick-access row

        public static let quickAccessRow = "player.quickAccessRow"
        public static let quickAccessSpeed = "player.quickAccess.speed"
        public static let quickAccessQuality = "player.quickAccess.quality"
        public static let quickAccessAudioTrack = "player.quickAccess.audioTrack"
        public static let quickAccessSleepTimer = "player.quickAccess.sleepTimer"

        // MARK: - Pickers

        public static let qualityPicker = "player.qualityPicker"
        public static let speedPicker = "player.speedPicker"
        public static let sleepTimerPicker = "player.sleepTimerPicker"
        public static let captionPicker = "player.captionPicker"
        public static let captionPickerOff = "player.captionPicker.off"
        public static let audioTrackPicker = "player.audioTrackPicker"
        public static let audioTrackPickerAuto = "player.audioTrackPicker.auto"

        public static func captionTrack(_ trackID: String) -> String {
            "player.captionPicker.track.\(trackID)"
        }

        public static func audioTrack(_ trackID: String) -> String {
            "player.audioTrackPicker.track.\(trackID)"
        }

        // MARK: - Caption cue / stats (UX-01/UX-06)
        //
        // Byte-for-byte identical to the raw literals they replaced in
        // CaptionCueView / PlayerView+AuxViews.

        public static let captionCue = "player.captionCue"
        public static let statsSelectedQuality = "stats.selectedQuality"

        // MARK: - More menu (UX-06)
        //
        // Byte-for-byte identical to the raw literals they replaced in
        // PlayerView+Overlays (`moreMenuShareRow` is newly added: the share
        // row was the only more-menu row without an identifier).

        public static let moreMenuScrollView = "player.moreMenu.scrollView"
        public static let screenshotRow = "player.moreMenu.screenshotRow"
        public static let submitSegmentRow = "player.moreMenu.submitSegmentRow"
        public static let moreMenuDownloadFormatsRow = "player.moreMenu.downloadFormatsRow"
        public static let castButton = "player.castButton"
        public static let moreMenuSpeedRow = "player.moreMenu.speedRow"
        public static let moreMenuQualityRow = "player.moreMenu.qualityRow"
        public static let moreMenuLikeRow = "player.moreMenu.likeRow"
        public static let moreMenuDislikeRow = "player.moreMenu.dislikeRow"
        public static let moreMenuSleepTimerRow = "player.moreMenu.sleepTimerRow"
        public static let moreMenuAudioOnlyRow = "player.moreMenu.audioOnlyRow"
        public static let moreMenuQueueShuffleRow = "player.moreMenu.queueShuffleRow"
        public static let moreMenuDownloadButton = "player.moreMenu.downloadButton"
        public static let moreMenuShareRow = "player.moreMenu.shareRow"
        public static let moreMenuCaptionsRow = "player.moreMenu.captionsRow"
        public static let moreMenuAudioTrackRow = "player.moreMenu.audioTrackRow"
        public static let moreMenuDescriptionRow = "player.moreMenu.descriptionRow"
        public static let moreMenuCommentsRow = "player.moreMenu.commentsRow"
        public static let moreMenuStatsForNerds = "player.moreMenu.statsForNerds"
        public static let moreMenuCancel = "player.moreMenu.cancel"
    }

    public enum TOSPlayer {
        public static let airPlayButton = "tosPlayer.airPlayButton"
        public static let videoFitRow = "tosPlayer.moreMenu.videoFitRow"
        public static let screenshotRow = "tosPlayer.moreMenu.screenshotRow"
        public static let castButton = "tosPlayer.castButton"
        public static let submitSegmentRow = "tosPlayer.moreMenu.submitSegmentRow"
        public static let speedMenuCustomRow = "tosPlayer.speedMenu.customRow"
        public static let speedEditor = "tosPlayer.speedEditor"
        public static let speedEditorAddField = "tosPlayer.speedEditor.addField"
        public static let speedEditorAddButton = "tosPlayer.speedEditor.addButton"
        public static let speedEditorError = "tosPlayer.speedEditor.error"
        public static let fatalErrorBanner = "tosPlayer.fatalErrorBanner"
        public static let fatalErrorCloseButton = "tosPlayer.fatalErrorCloseButton"
        public static let endCardsOverlay = "tosPlayer.endCardsOverlay"
        public static let endCardsDismissButton = "tosPlayer.endCardsDismissButton"

        // MARK: - Controls / overlays (UX-06)
        //
        // Byte-for-byte identical to the raw literals they replaced in
        // TOSPlayerView / TOSMiniPlayerView.

        public static let stateLabel = "tosPlayer.stateLabel"
        public static let backButton = "tosPlayer.backButton"
        public static let pipButton = "tosPlayer.pipButton"
        public static let landscapeLockButton = "tosPlayer.landscapeLockButton"
        public static let speedButton = "tosPlayer.speedButton"
        public static let moreButton = "tosPlayer.moreButton"
        public static let moreMenuLikeRow = "tosPlayer.moreMenu.likeRow"
        public static let moreMenuDislikeRow = "tosPlayer.moreMenu.dislikeRow"
        public static let moreMenuSleepTimerRow = "tosPlayer.moreMenu.sleepTimerRow"
        public static let moreMenuShareRow = "tosPlayer.moreMenu.shareRow"
        public static let moreMenuCommentsRow = "tosPlayer.moreMenu.commentsRow"
        public static let moreMenuChaptersRow = "tosPlayer.moreMenu.chaptersRow"
        public static let moreMenuLoopRow = "tosPlayer.moreMenu.loopRow"
        public static let skipToast = "tosPlayer.skipToast"
        public static let undoAutoSkipToast = "tosPlayer.undoAutoSkipToast"
        public static let reportSegmentButton = "tosPlayer.reportSegmentButton"
        public static let commentsOverlay = "tosPlayer.commentsOverlay"
        public static let chaptersOverlay = "tosPlayer.chaptersOverlay"

        // MARK: - Playback stats / gesture HUD (UX-01/UX-06)
        //
        // Byte-for-byte identical to the literals they replaced:
        // `TOSPlaybackStatsAccessibilityID` (TOSStatsOverlay, deleted) and
        // `GestureAdjustmentInfo.accessibilityIdentifier` (GestureAdjustmentHUD).

        public static let statsOverlay = "tosPlayer.statsOverlay"
        public static let moreMenuPlaybackStatsRow = "tosPlayer.moreMenu.playbackStatsRow"
        public static let brightnessHUD = "tosPlayer.brightnessHUD"
        public static let volumeHUD = "tosPlayer.volumeHUD"
        public static let seekHUD = "tosPlayer.seekHUD"
        public static let speedHUD = "tosPlayer.speedHUD"

        // MARK: - Mini player

        public static let miniPlayerBar = "tosPlayer.miniPlayerBar"
        public static let miniPlayerPlayPauseButton = "tosPlayer.miniPlayer.playPauseButton"
        public static let miniPlayerExpandButton = "tosPlayer.miniPlayer.expandButton"
        public static let miniPlayerCloseButton = "tosPlayer.miniPlayer.closeButton"

        public static func speedEditorRemoveButton(_ speed: Double) -> String {
            "tosPlayer.speedEditor.remove.\(String(format: "%.2f", speed))"
        }
    }

    // MARK: - Video Fit (W13)
    //
    // Central identifiers for the Fit/Fill video-surface mode
    // (`AppSettings.VideoGravityMode`, default `.fit`). Naming follows the
    // existing `player.<feature>.<element>` style of `Player` above.
    //
    // Application points (wired by the W13 fill agents; registered here so
    // every surface agrees on one string):
    // - `toggle`: the Fit/Fill toggle control — TOS more-menu row and the
    //   AVPlayer toggle affordance. Only one player surface is on screen at
    //   a time, so both players share this identifier (same precedent as
    //   the shared `player.moreMenu.*` row naming). VoiceOver label must
    //   mirror the stats-row wording: "Video Fit: Fit" / "Video Fit: Fill",
    //   with the selected trait while Fill is active.
    // - `canvas`: the video surface whose gravity/transform reflects the
    //   mode — the AVPlayer layer view and the TOS embed container.
    // - `statsRow`: the "Video Fit" row in both stats overlays
    //   (`TOSStatsOverlay` / `PlayerStatsOverlay`); the row itself is
    //   accessibility-hidden as a duplicate of the combined panel label,
    //   which already includes the fit mode via `accessibilitySummary`.
    // The Player-settings picker lives with the other settings pickers:
    // `Settings.videoFitPicker`.
    // MARK: - Downloads (W15 queue controls; values byte-identical to the
    // former DownloadsView literals)

    public enum Downloads {
        public static let pauseCurrent = "downloads.pauseCurrent"

        public static func queueRow(_ videoId: String) -> String {
            "downloads.queueRow.\(videoId)"
        }

        public static func queuePause(_ videoId: String) -> String {
            "downloads.queue.pause.\(videoId)"
        }

        public static func queueCancel(_ videoId: String) -> String {
            "downloads.queue.cancel.\(videoId)"
        }

        public static func queueResume(_ videoId: String) -> String {
            "downloads.queue.resume.\(videoId)"
        }

        public static func queueRetry(_ videoId: String) -> String {
            "downloads.queue.retry.\(videoId)"
        }
    }

    public enum VideoFit {
        public static let toggle = "player.videoFit.toggle"
        public static let canvas = "player.videoFit.canvas"
        public static let statsRow = "player.videoFit.statsRow"
    }

    public enum Shorts {
        public static let muteButton = "shorts.muteButton"
        public static let loopButton = "shorts.loopButton"
        public static let commentsButton = "shorts.commentsButton"
        public static let commentsOverlay = "shorts.commentsOverlay"
        public static let skipToast = "shorts.skipToast"
        public static let undoAutoSkipToast = "shorts.undoAutoSkipToast"
        public static let reportSegmentButton = "shorts.reportSegmentButton"
    }

    public enum CustomSpeeds {
        public static let addField = "settings.customSpeeds.addField"
        public static let addButton = "settings.customSpeeds.addButton"
    }

    public enum NotificationHistory {
        public static let emptyState = "settings.notificationHistory.emptyState"
        public static let clearAllButton = "settings.notificationHistory.clearAllButton"

        public static func row(_ videoID: String) -> String {
            "settings.notificationHistory.row.\(videoID)"
        }
    }

    public enum QueueManagement {
        public static let libraryManageButton = "library.currentQueue.manageButton"
        public static let sheet = "queueManagement.sheet"
        public static let list = "queueManagement.list"
        public static let emptyState = "queueManagement.emptyState"
        public static let loadingState = "queueManagement.loadingState"
        public static let closeButton = "queueManagement.closeButton"
        public static let clearPlayedButton = "queueManagement.clearPlayedButton"
        public static let shuffleButton = "queueManagement.shuffleButton"

        public static let saveAsPlaylistButton = "queueManagement.saveAsPlaylistButton"
        public static let totalDuration = "queueManagement.totalDuration"
        public static let saveAsPlaylistTitleField = "queueManagement.saveAsPlaylistTitleField"
        public static let saveAsPlaylistConfirmButton = "queueManagement.saveAsPlaylistConfirmButton"

        public static func row(_ videoId: String) -> String { "queueManagement.row.\(videoId)" }
        public static func moveUpButton(_ videoId: String) -> String { "queueManagement.moveUp.\(videoId)" }
        public static func moveDownButton(_ videoId: String) -> String { "queueManagement.moveDown.\(videoId)" }
        public static func removeButton(_ videoId: String) -> String { "queueManagement.remove.\(videoId)" }
    }

    public enum Transcript {
        public static let sheet = "transcript.sheet"
        public static let button = "transcript.button"
        public static let doneButton = "transcript.doneButton"
        public static let loading = "transcript.loading"
        public static let error = "transcript.error"
        public static let empty = "transcript.empty"
        public static let searchEmpty = "transcript.searchEmpty"
        public static let searchField = "transcript.searchField"
        public static let clearSearchButton = "transcript.clearSearchButton"
        public static let copyButton = "transcript.copyButton"
        public static let exportSRTButton = "transcript.exportSRTButton"
        public static let languagePicker = "transcript.languagePicker"
        public static let followPreferredOption = "transcript.followPreferredOption"

        public static func languageOption(_ trackId: String) -> String {
            "transcript.languageOption.\(trackId)"
        }

        public static func row(_ id: Int) -> String { "transcript.row.\(id)" }
    }

    public enum DeArrowLocal {
        public static let customTitleMenuItem = "video.menu.deArrowCustomTitle"
        public static let customThumbnailMenuItem = "video.menu.deArrowCustomThumbnail"
        public static let removeCustomizationsMenuItem = "video.menu.deArrowRemoveCustomizations"
        public static let editor = "dearrow.local.editor"
        public static let titleField = "dearrow.local.titleField"
        public static let thumbnailURLField = "dearrow.local.thumbnailURLField"
        public static let removeButton = "dearrow.local.removeButton"
        public static let saveButton = "dearrow.local.saveButton"
    }

    public enum Diagnostics {
        public static let view = "settings.diagnostics.view"
        public static let logsText = "settings.diagnostics.logsText"
        public static let refreshButton = "settings.diagnostics.refreshButton"
        public static let clearCachesButton = "settings.diagnostics.clearCachesButton"
        public static let shareButton = "settings.diagnostics.shareButton"
        public static let exportHistoryJSONButton = "settings.diagnostics.exportHistoryJSONButton"
        public static let exportHistoryCSVButton = "settings.diagnostics.exportHistoryCSVButton"
        public static let exportBackupButton = "settings.diagnostics.exportBackupButton"
        public static let restoreBackupButton = "settings.diagnostics.restoreBackupButton"

        public static func budgetRow(_ budget: String) -> String {
            "settings.diagnostics.budget.\(budget)"
        }
    }

    public enum WatchPage {
        public static let liveBadge = "tosWatchPage.liveBadge"
        public static let upcomingBadge = "tosWatchPage.upcomingBadge"
        public static let liveChatSection = "tosWatchPage.liveChatSection"
        public static let liveChatStatus = "tosWatchPage.liveChatStatus"
        public static let liveChatMessage = "tosWatchPage.liveChatMessage"
        public static let liveChatRefreshButton = "tosWatchPage.liveChatRefreshButton"
        public static let liveChatRetryButton = "tosWatchPage.liveChatRetryButton"
        public static let liveChatReplayNote = "tosWatchPage.liveChatReplayNote"
        public static let liveChatReplayRefreshButton = "tosWatchPage.liveChatReplayRefreshButton"
        public static let liveChatReplayEnd = "tosWatchPage.liveChatReplayEnd"
        public static let channelNotificationMenu = "tosWatchPage.channelNotificationMenu"
        public static let playlistPanel = "tosWatchPage.playlistPanel"
        public static let playlistCurrentRow = "tosWatchPage.playlistCurrentRow"

        // MARK: - Title / channel / actions (UX-01/UX-06)
        //
        // Byte-for-byte identical to the raw literals they replaced in
        // TOSWatchPageView.

        public static let incognitoBadge = "tosWatchPage.incognitoBadge"
        public static let channelSubtitle = "tosWatchPage.channelSubtitle"
        public static let subscribeButton = "tosWatchPage.subscribeButton"
        public static let commentSortMenu = "tosWatchPage.commentSortMenu"
        public static let loadMoreComments = "tosWatchPage.loadMoreComments"
        public static let startRadioButton = "tosWatchPage.startRadioButton"
        public static let radioEmptyMessage = "tosWatchPage.radioEmptyMessage"
        public static let likeButton = "tosWatchPage.likeButton"
        public static let dislikeButton = "tosWatchPage.dislikeButton"
        public static let rydPercentage = "tosWatchPage.rydPercentage"
        public static let rydRatioPill = "tosWatchPage.rydRatioPill"
        public static let dislikeRatioBar = "tosWatchPage.dislikeRatioBar"

        // Comment composer identifiers. Legacy values came from
        // "\(idPrefix)Field" / "\(idPrefix)PostButton" / "\(idPrefix)Error"
        // with prefixes "tosWatchPage.commentComposer" and
        // "tosWatchPage.replyComposer".
        public static let commentComposerField = "tosWatchPage.commentComposerField"
        public static let commentComposerPostButton = "tosWatchPage.commentComposerPostButton"
        public static let commentComposerError = "tosWatchPage.commentComposerError"
        public static let replyComposerField = "tosWatchPage.replyComposerField"
        public static let replyComposerPostButton = "tosWatchPage.replyComposerPostButton"
        public static let replyComposerError = "tosWatchPage.replyComposerError"

        public static func playlistRow(_ index: Int) -> String {
            "tosWatchPage.playlistRow.\(index)"
        }

        public static func relatedRow(_ id: String) -> String {
            "tosWatchPage.relatedRow.\(id)"
        }

        public static func playNextButton(_ id: String) -> String {
            "tosWatchPage.playNextButton.\(id)"
        }

        public static func replyButton(_ id: String) -> String {
            "tosWatchPage.replyButton.\(id)"
        }

        public static func loadMoreReplies(_ id: String) -> String {
            "tosWatchPage.loadMoreReplies.\(id)"
        }

        public static func repliesToggle(_ id: String) -> String {
            "tosWatchPage.repliesToggle.\(id)"
        }
    }

    public enum VideoCard {
        public static let liveBadge = "video.card.liveBadge"
        public static let saveThumbnail = "video.menu.saveThumbnail"
        public static let downloadFormats = "video.menu.downloadFormats"
    }

    // MARK: - Shared state views (UX-03)

    public enum LoadState {
        public static let retryButton = "loadState.retryButton"
        public static let dismissButton = "loadState.dismissButton"
    }

    // MARK: - Main navigation

    public enum MainTab {
        public static func section(_ rawValue: String) -> String {
            "tab.\(rawValue.lowercased())"
        }

        public static let uitestingReopenDeeplink = "uitesting.reopenDeeplinkVideoButton"
    }

    // MARK: - Search

    public enum Search {
        public static let bar = "search.bar"
        public static let clearButton = "search.clearButton"
        public static let filterButton = "search.filterButton"
        public static let voiceButton = "search.voiceButton"
        public static let results = "search.results"
        public static let noResults = "search.noResults"
        public static let errorState = "search.errorState"
        public static let errorBanner = "search.errorBanner"
        public static let loadingIndicator = "search.loadingIndicator"
        public static let didYouMean = "search.didYouMean"
        public static let suggestionsContainer = "search.suggestionsContainer"
        public static let channelsSection = "search.channelsSection"
        public static let playlistsSection = "search.playlistsSection"
        public static let filterSheet = "search.filterSheet"
        public static let historyClearAll = "search.history.clearAll"

        public static func historyRow(_ query: String) -> String {
            "search.history.\(query)"
        }

        public static func channel(_ id: String) -> String {
            "search.channel.\(id)"
        }

        public static func playlist(_ id: String) -> String {
            "search.playlist.\(id)"
        }
    }

    // MARK: - Library

    public enum Library {
        public static let sectionPicker = "library.sectionPicker"
        public static let newPlaylistButton = "library.newPlaylistButton"
        public static let clearHistoryButton = "library.clearHistoryButton"
        public static let currentQueueRow = "library.currentQueueRow"
        public static let errorState = "library.errorState"
        public static let errorBanner = "library.errorBanner"
        public static let loadingIndicator = "library.loadingIndicator"
        public static let likedErrorState = "library.likedErrorState"
        public static let likedEmptyState = "library.likedEmptyState"
        public static let likedLoadingIndicator = "library.likedLoadingIndicator"
        public static let emptyState = "library.emptyState"
        public static let signedOutSubscriptionsPrompt = "library.signedOutSubscriptionsPrompt"
        public static let tvChipBar = "library.chipBar"
        public static let bookmarksAddField = "library.bookmarks.addField"
        public static let bookmarksAddButton = "library.bookmarks.addButton"
        public static let localPlaylistAddField = "library.localPlaylist.addField"
        public static let localPlaylistAddButton = "library.localPlaylist.addButton"
        // W15 history search/filter (values byte-identical to former literals)
        public static let historySearchField = "library.history.searchField"
        public static let historyClearSearchButton = "library.history.clearSearchButton"
        public static let historyDateFilter = "library.history.dateFilter"
        public static let historyDeleteMatchingButton = "library.history.deleteMatchingButton"
        public static let historyNoMatchesState = "library.history.noMatchesState"
        // W15/V3 subscriptions transfer (values byte-identical to former literals)
        public static let subscriptionsImportButton = "library.subscriptions.importButton"
        public static let subscriptionsExportOPMLButton = "library.subscriptions.exportOPMLButton"
        public static let subscriptionsExportCSVButton = "library.subscriptions.exportCSVButton"
        public static let subscriptionsImportPreview = "library.subscriptions.importPreview"
        public static let subscriptionsImportSummary = "library.subscriptions.importSummary"
        public static let subscriptionsImportProgress = "library.subscriptions.importProgress"
        public static let subscriptionsImportResult = "library.subscriptions.importResult"
        public static let subscriptionsImportApplyButton = "library.subscriptions.importApplyButton"
        public static let subscriptionsImportCancelButton = "library.subscriptions.importCancelButton"
        public static let subscriptionsImportDoneButton = "library.subscriptions.importDoneButton"
        // W17/V4 playlist transfer (values byte-identical to former literals)
        public static let playlistsImportPreview = "library.playlists.importPreview"
        public static let playlistsImportSummary = "library.playlists.importSummary"
        public static let playlistsImportNameField = "library.playlists.importNameField"
        public static let playlistsImportDestinationPicker = "library.playlists.importDestinationPicker"
        public static let playlistsImportProgress = "library.playlists.importProgress"
        public static let playlistsImportResult = "library.playlists.importResult"
        public static let playlistsImportApplyButton = "library.playlists.importApplyButton"
        public static let playlistsImportCancelButton = "library.playlists.importCancelButton"
        public static let playlistsImportDoneButton = "library.playlists.importDoneButton"
        public static let playlistsExportSheet = "library.playlists.exportSheet"
        public static let playlistsExportShareButton = "library.playlists.exportShareButton"
        public static let playlistsExportCancelButton = "library.playlists.exportCancelButton"

        public static func chip(_ sectionRawValue: String) -> String {
            "library.chip.\(sectionRawValue.lowercased())"
        }

        public static func picker(_ sectionRawValue: String) -> String {
            "library.picker.\(sectionRawValue.lowercased())"
        }
    }

    // MARK: - Browse / feeds

    public enum Browse {
        public static let loadingIndicator = "browse.loadingIndicator"
        public static let errorState = "browse.errorState"
        public static let errorBanner = "browse.errorBanner"
        public static let emptyState = "browse.emptyState"
        public static let guestBanner = "browse.guestBanner"
        public static let section = "browse.section"
        public static let shortsSection = "shorts.section"

        public static func videoCard(_ id: String) -> String {
            "video.card.\(id)"
        }
    }

    public enum RSS {
        public static let manageFeedsButton = "rss.manageFeedsButton"
        public static let addFeedButton = "rss.addFeedButton"
        public static let emptyAddFeedButton = "rss.emptyAddFeedButton"
        public static let errorState = "rss.errorState"
        public static let errorBanner = "rss.errorBanner"
        public static let loadingIndicator = "rss.loadingIndicator"
        public static let emptyState = "rss.emptyState"
    }

    // MARK: - Channel switcher

    public enum ChannelSwitcher {
        public static let notSignedInState = "channelSwitcher.notSignedInState"
        public static let noChannelsState = "channelSwitcher.noChannelsState"
        public static let signInButton = "channelSwitcher.signInButton"
        public static let retryButton = "channelSwitcher.retryButton"
        public static let loadingIndicator = "channelSwitcher.loadingIndicator"
        public static let list = "channelSwitcher.list"

        public static func row(_ pageId: String?) -> String {
            "channelSwitcher.row.\(pageId ?? "primary")"
        }
    }

    // MARK: - Mini player

    // MARK: - Download format picker (W17; values byte-identical to former literals)

    public enum DownloadFormat {
        public static let picker = "download.formatPicker"
        public static let audioOnly = "download.formatPicker.audioOnly"

        public static func video(_ height: Int) -> String {
            "download.formatPicker.video.\(height)"
        }
    }

    // MARK: - Chromecast (V3; values byte-identical to former literals)

    public enum Cast {
        public static let errorLabel = "cast.errorLabel"
        public static let searchingRow = "cast.searchingRow"
        public static let noMediaLabel = "cast.noMediaLabel"
        public static let sessionDeviceLabel = "cast.sessionDeviceLabel"
        public static let playPauseButton = "cast.playPauseButton"
        public static let seekSlider = "cast.seekSlider"
        public static let stopButton = "cast.stopButton"
        public static let disconnectButton = "cast.disconnectButton"

        public static func device(_ id: String) -> String {
            "cast.device.\(id)"
        }
    }

    // MARK: - Submit Segment (V3; values byte-identical to former literals)

    public enum SubmitSegment {
        public static let sheet = "submitSegmentSheet"
        public static let cancelButton = "submitSegment.cancelButton"
        public static let categoryPicker = "submitSegment.categoryPicker"
        public static let validationMessage = "submitSegment.validationMessage"
        public static let submitButton = "submitSegment.submitButton"
    }

    // MARK: - Trending (V3; values byte-identical to former literals)

    public enum Trending {
        public static let shelf = "home.trendingShelf"
        public static let seeAllButton = "home.trendingSeeAllButton"
        public static let list = "trending.list"
        public static let retryButton = "trending.retryButton"
        public static let refreshRetryButton = "trending.refreshRetryButton"
    }

    public enum MiniPlayer {
        public static let bar = "miniPlayer.bar"
        public static let titleLabel = "miniPlayer.titleLabel"
        public static let playPauseButton = "miniPlayer.playPauseButton"
        public static let closeButton = "miniPlayer.closeButton"
    }

    // MARK: - Playlist picker sheet (UX-06)
    //
    // Byte-for-byte identical to the raw literals (and the
    // "\(identifierPrefix)NameField" / "\(identifierPrefix)ConfirmButton"
    // interpolations) they replaced in PlaylistPickerSheet.

    public enum PlaylistPicker {
        public static let newPlaylistButton = "playlistPicker.newPlaylistButton"
        public static let renameNameField = "playlistPicker.renameNameField"
        public static let renameConfirmButton = "playlistPicker.renameConfirmButton"
        public static let newNameField = "playlistPicker.newNameField"
        public static let newConfirmButton = "playlistPicker.newConfirmButton"

        public static func renaming(_ playlistID: String) -> String {
            "playlistPicker.renaming.\(playlistID)"
        }

        public static func menu(_ playlistID: String) -> String {
            "playlistPicker.menu.\(playlistID)"
        }
    }
    public enum Home {
        public static let feedErrorState = "home.feedErrorState"
        public static let feedErrorRetryButton = "home.feedErrorRetryButton"
        public static let feedEmptyState = "home.feedEmptyState"
        public static let feedRefreshButton = "home.feedRefreshButton"
        public static let refreshErrorBanner = "home.refreshErrorBanner"
        public static let refreshRetryButton = "home.refreshRetryButton"
    }

    public enum Channel {
        public static let header = "channel.header"
        public static let banner = "channel.banner"
        public static let title = "channel.title"
        public static let stats = "channel.stats"
        public static let subscribeButton = "channel.subscribeButton"
        public static let followButton = "channel.followButton"
        public static let notificationsToggle = "channel.notificationsToggle"
        public static let aboutTab = "channel.aboutTab"
        public static let playlistsGrid = "channel.playlistsGrid"
        public static let videoGrid = "channel.videoGrid"
        public static let searchBar = "channel.searchBar"
        public static let searchField = "channel.searchField"
        public static let searchClearButton = "channel.searchClearButton"
        public static let searchEmptyState = "channel.searchEmptyState"
        public static let searchEmptyClearButton = "channel.searchEmptyClearButton"
        public static let notificationMenu = "channel.notificationMenu"
        public static let playlistsLoadingMore = "channel.playlists.loadingMore"
        public static let playlistsLoadMoreError = "channel.playlists.loadMoreError"
        public static let playlistsLoadMoreRetryButton = "channel.playlists.loadMoreRetryButton"

        public static func emptyState(_ tab: String) -> String {
            "channel.emptyState.\(tab)"
        }

        public static func retryButton(_ tab: String) -> String {
            "channel.retryButton.\(tab)"
        }

        public static func aboutLink(_ index: Int) -> String {
            "channel.aboutLink.\(index)"
        }

        public static func playlist(_ id: String) -> String {
            "channel.playlist.\(id)"
        }
    }

    public enum Comments {
        public static let overlayRetryButton = "comments.overlay.retryButton"
        public static let watchPageRetryButton = "tosWatchPage.retryComments"
        public static let watchPageLoadMoreError = "tosWatchPage.loadMoreCommentsError"
        public static let watchPageLoadMoreRetryButton = "tosWatchPage.retryLoadMoreComments"

        public static func translateButton(_ commentId: String) -> String {
            "comment.translateButton.\(commentId)"
        }

        public static func showOriginalButton(_ commentId: String) -> String {
            "comment.showOriginalButton.\(commentId)"
        }

        public static func pinnedBadge(_ commentId: String) -> String {
            "comment.badge.pinned.\(commentId)"
        }

        public static func creatorBadge(_ commentId: String) -> String {
            "comment.badge.creator.\(commentId)"
        }

        public static func heartedBadge(_ commentId: String) -> String {
            "comment.badge.hearted.\(commentId)"
        }

        public static func likeButton(_ commentId: String) -> String {
            "comment.likeButton.\(commentId)"
        }

        public static func dislikeButton(_ commentId: String) -> String {
            "comment.dislikeButton.\(commentId)"
        }

        // W11 comment edit/delete UI: row action menu + edit sheet.
        public static let editSheet = "comment.editSheet"
        public static let editSheetField = "comment.editSheet.field"
        public static let editSheetSaveButton = "comment.editSheet.saveButton"
        public static let editSheetCancelButton = "comment.editSheet.cancelButton"

        public static func actionMenuButton(_ commentId: String) -> String {
            "comment.actionMenu.\(commentId)"
        }

        public static func editButton(_ commentId: String) -> String {
            "comment.editButton.\(commentId)"
        }

        public static func deleteButton(_ commentId: String) -> String {
            "comment.deleteButton.\(commentId)"
        }

        public static func pinButton(_ commentId: String) -> String {
            "comment.pinButton.\(commentId)"
        }
    }

    public enum Playlist {
        public static let header = "playlist.header"
        public static let headerCover = "playlist.header.cover"
        public static let headerTitle = "playlist.header.title"
        public static let headerCount = "playlist.header.count"
        public static let headerDescription = "playlist.header.description"
        public static let reorderButton = "playlistView.reorderButton"
        public static let shuffleButton = "playlistView.shuffleButton"
        public static let cloneButton = "playlistView.cloneButton"
        public static let cloneProgress = "playlistView.cloneProgress"
        public static let privacyLabel = "playlistView.privacyLabel"
        public static let editPrivacyButton = "playlistView.editPrivacyButton"
        public static let privacyCancelButton = "playlistView.privacyCancelButton"
        public static let privacySaveButton = "playlistView.privacySaveButton"
        public static let reorderList = "playlistView.reorderList"
        public static let errorState = "playlistView.errorState"
        public static let errorRetryButton = "playlistView.errorRetryButton"
        public static let emptyState = "playlistView.emptyState"
        public static let emptyRefreshButton = "playlistView.emptyRefreshButton"
        public static let feed = "playlistView.feed"
        public static let saveQueueButton = "playlistView.saveQueueButton"
        public static let clearQueueButton = "playlistView.clearQueueButton"
        public static let manageMenu = "playlistView.manageMenu"
        public static let editDescriptionButton = "playlistView.editDescriptionButton"
        public static let editDescriptionField = "playlistView.editDescriptionField"
        public static let editDescriptionSaveButton = "playlistView.editDescriptionSaveButton"
        public static let editDescriptionCancelButton = "playlistView.editDescriptionCancelButton"

        public static func videoCard(_ videoId: String) -> String {
            "video.card.\(videoId)"
        }

        public static func reorderRow(_ videoId: String) -> String {
            "playlist.reorderRow.\(videoId)"
        }

        public static func reorderMoveUp(_ videoId: String) -> String {
            "playlist.reorderMoveUp.\(videoId)"
        }

        public static func reorderMoveDown(_ videoId: String) -> String {
            "playlist.reorderMoveDown.\(videoId)"
        }
    }
}
