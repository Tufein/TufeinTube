# TufeinTube — W13: video vult het scherm + DeArrow/SponsorBlock 404-fix

- **Laatst bijgewerkt:** 19 december 2026
- **Basis:** v2.1.0 op `main` — 2246 tests in 356 suites, alle builds groen, nieuwste build op Stefan's iPhone en gestart.
- **Aanleiding (gebruiker, met screenshot):** (1) "Zet even de video layout helemaal op het scherm" — de TOS-video letterboxt met zwarte balken; (2) "DeArrow en Sponsorblock geven een 404, gelieve na te kijken."
- **Live verificatie door integrator (19 dec, curl):**
  - SponsorBlock `GET /api/skipSegments?videoID=…` → **404 "Not Found"** bij een video zonder segmenten = normaal API-gedrag; onze client gooit er een fout op (`SponsorBlockService.swift:57`) en Service Health telt het als uitval.
  - DeArrow: oud pad `/api/branding/<videoId>` → **400 "Hash prefix does not match format requirements"**; het nieuwe formaat `GET /api/branding/<eerste-4-hex-van-sha256(videoId)>` werkt en geeft een map per video-ID (afwezige entry = geen branding, geen fout). Host `dearrow.sponsor.ajay.app` resolvet niet meer — onze basis-URL is al `sponsor.ajay.app/api/branding` (`SponsorBlockService.swift:141`), alleen de padvorm is verouderd.
  - RYD werkt (200 met data) — geen actie nodig buiten de audit.

---

## 1. Video Fill specificatie (bindend)

- Nieuwe persistente voorkeur `VideoFitMode` (`.fit` / `.fill`), default `.fit` (huidig gedrag = geen regressie bij bestaande installaties).
- **TOS:** fill = embed-inhoud schaalt zodat de video het oppervlak vult (CSS-transform op de embed-container via het bestaande JS-kanaal), aspect-verhouding behouden, overschot wordt gecropt. Toggle in het speler-meer-menu + instelling in Player-instellingen; de stand blijft bij videowissel en herstart behouden.
- **AVPlayer:** fill = `videoGravity = .resizeAspectFill` op de player-layer, fit = `.resizeAspectFill`↔`.resizeAspect` volgens instelling, live toegepast.
- **Mini/PiP:** allebei erven ze de modus (PiP van de bronlaag; mini verandert niet van formaatlogica).
- Stats-overlays tonen de actieve pasvorm als rij ("Video Fit: Fill/Fit").

## 2. Acht agents — strikte eigenaarschap

| Agent | Scope | Exclusieve bestanden |
|---|---|---|
| **fill-tos** (PRIO) | `VideoFitMode`-instelling (Core) + TOS-fill via CSS-transform + menu-toggle; setting ook voor AVPlayer leesbaar maken | `AppSettings.swift`, `TOSPlayerView.swift`, `TOSPlayerStateDetectionJS.swift` (transform-JS), tests |
| **fill-avplayer** (PRIO) | AVPlayer-gravity volgens dezelfde instelling, live sync, PiP-erfenis documenteren | `PlayerView+AVLayer.swift`, `PlayerView+Lifecycle.swift`, tests |
| **services-404-fix** | SponsorBlock: 404 = geen segmenten (lege lijst, health = "no data" i.p.v. failure); DeArrow: migreren naar hash-prefix-endpoint + entry-selectie uit de map, afwezig = geen branding; tests met fixtures van de echte payloadvormen | `SponsorBlockService.swift`, `DeArrowService.swift`, tests |
| **health-reporting** | Service Health classificeert "geen data" (404-leeg) apart van echte uitval (5xx/timeout/DNS) voor SB/DeArrow/RYD; teksten in ServiceHealthView | `ServiceHealthStore.swift`, `ServiceHealthView.swift`, tests |
| **fill-stats-a11y** | Stats-rij "Video Fit" in beide stats-overlays; VoiceOver-labels voor de fill-toggle; resterende a11y rond fit | `TOSStatsOverlay.swift`, `PlayerStatsOverlay.swift`, `AccessibilityID.swift` (deze golf eigenaar), tests |
| **fill-settings-ui** | Player-instellingen: Video Fit-picker (Fit/Fill) met uitleg, zoekindex "Video Fit" | `PlayerSettingsSection.swift`, `SettingsSection.swift` (alleen deze rijen/keywords), tests |
| **qa-ui-fill** | Bestaande UITests: fill-toggle bestaat + instelling wisselt (persist) in TOS/AVPlayer-paden; Service Health toont geen valse 404-fouten (alleen als deterministisch te testen) | `TOSPlayerIOSUITests.swift`, `PlayerAndMiniPlayerUITests.swift`, `SettingsUITests.swift` (append) |
| **docs-w13** | Smoke-checklist (fill + service-health), release-notes W13 | `docs/how-to/device-smoke-checklist.md`, `TUFEIN-RELEASE-NOTES.md` |

**Verboden:** catalogus (i18n centraal), pbxproj/entitlements, `PlaybackViewModel+Fallback.swift`, nieuwe UITest-bestanden, `xcodebuild` tijdens parallel werk, vaste sleeps, DeArrow/SponsorBlock-endpoints verzinnen (alleen de live-geverifieerde vormen hierboven).

## 3. Integratie & release

1. Cherry-pick per agent; gedeelde `VideoFitMode` uit `AppSettings` (fill-tos) is de bron voor AVPlayer.
2. `just lint-baseline` indien nodig; i18n-agent: EN/NL + alle talen via de bewezen gtx-route.
3. Integrator bumpt naar **2.2.0 (build 29)** vóór de poort.
4. Poort: `just ci` + `just build` + `just build-macos` + `just build-tvos` + signed device-build; versiebewijs uit gebouwde app.
5. **Push main → tag v2.2.0 → zip → GitHub-release → installatie op Stefan's iPhone.**

## 4. Definition of Done ("no mistakes")

- [x] Fill-modus vult het scherm in TOS én AVPlayer (default Fit = huidig gedrag), instelling overleeft herstart.
- [x] SponsorBlock zonder segmenten en DeArrow zonder branding tonen **geen fout** meer (health: "no data"); DeArrow werkt via het hash-endpoint.
- [x] `just ci` groen (2298/363) + alle builds groen; app toont **2.2.0 (29)**; gepusht; release live; iPhone bijgewerkt.

---

## 5. Uitvoeringsstatus W13 (19 december 2026)

Alle acht agents geïntegreerd op `main`. Integratiewerk: gededupeerde `avGravity` (AuxViews blijft canoniek), Video Fit-toggle-ID centraal geregistreerd. Live-bewijs vooraf: SponsorBlock 404 = geen segmenten (curl), DeArrow oud pad 400 → hash-endpoint werkt. Definitieve poort: CI 2298/363 groen, alle builds groen, versie 2.2.0 (29) bewezen, daarna push + tag + release.

| Agent | Resultaat | Commit op main |
|---|---|---|
| fill-tos ⭐ | `VideoFitMode` als alias van bestaande `VideoGravityMode` (één voorkeur, legacy-picker blijft werken); CSS-transform-fill in TOS, menu-toggle | `8ace9fb` |
| fill-avplayer ⭐ | Gravity live volgens dezelfde instelling | `5649b22` + dedupe `fff8da4` |
| services-404-fix | SB 404 → lege lijst (gezonde "no data"); DeArrow → hash-prefix-endpoint + map-selectie | `8acb8cc` |
| health-reporting | `.noData`-status (blauw, "No data yet") i.p.v. rood falen; retry alleen bij echte fout | `ba31c7c` |
| fill-stats-a11y | Video Fit-rij in beide stats-overlays + centrale IDs | `ae0e11d` |
| fill-settings-ui | Video Fit-picker in Player-instellingen + zoekdekking | `696f754` + ID `fa030c4` |
| qa-ui-fill | 4 XCUI-tests (picker-persist, toggles, health-state) | `1d354ea` |
| docs-w13 | Smoke §9 + release-notes | `627be51` |
