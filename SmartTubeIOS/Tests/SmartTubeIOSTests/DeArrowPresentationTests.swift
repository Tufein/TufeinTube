import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - DeArrowPresentationTests
//
// Pure helper + non-mutating cache-read tests for DeArrow on TOS (W2).

@Suite("DeArrowPresentation + cache reads")
struct DeArrowPresentationTests {

    private func branding(title: String?, timestamp: Double?) -> DeArrowService.BrandingInfo {
        DeArrowService.BrandingInfo(title: title, thumbnailTimestamp: timestamp)
    }

    @Test("displayTitle honors enabled flag and non-empty community title")
    func displayTitleRules() {
        #expect(
            DeArrowPresentation.displayTitle(
                originalTitle: "Original", deArrowTitle: "Community", enabled: true) == "Community")
        #expect(
            DeArrowPresentation.displayTitle(
                originalTitle: "Original", deArrowTitle: "Community", enabled: false) == "Original")
        #expect(
            DeArrowPresentation.displayTitle(
                originalTitle: "Original", deArrowTitle: "", enabled: true) == "Original")
        #expect(
            DeArrowPresentation.displayTitle(
                originalTitle: "Original", deArrowTitle: nil, enabled: true) == "Original")
    }

    @Test("displayTitle branding overload uses branding.title")
    func displayTitleBrandingOverload() {
        let info = branding(title: "Better Title", timestamp: nil)
        #expect(DeArrowPresentation.displayTitle(originalTitle: "Raw", branding: info, enabled: true) == "Better Title")
        #expect(DeArrowPresentation.displayTitle(originalTitle: "Raw", branding: nil, enabled: true) == "Raw")
    }

    @Test("thumbnailURL builds timestamp URL only when enabled with valid timestamp")
    func thumbnailURLRules() {
        let url = DeArrowPresentation.thumbnailURL(videoId: "abc123", timestamp: 42.9, enabled: true)
        #expect(url?.absoluteString == "https://i.ytimg.com/vi/abc123/42.jpg")
        #expect(DeArrowPresentation.thumbnailURL(videoId: "abc123", timestamp: 42.9, enabled: false) == nil)
        #expect(DeArrowPresentation.thumbnailURL(videoId: "abc123", timestamp: nil, enabled: true) == nil)
        #expect(DeArrowPresentation.thumbnailURL(videoId: "abc123", timestamp: -1, enabled: true) == nil)
        #expect(DeArrowPresentation.thumbnailURL(videoId: "abc123", timestamp: .nan, enabled: true) == nil)
        #expect(DeArrowPresentation.thumbnailURL(videoId: "", timestamp: 1, enabled: true) == nil)
    }

    @Test("applying returns a copy with branding fields and leaves the original untouched")
    func applyingCopiesBranding() {
        let original = Video(id: "v1", title: "Raw", channelTitle: "Ch")
        let updated = DeArrowPresentation.applying(
            branding(title: "Clean", timestamp: 12.5), to: original)
        #expect(updated.deArrowTitle == "Clean")
        #expect(updated.deArrowThumbnailTimestamp == 12.5)
        #expect(updated.title == "Raw")
        #expect(original.deArrowTitle == nil)
        #expect(original.deArrowThumbnailTimestamp == nil)
    }

    @Test("applying with empty/nil branding returns the original video")
    func applyingEmptyBrandingIsNoOp() {
        let original = Video(id: "v2", title: "Raw", channelTitle: "Ch")
        #expect(DeArrowPresentation.applying(nil, to: original) == original)
        #expect(DeArrowPresentation.applying(DeArrowService.BrandingInfo.empty, to: original) == original)
    }

    @Test("cached DeArrow reads are non-mutating and batch lookup skips misses")
    func cacheNonMutatingReads() async {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("st-dearrow-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let cache = VideoPreloadCache(
            api: InnerTubeAPI(), diskCache: VideoDiskCache(cacheDir: dir), startPathMonitor: false)
        let info = branding(title: "Cached Title", timestamp: 77.0)
        await cache.store(deArrowBranding: info, for: "vid-cached")

        let single = await cache.cachedDeArrowBranding(for: "vid-cached")
        #expect(single == info)
        let missing = await cache.cachedDeArrowBranding(for: "vid-missing")
        #expect(missing == nil)
        let batch = await cache.cachedDeArrowBrandings(for: ["vid-cached", "vid-missing"])
        #expect(batch == ["vid-cached": info])
        let stats = await cache.cacheStats()
        #expect(stats.stats(for: .deArrowBranding).memoryEntries == 1)
        #expect(stats.stats(for: .deArrowBranding).diskEntries == 1)
        await cache.flushDiskWrites()
        try? FileManager.default.removeItem(at: dir)
    }
}
