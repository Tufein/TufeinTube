import AVFoundation
import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - PlaybackIntelligenceTests (V5 playback intelligence)
//
// Codec preference migration/ranking, cellular quality cap resolution, and
// Low Power Mode gates. All pure: no live network, no real NWPathMonitor
// (snapshots are driven through the pure mapping / `applySnapshot` seam),
// no sleeps.

private func decodeSettings(_ json: String) throws -> AppSettings {
    try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
}

// MARK: - Codec preference migration

@Suite("V5 codec preference — AppSettings migration")
struct CodecPreferenceMigrationTests {

    @Test("Legacy preferH264=true migrates to .h264")
    func legacyTrueMigratesToH264() throws {
        let settings = try decodeSettings(#"{ "preferH264": true }"#)
        #expect(settings.codecPreference == .h264)
        #expect(settings.preferH264 == true)
    }

    @Test("Legacy preferH264=false migrates to .auto")
    func legacyFalseMigratesToAuto() throws {
        let settings = try decodeSettings(#"{ "preferH264": false }"#)
        #expect(settings.codecPreference == .auto)
        #expect(settings.preferH264 == false)
    }

    @Test("Absent legacy key and absent codec key decode to .auto")
    func absentKeysDecodeToAuto() throws {
        let settings = try decodeSettings("{}")
        #expect(settings.codecPreference == .auto)
        #expect(AppSettings().codecPreference == .auto)
    }

    @Test("Explicit codecPreference key wins over the legacy Bool")
    func newKeyWinsOverLegacy() throws {
        let av1OverLegacyTrue = try decodeSettings(#"{ "preferH264": true, "codecPreference": "av1" }"#)
        #expect(av1OverLegacyTrue.codecPreference == .av1)
        #expect(av1OverLegacyTrue.preferH264 == false)

        let h264OverLegacyFalse = try decodeSettings(#"{ "preferH264": false, "codecPreference": "h264" }"#)
        #expect(h264OverLegacyFalse.codecPreference == .h264)
        #expect(h264OverLegacyFalse.preferH264 == true)
    }

    @Test("Invalid codecPreference value falls back to the legacy-derived preference")
    func invalidNewKeyFallsBackToLegacy() throws {
        let settings = try decodeSettings(#"{ "preferH264": true, "codecPreference": "bogus" }"#)
        #expect(settings.codecPreference == .h264)
    }

    @Test("codecPreference and cellularQualityCap round-trip through Codable")
    func newKeysRoundTrip() throws {
        var settings = AppSettings()
        settings.codecPreference = .vp9
        settings.cellularQualityCap = .q720

        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded.codecPreference == .vp9)
        #expect(decoded.cellularQualityCap == .q720)
    }

    @Test("Legacy Bool and codecPreference stay in sync when set directly")
    func legacyBoolSyncsBothWays() {
        var settings = AppSettings()

        settings.codecPreference = .h264
        #expect(settings.preferH264 == true)

        settings.preferH264 = false
        #expect(settings.codecPreference == .auto)

        settings.preferH264 = true
        #expect(settings.codecPreference == .h264)

        settings.codecPreference = .av1
        #expect(settings.preferH264 == false)
    }

    @Test("reset(.player) restores codec preference and cellular cap to defaults")
    func resetRestoresDefaults() {
        var settings = AppSettings()
        settings.codecPreference = .av1
        settings.cellularQualityCap = .q480

        settings.reset(.player)

        #expect(settings.codecPreference == .auto)
        #expect(settings.preferH264 == false)
        #expect(settings.cellularQualityCap == .off)
    }

    @Test("Settings export/import preserves codec preference and cellular cap")
    func exportImportPreservesNewKeys() throws {
        var settings = AppSettings()
        settings.codecPreference = .av1
        settings.cellularQualityCap = .q1080
        settings.settingsPINHash = "secret-hash"

        let data = try SettingsTransferCodec.encodeExport(
            settings: settings, date: Date(timeIntervalSince1970: 0))
        let imported = try SettingsTransferCodec.decodeImport(data, preservingPINHash: nil)

        #expect(imported.codecPreference == .av1)
        #expect(imported.cellularQualityCap == .q1080)
        #expect(imported.settingsPINHash == nil, "PIN hash must never travel in an export")
    }

    @Test("Legacy export carrying only preferH264 migrates on import")
    func legacyExportMigrates() throws {
        let json = """
            {
                "formatVersion": 1,
                "exportedAt": "2026-01-01T00:00:00Z",
                "settings": { "preferH264": true }
            }
            """
        let imported = try SettingsTransferCodec.decodeImport(Data(json.utf8), preservingPINHash: nil)
        #expect(imported.codecPreference == .h264)
    }

    @Test("CodecPreference.matches follows the mimeType/codecs strings")
    func matchesMimeTypes() {
        #expect(AppSettings.CodecPreference.h264.matches(mimeType: #"video/mp4; codecs="avc1.640028""#))
        #expect(!AppSettings.CodecPreference.h264.matches(mimeType: #"video/mp4; codecs="av01.0.12M.08""#))
        #expect(AppSettings.CodecPreference.av1.matches(mimeType: #"video/mp4; codecs="av01.0.12M.08""#))
        #expect(AppSettings.CodecPreference.vp9.matches(mimeType: #"video/webm; codecs="vp09.00.10.08""#))
        #expect(AppSettings.CodecPreference.vp9.matches(mimeType: #"video/mp4; codecs="vp9""#))
        #expect(!AppSettings.CodecPreference.auto.matches(mimeType: #"video/mp4; codecs="avc1.640028""#))
    }
}

// MARK: - Cellular quality cap resolution (pure, Core)

@Suite("V5 cellular quality cap — pure resolution")
struct CellularQualityCapResolutionTests {

    private func resolved(
        preferred: AppSettings.VideoQuality,
        cap: AppSettings.CellularQualityCap,
        interface: AppSettings.PlaybackInterfaceKind,
        manual: Bool = false
    ) -> AppSettings.VideoQuality {
        cap.resolvedQuality(preferredQuality: preferred, interfaceKind: interface, hasManualOverride: manual)
    }

    @Test("Cellular caps automatic quality at min(preferred, cap)")
    func cellularCaps() {
        #expect(resolved(preferred: .auto, cap: .q720, interface: .cellular) == .q720)
        #expect(resolved(preferred: .q1080, cap: .q720, interface: .cellular) == .q720)
        #expect(resolved(preferred: .q480, cap: .q720, interface: .cellular) == .q480)
        #expect(resolved(preferred: .q720, cap: .q480, interface: .cellular) == .q480)
        #expect(resolved(preferred: .q1080, cap: .q1080, interface: .cellular) == .q1080)
        #expect(resolved(preferred: .auto, cap: .q480, interface: .cellular) == .q480)
    }

    @Test("Wi-Fi and unknown interfaces are never capped")
    func wifiAndUnknownUncapped() {
        for interface in [AppSettings.PlaybackInterfaceKind.wifi, .unknown] {
            #expect(
                resolved(preferred: .q1080, cap: .q480, interface: interface) == .q1080,
                "\(interface) must not cap")
            #expect(resolved(preferred: .auto, cap: .q480, interface: interface) == .auto)
        }
    }

    @Test("Cap .off is today's behaviour on every interface")
    func offIsIdentity() {
        for interface in AppSettings.PlaybackInterfaceKind.allCases {
            #expect(resolved(preferred: .q2160, cap: .off, interface: interface) == .q2160)
            #expect(resolved(preferred: .auto, cap: .off, interface: interface) == .auto)
        }
    }

    @Test("Manual per-video picks always win over the cellular cap")
    func manualOverrideWins() {
        #expect(resolved(preferred: .q2160, cap: .q480, interface: .cellular, manual: true) == .q2160)
        #expect(
            resolved(preferred: .auto, cap: .q480, interface: .cellular, manual: true) == .auto,
            "An explicit Auto pick is a manual pick and stays uncapped")
    }

    @Test("Defaults: cellular cap is .off")
    func defaultIsOff() {
        #expect(AppSettings().cellularQualityCap == .off)
        #expect(AppSettings.CellularQualityCap.off.maxHeight == nil)
    }
}

// MARK: - Codec ranking (PlaybackQualityManager.selectBestVideoFormat)

@Suite("V5 codec preference — format ranking")
@MainActor
struct CodecRankingTests {

    private func format(height: Int, mimeType: String, bitrate: Int, name: String) -> VideoFormat {
        VideoFormat(
            label: "\(height)p", width: height * 16 / 9, height: height, fps: 30,
            mimeType: mimeType, url: URL(string: "https://example.com/\(name)"), bitrate: bitrate)
    }

    private var h2641080: VideoFormat {
        format(height: 1080, mimeType: #"video/mp4; codecs="avc1.640028""#, bitrate: 8_000_000, name: "h2641080")
    }
    private var av12160: VideoFormat {
        format(height: 2160, mimeType: #"video/mp4; codecs="av01.0.12M.08""#, bitrate: 20_000_000, name: "av12160")
    }
    private var av11080LowBitrate: VideoFormat {
        format(height: 1080, mimeType: #"video/mp4; codecs="av01.0.09M.08""#, bitrate: 4_000_000, name: "av1_1080")
    }

    @Test("Auto keeps today's order: height desc, then bitrate desc")
    func autoKeepsCurrentOrder() {
        let picked = PlaybackQualityManager.selectBestVideoFormat(
            from: [h2641080, av12160], preferredMaxHeight: nil,
            codecPreference: .auto)
        #expect(picked?.url == av12160.url, "Auto must not reprioritise codecs — highest format wins")
    }

    @Test("AV1 preference breaks height ties toward AV1 even at lower bitrate")
    func av1TieBreak() {
        let picked = PlaybackQualityManager.selectBestVideoFormat(
            from: [h2641080, av11080LowBitrate], preferredMaxHeight: nil,
            codecPreference: .av1)
        #expect(picked?.url == av11080LowBitrate.url)
    }

    @Test("AV1 preference never drops resolution for codec")
    func av1DoesNotDropHeight() {
        let av1720 = format(
            height: 720, mimeType: #"video/mp4; codecs="av01.0.05M.08""#, bitrate: 2_000_000, name: "av1720")
        let picked = PlaybackQualityManager.selectBestVideoFormat(
            from: [av1720, av12160], preferredMaxHeight: nil,
            codecPreference: .av1)
        #expect(picked?.url == av12160.url)
    }

    @Test("H.264 preference keeps the legacy primary order (anti-403)")
    func h264PrimaryLegacyOrder() {
        let picked = PlaybackQualityManager.selectBestVideoFormat(
            from: [av12160, h2641080], preferredMaxHeight: nil,
            codecPreference: .h264)
        #expect(picked?.url == h2641080.url, "H.264 must still beat higher AV1, as legacy preferH264 did")
    }

    @Test("Legacy preferH264 parameter maps onto the same orders when no codecPreference is passed")
    func legacyParameterCompatibility() {
        let legacyTrue = PlaybackQualityManager.selectBestVideoFormat(
            from: [av12160, h2641080], preferredMaxHeight: nil, preferH264: true)
        #expect(legacyTrue?.url == h2641080.url)

        let legacyFalse = PlaybackQualityManager.selectBestVideoFormat(
            from: [av12160, h2641080], preferredMaxHeight: nil, preferH264: false)
        #expect(legacyFalse?.url == av12160.url)
    }

    @Test("VP9 preference breaks height ties toward VP9")
    func vp9TieBreak() {
        let vp91080 = format(
            height: 1080, mimeType: #"video/mp4; codecs="vp09.00.10.08""#, bitrate: 4_000_000, name: "vp91080")
        let picked = PlaybackQualityManager.selectBestVideoFormat(
            from: [h2641080, vp91080], preferredMaxHeight: nil,
            codecPreference: .vp9)
        #expect(picked?.url == vp91080.url)
    }

    @Test("Explicit codecPreference wins over the legacy preferH264 parameter")
    func codecPreferenceWinsOverParameter() {
        let picked = PlaybackQualityManager.selectBestVideoFormat(
            from: [h2641080, av11080LowBitrate], preferredMaxHeight: nil,
            preferH264: true, codecPreference: .av1)
        #expect(picked?.url == av11080LowBitrate.url)
    }

    @Test("Height cap still applies with a codec preference")
    func capAppliesWithPreference() {
        let av1720 = format(
            height: 720, mimeType: #"video/mp4; codecs="av01.0.05M.08""#, bitrate: 2_000_000, name: "av1720_cap")
        let picked = PlaybackQualityManager.selectBestVideoFormat(
            from: [av12160, h2641080, av1720], preferredMaxHeight: 720,
            codecPreference: .av1)
        #expect(picked?.url == av1720.url)
    }
}

// MARK: - Cellular cap at the manager seam (manual picks win)

private final class V5MockPlayer: PlayerItemSwappable {
    var rate: Float = 0
    func replaceCurrentItem(with item: AVPlayerItem?) {}
}

@MainActor
private final class V5MockQualityDelegate: QualityContext, QualityEventHandler {
    var playerInfo: PlayerInfo?
    var settings = AppSettings()
    var currentVideo: Video?
    var currentTime: TimeInterval = 0
    var toastMessage: String?
    var isSwappingItem = false
    var isQualityChangePending = false
    func qualityItemDidBecomeReady(_ item: AVPlayerItem, seekTo: TimeInterval) {}
    // swiftlint:disable:next async_without_await
    func qualityItemDidFail(error: Error?, quality: AppSettings.VideoQuality, hasAppliedH264Cap: Bool) async {}
    // swiftlint:disable:next async_without_await
    func qualitySelectDASHFormat(videoURL: URL, audioURL: URL, seekTo: TimeInterval) async {}
}

@Suite("V5 cellular quality cap — effectiveQuality seam")
@MainActor
struct CellularCapEffectiveQualityTests {

    @MainActor
    private func makeManager(
        preferred: AppSettings.VideoQuality,
        cap: AppSettings.CellularQualityCap,
        interface: AppSettings.PlaybackInterfaceKind
    ) -> (PlaybackQualityManager, V5MockQualityDelegate) {
        let manager = PlaybackQualityManager(player: V5MockPlayer())
        let delegate = V5MockQualityDelegate()
        delegate.settings.preferredQuality = preferred
        delegate.settings.cellularQualityCap = cap
        manager.delegate = delegate
        manager.interfaceKindProvider = { interface }
        return (manager, delegate)
    }

    private func format(height: Int) -> VideoFormat {
        VideoFormat(
            label: "\(height)p", width: height * 16 / 9, height: height, fps: 30,
            mimeType: #"video/mp4; codecs="avc1.640028""#,
            url: URL(string: "https://example.com/\(height)"))
    }

    @Test("No pick: cellular caps the persisted default")
    @MainActor
    func noPickCellularCaps() {
        let (manager, delegate) = makeManager(preferred: .q1080, cap: .q720, interface: .cellular)
        #expect(manager.effectiveQuality == .q720)
        _ = delegate
    }

    @Test("No pick: Wi-Fi leaves the persisted default alone")
    @MainActor
    func noPickWifiUncapped() {
        let (manager, delegate) = makeManager(preferred: .q1080, cap: .q720, interface: .wifi)
        #expect(manager.effectiveQuality == .q1080)
        _ = delegate
    }

    @Test("No pick: cap .off leaves cellular alone (today's behaviour)")
    @MainActor
    func noPickCapOff() {
        let (manager, delegate) = makeManager(preferred: .auto, cap: .off, interface: .cellular)
        #expect(manager.effectiveQuality == .auto)
        _ = delegate
    }

    @Test("Manual pick above the cellular cap wins")
    @MainActor
    func manualPickWinsOverCap() async {
        let (manager, delegate) = makeManager(preferred: .q720, cap: .q480, interface: .cellular)
        manager.selectFormat(format(height: 1080))
        await manager.waitForQualityTask()
        #expect(manager.effectiveQuality == .q1080, "Manual picks always win over the cellular cap")
        _ = delegate
    }

    @Test("Explicit Auto pick wins over the cellular cap")
    @MainActor
    func explicitAutoWinsOverCap() async {
        let (manager, delegate) = makeManager(preferred: .q1080, cap: .q480, interface: .cellular)
        manager.selectFormat(nil)
        await manager.waitForQualityTask()
        #expect(manager.effectiveQuality == .auto)
        _ = delegate
    }
}

// MARK: - Playback interface snapshot mapping (pure)

@Suite("V5 playback interface snapshot")
struct PlaybackInterfaceSnapshotTests {

    @Test("Satisfied cellular-only path is .cellular; Wi-Fi wins when both are present")
    func satisfiedPaths() {
        #expect(
            PlaybackInterfaceSnapshot(isSatisfied: true, usesCellular: true, usesWiFi: false).interfaceKind
                == .cellular)
        #expect(
            PlaybackInterfaceSnapshot(isSatisfied: true, usesCellular: false, usesWiFi: true).interfaceKind
                == .wifi)
        #expect(
            PlaybackInterfaceSnapshot(isSatisfied: true, usesCellular: true, usesWiFi: true).interfaceKind
                == .wifi)
    }

    @Test("Unsatisfied or interface-less paths are .unknown")
    func unknownPaths() {
        #expect(
            PlaybackInterfaceSnapshot(isSatisfied: false, usesCellular: true, usesWiFi: false).interfaceKind
                == .unknown)
        #expect(
            PlaybackInterfaceSnapshot(isSatisfied: true, usesCellular: false, usesWiFi: false).interfaceKind
                == .unknown)
    }

    @Test("Monitor without a platform source follows applied snapshots")
    @MainActor
    func monitorAppliesSnapshots() {
        let monitor = PlaybackInterfaceMonitor(startMonitoring: false)
        #expect(monitor.interfaceKind == .unknown)

        monitor.applySnapshot(PlaybackInterfaceSnapshot(isSatisfied: true, usesCellular: true, usesWiFi: false))
        #expect(monitor.interfaceKind == .cellular)

        monitor.applySnapshot(PlaybackInterfaceSnapshot(isSatisfied: true, usesCellular: false, usesWiFi: true))
        #expect(monitor.interfaceKind == .wifi)
    }
}

// MARK: - Low Power Mode gates (pure)

@Suite("V5 Low Power Mode — pure gates")
struct LowPowerPolicyTests {

    @Test("Ambient backdrop: Fill + thumbnail shows only when Low Power is off")
    func ambientGate() {
        #expect(
            LowPowerPlaybackPolicy.shouldShowAmbientBackdrop(
                videoFitMode: .fill, hasThumbnail: true, isLowPowerModeEnabled: false) == true)
        #expect(
            LowPowerPlaybackPolicy.shouldShowAmbientBackdrop(
                videoFitMode: .fill, hasThumbnail: true, isLowPowerModeEnabled: true) == false,
            "Low Power Mode hides the ambient backdrop")
        #expect(
            LowPowerPlaybackPolicy.shouldShowAmbientBackdrop(
                videoFitMode: .fit, hasThumbnail: true, isLowPowerModeEnabled: false) == false)
        #expect(
            LowPowerPlaybackPolicy.shouldShowAmbientBackdrop(
                videoFitMode: .fill, hasThumbnail: false, isLowPowerModeEnabled: false) == false)
    }

    @Test("Background quality upgrade is suppressed in Low Power Mode")
    func upgradeGate() {
        #expect(LowPowerPlaybackPolicy.shouldAllowBackgroundQualityUpgrade(isLowPowerModeEnabled: false) == true)
        #expect(LowPowerPlaybackPolicy.shouldAllowBackgroundQualityUpgrade(isLowPowerModeEnabled: true) == false)
    }
}
