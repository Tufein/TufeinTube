import AVFoundation

// MARK: - SponsorBlockDelegate

/// Implemented by PlaybackViewModel to give SponsorBlockSkipManager the minimal
/// cross-boundary surface it needs without taking a direct reference to the full VM.
@MainActor
public protocol SponsorBlockDelegate: AnyObject {
    var settings: AppSettings { get }
    var duration: Double { get }
    func seek(to seconds: Double)
    func handlePlaybackEnd()
    func showControls()
    /// Snaps the observable `currentTime` to `seconds` after a seek completes,
    /// so the UI does not flash the pre-seek position while AVPlayer settles.
    func snapCurrentTime(to seconds: Double)
}

// MARK: - SponsorBlockSkipManager

/// Owns `sponsorSegments`, `currentToastSegment`, `recentAutoSkip`, and
/// `isSkippingSegment`. Called from the PlaybackViewModel time observer; logic
/// parity with TOSPlayerViewModel+SponsorBlock.swift (auto-skip undo + report).
@MainActor
@Observable
public final class SponsorBlockSkipManager {

    // MARK: - State

    public var sponsorSegments: [SponsorSegment] = []
    public var currentToastSegment: SponsorSegment? = nil
    /// The segment an auto-skip most recently jumped past, while its
    /// "Skipped — Undo" toast is visible. Cleared after a few seconds or
    /// immediately by `undoAutoSkip()`.
    public var recentAutoSkip: SponsorSegment?
    /// End time of the segment most recently auto-skipped. While `time < activeSkipEnd`
    /// the decision engine treats a skip as in-progress, so undoing back to the segment
    /// start does not immediately re-trigger an auto-skip (mirrors TOS `activeSkipEnd`).
    public private(set) var activeSkipEnd: Double?
    /// True while a SponsorBlock auto-skip seek is in-flight. Guards against the
    /// periodic time observer re-triggering before the seek completes.
    public private(set) var isSkippingSegment: Bool = false
    /// Volume bookkeeping for the `.mute` action: remembers the pre-segment
    /// `AVPlayer.volume` while we hold it at 0 (see SponsorBlockMuteState).
    @ObservationIgnored private var muteState = SponsorBlockMuteState()

    /// True while SponsorBlock itself holds the player volume at 0 for a
    /// `.mute` segment.
    public var isMutedBySponsorBlock: Bool { muteState.isMutedByUs }

    // MARK: - Dependencies

    @ObservationIgnored public weak var delegate: (any SponsorBlockDelegate)?
    @ObservationIgnored public var player: AVPlayer?
    /// Reports a segment's SponsorBlock `apiUUID` and returns whether the vote
    /// was accepted. Injected by PlaybackViewModel so Core remains independent of
    /// transport choices while tests can stub the network.
    @ObservationIgnored public var reportIncorrectHandler: (@Sendable (String) async -> Bool)?
    @ObservationIgnored private var undoAutoSkipDismissTask: Task<Void, Never>?

    // MARK: - Init

    public init() {}

    // MARK: - Interface

    public func reset() {
        // Video-change/teardown hook (PlaybackViewModel+Loading calls reset()
        // on every load): a mute in flight for the previous video must never
        // leak its 0 volume into the next one.
        restoreSponsorMuteVolumeIfNeeded()
        sponsorSegments = []
        currentToastSegment = nil
        recentAutoSkip = nil
        activeSkipEnd = nil
        undoAutoSkipDismissTask?.cancel()
        undoAutoSkipDismissTask = nil
        isSkippingSegment = false
    }

    /// Called from the time observer. Handles per-category actions:
    ///   `.skip`      → seeks past the segment automatically.
    ///   `.showToast` → surfaces `currentToastSegment` for the skip button.
    ///   `.mute`      → holds `player.volume` at 0 for the segment, restoring
    ///                  it on the first tick outside the segment (segment end,
    ///                  seek out, settings change — any non-mute decision), on
    ///                  `reset()` (video change), or when the delegate goes away.
    ///   `.nothing`   → no-op.
    /// Returns true if an auto-seek was triggered.
    @discardableResult
    public func checkSponsorSkip(at time: TimeInterval) -> Bool {
        if let end = activeSkipEnd, time >= end { activeSkipEnd = nil }
        guard let delegate else {
            // Teardown without reset(): never leave the volume at 0 behind us.
            restoreSponsorMuteVolumeIfNeeded()
            currentToastSegment = nil
            return false
        }
        let effectiveDuration = player?.currentItem?.duration.seconds ?? delegate.duration
        let decision = SponsorBlockDecisionEngine.decide(
            at: time,
            segments: sponsorSegments,
            settings: delegate.settings,
            isSkipInProgress: isSkippingSegment || activeSkipEnd != nil,
            duration: effectiveDuration
        )
        // Any decision other than `.mute` ends an in-flight mute (segment end,
        // seek out of the segment, action flipped to skip/toast/nothing in
        // settings, SponsorBlock disabled) — restore BEFORE acting on it, so
        // e.g. an adjacent .skip segment seeks at the user's real volume.
        if case .mute = decision {} else { restoreSponsorMuteVolumeIfNeeded() }
        switch decision {
        case .mute:
            currentToastSegment = nil
            if muteState.enter(currentVolume: Double(player?.volume ?? 1.0)) != nil {
                player?.volume = 0
            }
            return false
        case .clearToast:
            currentToastSegment = nil
            return false
        case .showToast(let seg):
            currentToastSegment = seg
            return false
        case .skipToPlaybackEnd:
            currentToastSegment = nil
            delegate.handlePlaybackEnd()
            return true
        case .skip(let target, let segment):
            currentToastSegment = nil
            isSkippingSegment = true
            activeSkipEnd = segment.end
            showUndoAutoSkipToast(for: segment)
            guard let player else { return true }
            player.seek(
                to: CMTime(seconds: target, preferredTimescale: 600),
                toleranceBefore: .zero,
                toleranceAfter: CMTime(seconds: 0.5, preferredTimescale: 600)
            ) { [weak self] finished in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if finished { self.delegate?.snapCurrentTime(to: target) }
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    self.isSkippingSegment = false
                }
            }
            return true
        case .none:
            return true
        }
    }

    /// Manually skip the segment shown in `currentToastSegment` (called by skip button).
    public func skipToastSegment() {
        guard let seg = currentToastSegment else { return }
        restoreSponsorMuteVolumeIfNeeded()
        currentToastSegment = nil
        let effectiveDuration = player?.currentItem?.duration.seconds ?? delegate?.duration ?? 0
        if effectiveDuration > 0 && seg.end >= effectiveDuration - 2.0 {
            delegate?.handlePlaybackEnd()
            return
        }
        delegate?.seek(to: seg.end)
        delegate?.showControls()
    }

    /// Seeks back to the start of the most recently auto-skipped segment and
    /// dismisses the undo toast. `isSkippingSegment` is intentionally left
    /// untouched: once the undone seek lands inside the segment, the decision
    /// engine's in-progress guard prevents an immediate re-skip.
    public func undoAutoSkip() {
        guard let segment = recentAutoSkip else { return }
        restoreSponsorMuteVolumeIfNeeded()
        recentAutoSkip = nil
        undoAutoSkipDismissTask?.cancel()
        undoAutoSkipDismissTask = nil
        delegate?.seek(to: segment.start)
    }

    /// Reports a segment as incorrect to SponsorBlock. Returns false without a
    /// network call for synthetic segments with no `apiUUID` or when no reporter
    /// has been injected.
    public func reportIncorrectSegment(_ segment: SponsorSegment) async -> Bool {
        guard let uuid = segment.apiUUID, !uuid.isEmpty, let report = reportIncorrectHandler else {
            return false
        }
        return await report(uuid)
    }

    /// Restores the pre-mute volume iff SponsorBlock muted and the volume is
    /// still 0 (user changed it mid-segment → their volume wins, flag clears).
    /// No-op when not currently muting.
    func restoreSponsorMuteVolumeIfNeeded() {
        guard let restore = muteState.exit(currentVolume: Double(player?.volume ?? 0)) else { return }
        player?.volume = Float(restore)
    }

    private func showUndoAutoSkipToast(for segment: SponsorSegment) {
        recentAutoSkip = segment
        undoAutoSkipDismissTask?.cancel()
        undoAutoSkipDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            guard let self, self.recentAutoSkip == segment else { return }
            self.recentAutoSkip = nil
        }
    }
}
