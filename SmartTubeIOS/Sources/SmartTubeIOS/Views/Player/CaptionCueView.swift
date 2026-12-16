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
            .font(.system(size: fontSize, weight: style.highContrast ? .bold : .semibold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, textHorizontalPadding)
            .padding(.vertical, textVerticalPadding)
            .background(Color.black.opacity(style.resolvedBackgroundOpacity))
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay {
                if style.highContrast {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(Color.white.opacity(0.85), lineWidth: 1.5)
                }
            }
            .shadow(
                color: .black.opacity(style.highContrast ? 1.0 : 0.4),
                radius: style.highContrast ? 3 : 2,
                x: 0,
                y: 1
            )
            .padding(.horizontal, screenHorizontalPadding)
            .accessibilityIdentifier("player.captionCue")
    }
}
