import AVFoundation
import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - PlayerVideoFitGravityTests (W13, AVPlayer half)
//
// Pure mapping behind `PlayerView+Lifecycle.playerContentView`: the
// persisted `VideoFitMode` (SmartTubeIOSCore `AppSettings`, owned by the
// fill-tos change) drives the AVPlayer layer's `videoGravity` — `.fill`
// crops to fill the surface, `.fit` (default) letterboxes exactly as
// before. The live `onChange` application itself needs a mounted
// AVPlayerLayer, so it is covered by the layer representables'
// make/update paths rather than here.

@Suite("PlayerVideoFitGravity (W13)")
struct PlayerVideoFitGravityTests {

    @Test("Fill mode maps to resizeAspectFill")
    func fillMapsToResizeAspectFill() {
        #expect(AppSettings.VideoFitMode.fill.avGravity == .resizeAspectFill)
        #expect(AppSettings.VideoFitMode.fill.avGravity.rawValue == "AVLayerVideoGravityResizeAspectFill")
    }

    @Test("Fit mode maps to resizeAspect")
    func fitMapsToResizeAspect() {
        #expect(AppSettings.VideoFitMode.fit.avGravity == .resizeAspect)
        #expect(AppSettings.VideoFitMode.fit.avGravity.rawValue == "AVLayerVideoGravityResizeAspect")
    }

    @Test("Fill and fit map to distinct gravities")
    func modesMapToDistinctGravities() {
        #expect(AppSettings.VideoFitMode.fill.avGravity != AppSettings.VideoFitMode.fit.avGravity)
    }
}
