import Foundation
import Observation

// MARK: - ShortsMutePreferenceStore
//
// Persisted mute preference for the Shorts embed player (PL-08). Kept separate
// from AppSettings so the Shorts player can honor the user's last mute choice
// after the muted autoplay bootstrap without coupling it to the settings schema.
//
// Injectable `UserDefaults` lets tests use an isolated suite without touching
// `.standard`.

@MainActor
@Observable
public final class ShortsMutePreferenceStore {

    public static let shared = ShortsMutePreferenceStore()

    public static let defaultsKey = "com.smarttube.shortsMutePreference"

    private let defaults: UserDefaults

    public var isMuted: Bool {
        didSet {
            guard isMuted != oldValue else { return }
            defaults.set(isMuted, forKey: Self.defaultsKey)
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Self.defaultsKey) == nil {
            self.isMuted = false
        } else {
            self.isMuted = defaults.bool(forKey: Self.defaultsKey)
        }
    }

    public func setMuted(_ muted: Bool) {
        isMuted = muted
    }

    public func toggle() {
        isMuted.toggle()
    }
}
