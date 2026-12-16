> status: current (2026-12-16)

# How to run tests

**When to use:** running unit or UI tests locally, or setting up a fresh simulator.

All commands are `just` recipes (run `just` from the repo root to list them). Don't use
`mcp_xcode_RunAllTests`/`mcp_xcode_RunSomeTests` or any other `mcp_xcode_*` tool to run tests.

## Unit tests

`cd SmartTubeIOS && swift test --parallel` (or `just test-unit`) is the source of truth
for the Swift package and currently passes (1032 tests / 154 suites; ~3–4 s). The older
native-macOS TOS compile break is fixed. Keep the suite parallel-safe:

- Inject `NotificationCenter` (AuthService/BrowseViewModel) and `CurrentQueueStore`
  (PlaybackViewModel/TOSPlayerViewModel) in tests instead of mutating shared singletons;
  serialize suites that share static `URLProtocol.routes`.
- Never use fixed `Task.sleep` delays to wait for async work; poll a condition with
  `Task.yield()` (and a timeout) or await the task/sequence.
- `CrashlyticsLogger.isEnabled` defaults to `false`; tests must not configure Firebase.
- A suite that mutates `CurrentQueueStore.shared` or default `NotificationCenter` will
  race other suites under `--parallel` — use the injectable stores/centers.

Build checks: `just build` (iOS simulator), `just build-tvos` (tvOS simulator), and
`just build-macos` (native macOS target; not Catalyst) all run with
`CODE_SIGNING_ALLOWED=NO`.

## Target simulator

Single source of truth for the iOS target simulator — don't copy this UDID into other
docs, link here instead.

| Property | Value |
|---|---|
| Name | iPhone 17 |
| UDID | `6CEE2FAC-7D50-4BD0-95E2-1361EDD7FAF6` |
| OS | iOS 26.4.1 |

### One-time simulator setup

Disable the crash dialog so a mid-test crash doesn't block subsequent tests (persists across
reboots, reset if the simulator is erased):

```bash
xcrun simctl boot 6CEE2FAC-7D50-4BD0-95E2-1361EDD7FAF6 2>/dev/null; sleep 3
xcrun simctl spawn 6CEE2FAC-7D50-4BD0-95E2-1361EDD7FAF6 \
  defaults write com.apple.CrashReporter DialogType none
```

Verify: `xcrun simctl spawn 6CEE2FAC-7D50-4BD0-95E2-1361EDD7FAF6 defaults read com.apple.CrashReporter DialogType` should print `none`.

## Memory ceiling

16 GB Mac Mini. Each simulator clone adds ~500–750 MB RAM (copy-on-write). **3 workers is the
ceiling** — 5 stalls clone boot indefinitely with no output. `justfile` hardcodes 3; don't raise
it without more RAM.

## Commands

- `just test-unit` — Swift Testing package tests, no simulator.
- `just test-ui-legacy` — UI tests, 3 parallel workers. Temporary until WS3-T3.4 adds the
  `Smoke`/`Live` test plans, at which point `just test-smoke`/`just test-ui` take over.
- `just test-ui-one <SmartTubeUITests/Suite/testMethod>` — a single UI test.
- Device/app log capture during a test run: `docs/how-to/device-logs.md`.

## Troubleshooting

- `swift test --parallel` failures that pass with `--filter` usually mean shared mutable
  state between suites (default `NotificationCenter`, `CurrentQueueStore.shared`, static
  `URLProtocol` routes) or fixed-delay assumptions under load. Inject isolated
  centers/stores and poll conditions instead of adding sleeps.
- `just lint` needs `swiftlint` installed (`brew install swiftlint`); `just` itself can be
  installed with `brew install just`.
