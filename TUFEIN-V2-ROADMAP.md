# TufeinTube V2.0 — enorm groots: downloads, transcripten, Shorts-comments, alles compleet

- **Laatst bijgewerkt:** 19 december 2026
- **Basis:** v1.3.0 op `main` — 2021 tests in 322 suites, alle builds groen, release live, nieuwste build op Stefan's iPhone en gestart.
- **Versie:** bump naar **2.0.0 (build 27)** staat in deze basis.
- **Belofte:** de laatste grote featurekloven dichten — downloads eindelijk aan, Shorts met comments, transcripten lezen en springen, ondertitelvertaling, ambient-sfeer, geschiedenis-import — en releasen als v2.0.0.

---

## 1. Acht agents — strikte eigenaarschap, geen overlap

| Agent | Feature | Exclusieve bestanden |
|---|---|---|
| **downloads-enable** ⭐ | `ENABLE_DOWNLOADS` aanzetten voor het SmartTube-target (Debug+Release), Info.plist-keys herstellen (foto-bibliotheek, Live Activities), bitrot in downloadcode fixen, builds bewijzen | `project.pbxproj` (alleen die setting), `SmartTubeApp/Info.plist`, download-exclusieve bestanden (`VideoDownloadService`, `DownloadsView`, `DownloadStore`, `DownloadLiveActivity`, widget-embed indien nodig) |
| **shorts-comments** | Comments-knop + sheet op Shorts (hergebruik `CommentsOverlayView` + `CommentsController`), laden/replies/liken via bestaande paden | `ShortsPlayerView+Overlay.swift`, `ShortsPlayerView.swift` (alleen comments-wiring), nieuw `ShortsCommentsSheet.swift` indien nodig, tests |
| **transcript-viewer** | Transcript-sheet op de watch page: caption-events als tekst met timestamps, tik = seek, zoeken in transcript | `TOSWatchPageView.swift`, nieuw `TranscriptView.swift`, `InnerTubeAPI+Player.swift` (timedtext-fetch), tests |
| **ambient-player** | Ambient-sfeer achter de TOS-speler/watchpage: geblurde thumbnail-gloed, Reduce-Motion-veilig, alleen waar eerlijk uit thumbnail-data | `TOSPlayerView.swift`, nieuw `AmbientBackdropView.swift`, tests indien pure logica |
| **history-import** | Google Takeout `watch-history.json` importeren naar lokale geschiedenis (parser + merge zonder duplicaten), vanuit Diagnostics/About | `DiagnosticsService.swift`, `AboutSettingsSection.swift`, `LocalWatchHistoryStore.swift` (merge-API), tests |
| **dearrow-local** | Lokale DeArrow-override per video (eigen titel/thumbnail lokaal opslaan en toepassen in kaarten/watch) | nieuw Core `DeArrowLocalOverrides.swift`, `DeArrowPresentation.swift`, `VideoCardView.swift` (alleen override-menu/display) |
| **caption-translate** | AVPlayer-ondertitels vertalen: timedtext-`tlang`-talen als kiesbare varianten in de caption-picker | `CaptionsManager.swift` (Core), `PlayerView+PickerOverlays.swift` (alleen caption-sectie), tests |
| **docs-qa-v2** | Smoke-checklist v2-secties (downloads, transcript, voice, shorts-comments), release-notes 2.0.0, README-featurelijsten | `docs/how-to/device-smoke-checklist.md`, `TUFEIN-RELEASE-NOTES.md`, `README.md` |

**Verboden:** catalogus (i18n volgt centraal), entitlements, `PlaybackViewModel+Fallback.swift`, `AppSettings.swift`, `AccessibilityID.swift` behalve door **shorts-comments** indien nodig voor nieuwe IDs (elders bestaande constanten/literals), ADR-0007/0008 overtreden, nieuwe UITest-bestanden, `xcodebuild` tijdens parallel werk (downloads-agent uitgezonderd voor zijn verificatiebuilds), bestaande downloads-juridische parkeerplaatsrespect: dit is een persoonlijke build; documenteer in release-notes eerlijk dat downloads een gebruikersverantwoordelijkheid zijn.

## 2. Integratie & v2.0.0-release

1. Versie 2.0.0 (27) staat al in de basis.
2. Cherry-pick per agent; downloads-diff (pbxproj) apart beoordelen.
3. Integrator: nieuwe AccessibilityID-literals centraal registreren, `just lint-baseline` indien nodig, i18n-agent (EN/NL + alle talen via de bewezen gtx-route).
4. Poort: `just ci` + `just build` + `just build-macos` + `just build-tvos` + signed device-build; versiebewijs 2.0.0 (27) uit gebouwde app.
5. **Push main → tag v2.0.0 → zip → GitHub-release → installatie op Stefan's iPhone.**

## 3. Definition of Done ("no mistakes")

- [x] Acht features geïntegreerd zonder regressies; downloads aan en bouwbewijs groen op iOS+macOS+tvOS (`DownloadsView`/`VideoDownloadService` in de binary).
- [x] `just ci` groen (2107/332) + alle builds groen; gebouwde app toont **2.0.0 (27)**.
- [x] Catalogus compleet: **alle 16 talen 1134/1135 keys** (nieuwe V2-strings via alternatieve bron gevuld).
- [x] Gepusht; v2.0.0-release live met zip; iPhone bijgewerkt; roadmapstatussen bijgewerkt.

---

## 5. Uitvoeringsstatus V2 (19 december 2026)

Alle acht agents afgewerkt en geïntegreerd. Downloads is door de integrator geactiveerd na het bewezen blokkade-punt van de agent (vlag in SwiftPM-package + target + widget): iOS/macOS/tvOS bouwen groen mét downloads aan; `DownloadsView`/`VideoDownloadService` staan in de gebouwde binary. Integrator-registraties: transcript + DeArrowLocal AccessibilityIDs centraal. Definitieve poort: CI 2107/332 groen, alle builds groen, versie 2.0.0 (27) bewezen, daarna push + tag + release.

| Agent | Resultaat | Commit op main |
|---|---|---|
| downloads-enable ⭐ | Geblokkeerd op package-vlag → integratoractiveerde (Package.swift-defines + target/widget-vlaggen + plist-keys); builds groen, binary-bewijs | `9255e52` |
| shorts-pip ⭐ | Portrait PiP-pop-up via AVKit-transplant (active-only, ADR-0008 intact) | `e1d8f4f` |
| shorts-comments | Comments-knop + sheet op Shorts (paging-veilig gegate) | `e7532eb` |
| transcript-viewer | Zoekbaar transcript met tap-to-seek (timedtext json3-parser) | `278afd4` + IDs `d3094ff` |
| ambient-player | Thumbnail-gloed (480px bucket, 32pt blur, 0.5 opacity) achter TOS-speler | `0ea571f` |
| history-import | Takeout-parser + merge (dedupe, 300-cap) + About-importknop | `010b15e` |
| dearrow-local | Lokale overrides (precedentie lokaal > community > origineel) op kaarten | `e0822a4` + IDs `daf27a7` |
| caption-translate | Vertaalde caption-sporen via `tlang` in AVPlayer-picker | `b18fd71` |
| docs-qa-v2 | Smoke §8 (a–k) + W2.0-release-notes/README | `e38f876` |
