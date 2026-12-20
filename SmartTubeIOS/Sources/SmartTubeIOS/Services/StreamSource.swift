import Foundation
import SmartTubeIOSCore

// MARK: - StreamSource (WS4 step 1: protocol + mapping docs only)
//
// Future attempt contract for the `exhaustiveRetry` race in
// `PlaybackViewModel+Fallback.swift`. Nothing conforms to this protocol yet
// and no race path is wired through it — WS4 step 1 (W15) is decomposition
// groundwork with zero behavior change. Do not add fallback branches in
// Fallback; new sources arrive by conforming to this type in step 2+.

/// One independently-startable way to get a video playing, raced against the
/// other sources by `exhaustiveRetry`.
///
/// The contract is deliberately shaped to the signatures that exist today:
///
///     func racePathA(video: Video) async -> Bool   // #if canImport(WebKit)
///     func racePathB(video: Video) async -> Bool   // #if canImport(WebKit)
///     func racePathC(video: Video) async -> Bool
///
/// - `attempt(video:)` returns `true` iff a stream reached `readyToPlay`
///   (exactly the race paths' `Bool`).
/// - There is **no `PlayerInfo` parameter**, although `tryAllStreams`
///   below the race takes one: each race path fetches its own `PlayerInfo`
///   internally (`webInfo`, `vrInfo`, …) and hands it to
///   `tryAllStreams(video:info:label:skipMuxed:)`. The attempt contract
///   therefore stays `(video:) -> Bool` until a step-2 source proves it
///   needs more.
/// - `label` mirrors the `label:` strings already passed to
///   `tryAllStreams` and used in race log lines, so logs stay comparable
///   before/after extraction.
/// - Cancellation: an attempt must poll `Task.isCancelled` between awaits
///   and return `false` once cancelled — the race runner calls
///   `cancelAll()` on the losers the moment a path wins, and the current
///   paths cooperate at every suspension point.
/// - Isolation: today the paths are `@MainActor` `PlaybackViewModel`
///   methods mutating `player` / `itemObserverTask` (serialised by the
///   main actor under the task group). Future conformers that capture the
///   view model or other `@MainActor` services should be `@MainActor`
///   themselves (actor-isolated references are `Sendable`-compatible);
///   the protocol itself stays nonisolated `Sendable` so the runner can
///   hold `[any StreamSource]` across the task group.
///
/// ## racePathA/B/C → future source mapping (WS4 step 2)
///
/// - `racePathA` → `BotGuardWVStreamSource` (label `"BotGuardWV"`):
///   waits ≤6 s for `BotGuardWebViewRunner` to mint a po token, then tries
///   WEB adaptive (`fetchPlayerInfoWebWithPoToken`, with the rqh=1 CDN
///   probe), the pot-proxied HLS URL, iOS adaptive, and Android adaptive,
///   in that order. `#if canImport(WebKit)`.
/// - `racePathB` → `WKWebViewHLSStreamSource` (label `"webView"`):
///   awaits the in-flight `wkHLSEarlyTask`, stores the extracted po token,
///   then `tryWebViewHLS(...)` — the path that consumes
///   `HLSManifestParsing` (all-variants map, best variant ≥720p falling
///   back to ≥0p, dubbed-audio language tracks). `#if canImport(WebKit)`.
///   Smallest path: extract this one first in step 2.
/// - `racePathC` → `AndroidVRStreamSource` (label `"AndroidVR/race"`):
///   `fetchPlayerInfoAndroidVR` + `tryAllStreams(..., skipMuxed: true)`.
///   On tvOS the runner currently adds `(false, 2)` instead of calling it
///   (a fresh AndroidVR fetch would just burn the same 2 s rqh=1 timeout);
///   step 2 must preserve that gate, either in the runner or as an
///   immediate `false` on tvOS inside the source.
///
/// ## What stays OUT of the contract (also step 2)
///
/// The post-race handling in `exhaustiveRetry` is runner responsibility,
/// not source responsibility: path B winning calls
/// `launchPhase2(video:info:playerInfo)` (tryWebViewHLS does not), path C
/// winning deliberately does **not** re-call it (it would cancel the
/// AndroidVR phase-2 with stale iOS formats) and may schedule
/// `backgroundQualityUpgrade`. Likewise the iOS TVEmbedded early
/// pre-fetch (`tvEmbeddedEarlyTask`) and every serial phase after the
/// race stay where they are until their own step. Extraction order
/// B → A → C, one path at a time, preserving indices (0/1/2), launch
/// order, platform gates and cancellation semantics — no reordering of
/// attempts in any step.
public protocol StreamSource: Sendable {

    /// Stable identity of this source, matching the log/`tryAllStreams`
    /// label the corresponding race path uses today (see mapping above).
    var label: String { get }

    /// Attempts to reach `readyToPlay` for `video`.
    /// - Returns: `true` on success; `false` on failure or cancellation.
    func attempt(video: Video) async -> Bool
}
