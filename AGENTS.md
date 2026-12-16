# SmartTube — agent guide

TufeinTube is a GPL-3.0 fork of SmartTubeIOS: native Swift/SwiftUI YouTube client for
iOS/iPadOS 17+ (primary), with a native macOS 14+ target (not Catalyst) and tvOS 17+
target kept compiling. Not affiliated with YouTube/Google. See THIRD_PARTY_NOTICES.md,
PRIVACY_POLICY.md.
Package `SmartTubeIOS/` (targets `SmartTubeIOSCore` = Foundation-only models/API/stores,
`SmartTubeIOS` = SwiftUI views, view models, services) + Xcode project `SmartTubeApp/`
(iOS+macOS native app, tvOS app, Share/Safari extensions, Download widget, UI-test targets).
Architecture map: docs/architecture.md · Glossary: CONTEXT.md · Decisions: docs/adr/ · Plan: docs/modernization/

## Commands (always via `just`; run `just` to list)
- `just ci` — secrets check + doc links + format check (changed Swift files) + lint + unit tests. Run before every commit.
- `just build` / `just build-macos` / `just build-tvos` — compile checks, no signing needed.
- `just test-unit` / `just test-unit-filter <Name>` — Swift Testing package tests (no simulator).
- `just test-smoke` — hermetic UI smoke plan. `just test-ui` — live UI plan (needs signed-in simulator; 3 workers max, see docs/how-to/run-tests.md).
- `just format` — swift-format in place. `just lint` — SwiftLint against the committed baseline.
- `scripts/release_zip.sh <version>` — reproducible source zip from HEAD in `releases/`; runs `unzip -tq` and rejects secrets/build dirs.

## Rules that differ from defaults
- Swift 6 strict concurrency everywhere. View models are `@MainActor @Observable`. No `ObservableObject`, `@Published`, Combine, `DispatchQueue`, completion handlers in new code.
- `SmartTubeIOSCore` must stay Foundation-only (no SwiftUI/UIKit/AVFoundation/WebKit). Put platform code in `SmartTubeIOS`.
- One definition per constant/identifier/threshold. Accessibility identifiers come from `AccessibilityID`; SF Symbols from `AppSymbol`; playback timeouts from `PlaybackTuning`.
- Wrap UIKit-only API in `#if os(iOS)`; provide AppKit/tvOS branches. Never nest `NavigationStack`s.
- Never hand-edit `project.pbxproj` (a hook blocks it). New Swift files under synchronized folders are picked up automatically; UI-test files must be added in Xcode. Version bumps (e.g. 5.6 → 1.2.1) require maintainer action in Xcode UI; `SmartTubeApp/Config/Base.xcconfig` is unwired and has no effect (see docs/how-to/release.md).
- Tests: Swift Testing for unit tests; no `Task.sleep`/fixed-delay polling (poll conditions with Task.yield or await the task), no live network, fakes at protocol seams. UI tests use `AccessibilityID` and `waitForExistence`, never `sleep`.
- Logging via `os.Logger` (subsystem `AppSubsystem`), never `print`.
- Commits: Conventional Commits with the task ID, e.g. `fix(player): … (#312)`.

## Gotchas
- The Simulator cannot decode VP9/AV1 and cannot run PiP; assert stream *selection* in tests, not decoding.
- WKWebView `evaluateJavaScript` has no user activation: PiP/fullscreen cannot be triggered from Swift.
- Authenticated InnerTube calls use the TVHTML5 client on youtubei.googleapis.com with a Bearer token and no API key; the WEB client rejects Bearer tokens. Never call `/oauth2/v3/userinfo` for account info (the TV OAuth client isn't Data-API-v3-enabled) — use `account/accounts` with the TVHTML5 context instead.
- The 16 GB build Mac stalls with > 3 parallel simulator clones; `just` hardcodes 3.
- Playback fallback code (`PlaybackViewModel+Fallback.swift`) is under active decomposition (WS4). Do not add branches there; add a `StreamSource`.
- `swift test --parallel` / `just test-unit` now passes; keep tests parallel-safe: inject `NotificationCenter` and `CurrentQueueStore`/`PlaybackViewModel` queue stores in tests instead of mutating global/shared state, serialize static `URLProtocol` routes, and assert via polling conditions (no fixed sleeps). `CrashlyticsLogger.isEnabled` defaults to `false` so tests never touch unconfigured Crashlytics.

## Where things are
- Playback: docs/architecture.md#playback · Tests how-to: docs/how-to/run-tests.md · Device logs: docs/how-to/device-logs.md
- Release: docs/how-to/release.md · Privacy: PRIVACY_POLICY.md · Third-party notices: THIRD_PARTY_NOTICES.md
- Tasks: tasks/README.md (open items) · Modernization program: docs/modernization/PLAN.md
