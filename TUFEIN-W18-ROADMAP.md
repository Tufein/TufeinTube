# TufeinTube W18 — alles afmaken: CI-fix, Shorts-mute, watchpage-vertalen, downloads-afwerking, pin/privacy-herverificatie, hoofdstuk-muxer, decomposities

- **Laatst bijgewerkt:** 21 december 2026
- **Basis:** v5.0.0 op `main` — 2774 tests groen, alle builds groen, app via kabel op Stefan's iPhone gestart.
- **Aanleiding:** de gebruiker gaf opdracht "Doe alles maar gebruik alle agents" na de restpunteninventarisatie. Belangrijkste vondst: de release-CI faalde op de v5.0.0-tag (`TOSPlayerView.swift:1114` type-check timeout op de runner; lokaal groen) — de handmatige release is live, de workflow moet zelf ook groen worden. Verder: simulatorruntime ontbreekt op deze Mac (integrator start `xcodebuild -downloadPlatform iOS` parallel).

---

## 1. Agents (elf) — strikte eigenaarschap

| Agent | Scope | Exclusieve bestanden |
|---|---|---|
| **ci-typecheck-fix** (PRIO) | TOS `.task`-expressie opbreken (logica naar VM-helper), SwiftLint-versie vastpinnen in release-workflow | `TOSPlayerView.swift` (alleen restore-position-hunk), `.github/workflows/release.yml`, `.swiftlint.yml` (alleen rule-fix indien nodig) |
| **shorts-sb-mute** | SB-mute in Shorts bedraden (volume via embed-JS, zelfde herstelregels als TOS) | `ShortsEmbedPlayerViewModel+SponsorBlock.swift`, `ShortsEmbedPlayerViewModel.swift`, `ShortsEmbedJS.swift` (alleen volume-commando indien nodig), tests |
| **watchpage-translate** | Translate-knop op watchpage-comments (zelfde controller-state als overlays) | `TOSWatchPageView.swift` (alleen comments-sectie), CommentRowView-bestand, tests |
| **downloads-finish** | Skipped-aantal in DownloadsView tonen; playlist-jobs persistent over herstarts; totale formaatgrootte (video+audio) in kiezer | `VideoDownloadService.swift`, `DownloadStore.swift` (additive), `DownloadsView.swift`, `DownloadFormatPicker.swift`, tests |
| **transcript-persist** | Transcripttaal persistent (instelling + restore bij openen) | `AppSettings.swift` (enige agent deze golf), `TranscriptView.swift`, tests |
| **pin-privacy-reverify** | Pin + playlist-privacy (+cover) opnieuw verifiëren uit actuele publieke bron; implementeren bij bewijs, anders unblock-specs aanscherpen | `InnerTubeAPI+Comments.swift`, playlist-API-bestand, `CommentsOverlayView.swift` (alleen bij implementatie), PlaylistView (alleen bij implementatie), tests |
| **chapters-muxer-probe** | Hoofdstuk-embed: AVAssetWriter-varianten + pure-Swift MP4-box-injectie prototypen op fixtures; shippen alleen als `loadChapterMetadataGroups` hoofdstukken leest én tracks intact blijven | `VideoDownloadService.swift` (alleen embedder-sectie), tests |
| **decompose-fallback** | `tryAllStreams`/`attemptURL`/`attemptComposition` extraheren naar een stream-attempt-engine (WS4-nawerk), nul gedragsverandering | `PlaybackViewModel+Fallback.swift` (enige agent), nieuw `Services/StreamAttemptEngine.swift`, tests |
| **decompose-libraryview** | LibraryView-secties (history/subscriptions/playlists) naar aparte bestanden extraheren, mechanisch | `LibraryView.swift`, nieuw `Views/Common/Library*Section.swift`, tests |
| **locale-stubborn-fix** | Handmatige vertalingen voor hardnekkige Engelse feature-namen in uk/sv/fi/cs/hu/ro (+ el-check) | alleen `Localizable.xcstrings` |
| **docs-qa-w18** | Smoke §15, release-notes W18, README + install-altstore (CI-auto-release), XCUI-append | docs/release-notes/README/install-altstore, bestaande UITest-bestanden (append) |

**Verboden:** catalogus buiten locale-stubborn-fix, `project.pbxproj` (behalve integrator-bump), entitlements/App Groups, `PlaybackViewModel+Fallback.swift` door anderen dan decompose-fallback, `AppSettings.swift` door anderen dan transcript-persist, `VideoDownloadService.swift`-conflicten klein houden (chapter-agent alleen embedder-sectie, downloads-finish alleen playlist/queue/UI-secties), nieuwe UITest-bestanden, `xcodebuild` tijdens parallel werk (integrator draait aan het einde een dry-run-dispatch van release.yml), vaste sleeps, endpoints/params verzinnen, nep-knoppen.

## 2. Integratie & release

1. Cherry-pick per agent; integratie-conflicten (menu/embedder-hunks) minimaal oplossen.
2. Integrator: AccessibilityIDs centraal, `just lint-baseline`, simulatorruntime-download starten, i18n-agent voor resterende strings, CI-dry-run dispatchen + runstatus verifiëren.
3. Integrator bumpt naar **5.1.0 (build 38)** vóór de poort.
4. Poort: `just ci` + `just build` (indien simulatorruntime hersteld) / generieke builds + signed device-build + IPA; versiebewijs uit app én IPA.
5. **Push main → tag v5.1.0 → zip + IPA → GitHub-release → source.json → kabel-installatie op Stefan's iPhone.**

## 3. Definition of Done ("no mistakes")

- [ ] Release-workflow groen bewezen via dry-run-dispatch op `main` (of precieze runner-blocker met logbewijs).
- [ ] Shorts-mute + watchpage-vertalen werken; downloads: skipped-aantal zichtbaar, playlist-jobs persistent, totale groottes correct.
- [ ] Transcripttaal blijft bewaard tussen sessies.
- [ ] Pin/privacy + hoofdstukken: geïmplementeerd uit bewijs óf aangescherpte unblock-specs in code (geen gok).
- [ ] Fallback-attempt-engine + LibraryView-splits geïntegreerd, gedrag identiek, tests groen.
- [ ] Locale-nazorg: hardnekkige Engelse labels vertaald waar het plain UI-labels betreft.
- [ ] CI + builds + IPA groen; app toont **5.1.0 (38)**; gepusht; release live; iPhone bijgewerkt via kabel.

---

## 5. Uitvoeringsstatus W18 (21 december 2026)

Alle elf agents geïntegreerd op `main`, met integrator-werk: hoofdstukken-bron bedraad (`DownloadRequest.chapters` ← player), playlist-privacy-IDs centraal, transcript-ID centraal. Simulatorruntime hersteld (iOS 27.3 gedownload). Daarna: lint-baseline, `just ci`, builds, CI-dry-run, bump 5.1.0 (38), IPA, release, kabel-installatie.

| Agent | Resultaat | Commit op main |
|---|---|---|
| ci-typecheck-fix ⭐ | TOS-closure opgebroken + SwiftLint 0.65.1 gepind + Xcode-selectie deterministisch | `0bf89fd` |
| shorts-sb-mute | Mute op Shorts via nieuwe volume-JS, alle hersteltriggers | `0d54aa2` |
| watchpage-translate | Vertaal-rij in gedeelde CommentRowView, watch page bedraad | `ebdce4b` |
| downloads-finish | Skipped-telling zichtbaar, playlist-jobs persistent, totale groottes | `4816bf6` |
| transcript-persist | Transcripttaal bewaard met follow-preferred-reset | `acd9a57` |
| pin-privacy-reverify | **Playlist-privacy geïmplementeerd** (nieuwe bronnen); pin blijft geblokkeerd met spec | `0201562` |
| chapters-muxer-probe | **Hoofdstukken-embed geshipt** via pure-Swift MP4 chapter-track injector (+ bron bedraad door integrator) | `a6349d9` + integrator |
| decompose-fallback | StreamAttemptEngine geëxtraheerd (Fallback 2579→1816) | `a660283` |
| decompose-libraryview | LibraryView 2400→608 in sectiebestanden | `2d94a48` |
| locale-stubborn-fix | 91 hardnekkige labels handmatig vertaald (7 talen) | `38d4159` |
| docs-qa-w18 | Smoke §15, release-notes, README, XCUI-probes | `b5c4419` |
