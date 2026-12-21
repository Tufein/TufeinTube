import AVFoundation
import SmartTubeIOSCore
import os

#if canImport(Network)
import Network
#endif

private let qualityLog = CrashlyticsLogger(category: "Quality")

// MARK: - Stream Format / HLS Quality Selection (thin wrapper — logic lives in PlaybackQualityManager)

extension PlaybackViewModel {

    public func selectFormat(_ format: VideoFormat?) {
        if let fmt = format {
            qualityLog.notice(
                "[quality] selectFormat → \(fmt.qualityLabel) (\(fmt.codecShortLabel)) \(fmt.width)×\(fmt.height)@\(fmt.fps)fps"
            )
        } else {
            qualityLog.notice("[quality] selectFormat → Auto (clearing selectedFormat)")
        }
        qualityManager.selectFormat(format)
        // Refresh Stats for Nerds immediately so the overlay shows the new quality
        // without waiting for the next periodic-observer tick (which may not fire
        // while the player is loading the replacement item).
        if statsForNerdsVisible { updateStatsSnapshot() }
    }

    /// Quality cap for recovery/stream-selection paths: the per-video pick when
    /// one exists, otherwise the persisted default (`settings.preferredQuality`).
    var effectiveQuality: AppSettings.VideoQuality {
        qualityManager.effectiveQuality
    }

    func reloadHLSItem(seekTo time: TimeInterval, quality: AppSettings.VideoQuality) async {
        await qualityManager.reloadHLSItem(seekTo: time, quality: quality)
    }

    func fetchHLSVariantURLs(url: URL) async -> [Int: URL] {
        await qualityManager.fetchHLSVariantURLs(url: url)
    }

    static func deduplicatedVideoFormats(_ formats: [VideoFormat]) -> [VideoFormat] {
        PlaybackQualityManager.deduplicatedVideoFormats(formats)
    }

    func peakBitRate(for height: Int) -> Double {
        qualityManager.peakBitRate(for: height)
    }

    func reloadHLSItemH264Capped(seekTo time: TimeInterval) async {
        await qualityManager.reloadHLSItemH264Capped(seekTo: time)
    }

    /// Re-applies a live Settings change to the default quality preference on the
    /// current HLS item via ABR hints (no item replacement). No-op while loading
    /// or for items without HLS manifest; per-video picks are unaffected.
    ///
    /// V5: the applied quality is `effectiveQuality` — the persisted default
    /// resolved against the cellular quality cap, unless the user has a
    /// per-video pick for this video (which always wins). The trigger stays
    /// the persisted-default change (`updateSettings`); a Wi-Fi ↔ cellular
    /// hop on its own does not re-apply hints mid-playback.
    func applyPreferredQualityHintIfChanged(from previous: AppSettings.VideoQuality) {
        guard previous != settings.preferredQuality,
            currentVideo != nil,
            !isLoading,
            player.currentItem != nil
        else { return }
        guard let item = player.currentItem else { return }
        if let maxH = effectiveQuality.maxHeight {
            let height = CGFloat(maxH)
            item.preferredMaximumResolution = CGSize(width: height * 4, height: height)
            item.preferredPeakBitRate = peakBitRate(for: maxH)
            qualityLog.notice("[quality] live preferredQuality change → \(maxH)p ABR hints applied")
        } else {
            item.preferredMaximumResolution = .zero
            item.preferredPeakBitRate = 0
            qualityLog.notice("[quality] live preferredQuality change → Auto ABR hints cleared")
        }
    }
}

// MARK: - Playback interface monitoring (V5 cellular quality cap)
//
// `NWPathMonitor` lives here in the `SmartTubeIOS` target (Network framework);
// `SmartTubeIOSCore` only sees the pure `PlaybackInterfaceKind` result and
// the cap-resolution policy. The mapping from a platform path to a snapshot
// is the single seam; tests drive `applySnapshot(_:)` directly (or the
// snapshot's own `interfaceKind`) and never touch a real monitor.

/// Platform-neutral view of one network-path update for cap resolution:
/// satisfied (online), and which interface the path uses.
public struct PlaybackInterfaceSnapshot: Equatable, Sendable {
    public let isSatisfied: Bool
    public let usesCellular: Bool
    public let usesWiFi: Bool

    public init(isSatisfied: Bool, usesCellular: Bool, usesWiFi: Bool) {
        self.isSatisfied = isSatisfied
        self.usesCellular = usesCellular
        self.usesWiFi = usesWiFi
    }

    /// Wi-Fi wins when both interfaces are present (a path using Wi-Fi is
    /// not a cellular data path); unsatisfied paths and paths using neither
    /// (wired/other) are `.unknown`, which never caps quality.
    public var interfaceKind: AppSettings.PlaybackInterfaceKind {
        guard isSatisfied else { return .unknown }
        if usesWiFi { return .wifi }
        if usesCellular { return .cellular }
        return .unknown
    }
}

#if canImport(Network)
/// `NWPathMonitor`-backed snapshot source. A fresh monitor per `start()`
/// because `cancel()` is terminal — same pattern as
/// `NWPathNetworkPathSource` in `NetworkStatusMonitor.swift`.
final class NWPlaybackInterfaceSource: @unchecked Sendable {
    var onUpdate: (@Sendable (PlaybackInterfaceSnapshot) -> Void)?

    private var monitor: NWPathMonitor?

    func start() {
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        self.monitor = monitor
        // `.main` is the framework-required executor for `start(queue:)`
        // (not app-level async dispatch, which uses Swift concurrency):
        // the handler derives a `Sendable` snapshot, then hops to the
        // main actor through `onUpdate`.
        monitor.pathUpdateHandler = { [weak self] path in
            let interfaceTypes = Set(path.availableInterfaces.map(\.type))
            self?.onUpdate?(
                PlaybackInterfaceSnapshot(
                    isSatisfied: path.status == .satisfied,
                    usesCellular: interfaceTypes.contains(.cellular),
                    usesWiFi: interfaceTypes.contains(.wifi)))
        }
        monitor.start(queue: .main)
    }

    func stop() {
        monitor?.cancel()
        monitor = nil
    }
}
#endif

/// Tracks the current playback interface kind for the cellular quality cap.
/// The shared instance starts its platform monitor lazily on first access;
/// `PlaybackQualityManager` only consults it while a cellular cap is set,
/// so the default (cap `.off`) never starts monitoring at all.
@MainActor
@Observable
public final class PlaybackInterfaceMonitor {
    public static let shared = PlaybackInterfaceMonitor()

    public private(set) var interfaceKind: AppSettings.PlaybackInterfaceKind = .unknown

    #if canImport(Network)
    @ObservationIgnored private let source: NWPlaybackInterfaceSource?
    #endif

    /// - Parameter startMonitoring: `false` creates a monitor with no
    ///   platform source (tests drive `applySnapshot(_:)` directly).
    public init(startMonitoring: Bool = true) {
        #if canImport(Network)
        let source = startMonitoring ? NWPlaybackInterfaceSource() : nil
        self.source = source
        source?.onUpdate = { [weak self] snapshot in
            Task { @MainActor in
                self?.applySnapshot(snapshot)
            }
        }
        source?.start()
        #else
        _ = startMonitoring
        #endif
    }

    /// Applies one path snapshot. Internal (not private) so unit tests can
    /// drive deterministic interface transitions without a real monitor.
    func applySnapshot(_ snapshot: PlaybackInterfaceSnapshot) {
        interfaceKind = snapshot.interfaceKind
    }
}

// MARK: - Low Power Mode policy (V5 playback intelligence)
//
// Pure gates over `ProcessInfo.isLowPowerModeEnabled`; callers read the
// process value and (for the ambient backdrop) observe
// `NSProcessInfoPowerStateDidChange` to re-evaluate — see
// `PlayerView+Lifecycle`. Kept free of `AmbientBackdropPolicy` (tvOS-excluded)
// so this file compiles on every platform; the Fill-thumbnail condition
// mirrors `AmbientBackdropPolicy.shouldShowAVPlayerBackdrop` there.

enum LowPowerPlaybackPolicy {
    /// AVPlayer Fill ambient backdrop: hidden in Low Power Mode (the
    /// blurred-thumbnail layer is pure decoration with a GPU cost).
    static func shouldShowAmbientBackdrop(
        videoFitMode: AppSettings.VideoFitMode,
        hasThumbnail: Bool,
        isLowPowerModeEnabled: Bool
    ) -> Bool {
        !isLowPowerModeEnabled && hasThumbnail && videoFitMode == .fill
    }

    /// Background quality upgrade (Fallback's `backgroundQualityUpgrade`):
    /// suppressed in Low Power Mode.
    ///
    /// Boundary (V5 wave): the only call sites that schedule the upgrade
    /// live inside `PlaybackViewModel+Fallback.swift` (read-only this wave),
    /// so this gate is not yet wired at a call site — it is the seam the
    /// integrator applies there (`guard LowPowerPlaybackPolicy
    /// .shouldAllowBackgroundQualityUpgrade(...)` before scheduling).
    /// No Quality-side call site exists to gate instead.
    static func shouldAllowBackgroundQualityUpgrade(isLowPowerModeEnabled: Bool) -> Bool {
        !isLowPowerModeEnabled
    }
}
