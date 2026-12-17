import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - ShortsMutePreferenceTests (PL-08)

@MainActor
@Suite("Shorts mute preference")
struct ShortsMutePreferenceTests {

    private func makeDefaults() throws -> (UserDefaults, String) {
        let suite = "ShortsMutePreferenceTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        return (defaults, suite)
    }

    @Test("defaults to unmuted and persists changes per UserDefaults suite")
    func persistsAcrossInstances() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShortsMutePreferenceStore(defaults: defaults)
        #expect(store.isMuted == false)

        store.setMuted(true)
        #expect(store.isMuted == true)
        let reloaded = ShortsMutePreferenceStore(defaults: defaults)
        #expect(reloaded.isMuted == true)

        reloaded.toggle()
        #expect(reloaded.isMuted == false)
        #expect(ShortsMutePreferenceStore(defaults: defaults).isMuted == false)
    }

    @Test("view model injects and persists the mute preference")
    func viewModelPersistsMute() throws {
        let (defaults, suite) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let muteStore = ShortsMutePreferenceStore(defaults: defaults)
        let vm = ShortsEmbedPlayerViewModel(api: InnerTubeAPI(), mutePreferenceStore: muteStore)
        #expect(vm.isMuted == false)

        vm.setMuted(true)
        #expect(vm.isMuted == true)
        #expect(muteStore.isMuted == true)
        #expect(ShortsMutePreferenceStore(defaults: defaults).isMuted == true)

        vm.toggleMuted()
        #expect(vm.isMuted == false)
    }

    @Test("Shorts stateDetectionJS honors the persisted muted flag after bootstrap")
    func jsHonorsMutePreference() {
        let js = ShortsEmbedJS.stateDetectionJS
        #expect(js.contains("__tufeinPrefersMuted"))
        #expect(js.contains("autoMuteHonored"))
        // Muted autoplay bootstrap must stay in place for autoplay policy.
        #expect(js.contains("video.muted = true"))
    }
}
