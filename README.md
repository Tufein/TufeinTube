# TufeinTube

TufeinTube is a personal, native Swift/SwiftUI YouTube client for **iPhone and iPad**
(iOS/iPadOS 17+), built as a GPL-3.0 fork of
[SmartTubeIOS](https://github.com/milika/SmartTubeIOS). Dutch build instructions and fork
notes live in [`TUFEIN-README.md`](TUFEIN-README.md); the feature plan is in
[`TUFEIN-FEATURE-ROADMAP.md`](TUFEIN-FEATURE-ROADMAP.md).

> **No affiliation:** TufeinTube is an independent open-source project and is **not
> affiliated with, endorsed by, or sponsored by YouTube, Google LLC, or the upstream
> SmartTube Android project**. YouTube and Google are trademarks of Google LLC. Your use
> of YouTube is subject to Google's terms and privacy policy.

> **GPL-3.0 source offer:** TufeinTube is free software licensed under GPL-3.0 (see
> [`LICENSE`](LICENSE)). The complete corresponding source is available in this repository
> (<https://github.com/Tufein/TufeinTube>) and upstream
> (<https://github.com/milika/SmartTubeIOS>). If you distribute a build or modified
> version, you must make the corresponding source available under GPL-3.0 and preserve
> the notices in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).

TufeinTube is distributed as source and a personal Xcode build (Personal Team); it is
not on the App Store or TestFlight.

---

## Screenshots

<table>
  <tr>
    <td><img src="docs/screenshots/home.png" width="160"/></td>
    <td><img src="docs/screenshots/subscriptions.png" width="160"/></td>
    <td><img src="docs/screenshots/player.png" width="160"/></td>
    <td><img src="docs/screenshots/player-menu.png" width="160"/></td>
    <td><img src="docs/screenshots/settings.png" width="160"/></td>
  </tr>
</table>

---

## Features

### Playback
- TOS embed player (WKWebView) is the default on iOS, with AVPlayer as fallback;
  adaptive HLS/DASH streaming and a manual quality picker where the stream path supports
  it
- Audio-only mode, Picture-in-Picture (including background/auto-PiP on supported
  devices), mini-player with background audio, adjustable speed, seek intervals, and
  sleep timer
- Orientation lock on iPhone, captions/subtitles, multi-track audio selection, and Now
  Playing metadata

### Content & feeds
- Home, Subscriptions, Shorts, History, Search, Playlists, Library, and channel pages
  (Videos/Shorts/Live/Playlists/About)
- Local subscriptions (RSS feeds without a Google account) and local watch history
- Google OAuth sign-in via the YouTube TV device-code flow, with Brand Account switching
- Comments with pagination, replies, likes, and sorting; like/dislike, subscribe,
  playlists, and watch-later support

### Ad & sponsor blocking
- **No first-party ads or tracking SDKs.** The iOS TOS embed can still show YouTube's own
  ads or playback limitations; the project tracks this honestly in the feature roadmap.
- SponsorBlock with per-category skip/toast/nothing controls, undo, minimum length, and
  excluded channels
- DeArrow community titles/thumbnails (off by default) and Return YouTube Dislike
  estimates (on by default, toggleable)
- Settings include an analytics/crash-reporting toggle; **analytics and crash reporting
  are off by default**.

### Integrations
- Safari Web Extension and Share Extension
- Optional iCloud sync (off by default; requires iCloud capability configuration and a
  paid developer account)
- **Downloads are not available in normal TufeinTube builds.** The source contains
  download code behind `#if ENABLE_DOWNLOADS`, but `ENABLE_DOWNLOADS` is not enabled in
  the project or build settings, so the Downloads UI is not compiled in.

### Platforms

| Platform | Status |
|---|---|
| iPhone / iPad (iOS/iPadOS 17+) | Primary supported platform for TufeinTube personal builds |
| macOS 14+ | Native macOS target included and compile-checked (`just build-macos`); **not Mac Catalyst** and not the primary personal-build target |
| Apple TV (tvOS 17+) | Upstream SmartTubeIOS target kept compiling (`just build-tvos`); not part of the TufeinTube personal iPhone zip flow |

---

## Project structure

```text
SmartTubeIOS/          Swift Package — core library (models, InnerTube API, SponsorBlock)
                       and UI/services layer
SmartTubeApp/          Xcode project — iOS/iPadOS app, macOS & tvOS targets, extensions,
                       Download widget, UI tests
SmartTube.xcworkspace/ Xcode workspace referencing both
scripts/               checks, hooks, release_zip.sh, TestFlight helper (upstream)
docs/                  architecture, how-tos, ADRs
```

---

## Requirements

| Requirement | Minimum / tested |
|---|---|
| iOS / iPadOS | 17.0 |
| macOS | 14.0 (Sonoma) — native target, compile-checked |
| tvOS | 17.0 |
| Xcode | 26 or newer recommended (tested on Xcode 27) |
| Swift | 6.0 package tools; strict concurrency |
| Tools | `just`, `swiftlint`, `swift-format` (via `xcrun`) |

---

## Getting started from source

```bash
git clone https://github.com/Tufein/TufeinTube
cd TufeinTube
cp SmartTubeApp/Config/Secrets.xcconfig.example SmartTubeApp/Config/Secrets.xcconfig
cp SmartTubeApp/SmartTubeApp/GoogleService-Info.plist.example \
   SmartTubeApp/SmartTubeApp/GoogleService-Info.plist
open SmartTube.xcworkspace
```

- Pick your Personal Team in Xcode for the **SmartTube** target (and set unique bundle
  IDs / your team for any extensions you keep). See
  [`TUFEIN-README.md`](TUFEIN-README.md) for the step-by-step Personal Team route.
- `GoogleService-Info.plist` is gitignored. The Xcode project references that path, so a
  fresh checkout needs the example copy (or your own file) to build. With analytics
  disabled by default, Firebase is never configured and the example values are unused;
  replace it with a real file from your own Firebase project only if you opt in to
  Crashlytics.
- Signing is configured in Xcode, not in `SmartTubeApp/Config/*.xcconfig`: those files are
  not wired into the project, so editing `Base.xcconfig` has no effect (it also still
  contains upstream-stale values). Agents must not hand-edit `project.pbxproj`; maintainers
  bump versions in Xcode's target editor (see [`docs/how-to/release.md`](docs/how-to/release.md)).

### Commands

```bash
just format-check          # swift-format lint on changed Swift files (vs origin/main)
just lint                  # SwiftLint (baseline)
just test-unit             # cd SmartTubeIOS && swift test --parallel
just build                 # iOS Simulator build (no signing)
just build-macos           # native macOS build (no signing)
just build-tvos            # tvOS Simulator build (no signing)
just ci                    # secrets + doc links + format + lint + unit tests
scripts/release_zip.sh 1.2.1   # reproducible source zip in releases/
```

See [`docs/how-to/run-tests.md`](docs/how-to/run-tests.md) and
[`docs/how-to/release.md`](docs/how-to/release.md).

---

## Privacy & legal

- [`PRIVACY_POLICY.md`](PRIVACY_POLICY.md) — what is stored locally, Google sign-in via
  Keychain, opt-in Crashlytics/Firebase analytics (off by default), network calls to
  YouTube, SponsorBlock/DeArrow, and Return YouTube Dislike, and our no-sale commitment.
- [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) — bundled yt.solver JS licenses
  (Unlicense/ISC/MIT), Firebase Apache-2.0, and community services.
- [`LICENSE`](LICENSE) — GPL-3.0.

---

## Contributing

Pull requests are welcome. See [.github/PULL_REQUEST_TEMPLATE.md](.github/PULL_REQUEST_TEMPLATE.md)
for the checklist. Never include `Secrets.xcconfig` or `GoogleService-Info.plist` in a PR
or zip; `scripts/check-no-secrets.sh` and `scripts/release_zip.sh` guard against this.
