import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import SmartTubeIOSCore

// MARK: - HomeWidgetSnapshotTests (task #353)

private func makePNG(width: Int, height: Int) -> Data {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let output = NSMutableData()
    let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return output as Data
}

private func video(
    _ id: String, isShort: Bool = false, isUpcoming: Bool = false, publishedAt: Date? = nil
) -> Video {
    var resultVideo = Video(
        id: id, title: "Title \(id)", channelTitle: "Channel",
        thumbnailURL: URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"))
    resultVideo.isShort = isShort
    resultVideo.isUpcoming = isUpcoming
    resultVideo.publishedAt = publishedAt
    return resultVideo
}

private func continueItem(
    _ id: String,
    fraction: Double = 0.4,
    isShort: Bool = false,
    isUpcoming: Bool = false
) -> ContinueWatchingItem {
    let video = video(
        id, isShort: isShort, isUpcoming: isUpcoming, publishedAt: Date(timeIntervalSince1970: 1_700_000_000))
    let now = Date(timeIntervalSince1970: 1_700_000_500)
    return ContinueWatchingItem(
        video: video, watchedAt: now, position: 120, watchedFraction: fraction, updatedAt: now)
}

private func tempStore() -> HomeWidgetStore {
    HomeWidgetStore(
        directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("HomeWidgetTests-\(UUID().uuidString)", isDirectory: true))
}

@Suite("Home widget snapshot (#353)")
struct HomeWidgetSnapshotTests {

    @Test("widget videos skip Shorts, upcoming premieres and duplicates, capped at maxItems")
    func widgetVideosFiltering() {
        let videos =
            [video("a"), video("s", isShort: true), video("u", isUpcoming: true), video("a")]
            + (1...10).map { video("v\($0)") }
        let ids = HomeWidgetStore.widgetVideos(from: videos).map(\.id)
        #expect(ids == ["a", "v1", "v2", "v3", "v4", "v5"])
        #expect(ids.count == HomeWidgetStore.maxItems)
    }

    @Test("save writes the snapshot and downscaled thumbnails, and load reads it back")
    func saveAndLoad() async throws {
        let store = tempStore()
        defer { store.clear() }
        let png = makePNG(width: 1280, height: 720)
        let changed = try await store.save([video("a"), video("b")], fetch: { _ in png })
        #expect(changed)

        let snapshot = try #require(store.load())
        #expect(snapshot.items.map(\.id) == ["a", "b"])
        #expect(snapshot.items[0].title == "Title a")

        let jpeg = try Data(contentsOf: store.thumbnailURL(for: "a"))
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let width = try #require(props[kCGImagePropertyPixelWidth] as? Int)
        #expect(width <= 400)
    }

    @Test("4:3 thumbnails lose their baked-in letterbox bars; 16:9 ones are untouched")
    func letterboxCropped() throws {
        func size(_ data: Data) throws -> (Int, Int) {
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            return (props[kCGImagePropertyPixelWidth] as? Int ?? 0, props[kCGImagePropertyPixelHeight] as? Int ?? 0)
        }
        let fourThree = try #require(HomeWidgetStore.downscaledJPEG(makePNG(width: 480, height: 360), maxWidth: 400))
        #expect(try size(fourThree) == (400, 225))
        let sixteenNine = try #require(HomeWidgetStore.downscaledJPEG(makePNG(width: 1280, height: 720), maxWidth: 400))
        #expect(try size(sixteenNine) == (400, 225))
    }

    @Test("saving the same videos again reports no change and skips the download")
    func unchangedSaveIsNoOp() async throws {
        let store = tempStore()
        defer { store.clear() }
        let png = makePNG(width: 64, height: 36)
        try await store.save([video("a")], fetch: { _ in png })
        let changed = try await store.save(
            [video("a")],
            fetch: { _ in
                Issue.record("unexpected download")
                return png
            })
        #expect(!changed)
    }

    @Test("thumbnails of videos no longer in the snapshot are removed")
    func staleThumbnailsRemoved() async throws {
        let store = tempStore()
        defer { store.clear() }
        let png = makePNG(width: 64, height: 36)
        try await store.save([video("a"), video("b")], fetch: { _ in png })
        try await store.save([video("b"), video("c")], fetch: { _ in png })
        let fm = FileManager.default
        #expect(!fm.fileExists(atPath: store.thumbnailURL(for: "a").path))
        #expect(fm.fileExists(atPath: store.thumbnailURL(for: "c").path))
    }

    @Test("a failed thumbnail download still saves the snapshot")
    func failedDownloadStillSaves() async throws {
        let store = tempStore()
        defer { store.clear() }
        struct Offline: Error {}
        try await store.save([video("a")], fetch: { _ in throw Offline() })
        #expect(store.load()?.items.map(\.id) == ["a"])
    }

    @Test("the tap URL opens the same video through SmartTubeURLScheme")
    func watchURLRoundTrips() {
        let item = HomeWidgetSnapshot.Item(
            id: "dQw4w9WgXcQ", title: "t", channelTitle: "c", duration: nil, isLive: false)
        #expect(item.watchURL.absoluteString == "smarttube://watch?v=dQw4w9WgXcQ")
        #expect(SmartTubeURLScheme.videoID(from: item.watchURL) == "dQw4w9WgXcQ")
    }

    @Test("snapshots written before Continue Watching and metadata decode with empty defaults")
    func legacySnapshotDecodes() throws {
        let json = #"{"items":[{"id":"old","title":"Old","channelTitle":"Channel","isLive":false}],"updatedAt":0}"#
        let snapshot = try JSONDecoder().decode(HomeWidgetSnapshot.self, from: Data(json.utf8))
        #expect(snapshot.items.count == 1)
        #expect(snapshot.items[0].id == "old")
        #expect(snapshot.items[0].duration == nil)
        #expect(snapshot.items[0].publishedAt == nil)
        #expect(snapshot.items[0].progress == nil)
        #expect(snapshot.continueWatching.isEmpty)
        #expect(snapshot.updatedAt == Date(timeIntervalSinceReferenceDate: 0))
    }

    @Test("snapshot round-trips Continue Watching, progress and new-upload metadata")
    func enrichedSnapshotRoundTrip() throws {
        let published = Date(timeIntervalSince1970: 1_700_000_000)
        let home = HomeWidgetSnapshot.Item(
            id: "a", title: "A", channelTitle: "C", duration: 120, isLive: false, publishedAt: published)
        let resume = HomeWidgetSnapshot.Item(
            id: "b", title: "B", channelTitle: "C2", duration: nil, isLive: false, progress: 0.35)
        let snapshot = HomeWidgetSnapshot(
            items: [home], continueWatching: [resume], updatedAt: Date(timeIntervalSince1970: 1_700_000_100))
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(HomeWidgetSnapshot.self, from: data)
        #expect(decoded == snapshot)
        #expect(decoded.items[0].publishedAt == published)
        #expect(decoded.continueWatching[0].progress == 0.35)
        #expect(decoded.continueWatching[0].isResumable)
        #expect(!decoded.items[0].isResumable)
        #expect(decoded.items[0].isNewUpload(now: published.addingTimeInterval(3600)))
        #expect(!decoded.items[0].isNewUpload(now: published.addingTimeInterval(-3600)))

        let clamped = HomeWidgetSnapshot.Item(
            id: "c", title: "C", channelTitle: "C", duration: nil, isLive: false, progress: 2.5)
        #expect(clamped.progress == 1)
        #expect(!clamped.isResumable)
    }

    @Test("Continue Watching filtering skips Shorts, upcoming, invalid progress and duplicates")
    func continueWatchingFiltering() {
        let items = [
            continueItem("a", fraction: 0.2),
            continueItem("s", fraction: 0.3, isShort: true),
            continueItem("u", fraction: 0.4, isUpcoming: true),
            continueItem("zero", fraction: 0),
            continueItem("done", fraction: 0.99),
            continueItem("a", fraction: 0.5),
            continueItem("b", fraction: 0.6),
        ]
        let mapped = HomeWidgetStore.widgetContinueWatching(from: items)
        #expect(mapped.map(\.id) == ["a", "b"])
        #expect(mapped[0].progress == 0.2)
        #expect(mapped[0].isResumable)
        #expect(mapped.allSatisfy { $0.publishedAt != nil })

        let limited = HomeWidgetStore.widgetContinueWatching(
            from: items + [continueItem("c"), continueItem("d")], limit: 2)
        #expect(limited.map(\.id) == ["a", "b"])
        #expect(HomeWidgetStore.widgetContinueWatching(from: items, limit: 0).isEmpty)
    }

    @Test("save stores Continue Watching items and their thumbnails alongside Home items")
    func saveContinueWatching() async throws {
        let store = tempStore()
        defer { store.clear() }
        let png = makePNG(width: 640, height: 360)
        let changed = try await store.save(
            [video("a")], continueWatching: [continueItem("b", fraction: 0.4)], fetch: { _ in png })
        #expect(changed)

        let snapshot = try #require(store.load())
        #expect(snapshot.items.map(\.id) == ["a"])
        #expect(snapshot.continueWatching.map(\.id) == ["b"])
        #expect(snapshot.continueWatching[0].progress == 0.4)
        #expect(FileManager.default.fileExists(atPath: store.thumbnailURL(for: "b").path))

        let unchanged = try await store.save(
            [video("a")], continueWatching: [continueItem("b", fraction: 0.4)],
            fetch: { _ in
                Issue.record("unexpected download")
                return png
            })
        #expect(!unchanged)

        try await store.save([video("a")], fetch: { _ in png })
        #expect(!FileManager.default.fileExists(atPath: store.thumbnailURL(for: "b").path))
        #expect(try #require(store.load()).continueWatching.isEmpty)
    }

    @Test("widget renderer data filters duplicates and falls back to Continue Watching and Home")
    func rendererData() {
        let home = HomeWidgetSnapshot.Item(
            id: "a", title: "A", channelTitle: "C", duration: nil, isLive: false)
        let invalid = HomeWidgetSnapshot.Item(
            id: " ", title: "Bad", channelTitle: "C", duration: nil, isLive: false)
        let resume = HomeWidgetSnapshot.Item(
            id: "b", title: "B", channelTitle: "C", duration: nil, isLive: false, progress: 0.5)
        let render = HomeWidgetRenderData(
            snapshot: HomeWidgetSnapshot(
                items: [home, home, invalid], continueWatching: [resume, resume], updatedAt: Date()))
        #expect(render.homeItems.map(\.id) == ["a"])
        #expect(render.continueWatching.map(\.id) == ["b"])
        #expect(render.featuredItem?.id == "a")
        #expect(render.gridItems.map(\.id) == ["a"])
        #expect(!render.isEmpty)

        let resumeOnly = HomeWidgetRenderData(
            snapshot: HomeWidgetSnapshot(items: [], continueWatching: [resume], updatedAt: Date()))
        #expect(resumeOnly.featuredItem?.id == "b")
        #expect(resumeOnly.gridItems.map(\.id) == ["b"])

        let empty = HomeWidgetRenderData.empty
        #expect(empty.isEmpty)
        #expect(empty.featuredItem == nil)
        #expect(empty.openHomeURL == SmartTubeRoute.section(.home).url)
        #expect(SmartTubeRoute(url: empty.openHomeURL) == .section(.home))
    }

    @Test("circular accessory item prefers resumable Continue Watching, then featured, then nil")
    func circularItemSelection() {
        func item(_ id: String, progress: Double? = nil) -> HomeWidgetSnapshot.Item {
            HomeWidgetSnapshot.Item(
                id: id, title: id, channelTitle: "C", duration: nil, isLive: false, progress: progress)
        }
        // Home present + a resumable Continue Watching entry: the ring shows Continue Watching.
        let mixed = HomeWidgetRenderData(
            snapshot: HomeWidgetSnapshot(
                items: [item("home")], continueWatching: [item("done", progress: 1), item("resume", progress: 0.5)],
                updatedAt: Date()))
        #expect(mixed.circularItem?.id == "resume")
        #expect(mixed.circularItem?.isResumable == true)

        // Continue Watching present but none resumable: still Continue Watching before Home.
        let staleResume = HomeWidgetRenderData(
            snapshot: HomeWidgetSnapshot(
                items: [item("home")], continueWatching: [item("done", progress: 1)], updatedAt: Date()))
        #expect(staleResume.circularItem?.id == "done")

        // No Continue Watching: fall back to the featured Home item (plain play ring).
        let homeOnly = HomeWidgetRenderData(
            snapshot: HomeWidgetSnapshot(items: [item("home")], updatedAt: Date()))
        #expect(homeOnly.circularItem?.id == "home")
        #expect(homeOnly.circularItem?.isResumable == false)

        #expect(HomeWidgetRenderData.empty.circularItem == nil)
    }
}
