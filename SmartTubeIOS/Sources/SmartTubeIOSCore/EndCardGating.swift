import Foundation

// MARK: - EndCardGating
//
// Pure gating for the TOS end-screen overlay (YT-04). The YouTube embed renders
// its own end screen inside the WKWebView; the native overlay is additive and
// only shown for VOD playback with a known finite duration while a video card's
// `startMs…endMs` window is active. Keeping the decision pure makes the edge
// cases (live/upcoming, dismissed, malformed cards) unit-testable.

public enum EndCardGating {

    /// Cards eligible for display at `currentTime`.
    ///
    /// Returns an empty array for live/unknown-duration playback, after the user
    /// dismissed the overlay, or when no card's timing window is active.
    public static func visibleCards(
        _ cards: [EndCard],
        currentTime: TimeInterval,
        duration: TimeInterval?,
        isLive: Bool = false,
        isDismissed: Bool = false
    ) -> [EndCard] {
        guard !isDismissed, !isLive else { return [] }
        guard currentTime.isFinite, currentTime >= 0 else { return [] }
        guard let duration, duration.isFinite, duration > 0 else { return [] }
        let currentMs = Int((currentTime * 1000).rounded())
        return cards.filter { card in
            guard card.style == .video,
                let videoId = card.videoId,
                !videoId.isEmpty,
                card.startMs <= card.endMs
            else { return false }
            return currentMs >= card.startMs && currentMs <= card.endMs
        }
    }

    /// Convenience predicate for whether the overlay has anything to show.
    public static func shouldShowOverlay(
        cards: [EndCard],
        currentTime: TimeInterval,
        duration: TimeInterval?,
        isLive: Bool = false,
        isDismissed: Bool = false
    ) -> Bool {
        !visibleCards(
            cards,
            currentTime: currentTime,
            duration: duration,
            isLive: isLive,
            isDismissed: isDismissed
        ).isEmpty
    }
}
