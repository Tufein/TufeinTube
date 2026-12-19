# TufeinTube — W9: pop-up opent… en je landt op de hoofdpagina

- **Laatst bijgewerkt:** 19 december 2026
- **Basis:** v1.2.2 + versie-bump (project nu `MARKETING_VERSION 1.2.2`, build 25 — zie integratienoot onderaan)
- **Gebruikerswens (bindend):** "Wanneer de mini-speler in pop-up gaat, ga je terug naar de hoofdpagina om video's te kiezen." → Zodra swipe-down de pop-up (PiP) start — óf de mini-terugval verschijnt — navigeert de app naar **Home** zodat de gebruiker meteen verder kan kiezen, terwijl de pop-up blijft spelen.

---

## 1. Gedragsspecificatie (bindend)

Bij een geslaagde swipe-down-release (drempel gehaald, W7/W8-semantiek ongewijzigd):

1. **Pop-up gestart (PiP):** speler-state gaat naar mini (`minimize()`), de PiP-pop-up blijft zweven, én de app selecteert de **Home-tab** (bestaande `smartTubeOpenSection`-route; HomeView kiest zelf zijn sectie).
2. **Terugval (geen PiP mogelijk):** zelfde volgorde — `minimize()` naar mini-player + Home-tab selecteren.
3. **Herstel:** tik op de pop-up / uitklappen → fullscreen speler zoals voorheen; tab-keuze blijft staan waar de gebruiker was (Home), geen gedwongen refresh behalve bestaande herstelflows.
4. **Sluiten:** pop-up sluiten via systeem-✕ of mini-✕ → bestaand stopgedrag; Home-tab blijft gewoon staan.
5. **Geen navigatie-spam:** terugvering onder drempel, mislukte gestures en already-active PiP veroorzaken **geen** tabwissel. Navigatie gebeurt exact één keer per geslaagde swipe-release.
6. **Watch-page/landscape:** in liggend fullscreen en iPad-watchpage geldt hetzelfde (Home-tab in de onderliggende tabbalk).
7. **Shorts:** ongewijzigd (top-zone dismiss; geen tabforcering).

## 2. Acht agents — strikte eigenaarschap

| Agent | Scope | Exclusieve bestanden |
|---|---|---|
| **popup-home-tos** (PRIO) | TOS: na geslaagde pop-up-start (of terugval) `minimize()` + Home-navigatie, één keer, met bestaande logstijl | `TOSPlayerView.swift`, `TOSPlayerViewModel+PictureInPicture.swift` |
| **popup-home-av** (PRIO) | AVPlayer idem via TopBar-starthelper + Lifecycle-koppeling | `PlayerView+Lifecycle.swift`, `PlayerView+TopBar.swift` |
| **popup-nav-helper** | Eén gedeelde UI-helper `PopupHomeNavigator` (post bestaande section-notificatie, dedupe per swipe-release via timestamp/generation-input van aanroepers) + `FeedFeedbackNotifications`-notitie indien nodig | nieuw `Services/PopupHomeNavigator.swift`, `FeedFeedbackNotifications.swift` |
| **popup-restore** | Herstel/sluit-coherentie: PiP-terugkeer naar fullscreen/mini, tab blijft Home; mini-overlay in RootView blijft correct | `RootView.swift` (mini-overlaysecties), `TOSPlayerStateStore.swift` |
| **gesture-popup-home** | Core-beslissing uitbreiden: na `PopupStartDecision` de navigatie-actie als pure output (`.goHome`) + tests; bestaande API's compatibel | `GesturePolicy.swift`, nieuwe tests |
| **qa-ui-home** | Bestaande UITests: na swipe-down assert `tab.home` geselecteerd/bestaat terwijl mini/pop-up actief is (simulator = terugvalpad) | `PlayerAndMiniPlayerUITests.swift`, `TOSPlayerIOSUITests.swift` (append) |
| **release-docs** | Release-notes W9, README-versie/popup-zinnen, smoke-checklist home-returnstappen | `TUFEIN-RELEASE-NOTES.md`, `README.md`, `docs/how-to/device-smoke-checklist.md` |
| **version-verify** | Versie-bump verifiëren in gebouwde producten (Info.plist Debug/Release-simulator + device), resterende stale 5.6-verwijzingen in docs opsommen/fixen waar veilig (alleen docs) | alleen docs (`TUFEIN-README.md`, `docs/how-to/release.md` indien nodig) + verificatierapport; **geen** pbxproj-edits |

**Verboden:** catalogus, entitlements, `PlaybackViewModel+Fallback.swift`, `AppSettings.swift`, `AccessibilityID.swift`, nieuwe UITest-bestanden, `xcodebuild` tijdens parallel werk, ADR-0007/0008 overtreden.

## 3. Integratie & push

1. Versie-bump is door de integrator direct uitgevoerd en staat in deze basis (zie gitlog) — alle builds daarna tonen 1.2.2 (25).
2. Cherry-pick per agent; dubbele navigatie-calls tot één helper terugbrengen.
3. `just lint-baseline` indien nodig; i18n alleen als er nieuwe zichtbare strings bijkomen.
4. Poort: `just ci` + `just build` + `just build-macos` + `just build-tvos` + signed device-build; **versiebewijs** uit gebouwde `Info.plist`.
5. **Push** `main`; installatie op Stefan's iPhone; eindrapport. (Nieuwe tag alleen als gebruiker dat vraagt.)

## 4. Definition of Done

- [x] Swipe-down → pop-up/mini én Home-tab geselecteerd, precies één keer, in TOS én AVPlayer.
- [x] Herstel vanuit pop-up werkt als voorheen (restore-delegates bedraad naar fullscreen); Shorts ongewijzigd.
- [x] Versie 1.2.2 (25) aantoonbaar in gebouwde app; CI + alle builds groen; gepusht; iPhone bijgewerkt.
