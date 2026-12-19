import Foundation

// MARK: - CurrentQueueStore
//
// Ordered list of videos the user has queued to play one after another.
// Surfaced in the Library as a synthetic "Current Queue" playlist.
//
// Thread-safe: implemented as a Swift actor — mirrors VideoStateStore and
// LocalSubscriptionStore.

public actor CurrentQueueStore: UserDefaultsBackedStore {

    // MARK: - Singleton

    public static let shared = CurrentQueueStore()

    // MARK: - Storage

    static let defaultsKey = "st_current_queue"
    private static let maxCount = 500

    /// The synthetic playlist ID used to tag queued videos. Declared `nonisolated`
    /// so it can be read from any actor context (e.g. @MainActor views) without `await`.
    public nonisolated static let playlistID = "__current_queue__"

    // MARK: - State

    public private(set) var videos: [Video] = []
    let defaults: UserDefaults

    // MARK: - Init

    private init() {
        self.defaults = .standard
        if let loaded = Self.loadFrom(.standard) { videos = loaded }
    }

    /// Designated initializer for unit tests.
    /// Pass a unique `suiteName` to get a fully isolated store with no shared
    /// UserDefaults state — mirrors VideoStateStore(suiteName:).
    init(suiteName: String) {
        self.defaults = UserDefaults(suiteName: suiteName) ?? .standard
        if let loaded = Self.loadFrom(self.defaults) { videos = loaded }
    }

    // MARK: - Public API

    /// Appends `video` to the end of the queue. No-op if the queue is at capacity or already contains the video.
    public func append(_ video: Video) {
        guard videos.count < Self.maxCount else { return }
        guard !videos.contains(where: { $0.id == video.id }) else { return }
        videos.append(video)
        persist()
    }

    /// Inserts `video` immediately after `afterIndex` so it plays next.
    /// Pass `-1` to insert at position 0. No-op if already in the queue.
    public func insertNext(_ video: Video, afterIndex: Int) {
        guard videos.count < Self.maxCount else { return }
        guard !videos.contains(where: { $0.id == video.id }) else { return }
        let insertAt = min(afterIndex + 1, videos.count)
        videos.insert(video, at: insertAt)
        persist()
    }

    /// Removes the video at `index`. Safe to call with an out-of-range index.
    public func remove(at index: Int) {
        guard videos.indices.contains(index) else { return }
        videos.remove(at: index)
        persist()
    }

    /// Moves a video — same semantics as `Array.move(fromOffsets:toOffset:)` used by SwiftUI List.
    /// Implemented locally because `SmartTubeIOSCore` stays Foundation-only (no SwiftUI import).
    public func move(from source: IndexSet, to destination: Int) {
        let indices = source.filter { videos.indices.contains($0) }.sorted()
        guard !indices.isEmpty else { return }
        let moved = indices.map { videos[$0] }
        for index in indices.reversed() {
            videos.remove(at: index)
        }
        let removedBeforeDestination = indices.filter { $0 < destination }.count
        let insertionIndex = max(0, min(videos.count, destination - removedBeforeDestination))
        videos.insert(contentsOf: moved, at: insertionIndex)
        persist()
    }

    // MARK: - Queue management
    //
    // Additive mutations for the queue-management UI. These apply to this
    // playback queue only — they never touch the system playlists (WL/LL),
    // which are remote playlists with no local store here. Each mutation
    // persists exactly once (and only when the queue actually changed), so
    // the existing iCloud push in `afterPersist()` stays consistent.

    /// Moves the video at `source` to `destination`, where `destination` is the
    /// final index in the reordered queue (unlike `move(from:to:)`, which uses
    /// SwiftUI's pre-removal offset semantics). No-op for out-of-range indices
    /// or when `source == destination`.
    public func moveItem(from source: Int, to destination: Int) {
        guard videos.indices.contains(source), videos.indices.contains(destination), source != destination
        else { return }
        let moved = videos.remove(at: source)
        videos.insert(moved, at: destination)
        persist()
    }

    /// Removes every video before `index` ("clear played") and returns how many
    /// were removed. `index` is clamped to the queue bounds; zero or a negative
    /// value is a no-op. The video at `index` (the current one) is kept.
    @discardableResult
    public func clearPlayed(beforeIndex index: Int) -> Int {
        let clamped = max(0, min(index, videos.count))
        guard clamped > 0 else { return 0 }
        videos.removeFirst(clamped)
        persist()
        return clamped
    }

    /// Removes every video before the first occurrence of `videoId` and returns
    /// how many were removed. No-op (0) when the ID is empty or not in the queue,
    /// so an unknown current video can never wipe the queue. With duplicate IDs
    /// (possible via `replaceAll(with:)`) the first occurrence is treated as the
    /// current video; use `clearPlayed(beforeIndex:)` when the exact position
    /// of a later duplicate matters.
    @discardableResult
    public func clearPlayed(keepingCurrentVideoId videoId: String) -> Int {
        guard !videoId.isEmpty, let index = videos.firstIndex(where: { $0.id == videoId }) else {
            return 0
        }
        return clearPlayed(beforeIndex: index)
    }

    /// Shuffles the whole queue with an injected generator. The generator is a
    /// value type taken by value, so the same generator state always produces
    /// the same order — tests pin that determinism. No-op for fewer than 2 videos.
    public func shuffle<G: RandomNumberGenerator>(using generator: G) {
        guard videos.count > 1 else { return }
        var generator = generator
        shuffleInPlace(using: &generator)
        persist()
    }

    /// Shuffles the whole queue deterministically from `seed`: the same seed
    /// applied to the same queue always yields the same order.
    public func shuffle(seed: UInt64) {
        shuffle(using: SplitMix64(seed: seed))
    }

    private func shuffleInPlace<G: RandomNumberGenerator>(using generator: inout G) {
        for index in stride(from: videos.count - 1, through: 1, by: -1) {
            let swapIndex = Int.random(in: 0...index, using: &generator)
            if swapIndex != index {
                videos.swapAt(index, swapIndex)
            }
        }
    }

    /// Empties the queue and removes the UserDefaults entry.
    public func clear() {
        videos = []
        defaults.removeObject(forKey: Self.defaultsKey)
    }

    /// Atomically replaces the queue with `newVideos`, preserving playlist order
    /// and allowing duplicate video IDs (a real playlist can contain the same video
    /// at two different positions). Caps at `maxCount`. Persists immediately.
    public func replaceAll(with newVideos: [Video]) {
        videos = Array(newVideos.prefix(Self.maxCount))
        persist()
    }

    // MARK: - Playlist adapter

    /// Returns the video at `index` tagged with the queue's synthetic `playlistId`
    /// and the correct `playlistIndex`. This is what the player receives.
    public func videoAt(index: Int) -> Video? {
        guard videos.indices.contains(index) else { return nil }
        var copy = videos[index]
        copy.playlistId = Self.playlistID
        copy.playlistIndex = index
        return copy
    }

    /// Returns all queue videos after `index`, each tagged with `playlistId` and `playlistIndex`.
    /// Used by shuffle logic in `PlaybackViewModel` to pick a random remaining video.
    public func remainingVideos(after index: Int) -> [Video] {
        let startIdx = index + 1
        guard startIdx < videos.count else { return [] }
        return (startIdx..<videos.count).map { i in
            var copy = videos[i]
            copy.playlistId = Self.playlistID
            copy.playlistIndex = i
            return copy
        }
    }

    /// A `PlaylistInfo` stub for rendering the queue row in LibraryView.
    public var asPlaylistInfo: PlaylistInfo {
        PlaylistInfo(
            id: Self.playlistID,
            title: "Current Queue",
            videoCount: videos.count,
            thumbnailURL: videos.first?.thumbnailURL
        )
    }

    // MARK: - UserDefaultsBackedStore

    func encodedValue() -> [Video] { videos }
    func decodeValue(_ decoded: [Video]) { videos = decoded }

    func afterPersist() {
        let value = videos
        Task { await iCloudSyncManager.shared.push(.currentQueue, value) }
    }
}

// MARK: - SplitMix64

/// Small deterministic PRNG backing `shuffle(seed:)`. SplitMix64 is fine for
/// shuffling a playback queue (not cryptographic): same seed, same sequence.
private struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}
