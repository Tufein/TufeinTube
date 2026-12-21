// MARK: - SponsorBlockMuteState
//
// Pure volume-bookkeeping for the `.mute` SponsorBlock action, shared by the
// AVPlayer path (SponsorBlockSkipManager, reading `AVPlayer.volume`) and the
// TOS path (TOSPlayerViewModel+SponsorBlock, tracking the last volume it sent
// over the JS bridge — the bridge has no volume getter).
//
// Policy ("user volume changes win"):
// - `enter` remembers the pre-segment volume the first time a mute segment is
//   entered and returns `0` (apply it). Re-entering while already muted is a
//   no-op that preserves the ORIGINAL pre-mute volume (overlapping/adjacent
//   segments, per-tick re-entry).
// - `exit` returns the remembered volume to restore ONLY if the current
//   volume is still ~0 (i.e. nobody touched it mid-segment). If the user (or
//   the sleep-timer fade) changed the volume meanwhile, `exit` clears the
//   muted-by-us flag and restores nothing — the user's new volume stands.
// - `exit` always clears the flag, so a second exit is a no-op and can never
//   resurrect a stale pre-mute volume later.

public struct SponsorBlockMuteState: Equatable, Sendable {

    /// Volume captured on mute entry; `nil` while not muted by SponsorBlock.
    public private(set) var preMuteVolume: Double?

    public init() {}

    /// True between a successful `enter` and the matching `exit`.
    public var isMutedByUs: Bool { preMuteVolume != nil }

    /// Snapshots `currentVolume` (clamped to 0...1) and returns the volume to
    /// apply (0), or `nil` when already muted by us (keep the original
    /// pre-mute volume; the caller should not re-apply 0).
    public mutating func enter(currentVolume: Double) -> Double? {
        guard preMuteVolume == nil else { return nil }
        preMuteVolume = min(1.0, max(0.0, currentVolume))
        return 0
    }

    /// Ends a mute. Returns the pre-mute volume to restore when the current
    /// volume is still ~0; returns `nil` (restoring nothing) when not muted
    /// by us, or when the volume was changed mid-segment (user wins).
    /// Always clears the flag.
    public mutating func exit(currentVolume: Double) -> Double? {
        guard let preMute = preMuteVolume else { return nil }
        preMuteVolume = nil
        guard abs(currentVolume) <= 0.0001 else { return nil }
        return preMute
    }
}
