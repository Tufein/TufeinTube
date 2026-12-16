import Foundation

// MARK: - InterfaceClutterPolicy
//
// VX-03: pure visibility helpers for the interface-clutter settings. Views use
// these instead of repeating the boolean algebra, and unit tests cover the
// combinations without mounting SwiftUI.

public enum InterfaceClutterPolicy {

    /// Home's Shorts shelf is hidden when Shorts are hidden everywhere OR when
    /// only the Home Shorts shelf toggle (`hideShortsRow`) is on.
    public static func showsHomeShortsShelf(settings: AppSettings) -> Bool {
        !settings.hideShorts && !settings.hideShortsRow
    }

    /// The native TOS player top control cluster (back/speed/more/PiP/landscape).
    public static func showsPlayerTopControls(settings: AppSettings) -> Bool {
        !settings.hidePlayerTopControls
    }

    /// SponsorBlock skip/undo toasts. Auto-skipping itself is unaffected.
    public static func showsSponsorToasts(settings: AppSettings) -> Bool {
        !settings.hideSponsorToasts
    }

    /// Whether the global incognito badge should be shown on the watch page.
    public static func showsIncognitoBadge(settings: AppSettings, perVideoIncognito: Bool = false) -> Bool {
        settings.incognitoModeEnabled || perVideoIncognito
    }
}
