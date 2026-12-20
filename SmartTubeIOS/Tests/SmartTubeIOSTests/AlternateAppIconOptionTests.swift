#if os(iOS)
import Foundation
import Testing

@testable import SmartTubeIOS

// W16: Midnight is the built-in primary icon since 2.3.2. The option model
// maps Midnight → nil (no alternate), the former vivid-red primary → the
// `AppIcon` alternate, and Mono unchanged; persisted legacy names normalize
// onto the same model so existing selections keep working.

@Suite("Alternate app icon options (W16)")
struct AlternateAppIconOptionTests {

    @Test("Midnight is the default (nil alternate), Red and Mono are alternates")
    func optionIconNames() {
        #expect(AlternateAppIconOption.midnight.iconName == nil)
        #expect(AlternateAppIconOption.vividRed.iconName == "AppIcon")
        #expect(AlternateAppIconOption.mono.iconName == "AppIcon-Mono")
        #expect(AlternateAppIconOption.allCases == [.midnight, .vividRed, .mono])
    }

    @Test("Persisted Midnight selections normalize to the built-in default")
    func midnightSelectionsNormalizeToNil() {
        #expect(AlternateAppIconOption.normalizedIconName("AppIcon-Midnight") == nil)
        #expect(AlternateAppIconOption.normalizedIconName("AppIcon-Dark") == nil)
        #expect(AlternateAppIconOption.normalizedIconName(nil) == nil)
    }

    @Test("Other persisted names pass through (Light migrates to Mono)")
    func otherNamesPassThrough() {
        #expect(AlternateAppIconOption.normalizedIconName("AppIcon-Light") == "AppIcon-Mono")
        #expect(AlternateAppIconOption.normalizedIconName("AppIcon-Mono") == "AppIcon-Mono")
        #expect(AlternateAppIconOption.normalizedIconName("AppIcon") == "AppIcon")
    }
}
#endif
