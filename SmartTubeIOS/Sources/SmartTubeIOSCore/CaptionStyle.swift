import Foundation

// MARK: - Caption style helpers (PL-04)
//
// Pure formatting/clamping helpers for AppSettings.CaptionStylePreference.
// Kept in Core so caption presentation rules are testable and shared by the
// SwiftUI cue renderer.

public extension AppSettings.CaptionStylePreference {
    /// Background opacity clamped to the drawable 0...1 range.
    var clampedBackgroundOpacity: Double {
        min(1.0, max(0.0, backgroundOpacity))
    }

    var fontScale: Double {
        switch size {
        case .small: return 0.85
        case .medium: return 1.0
        case .large: return 1.25
        }
    }

    func fontSize(base: Double) -> Double {
        base * fontScale
    }

    var displaySizeName: String {
        switch size {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }

    /// Compact human-readable summary, e.g. "Medium · 78% · High contrast".
    var displaySummary: String {
        let percent = Int((clampedBackgroundOpacity * 100).rounded())
        let contrast = highContrast ? "High contrast" : "Standard contrast"
        return "\(displaySizeName) · \(percent)% · \(contrast)"
    }

    /// Resolved black-pill opacity: high contrast guarantees a solid readable
    /// scrim even when the user's background opacity is low.
    var resolvedBackgroundOpacity: Double {
        highContrast ? max(0.92, clampedBackgroundOpacity) : clampedBackgroundOpacity
    }
}
