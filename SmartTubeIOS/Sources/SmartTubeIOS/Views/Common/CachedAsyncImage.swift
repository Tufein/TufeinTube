import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
typealias CachedPlatformImage = UIImage
#elseif canImport(AppKit)
import AppKit
typealias CachedPlatformImage = NSImage
#endif

/// Gedeelde in-memory thumbnail-cache: voorkomt dat AsyncImage bij elke
/// cel-hergebruik opnieuw het netwerk op gaat (bron van haperingen bij scrollen).
final class ThumbnailImageCache: @unchecked Sendable {
    static let shared = ThumbnailImageCache()
    private let cache = NSCache<NSURL, CachedPlatformImage>()
    private init() {
        cache.countLimit = 400
        cache.totalCostLimit = 120 * 1024 * 1024
    }
    func image(for url: URL) -> CachedPlatformImage? { cache.object(forKey: url as NSURL) }
    func insert(_ image: CachedPlatformImage, for url: URL) {
        let cost = Int(image.size.width * image.size.height * 4)
        cache.setObject(image, forKey: url as NSURL, cost: cost)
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

    private func load() async {
        guard let url else {
            image = nil
            return
        }
        if let cached = ThumbnailImageCache.shared.image(for: url) {
            image = cached
            return
        }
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
            guard let decoded = UIImage(data: data) else { onFailure?(); return }
            #elseif canImport(AppKit)
            guard let decoded = NSImage(data: data) else { onFailure?(); return }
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
