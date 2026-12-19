import Foundation
import Testing

@testable import SmartTubeIOS

// MARK: - MiniPlayerPopupDragTests (W8)
//
// Pure clamp/snap coverage for dragging the fallback mini-player as a
// floating pop-up: the live candidate is clamped inside the host container
// (a few pt inside the safe edges, docked origin always allowed), and
// release snaps to the nearest corner. The full-width bar of the current
// host collapses to the docked x (it can never inset from both edges at
// once); a narrower bar gets true leading/trailing corners. Decisions live
// outside `#if os(iOS)` so these run on macOS package builds.

@Suite("MiniPlayer popup drag (W8)")
struct MiniPlayerPopupDragTests {

    /// Current-host shape: full-width bar docked at the bottom of a
    /// 400x800 container (docked origin (0, 730), bar 400x70), top inset
    /// 47 (status bar / Dynamic Island), bottom inset 0 (the container
    /// bottom is already the above-tab-bar host limit).
    private var fullWidthGeometry: MiniPlayerPopupGeometry {
        MiniPlayerPopupGeometry(
            containerMinX: 0, containerMinY: 0, containerMaxX: 400, containerMaxY: 800,
            barWidth: 400, barHeight: 70,
            dockedOriginX: 0, dockedOriginY: 730,
            safeInsetTop: 47, safeInsetLeading: 0, safeInsetBottom: 0, safeInsetTrailing: 0)
    }

    /// Same container with a 200pt-wide floating bar: true x range
    /// [0, 188] (12pt edge inset, extended to include the docked x = 0).
    private var floatingGeometry: MiniPlayerPopupGeometry {
        MiniPlayerPopupGeometry(
            containerMinX: 0, containerMinY: 0, containerMaxX: 400, containerMaxY: 800,
            barWidth: 200, barHeight: 70,
            dockedOriginX: 0, dockedOriginY: 730,
            safeInsetTop: 47, safeInsetLeading: 0, safeInsetBottom: 0, safeInsetTrailing: 0)
    }

    private var zeroGeometry: MiniPlayerPopupGeometry {
        MiniPlayerPopupGeometry(
            containerMinX: 0, containerMinY: 0, containerMaxX: 0, containerMaxY: 0,
            barWidth: 0, barHeight: 0,
            dockedOriginX: 0, dockedOriginY: 0,
            safeInsetTop: 0, safeInsetLeading: 0, safeInsetBottom: 0, safeInsetTrailing: 0)
    }

    @Test("Constants are pinned (12pt edge inset, 1.03 lift)")
    func constantsPinned() {
        #expect(MiniPlayerPopupDrag.edgeInset == 12)
        #expect(MiniPlayerPopupDrag.liftScale == 1.03)
    }

    @Test("Lift applies only while dragging without Reduce Motion")
    func liftScaleDecision() {
        #expect(MiniPlayerPopupDrag.liftScale(isDragging: true, reduceMotion: false) == 1.03)
        #expect(MiniPlayerPopupDrag.liftScale(isDragging: true, reduceMotion: true) == 1)
        #expect(MiniPlayerPopupDrag.liftScale(isDragging: false, reduceMotion: false) == 1)
        #expect(MiniPlayerPopupDrag.liftScale(isDragging: false, reduceMotion: true) == 1)
    }

    @Test("Zero translation at the dock stays at the dock (no jump on drag start)")
    func zeroTranslationStaysDocked() {
        let offset = MiniPlayerPopupDrag.clampedCandidateOffset(
            dockOffset: .zero, translationX: 0, translationY: 0, geometry: fullWidthGeometry)
        #expect(offset == .zero)
    }

    @Test("Candidate clamps to the safe edges plus the edge inset")
    func clampedToContainerEdges() {
        // Floating bar: x in [0, 188], y in [59 (= 47 + 12), 730 (docked)].
        let topLeading = MiniPlayerPopupDrag.clampedCandidateOffset(
            dockOffset: .zero, translationX: -1000, translationY: -1000, geometry: floatingGeometry)
        #expect(topLeading == MiniPlayerPopupOffset(x: 0, y: -671))

        let bottomTrailing = MiniPlayerPopupDrag.clampedCandidateOffset(
            dockOffset: .zero, translationX: 1000, translationY: 1000, geometry: floatingGeometry)
        #expect(bottomTrailing == MiniPlayerPopupOffset(x: 188, y: 0))

        // Inside the range the translation passes through untouched.
        let inside = MiniPlayerPopupDrag.clampedCandidateOffset(
            dockOffset: .zero, translationX: 50, translationY: -100, geometry: floatingGeometry)
        #expect(inside == MiniPlayerPopupOffset(x: 50, y: -100))
    }

    @Test("Clamping is relative to the current dock offset")
    func clampedFromDockedCorner() {
        // Docked top-trailing (188, -671); a large downward drag re-clamps
        // against the bottom edge, back at the docked y and trailing x.
        let offset = MiniPlayerPopupDrag.clampedCandidateOffset(
            dockOffset: MiniPlayerPopupOffset(x: 188, y: -671),
            translationX: 100, translationY: 1000, geometry: floatingGeometry)
        #expect(offset == MiniPlayerPopupOffset(x: 188, y: 0))
    }

    @Test("Full-width bar collapses to the docked x instead of clipping an edge")
    func fullWidthHorizontalCollapse() {
        let offset = MiniPlayerPopupDrag.clampedCandidateOffset(
            dockOffset: .zero, translationX: 300, translationY: -100, geometry: fullWidthGeometry)
        #expect(offset == MiniPlayerPopupOffset(x: 0, y: -100))
    }

    @Test("Container shorter than the bar keeps the bar at the docked y")
    func containerShorterThanBar() {
        var geometry = floatingGeometry
        geometry.containerMaxY = 50
        geometry.dockedOriginY = -20
        geometry.safeInsetTop = 0
        let offset = MiniPlayerPopupDrag.clampedCandidateOffset(
            dockOffset: .zero, translationX: 0, translationY: 500, geometry: geometry)
        #expect(offset.y == 0)
    }

    @Test("Unusable geometry and non-finite input keep the dock offset")
    func unusableGeometryKeepsDock() {
        let dock = MiniPlayerPopupOffset(x: 5, y: 6)
        #expect(
            MiniPlayerPopupDrag.clampedCandidateOffset(
                dockOffset: dock, translationX: 100, translationY: 100, geometry: zeroGeometry) == dock)
        #expect(
            MiniPlayerPopupDrag.clampedCandidateOffset(
                dockOffset: dock, translationX: .nan, translationY: 0, geometry: floatingGeometry) == dock)
        #expect(
            MiniPlayerPopupDrag.snappedOffset(candidateOffset: dock, geometry: zeroGeometry)
                == MiniPlayerPopupSnap(offset: .zero, corner: .bottomLeading))
    }

    @Test("Negative / non-finite safe insets are sanitized to zero")
    func insetsSanitized() {
        var geometry = floatingGeometry
        geometry.safeInsetTop = .nan
        let offset = MiniPlayerPopupDrag.clampedCandidateOffset(
            dockOffset: .zero, translationX: 0, translationY: -1000, geometry: geometry)
        // Top edge is then just the 12pt edge inset: 12 - 730 = -718.
        #expect(offset.y == -718)
    }

    @Test("Release snaps to the nearest corner (floating bar)")
    func snapsToNearestCorner() {
        #expect(
            MiniPlayerPopupDrag.snappedOffset(
                candidateOffset: .zero, geometry: floatingGeometry)
                == MiniPlayerPopupSnap(offset: .zero, corner: .bottomLeading))
        #expect(
            MiniPlayerPopupDrag.snappedOffset(
                candidateOffset: MiniPlayerPopupOffset(x: 188, y: -671), geometry: floatingGeometry)
                == MiniPlayerPopupSnap(offset: MiniPlayerPopupOffset(x: 188, y: -671), corner: .topTrailing))
        #expect(
            MiniPlayerPopupDrag.snappedOffset(
                candidateOffset: MiniPlayerPopupOffset(x: 180, y: -660), geometry: floatingGeometry)
                == MiniPlayerPopupSnap(offset: MiniPlayerPopupOffset(x: 188, y: -671), corner: .topTrailing))
        #expect(
            MiniPlayerPopupDrag.snappedOffset(
                candidateOffset: MiniPlayerPopupOffset(x: 10, y: -20), geometry: floatingGeometry)
                == MiniPlayerPopupSnap(offset: .zero, corner: .bottomLeading))
    }

    @Test("Exact midpoints tie-break to leading / top")
    func snapMidpointTieBreak() {
        // Floating x range [0, 188] mid is 94; candidate origin x = 94.
        let snap = MiniPlayerPopupDrag.snappedOffset(
            candidateOffset: MiniPlayerPopupOffset(x: 94, y: 0), geometry: floatingGeometry)
        #expect(snap.corner == .bottomLeading)
        #expect(snap.offset.x == 0)
    }

    @Test("Full-width bar snaps vertically, x stays at the dock")
    func fullWidthSnap() {
        let snap = MiniPlayerPopupDrag.snappedOffset(
            candidateOffset: MiniPlayerPopupOffset(x: 0, y: -671), geometry: fullWidthGeometry)
        #expect(snap == MiniPlayerPopupSnap(offset: MiniPlayerPopupOffset(x: 0, y: -671), corner: .topLeading))
    }

    @Test("Dock + translation convenience clamps then snaps")
    func snapFromTranslation() {
        // Diagonal drag up-left: candidate clamps to x = 0, then the
        // nearest corner to origin (0, 80) is top-leading.
        let snap = MiniPlayerPopupDrag.snappedOffset(
            dockOffset: .zero, translationX: -300, translationY: -650, geometry: floatingGeometry)
        #expect(snap == MiniPlayerPopupSnap(offset: MiniPlayerPopupOffset(x: 0, y: -671), corner: .topLeading))
    }
}
