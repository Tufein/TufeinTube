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

    private var baseFontSize: Double {
        #if os(tvOS)
        36
        #else
        17
        #endif
    }

    private var fontSize: CGFloat {
        CGFloat(style.fontSize(base: baseFontSize))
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
            // Intentionally not a Typography token: the size is user-configurable
            // (`style.fontSize(base:)`, scaled from a 17pt/36pt platform base), so
            // a fixed Dynamic-Type role would break the caption-size setting. A
            // `DesignTokens.Typography.captionCue(size:weight:)` token is the
            // follow-up (reported, UX-01). Colors are on-media scrims (UX-01).
            .font(.system(size: fontSize, weight: style.highContrast ? .bold : .semibold))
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
