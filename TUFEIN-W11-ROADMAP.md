# TufeinTube — W11: milestone naar laatste versie (1.3.0), vol met features

- **Laatst bijgewerkt:** 19 december 2026
- **Basis:** v1.2.2 (W10) op `main` — 1917 tests in 308 suites, alle builds groen, nieuwste build op Stefan's iPhone.
- **Opdracht:** "Milestone naar laatste versie, full stop gaan, gooi het vol met features, choose wisely, alle agents, make no mistakes." → W11 vult de app met de best gekozen resterende features, bump naar **1.3.0 (build 26)** en releaset als v1.3.0.

---

## 1. De featurekeuzes (bewust gekozen, geen overlap)

| Agent | Feature | Waarom deze |
|---|---|---|
| **shorts-pip** ⭐ | Shorts swipe-down (top-zone) opent een **PiP-pop-up** voor Shorts (portrait), met dismiss als terugval | Sluit de laatste pop-up-lacune; hergebruikt het bewezen TOS-transplantpatroon, ADR-0008 (geen standby-promotie) blijft staan |
| **comment-edit-ui** | Comment-bewerk-UI afmaken: editor-sheet in watch page + overlay, versturen via de W10-`editComment`-controllerpaden | W10 leverde de API; dit maakt hem vindbaar/bedienbaar (pin blijft geblokkeerd, gedocumenteerd) |
| **avplayer-stats** | AVPlayer "Stats for nerds"-overlay (pariteit met TOS-stats uit W4): resolutie/fps uit asset-tracks waar eerlijk beschikbaar, anders weglaten | Sluit de laatste stats-pariteitskloof |
| **voice-search** | Spraakgestuurd zoeken in `SearchView` (Speech-framework, on-device waar beschikbaar), mic-/speech-permissies in Info.plist, eerlijke fallback | Echte dagelijkse feature; simpele permissie-flow |
| **history-export** | Watch-history exporteren (JSON/CSV) vanuit Diagnostics, met redactie en bestaande file-exportpatronen | Privacy/data-portabiliteit; klein en compleet |
| **macos-playback-commands** | macOS-menu/commando's voor afspelen/pauzeren/seek die de speler echt bereiken (via notificatiebrug) | Sluit de W6-notitie "playback commands not reachable" op macOS |
| **queue-management** | Queue-beheer-UI: herschikken (move up/down via Core-API), gespeelde items wissen, shuffle-wachtrij — vanuit Library-queue-rij + watch-page-paneel waar veilig | Queue bestaat al rijkelijk; beheer ontbrak |
| **notification-history** | In-app notificatiegeschiedenis: recente uploadmeldingen bewaren en tonen (tik opent video), met wissen | Meldingen hadden geen geheugen; dit maakt ze navigeerbaar |

**Verboden:** catalogus/pbxproj (behalve de versie-bump op de basis, door de integrator)/entitlements/`PlaybackViewModel+Fallback.swift`/`AppSettings.swift` (bestaande instellingen hergebruiken; nieuwe persistente voorkeuren alleen via bestaande stores), `AccessibilityID.swift` behalve door **comment-edit-ui** (eigenaar deze golf), ADR-0007/0008 overtreden, nieuwe UITest-bestanden, `xcodebuild` tijdens parallel werk (behalve waar expliciet toegestaan), vaste sleeps.

## 2. Strikte file-eigenaarschap

| Agent | Exclusieve bestanden |
|---|---|
| shorts-pip | `ShortsPlayerView.swift`, `ShortsPlayerView+Navigation.swift`, `ShortsEmbedPlayerViewModel.swift`, nieuw `ShortsPiPController.swift`, tests |
| comment-edit-ui | `TOSWatchPageView.swift`, `PlayerView+AuxViews.swift`, `CommentsController.swift`, nieuw `CommentEditSheet.swift`, `AccessibilityID.swift`, tests |
| avplayer-stats | `PlayerView+Overlays.swift`, `PlaybackViewModel.swift` (alleen additieve read-only stats-props), nieuw `PlayerStatsOverlay.swift`, tests |
| voice-search | `SearchView.swift`, `SmartTubeApp/SmartTubeApp/Info.plist` (alleen usage-description keys), nieuw `Services/VoiceSearchController.swift`, tests |
| history-export | `DiagnosticsService.swift`, `DiagnosticsView.swift`, `LocalWatchHistoryStore.swift` (alleen export-API), tests |
| macos-playback-commands | `AppEntry.swift` (alleen macOS-scene), `PlayerView+Lifecycle.swift`, `TOSPlayerView.swift` |
| queue-management | `CurrentQueueStore.swift` (Core, additief), `LibraryView.swift`, nieuw `QueueManagementView.swift`, tests |
| notification-history | nieuw Core `ChannelNotificationHistoryStore.swift`, `ChannelNotificationService.swift`, nieuw `Views/Settings/NotificationHistoryView.swift`, `GeneralSettingsSection.swift` (alleen linkrij), tests |

## 3. Integratie & 1.3.0-release

1. Versie-bump naar 1.3.0 (build 26) staat al in deze basis (integrator, voorafgaand aan de agents).
2. Cherry-pick per agent zodra hij meldt; `swift build` na elke golf.
3. i18n-agent: EN/NL voor nieuwe strings (talen zijn compleet; nieuwe keys worden via dezelfde alternatieve bron in alle talen aangevuld als dat lukt, anders EN/NL + eerlijke rapportage).
4. Poort: `just ci` + `just build` + `just build-macos` + `just build-tvos` + signed device-build; versiebewijs uit gebouwde app.
5. **Push main → tag v1.3.0 → zip → GitHub-release met notes → installatie op Stefan's iPhone.**

## 4. Definition of Done ("geen fouten")

- [x] Acht features geïntegreerd; geen regressies (parallelle history-testflake geïsoleerd met eigen NotificationCenter + exacte poll-condities).
- [x] `just ci` groen (2021/322) + alle builds groen; gebouwde app toont **1.3.0 (26)**.
- [x] Catalogus compleet: **alle 16 talen 1101/1102 keys** (W11-strings via alternatieve bron aangevuld; placeholder-pariteit op de nieuwe keys 0 fouten).
- [x] Gepusht; v1.3.0-release live met zip; iPhone bijgewerkt; roadmapstatussen bijgewerkt.

---

## 5. Uitvoeringsstatus W11 (19 december 2026)

Alle acht agents geïntegreerd op `main`; integrator-wiring meegenomen (overlay edit/delete bedraad, gedeelde navigator in beide spelers, macOS TOS-next-callback + `.id(video.id)`). Definitieve poort: CI 2021/322 groen, alle builds groen, versie 1.3.0 (26) bewezen in gebouwde app, daarna push + tag + release.

| Agent | Resultaat | Commit op main |
|---|---|---|
| shorts-pip ⭐ | Portrait PiP-pop-up voor Shorts (AVKit-transplant, dismiss-terugval); standby hard uit (ADR-0008) | `e1d8f4f` |
| comment-edit-ui | Edit/delete live in watch page én overlays (integrator-bedraad); pin blijft geblokkeerd | `c5991f8` + `41fd36f` |
| avplayer-stats | Eerlijke AVPlayer-stats (resolutie/codec/bitrate alleen als gerapporteerd); legacy paneel verwijderd | `b6a1793` + `1bf1590` |
| voice-search | Mic-dictatie met on-device voorkeur + eerlijke permissieflow; Info.plist-keys toegevoegd | `6359657` + `38a1ef3` |
| history-export | JSON/CSV-export van lokale geschiedenis vanuit Diagnostics | `bfdafa8` |
| macos-playback-commands | ⌥⌘-menu: toggle/seek/next/prev (TOS-next bedraad door integrator; TOS-prev blijft iOS-history-gebonden) | `16a53e3` + `08648f2` |
| queue-management | Queue-sheet: herschikken/verwijderen/clear-played/shuffle + Core-API | `8dbca3f` + `ffea232` |
| notification-history | Laatste 100 meldingen bewaard + lijstweergave met tik-naar-video | `b4817bf` + `2cffaf0` |
