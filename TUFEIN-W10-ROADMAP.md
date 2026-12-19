# TufeinTube — W10: laatste gaten dicht (PiP-failback, comment/playlist-acties, iconen aan)

- **Laatst bijgewerkt:** 19 december 2026
- **Basis:** W9 op `main` (`7d0f3ac` + tag `v1.2.2` verplaatst) — 1881 tests in 301 suites, alle builds groen, versie 1.2.2 (25) aantoonbaar in de app, nieuwste build op Stefan's iPhone en gestart.
- **Doel:** de resterende bekende gaten uit W2–W9 sluiten: PiP-start-faalpad netjes afhandelen, comment/playlist-acties alleen met geverifieerde endpointvormen implementeren, de dubbele stream-clientlijst in de fallback dedupliceren, overlay-a11y afmaken, Settings-zoekdekking auditen, embed-cadence verlagen en de alternatieve iconen daadwerkelijk activeren.

---

## 1. Bindende regels voor deze golf

- **Niets verzinnen:** comment-edit/delete/pin en playlist-bewerken worden alleen verstuurd als een echte endpointvorm uit broncode/empirische payloads is afgeleid (o.a. yt-dlp/InnerTube-publicaties). Anders: parser/UI-gating aanscherpen en het dode eindpunt eerlijk documenteren.
- **Fallback-bestand:** geen nieuwe branches in `PlaybackViewModel+Fallback.swift`; alleen de gedocumenteerde duplicatie (de 7-clientenlijst die tweemaal met de hand synchroon gehouden wordt) naar één definitie in `StreamMethodProbeSupport`.
- **Iconen:** de build-setting `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES` wordt door de integrator-achtige icoonagent toegevoegd aan de SmartTube-targetconfiguraties (Debug+Release) — exact één setting, verder geen pbxproj-wijzigingen; actool-bewijs verplicht.
- Catalogus/pbxproj (behalve icoon-setting)/entitlements/`AppSettings.swift`/`AccessibilityID.swift` blijven verboden terrein; geen `xcodebuild` tijdens parallel werk (icoonagent uitgezonderd voor zijn ene verificatiebuild); geen vaste sleeps in tests.

## 2. Acht agents — strikte eigenaarschap

| Agent | Scope | Exclusieve bestanden |
|---|---|---|
| **pip-failback** | Async `failedToStart` landt nu netjes op mini+Home (i.p.v. stil in fullscreen blijven hangen) in TOS én AVPlayer; één logregel per faalpad | `TOSPlayerViewModel+PictureInPicture.swift`, `PlayerView+AVLayer.swift` (PiPDelegate), `PlayerView+TopBar.swift` (alleen faalpad) |
| **comments-send** | Brononderzoek (web: yt-dlp/InnerTube) naar comment edit/delete/pin-endpointvormen; implementeren alleen bij geverifieerde vorm, anders parser-hardening + gedocumenteerd doodlopend spoor | `InnerTubeAPI+Comments.swift`, `CommentsController.swift`, `PlayerView+AuxViews.swift` (CommentRow callbacks), tests |
| **playlist-edit** | Brononderzoek naar playlist-beschrijving/cover-bewerken; zelfde bewijsregel; zo niet: alleen dekking/robustheid van headerparsering verbeteren | `InnerTubeAPI+Playlists.swift`, `PlaylistView.swift` (edit-UI alleen bij geverifieerde vorm), tests |
| **fallback-dedupe** | De tweevoudige 7-clientenlijst in `PlaybackViewModel+Fallback.swift` naar één definitie in `StreamMethodProbeSupport` halen; nul gedragsverandering, bestaande suites als vangnet | `PlaybackViewModel+Fallback.swift` (alleen deduplicatie), `StreamMethodProbeSupport.swift` |
| **overlays-a11y** | Resterende ontbrekende labels: CommentsOverlay/ChaptersOverlay close-knoppen + audit van alle `PlayerFeatures`-overlays | `PlayerFeatures/CommentsOverlayView.swift`, `PlayerFeatures/ChaptersOverlayView.swift`, `PlayerFeatures/CommentsController.swift` alleen indien nodig voor labels (anders onaangeroerd) |
| **settings-search-audit** | Elke `filter.includes(section,row:)`-string in Settings-secties moet in de zoekindex van `SettingsSection` staan; ontbrekende aanvullen + regressietest met gecureerde lijst | `SettingsSection.swift`, nieuwe test |
| **embed-cadence** | JS-polling-interval adaptief: `clearInterval` bij verborgen document (herstart bij zichtbaar), langzamere cadans bij gepauzeerd-buffering; cadence-pins meeverhuizen | `TOSPlayerStateDetectionJS.swift`, `TOSWebBridgePerfTests.swift` |
| **icons-activate** | `ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES` toevoegen aan SmartTube Debug+Release, builds verifiëren dat actool beide iconen insluit, picker-gedrag documenteren | `project.pbxproj` (alleen die setting, 2 configuraties), verificatierapport; geen andere pbxproj-edits |

## 3. Integratie & push

1. Cherry-pick per agent; icoon-setting-diff apart beoordelen (`git diff` op pbxproj moet alleen die regels tonen).
2. `just lint-baseline` indien nodig; i18n alleen als er nieuwe zichtbare strings bijkomen.
3. Poort: `just ci` + `just build` + `just build-macos` + `just build-tvos` + signed device-build; iconenbewijs uit gebouwde app (Assets.car bevat alternates / Info.plist toont CFBundleIcons).
4. **Push** main; installatie op Stefan's iPhone; eindrapport. Tag/release alleen als gebruiker dat vraagt.

## 4. Definition of Done

- [x] PiP-faalpad landt op mini+Home in beide spelers; comment delete/edit + playlist-beschrijving geïmplementeerd uit geverifieerde bronvormen; pin/privacy/cover eerlijk gedocumenteerd als endpoint-blockers met unblock-stappen.
- [x] Fallback-clientlijst: bewust níét gededupeerd (lijsten verschillen semantisch; WS4 §5); overlay-a11y compleet; Settings-zoekdekking 98/98 getest.
- [x] Alternatieve iconen actief in de build (`Assets.car` bevat Mono+Midnight; kiesbaar in Instellingen → Interface na herinstallatie).
- [x] CI groen (1917/308) + alle builds groen; gepusht; iPhone bijgewerkt; versie 1.2.2 (25) in gebouwde app.

---

## 5. Uitvoeringsstatus W10 (19 december 2026)

Alle acht agents afgewerkt en geïntegreerd op `main`. Twee eerlijke uitkomsten: **fallback-dedupe gestopt** (de twee clientenlijsten verschillen semantisch — echte dedupe vereist het WS4 StreamSource-ontwerp; niets gewijzigd) en **comment-pin blijft geblokkeerd** (geen publieke sender gevonden; delete/edit wél geïmplementeerd uit geverifieerde bronvormen).

| Agent | Resultaat | Commit op main |
|---|---|---|
| pip-failback | Async PiP-falen landt op mini+Home (pure policy + delegate-wiring) | `8ab00f5` |
| comments-send | Delete+Edit versturen geïmplementeerd uit bronbewijs (Koda/limusic/StreamTube/OmegaTube); Pin gedocumenteerd geblokkeerd + unblock-capture gespecificeerd | `cd3a076` |
| playlist-edit | Beschrijving bewerken geïmplementeerd (YouTube.js-bewijs); privacy/cover geen verifieerbare vorm → gedocumenteerd | `6575462` + IDs `bb003a9` |
| fallback-dedupe | **Gestopt, niets gewijzigd** — lijsten verschillen inhoudelijk/semantisch; WS4 StreamSource is de echte route | — |
| overlays-a11y | Overlay-controls gelabeld (close/chapters/retry), identifiers byte-identiek | `975ee35` |
| settings-search-audit | Zoekdekking 95/98 → 98/98 (Focus Mode + Service Health waren onvindbaar) | `067146a` |
| embed-cadence | JS-polling: verborgen = timer stop, gepauzeerd = 1000ms, spelen = 250ms | `4ea9a4d` |
| icons-activate | Mono/Midnight actief in build (actool-bewijs in `Assets.car`) | `071521f` + comment `3d5b967` |
