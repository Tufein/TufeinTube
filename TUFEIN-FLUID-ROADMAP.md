# TufeinTube — Fluid Roadmap (golf W3): sneller, vloeiender, adaptiever

- **Laatst bijgewerkt:** 17 december 2026
- **Basis:** golf W2 op `main` (`3c86725`) — 1413 tests in 229 suites, alle builds groen, nieuwste build op Stefan's iPhone geïnstalleerd en gestart.
- **Relatie:** [`TUFEIN-2.0-ROADMAP.md`](TUFEIN-2.0-ROADMAP.md) blijft de masterplanning; dit document bevat de concrete vervolggolf **W3** met acht parallelle agents.
- **Thema:** alles **beter en vloeiender** — geen nieuwe losse knoppen, maar merkbaar sneller scrollen/laden, automatisch herstel bij netwerkverlies, een echt adaptieve iPad, consequente design tokens, volledige speler-toegankelijkheid, instelbare watch-acties, livechat-polling en bredere platformintegratie.

---

## 1. Wat "vloeiender" concreet betekent in W3

1. **Feed voelt direct:** thumbnails decoderen buiten de UI-thread, gecoalesceerd en annuleerbaar; cellen loggen niet per verschijning; prefetch blijft begrensd.
2. **Netwerkverlies is geen doodlopende straat:** de app kent online/offline, toont een rustige banner en probeert feeds/speler automatisch opnieuw zodra het netwerk terug is — begrensd, zonder retry-loops.
3. **iPad is eersteklas:** `TabView` gebruikt op iOS 18+ de systeem-`.sidebarAdaptable`-stijl in regular width (iPhone compact blijft tabbalk), met toetsenbordnavigatie en behoud van alle bestaande tab-/miniplayer-/UI-testpaden.
4. **Eén visuele taal:** resterende hardcoded kleuren/fonts/animaties op hoofdschermen migreren naar `DesignTokens`/`AppTheme`; reduce-motion wordt overal gerespecteerd.
5. **Speler is volledig bedienbaar zonder te kijken:** elke icon-only knop in AVPlayer/TOS/miniplayers heeft een VoiceOver-label met statuswaarde; AccessibilityID's lopen via het centrale register met byte-identieke waarden.
6. **Watch page wordt van jou:** de actiebalk is instelbaar (volgorde + zichtbaarheid per actie, bestaande instellingen migreren veilig), en livechat pollt netjes door met continuation-token en backoff in plaats van alleen handmatig vernieuwen.
7. **Platform voelt overal hetzelfde:** Spotlight kent ook "Verder kijken", de widget krijgt meer families/fallbacks, Safari-extensie kan direct naar Watch Later/queue sturen, Siri-routes blijven App Group-vrij.

### Vastgehouden keuzes (ongewijzigd)

TOS-embed blijft de standaardspeler op iOS (ADR-0006); AVPlayer alleen fallback/tvOS/macOS. Geen `project.pbxproj`-edits, geen App Group-entitlements, geen nieuwe branches in `PlaybackViewModel+Fallback.swift`, geen `Localizable.xcstrings`-edits door uitvoeringsagents (centrale i18n volgt na integratie), Swift 6 strict concurrency met `@MainActor @Observable`, `SmartTubeIOSCore` Foundation-only.

---

## 2. Werkstromen W3 (acht agents, strikte file-eigenaarschap)

Elke agent werkt in een eigen worktree op een eigen branch vanaf `main`, bouwt alleen de eigen bestanden, schrijft tests en commit met Conventional Commits. Agents draaien **geen** `xcodebuild`/`just build` (gedeelde derived-data lock); verificatie gebeurt met `swift build` + gerichte `swift test --filter` in het package. Integratieagent draait daarna `just ci`, alle builds, EN/NL-i18n, signed device-build, installatie op Stefan's iPhone en de release-zip.

| Agent | Scope | Roadmap-ID's | Exclusieve bestanden (alleen deze agent) |
|---|---|---|---|
| **perf-fluid** | Thumbnail-decodering off-main + coalescing/cancel, i.p.v. 1080px vaste decode kleinere/display-aware decode waar veilig, per-card logoverhead weg, prefetch-throttling behouden, diagnostische hit-ratio zichtbaar maken | ENG-04, PL-01 | `CachedAsyncImage.swift`, `ThumbnailFillView.swift`, `VideoCardView.swift` (alleen perf-deel), nieuwe perf-tests |
| **network-resilience** | `NetworkStatusMonitor` (`NWPathMonitor`, injecteerbaar), offline/online-banner, auto-retry feeds bij terugkeer netwerk | S3, PL-01, UX-03 | Nieuw `Services/NetworkStatusMonitor.swift`, nieuw/common network-bannercomponent, `BrowseView.swift`, `SearchView.swift`, `LibraryView.swift` |
| **adaptive-ipad** | `.sidebarAdaptable` (iOS 18+, availability-guard), toetsenbordnavigatie tabs/speler via bestaande notificaties, hover-effecten waar veilig, miniplayer-inzet blijft werken in sidebar-modus | UX-07, S5 | `RootView.swift` (alleen `MainTabView`), `AppEntry.swift` |
| **design-fluid** | Semantische tokens/typografie uitbreiden, Home/Channel/Playlist/ShortsCard migreren van hardcoded kleuren/fonts/animaties naar tokens + reduce-motion | UX-01, UX-08 | `DesignTokens.swift`, `HomeView.swift`, `ChannelView.swift`, `PlaylistView.swift`, `ShortsCardView.swift` |
| **accessibility-player** | VoiceOver-labels + statuswaarden op alle icon-only spelerknoppen, 44pt targets, raw AccessibilityID-literals in spelers naar centrale constanten (byte-identiek) | UX-06 | `AccessibilityID.swift`, `PlayerView+ControlElements.swift`, `PlayerView+PickerOverlays.swift`, `TOSMiniPlayerView.swift`, `MiniPlayerView.swift`, `PlaylistPickerSheet.swift`, `TOSPlayerView.swift` (alleen labels/IDs) |
| **playback-fluid** | Reconnect-retry-beleid (puur, getest, begrensd), TOS/AVPlayer herstel bij netwerk-terug, veilige teardown; advertentiemetingprotocol als doc | PL-01, PL-02, PL-06, PL-11 | `FeedFeedbackNotifications.swift` (nieuwe `.networkDidBecomeAvailable`), `PlaybackViewModel*.swift` (bestaande, geen Fallback-branches), `PlayerView+Lifecycle.swift`, `TOSPlayerViewModel*.swift`, `TOSPlayerStateStore.swift`, nieuw `docs/how-to/tos-ad-measurement.md` |
| **watch-extra** | Instelbare watch-actiebalk (volgorde/zichtbaarheid met migratie + settings-UI), livechat-polling met continuation/timeout/backoff, pause/resume-clean lifecycle | YT-04, YT-07 | `AppSettings.swift`, `WatchPageSettingsSection.swift`, `TOSWatchPageView.swift`, `LiveChatController.swift`, `TOSLiveChatSection.swift`, `LiveChatModels.swift`, `InnerTubeAPI+LiveChat.swift` |
| **platform-next** | Spotlight "Verder kijken", widget accessory-families + nette fallback, Safari-extensie context-acties naar URL-routes, Siri-route-tests | ECO-02, ECO-03, S5 | `SpotlightIndexer.swift`, `SiriShortcuts.swift`, `SafariExtension/background.js`, `HomeFeedWidget.swift`, Core route/snapshot-tests |

**Verboden voor alle W3-agents:** `Localizable.xcstrings`, `project.pbxproj`, entitlements, `PlaybackViewModel+Fallback.swift`, nieuwe bestanden in app-targets/extensies/UITests, `xcodebuild`, vaste `Task.sleep`-delays in tests.

### Koppelafspraken (voorkomt integratieconflicten)

- Netwerkherstel-notificatie heet exact `.networkDidBecomeAvailable` (`Notification.Name("com.tufein.networkDidBecomeAvailable")`). `playback-fluid` definieert en consumeert haar; `network-resilience` post haar via de letterlijke naam zonder hetzelfde bestand te bewerken.
- Alleen `accessibility-player` bewerkt `AccessibilityID.swift`; andere agents hergebruiken bestaande constanten of laten nieuwe IDs als byte-compatibele literals staan voor de integratiepass.
- `RootView.swift` hoort uitsluitend bij `adaptive-ipad`; `network-resilience` start/stopt de monitor vanuit de eigen schermen (Browse/Search/Library) in plaats van RootView.
- `TOSWatchPageView.swift` hoort uitsluitend bij `watch-extra`; `design-fluid` en `accessibility-player` laten dit bestand ongemoeid.
- `VideoCardView.swift` hoort uitsluitend bij `perf-fluid`; andere agents voegen daar geen menu's/badges aan toe in W3.

---

## 3. Definition of Done W3

- [ ] Alle acht scopes geïntegreerd op `main` met Conventional Commits; conflicten handmatig opgelost.
- [ ] `just ci` groen (secrets, doc-links, format-check, lint-baseline alleen indien nodig vernieuwd, parallelle tests).
- [ ] `just build`, `just build-macos`, `just build-tvos` en signed iOS-device-build groen.
- [ ] Nieuwe UI-strings in EN + NL in `Localizable.xcstrings`; `xcstringstool generate-symbols` schoon.
- [ ] Nieuwste build geïnstalleerd en gestart op Stefan's iPhone; release-zip opnieuw gegenereerd.
- [ ] Roadmapstatussen bijgewerkt met eerlijke restpunten (o.a. toestelsoak/-meting, livechat-endpointverificatie op toestel, API-blocked acties, maintainer-versiebump).

---

## 4. Na W3 — volgende richtingen (bewust nog niet in deze golf)

- **S1 Smart Queue & Radio** en **S2 Focus-mode/feedcontrole** zodra de instellingen-/feedseams uit W2/W3 stabiel zijn.
- **S4 slimme overlays/statistieken** voor TOS (alleen data die de embed eerlijk levert).
- **Volledige adaptive root** meerdere kolommen op iPad en macOS-toetsenbordcommando's zodra de sidebarAdaptable-slice op toestel is gevalideerd.
- **PL-11 advertentiemeting** en **PL-01 soak** op Stefan's iPhone volgens het nieuwe meetprotocol; uitkomst bepaalt de README-claim.
- **Maintainer:** versiebump 5.6 → 1.2.1/buildnummer in Xcode UI, `nl` in `knownRegions`, alternatieve iconen activeren, tag `v1.2.1` + GitHub-release.
