# TufeinTube — W8: swipe-down wordt een echte pop-up (+ talen elders vandaan)

- **Laatst bijgewerkt:** 19 december 2026
- **Basis:** W7 op `main` (`063c9d2`) — 1797 tests in 289 suites, alle builds groen, gepusht, nieuwste build op Stefan's iPhone en gestart.
- **Gebruikerswens (bindend):** "De swipe-down is okay, maar het moet popup worden." → swipe-down opent voortaan de **Picture-in-Picture pop-up** (zwevend venster boven andere apps) als primaire uitkomst; de in-app mini-player blijft alleen terugval als PiP echt niet kan starten.
- **Talen:** de 15 overige talen (nu 275/1055 keys) worden via een **andere vertaalbron** gevuld — de `translate.google.com`-endpoint van het oude script geeft al drie ronden HTTP 429. Alleen complete, placeholder-veilige vertalingen; nooit Engels als nepvertaling.

---

## 1. Pop-up specificatie (bindend)

- **Trigger:** swipe-down in de volledige speler (TOS én AVPlayer), losgelaten voorbij dezelfde drempels als W7 (≥90pt of ≥800pt/s), met dezelfde intentie-/zone-arbitrage (`SwipeDownIntent` uit W7).
- **Primair:** start PiP-pop-up.
  - TOS: bestaande AVKit video-call transplant (`TOSPlayerViewModel+PictureInPicture`) programmatisch starten vanuit de gesture-release; lukt dat niet (geen controller/bron), dan terugval hieronder.
  - AVPlayer: bestaande `pipController.startPictureInPicture()` vanuit dezelfde release; idem terugval.
- **Terugval:** bestaande `minimize()` naar mini-player (ongewijzigd gedrag uit W7), met één logregel die zegt waarom PiP niet startte.
- **Herstel/sluiten:** bestaande PiP-restore-paden ongewijzigd (tik op pop-up → terug naar app; systeem-sluitknop → bestaand stopgedrag). Geen nieuwe PiP-engines (ADR-0007 blijft staan).
- **Shorts:** ongewijzigd (top-zone dismiss uit W7; Shorts-PiP blijft embed-beperking, gedocumenteerd).
- **Simulator:** PiP wordt daar niet ondersteund — de terugvalroute is daar dus het verwachte gedrag en de XCTest-bewijzen blijven de W7-mini-playerasserties + nieuwe unit-decisiontests.

## 2. Acht agents — strikte eigenaarschap

| Agent | Scope | Exclusieve bestanden |
|---|---|---|
| **popup-tos** (PRIO) | TOS swipe-down → PiP-pop-up primair, mini-terugval; startpoging + één verklarende logregel; modifier-API ongewijzigd hergebruiken | `TOSPlayerView.swift`, `TOSPlayerViewModel+PictureInPicture.swift`, `SwipeDownToMiniModifier.swift` (alleen doc/API-opmerking dat `onMinimize` nu PiP-minimize betekent) |
| **popup-avplayer** (PRIO) | AVPlayer idem: PiP starten vanuit release, mini-terugval; pipController-aanmaakvoorwaarden hergebruiken | `PlayerView+Lifecycle.swift`, `PlayerView+TopBar.swift` |
| **popup-host** | RootView-overlayhost voor de pop-up/mini-laag: positie/safe-area zodat terugval-mini en herstel-flow schoon blijven in sidebar- én tab-modus | `RootView.swift` (alleen mini-player overlaysecties) |
| **popup-drag** | Mini-player (terugval) als zwevende pop-up binnen de app: versleepbaar over het scherm, snapt naar hoeken, bovenop content; WKWebView-transplant in TOS-mini onaangeroerd | `MiniPlayerView.swift`, `TOSMiniPlayerView.swift` |
| **gesture-policy2** | Core-beslissing `PopupStartDecision` (PiP-beschikbaar + intent → `.startPiP` / `.fallBackToMini`) puur + getest; bestaande `SwipeDownIntent` ongewijzigd | `SmartTubeIOSCore/GesturePolicy.swift`, nieuwe tests |
| **languages-fill** | Catalogus: eerst alternatieve endpoint-probe (`translate.googleapis.com` unofficial), terugval MyMemory; placeholdertokens als in `translate_strings.py` beschermen; per taal pas schrijven als de taal volledig kan; rapportage per taal | alleen `Localizable.xcstrings` (+ temp script buiten repo) |
| **qa-popup** | Bestaande UITest-bestanden: W7-swipe-tests aanvullen met pop-up-asserties waar simulator/PiP het toelaat (anders eerlijke skip-reden), plus unit-decisiontests in pakket | `PlayerAndMiniPlayerUITests.swift`, `TOSPlayerIOSUITests.swift` (append), nieuw pakkettestbestand |
| **docs-release** | Smoke-checklist pop-upsectie, README/release-notes W8-teksten, roadmapstatussen — alleen docs | `docs/how-to/device-smoke-checklist.md`, `TUFEIN-RELEASE-NOTES.md`, `README.md` |

**Verboden:** `AccessibilityID.swift`, `AppSettings.swift` (geen nieuwe instellingen — gedrag is vast zoals gespecificeerd), catalogus door anderen dan languages-fill, pbxproj/entitlements, `PlaybackViewModel+Fallback.swift`, nieuwe UITest-bestanden, `xcodebuild` tijdens parallel werk, ADR-0007/0008 overtreden (geen AVPlayer-handoff voor TOS, geen Shorts-standby).

## 3. Integratie, push & release

1. Cherry-pick per agent zodra hij meldt; `swift build` na elke golf.
2. Integrator: talenresultaat verifiëren (`xcstringstool generate-symbols` schoon, placeholderparity), statusnotities bijwerken.
3. Volledige poort: `just ci` + `just build` + `just build-macos` + `just build-tvos` + signed device-build groen.
4. **Push** `main`; **tag `v1.2.2`**; reproduceerbare zip; `gh release create v1.2.2` met zip + notes (W7/W8-secties); installatie op Stefan's iPhone.
5. Eindrapport: wat de pop-up nu doet, talendekking per taal (eerlijk), resterende maintainer-stappen (versiebump blijft Xcode UI).

## 4. Definition of Done

- [ ] Swipe-down start PiP-pop-up in TOS én AVPlayer (met mini-terugval + log), Shorts ongewijzigd veilig.
- [ ] Mini-player is versleepbaar als zwevende pop-up binnen de app (terugvalpad voelt als pop-up).
- [ ] Talen: elke taal is óf volledig gevuld óf eerlijk gerapporteerd als onvoldoende bron — geen nepvertalingen.
- [ ] CI + alle builds groen; gepusht; v1.2.2-release live met zip; iPhone bijgewerkt.
