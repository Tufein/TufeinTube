import SwiftUI

// MARK: - PINKeypadView (#126)
//
// Reusable 4-digit PIN entry: dot progress indicator + on-screen numeric keypad.
// Used by SettingsPINLockView, AppLockView and ParentalControlsSheet — built as
// on-screen buttons rather than a TextField/keyboard so behavior is identical on
// iOS, macOS and tvOS (a tvOS on-screen keyboard for a numeric PIN is a poor,
// slow experience with the focus engine; this reads like every other PIN pad).

struct PINKeypadView: View {
    @Environment(\.appTheme) private var theme

    let title: String
    let subtitle: String?
    let errorMessage: String?
    /// Fired once exactly `pinLength` digits have been entered. The caller is
    /// responsible for clearing the pad if the PIN was wrong (via errorMessage change).
    let onSubmit: (String) -> Void

    private let pinLength = 4

    @State private var digits: [Int] = []

    init(
        title: String,
        subtitle: String? = nil,
        errorMessage: String? = nil,
        onSubmit: @escaping (String) -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.errorMessage = errorMessage
        self.onSubmit = onSubmit
    }

    var body: some View {
        VStack(spacing: DesignTokens.Spacing.xl) {
            VStack(spacing: DesignTokens.Spacing.sm) {
                Text(title)
                    .font(DesignTokens.Typography.screenTitle)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(DesignTokens.Typography.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                if let errorMessage {
                    Text(errorMessage)
                        .font(DesignTokens.Typography.subheadline)
                        .foregroundStyle(theme.error)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier(AccessibilityID.PINKeypad.errorMessage)
                }
            }

            HStack(spacing: DesignTokens.Spacing.lg) {
                ForEach(0..<pinLength, id: \.self) { index in
                    Circle()
                        .strokeBorder(.secondary, lineWidth: 1.5)
                        .background(Circle().fill(index < digits.count ? Color.primary : .clear))
                        .frame(width: 16, height: 16)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("PIN entry")
            .accessibilityValue("\(digits.count) of \(pinLength) digits entered")
            .accessibilityIdentifier(AccessibilityID.PINKeypad.dots)

            keypad
        }
        .padding()
        .onChange(of: errorMessage) { _, newValue in
            if newValue != nil { digits.removeAll() }
        }
    }

    private var keypad: some View {
        let rows: [[Int?]] = [
            [1, 2, 3],
            [4, 5, 6],
            [7, 8, 9],
            [nil, 0, -1],  // -1 == delete
        ]
        return VStack(spacing: DesignTokens.Spacing.lg) {
            ForEach(rows.indices, id: \.self) { rowIndex in
                HStack(spacing: DesignTokens.Spacing.lg) {
                    ForEach(rows[rowIndex].indices, id: \.self) { colIndex in
                        keyButton(for: rows[rowIndex][colIndex])
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func keyButton(for value: Int?) -> some View {
        switch value {
        case nil:
            Color.clear.frame(width: 64, height: 64)
                .accessibilityHidden(true)
        case -1:
            Button {
                guard !digits.isEmpty else { return }
                digits.removeLast()
            } label: {
                Image(systemName: "delete.left")
                    .font(DesignTokens.Typography.channelTitle)
                    .frame(width: 64, height: 64)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Delete digit")
            .accessibilityIdentifier(AccessibilityID.PINKeypad.delete)
        case .some(let digit):
            Button {
                appendDigit(digit)
            } label: {
                Text("\(digit)")
                    .font(DesignTokens.Typography.channelTitle)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(width: 64, height: 64)
                    .background(Circle().fill(DesignTokens.Surface.fill(opacity: 0.15)))
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Digit \(digit)")
            .accessibilityIdentifier(AccessibilityID.PINKeypad.digit(digit))
        }
    }

    private func appendDigit(_ digit: Int) {
        guard digits.count < pinLength else { return }
        digits.append(digit)
        if digits.count == pinLength {
            let pin = digits.map(String.init).joined()
            onSubmit(pin)
        }
    }
}
