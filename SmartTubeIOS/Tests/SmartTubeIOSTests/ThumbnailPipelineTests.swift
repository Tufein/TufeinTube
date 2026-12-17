import Foundation
import Testing

@testable import SmartTubeIOS

#if canImport(AppKit)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(ImageIO)
import ImageIO
#endif

// MARK: - Helpers

/// Lock-protected counter for fetch closures running on detached tasks.
private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func increment() {
        lock.withLock { value += 1 }
    }

    var current: Int {
        lock.withLock { value }
    }
}

/// One-shot gate: `wait()` suspends until `open()` is called. Lets tests hold
/// a fetch in-flight deterministically without any fixed sleeps.
private final class AsyncGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false

    func wait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if isOpen {
                lock.unlock()
                continuation.resume()
            } else {
                continuations.append(continuation)
                lock.unlock()
            }
        }
    }

    func open() {
        lock.lock()
        isOpen = true
        let pending = continuations
        continuations.removeAll()
        lock.unlock()
        pending.forEach { $0.resume() }
    }
}

private enum CoalescerTestError: Error, Equatable {
    case boom
}

/// Polls `condition` with `Task.yield` (no fixed delays) until it holds.
private func pollUntil(_ condition: @Sendable () -> Bool, maxIterations: Int = 100_000) async -> Bool {
    for _ in 0..<maxIterations {
        if condition() { return true }
        await Task.yield()
    }
    return condition()
}

private func pollUntilAsync(
    _ condition: @Sendable () async -> Bool, maxIterations: Int = 100_000
) async -> Bool {
    for _ in 0..<maxIterations {
        if await condition() { return true }
        await Task.yield()
    }
    return await condition()
}

// MARK: - Coalescing

@Suite("Thumbnail fetch coalescing (ENG-04)")
struct ThumbnailCoalescingTests {

    @Test("Concurrent calls for the same key run the fetch exactly once")
    func singleFetchForConcurrentSameKey() async throws {
        let coalescer = ThumbnailFetchCoalescer<String, String>()
        let gate = AsyncGate()
        let fetchCount = LockedCounter()
        let fetch: @Sendable () async throws -> String = {
            fetchCount.increment()
            await gate.wait()
            return "thumb"
        }

        let first = Task { try await coalescer.value(for: "u", fetch: fetch) }
        #expect(await pollUntil { fetchCount.current == 1 })

        let otherCount = LockedCounter()
        let second = Task {
            try await coalescer.value(for: "u") {
                otherCount.increment()
                return "other"
            }
        }
        #expect(await pollUntilAsync { await coalescer.waiterCount(for: "u") == 2 })

        gate.open()
        #expect(try await first.value == "thumb")
        #expect(try await second.value == "thumb")
        #expect(fetchCount.current == 1)
        #expect(otherCount.current == 0)
        #expect(await coalescer.inFlightCount() == 0)
        #expect(await coalescer.waiterCount(for: "u") == 0)
    }

    @Test("Different keys fetch independently")
    func distinctKeysFetchIndependently() async throws {
        let coalescer = ThumbnailFetchCoalescer<String, String>()
        let gate = AsyncGate()
        let countA = LockedCounter()
        let countB = LockedCounter()
        let fetchA: @Sendable () async throws -> String = {
            countA.increment()
            await gate.wait()
            return "a"
        }
        let fetchB: @Sendable () async throws -> String = {
            countB.increment()
            await gate.wait()
            return "b"
        }

        let taskA = Task { try await coalescer.value(for: "a", fetch: fetchA) }
        let taskB = Task { try await coalescer.value(for: "b", fetch: fetchB) }
        #expect(await pollUntil { countA.current == 1 && countB.current == 1 })
        #expect(await coalescer.inFlightCount() == 2)

        gate.open()
        #expect(try await taskA.value == "a")
        #expect(try await taskB.value == "b")
        #expect(countA.current == 1)
        #expect(countB.current == 1)
        #expect(await coalescer.inFlightCount() == 0)
    }

    @Test("Entry is removed after success so the next call refetches")
    func refetchAfterSuccess() async throws {
        let coalescer = ThumbnailFetchCoalescer<String, String>()
        let counter = LockedCounter()
        let fetch: @Sendable () async throws -> String = {
            counter.increment()
            return "v\(counter.current)"
        }

        #expect(try await coalescer.value(for: "u", fetch: fetch) == "v1")
        #expect(await coalescer.inFlightCount() == 0)
        #expect(try await coalescer.value(for: "u", fetch: fetch) == "v2")
        #expect(counter.current == 2)
    }

    @Test("Failure reaches every waiter once and the next call retries")
    func failurePropagatesAndAllowsRetry() async throws {
        let coalescer = ThumbnailFetchCoalescer<String, String>()
        let gate = AsyncGate()
        let fetchCount = LockedCounter()
        let failingFetch: @Sendable () async throws -> String = {
            fetchCount.increment()
            await gate.wait()
            throw CoalescerTestError.boom
        }

        let first = Task { try await coalescer.value(for: "u", fetch: failingFetch) }
        #expect(await pollUntil { fetchCount.current == 1 })
        let second = Task { try await coalescer.value(for: "u", fetch: failingFetch) }
        #expect(await pollUntilAsync { await coalescer.waiterCount(for: "u") == 2 })

        gate.open()
        for task in [first, second] {
            switch await task.result {
            case .success:
                Issue.record("Expected the shared fetch to fail for every waiter")
            case .failure(let error):
                #expect(error as? CoalescerTestError == .boom)
            }
        }
        #expect(fetchCount.current == 1)
        #expect(await coalescer.inFlightCount() == 0)

        let recovered = try await coalescer.value(for: "u") { "recovered" }
        #expect(recovered == "recovered")
    }

    @Test("A cancelled waiter stops waiting without cancelling the shared fetch")
    func cancelledWaiterDoesNotCancelSharedFetch() async throws {
        let coalescer = ThumbnailFetchCoalescer<String, String>()
        let gate = AsyncGate()
        let fetchCount = LockedCounter()
        let fetch: @Sendable () async throws -> String = {
            fetchCount.increment()
            await gate.wait()
            return "thumb"
        }

        let first = Task { try await coalescer.value(for: "u", fetch: fetch) }
        #expect(await pollUntil { fetchCount.current == 1 })

        let second = Task { try await coalescer.value(for: "u", fetch: fetch) }
        #expect(await pollUntilAsync { await coalescer.waiterCount(for: "u") == 2 })

        second.cancel()
        switch await second.result {
        case .success:
            Issue.record("Cancelled waiter unexpectedly succeeded")
        case .failure(let error):
            #expect((error as? CancellationError) != nil)
        }

        // The shared fetch is still running for the surviving waiter.
        #expect(await pollUntilAsync { await coalescer.waiterCount(for: "u") == 1 })
        #expect(await coalescer.inFlightCount() == 1)

        gate.open()
        #expect(try await first.value == "thumb")
        #expect(fetchCount.current == 1)
        #expect(await coalescer.inFlightCount() == 0)
    }
}

// MARK: - Cache keys, bucketed cache and decoder

@Suite("Thumbnail cache keys and decode sizes (ENG-04)")
struct ThumbnailCacheKeyTests {

    @Test("Pixel sizes bucket up to display-friendly steps, capped at 1080")
    func pixelSizeBucketing() {
        let cases: [(Int?, Int)] = [
            (nil, 1080),
            (-5, 320), (0, 320), (1, 320), (319, 320), (320, 320),
            (321, 480), (479, 480), (480, 480),
            (481, 640), (640, 640),
            (641, 800), (800, 800),
            (801, 960), (960, 960),
            (961, 1080), (1079, 1080), (1080, 1080), (2160, 1080),
        ]
        for (requested, expected) in cases {
            #expect(
                ThumbnailCacheKey.resolvedMaxPixelSize(requested: requested) == expected,
                "requested=\(String(describing: requested)) expected=\(expected)")
        }
    }

    @Test("Cache keys distinguish URL and bucket; URL-only key uses the default bucket")
    func cacheKeyEquality() {
        let url = URL(string: "https://example.com/t.jpg")!
        let other = URL(string: "https://example.com/o.jpg")!

        #expect(ThumbnailCacheKey(url: url) == ThumbnailCacheKey(url: url, requestedMaxPixelSize: nil))
        #expect(ThumbnailCacheKey(url: url).maxPixelSize == 1080)
        #expect(ThumbnailCacheKey(url: url) != ThumbnailCacheKey(url: other))
        #expect(
            ThumbnailCacheKey(url: url, requestedMaxPixelSize: 640)
                != ThumbnailCacheKey(url: url, requestedMaxPixelSize: 800))
        #expect(ThumbnailCacheKey(url: url, requestedMaxPixelSize: 500).maxPixelSize == 640)
        #expect(
            Set([
                ThumbnailCacheKey(url: url, requestedMaxPixelSize: 321),
                ThumbnailCacheKey(url: url, requestedMaxPixelSize: 480),
            ]).count == 1)
    }

    @Test("Bucketed cache entries do not alias the URL-only default bucket")
    func keyedCacheBuckets() {
        let cache = ThumbnailImageCache(countLimit: 10, totalCostLimit: 10_000_000)
        let url = URL(string: "https://example.com/thumb.jpg")!
        #if canImport(AppKit)
        let image = NSImage(size: NSSize(width: 8, height: 8))
        #elseif canImport(UIKit)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { _ in }
        #endif

        let key640 = ThumbnailCacheKey(url: url, requestedMaxPixelSize: 640)
        cache.insert(image, for: key640)
        #expect(cache.image(for: key640) != nil)
        // The URL-only API addresses the default (1080px) bucket: a miss here.
        #expect(cache.image(for: url) == nil)

        var stats = cache.stats()
        #expect(stats.entryCount == 1)
        #expect(stats.hitCount == 1)
        #expect(stats.missCount == 1)
        #expect(stats.insertionCount == 1)

        cache.insert(image, for: url)
        #expect(cache.image(for: url) != nil)
        stats = cache.stats()
        #expect(stats.entryCount == 2)
        #expect(stats.hitCount == 2)
        #expect(stats.insertionCount == 2)
    }

    #if canImport(ImageIO)
    @Test("Downsample caps the longest edge at the requested pixel size")
    func downsampleCapsLongestEdge() {
        guard let data = makeJPEGData(width: 320, height: 180) else {
            Issue.record("Failed to build test JPEG")
            return
        }
        guard let thumb = ThumbnailImageDecoder.downsampledCGImage(data: data, maxPixelSize: 100) else {
            Issue.record("Downsample returned nil for valid JPEG data")
            return
        }
        #expect(thumb.width == 100)
        #expect(thumb.height >= 54 && thumb.height <= 58)
    }
    #endif

    @Test("Decoder rejects non-image data so callers advance their fallback")
    func decoderRejectsGarbageData() {
        let garbage = Data([0x00, 0x01, 0x02, 0x03])
        #expect(ThumbnailImageDecoder.downsampledCGImage(data: garbage, maxPixelSize: 320) == nil)
        #expect(ThumbnailImageDecoder.fallbackCGImage(data: garbage) == nil)
    }
}

#if canImport(ImageIO)
private func makeJPEGData(width: Int, height: Int) -> Data? {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    guard let cgImage = context.makeImage() else { return nil }

    let data = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(destination, cgImage, nil)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return data as Data
}
#endif
