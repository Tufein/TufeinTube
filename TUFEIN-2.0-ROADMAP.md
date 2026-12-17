# TufeinTube 2.0 — Masterroadmap: de beste app ooit

- **Laatst bijgewerkt:** 17 december 2026
- **Basis:** TufeinTube 1.2.x (GPL-3.0 fork van SmartTubeIOS)
- **Status van de vorige golf:** zie [`TUFEIN-FEATURE-ROADMAP.md`](TUFEIN-FEATURE-ROADMAP.md) §10 (1211 tests in 188 suites; iOS-simulator, macOS, tvOS en signed iOS-device-build groen).
- **Relatie tot de andere docs:** [`TUFEIN-ROADMAP.md`](TUFEIN-ROADMAP.md) blijft de bron voor fasen, kwaliteitslat en risico's; [`TUFEIN-FEATURE-ROADMAP.md`](TUFEIN-FEATURE-ROADMAP.md) bevat de feature-ID's en eerdere statusnotities. Dit document is de **masterplanning voor de volgende generatie**: alle resterende gaten, nieuwe signature-features en de concrete uitvoeringsgolf die nu met parallelle agents wordt gebouwd.

---

## 1. De belofte

> **TufeinTube moet de beste native YouTube-client voor iPhone en iPad zijn: sneller en rustiger dan de officiële app, completer dan de browser, privé by design, en mooi genoeg om elke dag te willen openen.**

"De beste app ooit" betekent voor ons niet zoveel mogelijk knoppen, maar:

1. **Onberispelijke playback** — openen, pauzeren, spoelen, roteren, minimaliseren, achtergrond, PiP, lock screen, AirPlay en netwerkverlies werken op een echt toestel, elke keer.
2. **Directe, vloeiende UX** — koude start binnen budget, 60 fps-feed, geen eeuwige spinners, duidelijke lege/fout/offline-toestanden, consistente motion en typografie.
3. **Volledige YouTube-pariteit** — home, abonnementen, zoeken, watch page, kanalen, playlists, comments, Shorts, live, meldingen, geschiedenis en multi-account voelen af.
4. **Power-user-kracht zonder rommel** — Vanced/ReVanced-opties, SponsorBlock, DeArrow, Return YouTube Dislike, gebaren, snelheden, thema's en privacy zitten op één logische plek.
5. **Eigen productidentiteit** — OLED/dark/light, Liquid Glass waar het past, design tokens, iconen, onboarding en Nederlandstalige/Engelse teksten die native aanvoelen.
6. **Toegankelijk voor iedereen** — VoiceOver, Dynamic Type, contrast, reduce-motion, toetsenbord/muis en iPad/Stage Manager zijn eersteklas.
7. **Vertrouwen en vakmanschap** — analytisch eerlijk (geen onbewezen advertentieclaim), privacy-first, GPL-naleving, reproduceerbare releases, groene CI, nul crashes in soak en een schone toestelcheck.

### Vastgehouden keuzes (niet opnieuw ter discussie)

- **Speler:** de TOS-embed (WKWebView) blijft de standaard op iOS; AVPlayer blijft alleen fallback (ADR-0006/0007). Geen aparte native/ad-free spelerinvestering.
- **Advertentievrij:** alleen claimen wat de embed aantoonbaar toelaat; de advertentiemeting (PL-11) bepaalt de README-formulering.
- **Distributie:** persoonlijke source-zip + Xcode-build (Personal Team), geen TestFlight/App Store-afhankelijkheid. De App Group-entitlement blijft uit zolang het Personal Team die niet kan ondertekenen.
- **Talen:** Engels én Nederlands zijn beiden volwaardig in scope.
- **Architectuur:** Swift 6 strict concurrency, `@MainActor @Observable`, Foundation-only `SmartTubeIOSCore`, geen handmatige `project.pbxproj`-wijzigingen, één definitie per constante/identifier, geen `Task.sleep`/vaste delays in tests.
- **TOS-embedgrenzen:** kwaliteit, captions/audiotracks, live-DVR en "Watch on YouTube" worden waar mogelijk benut en anders expliciet als embedbeperking gedocumenteerd — niet omzeild met een tweede spelerengine.
- **Parkeerstukken voor later:** live chat schrijven, watch party, CarPlay, Apple Watch-remote, Chromecast, native downloads en een betaald developeraccount zijn geen doel voor 2.0; ze staan in §8.

---

## 2. Kwaliteitslat: Definition of Awesome 2.0

Een release mag pas "klaar" heten als:

- [ ] **Builds:** iOS-simulator, macOS, tvOS én signed iOS-device-build slagen met 0 errors; geen nieuwe waarschuwingen in gewijzigde bestanden.
- [ ] **CI:** `just ci` is groen (secrets, doc-links, format-check, lint, parallelle unit tests).
- [ ] **Tests:** nieuwe Core/parser/viewmodel-logica heeft Swift Testing-tests; tests zijn parallel-safe en gebruiken geen vaste sleeps; UI-tests gebruiken `AccessibilityID` en `waitForExistence`.
- [ ] **Toestel:** de 20-punts rooktest uit `TUFEIN-ROADMAP.md` is op een echt toestel gelopen en vastgelegd; de nieuwe golf heeft een aparte toestelcheck (PiP, notificaties, AirPlay, achtergrond, multi-account).
- [ ] **Playback:** 1 uur soak, 10 minuten achtergrond, 20× minimaliseren/roteren en wifi↔5G-wissel zonder crash of audio-overlap.
- [ ] **UX:** geen kale spinners/lege schermen zonder uitleg; foutmelding met retry; offline begrijpelijk; reduce-motion en Dynamic Type gerespecteerd.
- [ ] **Toegankelijkheid:** elke icon-only knop heeft een VoiceOver-label; AccessibilityID's lopen via `AccessibilityID`; grote tekst breekt layouts niet.
- [ ] **Localisatie:** nieuwe en gewijzigde strings staan in EN én NL in `Localizable.xcstrings`; format placeholders blijven intact.
- [ ] **Performance:** koude start ≤ 2,5 s, eerste TOS-frame ≤ 4 s warm/≤ 7 s koud, feed 60 fps zonder hitch > 100 ms, geheugen stabiel over 15 min scrollen.
- [ ] **Architectuur:** geen nieuwe veelfile-branches in `PlaybackViewModel+Fallback.swift` (gebruik `StreamSource`); `SmartTubeIOSCore` blijft Foundation-only; geen `ObservableObject`/`@Published`/Combine/`DispatchQueue` in nieuwe code.
- [ ] **Release:** versie gelijk in project/About/README/release notes (maintainer-actie in Xcode UI), changelog bijgewerkt, reproduceerbare zip, `secrets-check` schoon, tag gezet.

### Meetbare budgetten

| Gebied | Budget | Meting |
|---|---|---|
| Koude start tot interactieve Home | ≤ 2,5 s (warm netwerk) | `os_signpost`/Instruments op toestel |
| Eerste video-frame TOS-speler | ≤ 4 s warm, ≤ 7 s koud | bestaande player-timinglogs |
| Feed-scroll | 60 fps, geen hitch > 100 ms | Instruments/benchmark |
| Geheugen | Stabiel over 15 min scrollen | Instruments + Diagnostics |
| Netwerkverlies | Fout + retry zichtbaar ≤ 2 s | vliegtuigmodus-rooktest |
| Crashvrij | 0 crashes in soak en 20× mini-player/roteren | toestel-log + Crashlytics (opt-in) |
| Release | 0 build-errors, CI groen vóór tag | `just ci` + alle builds |

---

## 3. Waar we nu staan (na de eerste grote golf)

**Bewezen groen:** `just ci` (1211 tests / 188 suites), `just build` (iOS-simulator), `just build-macos`, `just build-tvos`, signed iOS-device-build (`generic/platform=iOS`, team `87AUAV66A3`) en `scripts/release_zip.sh 1.2.1`.

**Volledig uitgewerkt in de vorige golf:** ENG-01/02/03/07, PL-03/05/10, YT-01/02, VX-01/02/03/04/08, UX-02/04, ECO-01/05 en de kern van Settings 2.0, onboarding, thema's, app-lock, Service Health, diagnostics, share/Safari-links, widgets, Siri-intents en Now Playing-coördinatie.

**Nog te sluiten gaten (de focus van deze roadmap):**

- **Speler:** PL-01/02/04/06/07/08/09/11 (toestelsoak, PiP-matrix, TOS-captions/audio, fallback-hardening, SponsorBlock-pariteit, Shorts-preload, live/DVR, advertentiemeting).
- **YouTube:** YT-03/04/05/06/07/08/09/10 (home-feedback/secties, watch-extra's, kanaal 2.0, comments acties, live, playlists, achtergrondmeldingen, multi-account).
- **Power-user:** VX-06 (custom speeds/TOS-kwaliteit/audio-only restpunten), VX-07 (alternatieve iconen).
- **UX:** UX-01/03/05/06/07/08 (designmigratie, empty/error-audit, NL-review, accessibility/Dynamic Type, adaptieve iPad/Stage Manager, contrast/OLED-audit).
- **Ecosysteem/platform:** ECO-02/03/04 (App Group-fallback, tvOS-intents, AirPlay-kiezer), ENG-04/05/06 (toestelmetingen, versie/tag, architectuur/performance).
- **Maintainer-acties:** versiebump 5.6 → 1.2.1/buildnummer in Xcode UI, tag `v1.2.1` + GitHub-release, App Group-capability (alleen met betaald team), formele toestel-rooktest en soak.

---

## 4. Release-trein 2.0

| Release | Thema | Kernresultaat | Exit-criteria |
|---|---|---|---|
| **v1.3 — Everyday Driver** | Snel, compleet, eigen | iPad/Stage Manager, live & watch-extra's, multi-account, achtergrondmeldingen, speler-power-user, parity-extra's, accessibility/performance | Alles in golf W2 hieronder geïmplementeerd + CI/builds groen; toestelcheck uitgevoerd |
| **v1.4 — Complete YouTube** | Voelt als de officiële app, maar beter | Live-chat/DVR-polish, comments-moderatie, kanaalzoeken/links, playlistcovers, home-sectiebeheer, meldingen-per-kanaal, Shorts 2.0 | Rooktest 20 punten + live/comment/playlist-scenario's groen op toestel |
| **v1.5 — Power-user volwassen** | Vanced/ReVanced-kracht | TOS-snelheid/kwaliteit/audio-instellingen, SponsorBlock volledige pariteit, DeArrow overal, custom gestures/shortcuts, diagnostics/performance | Geen regressies in playback; opties gedocumenteerd; 1-uur soak groen |
| **v2.0 — Signature** | Mooi, snel, overal | Volledige design-tokenmigratie, native NL-review, alternatieve iconen, iPad/macOS/tvOS-pariteit, widgets/Siri/Share/Safari, release 1.2.1+ | Definition of Awesome 2.0 volledig afgevinkt; tag + reproduceerbare zip + eerlijke release notes |

> Datums zijn streefdata, geen harde beloftes. Een YouTube-schemawijziging of Xcode-update kan altijd een hotfix voorrang geven; de volgorde en Definition of Awesome zijn leidend.

---

## 5. Volledige feature-catalogus en backlog

Legenda status: ✅ klaar · 🟡 deels/verifiëren · ⛔ open · 🔒 platform-/embedbeperking · 🅿️ geparkeerd.

### 5.1 Speler & betrouwbaarheid

| ID | Feature | Status | Wat er nog moet gebeuren | Gereed als |
|---|---|---|---|---|
| PL-01 | Playback hardening & soak | 🟡 | 1 uur soak, 10 min achtergrond, 20× mini/roteren en netwerk-switch vastleggen; bevindingen fixen | 0 crashes/audio-overlap; rapport in docs |
| PL-02 | PiP 2.0 | 🟡 | Shorts-portrait, mini-player, rotatie, inline herstel formeel doorlopen; één PiP-sessie per keer | Matrix groen + `[pip]`-logs schoon |
| PL-04 | Captions, audiotracks & audio-only | 🟡 | TOS-captions/audiotracks waar embed het toelaat; audio-only/trackkeuze TOS valideren; beperkingen documenteren | Taalkeuze/captions/audio-only werken of zijn expliciet gedocumenteerd |
| PL-06 | AVPlayer-fallback hardenen | 🟡 | Alleen bij fatale embed-fout, één audiostream, duidelijke fout + retry; geen nieuwe fallback-branches | Fallback-test + rooktest; TOS blijft default |
| PL-07 | SponsorBlock 2.0 | 🟡 | Undo/report/toast-pariteit op AVPlayer, kanaal-exclusies en offline cache valideren | Tests + toestelcheck; geen skip-lussen |
| PL-08 | Shorts 2.0 | 🟡 | Preload volgende, muten/loop onthouden, portrait-PiP valideren | 10× swipen zonder hapering; gedrag consistent |
| PL-09 | Live playback & DVR | ⛔ | Live-badge, live-rand, DVR/seek-indicator en live-status in speler/watch page; live chat read-only (zie YT-07) | Live video ≥ 10 min stabiel; seek werkt of is embedbeperking |
| PL-11 | Advertentiemeting TOS-embed | ⛔ | Meetprotocol start/mid-roll/banner + resultaat vastleggen; README-claim afstemmen | Resultaat in docs; claim klopt |

### 5.2 YouTube-pariteit

| ID | Feature | Status | Wat er nog moet gebeuren | Gereed als |
|---|---|---|---|---|
| YT-03 | Home & abonnementen 2.0 | 🟡 | Secties verbergen/ordenen, "niet geïnteresseerd"/kanaal verbergen met persistente feedback, offline/lege states | Feedback verbergt direct en overleeft herstart; feed herstelt netjes |
| YT-04 | Watch page 2.0 | 🟡 | End screens/playlistpaneel/"Watch on YouTube" waar embed het toelaat; instelbare actiebalk; live- en pinned-badges | Acties werken zonder dubbele knoppen; embedbeperkingen expliciet |
| YT-05 | Kanaal 2.0 | 🟡 | Bell-menu, zoeken binnen kanaal, banner/links en rijkere About-metadata | Bell-menu overleeft herstart; zoeken/playlists openen; About compleet |
| YT-06 | Comments 2.0 | 🟡 | Eigen reactie bewerken/verwijderen, pinned-status en moderatoracties waar API het toelaat; fout/offline-states | Acties werken met optimistische UI/rollback en tests |
| YT-07 | Live chat & live-badges | ⛔ | Read-only live chat-paneel op watch page (graceful hide bij API-fout), live-badges in feeds/kanaal | Chat toont live berichten of verbergt netjes; badges kloppen |
| YT-08 | Playlists 2.0 | 🟡 | Playlistcover/omschrijving, drag-reorder naast Move Up/Down, multi-add polish | Eigen playlists beheren cover/desc/volgorde; tests |
| YT-09 | Notificaties 2.0 | 🟡 | BGTask-registratie/refresh, permissie-onboarding, per-kanaal voorkeuren, badge/cleanup, pending deep link | Achtergrondpoll plant veilig; permissie-UI duidelijk; tik opent juiste video |
| YT-10 | Multi-account & sessies | ⛔ | Meerdere opgeslagen Google-accounts, wisselen, token-isolatie, account-scoped UI, uitloggen per account | Wisselen zonder herstart; tokens blijven gescheiden; tests |

### 5.3 Power-user / Vanced-features

| ID | Feature | Status | Wat er nog moet gebeuren | Gereed als |
|---|---|---|---|---|
| VX-06 | Snelheid, kwaliteit & audio-only | 🟡 | Custom-speed-editor in TOS-menu, per-kanaal snelheid, quality-memory, audio-only-instelling en live settings-propagatie in AVPlayer | Voorkeuren overleven video's/herstart; TOS-beperkingen gedocumenteerd |
| VX-07 | Thema's, OLED & iconen | 🟡 | Contrast/OLED-audit en alternatieve app-iconen (alleen als asset-catalog/Info.plist dit toelaat zonder pbxproj-edit) | Minimaal dark/light/OLED zonder contrastprobleem; iconen schakelbaar of gedocumenteerd |

### 5.4 Ontwerp, toegankelijkheid & lokalisatie

| ID | Feature | Status | Wat er nog moet gebeuren | Gereed als |
|---|---|---|---|---|
| UX-01 | Design system & motion | 🟡 | Resterende legacy hardcoded kleuren/fonts/animaties migreren naar tokens; motion respecteert reduce-motion | Hoofdschermen visueel consistent; tokens gebruikt |
| UX-03 | Empty/error/loading-states | 🟡 | Audit alle hoofdweergaven: uitleg + retry, geen kale spinners, offline-begrijpelijk | Auditlijst afgevinkt; tests/screenshots |
| UX-05 | Lokalisatie EN/NL | 🟡 | Alle nieuwe strings EN+NL; resterende hardcoded/ternary-strings; native review blijft mensenwerk | Catalogus 100% voor statische UI-strings; build zonder symbol-conflicten |
| UX-06 | Accessibility & Dynamic Type | 🟡 | Icon-only labels, AccessibilityID-migratie, Dynamic Type-audit, VoiceOver-rooktest | Alle nieuwe/gewijzigde views hebben labels; grote tekst breekt niet |
| UX-07 | Adaptieve iPad/Stage Manager | ⛔ | Adaptieve root (sidebar/kolommen), size classes, toetsenbord/muis, Stage Manager-layouts | iPad landscape/portrait/split view bruikbaar; iPhone ongewijzigd; tests |
| UX-08 | Contrast & thema-audit | 🟡 | Systematische audit van nieuwe oppervlakken in dark/light/OLED en verhoogd contrast | Geen onleesbare combinaties; checklist afgevinkt |

### 5.5 Ecosysteem, platform & engineering

| ID | Feature | Status | Wat er nog moet gebeuren | Gereed als |
|---|---|---|---|---|
| ECO-02 | Widgets & App Group-fallback | 🟡 | Fallback zonder App Group valideren/documented; widget-snapshot/deep links testen | Widgets werken of tonen duidelijke fallback; tests |
| ECO-03 | App Intents, Siri & Spotlight | 🟡 | tvOS-intents guards, extra Spotlight-domeinen (Watch Later/queue/already), Siri-shortcuts | Intents compileren op iOS/macOS/tvOS; tests |
| ECO-04 | Now Playing & AirPlay | 🟡 | TOS-AirPlay-kiezer, rijkere metadata, skip-intervals en live-status | AirPlay-kiezer in speler; metadata correct op lock screen |
| ENG-04 | Performance & diagnostics | 🟡 | Launch/first-frame-signposts, memory/disk/cache-diagnostics, meetprotocol op toestel | Budgetten meetbaar; 15 min scroll stabiel |
| ENG-05 | Releaseflow & versie | 🟡 | Maintainer: versiebump 5.6→1.2.1/build in Xcode UI, tag v1.2.1, zip + release notes; agents verifiëren checklist | About = releaseversie; tag + zip zonder secrets |
| ENG-06 | Architectuur & onderhoudbaarheid | 🟡 | Gerichte decompositie van grote files/fallback (WS4/WS5) zonder gedragswijziging; lint/format groen | Grote wijzigingen getest; metrics verbeteren |

### 5.6 Nieuwe signature-initiatieven (na golf W2)

- **S1 — Smart Queue & Radio:** "Speel volgende", voeg toe aan wachtrij, lokalere radio/aanbevelingen op basis van huidige video, wachtrij bewaren als playlist.
- **S2 — Focus-mode & feedcontrole:** thematische feedfilters (geen Shorts/premieres/live in bepaalde modi), rustiger home-layout, kanaal-/trefwoordregels.
- **S3 — Offline-first:** leesbare offline-cache voor home/abonnementen/geschiedenis, netwerkfout-banner met retry en preload van thumbnails/metadata.
- **S4 — Slimme speler-overlays:** hoofdstukken-timeline, SponsorBlock-samenvatting, DeArrow overal, statistieken-dashboard voor nerd-details.
- **S5 — Platformintegratie:** widgets voor Watch Later/queue, Siri "speel verder", Handoff-achtige deep links, macOS-toetsenbordcommando's en tvOS-focusflows.
- **S6 — Kwaliteitsbewaking:** automatische fixture-refresh, contracttests voor InnerTube-renderers, performance-benchmarks in CI waar mogelijk, gestructureerde diagnostics.

---

## 6. Golf W2 — nu uitvoeren met parallelle agents

Deze golf wordt direct na vaststellen van dit document gestart. Elke agent werkt in een eigen git worktree op een eigen branch vanaf `main`, houdt wijzigingen binnen de eigen scope, schrijft tests en levert een Conventional Commit op. Daarna worden alle commits geïntegreerd, worden conflicten handmatig opgelost en draaien we de volledige kwaliteitspoort: `just ci`, alle builds (iOS-simulator, macOS, tvOS, signed device) en zo nodig een toestelinstallatie.

| Agent | Scope | Roadmap-ID's | Belangrijkste exit-criteria |
|---|---|---|---|
| **iPad-ux** | Adaptieve root/iPad/Stage Manager, Dynamic Type/accessibility, empty/error-states, design/contrast-audit, alternatieve iconen verkennen | UX-07, UX-01/03/06/08, VX-07 | Adaptive layout zonder iPhone-regressies; labels/IDs toegevoegd; tests/builds groen |
| **Live-watch** | Live-badges/DVR-status, read-only live chat, end screens/playlistpaneel/Watch on YouTube, pinned/live-badges op watch page | PL-09, YT-04, YT-07 | Parser/services + UI met graceful fallback; unit tests; tvOS-safe |
| **Account-notify** | Multi-account/sessiebeheer, BGTask-notificaties, permissie-UI, per-kanaal voorkeuren, pending deep link | YT-10, YT-09 | Meerdere accounts wisselen met token-isolatie; BGTask geregistreerd/gescheduled; tests |
| **Player-power** | TOS custom speed/quality/audio-only waar mogelijk, SponsorBlock-pariteit, AVPlayer live settings, TOS AirPlay-kiezer, Shorts/PiP-polish | VX-06, PL-04/06/07/08, ECO-04 | Opties/pickers werken en overleven; tests; PiP/PiP-gedrag niet gebroken |
| **Parity-extra** | Home-feedback/secties/offline, kanaalzoeken/bell/links, comments badges/retry, playlistcover/desc/drag-reorder | YT-03/05/06/08 | Acties met optimistische UI/rollback; parser-tests; nette foutstates |
| **Ecosystem-platform** | App Group-vrije handoff voor Share/Siri via URL-routes, widget-snapshot polish, Spotlight-sync, tvOS/macOS-guards, tests | ECO-02/03 | Deep links werken zonder App Group; widget/Spotlight bijgewerkt; tests |
| **Diagnostics-perf** | Logger-subsystemen/redactie, cache-clear/stats, Service Health uitbreiden, monotone launch/first-frame/cache-signposts | ENG-04/06 | Veilige diagnostics; meetbare signposts; tests; geen secret-logs |
| **Integratie/i18n** | Na alle merges: conflictresolutie, EN/NL-catalogus, lint/format, alle builds/tests, roadmap-status, release-zip en toestelinstallatie | UX-05, ENG-05 | `just ci` groen; 4 builds groen; zip klaar; iPhone geïnstalleerd |

**Werkwijze per agent:** lees altijd `AGENTS.md`; geen `project.pbxproj`-edits; geen App Group-entitlements aanpassen; geen `Localizable.xcstrings` groots handmatig bewerken (strings worden na integratie centraal vertaald); geen nieuwe bestanden in `SmartTubeApp/Sources`, extensies of UITests zonder Xcode-projectactie (nieuwe package-bestanden worden automatisch opgepakt); tests met Swift Testing zonder vaste sleeps; wijzigingen klein en reviewbaar houden.

### Definition of Done voor golf W2

- [ ] Alle zeven agent-scopes zijn op `main` geïntegreerd met Conventional Commits.
- [ ] `just ci` groen (secrets, doc-links, format-check, lint, parallelle tests).
- [ ] `just build`, `just build-macos`, `just build-tvos` en signed device-build groen.
- [ ] Nieuwe UI-strings hebben EN + NL in `Localizable.xcstrings`; geen Swift-symboolconflicten.
- [ ] `TUFEIN-2.0-ROADMAP.md` en `TUFEIN-FEATURE-ROADMAP.md` hebben bijgewerkte statussen en eerlijke restpunten.
- [ ] Reproduceerbare zip opnieuw gegenereerd; nieuwste build op Stefan's iPhone geïnstalleerd.

---

## 7. Risico's en mitigatie

| Risico | Kans | Impact | Mitigatie |
|---|---|---|---|
| YouTube wijzigt InnerTube-renderers/endpoints | Hoog | Feed/zoeken/live/comments breken | Fixtures + contracttests, small parsers, duidelijke foutlogs, hotfix-flow |
| TOS-embed beperkt captions/audio/kwaliteit/DVR | Hoog | Features werken niet zoals verwacht | Alleen ondersteunde paden gebruiken; anders expliciet documenteren en UI verbergen |
| Parallelle agents raken dezelfde bestanden | Middel | Merge-conflicten/regressies | Eigen worktree + duidelijke file-eigenaarschap; conflicten handmatig; volledige CI na merge |
| Personal Team blokkeert App Group/BGTask-capabilities | Middel | Widgets/notificaties beperkt | Fallbacks behouden; BGTaskInfo.plist al aanwezig; capability alleen documenteren, geen entitlements toevoegen |
| `project.pbxproj`-hook blokkeert versiebump | Zeker | Releaseversie blijft 5.6 | Maintainer-actie in Xcode UI; release-docs/checklist klaarhouden |
| Testflakiness door globale state | Middel | CI onbetrouwbaar | Injecteerbare stores/NotificationCenter, polling op condities, geen vaste sleeps |
| GPL/merk/ToS-risico's | Middel | Juridische claims | Bron openbaar, disclaimers, geen YouTube-logo als eigen merk, persoonlijk gebruik |

---

## 8. Parkeerplaats / niet in 2.0

- Live chat schrijven, watch party/synchroniseren, CarPlay, Apple Watch-remote, Chromecast.
-原生 video/audio-downloads (blijft uitgecompileerd; juridische/opslagimpact).
- Een betaald developeraccount, TestFlight of App Store-distributie.
- Een tweede native spelerengine als default (ADR-0006/0007).
- Ad-blocking buiten wat de TOS-embed aantoonbaar toelaat.

---

## 9. Uitvoeringslog golf W2

*Deze sectie wordt tijdens en na de uitvoering bijgewerkt met commits, testresultaten, builds en restpunten.*

- [x] Verkenningsrapporten van de vier explore-agents verwerkt in de agentopdrachten.
- [ ] Roadmap gecommit en worktrees/branches aangemaakt.
- [ ] Zeven uitvoeringsagents gestart.
- [ ] Agents geïntegreerd op `main`.
- [ ] Lokalisatie EN/NL bijgewerkt.
- [ ] `just ci` + vier builds groen.
- [ ] Zip + toestelinstallatie + eindrapport.

---

## 10. Eerstvolgende maintainer-acties (buiten agentmacht)

1. **Xcode UI:** zet `MARKETING_VERSION` op `1.2.1` en verhoog het buildnummer voor het app-target; daarna tag `v1.2.1` en GitHub-release publiceren met `releases/TufeinTube-1.2.1.zip`.
2. **Toestel:** ontgrendel Stefan's iPhone en loop de 20-punts rooktest + nieuwe golfcheck (PiP, notificatiepermissie, AirPlay, multi-account) door; log bevindingen.
3. **Optioneel later:** betaald team + App Group-capability inschakelen als widgets gedeelde data echt nodig hebben; tot die tijd blijven fallbacks actief.
