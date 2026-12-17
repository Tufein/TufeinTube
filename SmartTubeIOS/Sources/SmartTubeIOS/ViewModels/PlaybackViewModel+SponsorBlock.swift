import AVFoundation
import SmartTubeIOSCore
import os

// MARK: - SponsorBlock (thin wrapper — logic lives in SponsorBlockSkipManager)

extension PlaybackViewModel {

    @discardableResult
    public func checkSponsorSkip(at time: TimeInterval) -> Bool {
        sponsorBlockManager.checkSponsorSkip(at: time)
    }

    public func skipToastSegment() {
        sponsorBlockManager.skipToastSegment()
    }

    public func undoAutoSkip() {
        sponsorBlockManager.undoAutoSkip()
    }

    /// Reports a segment as incorrect to SponsorBlock (#67). Returns false for
    /// synthetic segments with no `apiUUID` without making a network call.
    public func reportIncorrectSegment(_ segment: SponsorSegment) async -> Bool {
        await sponsorBlockManager.reportIncorrectSegment(segment)
    }
}
