import SwiftUI

/// Pure splash-timing decisions (ENG-04 startup fluidity), kept outside the
/// iOS-only view so they are unit-testable on any platform.
enum TufeinSplashTiming {
    /// Reduce Motion: present the final frame and finish immediately — no
    /// artificial minimum display time beyond the (skipped) animation.
    static let reducedMotionDelayNanoseconds: UInt64 = 0

    /// Full motion: finish when the longest finite intro animation ends.
    /// The satellite's 1.15 s ease-in-out is the longest timeline entry
    /// (the shimmer ends at 0.28 s delay + 0.65 s duration = 0.93 s, and
    /// the springs settle earlier); the infinitely pulsing glow is simply
    /// cut off by finishing. Replaces the previous fixed 1.55 s linger.
    static let animationFinishDelayNanoseconds: UInt64 = 1_150_000_000

    static func finishDelayNanoseconds(reduceMotion: Bool) -> UInt64 {
        reduceMotion ? reducedMotionDelayNanoseconds : animationFinishDelayNanoseconds
    }
}

#if os(iOS)
// MARK: - TufeinAnimatedSplashView

/// Meerfasige geanimeerde splashscreen:
/// 1. Ademende ambient rood/mint nevel-gloed + donkere ruimte-achtergrond
/// 2. Mintkleurige orbit-ring tekent zichzelf rondom de capsule terwijl de satelliet draait
/// 3. Rode YouTube-play-capsule veert op met glanzende lichtflits (shimmer) en fonkelende sterren
/// 4. "TufeinTube" + Liquid Glass "AD-FREE · SPONSORBLOCK" pil schuiven vloeiend omhoog
struct TufeinAnimatedSplashView: View {
    let background: Color
    let onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var cardScale: CGFloat = 0.52
    @State private var cardRotation: Double = -12
    @State private var playIconScale: CGFloat = 0.2
    @State private var orbitTrim: CGFloat = 0.0
    @State private var satelliteAngle: Double = -35
    @State private var glowPulse = false
    @State private var shimmerOffset: CGFloat = -160
    @State private var starsScale: CGFloat = 0.01
    @State private var starsRotation: Double = -45
    @State private var textOpacity: Double = 0
    @State private var textOffset: CGFloat = 18

    private let mint = Color(red: 0.369, green: 0.918, blue: 0.831)
    private let ytRed = Color(red: 1.0, green: 0.0, blue: 0.2)
    private let gold = Color(red: 1.0, green: 0.82, blue: 0.40)

    var body: some View {
        ZStack {
            background.ignoresSafeArea()

            // Ambient Liquid Glass aurora glows
            ZStack {
                Circle()
                    .fill(ytRed.opacity(glowPulse ? 0.28 : 0.14))
                    .frame(width: 260, height: 260)
                    .offset(x: -30, y: -50)
                    .blur(radius: 50)

                Circle()
                    .fill(mint.opacity(glowPulse ? 0.26 : 0.12))
                    .frame(width: 240, height: 240)
                    .offset(x: 45, y: -15)
                    .blur(radius: 48)
            }

            VStack(spacing: DesignTokens.Spacing.xl) {
                ZStack {
                    // Diepe cirkelbasis achter het logo
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color(red: 0.09, green: 0.18, blue: 0.26),
                                    Color(red: 0.05, green: 0.10, blue: 0.16).opacity(0.4),
                                ],
                                center: .center,
                                startRadius: 10,
                                endRadius: 85
                            )
                        )
                        .frame(width: 156, height: 156)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                        )
                        .scaleEffect(cardScale * 0.96)

                    // Geanimeerde mintkleurige orbit-ring (achter/om de play-capsule)
                    Ellipse()
                        .trim(from: 0, to: orbitTrim)
                        .stroke(
                            LinearGradient(
                                colors: [mint.opacity(0.25), mint, Color.white.opacity(0.9), mint],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            style: StrokeStyle(lineWidth: 4.2, lineCap: .round)
                        )
                        .frame(width: 196, height: 74)
                        .rotationEffect(.degrees(-18))
                        .shadow(color: mint.opacity(0.55), radius: 10)

                    // Rode YouTube Play-capsule met Liquid Glass rand en shimmer
                    ZStack {
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.xLarge, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 1.0, green: 0.08, blue: 0.26),
                                        ytRed,
                                        Color(red: 0.80, green: 0.0, blue: 0.15),
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 146, height: 100)
                            .overlay {
                                // Diagonale licht-shimmer over de glazen play-knop
                                Rectangle()
                                    .fill(
                                        LinearGradient(
                                            colors: [
                                                .clear,
                                                .white.opacity(0.32),
                                                .clear,
                                            ],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .frame(width: 54, height: 160)
                                    .rotationEffect(.degrees(24))
                                    .offset(x: shimmerOffset)
                            }
                            .clipShape(
                                RoundedRectangle(cornerRadius: DesignTokens.Radius.xLarge, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: DesignTokens.Radius.xLarge, style: .continuous)
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: [
                                                .white.opacity(0.42),
                                                .white.opacity(0.10),
                                                mint.opacity(0.35),
                                            ],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        ),
                                        lineWidth: 1.5
                                    )
                            )
                            .shadow(color: ytRed.opacity(0.52), radius: 22, x: 0, y: 10)

                        // Witte Play-driehoek
                        Image(systemName: "play.fill")
                            .font(.system(size: 42, weight: .bold))
                            .foregroundStyle(.white)
                            .offset(x: 3)
                            .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
                            .scaleEffect(playIconScale)
                    }
                    .scaleEffect(cardScale)
                    .rotationEffect(.degrees(cardRotation))

                    // Draaiende mint-satelliet op de orbit-baan
                    Circle()
                        .fill(mint)
                        .frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.75), lineWidth: 1.5))
                        .shadow(color: mint, radius: 8)
                        .offset(
                            x: 98 * cos(satelliteAngle * .pi / 180),
                            y: 37 * sin(satelliteAngle * .pi / 180)
                        )
                        .rotationEffect(.degrees(-18))
                        .opacity(Double(orbitTrim))

                    // Fonkelende sterretjes
                    Image(systemName: "sparkle")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(gold)
                        .shadow(color: gold.opacity(0.7), radius: 8)
                        .offset(x: -74, y: -64)
                        .scaleEffect(starsScale)
                        .rotationEffect(.degrees(starsRotation))

                    Image(systemName: "sparkle")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color(red: 1.0, green: 0.61, blue: 0.68))
                        .offset(x: 72, y: 58)
                        .scaleEffect(starsScale)
                        .rotationEffect(.degrees(-starsRotation))
                }

                // Titel + Liquid Glass SponsorBlock badge
                VStack(spacing: 10) {
                    Text("TufeinTube")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .tracking(0.4)

                    HStack(spacing: 6) {
                        Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(mint)
                        Text("LIQUID GLASS · AD-FREE · SPONSORBLOCK")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .tracking(0.8)
                            .foregroundStyle(.white.opacity(0.88))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [mint.opacity(0.55), Color.white.opacity(0.15)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    )
                }
                .opacity(textOpacity)
                .offset(y: textOffset)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            onFinish()
        }
        .task {
            if reduceMotion {
                // Respect Reduce Motion fully: jump straight to the final
                // frame (no animation, no repeat-forever pulse is started)
                // and finish immediately — no lingering display time.
                cardScale = 1.0
                cardRotation = 0
                playIconScale = 1.0
                orbitTrim = 1.0
                satelliteAngle = 25
                starsScale = 1.0
                starsRotation = 0
                shimmerOffset = 160
                textOpacity = 1.0
                textOffset = 0
                onFinish()
                return
            }
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) {
                glowPulse = true
            }
            withAnimation(DesignTokens.Motion.spring) {
                cardScale = 1.0
                cardRotation = 0
            }
            withAnimation(.spring(response: 0.52, dampingFraction: 0.62).delay(0.10)) {
                playIconScale = 1.0
            }
            withAnimation(.easeOut(duration: 0.72).delay(0.08)) {
                orbitTrim = 1.0
            }
            withAnimation(.easeInOut(duration: 1.15)) {
                satelliteAngle = 25
            }
            withAnimation(.spring(response: 0.50, dampingFraction: 0.60).delay(0.22)) {
                starsScale = 1.0
                starsRotation = 0
            }
            withAnimation(.easeInOut(duration: 0.65).delay(0.28)) {
                shimmerOffset = 160
            }
            withAnimation(.easeOut(duration: 0.45).delay(0.18)) {
                textOpacity = 1.0
                textOffset = 0
            }
            try? await Task.sleep(
                nanoseconds: TufeinSplashTiming.animationFinishDelayNanoseconds)
            // A tap-to-skip cancels this task; never finish twice.
            guard !Task.isCancelled else { return }
            onFinish()
        }
    }
}

#endif
