import SmartTubeIOSCore
import SwiftUI

extension AppSettings.ThemeName {
    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark, .oled: return .dark
        case .light: return .light
        }
    }

    public var isOLED: Bool {
        self == .oled
    }
}
