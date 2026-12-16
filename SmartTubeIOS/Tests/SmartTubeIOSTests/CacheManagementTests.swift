import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - CacheManagementTests (VX-04)

private enum PrefetchStubMode {
    case failure
    case successEmpty
}

private final class PrefetchStubURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var mode: PrefetchStubMode = .successEmpty

    static func setMode(_ newMode: PrefetchStubMode) {
        lock.withLock { mode = newMode }
    }

    static func currentMode() -> PrefetchStubMode {
        lock.withLock { mode }
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let host = url.host ?? ""
        var status = 200
        var body = Data("{}".utf8)
        if host.contains("sponsor.ajay.app") {
            if Self.currentMode() == .failure {
                status = 500
            } else if url.path.contains("skipSegments") {
                body = Data("[]".utf8)
            } else {
                body = Data("{}".utf8)
            }
        }
        guard
            let response = HTTPURLResponse(
                url: url, statusCode: status, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite("Video cache management (VX-04)", .serialized)
@MainActor
struct CacheManagementTests {

    private func makeTempDir() -> URL {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("st-cache-mgmt-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        return tmp
    }

    private func makeIsolatedCache(
        healthReporter: ServiceHealthReporter = .noop
    ) -> (VideoPreloadCache, VideoDiskCache) {
        let dir = makeTempDir()
        let disk = VideoDiskCache(cacheDir: dir)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PrefetchStubURLProtocol.self]
        let session = URLSession(configuration: config)
        let api = InnerTubeAPI(authToken: nil, session: session)
        let cache = VideoPreloadCache(
            api: api,
            sponsorBlock: SponsorBlockService(session: session, healthReporter: healthReporter),
            deArrow: DeArrowService(session: session, healthReporter: healthReporter),
            diskCache: disk,
            startPathMonitor: false)
        return (cache, disk)
    }

    @Test("prefetch failures are NOT cached; successful empty results ARE cached")
    func failureNotCachedEmptyCached() async {
        let recorder = TestServiceHealthRecorder()
        PrefetchStubURLProtocol.setMode(.failure)
        let (cache, disk) = makeIsolatedCache(healthReporter: recorder.reporter)
        defer { try? FileManager.default.removeItem(at: disk.cacheDir) }

        await cache.runPrefetchForTesting(
            videoId: "v-fail", sponsorCategories: [.sponsor], includePlayerInfo: false, includeDeArrow: true)

        var cached = await cache.consume(videoId: "v-fail")
        #expect(cached.sponsorSegments == nil)
        #expect(cached.deArrowBranding == nil)
        await cache.flushDiskWrites()
        var stats = await cache.cacheStats()
        #expect(stats.stats(for: .sponsorSegments).memoryEntries == 0)
        #expect(stats.stats(for: .sponsorSegments).diskEntries == 0)
        #expect(stats.stats(for: .deArrowBranding).memoryEntries == 0)
        #expect(stats.stats(for: .deArrowBranding).diskEntries == 0)
        #expect(recorder.failures.contains { $0.kind == .deArrow })
        #expect(recorder.failures.contains { $0.kind == .sponsorBlock })
        #expect(
            !FileManager.default.fileExists(
                atPath: disk.fileURL(videoId: "v-fail", dataType: "sponsorSegments").path))

        recorder.reset()
        PrefetchStubURLProtocol.setMode(.successEmpty)
        await cache.runPrefetchForTesting(
            videoId: "v-fail", sponsorCategories: [.sponsor], includePlayerInfo: false, includeDeArrow: true)

        cached = await cache.consume(videoId: "v-fail")
        #expect(cached.sponsorSegments == [])
        #expect(cached.deArrowBranding?.isEmpty == true)
        await cache.flushDiskWrites()
        stats = await cache.cacheStats()
        #expect(stats.stats(for: .sponsorSegments).memoryEntries == 1)
        #expect(stats.stats(for: .sponsorSegments).diskEntries == 1)
        #expect(stats.stats(for: .deArrowBranding).memoryEntries == 1)
        #expect(stats.stats(for: .deArrowBranding).diskEntries == 1)
        #expect(recorder.failures.isEmpty)
        #expect(recorder.successes.contains { $0.kind == .sponsorBlock && $0.itemCount == 0 })
        #expect(recorder.successes.contains { $0.kind == .deArrow })
    }

    @Test("clearCache(types:) removes memory entries and disk files for only that type")
    func clearCacheByType() async {
        let (cache, disk) = makeIsolatedCache()
        defer { try? FileManager.default.removeItem(at: disk.cacheDir) }

        let nextInfo = NextInfo(relatedVideos: [], likeStatus: .none, chapters: [])
        let segments = [SponsorSegment(start: 1, end: 5, category: .sponsor)]
        let branding = DeArrowService.BrandingInfo(title: "Better", thumbnailTimestamp: 4)
        await cache.store(nextInfo: nextInfo, for: "v1")
        await cache.store(sponsorSegments: segments, for: "v1")
        await cache.store(deArrowBranding: branding, for: "v1")
        await cache.flushDiskWrites()

        let before = await cache.cacheStats()
        #expect(before.stats(for: .nextInfo).memoryEntries == 1)
        #expect(before.stats(for: .nextInfo).diskEntries == 1)
        #expect(before.stats(for: .sponsorSegments).memoryEntries == 1)
        #expect(before.stats(for: .sponsorSegments).diskEntries == 1)
        #expect(before.stats(for: .deArrowBranding).memoryEntries == 1)
        #expect(before.stats(for: .deArrowBranding).diskEntries == 1)
        #expect(before.diskTotalFiles == 3)
        #expect(before.diskTotalBytes > 0)

        await cache.clearCache(types: [.sponsorSegments])

        let after = await cache.cacheStats()
        #expect(after.stats(for: .sponsorSegments).memoryEntries == 0)
        #expect(after.stats(for: .sponsorSegments).diskEntries == 0)
        #expect(after.stats(for: .nextInfo).memoryEntries == 1)
        #expect(after.stats(for: .nextInfo).diskEntries == 1)
        #expect(after.stats(for: .deArrowBranding).memoryEntries == 1)
        #expect(after.stats(for: .deArrowBranding).diskEntries == 1)

        let sponsorURL = disk.fileURL(videoId: "v1", dataType: "sponsorSegments")
        let nextURL = disk.fileURL(videoId: "v1", dataType: "nextInfo")
        let deArrowURL = disk.fileURL(videoId: "v1", dataType: "deArrowBranding")
        #expect(!FileManager.default.fileExists(atPath: sponsorURL.path))
        #expect(FileManager.default.fileExists(atPath: nextURL.path))
        #expect(FileManager.default.fileExists(atPath: deArrowURL.path))

        let cached = await cache.consume(videoId: "v1")
        #expect(cached.sponsorSegments == nil)
        #expect(cached.nextInfo != nil)
        #expect(cached.deArrowBranding?.title == "Better")

        await cache.clearAllCaches()
        let cleared = await cache.cacheStats()
        #expect(cleared.totalMemoryEntries == 0)
        #expect(cleared.diskTotalFiles == 0)
        #expect(cleared.diskTotalBytes == 0)
        #expect(!FileManager.default.fileExists(atPath: nextURL.path))
        #expect(!FileManager.default.fileExists(atPath: deArrowURL.path))
    }

    @Test("VideoDiskCache reports per-type stats and removes selected types")
    func diskCacheStatsAndRemoval() {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let disk = VideoDiskCache(cacheDir: dir)
        let nextInfo = NextInfo(relatedVideos: [], likeStatus: .none, chapters: [])
        disk.store(nextInfo, videoId: "a", dataType: "nextInfo")
        disk.store([SponsorSegment(start: 0, end: 2, category: .sponsor)], videoId: "a", dataType: "sponsorSegments")
        disk.store(
            DeArrowService.BrandingInfo(title: nil, thumbnailTimestamp: nil), videoId: "b", dataType: "deArrowBranding")
        disk.synchronize()

        let stats = disk.stats()
        #expect(stats.totalFiles == 3)
        #expect(stats.stats(for: "nextInfo").fileCount == 1)
        #expect(stats.stats(for: "sponsorSegments").fileCount == 1)
        #expect(stats.stats(for: "deArrowBranding").fileCount == 1)
        #expect(stats.totalBytes > 0)

        disk.remove(dataTypes: ["sponsorSegments"])
        let after = disk.stats()
        #expect(after.totalFiles == 2)
        #expect(after.stats(for: "sponsorSegments").fileCount == 0)
        #expect(after.stats(for: "nextInfo").fileCount == 1)
        #expect(disk.load([SponsorSegment].self, videoId: "a", dataType: "sponsorSegments") == nil)
        #expect(disk.load(NextInfo.self, videoId: "a", dataType: "nextInfo") != nil)
    }
}
