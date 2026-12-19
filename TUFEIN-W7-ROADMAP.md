# TufeinTube — W7-roadmap: swipe-down naar pop-up, daarna alles strak

- **Laatst bijgewerkt:** 19 december 2026
- **Basis:** v1.2.1 op `main` (`4ceb3bc`) — 1710 tests in 283 suites, alle builds groen, GitHub-release live, nieuwste build op Stefan's iPhone.
- **Prioriteit #1 (expliciete gebruikerswens):** **swipe-down → pop-up venster.** In de volledige speler omlaag vegen moet de video voorspelbaar en fysiek naar de mini-player/pop-up brengen — met meebewegende animatie, drempel/velocity-terugvering, zonder te botsen met scrubben, volume/helderheid, swipe-navigatie of de controls-verdwijnlogica. Geldt voor TOS (standaard), AVPlayer én Shorts (via veilige zone), inclusief de overgang mini-player ↔ PiP.
- **Daarna:** de rest van deze roadmap (gesture-arbitrage, mini-player-gebaren, embed-idle-kosten, UI-tests) — agenten bepalen de details binnen hun scope.

---

## 1. De swipe-down pop-up specificatie (bindend voor alle swipe-agents)

**Gedeelde modifier-API** (één definitie wint bij integratie):

```swift
extension View {
    /// Interactive swipe-down-to-mini-player. The content follows the finger
    /// (vertical translation + subtle scale/corner radius); releasing past the
    /// threshold (≥ 90pt translation or ≥ 800pt/s downward velocity) calls
    /// `onMinimize()`; releasing below it springs back. Reduce Motion disables
    /// scale/translation animation (threshold-only dismissal).
    func swipeDownToMini(
        enabled: Bool,
        onMinimize: @escaping () -> Void
    ) -> some View
}
```

Gedragsregels:
- Alleen verticale intentie: horizontale drags (< 30% verticaal aandeel) en scrub-/volumegebaren krijgen voorrang (de bestaande overlay-gestures blijven leidend; de swipe-down grijpt pas bij duidelijke neerwaartse intentie).
- In landscape-volledig-scherm en in de iPad-watchpage-layout (regular width) blijft swipe-down naar mini-player werken; de watch-page-inhoud schaalt mee omlaag.
- Bij minimizen: bestaande `minimize()`-paden (TOS/AVPlayer state stores), geen nieuwe player-instanties, audio loopt door, PiP bij backgrounden blijft werken.
- Terugvering onder drempel: geen state-wissels, geen logs-spam.
- VoiceOver: vervangende knop blijft bestaan (bestaande minimize/back-knoppen); de gesture zelf is `accessibilityHidden` waar hij een knop dupliceert.
- UI-tests bewijzen: swipe-down → mini-player identifier zichtbaar; kleine swipe → speler blijft fullscreen.

---

## 2. Acht agents — strikte eigenaarschap

| Agent | Scope | Exclusieve bestanden |
|---|---|---|
| **swipe-tos** (PRIO) | Swipe-down-modifier (nieuwe gedeelde `SwipeDownToMiniModifier.swift`) + TOS-integratie (fullscreen + watchpage), `minimize()`-pad, terugvering, tests voor drempel/velocity (puur) | Nieuw `Views/Player/SwipeDownToMiniModifier.swift`, `TOSPlayerView.swift` (alleen gesture-attachment), `TOSPlayerStateStore.swift` (alleen indien nodig voor minimize-uitbreiding) |
| **swipe-avplayer** (PRIO) | Zelfde modifier-API lokaal toepassen op PlayerView (`bodyWithLifecycleModifiers`), minimizen naar bestaande mini-player, botsing met controls-hide vermijden | `PlayerView+Lifecycle.swift`, nieuw `PlayerView+SwipeDown.swift` (indien de gedeelde modifier nog niet bestaat is dit de integratiekopie — naam/API exact volgens §1) |
| **swipe-shorts** (PRIO) | Shorts: swipe-down alleen vanuit de bovenste zone (scroll/paging-conflictvrij) → sluit naar onderliggende tab met behouden staat; geen mini-player voor Shorts verzinnen, gedrag gedocumenteerd | `ShortsPlayerView.swift`, `ShortsPlayerView+Navigation.swift`, `ShortsPlayerView+Overlay.swift` |
| **pip-popup** | Pop-up-keten sluiten: swipe-down-minimize → background → auto-PiP; PiP-stop/herstel-logs opschonen; PiP-knop-labels compleet | `TOSPlayerViewModel+PictureInPicture.swift`, `PlayerView+ControlElements.swift` (alleen PiP-delen) |
| **gesture-policy** | Pure Core-arbitrage: vertical-intent-score, drempels, prioriteit t.o.v. scrub/volume/brightness/swipe-nav; `GesturePolicy`-uitbreiding + tests | `SmartTubeIOSCore/GesturePolicy.swift`, nieuwe tests |
| **miniplayer-gestures** | Mini-player popup-gedrag: swipe-up = uitklappen, swipe-down = stoppen/sluiten (met bevestigingslogica bestaand), horizontale drag = volgende/vorige via bestaande queue-paden indien veilig | `MiniPlayerView.swift`, `TOSMiniPlayerView.swift` |
| **embed-js-idle** | JS-zijdige idle-suppressie in de nieuwe `TOSPlayerStateDetectionJS` (polling pauzeren als video gepauzeerd is/achtergrond-tab), cadence-test mee-updaten | `TOSPlayerStateDetectionJS.swift`, `TOSWebBridgePerfTests.swift` |
| **qa-ui-swipe** | UI-tests in bestaande bestanden: swipe-down → mini-player (TOS iOS + AVPlayer), kleine swipe = geen dismiss, mini-player swipe-up = expand | `SmartTubeApp/UITests/PlayerAndMiniPlayerUITests.swift`, `TOSPlayerIOSUITests.swift` (alleen appenden) |

**Verboden:** catalogus/pbxproj/entitlements/`PlaybackViewModel+Fallback.swift`/`AppSettings.swift`/`AccessibilityID.swift` (bestaande constanten; nieuwe swipe-IDs als literals), nieuwe UITest-bestanden, `xcodebuild` tijdens parallel werk, vaste sleeps in tests, ADR-0008 standby re-enablen.

## 3. Integratie & push

1. Roadmap (dit document) is direct gepusht zodra W7 start.
2. Agents melden → cherry-pick per agent; dubbele modifier-definities bij swipe-tos/avplayer tot één exemplaar terugbrengen.
3. Kleine integratieklus: Settings-zoekwoorden voor "Action Buttons Order" aanvullen (openstaand uit W3).
4. `just lint-baseline` indien nodig; i18n-agent: EN/NL voor nieuwe strings + talenpoging alleen als de rate-limit weg is (anders eerlijk overslaan).
5. `just ci` + alle builds groen → **push main** → nieuwe build op Stefan's iPhone → eindrapport met behoud van release `v1.2.1` (code-push zonder nieuwe tag, tenzij gebruiker een nieuwe release vraagt).

## 4. Definition of Done

- [x] Swipe-down → mini-player werkt in TOS én AVPlayer (policy-/unit-tests groen; XCUI-tests compileren en skippen eerlijk in de simulator zonder live feed — toestelbewijs via `docs/how-to/device-smoke-checklist.md`), Shorts-zone-gedrag gedocumenteerd.
- [x] Acht scopes geïntegreerd; gedeelde modifier één exemplaar (dedupe-commit); CI groen (1797/289) + alle builds groen (incl. tvOS-guardfix voor de modifier).
- [x] Catalogus EN/NL bijgewerkt (1055 keys; talenvulling opnieuw geblokkeerd door HTTP 429 — geen nepvertalingen); gepusht naar `origin/main`; nieuwste build op iPhone.

---

## 5. Uitvoeringsstatus W7 (19 december 2026)

Alle acht agents zijn geïntegreerd op `main`. Integratievondsten: beide swipe-agents definieerden `swipeDownToMini` — samengevoegd tot één canonieke definitie (`SwipeDownToMiniModifier.swift`, TOS) met de AVPlayer-statics apart bewaard (`AVPlayerSwipeDownToMini`); de openstaande Settings-zoekwoord-fix ("Action Buttons Order") is door de integrator toegevoegd. Definitieve poort: CI 1797/289 groen, alle builds groen, push + iPhone-installatie gedaan.

| Agent | Resultaat | Commit op main |
|---|---|---|
| swipe-tos ⭐ | Gedeelde modifier + TOS-plaatsing (middenband boven scrubzone, watchpage volgt mee), 19 tests | `9391959` + dedupe `b46f0f7` |
| swipe-avplayer ⭐ | Zelfde API op PlayerView met intentie-lockout; oude niet-interactieve swipe-paden verwijderd | `e56e317` |
| swipe-shorts ⭐ | Top-zone (12%)-dismiss naar bestaande dismiss-pagina; paging elders onaangeroerd, 19 tests | `ed8fbf6` |
| pip-popup | JS-PiP-duplicaten gededupeerd, stuck-flag na document-reload gefixt, pending-JS blokkeert auto-PiP niet meer | `1962f13` |
| gesture-policy | Pure `SwipeDownIntent`-arbitrage in Core (scrub/houd/edge/horizontaal winnen), 18 tests | `886649a` |
| miniplayer-gestures | Pop-up: swipe-up uitklappen, swipe-down sluiten, VoiceOver-acties | `e085cec` |
| embed-js-idle | JS onderdrukt identieke ticks bij gepauzeerd/eindigd/verborgen; cadence-safety gepind in tests | `f123d1e` |
| qa-ui-swipe | 3 XCUI-tests: TOS/AVPlayer minimize + korte-swipe-negatief | `1a1d638` |
