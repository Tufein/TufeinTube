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
// entries in Info.plist and alternate icon sets in the asset catalog. Those build
// settings are intentionally not edited by this change, so on current builds
// `supportsAlternateIcons` is false and the picker is shown disabled.

enum AlternateAppIconOption: String, CaseIterable, Identifiable {
    case primary
    case midnight
    case mono

    var id: String { rawValue }

    var iconName: String? {
        switch self {
        case .primary: return nil
        case .midnight: return "AppIcon-Midnight"
        case .mono: return "AppIcon-Mono"
        }
    }

    var titleKey: LocalizedStringKey {
        switch self {
        case .primary: return "Default"
        case .midnight: return "Midnight"
        case .mono: return "Mono"
        }
    }

    /// Maps persisted icon names to the names declared in `CFBundleAlternateIcons`.
    /// Legacy pre-W4 values (`AppIcon-Dark`, `AppIcon-Light`) migrate to the
    /// closest current variant so an existing selection keeps working.
    static func normalizedIconName(_ iconName: String?) -> String? {
        switch iconName {
        case "AppIcon-Dark":
            return "AppIcon-Midnight"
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
