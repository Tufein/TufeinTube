import Foundation
import Observation
import os

private let deArrowLocalLog = Logger(subsystem: appSubsystem, category: "DeArrowLocalOverrides")

// MARK: - DeArrowLocalOverride
//
// A per-video local DeArrow-style customization: the user's own title and/or
// thumbnail URL for one video, stored only on-device. Community submission is
// deliberately out of scope — nothing here talks to the DeArrow API; the
// community values keep flowing through `DeArrowService`/`VideoPreloadCache`.

public struct DeArrowLocalOverride: Codable, Sendable, Equatable, Identifiable {
    public let videoId: String
    public var title: String?
    public var thumbnailURL: URL?
    public var updatedAt: Date

    public var id: String { videoId }

    public init(
        videoId: String,
        title: String? = nil,
        thumbnailURL: URL? = nil,
        updatedAt: Date = Date()
    ) {
        self.videoId = videoId
        self.title = Self.normalizedTitle(title)
        self.thumbnailURL = Self.normalizedThumbnailURL(thumbnailURL)
        self.updatedAt = updatedAt
    }

    /// True when neither field carries a value (after normalization).
    public var isEmpty: Bool {
        Self.normalizedTitle(title) == nil && Self.normalizedThumbnailURL(thumbnailURL) == nil
    }

    // MARK: Normalization (shared by the store, the presentation helpers and the editor)

    /// Trims whitespace/newlines; empty input becomes `nil`.
    public static func normalizedTitle(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Accepts only absolute http/https URLs with a host — anything else (relative
    /// strings, other schemes, host-less URLs) is rejected so a bad paste falls
    /// back to the normal thumbnail chain instead of a broken custom image.
    public static func normalizedThumbnailURL(_ url: URL?) -> URL? {
        guard let url, let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            let host = url.host, !host.isEmpty
        else { return nil }
        return url
    }

    /// Parses a user-typed URL string, then applies `normalizedThumbnailURL(_:)`.
    /// Named distinctly from the `URL?` overload so `nil` stays unambiguous.
    public static func thumbnailURL(fromString raw: String?) -> URL? {
        guard let trimmed = normalizedTitle(raw), let url = URL(string: trimmed) else { return nil }
        return normalizedThumbnailURL(url)
    }

    /// Builds an override from raw editor text. Returns `nil` when the video ID
    /// is empty or both fields normalize to nothing — saving that in the editor
    /// is the "clear" path (see `DeArrowLocalOverrideStore.set`).
    public static func make(
        videoId: String,
        titleText: String?,
        thumbnailURLText: String?,
        now: Date = Date()
    ) -> DeArrowLocalOverride? {
        let trimmedVideoId = normalizedTitle(videoId) ?? ""
        guard !trimmedVideoId.isEmpty else { return nil }
        let override = DeArrowLocalOverride(
            videoId: trimmedVideoId,
            title: titleText,
            thumbnailURL: thumbnailURL(fromString: thumbnailURLText),
            updatedAt: now
        )
        return override.isEmpty ? nil : override
    }
}

// MARK: - DeArrowLocalOverrideStore
//
// UserDefaults-backed, on-device store for `DeArrowLocalOverride`s, capped at
// `maxOverrides` entries with oldest-first eviction. `@Observable` +
// `@MainActor` like `HiddenVideoStore`/`WatchLaterMembershipStore`, so card
// views can read the current override synchronously during render (an O(1)
// dictionary lookup — no UserDefaults/JSON work per frame) and refresh
// automatically when an override is saved or removed elsewhere.

@MainActor
@Observable
public final class DeArrowLocalOverrideStore {

    // MARK: - Singleton

    public static let shared = DeArrowLocalOverrideStore()

    // MARK: - Storage

    public static let maxOverrides = 500

    static let defaultsKey = "tufein.deArrowLocalOverrides.v1"

    public private(set) var overrides: [String: DeArrowLocalOverride] = [:]

    private let defaults: UserDefaults
    private let maxOverrides: Int

    // MARK: - Init

    public init(
        defaults: UserDefaults = .standard, maxOverrides: Int = DeArrowLocalOverrideStore.maxOverrides
    ) {
        self.defaults = defaults
        self.maxOverrides = max(1, maxOverrides)
        self.overrides = Self.load(from: defaults, maxOverrides: self.maxOverrides)
    }

    /// Designated initializer for unit testing with an isolated defaults suite.
    public convenience init(
        suiteName: String, maxOverrides: Int = DeArrowLocalOverrideStore.maxOverrides
    ) {
        let suiteDefaults = UserDefaults(suiteName: suiteName) ?? .standard
        self.init(defaults: suiteDefaults, maxOverrides: maxOverrides)
    }

    // MARK: - Public API

    public var count: Int { overrides.count }

    /// All overrides, newest first.
    public var allOverrides: [DeArrowLocalOverride] {
        overrides.values.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.videoId < rhs.videoId
        }
    }

    public func override(for videoId: String) -> DeArrowLocalOverride? {
        overrides[Self.normalizedVideoId(videoId)]
    }

    public func contains(_ videoId: String) -> Bool {
        overrides[Self.normalizedVideoId(videoId)] != nil
    }

    /// Video IDs are stored trimmed, so every entry point normalizes the key
    /// the same way (`normalizedTitle` doubles as the trim-or-empty helper).
    private static func normalizedVideoId(_ videoId: String) -> String {
        DeArrowLocalOverride.normalizedTitle(videoId) ?? ""
    }

    /// Saves (or replaces) the override for `videoId`. Values are normalized;
    /// when both fields normalize to nothing the existing override is removed
    /// and `nil` is returned. Returns the stored override otherwise.
    @discardableResult
    public func set(
        videoId: String,
        title: String?,
        thumbnailURL: URL?,
        now: Date = Date()
    ) -> DeArrowLocalOverride? {
        let trimmedVideoId = Self.normalizedVideoId(videoId)
        guard !trimmedVideoId.isEmpty else { return nil }
        let override = DeArrowLocalOverride(
            videoId: trimmedVideoId, title: title, thumbnailURL: thumbnailURL, updatedAt: now)
        guard !override.isEmpty else {
            remove(for: trimmedVideoId)
            return nil
        }
        overrides[trimmedVideoId] = override
        evictIfNeeded()
        persist()
        return overrides[trimmedVideoId]
    }

    /// Sets only the title, preserving any existing thumbnail (and vice versa
    /// for `setThumbnailURL`). Clearing the last remaining field removes the
    /// override entirely.
    @discardableResult
    public func setTitle(
        _ title: String?,
        for videoId: String,
        now: Date = Date()
    ) -> DeArrowLocalOverride? {
        let key = Self.normalizedVideoId(videoId)
        return set(
            videoId: key, title: title,
            thumbnailURL: overrides[key]?.thumbnailURL, now: now)
    }

    @discardableResult
    public func setThumbnailURL(
        _ thumbnailURL: URL?,
        for videoId: String,
        now: Date = Date()
    ) -> DeArrowLocalOverride? {
        let key = Self.normalizedVideoId(videoId)
        return set(
            videoId: key, title: overrides[key]?.title,
            thumbnailURL: thumbnailURL, now: now)
    }

    public func remove(for videoId: String) {
        guard overrides.removeValue(forKey: Self.normalizedVideoId(videoId)) != nil else { return }
        persist()
    }

    public func clear() {
        guard !overrides.isEmpty else { return }
        overrides = [:]
        defaults.removeObject(forKey: Self.defaultsKey)
    }

    // MARK: - Cap

    /// Evicts oldest overrides (by `updatedAt`, video ID as a deterministic
    /// tie-break) until the store is within `maxOverrides`.
    private func evictIfNeeded() {
        guard overrides.count > maxOverrides else { return }
        let oldestFirst = overrides.values.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt < rhs.updatedAt }
            return lhs.videoId < rhs.videoId
        }
        for stale in oldestFirst.prefix(overrides.count - maxOverrides) {
            overrides.removeValue(forKey: stale.videoId)
        }
    }

    // MARK: - Persistence

    private func persist() {
        guard !overrides.isEmpty else {
            defaults.removeObject(forKey: Self.defaultsKey)
            return
        }
        do {
            let data = try JSONEncoder().encode(allOverrides)
            defaults.set(data, forKey: Self.defaultsKey)
        } catch {
            deArrowLocalLog.error(
                "[\(Self.defaultsKey, privacy: .public)] persist failed: \(error.localizedDescription, privacy: .public)"
            )
        }
    }

    private static func load(
        from defaults: UserDefaults,
        maxOverrides: Int
    ) -> [String: DeArrowLocalOverride] {
        guard let data = defaults.data(forKey: defaultsKey),
            let decoded = try? JSONDecoder().decode([DeArrowLocalOverride].self, from: data)
        else { return [:] }

        // Dedupe by video ID keeping the newest entry, drop empty/blank
        // entries, then apply the cap oldest-first — mirrors `evictIfNeeded`.
        var newest: [String: DeArrowLocalOverride] = [:]
        for entry in decoded {
            let videoId = DeArrowLocalOverride.normalizedTitle(entry.videoId) ?? ""
            guard !videoId.isEmpty else { continue }
            let normalized = DeArrowLocalOverride(
                videoId: videoId, title: entry.title, thumbnailURL: entry.thumbnailURL,
                updatedAt: entry.updatedAt)
            guard !normalized.isEmpty else { continue }
            if let existing = newest[videoId], existing.updatedAt >= normalized.updatedAt {
                continue
            }
            newest[videoId] = normalized
        }
        guard newest.count > maxOverrides else { return newest }
        let oldestFirst = newest.values.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt < rhs.updatedAt }
            return lhs.videoId < rhs.videoId
        }
        for stale in oldestFirst.prefix(newest.count - maxOverrides) {
            newest.removeValue(forKey: stale.videoId)
        }
        return newest
    }
}
