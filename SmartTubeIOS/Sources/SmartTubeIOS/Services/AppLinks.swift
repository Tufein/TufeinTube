import Foundation

// MARK: - AppLinks
//
// Central place for external web links shown in onboarding/settings so the
// placeholder URL can be changed without touching view code.

public enum AppLinks {
    /// Placeholder for the online privacy policy. The in-app PrivacyPolicyView
    /// carries a self-contained summary, so the link is optional and offline-safe.
    public static let privacyPolicyURLString = "https://github.com/Tufein/TufeinTube/blob/main/PRIVACY_POLICY.md"

    public static var privacyPolicyURL: URL? {
        URL(string: privacyPolicyURLString)
    }
}
