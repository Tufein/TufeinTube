import AVFoundation
import SmartTubeIOSCore
import os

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
    func applyPreferredQualityHintIfChanged(from previous: AppSettings.VideoQuality) {
        guard previous != settings.preferredQuality,
            currentVideo != nil,
            !isLoading,
            player.currentItem != nil
        else { return }
        guard let item = player.currentItem else { return }
        if let maxH = settings.preferredQuality.maxHeight {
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
