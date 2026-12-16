import SmartTubeIOSCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

// MARK: - GestureAdjustmentHUD (#19)
//
// Transient icon + fill-bar shown while the user drags to adjust brightness
// (left edge) or volume (right edge) — same visual language as iOS Control
// Center's own brightness/volume sliders. Also renders double-tap seek and
// hold-for-speed feedback according to the user's `gestureHUDStyle`.
//
// Not #if os(iOS)-gated: nothing here is iOS-specific (only its call sites in
// TOSPlayerView.swift / PlayerView+Lifecycle.swift are), and keeping it
// cross-platform lets `adjustedValue`'s pure math run under `swift test`.

/// Which outer strip a vertical drag began in (#148). Only the outer edges of the
/// screen adjust brightness/volume, so a stray vertical drag in the middle of the
/// video doesn't.
enum GestureEdgeZone: Equatable {
    case left  // brightness
    case right  // volume

    /// `nil` when `startX` is in the middle region (or `viewWidth` is unusable).
    static func zone(
        forStartX startX: CGFloat,
        viewWidth: CGFloat,
        edgeFraction: CGFloat = CGFloat(GesturePolicy.defaultEdgeZoneFraction)
    ) -> GestureEdgeZone? {
        guard viewWidth > 0 else { return nil }
        let policy = GesturePolicy(edgeZoneFraction: Double(edgeFraction))
        switch policy.edgeSide(forStartX: Double(startX), viewWidth: Double(viewWidth)) {
        case .left: return .left
        case .right: return .right
        case nil: return nil
        }
    }
}

struct GestureAdjustmentInfo: Equatable {
    enum Kind: Equatable {
        case brightness
        case volume
        case seekBack
        case seekForward
        case speed
    }

    let kind: Kind
    let value: Float  // 0...1
    var label: String?

    init(kind: Kind, value: Float, label: String? = nil) {
        self.kind = kind
        self.value = value
        self.label = label
    }

    /// Pure function so the drag math (dragging up increases the value, clamped to
    /// 0...1, relative to wherever the value started) can be unit-tested without a
    /// live UIScreen/AVAudioSession or an actual gesture recognizer (#19).
    static func adjustedValue(
        start: Float,
        translationY: CGFloat,
        viewHeight: CGFloat,
        sensitivityMultiplier: Double = 1.0
    ) -> Float {
        guard viewHeight > 0 else { return start }
        let delta = Float(-translationY / viewHeight) * Float(sensitivityMultiplier)
        return min(1, max(0, start + delta))
    }

    static func seek(label: String, forward: Bool) -> GestureAdjustmentInfo {
        GestureAdjustmentInfo(kind: forward ? .seekForward : .seekBack, value: forward ? 1 : 0, label: label)
    }

    static func speed(rate: Double) -> GestureAdjustmentInfo {
        GestureAdjustmentInfo(
            kind: .speed,
            value: 1,
            label: PlaybackSpeedFormatter.shortLabel(for: rate)
        )
    }

    var systemImage: String {
        switch kind {
        case .brightness:
            return value < 0.3 ? "sun.min.fill" : "sun.max.fill"
        case .volume:
            return value == 0 ? "speaker.slash.fill" : value < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.2.fill"
        case .seekBack:
            return "gobackward"
        case .seekForward:
            return "goforward"
        case .speed:
            return "forward.fill"
        }
    }

    var accessibilityIdentifier: String {
        switch kind {
        case .brightness: return "tosPlayer.brightnessHUD"
        case .volume: return "tosPlayer.volumeHUD"
        case .seekBack, .seekForward: return "tosPlayer.seekHUD"
        case .speed: return "tosPlayer.speedHUD"
        }
    }

    var accessibilityText: String {
        switch kind {
        case .brightness: return "Brightness \(Int(value * 100)) percent"
        case .volume: return "Volume \(Int(value * 100)) percent"
        case .seekBack, .seekForward: return label ?? "Seek"
        case .speed: return "Speed \(label ?? "")"
        }
    }
}

/// Gated haptic helper mapped from `AppSettings.HapticsStrength`. No-op on
/// platforms without UIKit and when haptics are disabled.
@MainActor
enum GestureHaptics {
    static func impact(for policy: GesturePolicy) {
        #if os(iOS)
        guard let intensity = policy.hapticIntensity else { return }
        let style: UIImpactFeedbackGenerator.FeedbackStyle
        switch policy.hapticsStrength {
        case .off: return
        case .light: style = .light
        case .medium: style = .medium
        case .heavy: style = .heavy
        }
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.prepare()
        generator.impactOccurred(intensity: CGFloat(intensity))
        #endif
    }
}

struct GestureAdjustmentHUD: View {
    let info: GestureAdjustmentInfo
    var style: AppSettings.GestureHUDStyle = .full

    var body: some View {
        Group {
            switch style {
            case .off:
                EmptyView()
            case .compact:
                compactBody
            case .full:
                fullBody
            }
        }
        .accessibilityIdentifier(info.accessibilityIdentifier)
        .accessibilityLabel(info.accessibilityText)
    }

    @ViewBuilder private var fullBody: some View {
        VStack(spacing: 10) {
            Image(systemName: info.systemImage)
                .font(.system(size: 22, weight: .semibold))
            if info.kind == .brightness || info.kind == .volume {
                GeometryReader { geo in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(.white.opacity(0.25))
                        .overlay(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(.white)
                                .frame(height: geo.size.height * CGFloat(info.value))
                        }
                }
                .frame(width: 6)
            } else if let label = info.label {
                Text(label)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(.white)
        .padding(.vertical, 16)
        .padding(.horizontal, 12)
        .frame(minWidth: 56, minHeight: 140)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder private var compactBody: some View {
        HStack(spacing: 6) {
            Image(systemName: info.systemImage)
                .font(.system(size: 14, weight: .semibold))
            if let label = info.label {
                Text(label)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .lineLimit(1)
            } else if info.kind == .brightness || info.kind == .volume {
                Text("\(Int(info.value * 100))%")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.black.opacity(0.65), in: Capsule())
    }
}
