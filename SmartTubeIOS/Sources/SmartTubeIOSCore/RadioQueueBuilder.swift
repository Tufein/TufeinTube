import Foundation

// MARK: - RadioQueueBuilder
//
// Pure builder for the watch-page "Start Radio" mix (S1). Given the seed
// (currently playing) video and the related videos the app already fetched
// for it, it produces a deterministic radio queue — no network, no store
// access — so the rules are unit-tested directly and every surface
// (watch page header, queue action menu) builds the same queue.
//
// Rules, in order:
//   1. The seed video itself is excluded, as are candidates with an empty
//      ID and duplicates (first occurrence wins, original order preserved).
//   2. Shorts are excluded unless the seed is a Short — a radio started
//      from a Short stays in Shorts, a regular radio never drifts into them.
//   3. Upcoming premieres/streams are always excluded (they cannot play
//      yet). Live streams are excluded unless the seed itself is live.
//   4. Within those rules, videos with a known duration (> 0) are preferred:
//      they come first in their original relative order, followed by
//      duration-unknown candidates in theirs. A live candidate counts as
//      duration-known when the seed is live. This keeps the mix useful when
//      the related-videos payload omits durations instead of emptying it.
//   5. The result is capped at `limit` (default 25).
//
// Returned copies have `playlistId`/`playlistIndex` cleared: radio items
// belong to the local queue, and `CurrentQueueStore.videoAt(index:)` re-tags
// them on playback, so a stale source-playlist tag must not leak through.

public enum RadioQueueBuilder {

    /// Default maximum number of radio items after the seed.
    public static let defaultLimit = 25

    /// Builds the radio items that follow `seed` (seed not included).
    public static func radioQueue(
        seed: Video,
        related: [Video],
        limit: Int = defaultLimit
    ) -> [Video] {
        guard limit > 0 else { return [] }

        var seen: Set<String> = [seed.id]
        var preferred: [Video] = []
        var deferred: [Video] = []

        for candidate in related {
            let id = candidate.id
            guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                seen.insert(id).inserted
            else { continue }
            guard seed.isShort || !candidate.isShort else { continue }
            guard !candidate.isUpcoming else { continue }
            guard seed.isLive || !candidate.isLive else { continue }

            var copy = candidate
            copy.playlistId = nil
            copy.playlistIndex = nil

            if hasUsableDuration(copy, seedIsLive: seed.isLive) {
                preferred.append(copy)
            } else {
                deferred.append(copy)
            }
        }

        return Array((preferred + deferred).prefix(limit))
    }

    /// The full queue to store: the seed first (playlist tags cleared),
    /// followed by `radioQueue(seed:related:limit:)`. An empty-ID seed is
    /// omitted so the queue never holds an unplayable entry.
    public static func queue(
        seed: Video,
        related: [Video],
        limit: Int = defaultLimit
    ) -> [Video] {
        var seeded: Video? = nil
        if !seed.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var copy = seed
            copy.playlistId = nil
            copy.playlistIndex = nil
            seeded = copy
        }
        return ([seeded].compactMap { $0 }) + radioQueue(seed: seed, related: related, limit: limit)
    }

    /// The single video that would play first under "Play next" semantics:
    /// the first item of `radioQueue(seed:related:limit: 1)`, or `nil` when
    /// no related video is eligible for a radio.
    public static func nextUp(seed: Video, related: [Video]) -> Video? {
        radioQueue(seed: seed, related: related, limit: 1).first
    }

    private static func hasUsableDuration(_ video: Video, seedIsLive: Bool) -> Bool {
        if (video.duration ?? 0) > 0 { return true }
        return seedIsLive && video.isLive
    }
}
