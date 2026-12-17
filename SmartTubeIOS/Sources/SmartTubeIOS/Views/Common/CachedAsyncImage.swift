import Foundation
import SwiftUI

#if canImport(ImageIO)
import ImageIO
#endif
#if canImport(UIKit)
import UIKit
typealias CachedPlatformImage = UIImage
#elseif canImport(AppKit)
import AppKit
typealias CachedPlatformImage = NSImage
#endif

struct ThumbnailImageCacheStats: Sendable, Equatable {
    let entryCount: Int
    let totalCostBytes: Int
    let hitCount: Int
    let missCount: Int
    let insertionCount: Int
    let evictionCount: Int
    let countLimit: Int
    let totalCostLimit: Int
}

// MARK: - Cache key

/// Cache/coalescing key for a thumbnail: the URL plus the bucketed decode size.
///
/// Feed cards display thumbnails far smaller than the historical 1080px cap,
/// so decoding every thumbnail at full size dominated scroll-time CPU and
/// memory. Requested sizes are rounded up to a small set of buckets, which
/// keeps element reuse high (neighbouring card sizes share one decode) while
/// never letting a small decode alias a large display slot — different
/// buckets are different cache entries, keyed below via the URL-only API at
/// the default (1080px) bucket for backwards compatibility.
struct ThumbnailCacheKey: Hashable, Sendable {
    let url: URL
    /// Long-edge pixel cap actually used for decoding (bucketed, ≤ 1080).
    let maxPixelSize: Int

    /// Historical upper bound for thumbnail decodes.
    static let defaultMaxPixelSize = 1080

    private static let pixelSizeSteps = [320, 480, 640, 800, 960, 1080]

    init(url: URL, requestedMaxPixelSize: Int?) {
        self.url = url
        self.maxPixelSize = Self.resolvedMaxPixelSize(requested: requestedMaxPixelSize)
    }

    init(url: URL) {
        self.init(url: url, requestedMaxPixelSize: nil)
    }

    /// Smallest bucket that fits `requested` (the 1080px cap when `requested`
    /// is nil). Sizes at or below the smallest bucket — including 0/negative
    /// values from not-yet-sized geometry — resolve to the smallest bucket.
    static func resolvedMaxPixelSize(requested: Int?) -> Int {
        guard let requested else { return defaultMaxPixelSize }
        for step in pixelSizeSteps where requested <= step {
            return step
        }
        return defaultMaxPixelSize
    }
}

/// `NSCache` key object wrapping a `ThumbnailCacheKey` (immutable, so safe to
/// share/copy by the cache).
private final class ThumbnailCacheKeyBox: NSObject, NSCopying {
    let key: ThumbnailCacheKey

    init(_ key: ThumbnailCacheKey) {
        self.key = key
        super.init()
    }

    override var hash: Int {
        key.hashValue
    }

    override func isEqual(_ object: Any?) -> Bool {
        (object as? ThumbnailCacheKeyBox)?.key == key
    }

    func copy(with zone: NSZone? = nil) -> Any {
        ThumbnailCacheKeyBox(key)
    }
}

// MARK: - In-memory cache

/// Gedeelde in-memory thumbnail-cache: voorkomt dat AsyncImage bij elke
/// cel-hergebruik opnieuw het netwerk op gaat (bron van haperingen bij scrollen).
final class ThumbnailImageCache: NSObject, NSCacheDelegate, @unchecked Sendable {
    static let shared = ThumbnailImageCache()

    private let cache = NSCache<ThumbnailCacheKeyBox, CachedPlatformImage>()
    private let stateLock = NSRecursiveLock()
    private var costsByKey: [ThumbnailCacheKey: Int] = [:]
    private var keysByObjectID: [ObjectIdentifier: ThumbnailCacheKey] = [:]
    private var totalCostBytes = 0
    private var hitCount = 0
    private var missCount = 0
    private var insertionCount = 0
    private var evictionCount = 0
    let countLimit: Int
    let totalCostLimit: Int

    init(countLimit: Int = 400, totalCostLimit: Int = 120 * 1024 * 1024) {
        self.countLimit = countLimit
        self.totalCostLimit = totalCostLimit
        super.init()
        cache.countLimit = countLimit
        cache.totalCostLimit = totalCostLimit
        cache.delegate = self
    }

    func image(for url: URL) -> CachedPlatformImage? {
        image(for: ThumbnailCacheKey(url: url))
    }

    func image(for key: ThumbnailCacheKey) -> CachedPlatformImage? {
        let found = cache.object(forKey: ThumbnailCacheKeyBox(key))
        stateLock.lock()
        if found != nil {
            hitCount += 1
        } else {
            missCount += 1
        }
        stateLock.unlock()
        return found
    }

    func insert(_ image: CachedPlatformImage, for url: URL) {
        insert(image, for: ThumbnailCacheKey(url: url))
    }

    func insert(_ image: CachedPlatformImage, for key: ThumbnailCacheKey) {
        let cost = Self.cost(for: image)
        let box = ThumbnailCacheKeyBox(key)
        stateLock.lock()
        if let old = cache.object(forKey: box) {
            if let oldCost = costsByKey.removeValue(forKey: key) {
                totalCostBytes -= oldCost
            }
            keysByObjectID.removeValue(forKey: ObjectIdentifier(old))
        }
        costsByKey[key] = cost
        keysByObjectID[ObjectIdentifier(image)] = key
        totalCostBytes += cost
        insertionCount += 1
        stateLock.unlock()
        cache.setObject(image, forKey: box, cost: cost)
    }

    /// Removes every cached image and resets the entry/cost counters. Session
    /// hit/miss counters are preserved for diagnostics.
    func clear() {
        stateLock.lock()
        costsByKey.removeAll()
        keysByObjectID.removeAll()
        totalCostBytes = 0
        stateLock.unlock()
        cache.removeAllObjects()
    }

    func stats() -> ThumbnailImageCacheStats {
        stateLock.lock()
        defer { stateLock.unlock() }
        return ThumbnailImageCacheStats(
            entryCount: costsByKey.count,
            totalCostBytes: totalCostBytes,
            hitCount: hitCount,
            missCount: missCount,
            insertionCount: insertionCount,
            evictionCount: evictionCount,
            countLimit: countLimit,
            totalCostLimit: totalCostLimit)
    }

    func cache(_ cache: NSCache<AnyObject, AnyObject>, willEvictObject obj: Any) {
        let id = ObjectIdentifier(obj as AnyObject)
        stateLock.lock()
        if let key = keysByObjectID.removeValue(forKey: id) {
            if let cost = costsByKey.removeValue(forKey: key) {
                totalCostBytes -= cost
            }
            evictionCount += 1
        }
        stateLock.unlock()
    }

    /// Pixel-accurate cost (points understates Retina images).
    private static func cost(for image: CachedPlatformImage) -> Int {
        #if canImport(UIKit)
        let pixelWidth = image.cgImage?.width ?? Int(image.size.width * image.scale)
        let pixelHeight = image.cgImage?.height ?? Int(image.size.height * image.scale)
        #elseif canImport(AppKit)
        var proposed = CGRect(origin: .zero, size: image.size)
        let cgImage = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil)
        let pixelWidth = cgImage?.width ?? Int(image.size.width)
        let pixelHeight = cgImage?.height ?? Int(image.size.height)
        #else
        let pixelWidth = Int(image.size.width)
        let pixelHeight = Int(image.size.height)
        #endif
        return max(1, pixelWidth * pixelHeight * 4)
    }
}

// MARK: - Download coalescing

/// Coalesces concurrent fetches for the same key into one shared task.
///
/// The first caller for a key starts a detached task running `fetch`; later
/// callers for the same key join that task instead of starting their own
/// download, so N cells showing the same thumbnail pay one network fetch and
/// one decode. A caller whose task is cancelled stops waiting and surfaces
/// `CancellationError` without cancelling the shared fetch — the remaining
/// waiters still receive the result. The shared task removes its own entry
/// when it completes (success or failure), so a later call always refetches
/// rather than joining a stale result.
/// Resume-once box bridging a waiter continuation to (a) the shared fetch
/// result and (b) waiter cancellation. Awaiting `entry.task.value` directly
/// does not respond when the *waiting* task is cancelled (the shared fetch
/// must keep running for other waiters), so cancellation is raced against
/// the result here instead.
private final class CoalescerWaiterBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?
    private var cancelled = false
    private var finished = false

    func setContinuation(_ continuation: CheckedContinuation<Value, Error>) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        self.continuation = continuation
        let wasCancelled = cancelled
        lock.unlock()
        if wasCancelled {
            resume(with: .failure(CancellationError()))
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let pending = continuation
        if pending != nil {
            continuation = nil
            finished = true
        }
        lock.unlock()
        pending?.resume(throwing: CancellationError())
    }

    func resume(with result: Result<Value, Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(with: result)
    }
}

actor ThumbnailFetchCoalescer<Key: Hashable & Sendable, Value: Sendable> {
    private struct InFlight {
        let id: UUID
        let task: Task<Value, Error>
    }

    private var inFlight: [Key: InFlight] = [:]
    private var waiterCounts: [Key: Int] = [:]

    func value(for key: Key, fetch: @escaping @Sendable () async throws -> Value) async throws -> Value {
        let entry: InFlight
        if let existing = inFlight[key] {
            entry = existing
        } else {
            let id = UUID()
            let task = Task.detached(priority: .userInitiated) {
                do {
                    let value = try await fetch()
                    await self.finish(key: key, id: id)
                    return value
                } catch {
                    await self.finish(key: key, id: id)
                    throw error
                }
            }
            entry = InFlight(id: id, task: task)
            inFlight[key] = entry
        }
        waiterCounts[key, default: 0] += 1
        defer {
            let count = waiterCounts[key] ?? 0
            if count <= 1 {
                waiterCounts.removeValue(forKey: key)
            } else {
                waiterCounts[key] = count - 1
            }
        }
        // Race the shared result against THIS waiter's cancellation: a
        // cancelled waiter surfaces CancellationError promptly while the
        // shared fetch keeps running for the remaining waiters.
        let box = CoalescerWaiterBox<Value>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Value, Error>) in
                box.setContinuation(continuation)
                let shared = entry.task
                Task {
                    box.resume(with: await shared.result)
                }
            }
        } onCancel: {
            box.cancel()
        }
    }

    /// Number of shared fetches currently running (diagnostics/tests).
    func inFlightCount() -> Int {
        inFlight.count
    }

    /// Number of callers currently waiting on `key`'s shared fetch.
    func waiterCount(for key: Key) -> Int {
        waiterCounts[key] ?? 0
    }

    private func finish(key: Key, id: UUID) {
        if inFlight[key]?.id == id {
            inFlight.removeValue(forKey: key)
        }
    }
}

// MARK: - Fetch + decode pipeline

enum ThumbnailFetchError: Error, Sendable, Equatable {
    case httpStatus(Int)
    case decodeFailed
}

/// ImageIO thumbnail decoding helpers. All functions are plain (nonisolated)
/// statics so they can run inside the coalescer's detached task — decoding
/// never happens on the main actor.
enum ThumbnailImageDecoder {

    /// Decodes at most `maxPixelSize` on the long edge. Callers pass the
    /// bucketed display size so feed cards avoid full-size decodes.
    static func downsampledCGImage(data: Data, maxPixelSize: Int) -> CGImage? {
        #if canImport(ImageIO)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let cgImage = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixelSize),
                ] as CFDictionary)
        else { return nil }
        return cgImage
        #else
        return nil
        #endif
    }

    /// Fallback for data the ImageIO thumbnail path rejects: full decode via
    /// the platform image type, still off the main actor.
    static func fallbackCGImage(data: Data) -> CGImage? {
        #if canImport(UIKit)
        return UIImage(data: data)?.cgImage
        #elseif canImport(AppKit)
        guard let image = NSImage(data: data) else { return nil }
        var proposed = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &proposed, context: nil, hints: nil)
        #else
        return nil
        #endif
    }

    static func platformImage(from cgImage: CGImage) -> CachedPlatformImage? {
        #if canImport(UIKit)
        return UIImage(cgImage: cgImage)
        #elseif canImport(AppKit)
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        #else
        return nil
        #endif
    }
}

/// Shared thumbnail pipeline: coalesced download + off-main decode + cache
/// insert, performed exactly once per in-flight key regardless of how many
/// cells are waiting on it.
enum ThumbnailPipeline {
    static let coalescer = ThumbnailFetchCoalescer<ThumbnailCacheKey, CGImage>()

    static func fetchAndCache(url: URL, key: ThumbnailCacheKey) async throws -> CGImage {
        let (data, response) = try await URLSession.shared.data(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw ThumbnailFetchError.httpStatus(http.statusCode)
        }
        guard
            let cgImage = ThumbnailImageDecoder.downsampledCGImage(
                data: data, maxPixelSize: key.maxPixelSize)
                ?? ThumbnailImageDecoder.fallbackCGImage(data: data)
        else {
            throw ThumbnailFetchError.decodeFailed
        }
        if let platformImage = ThumbnailImageDecoder.platformImage(from: cgImage) {
            ThumbnailImageCache.shared.insert(platformImage, for: key)
        }
        return cgImage
    }
}

// MARK: - View

/// AsyncImage-vervanger met cache en zachte fade-in. Roept `onFailure` aan
/// wanneer laden mislukt (voor bestaande fallback-ketens).
struct CachedAsyncImage<Placeholder: View>: View {
    let url: URL?
    /// Long-edge size (pixels) the source should be decoded at, before
    /// bucketing. `nil` keeps the historical 1080px cap.
    var targetPixelSize: Int? = nil
    var contentMode: ContentMode = .fill
    var onFailure: (() -> Void)? = nil
    @ViewBuilder var placeholder: () -> Placeholder

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: CachedPlatformImage?

    init(
        url: URL?,
        targetPixelSize: Int? = nil,
        contentMode: ContentMode = .fill,
        onFailure: (() -> Void)? = nil,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.url = url
        self.targetPixelSize = targetPixelSize
        self.contentMode = contentMode
        self.onFailure = onFailure
        self.placeholder = placeholder
    }

    private var loadKey: ThumbnailCacheKey? {
        url.map { ThumbnailCacheKey(url: $0, requestedMaxPixelSize: targetPixelSize) }
    }

    var body: some View {
        ZStack {
            if let image {
                Image(platformImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else {
                placeholder()
            }
        }
        .animation(
            DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeOut(duration: 0.25)),
            value: image != nil
        )
        .task(id: loadKey) { await load() }
    }

    private func load() async {
        guard let key = loadKey else {
            image = nil
            return
        }
        if let cached = ThumbnailImageCache.shared.image(for: key) {
            PerformanceSignposts.shared.recordThumbnailCacheLookup(hit: true)
            image = cached
            return
        }
        PerformanceSignposts.shared.recordThumbnailCacheLookup(hit: false)
        // Cell reuse: clear any previous URL's image while the new one loads.
        image = nil
        do {
            // Download + decode run in the coalescer's detached task, so
            // scrolling never blocks on image decoding; concurrent cells for
            // the same thumbnail share that single fetch.
            let cgImage = try await ThumbnailPipeline.coalescer.value(for: key) {
                try await ThumbnailPipeline.fetchAndCache(url: key.url, key: key)
            }
            // The cell may have been reused (task cancelled) while waiting on
            // the shared fetch; never publish a stale image.
            guard !Task.isCancelled else { return }
            image = ThumbnailImageDecoder.platformImage(from: cgImage)
        } catch is CancellationError {
            // Cell reused while waiting: stop silently without advancing any
            // fallback chain.
        } catch {
            // Cancellation that races in just after the shared fetch finished
            // lands here too; cell reuse must not advance the fallback chain.
            guard !Task.isCancelled else { return }
            onFailure?()
        }
    }
}

private extension Image {
    init(platformImage: CachedPlatformImage) {
        #if canImport(UIKit)
        self.init(uiImage: platformImage)
        #elseif canImport(AppKit)
        self.init(nsImage: platformImage)
        #endif
    }
}
