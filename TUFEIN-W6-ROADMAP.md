# TufeinTube — W6 “Compleet & gereleaset”: laatste gaten dicht, dan publiceren

- **Laatst bijgewerkt:** 19 december 2026
- **Basis:** W5 op `main` (`3a276ee`) — 1662 tests in 272 suites, alle builds groen, nieuwste build op Stefan's iPhone.
- **Opdracht:** ga verder met alle agents, push alles naar GitHub en release direct (`v1.2.1` + zip).
- **W6-doel:** de laatste structurele gaten dichten (grote bestanden gesplitst, comment-acties uit server-tokens, resterende polish, embed-laadtijd gemeten, UI-smoke voor W2–W5-features), daarna publiceren.

---

## 1. Acht agents — strikte eigenaarschap

| Agent | Scope | Exclusieve bestanden |
|---|---|---|
| **decompose-tosvm** | `TOSPlayerViewModel.swift` (~2000 regels) mechanisch splitsen: JS-generatie (stateDetection/embed-URL) naar nieuwe bestanden, gedrag identiek, bestaande TOS-suites als vangnet | `TOSPlayerViewModel.swift`, nieuw `TOSPlayerStateDetectionJS.swift`, nieuw `TOSPlayerEmbedFactory.swift` |
| **decompose-loading** | `PlaybackViewModel+Loading.swift` (~1650 regels) opsplitsen naar bestaande `+AudioOnly`/`+Observers`-bestanden waar leden thuishoren; geen nieuwe fallback-branches | `PlaybackViewModel+Loading.swift`, `PlaybackViewModel+AudioOnly.swift`, `PlaybackViewModel+Observers.swift` |
| **decompose-controls** | `PlayerView+ControlElements.swift` (~1170 regels) splitsen in top-bar/transport/toast-bestanden; `private` alleen waar nodig naar internal | `PlayerView+ControlElements.swift`, nieuw `PlayerView+TopBar.swift`, nieuw `PlayerView+TransportControls.swift` |
| **comments-actions** | Comment-actiemenu defensief parsen (edit/delete/pin-tokens uit serverpayloads indien aanwezig) + UI alleen tonen als token bestaat; like/dislike/reply ongewijzigd | `InnerTubeAPI+Comments.swift`, `InnerTubeModels.swift` (Comment-velden), `CommentsController.swift`, `PlayerView+AuxViews.swift` (CommentRow) |
| **player-polish2** | Ontbrekende tokens toevoegen (`title2Semibold`, caption-cue sizing), Reduce-Motion-omgeving op `PlayerView`, resterende hardcoded fonts/kleuren in TOSWatchPage/TOSPlayer/Overlays | `DesignTokens.swift`, `PlayerView.swift`, `TOSWatchPageView.swift`, `TOSPlayerView.swift`, `PlayerView+Overlays.swift`, `TOSStatsOverlay.swift` |
| **platform-polish2** | macOS-scenecommando's (navigatie/volume) in AppEntry (macOS-deel), tvOS-focusaudit (`MainTVTabView` + `PlayerView+tvOS`), geen iOS-gedragsverandering | `AppEntry.swift` (alleen macOS-sectie/commands), `RootView.swift` (alleen `MainTVTabView`), `PlayerView+tvOS.swift` |
| **perf-embed** | TOS-embed-emmertijd meten (signpost/metric), stateDetection-throttling bij gepauzeerd/achtergrond indien veilig, bevindingen in diagnostics; geen JS-gedragsrisico's zonder test | `TOSPlayerViewModel+WebBridge.swift`, `PerformanceSignposts.swift`, `PerformanceMetrics.swift` (Core, additief) |
| **qa-ui** | Hermetische UI-smoke toevoegen in BESTAANDE UITest-bestanden voor W2–W5-features (radio-knop, focus-picker, stats-toggle, offline-banner-aanwezigheid) met `AccessibilityID` + `waitForExistence`, geen sleeps; alleen appenden aan bestaande klassen | `SmartTubeApp/UITests/TOSPlayerUITests.swift`, `TOSPlayerIOSUITests.swift`, `SettingsUITests.swift`, `HomeFeedAndSettingsUITests.swift` |

**Verboden:** catalogus/pbxproj/entitlements/`PlaybackViewModel+Fallback.swift`/`AppSettings.swift`/`AccessibilityID.swift` (bestaande constanten hergebruiken), nieuwe UITest-bestanden, `xcodebuild` tijdens parallel werk, vaste sleeps.

## 2. Integratie & release (na alle agents)

1. Cherry-pick per agent zodra hij meldt; `swift build` na elke integratiegolf.
2. `just lint-baseline` vernieuwen indien nodig; i18n-agent: EN/NL voor W6-strings + hernieuwde poging `translate_strings.py` voor de 15 talen (rate-limit was de blocker; alleen schrijven als de run echt slaagt).
3. `just ci` volledig groen; `just build`, `just build-macos`, `just build-tvos`, signed device-build.
4. **Push:** `git push origin main` (alle agentwerk zit op main).
5. **Release:** `scripts/release_zip.sh 1.2.1` vanaf HEAD; annotatie-tag `v1.2.1` pushen; `gh release create v1.2.1` met de zip als asset en release-notes-secties W2–W6 als body. Eerlijke notitie in de release: `MARKETING_VERSION` in het Xcode-project staat nog op upstream 5.6 (maintainer-bump in Xcode UI is de enige resterende stap; broncode-zip is het release-artifact van de Personal-Team-flow).
6. Nieuwste build installeren op Stefan's iPhone; worktrees opruimen; eindrapport.

## 3. Definition of Done (mijlpaal W6 + release)

- [x] Acht scopes geïntegreerd; `just ci` groen — **1710 tests in 283 suites**; alle vier builds groen (integratiefixes: JS-cadence-testpointer, `blockVisibilityChangeScript`-zichtbaarheid, platform-neutrale tvOS-navigatierichting).
- [x] `origin/main` bevat alle W6-commits; tag `v1.2.1` gepusht; GitHub-release live met zip-asset.
- [x] iPhone heeft de nieuwste build; roadmapstatussen bijgewerkt. Overige talen: vulling opnieuw geprobeerd, opnieuw HTTP 429 — EN/NL compleet (1055 keys), geen nepvertalingen geschreven.

---

## 4. Uitvoeringsstatus W6 (19 december 2026)

Alle acht agents zijn geïntegreerd op `main`. Integratievondsten: macOS-Search-menu was een no-op (sidebar miste de `navigateToSearch`-receiver) — direct meegefixt (`b055df5`). Definitieve poort: CI 1710/283 groen, alle builds groen, daarna push + tag `v1.2.1` + GitHub-release met zip (zie §2).

| Agent | Resultaat | Commit op main |
|---|---|---|
| decompose-tosvm | VM 1994→1488 regels; JS-generatie (513) en embed-factory (62) nieuw, strings hash-identiek | `ecafe30` |
| decompose-loading | Loading 1645→1238; observers (167→529) incl. reconnect-sectie, AudioOnly hergebruikt observer | `5de80f6` |
| decompose-controls | Controls 1206→437 + TopBar 199 + Transport 625; 40 identifiers ongewijzigd | `406b7fd` |
| comments-actions | Parser+UI-gating voor edit/delete/pin uit server-tokens; **geen send-pad** (geen geverifieerde endpointvorm in de codebase — bewust niets verzonnen) | `e6719ad` |
| player-polish2 | `title2`/`captionCue`-tokens, Reduce Motion op PlayerView-overlays, TOS-surface tokens | `0e87853` |
| platform-polish2 | macOS Navigation-menu; tvOS-focusrouting kolom-behoudend herschreven + dode Zoekknoppen gerepareerd | `7aac281` + `b055df5` |
| perf-embed | `tosEmbedReady`-metric + idle-tick-dedupe (Swift-zijdig); JS-interval blijft 250ms (gedocumenteerd) | `f744841` |
| qa-ui | 6 hermetische UI-smoketests in bestaande bestanden (focus-picker, actievolgorde, iconen, stats, radio) | `be9d7e1` |
