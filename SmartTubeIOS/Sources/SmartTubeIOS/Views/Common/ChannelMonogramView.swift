import SwiftUI

/// Ronde kanaal-monogram met gradient en glazen ring (fallback wanneer er
/// geen kanaalavatar beschikbaar is).
struct ChannelMonogramView: View {
    let name: String
    var size: CGFloat = 36

    var body: some View {
        let initial = String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased()
        let tint = Self.tint(for: name)
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [tint.opacity(0.85), tint.opacity(0.45)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Text(initial.isEmpty ? "▶" : initial)
                .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
    }

    static func tint(for name: String) -> Color {
        let palette: [Color] = [
            Color(red: 1.00, green: 0.16, blue: 0.28),
            Color(red: 0.20, green: 0.78, blue: 0.72),
            Color(red: 0.42, green: 0.48, blue: 0.98),
            Color(red: 0.96, green: 0.56, blue: 0.20),
            Color(red: 0.78, green: 0.34, blue: 0.92),
        ]
        return palette[(name.hashValue & Int.max) % palette.count]
    }
}
