# TufeinTube — W15: pinch-zoom zonder crop-brek, WS4-stap 1, downloads-queue, history/search

- **Laatst bijgewerkt:** 20 december 2026
- **Basis:** v2.2.1 op `main` — W14-fix (hele video zichtbaar, edge-to-edge fullscreen, Fill-backdrop) staat live; 2292 tests groen, alle builds groen, nieuwste build op Stefan's iPhone geïnstalleerd.
- **Aanleiding:** de gebruiker gaf direct na W14 groen licht voor de volgende golf ("Volgende roadmap en direct ook doorpushen!"). Restpunten uit eerdere roadmaps: WS4-decompositie van `PlaybackViewModel+Fallback.swift` (2935 regels, bewust openstaand), geen pinch-zoom in TOS/AVPlayer, geen download-wachtrijbeheer (pauzeren/concurrency), geen doorzoekbare geschiedenis, geen recente zoekopdrachten, geen double-tap-like op Shorts.

---

## 1. Bindende specificaties

### Pinch-zoom (TOS + AVPlayer) — opt-in, default = W14-gedrag

- Standaard zoom = 1.0 in beide spelers: het W14-gedrag (hele frame zichtbaar, niets gecropt) blijft byte-identiek tot de gebruiker actief knijpt.
- Pure policy in SmartTubeIOSCore (`GesturePolicy.swift`), gedeeld door beide spelers:
  - `PinchZoomPolicy.maxScale = 4.0`, `PinchZoomPolicy.resetScale = 1.0`
  - `clampScale(_:) -> Double` — clamps naar 1.0...4.0 (niet-eindige invoer → 1.0)
  - `clampOffset(_:zoomedSize:viewportSize:) -> CGPoint` — pan-offset zodat de gezoomde inhoud de viewportranden nooit voorbijgaat; bij scale 1 altijd `.zero`.
- **TOS:** MagnificationGesture + 1-vinger-pan (alleen pan als zoom > 1.001) op het speleroppervlak; JS-kanaal `setVideoZoomJS(scale:x:y:)` zet `window.__tufeinVideoZoom` + roept `__tufeinApplyVideoFit()` aan; `applyVideoFit` past `translate(x,y) scale(s)` toe op `.html5-video-container` (centre-origin) en wist de transform bij scale ≤ 1.001. `applyVideoFit` mag de zoom-transform dus níét onvoorwaardelijk wissen (W14-wislogica aanscherpen). Reset (scale→1, offset→0) bij: videowissel (`vm.videoId`), formaatwisseling portret↔landschap (`watchPageLayout`), en expliciet via dubbeltik als gezoomd. Swipe-down-naar-mini is uitgeschakeld zolang zoom > 1.001 (pan mag nooit als dismiss voelen).
- **AVPlayer:** dezelfde policy op de bestaande player-laag (CATransform3D scale+translate rond het midden); live toegepast zonder herladen; reset bij videowissel en bij mini/PiP-intrede (mini/PiP toont altijd scale 1). Dubbeltik: als gezoomd reset dubbeltik de zoom in plaats van seek/aspect-toggle (arbitrage expliciet documenteren in code); ongezoomd blijft het bestaande dubbeltik-gedrag ongewijzigd.
- Reduce Motion: geen animatie op zoom/pan (direct), reset eveneens direct — documenteren.

### WS4 stap 1 — StreamSource-fundering (geen gedragsverandering)

- Alleen stap 1: introduceer het `StreamSource`-protocoltype + verplaats de pure HLS-manifest-helpers (`parseHLSAudioLanguages`, `parseHLSVariantURLsForLanguage`, `extractQuotedHLSAttribute`, `parseHLSAllVariants`, `parseHLSBestVariant`) uit `PlaybackViewModel+Fallback.swift` naar een nieuw los type `HLSManifestParsing`, met unit-tests die het huidige gedrag op fixtures pinnen. Call-sites in Fallback roepen daarna alleen nog het nieuwe type aan; resultaten moeten identiek zijn.
- Het protocol beschrijft het toekomstige attempt-contract (label + async poging) en de mapping racePathA/B/C → sources wordt in code-comments vastgelegd. **Geen** nieuwe fallback-branch, geen herschikking van pogingvolgorde in deze stap.

### Downloads-queue

- Instelling `downloadMaxConcurrentDownloads: Int` (default 2, bereik 1...4): CodingKey + safeDecode + reset in de bestaande downloads/player-resetgroep + export/import automatisch via Codable. Maximaal dat aantal gelijktijdige downloads; rest wacht in FIFO-volgorde.
- Pauzeer/hervat/herprobeer per download in DownloadsView: pauzeren behoudt het partiële bestand + status; hervatten gebruikt HTTP Range **alleen** als de server `Accept-Ranges: bytes` adverteerde (uit de initiële responseheaders); anders eerlijk herstarten met verse status. Herprobeer wist status en start opnieuw. Geen nep-pauze: als het onderliggende mechanisme een deel niet kan behouden, labelt de UI dat expliciet.
- DownloadStore-servicequeue blijft parallel-testveilig (geïnjecteerde stores/defaults in tests, geen globale mutatie).

### History-search + search-history (recents)

- Geschiedenis: zoekveld (titel/kanaal) + datumbereik-filter (vandaag/deze week/deze maand/alles — volg de bestaande datummodellen in de store) over de lokale geschiedenis; verwijder gefilterde resultaten en "wis alles" met bevestiging. Bestaande per-item verwijderflow blijft werken.
- Recents: nieuwe Core `SearchHistoryStore` (`@MainActor @Observable`, UserDefaults-injecteerbaar in tests): cap 20, dedupe (move-to-front), per-item verwijderen + alles wissen, alleen vastgelegd bij expliciete submit (niet per toetsaanslag), nooit in Incognito-modus, nooit lege/whitespace-queries. Search-UI toont recents bij lege query; tik voert de zoekopdracht uit.

### Shorts double-tap-like

- Dubbeltik op Shorts schakelt like in/uit via het bestaande like-pad van de Shorts-speler (eerst inspecteren welk pad bestaat; **geen** endpoint verzinnen — als er geen like-pad is, eerlijke blocker in code + rapportage in plaats van een nep-actie).
- Hart-animatie alleen zonder Reduce Motion; haptic alleen via bestaande `GestureHaptics`-patronen indien elders gebruikt. Single-tap play/pause (window-level UITapGestureRecognizer) mag niet breken: dubbeltik-detectie via recognizer-afhankelijkheid (`require(toFail:)` of teltelling) met gedocumenteerde vertraging op single-tap als die onvermijdelijk is — inspecteer eerst hoe de huidige tap-afhandeling in elkaar zit.

## 2. Acht agents — strikte eigenaarschap

| Agent | Scope | Exclusieve bestanden |
|---|---|---|
| **pinch-tos** (PRIO) | `PinchZoomPolicy` (Core) + TOS pinch/pan/reset + zoom-JS; swipe-down uit bij zoom | `GesturePolicy.swift` (Core), `TOSPlayerView.swift`, `TOSPlayerStateDetectionJS.swift`, tests |
| **pinch-avplayer** (PRIO) | AVPlayer CATransform-zoom/pan/reset + dubbeltik-arbitrage volgens dezelfde policy | `PlayerView+Lifecycle.swift`, `PlayerView+AVLayer.swift`, tests |
| **ws4-streamsource** (PRIO) | `StreamSource`-protocol + `HLSManifestParsing`-extractie uit Fallback, gedragsidentiek | `PlaybackViewModel+Fallback.swift`, nieuw `HLSManifestParsing.swift` + `StreamSource.swift`, tests |
| **downloads-queue** | Pauzeer/hervat/herprobeer + concurrency-instelling + FIFO | `AppSettings.swift`, `VideoDownloadService.swift`, `DownloadStore.swift`, `DownloadsView.swift`, tests |
| **history-search** | Zoek/filter/bulk-delete in geschiedenis | `LibraryView.swift` (alleen history-sectie), `LocalWatchHistoryStore.swift` (exact pad zoeken), tests |
| **search-history** | `SearchHistoryStore` (Core) + recents-UI in Search | nieuw `SearchHistoryStore.swift` (Core), `SearchView.swift`, `SearchSupportViews.swift`, tests |
| **shorts-like** | Dubbeltik-like + hartanimatie op Shorts | `ShortsPlayerView.swift`, `ShortsPlayerView+Overlay.swift`, `ShortsEmbedPlayerViewModel.swift` (alleen like-wiring), tests |
| **docs-qa-w15** | Smoke §10, release-notes W15, README + XCUI-append (alleen deterministisch) | `docs/how-to/device-smoke-checklist.md`, `TUFEIN-RELEASE-NOTES.md`, `README.md`, bestaande UITest-bestanden (append) |

**Verboden:** catalogus (i18n centraal door integrator), `project.pbxproj` (behalve integrator-bump bij release), entitlements, `AmbientBackdropView.swift`, nieuwe UITest-bestanden, `xcodebuild` tijdens parallel werk, vaste sleeps, endpoints verzinnen, `PlaybackViewModel+Fallback.swift` door iedereen behalve **ws4-streamsource**, `AppSettings.swift` door iedereen behalve **downloads-queue**, `AccessibilityID.swift` (literals flaggen; integrator centraliseert).

## 3. Integratie & release

1. Cherry-pick per agent; **pinch-tos** eerst (policy-bron voor pinch-avplayer).
2. Integrator: AccessibilityID-literals centraal registreren, `just lint-baseline` indien nodig, i18n-agent (EN/NL + alle talen, bewezen route; gtx → fallback `clients5.google.com/translate_a/t` bij 429).
3. Integrator bumpt naar **2.3.0 (build 31)** vóór de poort.
4. Poort: `just ci` + `just build` + `just build-macos` + `just build-tvos` + signed device-build; versiebewijs uit gebouwde app.
5. **Push main → tag v2.3.0 → zip → GitHub-release → installatie op Stefan's iPhone.**

## 4. Definition of Done ("no mistakes")

- [x] Pinch-zoom werkt in TOS én AVPlayer (default 1.0 = W14-gedrag, hele frame zichtbaar tot de gebruiker knijpt), reset bij videowissel/rotatie, swipe-down veilig tijdens pan.
- [x] WS4 stap 1: HLS-helpers geëxtraheerd met identiek gedrag + tests, `StreamSource`-protocol + pad-mapping gedocumenteerd, geen nieuwe fallback-branch.
- [x] Downloads: pauzeer/hervat/herprobeer + concurrency-limiet werken eerlijk; geschiedenis doorzoekbaar/filterbaar/bulk-wisbaar; zoekrecents werken en respecteren Incognito.
- [x] Shorts dubbeltik-like werkt via bestaand pad, play/pause intact.
- [x] `just ci` groen (2422/375) + alle builds groen; app toont **2.3.0 (31)**; gepusht; release live; iPhone bijgewerkt.

---

## 5. Uitvoeringsstatus W15 (20 december 2026)

Alle acht agents geïntegreerd op `main`. Integratiewerk: Incognito-fix voor Spotlight/App Intents-submits (`e59ea9f`), download-queue-identifiers centraal + concurrency-picker in Player-instellingen (`ab4bff9`), history-search-identifiers centraal (`ef285fb`). Definitieve poort: CI 2422/375 groen (1× parallel-flake in BrowseViewModel library-suite, geïsoleerd + volledige rerun groen), alle builds groen incl. tvOS-fix, versie 2.3.0 (31) bewezen, daarna push + tag + release.

| Agent | Resultaat | Commit op main |
|---|---|---|
| pinch-tos ⭐ | `PinchZoomPolicy` (Core) + TOS pinch/pan/reset via JS, swipe-down veilig tijdens zoom | `9749429` |
| pinch-avplayer ⭐ | CATransform-zoom op persistente host-laag, dubbeltik-arbitrage, resets bij mini/PiP/rotatie | `dc2b7e0` |
| ws4-streamsource ⭐ | `HLSManifestParsing` geëxtraheerd (43 karakterisatietests) + `StreamSource`-protocol, nul gedragsverandering | `29428a4` |
| downloads-queue | Pauzeer/hervat (Range alleen bij Accept-Ranges)/herprobeer + FIFO-concurrency (default 2) | `28ad553` + bedrading `ab4bff9` |
| history-search | Zoek/filter/datum-buckets/bulk-delete in LocalWatchHistoryStore + Library-history-UI | `014bc66` + IDs `ef285fb` |
| search-history | `SearchHistoryStore` naar cap-20 `@Observable` + Incognito-gate op alle submitpaden | `c9b81c4` + fix `e59ea9f` |
| shorts-like | Dubbeltik-like via gedeelde `LikeDislikeController`, hartburst, single-tap intact | `aaf18ca` |
| docs-qa-w15 | Smoke §10, release-notes, README + XCUI-append | `0676680` |
