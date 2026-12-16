import Foundation

// MARK: - HistoryRecordingPolicy
//
// VX-01: single source of truth for whether watch-history writes (local history,
// resume positions in VideoStateStore, and YouTube watchtime pings) are allowed.
//
// Writes are suppressed when:
//   - the user started this video with per-video "Play Incognito"
//   - the global incognito switch (`incognitoModeEnabled`) is on
//   - watch history is disabled (`historyState != .enabled`)
//
// Every player path (TOS embed, Shorts embed and AVPlayer fallback) must consult
// this helper instead of spelling out its own boolean condition.

public enum HistoryRecordingPolicy {

    /// `true` when history writes must not happen for the given playback context.
    public static func isSuppressed(
        settings: AppSettings,
        perVideoIncognito: Bool = false
    ) -> Bool {
        perVideoIncognito || settings.incognitoModeEnabled || settings.historyState != .enabled
    }

    /// Inverse of `isSuppressed(settings:perVideoIncognito:)`.
    public static func allowsRecording(
        settings: AppSettings,
        perVideoIncognito: Bool = false
    ) -> Bool {
        !isSuppressed(settings: settings, perVideoIncognito: perVideoIncognito)
    }

    /// Convenience for local watch-history recording (`LocalWatchHistoryStore`).
    public static func allowsLocalHistory(
        settings: AppSettings,
        perVideoIncognito: Bool = false
    ) -> Bool {
        allowsRecording(settings: settings, perVideoIncognito: perVideoIncognito)
    }
}

public extension AppSettings {
    /// Global incognito or disabled history — per-video incognito is passed separately.
    var isHistoryRecordingSuppressed: Bool {
        HistoryRecordingPolicy.isSuppressed(settings: self)
    }

    /// True when this player instance may write history/resume state.
    func allowsHistoryRecording(perVideoIncognito: Bool = false) -> Bool {
        HistoryRecordingPolicy.allowsRecording(settings: self, perVideoIncognito: perVideoIncognito)
    }
}
