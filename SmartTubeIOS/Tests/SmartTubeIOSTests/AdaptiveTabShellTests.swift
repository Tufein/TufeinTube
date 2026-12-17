import Foundation
import Testing

@testable import SmartTubeIOS

// MARK: - UX-07 adaptive tab shell (sidebarAdaptable + keyboard shortcuts)

@Suite("Adaptive tab shell keyboard shortcuts")
struct AdaptiveTabShellShortcutTests {

    @Test("Tab shortcut keys are ⌘1–⌘4 in tab order")
    func tabShortcutKeysInOrder() {
        #expect(AppSection.allCases.map(\.tabShortcutKey) == ["1", "2", "3", "4"])
        #expect(AppSection.home.tabShortcutKey == "1")
        #expect(AppSection.search.tabShortcutKey == "2")
        #expect(AppSection.library.tabShortcutKey == "3")
        #expect(AppSection.settings.tabShortcutKey == "4")
    }

    @Test("Shortcut key resolves back to its section")
    func sectionForShortcutKey() {
        #expect(AppSection.section(forTabShortcutKey: "1") == .home)
        #expect(AppSection.section(forTabShortcutKey: "2") == .search)
        #expect(AppSection.section(forTabShortcutKey: "3") == .library)
        #expect(AppSection.section(forTabShortcutKey: "4") == .settings)
    }

    @Test("Non-tab shortcut keys resolve to no section")
    func unknownShortcutKeys() {
        // "f" is the ⌘F search shortcut, not a tab shortcut; digits outside
        // 1–4 and letters must never switch tabs.
        for key: Character in ["0", "5", "f", "a", " "] {
            #expect(AppSection.section(forTabShortcutKey: key) == nil)
        }
    }

    @Test("Every section round-trips through its shortcut key", arguments: AppSection.allCases)
    func roundTrip(section: AppSection) {
        #expect(AppSection.section(forTabShortcutKey: section.tabShortcutKey) == section)
    }
}

@Suite("Adaptive tab shell mini-player inset")
struct AdaptiveTabShellInsetTests {

    @Test("Compact width keeps the captured tab-bar inset (iPhone unchanged)")
    func compactKeepsCapturedInset() {
        #expect(
            MainTabView.resolvedMiniPlayerBottomInset(
                captured: 83, isRegularWidth: false, sidebarAdaptableAvailable: true) == 83)
        #expect(
            MainTabView.resolvedMiniPlayerBottomInset(
                captured: 49, isRegularWidth: false, sidebarAdaptableAvailable: false) == 49)
    }

    @Test("Regular width without sidebarAdaptable keeps the iPad tab-bar inset (iOS 17 fallback)")
    func regularWithoutSidebarKeepsCapturedInset() {
        #expect(
            MainTabView.resolvedMiniPlayerBottomInset(
                captured: 83, isRegularWidth: true, sidebarAdaptableAvailable: false) == 83)
    }

    @Test("Sidebar mode caps a stale tab-bar inset to the home-indicator maximum")
    func sidebarCapsPhantomInset() {
        #expect(
            MainTabView.resolvedMiniPlayerBottomInset(
                captured: 83, isRegularWidth: true, sidebarAdaptableAvailable: true)
                == MainTabView.maximumSidebarBottomInset)
    }

    @Test("Sidebar mode keeps a genuine small home-indicator inset")
    func sidebarKeepsSmallInset() {
        #expect(
            MainTabView.resolvedMiniPlayerBottomInset(
                captured: 20, isRegularWidth: true, sidebarAdaptableAvailable: true) == 20)
        #expect(
            MainTabView.resolvedMiniPlayerBottomInset(
                captured: 0, isRegularWidth: true, sidebarAdaptableAvailable: true) == 0)
    }

    @Test("Sidebar mode never reports a negative inset")
    func sidebarClampsNegativeInset() {
        #expect(
            MainTabView.resolvedMiniPlayerBottomInset(
                captured: -10, isRegularWidth: true, sidebarAdaptableAvailable: true) == 0)
    }
}
