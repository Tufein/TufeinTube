import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - CaptionStyleTests (PL-04)

@Suite("CaptionStylePreference (PL-04)")
struct CaptionStyleTests {

    @Test("Default style matches the original cue appearance")
    func defaults() {
        let style = AppSettings.CaptionStylePreference.default
        #expect(style.size == .medium)
        #expect(style.backgroundOpacity == 0.78)
        #expect(style.highContrast == false)
        #expect(style.clampedBackgroundOpacity == 0.78)
        #expect(style.fontScale == 1.0)
        #expect(style.fontSize(base: 17) == 17)
        #expect(style.resolvedBackgroundOpacity == 0.78)
    }

    @Test("Background opacity clamps to 0...1")
    func clampOpacity() {
        var style = AppSettings.CaptionStylePreference()
        style.backgroundOpacity = 2.0
        #expect(style.clampedBackgroundOpacity == 1.0)
        style.backgroundOpacity = -0.5
        #expect(style.clampedBackgroundOpacity == 0.0)
        style.backgroundOpacity = 0.5
        #expect(style.clampedBackgroundOpacity == 0.5)
    }

    @Test("Caption size scales font size monotonically")
    func sizeScale() {
        let small = AppSettings.CaptionStylePreference(size: .small)
        let medium = AppSettings.CaptionStylePreference(size: .medium)
        let large = AppSettings.CaptionStylePreference(size: .large)
        #expect(small.fontSize(base: 20) < medium.fontSize(base: 20))
        #expect(medium.fontSize(base: 20) < large.fontSize(base: 20))
        #expect(large.fontSize(base: 20) == 25)
    }

    @Test("High contrast raises the minimum scrim opacity")
    func highContrast() {
        let lowContrast = AppSettings.CaptionStylePreference(backgroundOpacity: 0.2, highContrast: false)
        let highContrast = AppSettings.CaptionStylePreference(backgroundOpacity: 0.2, highContrast: true)
        #expect(lowContrast.resolvedBackgroundOpacity == 0.2)
        #expect(highContrast.resolvedBackgroundOpacity == 0.92)
        let opaque = AppSettings.CaptionStylePreference(backgroundOpacity: 0.99, highContrast: true)
        #expect(opaque.resolvedBackgroundOpacity == 0.99)
    }

    @Test("Display summary formats size, opacity percentage and contrast")
    func displaySummary() {
        let style = AppSettings.CaptionStylePreference(size: .large, backgroundOpacity: 0.8, highContrast: true)
        #expect(style.displaySummary == "Large · 80% · High contrast")
        let standard = AppSettings.CaptionStylePreference(size: .small, backgroundOpacity: 0.456, highContrast: false)
        #expect(standard.displaySummary == "Small · 46% · Standard contrast")
    }
}
