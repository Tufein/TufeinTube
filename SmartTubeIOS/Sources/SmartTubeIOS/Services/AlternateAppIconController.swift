#if os(iOS)
import Observation
import SmartTubeIOSCore
import SwiftUI
import UIKit
import os

private let appIconLog = Logger(subsystem: appSubsystem, category: "AlternateAppIcon")

// MARK: - AlternateAppIconOption
//
// Selectable app icon options. The icon names must match `CFBundleAlternateIcons`
// entries in Info.plist and alternate icon sets in the asset catalog; W10
// activated the sets via `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`, so
// `supportsAlternateIcons` is true on iOS builds and the picker is enabled.

enum AlternateAppIconOption: String, CaseIterable, Identifiable {
    // W16 (2.3.2): Midnight is promoted to the built-in primary icon
    // (`ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon-Midnight`), so it is the
    // `nil` (no alternate) option. The former vivid-red primary ships as the
    // `AppIcon` alternate; Mono is unchanged.
    case midnight
    case vividRed
    case mono

    var id: String { rawValue }

    var iconName: String? {
        switch self {
        case .midnight: return nil
        case .vividRed: return "AppIcon"
        case .mono: return "AppIcon-Mono"
        }
    }

    var titleKey: LocalizedStringKey {
        switch self {
        case .midnight: return "Midnight"
        case .vividRed: return "Red"
        case .mono: return "Mono"
        }
    }

    /// Maps persisted icon names to the names declared in `CFBundleAlternateIcons`.
    /// Legacy pre-W4 values (`AppIcon-Dark`, `AppIcon-Light`) migrate to the
    /// closest current variant so an existing selection keeps working. Since
    /// 2.3.2 Midnight is the built-in primary, a persisted `AppIcon-Midnight`
    /// (or legacy `AppIcon-Dark`) normalizes to `nil` (no alternate).
    static func normalizedIconName(_ iconName: String?) -> String? {
        switch iconName {
        case "AppIcon-Midnight", "AppIcon-Dark":
            return nil
        case "AppIcon-Light":
            return "AppIcon-Mono"
        default:
            return iconName
        }
    }
}

// MARK: - AlternateAppIconController
//
// Small iOS wrapper around UIApplication's alternate icon API. Keeps the
// persisted `AppSettings.appIconName` in sync via the Settings UI, reports
// whether the running build supports alternate icons, and surfaces failures
// instead of silently losing the selection.

@MainActor
@Observable
final class AlternateAppIconController {
    private(set) var supportsAlternateIcons: Bool
    private(set) var currentIconName: String?
    private(set) var lastErrorMessage: String?
    private(set) var isUpdating = false

    private let application: UIApplication

    init(application: UIApplication = .shared) {
        self.application = application
        self.supportsAlternateIcons = application.supportsAlternateIcons
        self.currentIconName = application.alternateIconName
    }

    func refresh() {
        supportsAlternateIcons = application.supportsAlternateIcons
        currentIconName = application.alternateIconName
    }

    func select(iconName: String?) async {
        let iconName = AlternateAppIconOption.normalizedIconName(iconName)
        guard supportsAlternateIcons else {
            lastErrorMessage = String(
                localized: "Alternate app icons aren't available in this build.", bundle: .module)
            return
        }
        guard iconName != currentIconName, !isUpdating else { return }
        isUpdating = true
        lastErrorMessage = nil
        defer { isUpdating = false }
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                application.setAlternateIconName(iconName) { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
            }
            currentIconName = application.alternateIconName ?? iconName
        } catch {
            lastErrorMessage =
                String(localized: "Could Not Change App Icon", bundle: .module)
                + ": " + error.localizedDescription
            appIconLog.error("Alternate app icon update failed: \(error.localizedDescription, privacy: .public)")
            refresh()
        }
    }
}
#endif
