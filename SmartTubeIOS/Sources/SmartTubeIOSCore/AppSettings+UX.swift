import Foundation

// MARK: - SettingsSection
//
// Logical Settings-screen sections. Used by SettingsStore.resetSection(_:) so a
// user can restore one section without touching any other preference.

public enum SettingsSection: String, CaseIterable, Sendable {
    case player
    case gestures
    case captions
    case general
    case privacy
    case interface
    case watchPage
    case returnYouTubeDislike
    case sponsorBlock
    case deArrow
    case parentalControls
    case about
    case experimental

    public var title: String {
        switch self {
        case .player: return "Player"
        case .gestures: return "Gestures"
        case .captions: return "Captions"
        case .general: return "General"
        case .privacy: return "Privacy & Filters"
        case .interface: return "Interface"
        case .watchPage: return "Watch Page"
        case .returnYouTubeDislike: return "Return YouTube Dislike"
        case .sponsorBlock: return "SponsorBlock"
        case .deArrow: return "DeArrow"
        case .parentalControls: return "Parental Controls"
        case .about: return "About"
        case .experimental: return "Experimental"
        }
    }
}

extension AppSettings {
    /// Resets every preference that belongs to `section` to its default value.
    /// Other sections are untouched. `settingsPINHash` is never modified here —
    /// removing or changing a PIN always goes through `ParentalControlsSheet`,
    /// which requires the current PIN or biometrics.
    public mutating func reset(_ section: SettingsSection) {
        let defaults = AppSettings()
        switch section {
        case .player: resetPlayer(defaults)
        case .gestures: resetGestures(defaults)
        case .captions: resetCaptions(defaults)
        case .general: resetGeneral(defaults)
        case .privacy: resetPrivacy(defaults)
        case .interface: resetInterface(defaults)
        case .watchPage: resetWatchPage(defaults)
        case .returnYouTubeDislike: resetReturnYouTubeDislike(defaults)
        case .sponsorBlock: resetSponsorBlock(defaults)
        case .deArrow: deArrowEnabled = defaults.deArrowEnabled
        case .parentalControls: resetParentalControls(defaults)
        case .about: disableAnalytics = defaults.disableAnalytics
        case .experimental: useTOSPlayerOnMac = defaults.useTOSPlayerOnMac
        }
    }

    private mutating func resetPlayer(_ defaults: AppSettings) {
        preferredQuality = defaults.preferredQuality
        playbackSpeed = defaults.playbackSpeed
        channelPlaybackSpeeds = defaults.channelPlaybackSpeeds
        autoplayEnabled = defaults.autoplayEnabled
        subtitlesLanguage = defaults.subtitlesLanguage
        backgroundPlaybackEnabled = defaults.backgroundPlaybackEnabled
        landscapeAlwaysPlay = defaults.landscapeAlwaysPlay
        pipEnabled = defaults.pipEnabled
        miniPlayerEnabled = defaults.miniPlayerEnabled
        seekBackSeconds = defaults.seekBackSeconds
        seekForwardSeconds = defaults.seekForwardSeconds
        controlsHideTimeout = defaults.controlsHideTimeout
        videoGravityMode = defaults.videoGravityMode
        loopEnabled = defaults.loopEnabled
        shuffleEnabled = defaults.shuffleEnabled
        queueShuffleEnabled = defaults.queueShuffleEnabled
        hidePlayerTopControls = defaults.hidePlayerTopControls
        customPlaybackSpeeds = defaults.customPlaybackSpeeds
        rememberQualityPerChannel = defaults.rememberQualityPerChannel
        channelPreferredQualities = defaults.channelPreferredQualities
        queueRepeatMode = defaults.queueRepeatMode
        sleepTimerFadeOutEnabled = defaults.sleepTimerFadeOutEnabled
        preferredAudioLanguage = defaults.preferredAudioLanguage
        audioOnlyMode = defaults.audioOnlyMode
        codecPreference = defaults.codecPreference
        cellularQualityCap = defaults.cellularQualityCap
        downloadMaxConcurrentDownloads = defaults.downloadMaxConcurrentDownloads
        keepScreenOnEnabled = defaults.keepScreenOnEnabled
    }

    private mutating func resetGestures(_ defaults: AppSettings) {
        gestureSensitivity = defaults.gestureSensitivity
        gestureEdgeZoneFraction = defaults.gestureEdgeZoneFraction
        doubleTapSeekEnabled = defaults.doubleTapSeekEnabled
        doubleTapSeekZoneFraction = defaults.doubleTapSeekZoneFraction
        holdForSpeedEnabled = defaults.holdForSpeedEnabled
        holdForSpeedRate = defaults.holdForSpeedRate
        gestureHUDStyle = defaults.gestureHUDStyle
        hapticsStrength = defaults.hapticsStrength
    }

    private mutating func resetCaptions(_ defaults: AppSettings) {
        captionStyle = defaults.captionStyle
        preferredCaptionLanguage = defaults.preferredCaptionLanguage
        transcriptLanguageCode = defaults.transcriptLanguageCode
    }

    private mutating func resetGeneral(_ defaults: AppSettings) {
        searchRegion = defaults.searchRegion
        historyState = defaults.historyState
        iCloudSyncEnabled = defaults.iCloudSyncEnabled
        channelNotificationsEnabled = defaults.channelNotificationsEnabled
        poTokenServiceURL = defaults.poTokenServiceURL
    }

    private mutating func resetPrivacy(_ defaults: AppSettings) {
        incognitoModeEnabled = defaults.incognitoModeEnabled
        contentFiltersEnabled = defaults.contentFiltersEnabled
        blockedKeywords = defaults.blockedKeywords
        blockedChannels = defaults.blockedChannels
    }

    private mutating func resetInterface(_ defaults: AppSettings) {
        themeName = defaults.themeName
        accentColor = defaults.accentColor
        compactThumbnails = defaults.compactThumbnails
        highResThumbnails = defaults.highResThumbnails
        hideWatchedVideos = defaults.hideWatchedVideos
        hideMostRelevantSection = defaults.hideMostRelevantSection
        hideWatchedThreshold = defaults.hideWatchedThreshold
        disableLiquidGlass = defaults.disableLiquidGlass
        hideShorts = defaults.hideShorts
        hideLiveShorts = defaults.hideLiveShorts
        hideVideoPremieres = defaults.hideVideoPremieres
        feedFocusMode = defaults.feedFocusMode
        hideShortsRow = defaults.hideShortsRow
        showContinueWatchingShelf = defaults.showContinueWatchingShelf
        perDeviceRecommendationsEnabled = defaults.perDeviceRecommendationsEnabled
        density = defaults.density
        gridColumnsPortrait = defaults.gridColumnsPortrait
        gridColumnsLandscape = defaults.gridColumnsLandscape
        enabledSections = defaults.enabledSections
        defaultSection = defaults.defaultSection
        appIconName = defaults.appIconName
    }

    private mutating func resetWatchPage(_ defaults: AppSettings) {
        watchPageShowActions = defaults.watchPageShowActions
        watchPageActionOrder = defaults.watchPageActionOrder
        watchPageHiddenActions = defaults.watchPageHiddenActions
        watchPageShowChapters = defaults.watchPageShowChapters
        watchPageShowComments = defaults.watchPageShowComments
        watchPageShowRelated = defaults.watchPageShowRelated
        watchPageShowSponsorInfo = defaults.watchPageShowSponsorInfo
        watchPageShowDescription = defaults.watchPageShowDescription
        hapticsEnabled = defaults.hapticsEnabled
    }

    private mutating func resetReturnYouTubeDislike(_ defaults: AppSettings) {
        returnYouTubeDislikeEnabled = defaults.returnYouTubeDislikeEnabled
        rydShowExactCounts = defaults.rydShowExactCounts
        rydShowPercentage = defaults.rydShowPercentage
        rydRatioStyle = defaults.rydRatioStyle
    }

    private mutating func resetSponsorBlock(_ defaults: AppSettings) {
        sponsorBlockEnabled = defaults.sponsorBlockEnabled
        sponsorBlockActions = defaults.sponsorBlockActions
        sponsorBlockMinSegmentDuration = defaults.sponsorBlockMinSegmentDuration
        sponsorBlockExcludedChannels = defaults.sponsorBlockExcludedChannels
        hideSponsorToasts = defaults.hideSponsorToasts
    }

    private mutating func resetParentalControls(_ defaults: AppSettings) {
        appLockEnabled = defaults.appLockEnabled
        useBiometricsForAppLock = defaults.useBiometricsForAppLock
        useBiometricsForSettingsLock = defaults.useBiometricsForSettingsLock
        safeModeEnabled = defaults.safeModeEnabled
    }
}

// MARK: - Settings export / import

/// JSON envelope used for Settings export/import. Versioned so future format
/// changes can be rejected or migrated explicitly.
public struct SettingsExportEnvelope: Codable {
    public static let currentFormatVersion = 1

    public let formatVersion: Int
    public let exportedAt: Date
    public let settings: AppSettings

    public init(
        formatVersion: Int = SettingsExportEnvelope.currentFormatVersion, exportedAt: Date, settings: AppSettings
    ) {
        self.formatVersion = formatVersion
        self.exportedAt = exportedAt
        self.settings = settings
    }
}

public enum SettingsTransferError: Error, LocalizedError, Equatable, Sendable {
    case invalidFormat
    case unsupportedVersion(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidFormat:
            return "The file is not a valid TufeinTube settings export."
        case .unsupportedVersion(let version):
            return "This settings export uses format version \(version), which is not supported by this app version."
        }
    }
}

public enum SettingsTransferCodec {
    /// Encodes settings into a versioned JSON document. The parental-control PIN
    /// hash is always stripped: a settings backup must never carry credentials.
    public static func encodeExport(settings: AppSettings, date: Date = Date()) throws -> Data {
        var sanitized = settings
        sanitized.settingsPINHash = nil
        let envelope = SettingsExportEnvelope(exportedAt: date, settings: sanitized)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(envelope)
    }

    /// Decodes an export and returns the imported settings. The local PIN hash is
    /// preserved verbatim — an imported file can neither set nor clear a device's
    /// PIN/app lock. Any `settingsPINHash` value present in the file is ignored.
    public static func decodeImport(_ data: Data, preservingPINHash: String?) throws -> AppSettings {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let envelope: SettingsExportEnvelope
        do {
            envelope = try decoder.decode(SettingsExportEnvelope.self, from: data)
        } catch {
            throw SettingsTransferError.invalidFormat
        }
        guard envelope.formatVersion >= 1, envelope.formatVersion <= SettingsExportEnvelope.currentFormatVersion
        else {
            throw SettingsTransferError.unsupportedVersion(envelope.formatVersion)
        }
        var imported = envelope.settings
        imported.settingsPINHash = preservingPINHash
        return imported
    }
}
