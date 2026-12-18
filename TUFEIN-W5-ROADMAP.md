# TufeinTube — W5 “Optimaliseer alles”: glad, mooi, schoon, geen overlap

- **Laatst bijgewerkt:** 18 december 2026
- **Basis:** W4 Signature op `main` (`6f534de`) — 1632 tests in 264 suites, alle builds groen, nieuwste build op Stefan's iPhone geïnstalleerd.
- **Opdracht:** optimaliseer **alles** — elke laag (start, feeds, speler, instellingen, kanalen, architectuur, dode code, lintschuld) in één golf, met strikte bestandseigenaarschap zodat **niets overlapt**. Elke agent rapporteert tussendoor zodra hij klaar is en direct wordt geïntegreerd.
- **Mijlpaal van deze golf:** §4 Definition of Done volledig groen (CI + alle builds + zip + iPhone). Daarna stopt deze golf; verder werk alleen in opdracht.

---

## 1. Wat “alles geoptimaliseerd” concreet betekent

1. **Snelle start:** alleen het nodige gebeurt vóór de eerste interactie; zware/non-kritieke taken (Spotlight, widget, polling) starten pas na de intro en zijn annuleerbaar.
2. **Mooie, consistente oppervlakken:** alle hoofdschermen (browse, speler, instellingen/onboarding, kanaal/playlist/RSS) gebruiken semantische tokens voor kleuren/typografie; geen losse `Color.white/black`- of fixed-font-eilanden meer in de W5-scope.
3. **Overal toegankelijk:** icon-only knoppen hebben labels; speler-identifiers lopen via het centrale register; resterende literals in browse-schermen blijven byte-identiek (UI-tests veilig).
4. **Schone architectuur:** de twee grootste InnerTube-extensies worden mechanisch gesplitst zonder gedragsverandering; dode spike-/standby-/legacycode wordt verwijderd na aantoonbaarheidscheck.
5. **Minder lintschuld:** niet-lengte-baselineovertredingen in tests en `BotGuardClient` worden gefixt; baseline wordt bij integratie vernieuwd.
6. **Behouden:** TOS-default (ADR-0006), geen pbxproj-/entitlement-edits, geen nieuwe branches in `PlaybackViewModel+Fallback.swift`, geen catalogus-edits door uitvoeringsagents, Swift 6 `@MainActor @Observable`, Core Foundation-only.

---

## 2. Acht agents — strikte eigenaarschap (nul overlap)

| Agent | Scope | Exclusieve bestanden |
|---|---|---|
| **startup-fluid** | Launchpad gladstrijken: niet-kritieke taken uitstellen tot na intro/first-active (annuleerbaar), splash alleen waar nodig, signposts op launch→interactief; deep-link/pending-consumptie blijft vroeg en ongemoeid | `SmartTubeApp/Sources/AppEntry.swift`, `Views/Common/TufeinAnimatedSplashView.swift` |
| **surfaces-browse** | Home/Browse/Search/Library: resterende tokenmigratie, labels, body-render-efficiëntie (gefilterde lijsten niet per body-evaluatie opnieuw berekenen — cache in VM's), identifiers byte-identiek | `HomeView.swift`, `BrowseView.swift`, `SearchView.swift`, `SearchSupportViews.swift`, `LibraryView.swift`, `ShortsRowSection.swift`, `HomeViewModel.swift`, `BrowseViewModel.swift` (cache/filterdeel), nieuwe tests |
| **surfaces-player** | TOSWatchPage/TOSPlayer/miniplayers/AVPlayer-controls: tokenmigratie (94 fixed fonts-systembreed zit vooral hier), resterende labels, **AccessibilityID-migratie byte-identiek** voor deze bestanden | `AccessibilityID.swift`, `TOSWatchPageView.swift`, `TOSPlayerView.swift`, `TOSMiniPlayerView.swift`, `MiniPlayerView.swift`, `PlayerView+ControlElements.swift`, `PlayerView+Overlays.swift`, `PlayerView+AuxViews.swift`, `TOSStatsOverlay.swift` |
| **surfaces-settings** | Alle Settings-secties + Onboarding/AppLock/Privacy/SignIn/ChannelSwitcher: visuele consistentie met bestaande tokens, Dynamic Type, labels; geen nieuwe instellingen | `Views/Settings/*.swift` (alle secties + SettingsView), `OnboardingView.swift`, `AppLockView.swift`, `PrivacyPolicyView.swift`, `SignInView.swift`, `ChannelSwitcherView.swift` |
| **surfaces-channel** | Kanaal/Playlist/RSS/kaarten (`VideoCardView` alleen visueel/a11y, perf-pipeline onaangeraakt): tokens, labels, 44pt targets | `ChannelView.swift`, `PlaylistView.swift`, `PlaylistPickerSheet.swift`, `Views/RSS/*.swift`, `ShortsCardView.swift`, `VideoCardView.swift`, `DownloadsView.swift` |
| **core-split** | Puur mechanisch splitsen: `InnerTubeAPI+Social.swift` → comments/feedback in nieuwe extensionbestanden; `InnerTubeAPI+Channel.swift` → playlists/subscriptions in nieuw bestand. Nul gedragsverandering, bestaande suites als vangnet | `InnerTubeAPI+Social.swift`, `InnerTubeAPI+Channel.swift`, nieuw `InnerTubeAPI+Comments.swift`, nieuw `InnerTubeAPI+ChannelPlaylists.swift`, tests indien nodig |
| **deadcode-cleanup** | Aantoonbaar dode code weg: legacy `SmartTubeApp.swift` (ongebruikte struct in package), Shorts src-swap-spike (views + RootView-presentatie + bijbehorende UI-test), onbereikbare standby-promotie in Shorts (ADR-0008) — alleen na grep-bewijs, met testupdates | `SmartTubeApp.swift` (verwijderen), `ShortsEmbedSrcSwapSpike*.swift` (verwijderen), `RootView.swift` (alleen spike-presentatie), `ShortsPlayerView.swift`, `ShortsPlayerView+Navigation.swift`, `ShortsEmbedSrcSwapSpikeUITests.swift` (bestaand bestand aanpassen), `ShortsEmbedPlayerViewModelTests.swift` |
| **lint-debt** | Niet-lengte SwiftLint-overtredingen fixen in tests + `BotGuardClient` (closure-parameter-position, large-tuple → benoemd type): `identifier_name` (`e`/`i`), `redundant_type_annotation`, `empty_count`, `static_over_final_class`, `type_name` — baseline zelf NIET bewerken (integratie vernieuwt) | `Tests/SmartTubeIOSTests/**`, `BotGuardClient.swift` |

**Verboden voor iedereen:** `Localizable.xcstrings`, `project.pbxproj`, entitlements, `PlaybackViewModel+Fallback.swift`, `AppSettings.swift`, `DesignTokens.swift` (alleen bestaande tokens gebruiken; nieuwe tokenbehoeften rapporteren), nieuwe bestanden in app-targets/extensies/UITests, `xcodebuild`/`just build` tijdens parallel werk, vaste `Task.sleep`-delays in tests.

---

## 3. Integratie (na alle agents)

1. Cherry-pick per agent zodra hij meldt; conflicten handmatig oplossen.
2. `just lint-baseline` vernieuwen + commit; `just format-check` op alle gewijzigde bestanden.
3. i18n-agent: alle nieuwe strings EN + NL; daarna poging om met `translate_strings.py` de ontbrekende vertalingen voor de overige 15 talen additief bij te vullen (alleen als venv/netwerk beschikbaar is — anders eerlijk rapporteren).
4. `just ci` volledig groen; `just build`, `just build-macos`, `just build-tvos`, signed device-build.
5. Release-zip vanaf HEAD; installatie + launchpoging op Stefan's iPhone; worktrees opruimen; eindrapport.

## 4. Definition of Done (mijlpaal)

- [x] Acht scopes geïntegreerd met Conventional Commits; nul openstaande agentbranches.
- [x] `just ci` groen — **1662 tests in 272 suites**; alle vier builds groen (incl. HomeView-type-checkfix tijdens integratie); lint-baseline vernieuwd.
- [x] Catalogus bijgewerkt: EN/NL volledig voor W5 (1045 keys). Overige 15 talen: vulling geprobeerd maar door Google Translate rate-limits (HTTP 429) niet uitgevoerd — eerlijk gedocumenteerd, geen halve machinevertalingen geschreven.
- [x] Release-zip vers; nieuwste build op Stefan's iPhone geïnstalleerd.
- [x] Status bijgewerkt in dit document + `TUFEIN-FEATURE-ROADMAP.md` met eerlijke restpunten.

---

## 5. Uitvoeringsstatus W5 (18 december 2026)

Alle acht agents zijn geïntegreerd op `main`. Op verzoek van de gebruiker is halverwege geëscaleerd naar direct committen; twee scopes (browse-views, lint-tests) zijn daarna als vervolgopdracht vanaf de nieuwe `main` afgerond. Tijdens integratie is de package-build groen gebleven; definitieve poort: `just ci` 1662/272 groen, alle builds groen incl. een HomeView-type-checkfix (`0c2838c`).

| Agent | Resultaat | Commit op main |
|---|---|---|
| startup-fluid | Niet-kritiek werk (widget-attach, Spotlight, polling) uitgesteld tot na first-active, annuleerbaar; splash-timing puur getest (Reduce Motion = direct klaar) | `babe0af` |
| surfaces-browse | Browse/Home/Library lezen gecachte displaylijsten uit de VM's; tokenmigratie + labels afgerond in tweede ronde | `ca8ddc2` + `d8ca152` |
| surfaces-player | Tokenmigratie speler + AccessibilityID-register byte-identiek voor alle spelerbestanden | `5654fdf` |
| surfaces-settings | Settings/onboarding/sign-in op tokens, 44pt targets, Dynamic Type; identifiers byte-identiek | `516f782` |
| surfaces-channel | Kanaal/Playlist/RSS/kaarten op tokens + labels (79 identifiers geverifieerd identiek) | `264faa8` |
| core-split | Social 1236→519 regels (nieuw `+Comments` 724), Channel deels gesplitst (`+ChannelPlaylists`); puur mechanisch, build groen | `42c2871` |
| deadcode-cleanup | Legacy `SmartTubeApp`-struct, Shorts-spike en onbereikbare standby-promotie verwijderd (grep-bewijs); VM-standby-infrastructuur bewust behouden conform ADR-0008 | `b31f2b0` |
| lint-debt | BotGuardClient 21→0 targetovertredingen; testbestanden 128→5 (resterend: 1× tautologie-assert, 4× large_tuple buiten scope) | `06a5a22` + `2cb7c2a` |

**Restpunten:** i18n voor overige talen (scriptpoging loopt), definitieve CI/buildpoort na i18n, toestelverificatie van startup-deferral en oppervlaktewijzigingen, resterende lange-bestand-baselineposten (Fallback/TOS-WatchPage/PlayerView blijven groot; decompositie is vervolgwerk), overige `empty_count`/`large_tuple` in tests.
