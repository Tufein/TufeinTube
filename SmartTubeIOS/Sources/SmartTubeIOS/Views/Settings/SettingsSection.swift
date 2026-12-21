import SmartTubeIOSCore
import SwiftUI

// MARK: - SettingsFormSection
//
// Describes each Settings form section for search filtering and per-section reset.

enum SettingsFormSection: String, CaseIterable, Identifiable, Hashable {
    case account
    case player
    case playerButtons
    case gestures
    case captions
    case general
    case privacy
    case interface
    case watchPage
    case returnYouTubeDislike
    case sponsorBlock
    case deArrow
    case parentalControls
    case experimental
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .account: return "Account"
        case .player: return "Player"
        case .playerButtons: return "Player Buttons"
        case .gestures: return "Gestures"
        case .captions: return "Captions"
        case .general: return "General"
        case .privacy: return "Privacy & Filters"
        case .interface: return "Interface"
        case .watchPage: return "Watch Page"
        case .returnYouTubeDislike: return "Return YouTube Dislike"
        case .sponsorBlock: return "SponsorBlock"
        case .deArrow: return "DeArrow"
        case .parentalControls: return "Parental Controls"
        case .experimental: return "Experimental"
        case .about: return "About"
        }
    }

    var resetSection: SettingsSection? {
        switch self {
        case .account: return nil
        case .player: return .player
        case .playerButtons: return nil
        case .gestures: return .gestures
        case .captions: return .captions
        case .general: return .general
        case .privacy: return .privacy
        case .interface: return .interface
        case .watchPage: return .watchPage
        case .returnYouTubeDislike: return .returnYouTubeDislike
        case .sponsorBlock: return .sponsorBlock
        case .deArrow: return .deArrow
        case .parentalControls: return .parentalControls
        case .experimental: return .experimental
        case .about: return .about
        }
    }

    /// Extra search terms so users can find settings using synonyms they expect.
    var searchKeywords: [String] {
        switch self {
        case .account: return ["account", "sign in", "google", "channel", "profile"]
        case .player:
            return [
                "speed", "quality", "audio", "language", "seek", "loop", "shuffle", "autoplay",
                "background", "picture in picture", "pip", "keep screen on", "h264", "audio only",
                "queue", "repeat", "sleep", "controls", "fill", "fullscreen video", "download",
                "simultaneous downloads", "concurrent downloads", "codec", "av1", "vp9", "h264",
                "cellular", "data saver", "mobile data",
            ]
        case .playerButtons:
            return ["player buttons", "custom buttons", "control bar", "buttons", "pip", "airplay"]
        case .gestures:
            return ["gesture", "swipe", "brightness", "volume", "double tap", "hold", "hud", "haptics", "vibration"]
        case .captions: return ["caption", "subtitle", "subtitles", "opacity", "contrast"]
        case .general:
            return [
                "history", "clear", "search history", "icloud", "sync", "notifications", "uploads", "mute",
                "permission",
            ]
        case .privacy: return ["incognito", "private", "filter", "blocked", "keywords", "content", "privacy"]
        case .interface:
            return [
                "theme", "oled", "dark", "light", "appearance", "accent", "color", "icon", "app icon",
                "thumbnail", "columns", "grid", "density", "compact", "comfortable", "continue watching",
                "shelf", "shorts", "premieres", "recommendations", "watched", "relevant", "liquid glass",
                "sections", "interface",
            ]
        case .watchPage:
            return ["watch page", "actions", "chapters", "comments", "related", "up next", "description", "haptics"]
        case .returnYouTubeDislike:
            return ["dislike", "ryd", "ratio", "counts", "percentage"]
        case .sponsorBlock:
            return ["sponsorblock", "sponsor", "skip", "segments", "excluded", "toasts"]
        case .deArrow: return ["dearrow", "clickbait", "titles", "thumbnails"]
        case .parentalControls:
            return [
                "parental", "pin", "lock", "app lock", "face id", "touch id", "biometrics", "safe mode",
                "restrictions", "kids",
            ]
        case .experimental: return ["experimental", "iframe", "tos", "ads"]
        case .about:
            return [
                "about", "version", "license", "diagnostics", "logs", "privacy", "policy", "onboarding",
                "export", "import", "backup", "analytics", "crash", "github", "report", "reset",
            ]
        }
    }

    /// Row labels used to decide whether a section matches the search query.
    var rows: [String] {
        switch self {
        case .account:
            return []
        case .player:
            return [
                "Playback Speed", "Default Quality", "Preferred Audio Language", "Seek Back", "Seek Forward",
                "Hide Controls After", "Video Fit", "Loop Video", "Shuffle", "Autoplay next video",
                "Background Playback", "Picture in Picture", "Keep Screen On While Playing",
                "Prefer H.264 Codec", "Hide Player Top Controls", "Audio-Only Mode",
                "Remember Quality per Channel", "Custom Playback Speeds", "Queue Repeat", "Sleep Timer Fade-Out",
                "Simultaneous Downloads", "Codec Preference", "Cellular Quality Cap",
            ]
        case .playerButtons:
            return [
                "Picture in Picture", "AirPlay", "More", "Previous video", "Previous chapter", "Next chapter",
                "Landscape Lock", "Audio Only", "Next video", "Top Bar", "Bottom Bar", "Reset Player Buttons",
            ]
        case .gestures:
            return [
                "Gesture Sensitivity", "Edge Swipe Zone", "Double-Tap to Seek", "Double-Tap Seek Zone",
                "Hold for Speed", "Hold for Speed Rate", "Gesture HUD Style", "Haptics Strength",
            ]
        case .captions:
            return ["Caption Size", "Caption Background Opacity", "High Contrast Captions"]
        case .general:
            return [
                "Watch History", "Clear Watch History on This Device", "Clear Search History", "Sync to iCloud",
                "Notify About New Uploads", "Notification Permission", "Channel Notifications",
                "Search Region & Language",
            ]
        case .privacy:
            return ["Incognito Mode", "Content Filters", "Blocked Keywords"]
        case .interface:
            return [
                "Theme", "App Icon", "Accent Color", "Thumbnails", "Columns (Portrait)", "Columns (Landscape)",
                "Density", "Focus Mode", "Show Continue Watching Shelf", "Hide Shorts", "Hide Shorts Row",
                "Hide Live Shorts", "Hide Video Premieres", "Per-Device Recommendations", "Hide Watched Videos",
                "Watched threshold", "Hide Most Relevant section", "Disable Liquid Glass", "Visible Sections",
            ]
        case .watchPage:
            return [
                "Show Action Buttons", "Action Buttons Order", "Show Chapters", "Show Comments", "Show Up Next",
                "Show SponsorBlock Info", "Show Description", "Haptics",
            ]
        case .returnYouTubeDislike:
            return [
                "Return YouTube Dislike", "Show Exact Dislike Counts", "Show Dislike Percentage", "Ratio Style",
                "Service Health",
            ]
        case .sponsorBlock:
            return [
                "Enable SponsorBlock", "Min. Segment Length", "Excluded Channels", "Hide SponsorBlock Toasts",
            ]
        case .deArrow:
            return ["Enable DeArrow"]
        case .parentalControls:
            return [
                "Set PIN", "Change PIN", "Remove PIN", "App Lock", "Biometrics for App Lock",
                "Biometrics for Settings Lock", "Safe Mode",
            ]
        case .experimental:
            return ["IFrame Player (TOS-compliant, shows ads)"]
        case .about:
            return [
                "Version", "License", "Diagnostics", "Privacy Policy", "Replay Onboarding", "Export Settings",
                "Import Settings", "Disable Analytics & Crash Reporting", "TufeinTube on GitHub",
                "SmartTubeIOS (upstream)", "Send Diagnostic Report", "Check for Updates", "Reset All Settings",
            ]
        }
    }
}

// MARK: - SettingsSearchFilter

struct SettingsSearchFilter: Equatable {
    let query: String

    var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isActive: Bool {
        !trimmedQuery.isEmpty
    }

    func matches(_ text: String) -> Bool {
        guard isActive else { return true }
        return text.localizedCaseInsensitiveContains(trimmedQuery)
    }

    private func sectionMatches(_ section: SettingsFormSection) -> Bool {
        matches(section.title) || section.searchKeywords.contains(where: matches)
    }

    func isSectionVisible(_ section: SettingsFormSection) -> Bool {
        guard isActive else { return true }
        return sectionMatches(section) || section.rows.contains(where: matches)
    }

    func includes(_ section: SettingsFormSection, row: String) -> Bool {
        guard isActive else { return true }
        return sectionMatches(section) || matches(row)
    }
}

// MARK: - SettingsResetButton

struct SettingsResetButton: View {
    let section: SettingsSection
    let action: () -> Void

    var body: some View {
        Button(role: .destructive, action: action) {
            Label("Reset \(section.title) Settings", systemImage: "arrow.counterclockwise")
        }
        .accessibilityIdentifier(AccessibilityID.Settings.resetSectionButton(section.rawValue))
        .accessibilityHint("Asks for confirmation before restoring this section's defaults.")
    }
}
