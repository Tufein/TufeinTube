import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - ShortsLoopToggleTests (PL-08)
//
// The in-player loop button writes through to the persisted `settings.loopEnabled`
// value shared with Settings and `ShortsEndOfVideoDecision`. This locks in both the
// persistence round-trip and the resulting end-of-video decision flip.

@MainActor
@Suite("Shorts in-player loop toggle")
struct ShortsLoopToggleTests {

    @Test("toggling settings.loopEnabled persists and switches end-of-video decision")
    func togglePersistsAndDrivesDecision() throws {
        let suite = "ShortsLoopToggleTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)

        #expect(
            ShortsEndOfVideoDecision.decide(settings: store.settings, currentIndex: 0, count: 3)
                == .advance(to: 1)
        )

        // What the overlay's loop button does.
        store.settings.loopEnabled.toggle()
        #expect(store.settings.loopEnabled == true)

        let reloaded = SettingsStore(defaults: defaults)
        #expect(reloaded.settings.loopEnabled == true, "in-player loop toggle must persist with AppSettings")
        #expect(
            ShortsEndOfVideoDecision.decide(settings: reloaded.settings, currentIndex: 0, count: 3)
                == .replay
        )

        reloaded.settings.loopEnabled.toggle()
        #expect(reloaded.settings.loopEnabled == false)
        #expect(
            ShortsEndOfVideoDecision.decide(settings: reloaded.settings, currentIndex: 0, count: 3)
                == .advance(to: 1)
        )
    }
}
