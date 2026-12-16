import Foundation

// MARK: - AppLockPolicy
//
// Pure helpers deciding when the app lock gate must be shown. Kept free of
// UIKit/SwiftUI so it can be unit-tested directly.

public enum AppLockPolicy {
    /// The app lock is effective only when it is enabled AND a PIN hash exists.
    /// If a user removes the PIN, the lock is treated as disabled.
    public static func requiresLock(appLockEnabled: Bool, pinHash: String?) -> Bool {
        guard appLockEnabled, let pinHash else { return false }
        return !pinHash.isEmpty
    }

    /// Cold start: lock whenever the app lock is configured.
    public static func shouldLockOnColdStart(appLockEnabled: Bool, pinHash: String?) -> Bool {
        requiresLock(appLockEnabled: appLockEnabled, pinHash: pinHash)
    }

    /// Returning from background to active: lock only after a real background
    /// transition (not transient `.inactive` states such as Control Center).
    public static func shouldLockOnActivation(
        appLockEnabled: Bool,
        pinHash: String?,
        wasBackgrounded: Bool
    ) -> Bool {
        wasBackgrounded && requiresLock(appLockEnabled: appLockEnabled, pinHash: pinHash)
    }
}
