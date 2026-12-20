import Foundation
import QuartzCore
import Testing

@testable import SmartTubeIOS
@testable import SmartTubeIOSCore

// MARK: - AVPlayerPinchZoomTests (W15, AVPlayer half)
//
// Pure mapping + state behaviour behind `PlayerView+Lifecycle`'s
// pinch/pan gestures: the CATransform3D builder applied to the
// persistent host layer, and `AVPlayerPinchZoomState` accumulation
// against the shared `PinchZoomPolicy` (SmartTubeIOSCore). No layer is
// rendered and no gesture runs — values only. Depends-on: the policy
// itself is defined by the pinch-tos W15 change (cherry-picked first).

@Suite("AVPlayerPinchZoom (W15)")
@MainActor
struct AVPlayerPinchZoomTests {

    private let viewport = CGSize(width: 400, height: 200)

    // MARK: Transform builder

    @Test("Identity at reset scale with zero offset")
    func identityAtResetScale() {
        let transform = AVPlayerPinchZoomTransform.make(
            scale: PinchZoomPolicy.resetScale, offset: .zero)
        #expect(CATransform3DEqualToTransform(transform, CATransform3DIdentity))
        #expect(
            CATransform3DEqualToTransform(
                AVPlayerPinchZoomTransform.make(scale: 1.0, offset: .zero), CATransform3DIdentity))
    }

    @Test("Scale lands on the diagonal, pan offset stays unscaled in parent space")
    func scaleAndOffsetComponents() {
        let transform = AVPlayerPinchZoomTransform.make(
            scale: 2.5, offset: CGPoint(x: 10, y: -20))
        #expect(transform.m11 == 2.5)
        #expect(transform.m22 == 2.5)
        #expect(transform.m41 == 10)
        #expect(transform.m42 == -20)
        #expect(transform.m44 == 1)
    }

    @Test("Non-finite scale falls back to identity")
    func nonFiniteScaleIsIdentity() {
        #expect(
            CATransform3DEqualToTransform(
                AVPlayerPinchZoomTransform.make(scale: .nan, offset: CGPoint(x: 5, y: 5)),
                CATransform3DIdentity))
        #expect(
            CATransform3DEqualToTransform(
                AVPlayerPinchZoomTransform.make(scale: .infinity, offset: .zero),
                CATransform3DIdentity))
    }

    // MARK: State defaults + reset

    @Test("Fresh state is unzoomed at the reset scale with identity transform")
    func freshStateIsUnzoomed() {
        let state = AVPlayerPinchZoomState()
        #expect(state.scale == PinchZoomPolicy.resetScale)
        #expect(state.offset == .zero)
        #expect(state.isZoomed == false)
        #expect(state.isPinching == false)
        #expect(CATransform3DEqualToTransform(state.transform, CATransform3DIdentity))
    }

    @Test("Reset returns to reset scale, zero offset, cleared flags")
    func resetRestoresIdentity() {
        let state = AVPlayerPinchZoomState()
        state.updatePinch(magnification: 2, viewportSize: viewport)
        state.pan(translation: CGPoint(x: 30, y: 10), viewportSize: viewport)
        state.reset()
        #expect(state.scale == PinchZoomPolicy.resetScale)
        #expect(state.offset == .zero)
        #expect(state.isPinching == false)
        #expect(CATransform3DEqualToTransform(state.transform, CATransform3DIdentity))
    }

    // MARK: Pinch accumulation + policy clamping

    @Test("Pinch magnification accumulates onto the pre-pinch scale")
    func pinchAccumulatesAcrossGestures() {
        let state = AVPlayerPinchZoomState()
        state.updatePinch(magnification: 2, viewportSize: viewport)
        state.endPinch()
        #expect(state.scale == 2)
        state.updatePinch(magnification: 1.5, viewportSize: viewport)
        state.endPinch()
        #expect(state.scale == 3)
        #expect(state.isZoomed)
    }

    @Test("Excess pinch clamps to the policy maximum")
    func pinchClampsToMaxScale() {
        let state = AVPlayerPinchZoomState()
        state.updatePinch(magnification: 100, viewportSize: viewport)
        #expect(state.scale == PinchZoomPolicy.maxScale)
    }

    @Test("Pinching back out to the reset scale clears the pan offset")
    func pinchOutToResetClearsOffset() {
        let state = AVPlayerPinchZoomState()
        state.updatePinch(magnification: 2, viewportSize: viewport)
        state.endPinch()
        state.pan(translation: CGPoint(x: 40, y: 20), viewportSize: viewport)
        state.endPan()
        #expect(state.offset != .zero)
        state.updatePinch(magnification: 0.5, viewportSize: viewport)
        state.endPinch()
        #expect(state.scale == PinchZoomPolicy.resetScale)
        #expect(state.offset == .zero)
        #expect(state.isZoomed == false)
    }

    @Test("Zoomed boundary follows the 1.001 threshold")
    func zoomedThreshold() {
        let state = AVPlayerPinchZoomState()
        state.scale = 1.0005
        #expect(state.isZoomed == false)
        state.scale = 1.002
        #expect(state.isZoomed == true)
    }

    // MARK: Pan

    @Test("Pan is a no-op while unzoomed")
    func panWhileUnzoomedIsNoOp() {
        let state = AVPlayerPinchZoomState()
        state.pan(translation: CGPoint(x: 80, y: 40), viewportSize: viewport)
        #expect(state.offset == .zero)
    }

    @Test("In-range pan follows the finger while zoomed")
    func panFollowsFingerWhileZoomed() {
        let state = AVPlayerPinchZoomState()
        state.updatePinch(magnification: 2, viewportSize: viewport)
        state.endPinch()
        state.pan(translation: CGPoint(x: 40, y: 20), viewportSize: viewport)
        #expect(state.offset == CGPoint(x: 40, y: 20))
        // Cumulative translation within one drag: still from drag start.
        state.pan(translation: CGPoint(x: 60, y: 30), viewportSize: viewport)
        #expect(state.offset == CGPoint(x: 60, y: 30))
        state.endPan()
    }

    @Test("Oversized pan never exceeds the centred zoom overflow")
    func panClampsToZoomedOverflow() {
        let state = AVPlayerPinchZoomState()
        state.updatePinch(magnification: 2, viewportSize: viewport)
        state.endPinch()
        state.pan(translation: CGPoint(x: 10_000, y: -10_000), viewportSize: viewport)
        let maxX = (viewport.width * 2 - viewport.width) / 2
        let maxY = (viewport.height * 2 - viewport.height) / 2
        #expect(abs(state.offset.x) <= maxX)
        #expect(abs(state.offset.y) <= maxY)
        #expect(state.offset.x != 0)
    }
}
