import Foundation

// MARK: - QueuePlaybackPolicy / AutoplayPlanner
//
// Pure decision logic for queue advancement and suggestion autoplay. Shared by the
// TOS and AVPlayer playback pipelines and unit-tested directly, so loop / repeat /
// shuffle / autoplay settings behave predictably regardless of player backend.

/// The result of asking the queue policy what to play next.
public enum QueueNextDecision: Equatable, Sendable {
    /// Replay the current item from the start (loop, repeat-one, or single-item repeat-all).
    case replayCurrent
    /// Play the queue item at `index` (already wrapped/clamped by the policy).
    case playQueueItem(index: Int)
    /// No queue item remains and repeat is off.
    case queueExhausted
}

/// The complete decision for what to do when a video finishes playing.
public enum PlaybackEndDecision: Equatable, Sendable {
    /// Replay the current video (`loopEnabled` or queue repeat-one).
    case replayCurrent
    /// Advance to the next queue item at `index`.
    case playQueueItem(index: Int)
    /// Queue was exhausted: clear it and autoplay the related video at `index`.
    case clearQueueAndAutoplay(index: Int)
    /// Queue was exhausted and autoplay produced nothing: clear it and end playback.
    case clearQueueAndEnd
    /// Not in a queue: autoplay the related video at `index`.
    case autoplaySuggestion(index: Int)
    /// Nothing to autoplay: leave the player on its end state.
    case end
}

/// Inputs for a playback-end decision.
public struct PlaybackEndContext: Sendable {
    public var isQueueContext: Bool
    public var currentQueueIndex: Int?
    public var queueCount: Int
    public var loopEnabled: Bool
    public var queueRepeatMode: AppSettings.QueueRepeatMode
    public var queueShuffleEnabled: Bool
    public var autoplayEnabled: Bool
    public var shuffleEnabled: Bool
    public var relatedCount: Int

    public init(
        isQueueContext: Bool,
        currentQueueIndex: Int?,
        queueCount: Int,
        loopEnabled: Bool,
        queueRepeatMode: AppSettings.QueueRepeatMode,
        queueShuffleEnabled: Bool,
        autoplayEnabled: Bool,
        shuffleEnabled: Bool,
        relatedCount: Int
    ) {
        self.isQueueContext = isQueueContext
        self.currentQueueIndex = currentQueueIndex
        self.queueCount = queueCount
        self.loopEnabled = loopEnabled
        self.queueRepeatMode = queueRepeatMode
        self.queueShuffleEnabled = queueShuffleEnabled
        self.autoplayEnabled = autoplayEnabled
        self.shuffleEnabled = shuffleEnabled
        self.relatedCount = relatedCount
    }
}

/// Picks a related-video suggestion for autoplay or manual "next".
public struct AutoplayPlanner: Sendable {
    public init() {}

    /// Picks a related-video index for automatic playback after the current video ends.
    /// Autoplay must be enabled; shuffle picks a random related video, otherwise the first.
    public func nextSuggestionIndex(
        count: Int,
        autoplayEnabled: Bool,
        shuffleEnabled: Bool,
        randomIndex: (Int) -> Int = { Int.random(in: 0..<$0) }
    ) -> Int? {
        guard autoplayEnabled, count > 0 else { return nil }
        if shuffleEnabled {
            return Self.clamped(randomIndex(count), count: count)
        }
        return 0
    }

    /// Picks a related-video index for an explicit user "next" action. Manual
    /// navigation is not gated by the autoplay setting, but still honors shuffle
    /// when requested.
    public func manualSuggestionIndex(
        count: Int,
        shuffleEnabled: Bool = false,
        randomIndex: (Int) -> Int = { Int.random(in: 0..<$0) }
    ) -> Int? {
        guard count > 0 else { return nil }
        if shuffleEnabled {
            return Self.clamped(randomIndex(count), count: count)
        }
        return 0
    }

    private static func clamped(_ index: Int, count: Int) -> Int {
        max(0, min(index, count - 1))
    }
}

/// Pure planner covering queue advancement and playback-end continuation.
public struct QueuePlaybackPolicy: Sendable {
    public let autoplay: AutoplayPlanner

    public init(autoplay: AutoplayPlanner = AutoplayPlanner()) {
        self.autoplay = autoplay
    }

    /// Decides the next queue item given the current index and queue settings.
    ///
    /// - Parameter includeRepeatOne: When `true` (automatic end-of-video), repeat-one
    ///   replays the current item. Manual "next" passes `false` so skipping moves on.
    public func nextQueueDecision(
        currentIndex: Int,
        itemCount: Int,
        repeatMode: AppSettings.QueueRepeatMode,
        shuffleEnabled: Bool,
        includeRepeatOne: Bool = true,
        randomIndex: (Int) -> Int = { Int.random(in: 0..<$0) }
    ) -> QueueNextDecision {
        guard itemCount > 0, currentIndex >= 0, currentIndex < itemCount else {
            return .queueExhausted
        }
        if includeRepeatOne, repeatMode == .one {
            return .replayCurrent
        }

        if shuffleEnabled {
            let candidates: [Int]
            if repeatMode == .all {
                candidates = (0..<itemCount).filter { $0 != currentIndex }
                if candidates.isEmpty { return .replayCurrent }
            } else {
                guard currentIndex + 1 < itemCount else { return .queueExhausted }
                candidates = Array((currentIndex + 1)..<itemCount)
            }
            let pick = Self.clamped(randomIndex(candidates.count), count: candidates.count)
            return .playQueueItem(index: candidates[pick])
        }

        let next = currentIndex + 1
        if next < itemCount {
            return .playQueueItem(index: next)
        }
        if repeatMode == .all {
            if itemCount == 1 { return .replayCurrent }
            return .playQueueItem(index: 0)
        }
        return .queueExhausted
    }

    /// Complete end-of-playback decision: loop, then queue continuation, then
    /// suggestion autoplay fallback. Queue exhaustion clears the queue via the
    /// `.clearQueueAnd*` cases.
    public func playbackEndDecision(
        context: PlaybackEndContext,
        randomIndex: (Int) -> Int = { Int.random(in: 0..<$0) }
    ) -> PlaybackEndDecision {
        if context.loopEnabled {
            return .replayCurrent
        }
        if context.isQueueContext, let currentQueueIndex = context.currentQueueIndex {
            switch nextQueueDecision(
                currentIndex: currentQueueIndex,
                itemCount: context.queueCount,
                repeatMode: context.queueRepeatMode,
                shuffleEnabled: context.queueShuffleEnabled,
                randomIndex: randomIndex
            ) {
            case .replayCurrent:
                return .replayCurrent
            case .playQueueItem(let index):
                return .playQueueItem(index: index)
            case .queueExhausted:
                if let suggestion = autoplay.nextSuggestionIndex(
                    count: context.relatedCount,
                    autoplayEnabled: context.autoplayEnabled,
                    shuffleEnabled: context.shuffleEnabled,
                    randomIndex: randomIndex
                ) {
                    return .clearQueueAndAutoplay(index: suggestion)
                }
                return .clearQueueAndEnd
            }
        }
        if let suggestion = autoplay.nextSuggestionIndex(
            count: context.relatedCount,
            autoplayEnabled: context.autoplayEnabled,
            shuffleEnabled: context.shuffleEnabled,
            randomIndex: randomIndex
        ) {
            return .autoplaySuggestion(index: suggestion)
        }
        return .end
    }

    private static func clamped(_ index: Int, count: Int) -> Int {
        max(0, min(index, count - 1))
    }
}
