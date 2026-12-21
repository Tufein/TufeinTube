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
- TOS embed player (WKWebView) is the default and primary player on iOS; adaptive
  HLS/DASH streaming with a manual quality picker remains on the tvOS / macOS AVPlayer
  path. See **Known limitations** below for YouTube embed limits.
- Video Fit toggle in the player menu (and Player settings): **Fit** is the default
  and shows the whole frame with black letterbox bars; **Fill** also keeps the whole
  frame visible (never crops) and fills the space around it with a blurred backdrop.
  The full-screen player surface is edge-to-edge on iOS, applying live in both the
  TOS embed and AVPlayer paths, persisting across video changes and relaunch, and
  shown in the stats overlay. On the AVPlayer path, Fill also shows the blurred
  backdrop behind the player surface edge-to-edge (the player host is transparent
  in Fill and black in Fit, switching live); the TOS in-page backdrop is unchanged.
  Pinch-zoom sits on top, opt-in: the default scale is
  1.0 (whole frame visible, exactly as above) until you pinch, which zooms up to
  4× with one-finger pan while zoomed, double-tap to reset when zoomed, auto-reset
  on video change/rotation (and mini/PiP entry on AVPlayer), and swipe-down
  dismissal disabled while zoomed so panning never dismisses the player
- Codec preference in Player settings (Auto/AV1/VP9/H264 where this build offers
  the picker): the preferred codec steers stream selection where the video
  offers it, with an honest fallback to an offered codec where it does not;
  existing installs migrate safely from the previous setting
- Cellular and Low Power awareness where this build offers it: a cellular
  (WWAN) quality cap limits the started stream on mobile data, and Low Power
  Mode applies the reductions this build implements for it (for example
  ambient visuals off and no automatic quality upgrade) until Low Power Mode
  is turned off again; the exact cap/reductions follow the setting and system
  state shown on the build
- Audio-only mode (AVPlayer), Picture-in-Picture (including background/auto-PiP on
  supported devices), mini-player with background audio, adjustable and custom speeds
  (including per-channel speed memory), seek intervals, sleep timer with fade-out, and
  TOS AirPlay route picker
- Swipe-down from the full player opens the Picture-in-Picture pop-up first (TOS and
  AVPlayer) and returns you to the Home tab, so you can browse and pick another video
  while the pop-up keeps playing; tapping the pop-up restores the full player. When
  PiP cannot start, the in-app mini-player is the fallback with the same Home return,
  and that mini-player is a draggable floating window (it follows your finger and
  snaps to a corner/edge). PiP pop-up start still needs on-device verification — the
  Simulator cannot run PiP, so there the mini-player fallback (with Home return) is
  the expected result (see
  [`docs/how-to/device-smoke-checklist.md`](docs/how-to/device-smoke-checklist.md))
- Shorts PiP pop-up: a swipe-down starting in the top zone of a playing Short
  opens a portrait Picture-in-Picture pop-up first; tapping the pop-up restores
  the Short inline, and paging between Shorts is unchanged. Where PiP cannot
  start, the previous dismiss/mini-player fallback applies. Portrait PiP still
  needs on-device verification — the Simulator cannot run PiP.
- Transcript viewer on the watch page, where captions are available for the
  video: timestamped caption lines in a sheet you can search, tapping a line
  seeks playback to that moment, and Copy Transcript (timestamped plain text)
  plus Export .srt (via the share sheet) are offered in the same viewer; an
  empty/unavailable transcript offers neither. A transcript language picker
  (including auto-translated `tlang` tracks where the captions offer them)
  switches the same timed lines to another language, following a preferred
  transcript language from settings where this build offers one, with the
  original caption events remaining the source; the chosen language is
  remembered across relaunch, with an honest fallback where a video does not
  offer it
- Orientation lock on iPhone, captions/subtitles, multi-track audio selection, and Now
  Playing metadata; iPad shows a two-column watch page in regular width / Stage Manager
- SponsorBlock undo/report parity across TOS, AVPlayer and Shorts, with hidden-toast
  setting respected; per-category actions include **Mute** where offered, which
  silences the audio during a segment and restores the previous volume
  afterwards — including after seeking out of the segment, pause/resume, or the
  video ending while muted, and in Shorts after paging away or back
- Screenshot action in both players (TOS and AVPlayer more menus): saves the
  current frame to Photos while playback continues uninterrupted
- Chromecast casting (AVPlayer; TOS where format-URL resolution qualifies): cast the
  current video from the player to a Google Cast device on the same network and
  control/stop the session from the phone. On the TOS player a cast button is
  shown only when this build resolves a fetchable HTTPS stream URL for the
  current video that passes the cast policy; where resolution does not
  qualify, no cast button is shown there rather than a dead one

### Content & feeds
- Home, Subscriptions, Shorts, History, Search, Playlists, Library, and channel pages
  (Videos/Shorts/Live/Playlists/About)
- Local subscriptions (RSS feeds without a Google account) and local watch history
- Searchable local history (title/channel search, Today/This week/This month/All
  date filters, delete filtered results or clear all with confirmation) and recent
  searches on the Search tab (recorded only on submit, never in Incognito;
  per-item removal and clear-all)
- Google OAuth sign-in via the YouTube TV device-code flow, with Brand Account switching
  and multiple saved Google accounts with an in-app account switcher
- Live badges, scheduled/upcoming states and a read-only live chat panel (experimental;
  hides cleanly when the embed/API does not expose chat)
- Comments with pagination, replies, likes, dislikes, sorting, composition,
  pinned/creator/hearted badges, and retry states
- Watch-page comment translation where this build offers it: translate a
  foreign-language comment in place and restore the original verbatim; where
  the translate shape is not verified, the action stays hidden (documented
  boundary) instead of showing an inert control
- Persistent feed feedback ("Not interested" / "Don't like" / "Don't recommend channel"),
  channel search, banner/links/richer About metadata, notification bell menu, and
  playlist cover/description, drag reorder and multi-add
- Clear loading, empty, error and retry states across Home, Search, Library, Browse,
  RSS, Channel, Playlist and Watch pages; calm offline banner with retry-once
  auto-retry when connectivity returns, and bounded playback reconnect recovery
- Configurable watch-page action bar (order + visibility per action); live chat now
  polls by continuation with backoff and hides cleanly when unavailable
- Smart Queue: Start Radio and Play Next build a queue from related videos; Feed
  Focus modes (All / No Shorts / No Live / Calm) filter Home and subscriptions.
  The current queue can be saved as a guest-local playlist from Queue Management
  (Library → Current Queue → Manage Queue), preserving queue order with
  duplicates removed on video id; an empty queue offers no save. Queue
  Management also shows the queue's total duration (which follows removals but
  not reordering/shuffling)
- Playlist clone and shuffle-play where this build offers them: clone a playlist
  through the signed-in account paths into a copy with the same videos in the
  same order (the original is unchanged), and start a playlist with
  shuffle-play so playback begins in shuffled order instead of from the first
  item
- Localisation in **25 locales in total** on v5 builds (including Ukrainian,
  Polish, Swedish, Finnish, Czech, Hungarian, Romanian and Greek added in v5);
  the interface language follows the system/app language
- Trending shelf on Home with a full trending list, backed by the existing browse
  infrastructure (honest empty/error state when no trending data is returned)
- Subscription import/export: import subscriptions from CSV (Takeout
  `subscriptions.csv`), OPML or a plain-text list with a preview (duplicates and
  unresolvable entries reported honestly), and export OPML/CSV from Subscriptions
- Voice search: microphone button in Search dictates the query (on-device
  speech recognition where supported), with an honest permission-denied
  fallback to typing
- Faster cold start (non-critical launch work deferred until first active), cached
  feed display lists, and token-consistent surfaces across browse, player, settings,
  channel and playlist screens
- TOS playback-stats overlay (honest embed state only), iPad two-column Search/Library
  layouts, and a performance-budget dashboard in Diagnostics/Service Health

### Notifications & integrations
- Opt-in local upload notifications for subscribed/local channels, including a
  per-channel mute overview and background refresh scheduling (BGAppRefreshTask;
  device smoke test still recommended)
- Safari Web Extension, Share Extension, App Intents/Siri shortcuts, Spotlight indexing
  and Home Screen widget snapshot (Continue Watching/new-upload metadata); Share/Siri
  handoff uses URL-encoded routes so it works even without the optional App Group
- Diagnostics screen with redacted logs, cache/memory summary, Service Health
  (RYD/SponsorBlock/DeArrow/InnerTube/BotGuard) and monotonic launch/first-frame metrics;
  where a service simply has no data for a video (e.g. no SponsorBlock segments or
  no DeArrow branding), Service Health shows a no-data state instead of a failure

### Ad & sponsor blocking
- **No first-party ads or tracking SDKs.** The iOS TOS embed can still show YouTube's own
  ads or playback limitations; the project tracks this honestly in the feature roadmap.
- SponsorBlock with per-category skip/toast/mute/nothing controls (mute silences
  the segment and restores the volume afterwards), undo, minimum length, and
  excluded channels, plus submitting your own segment (in/out/category) from both
  players' more menus
- DeArrow community titles/thumbnails (off by default) and Return YouTube Dislike
  estimates (on by default, toggleable)
- Settings include an analytics/crash-reporting toggle; **analytics and crash reporting
  are off by default**.

### Integrations
- Chromecast casting (AVPlayer; TOS only where format-URL resolution delivers a
  fetchable HTTPS URL that passes the cast policy): discover a Google Cast
  device on the same network, cast the current playback, and stop/return from
  the phone; a TOS cast button whose resolution does not qualify is not shown
- Tagged-release CI and the AltStore source: a tagged release builds the source
  zip and unsigned IPA as release assets and regenerates `altstore/source.json`,
  so AltStore announces the new version and updates the app over the existing
  install (no need to re-add the source or delete the app first)
- Safari Web Extension and Share Extension
- Optional iCloud sync (off by default; requires iCloud capability configuration and a
  paid developer account)
- **Downloads (personal builds, your responsibility):** downloads are compiled
  in for this personal build (`ENABLE_DOWNLOADS` on for the SmartTube target) —
  download from the player or a video card, instantly at the preferred quality
  with the plain Download action or with a per-download format chosen first via
  "Download…" (available resolutions/audio-only/subtitles where offered, opened
  before downloading; cancelling starts nothing; a format's file size is shown
  where the format parser delivers its content length — the combined
  video + audio total for a muxed pick, and no size is invented where it does
  not), play from Library → Downloads,
  and swipe to delete, with a download queue: pause/resume/retry per download (honest
  Range resume only when the server advertised it, otherwise a visible fresh
  restart) and a max-concurrent setting (default 2, FIFO waiting queue);
  playlist downloads run in parallel within that concurrency setting, and
  downloads continue after app suspension on the background path where this
  build supports it (otherwise they resume cleanly per the pause/resume honesty
  above — the exact boundary is documented in the device smoke checklist §14e);
  playlist and queue downloads skip videos already in the download archive instead of
  downloading them again (Downloads shows the skipped count for the run), a
  playlist job and its queue survive an app relaunch and resume per the honesty
  rules above, and chapter metadata is embedded in downloads where
  the file format supports it; audio
  downloads carry embedded title/channel/artwork metadata, and a Save Thumbnail
  action saves the video thumbnail. This is
  a personal Xcode / Personal Team build, not an App Store build: only download
  content you have the rights or permission for, and
  you are responsible for how you use the feature.

#### Installing via AltStore

Releases publish an unsigned IPA plus an AltStore source
(`altstore/source.json`, regenerated by the release workflow on each tag):
add the source in AltStore — copy its exact URL
from the release page (the raw file on `main` is
`https://raw.githubusercontent.com/Tufein/TufeinTube/main/altstore/source.json`)
— and AltStore signs and installs the app with your own Apple ID on your
device. When a newer version is published to the source, AltStore offers the
update over your existing install — no need to re-add the source or delete the
app first. Personal Team certificates expire after 7 days; AltStore
auto-refreshes while your device and the Mac running AltServer share a
Wi-Fi network, and manual refresh is always available. Full step-by-step
guide (AltServer → AltStore app → source → refresh → updates):
[`docs/how-to/install-altstore.md`](docs/how-to/install-altstore.md).

### Known limitations
- **TOS embed limits:** YouTube's IFrame player controls quality/ABR, native
  caption/audio-track menus, audio-only and DVR windows; TufeinTube documents these as
  embed limitations instead of injecting unverified JS hacks. Live chat is read-only
  and experimental (falls back to "Chat unavailable" when the shape is unrecognised).
- **Comment pinning / playlist privacy:** offered only where this build exposes
  the action after re-verifying it against current InnerTube payloads; where the
  shape is not proven, the actions stay hidden (documented blocker) instead of
  showing inert controls. Comment edit/delete/like/dislike/reply/compose and
  pinned/creator/hearted badges are supported.
- **Alternate app icons:** the persisted setting and picker are present, but real
  alternate icon assets/Info.plist/pbxproj build settings still require a maintainer
  action in Xcode UI (agents must not edit `project.pbxproj`).
- **App Group:** entitlements stay off for Personal Team signing; widgets use their
  empty/deep-link fallback and Share/Siri use URL handoff when the shared container is
  unavailable.
- **AltStore 7-day refresh:** an AltStore/Xcode Personal Team certificate expires
  after 7 days and the app then refuses to launch until it is refreshed via
  AltStore/AltServer on the same Wi-Fi (or USB); refreshing reinstalls over the
  existing app and keeps its data (see
  [`docs/how-to/install-altstore.md`](docs/how-to/install-altstore.md)).
- **Version:** project settings carry `MARKETING_VERSION = 1.2.2` / build 25
  (bumped from upstream `5.6`/`24`); further bumps are maintainer steps in Xcode UI (see
  [`docs/how-to/release.md`](docs/how-to/release.md)).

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
  not wired into the project, so editing `Base.xcconfig` has no effect (its values are
  aligned to `1.2.2`/`25`, but it is not a version source). Agents must not hand-edit
  `project.pbxproj`; maintainers bump versions in Xcode's target editor (see
  [`docs/how-to/release.md`](docs/how-to/release.md)).

### Commands

```bash
just format-check          # swift-format lint on changed Swift files (vs origin/main)
just lint                  # SwiftLint (baseline)
just test-unit             # cd SmartTubeIOS && swift test --parallel
just build                 # iOS Simulator build (no signing)
just build-macos           # native macOS build (no signing)
just build-tvos            # tvOS Simulator build (no signing)
just ci                    # secrets + doc links + format + lint + unit tests
scripts/release_zip.sh 1.2.2   # reproducible source zip in releases/ (current version)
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
