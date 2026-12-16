import Foundation

#if os(iOS)
import LocalAuthentication
#endif

// MARK: - BiometricAuthService
//
// Thin wrapper around LocalAuthentication used by AppLockView and
// ParentalControlsSheet. Biometrics are best-effort: the PIN keypad is always
// available as the fallback on every platform.

@MainActor
public final class BiometricAuthService {
    public static let shared = BiometricAuthService()

    public enum BiometryKind: String, Sendable {
        case faceID
        case touchID
        case none
    }

    private init() {}

    public var biometryKind: BiometryKind {
        #if os(iOS)
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            return .none
        }
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        default: return .none
        }
        #else
        return .none
        #endif
    }

    public var isAvailable: Bool {
        biometryKind != .none
    }

    public var displayName: String {
        switch biometryKind {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .none: return "Biometrics"
        }
    }

    public var symbolName: String {
        switch biometryKind {
        case .touchID: return "touchid"
        case .faceID, .none: return "faceid"
        }
    }

    /// Presents the system biometric prompt. Returns `true` only when the user
    /// authenticates successfully; any failure or cancel returns `false` so the
    /// caller falls back to PIN entry.
    public func authenticate(reason: String) async -> Bool {
        #if os(iOS)
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            return false
        }
        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { success, _ in
                continuation.resume(returning: success)
            }
        }
        #else
        _ = reason
        return false
        #endif
    }
}
