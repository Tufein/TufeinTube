import AVFoundation
import Foundation
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - PlayerVideoFitGravityTests (W13/W14, AVPlayer half)
//
// Pure mapping behind `PlayerView+Lifecycle.playerContentView`: the
// persisted `VideoFitMode` drives the AVPlayer layer's `videoGravity`. W14:
// both modes map to aspect-fit (resizeAspect) so the video frame is never
// cropped (Fill's letterbox-ambient presentation is TOS-only); Fit and Fill
// stay distinct persistence/label values.

@Suite("PlayerVideoFitGravity (W13/W14)")
struct PlayerVideoFitGravityTests {

    @Test("Both modes show the full frame via resizeAspect (never crop)")
    func bothModesMapToResizeAspect() {
        for mode in AppSettings.VideoFitMode.allCases {
            #expect(mode.avGravity == .resizeAspect)
            #expect(mode.avGravity.rawValue == "AVLayerVideoGravityResizeAspect")
        }
        #expect(AppSettings.VideoFitMode.fill.avGravity != .resizeAspectFill)
    }

    @Test("Fit and Fill remain distinct persisted modes")
    func modesRemainDistinctValues() {
        #expect(AppSettings.VideoFitMode.fit != AppSettings.VideoFitMode.fill)
        #expect(AppSettings.VideoFitMode.fit.rawValue == "fit")
        #expect(AppSettings.VideoFitMode.fill.rawValue == "fill")
    }
}
