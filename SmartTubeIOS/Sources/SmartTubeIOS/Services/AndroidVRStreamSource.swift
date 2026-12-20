import Foundation
import SmartTubeIOSCore
import os

private let playerLog = CrashlyticsLogger(category: "Player")

// MARK: - AndroidVRStreamSource (WS4 step 4)
//
// Extraction of the AndroidVR attempt from `PlaybackViewModel+Fallback.swift`
// (`racePathC`), zero behavior change: same attempt (AndroidVR fetch →
// `tryAllStreams(..., label: "AndroidVR/race", skipMuxed: true)`), same log
// lines (same `CrashlyticsLogger(category: "Player")` destination and
// messages), same result. This is the `racePathC` → `AndroidVRStreamSource`
// mapping documented in `StreamSource.swift` (label `"AndroidVR/race"`).
//
// `attempt(video:)` is the former `racePathC` body verbatim; each touch is
// replaced by the injected dependency noted below. `racePathC` in Fallback
// now delegates here — its observable behavior is unchanged.
//
// Platform gating, preserved exactly: the former `racePathC` had no platform
// guard of its own, so this file has none either (deliberately no
// `#if canImport(WebKit)` wrapper and no `#if os(tvOS)` early-return inside
// the source). The tvOS gate stays where it was — at the `exhaustiveRetry`
// race call site in Fallback (`#if os(tvOS)` adds `(false, 2)` instead of
// calling `racePathC`), unchanged by this step. Path C therefore runs
// exactly where it ran before: everywhere except tvOS, via that call site.
//
// Injected dependencies (production wiring in
// `PlaybackViewModel.makeAndroidVRStreamSource()`; both are view-model-bound,
// so there are no stateless defaults on this initializer):
// - `fetchAndroidVRPlayerInfo`: `api.fetchPlayerInfoAndroidVR(videoId:)`.
// - `tryAllStreamsAction`: `PlaybackViewModel.tryAllStreams`, which stays in
//   Fallback as a shared view-model operation; the label (`"AndroidVR/race"`)
//   and `skipMuxed: true` are passed at the original call site.
//
// No helpers moved: `racePathC` called only shared operations
// (`fetchPlayerInfoAndroidVR`, `tryAllStreams`), which stay where they are.
@MainActor
final class AndroidVRStreamSource: StreamSource {

    let label = "AndroidVR/race"

    /// AndroidVR player fetch (`api.fetchPlayerInfoAndroidVR`), keyed by video ID.
    private let fetchAndroidVRPlayerInfo: @MainActor (String) async throws -> PlayerInfo
    /// Tries HLS/adaptive/muxed from one `PlayerInfo` (`tryAllStreams` in Fallback).
    private let tryAllStreamsAction: @MainActor (Video, PlayerInfo, String, Bool) async -> Bool

    init(
        fetchAndroidVRPlayerInfo: @escaping @MainActor (String) async throws -> PlayerInfo,
        tryAllStreamsAction: @escaping @MainActor (Video, PlayerInfo, String, Bool) async -> Bool
    ) {
        self.fetchAndroidVRPlayerInfo = fetchAndroidVRPlayerInfo
        self.tryAllStreamsAction = tryAllStreamsAction
    }

    // MARK: - StreamSource (former racePathC)

    /// Path C of the exhaustiveRetry race: Android VR (Oculus Quest) adaptive path.
    /// CDN-exempt from rqh=1 / pot= token requirements. Runs concurrently with Path A and B.
    /// Returns `true` if adaptive composition reached `readyToPlay`.
    func attempt(video: Video) async -> Bool {
        guard !Task.isCancelled else { return false }
        do {
            let vrInfo = try await fetchAndroidVRPlayerInfo(video.id)
            if await tryAllStreamsAction(video, vrInfo, "AndroidVR/race", true) {
                playerLog.notice("[AndroidVR] ✅ Path C won — AndroidVR adaptive composition")
                return true
            }
        } catch {
            playerLog.notice("[AndroidVR] ⚠️ Path C fetch failed: \(error)")
        }
        playerLog.notice("[AndroidVR] Path C done — AndroidVR adaptive failed")
        return false
    }
}
