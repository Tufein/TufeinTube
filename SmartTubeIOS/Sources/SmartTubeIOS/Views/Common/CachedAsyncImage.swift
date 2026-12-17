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

/// Gedeelde in-memory thumbnail-cache: voorkomt dat AsyncImage bij elke
/// cel-hergebruik opnieuw het netwerk op gaat (bron van haperingen bij scrollen).
final class ThumbnailImageCache: NSObject, NSCacheDelegate, @unchecked Sendable {
    static let shared = ThumbnailImageCache()

    private let cache = NSCache<NSURL, CachedPlatformImage>()
    private let stateLock = NSRecursiveLock()
    private var costsByURL: [URL: Int] = [:]
    private var urlsByObjectID: [ObjectIdentifier: URL] = [:]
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
        let found = cache.object(forKey: url as NSURL)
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
        let cost = Self.cost(for: image)
        stateLock.lock()
        if let old = cache.object(forKey: url as NSURL) {
            if let oldCost = costsByURL.removeValue(forKey: url) {
                totalCostBytes -= oldCost
            }
            urlsByObjectID.removeValue(forKey: ObjectIdentifier(old))
        }
        costsByURL[url] = cost
        urlsByObjectID[ObjectIdentifier(image)] = url
        totalCostBytes += cost
        insertionCount += 1
        stateLock.unlock()
        cache.setObject(image, forKey: url as NSURL, cost: cost)
    }

    /// Removes every cached image and resets the entry/cost counters. Session
    /// hit/miss counters are preserved for diagnostics.
    func clear() {
        stateLock.lock()
        costsByURL.removeAll()
        urlsByObjectID.removeAll()
        totalCostBytes = 0
        stateLock.unlock()
        cache.removeAllObjects()
    }

    func stats() -> ThumbnailImageCacheStats {
        stateLock.lock()
        defer { stateLock.unlock() }
        return ThumbnailImageCacheStats(
            entryCount: costsByURL.count,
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
        if let url = urlsByObjectID.removeValue(forKey: id) {
            if let cost = costsByURL.removeValue(forKey: url) {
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

/// AsyncImage-vervanger met cache en zachte fade-in. Roept `onFailure` aan
/// wanneer laden mislukt (voor bestaande fallback-ketens).
struct CachedAsyncImage<Placeholder: View>: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    var onFailure: (() -> Void)? = nil
    @ViewBuilder var placeholder: () -> Placeholder

    @State private var image: CachedPlatformImage?

    init(
        url: URL?,
        contentMode: ContentMode = .fill,
        onFailure: (() -> Void)? = nil,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.url = url
        self.contentMode = contentMode
        self.onFailure = onFailure
        self.placeholder = placeholder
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
        .animation(.easeOut(duration: 0.25), value: image != nil)
        .task(id: url) { await load() }
    }

    /// Decodes at most 1080px on the long edge — feed thumbnails are displayed far
    /// smaller, and full-resolution decodes dominated scroll-time CPU/memory.
    private static func downsampledImage(data: Data) -> CachedPlatformImage? {
        #if canImport(ImageIO)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let cgImage = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1080,
                ] as CFDictionary)
        else { return nil }
        #if canImport(UIKit)
        return UIImage(cgImage: cgImage)
        #elseif canImport(AppKit)
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        #else
        return nil
        #endif
        #else
        return nil
        #endif
    }

    private func load() async {
        guard let url else {
            image = nil
            return
        }
        if let cached = ThumbnailImageCache.shared.image(for: url) {
            PerformanceSignposts.shared.recordThumbnailCacheLookup(hit: true)
            image = cached
            return
        }
        PerformanceSignposts.shared.recordThumbnailCacheLookup(hit: false)
        // Cell reuse: clear any previous URL's image while the new one loads.
        image = nil
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard !Task.isCancelled else { return }
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                onFailure?()
                return
            }
            #if canImport(UIKit)
            guard let decoded = Self.downsampledImage(data: data) ?? UIImage(data: data) else {
                onFailure?()
                return
            }
            #elseif canImport(AppKit)
            guard let decoded = Self.downsampledImage(data: data) ?? NSImage(data: data) else {
                onFailure?()
                return
            }
            #endif
            ThumbnailImageCache.shared.insert(decoded, for: url)
            image = decoded
        } catch is CancellationError {
            // cel hergebruikt: stil stoppen
        } catch {
            // URLSession reports cancellation as URLError.cancelled rather than
            // CancellationError; cell reuse must not advance the fallback chain.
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
