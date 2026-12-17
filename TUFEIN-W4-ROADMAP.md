# TufeinTube 2.0 — Signature Wave W4: slim, persoonlijk, overal

- **Laatst bijgewerkt:** 17 december 2026
- **Basis:** W3 Fluid op `main` (`fc7d9f4`) — 1516 tests in 229 suites, alle builds groen, nieuwste build op Stefan's iPhone geïnstalleerd.
- **Masterplanning:** [`TUFEIN-2.0-ROADMAP.md`](TUFEIN-2.0-ROADMAP.md) · **Vervolgstatus:** [`TUFEIN-FEATURE-ROADMAP.md`](TUFEIN-FEATURE-ROADMAP.md) · **W3:** [`TUFEIN-FLUID-ROADMAP.md`](TUFEIN-FLUID-ROADMAP.md)
- **Thema:** van vloeiend naar **eigen** — de app denkt mee (Smart Queue/Radio, Focus-mode), toont eerlijke statistieken, vult de iPad echt, ruimt de architectuur op, bewaakt de budgetten zichtbaar, maakt alternatieve iconen klaar voor de maintainer en borgt de aannames uit W2/W3 met contracttests.

---

## 1. Belofte van W4

> **2.0 voelt als jouw app:** wachtrij en radio die uit de huidige video groeien, een feed die zich aanpast aan je focus, iPad-layouts die de ruimte benutten, een speler die open is over wat hij doet, en een kwaliteitsdashboard dat bewijst dat de budgetten gehaald worden.

Vastgehouden keuzes blijven gelden: TOS-embed is de standaardspeler op iOS (ADR-0006), geen `project.pbxproj`-edits, geen App Group-entitlements, geen nieuwe branches in `PlaybackViewModel+Fallback.swift`, geen `Localizable.xcstrings`-edits door uitvoeringsagents, Swift 6 strict concurrency met `@MainActor @Observable`, `SmartTubeIOSCore` Foundation-only.

---

## 2. Acht werkstromen (strikte file-eigenaarschap)

Elke agent: eigen worktree/branch vanaf `main`, alleen de eigen bestanden, Swift Testing-tests, Conventional Commit, geen `xcodebuild`/`just build` tijdens parallel werk (gedeelde derived-data lock), verificatie via `swift build` + gerichte tests. Integratieagent: cherry-picks, conflicten, `just lint-baseline` indien nodig, EN/NL-i18n, `just ci`, alle builds incl. signed device-build, release-zip en iPhone-installatie.

| Agent | Scope | ID's | Exclusieve bestanden |
|---|---|---|---|
| **smart-queue** | Radio/queue uit related videos: pure Core `RadioQueueBuilder` (seed = huidige video, related-parseroutput filteren/dedupe/limiet), "Start radio" + "Play next" op watch page, queue bewaren als playlist hergebruiken | S1 | `TOSWatchPageView.swift` (radio/queue-deel), nieuw Core `RadioQueueBuilder.swift`, `QueuePlaybackPolicy.swift`, nieuwe tests |
| **focus-mode** | Feed-focusmodi (Alles / Alleen abonnementen-algoritme-vrij / Geen Shorts / Geen live & premières / Rustig) als gepersisteerde instelling met veilige migratie; filteren in Home/Browse-viewmodels; picker in Interface-instellingen | S2, YT-03 | `AppSettings.swift`, `AppSettings+UX.swift` (reset-deel), `HomeViewModel.swift`, `BrowseViewModel.swift` (filterdeel), `InterfaceSettingsSection.swift`, nieuwe tests |
| **player-stats** | TOS "Stats for nerds"-overlay uit bestaande VM-staat (id, state, duration/live, seekable window, snelheid, PiP, SponsorBlock-segmenten, queuepositie), sessie-toggle in meer-menu, alleen eerlijke velden | S4, PL-01 | `TOSPlayerView.swift`, `TOSPlayerViewModel.swift` (alleen read-only stats-props), nieuw `TOSStatsOverlay.swift`, nieuwe tests |
| **ipad-layouts** | Regular-width layouts: Zoekresultaten en Library in twee kolommen waar dat natuurlijk past, hover-effecten op kaarten (alleen `#if os(iOS)` + pointer), geen iPhone-wijziging in compact | UX-07 | `SearchView.swift`, `LibraryView.swift`, `VideoCardView.swift` (alleen hover/layout) |
| **compose-nowplaying** | Gedeelde `NowPlayingMetadata`-builder uit Core gebruiken in AVPlayer én TOS (metadata/artwork/skip-intervals identiek), duplicatie weg, gedragstests | ENG-06, ECO-04 | `NowPlayingMetadata.swift` (Core), `PlaybackViewModel+NowPlaying.swift`, `TOSPlayerViewModel+NowPlaying.swift`, tests |
| **perf-budgets** | Budgetevaluator (puur, Core): launch/first-frame/cache-hit-ratio/memory tegen de afgesproken budgetten; dashboardregels in Diagnostics + Service Health met pass/let-op-status zonder device-identifiers | ENG-04, S6 | `PerformanceMetrics.swift` (Core), `DiagnosticsService.swift`, `DiagnosticsView.swift`, `ServiceHealthView.swift`, nieuwe tests |
| **icons-assets** | Twee alternatieve iconsets genereren uit het bestaande 1024-icoon (tintvarianten), `Contents.json` volgens bestaand patroon, `CFBundleIcons` in `Info.plist`; picker-copy ongewijzigd (achter `supportsAlternateIcons`); maintainer hoeft daarna alleen de build-setting in Xcode UI te zetten | VX-07 | `Assets.xcassets/AppIcon-Mono.appiconset/`, `Assets.xcassets/AppIcon-Midnight.appiconset/`, `SmartTubeApp/SmartTubeApp/Info.plist` |
| **qa-contracts** | Contracttests voor W2/W3-aannames (livechat-timeoutcontinuation, playlistheader, kanaalbanner/links, endcards, radiofilter indien aanwezig) + toestel-smokechecklist die W2/W3-features aan handmatige stappen koppelt | S6, ENG-02 | Nieuwe testbestanden onder `Tests/SmartTubeIOSTests/`, nieuw `docs/how-to/device-smoke-checklist.md` — geen productiecode |

**Verboden voor alle agents:** `Localizable.xcstrings`, `project.pbxproj`, entitlements, `PlaybackViewModel+Fallback.swift`, `AccessibilityID.swift` (bestaande constanten hergebruiken; nieuwe IDs als byte-compatibele literals), nieuwe bestanden in app-targets/extensies/UITests, `xcodebuild`, vaste `Task.sleep`-delays in tests.

### Koppelafspraken

- `AppSettings.swift` hoort alleen bij **focus-mode**; andere agents voegen geen instellingen toe (player-stats gebruikt een sessie-toggle zonder persistente setting).
- `TOSWatchPageView.swift` hoort alleen bij **smart-queue**; `player-stats` raakt alleen `TOSPlayerView.swift`/`TOSPlayerViewModel.swift`.
- `InterfaceSettingsSection.swift` hoort alleen bij **focus-mode**; **icons-assets** bewerkt alleen assets + Info.plist.
- `VideoCardView.swift` hoort alleen bij **ipad-layouts** (hover); **perf-fluid**-logica uit W3 blijft ongemoeid.

---

## 3. Definition of Done W4

- [ ] Alle acht scopes geïntegreerd op `main` met Conventional Commits; conflicten handmatig opgelost.
- [ ] `just ci` groen; `just build`, `just build-macos`, `just build-tvos` en signed device-build groen (icon-assets ook door actool geverifieerd).
- [ ] Nieuwe UI-strings EN + NL; catalogus bijgewerkt.
- [ ] Nieuwste build op Stefan's iPhone geïnstalleerd; release-zip opnieuw gegenereerd.
- [ ] Roadmapstatussen bijgewerkt met eerlijke restpunten (o.a. subtype: icon-build-setting bij maintainer, toestelmetingen PL-11/PL-01, API-blocked acties, NL-review).

---

## 4. Na W4 — richting 2.0-afronding

- Maintainer: versiebump 5.6 → 1.2.1/buildnummer + `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES` in Xcode UI, tag `v1.2.1`, GitHub-release met de zip.
- Toestel: rooktest uit `docs/how-to/device-smoke-checklist.md` + PL-11-meting + soak; bevindingen terug in de roadmaps.
- Daarna: eventuele volledige legacy design-/accessibilitymigratie en WS4/WS5-decompositie als vervolgstroom.

---

## 5. Uitvoeringsstatus W4 (17 december 2026)

Alle acht agents zijn geïntegreerd op `main`; de EN/NL-catalogus is bijgewerkt naar **1032 keys** (40 nieuwe entries). Bevindingen tijdens integratie: de icon-picker verwees nog naar oude `AppIcon-Dark/Light`-namen — uitgelijnd op Mono/Midnight met migratie (`0bb0802`).

| Agent | Resultaat | Commit |
|---|---|---|
| smart-queue | Pure `RadioQueueBuilder`, Start Radio + Play Next op watch page, 16 tests | `679a35d`→`541f57a` |
| focus-mode | `FeedFocusMode` (all/noShorts/noLive/calm) met migratie, VM-filtering Home/Browse, settings-picker, 23 tests | `8f3a105`→`7294ded` |
| player-stats | TOS Stats-for-nerds overlay uit bestaande VM-staat (geen verzonnen bitrate), sessie-toggle, 14 tests | `425dec1`→`dd28e03` |
| ipad-layouts | Regular-width twee kolommen in Zoeken/Library via bestaande gridlogica, pointer-hover, compact ongewijzigd | `c15d755`→`129210a` |
| compose-nowplaying | Eén Core-builder voor Now Playing-metadata in AVPlayer én TOS, pariteitstests | `33b31bc`→`675144d` |
| perf-budgets | Pure budgetevaluator + Diagnostics/Service-Health-dashboard (`noData` ≠ falen) | `7bcfc90`→`179b6c5` |
| icons-assets | Mono/Midnight-iconsets (20 formaten elk, actool-gevalideerd) + `CFBundleIcons`; maintainer hoeft alleen de build-setting in Xcode UI te zetten | `91ecc63`→`a1ddd07` |
| qa-contracts | 39 contracttests (livechat-timeout, playlistheader, kanaalheader, endcards, live-badges) + `docs/how-to/device-smoke-checklist.md` | `ea41f42`→`681e938` |

**Restpunten:** icon-build-setting bij maintainer; toestelverificatie (radio/focus/feedback, sidebar-layouts, stats-overlay), PL-11-meting en soak via de nieuwe checklist; API-blocked acties en embedgrenzen ongewijzigd; versiebump/tag in Xcode UI.
