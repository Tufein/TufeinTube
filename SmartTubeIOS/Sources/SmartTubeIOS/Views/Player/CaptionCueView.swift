import SmartTubeIOSCore
import SwiftUI

// MARK: - CaptionCueView
//
// Renders the active caption cue over the video.
// Positioned at the bottom of the player just above the progress bar.
// YouTube-style: semi-transparent black pill background, white semibold text.
// Style (size / background opacity / high contrast) comes from
// `AppSettings.captionStyle` and updates live when settings change.

public struct CaptionCueView: View {
    public let text: String
    public let style: AppSettings.CaptionStylePreference

    /// Dynamic Type-scaled caption base (17pt at `.large`, 36pt on tvOS):
    /// equal to the pre-token fixed base at `.large`, growing at larger
    /// accessibility sizes. The user's Small/Medium/Large caption setting
    /// still applies on top via `style.fontSize(base:)`.
    @ScaledMetric(relativeTo: .body) private var scaledBaseFontSize: CGFloat =
        DesignTokens.Typography.captionCueBaseSize

    private var fontSize: CGFloat {
        CGFloat(style.fontSize(base: Double(scaledBaseFontSize)))
    }

    private var textHorizontalPadding: CGFloat {
        #if os(tvOS)
        18
        #else
        10
        #endif
    }

    private var textVerticalPadding: CGFloat {
        #if os(tvOS)
        10
        #else
        5
        #endif
    }

    private var screenHorizontalPadding: CGFloat {
        #if os(tvOS)
        80
        #else
        24
        #endif
    }

    public init(text: String, style: AppSettings.CaptionStylePreference = .default) {
        self.text = text
        self.style = style
    }

    public var body: some View {
        Text(text)
            // `captionCue(size:weight:)` token (UX-01): the size is the
            // @ScaledMetric base above scaled by the user's caption-size
            // setting, so a fixed Dynamic-Type role would break that setting.
            // Colors are on-media scrims (UX-01).
            .font(
                DesignTokens.Typography.captionCue(
                    size: fontSize, weight: style.highContrast ? .bold : .semibold)
            )
            .foregroundStyle(DesignTokens.Overlay.onMediaText)
            .multilineTextAlignment(.center)
            .padding(.horizontal, textHorizontalPadding)
            .padding(.vertical, textVerticalPadding)
            .background(DesignTokens.Overlay.mediaScrim(opacity: style.resolvedBackgroundOpacity))
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay {
                if style.highContrast {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(DesignTokens.Overlay.onMediaText(opacity: 0.85), lineWidth: 1.5)
                }
            }
            .shadow(
                color: DesignTokens.Overlay.mediaScrim(opacity: style.highContrast ? 1.0 : 0.4),
                radius: style.highContrast ? 3 : 2,
                x: 0,
                y: 1
            )
            .padding(.horizontal, screenHorizontalPadding)
            .accessibilityIdentifier(AccessibilityID.Player.captionCue)
    }
}
