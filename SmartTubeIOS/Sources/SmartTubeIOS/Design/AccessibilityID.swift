import Foundation

// MARK: - AccessibilityID
//
// Central registry for accessibility identifiers. New and refactored views use
// these constants instead of raw string literals; existing raw values are kept
// byte-for-byte identical so XCUITest queries keep working.

public enum AccessibilityID {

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

    public enum CustomSpeeds {
        public static let addField = "settings.customSpeeds.addField"
        public static let addButton = "settings.customSpeeds.addButton"
    }

    public enum Diagnostics {
        public static let view = "settings.diagnostics.view"
        public static let logsText = "settings.diagnostics.logsText"
        public static let refreshButton = "settings.diagnostics.refreshButton"
        public static let clearCachesButton = "settings.diagnostics.clearCachesButton"
        public static let shareButton = "settings.diagnostics.shareButton"
    }

    public enum WatchPage {
        public static let liveBadge = "tosWatchPage.liveBadge"
        public static let upcomingBadge = "tosWatchPage.upcomingBadge"
        public static let liveChatSection = "tosWatchPage.liveChatSection"
        public static let liveChatStatus = "tosWatchPage.liveChatStatus"
        public static let liveChatMessage = "tosWatchPage.liveChatMessage"
        public static let liveChatRefreshButton = "tosWatchPage.liveChatRefreshButton"
        public static let liveChatRetryButton = "tosWatchPage.liveChatRetryButton"
    }

    public enum VideoCard {
        public static let liveBadge = "video.card.liveBadge"
    }
}
