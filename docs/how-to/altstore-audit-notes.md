# AltStore re-sign audit notes (V4)

Findings log for the integrator and the docs agent. Scope: AltStore (AltServer)
re-signs the unsigned `.ipa` on-device with the user's Personal Team
certificate, so anything that needs a paid-team capability or a specific
signing identity is a potential blocker. App Groups stay **OFF** for Personal
Team (see `AGENTS.md` and section 1 of `../../TUFEIN-V4-ROADMAP.md`); this
audit did not enable them.

Method: source audit at `f40e976` in the `v4-altstore-audit` worktree, plus
inspection of an existing device build at
`~/DerivedData/SmartTube/Build/Products/Debug-iphoneos/SmartTube.app`
(built 2026-12-20, `CFBundleShortVersionString` 3.1.0 / build 35, matching
`project.pbxproj`). The `~/DevTemp/smarttube/.../Debug-iphoneos` path named in
the task only holds a simulator build, so the `~/DerivedData` build was used.
No `xcodebuild` was run for this audit.

**Verdict: no Personal-Team re-sign blockers found.** Two PrivacyInfo
declaration gaps were fixed (below). Everything else passed or is an
integrator decision, listed at the end.

## 1. Entitlements, background modes, privacy manifest

| Item | Verdict | Evidence |
|---|---|---|
| Entitlements file | Pass (read-only) | `SmartTubeApp/SmartTubeApp/SmartTubeApp.entitlements:5-8` contains only `com.apple.security.app-sandbox` and `com.apple.security.network.client`. Built iOS entitlements (`codesign -d --entitlements`) contain only `application-identifier`, `com.apple.developer.team-identifier`, `get-task-allow` (Debug) — the two file keys are macOS-flavoured and dropped on iOS. No inconsistency with `Info.plist` that affects re-signing; AltStore replaces entitlements with the Personal Team profile anyway. |
| Paid entitlements | Pass | No `application-groups`, `keychain-access-groups`, `associated-domains`, or `aps-environment` in any `.entitlements` file (all extension entitlement files are empty dicts), and no code reads them via `kSecAttrAccessGroup` (grep: no hits). |
| `UIBackgroundModes` = audio | Pass | `Info.plist:96-101`. `AVAudioSession.setCategory(.playback, mode: .moviePlayback)` in `PlaybackViewModel.swift:568`, `TOSPlayerViewModel.swift:1328`, `ShortsPiPController.swift:484`. |
| `UIBackgroundModes` = fetch / processing | Note, not a blocker | No legacy fetch handler (`performFetchWithCompletionHandler`: no hits), no `BGProcessingTask` registration anywhere, and downloads use a foreground session (`VideoDownloadService.swift:203`, `URLSession(configuration: .default)`). Personal Team profiles do not gate background modes and AltStore does not strip them, so this cannot break install. Optional cleanup later; not changed. |
| `BGTaskSchedulerPermittedIdentifiers` | Pass | `Info.plist:92-95` lists `com.tufein.tube.app.notifications.refresh`. The identical string is the single source of truth at `ChannelNotificationService.swift:170`, registered at `AppDelegate.swift:81-82` and submitted at `AppDelegate.swift:137` / `AppEntry.swift:921`. Only a `BGAppRefreshTask` exists; no processing identifier is needed. |
| Live Activities | Pass | `NSSupportsLiveActivities` + `...FrequentUpdates` at `Info.plist:81-84`. Widget implementation: `DownloadLiveActivityWidget` in `SmartTubeApp/DownloadWidget/DownloadLiveActivity.swift:18` (behind `ENABLE_DOWNLOADS`), attributes in `DownloadActivityAttributes.swift`, started from `VideoDownloadService.swift:827`. |
| Privacy: tracking | Pass | `PrivacyInfo.xcprivacy:5-8`: `NSPrivacyTracking` false, empty tracking domains. |
| Privacy: collected data | Pass, kept | Only `NSPrivacyCollectedDataTypeCrashData`, not linked, not tracking, purpose App Functionality (`PrivacyInfo.xcprivacy:20-34`). This matches the only linked Firebase product, `FirebaseCrashlytics` (`SmartTubeIOS/Package.swift:49`; no Analytics product). It is not an overclaim: analytics/crash is **off by default** (`AppSettings.swift:718`, `disableAnalytics = true`), `FirebaseApp.configure()` is skipped unless opted in (`AppEntry.swift:80-83`), and `CrashlyticsLogger.isEnabled` defaults to `false` with guards (`CrashlyticsLogger.swift:20`). The declaration accurately covers the opt-in path, and the SDK's own bundles in the built app (`Firebase_FirebaseCrashlytics.bundle`) declare the same CrashData type. |
| Privacy: UserDefaults | Pass (was present) | `NSPrivacyAccessedAPICategoryUserDefaults` / `CA92.1`. Code uses `UserDefaults.standard` and suite defaults throughout (e.g. `SharedAppGroup.swift:25`). |
| Privacy: file timestamp | **Fixed** | Code reads `.contentModificationDateKey` for LRU cache eviction (`VideoDiskCache.swift:95`, `:104`, `:107`). Added `NSPrivacyAccessedAPICategoryFileTimestamp` / `C617.1`. Corroborated locally: the same category+reason pair ships in `GoogleCast.framework`'s manifest inside the built app and in grpc wrapper manifests under `SourcePackages`. File **size** reads (`attributesOfItem[.size]`) are not a required-reason API and need no entry. |
| Privacy: system boot time | **Fixed** | `ProcessInfo.processInfo.systemUptime` backs the monotonic clocks at `PerformanceMetrics.swift:90` and `PopupHomeNavigator.swift:109`. Added `NSPrivacyAccessedAPICategorySystemBootTime` / `35F9.1` (same pairing as in the grpc wrapper manifests checked under `SourcePackages`). |
| Privacy: disk space / keyboards | Pass (correctly absent) | No `volumeAvailableCapacity` / `systemFreeSize` usage and no `activeInputModes` usage anywhere in app sources (grep: no hits), so no `DiskSpace` or active-keyboards entry is owed. Pasteboard use is write-only (`SignInView.swift:322`, `TranscriptView.swift:276`). |
| Extension privacy manifests | Note | The built `.appex` bundles contain no `PrivacyInfo.xcprivacy` of their own; the app-root manifest is the first-party one. Not an AltStore/install blocker. |

## 2. Extensions

| Item | Verdict | Evidence |
|---|---|---|
| Bundle IDs prefixed by app ID | Pass | `com.tufein.tube.app` (`project.pbxproj:1052`), `.app.safariextension` (`:1236`), `.app.downloadwidget` (`:1389`), `.app.shareextension` (`:1472`). Built appex `CFBundleIdentifier`/`MinimumOSVersion` (17.0) match. AltStore re-signs appexes with the team prefix; prefixing is what it expects. |
| Extension Info.plists | Pass | Share: `com.apple.share-services` + activation rule (`SmartTubeApp/ShareExtension/Info.plist:23-41`). Safari: `com.apple.Safari.web-extension` + principal class (`SmartTubeApp/SafariExtension/Info.plist:24-30`). Widget: `com.apple.widgetkit-extension` (`SmartTubeApp/DownloadWidget/Info.plist:23-28`). Cosmetic only: Share/Safari `CFBundleDisplayName` still says "SmartTube"; not resign-relevant, left unchanged. |
| No-App-Group runtime path | Pass | `SharedAppGroup.defaults` is optional by design (`SharedAppGroup.swift:7-25`, comment at `:7-10`); pending values fall back to `.standard` (`:36`). Share extension's primary path is the URL route (`ShareViewController.swift` `openHandoff`, `extensionContext.open`); the App Group write is only a fallback (`writePendingFallback`, `:423`, `guard let`). App-side consumers are `guard let`-safe (`AppEntry.swift:605`, `:713`, `:725`, `:740`). The home widget returns its empty state without the group (`HomeFeedWidget.swift:13-17`). No hard requirement anywhere. |
| Safari resources | Pass | Built `SafariExtension.appex` contains `manifest.json`, `background.js`, `content.js`, `Icon-16/48/96/128.png`. Source manifest is manifest-v3 (`SmartTubeApp/SafariExtension/manifest.json`). |

## 3. Frameworks and Firebase in a built app

Inspected product: `~/DerivedData/SmartTube/Build/Products/Debug-iphoneos/SmartTube.app`.

| Item | Verdict | Evidence |
|---|---|---|
| Frameworks | Pass with integrator note | `Frameworks/` contains only `GoogleCast.framework` (dynamic, `@rpath/GoogleCast.framework/GoogleCast` per `otool -L`). Firebase is **statically linked** via SPM: expect `Firebase_*.bundle` resources at the app root, *not* `Firebase*.framework`. The IPA script must keep both `Frameworks/GoogleCast.framework` (with its `*.bundle` resources and `PrivacyInfo.xcprivacy`) and the `Firebase_*.bundle` / `GoogleUtilities_*.bundle` resources. |
| Rpaths | Pass for Release, re-verify | App binary rpaths include `@executable_path/Frameworks` (plus `@executable_path`, `@loader_path`). The Debug binary also carries an absolute build-machine `.../PackageFrameworks` rpath, a Debug/SPM artefact; `@executable_path` is present so resolution works on-device, but the integrator must re-check the final Release binary has no absolute path and does contain `@executable_path/Frameworks`. AltStore does not fix rpaths. Release also must not ship `*.debug.dylib` / `__preview.dylib`. |
| Provisioning profile assumptions | Pass | No code reads `embedded.mobileprovision` or a team ID (grep: no hits outside a comment). The Debug build's per-bundle profiles are exactly what the IPA script strips. |
| GoogleService-Info.plist | **Integrator decision** | Present at the built app root (474 bytes). It is a plain bundle resource, so after re-signing `FirebaseApp.configure()` finds it regardless of the signing team (bundle ID is unchanged) — no build-time script is needed at runtime. Two caveats: (1) the file is gitignored (`.gitignore:56`, only `.example` is committed), and the inspected build's copy contains the **placeholder** example values (`BUNDLE_ID` `com.your.bundle.id`), so the opt-in analytics path would configure against a placeholder project — harmless while the default stays off, but the integrator should place a real plist before archiving if opt-in is meant to work; `docs/how-to/release.md` already documents this step. (2) The Crashlytics dSYM-upload run-script phases (`project.pbxproj:808`, `:827`) reference that plist at **build** time and may attempt a network upload during archive. That phase lives in `project.pbxproj` (outside audit scope); decide before cutting the IPA whether to keep it (needs valid plist + network) or disable it for the AltStore archive. The runtime app does not depend on it. |

## 4. Minimum OS, devices, orientations

| Item | Verdict | Evidence |
|---|---|---|
| Minimum OS | Pass | Built `Info.plist`: `MinimumOSVersion` 17.0; `project.pbxproj` `IPHONEOS_DEPLOYMENT_TARGET = 17.0` (`:1045`, `:1532`). The AltStore source needs `minimumOSVersion: 17.0`. |
| Devices | Pass | Built `UIDeviceFamily` = [1, 2] (iPhone, iPad); `TARGETED_DEVICE_FAMILY = "1,2"` (`project.pbxproj:1061`, `:1548`); `UIRequiredDeviceCapabilities` = arm64. |
| Orientations | Pass | iPhone: portrait, portrait-upside-down, both landscapes (`Info.plist:104-110`); iPad: all four (`Info.plist:111-117`). |
| Icon for AltStore source | Pass | 1024 icon exists: `AppIcon.appiconset/icon-1024.png` (`Contents.json:106`). |

## 5. Hard-fails without paid-team entitlements

None found:

- **Keychain:** `AuthKeychain.swift` never sets `kSecAttrAccessGroup` (default group only, `:36-76`), so no `keychain-access-groups` entitlement is needed and nothing hard-fails. Caveat for the install guide: keychain items are bound to the signing team's default group, so OAuth tokens stored by an Xcode/third-party-signed build will **not** carry over to a Personal-Team re-sign (missing token reads back as `nil`, `AuthKeychain.swift:42-47` — graceful). Expect a fresh sign-in after the first AltStore install; refreshes under the same Apple ID keep the session.
- **Associated domains:** not used; the `smarttube://` scheme (`Info.plist:48-60`) needs no entitlement and survives re-signing.
- **Push:** no `registerForRemoteNotifications`, no `aps-environment`, no `remote-notification` background mode. Notifications are local-only (`ChannelNotificationService`) and the `BGAppRefreshTask` needs no entitlement — both work under Personal Team.
- **App Group ID drift:** `SharedAppGroup.identifier` is still the legacy `group.com.void.smarttube` (`SharedAppGroup.swift:14`). With the entitlement off and every consumer optional, this is harmless; do not "fix" the string without also revisiting entitlements, which Personal Team cannot grant.

## Fixes applied by this audit

- `SmartTubeApp/SmartTubeApp/PrivacyInfo.xcprivacy`: added
  `NSPrivacyAccessedAPICategoryFileTimestamp` / `C617.1` and
  `NSPrivacyAccessedAPICategorySystemBootTime` / `35F9.1` (evidence in section 1).
- No changes to `Info.plist`, any extension `Info.plist`, or
  `SmartTubeApp.entitlements`: all usage descriptions needed by current
  features already exist — `NSLocalNetworkUsageDescription` + `NSBonjourServices`
  (`_googlecast._tcp`) for Cast, `NSMicrophoneUsageDescription` /
  `NSSpeechRecognitionUsageDescription` for voice search
  (`VoiceSearchController.swift`), `NSPhotoLibraryAddUsageDescription` for the
  add-only photo saves (`PhotoSaver.swift:89-97`, `VideoDownloadService.swift:1488-1495`;
  no read/picker usage, so no `NSPhotoLibraryUsageDescription` is owed),
  `NSFaceIDUsageDescription` for the app lock (`BiometricAuthService.swift`).
  No camera, location, Bluetooth, tracking, motion, contacts, or calendar APIs
  are used (grep: no hits), so no further strings are owed.
- Verification: `plutil -lint` passes on the edited manifest and on all five
  audited plists (app `Info.plist`, `PrivacyInfo.xcprivacy`, entitlements, and
  the three extension `Info.plist` files). No Swift was touched, so no build
  was needed; no `xcodebuild` was run.

## Integrator checklist before cutting the IPA

1. Place a real `SmartTubeApp/SmartTubeApp/GoogleService-Info.plist` (or accept
   the placeholder) and decide on the Crashlytics build-time run-script phases
   (`project.pbxproj:808`, `:827`) — see section 3.
2. On the final Release artefact, verify: `Payload/SmartTube.app/Frameworks/GoogleCast.framework`
   present, `Firebase_*.bundle` resources present, `PlugIns/` contains all
   three appexes, updated `PrivacyInfo.xcprivacy` at the app root, no
   `embedded.mobileprovision`, no `_CodeSignature`, no `*.debug.dylib`,
   `MinimumOSVersion` 17.0, and rpaths resolved via `@executable_path/Frameworks`
   with no absolute build-machine path.
3. AltStore source: bundle ID `com.tufein.tube.app`, `minimumOSVersion` 17.0,
   permissions actually used include background audio (and local network for
   Cast); do not copy the unused `fetch`/`processing` modes into any
   user-facing claim beyond what the mode list literally is.
4. Install guide should warn: first AltStore install (different signing team
   than an Xcode build) starts with a fresh container/keychain — sign in again;
   7-day refresh keeps data under the same Apple ID. Extensions work without
   an App Group via their URL-scheme/empty-state fallbacks.
