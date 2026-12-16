# TufeinTube — volledige roadmap

> **Feature-roadmap:** zie [`TUFEIN-FEATURE-ROADMAP.md`](TUFEIN-FEATURE-ROADMAP.md) voor de ambitieuze featureplanning per release en pijler. Dit document blijft de bron voor status, fasen, kwaliteitslat en risico's.

- **Laatst bijgewerkt:** 15 december 2026
- **Huidige basis:** TufeinTube 1.2.x (fork van SmartTubeIOS, GPL-3.0)
- **Doel:** een betrouwbare, native SwiftUI YouTube-client voor iPhone/iPad met
  YouTube-pariteit, Vanced/ReVanced-achtige opties en een nette release/onderhoudsflow.
- **Platforms:** iOS 17+ (primair), iPadOS; macOS/tvOS alleen voor zover upstream
  dat al ondersteunt.

> Let op: in Xcode staat `MARKETING_VERSION` nog op **5.6** (upstream) en
> `CURRENT_PROJECT_VERSION` op 24, terwijl de Tufein-release Notes 1.2.x gebruiken.
> Versie gelijktrekken is een fase-0-taak.

## Vastgestelde keuzes (15 december 2026)

- **Speler:** de TOS-embed (WKWebView) blijft de standaard op iOS; de AVPlayer-route
  blijft alleen fallback. Er komt geen aparte native/ad-free spelerinvestering.
- **Distributie:** persoonlijke zip + Xcode-build (Personal Team). Geen TestFlight
  of App Store in deze roadmap; een betaald developeraccount is niet nodig.
- **Talen:** **Engels én Nederlands**, beide volledig in scope.
- **Scope:** **YouTube-pariteit én Vanced/ReVanced-opties** zijn beide in scope;
  de twee workstreams lopen parallel in plaats van elkaar op te volgen.

**Gevolg voor ad-free:** omdat de TOS-embed blijft, is "advertentievrij" alleen
gegarandeerd voor zover deze embed het toelaat. De eerstvolgende rooktest meet
of er advertenties verschijnen; daarna wordt de README-claim daarop afgestemd
(zonder de spelerkeuze opnieuw ter discussie te stellen).

---

## 1. Waar we nu staan

### 1.1 Statusoverzicht

Legenda: ✅ klaar · 🟡 gedeeltelijk / verifiëren · ⛔ ontbreekt · 🔒 platform- of embed-beperking

| Gebied | Status | Toelichting |
|---|---|---|
| Build & installatie | 🟡 | Swift 6-concurrencyfout in de lockup-parser is opgelost; de eerstvolgende Mac-build moet dit bevestigen. |
| Branding | ✅ | TufeinTube-naam, icoon, splash, donker thema, Liquid Glass, About-sectie, unieke bundle-ID's. |
| Google-login | ✅ | TV-device-flow, token-refresh, Brand Accounts wisselen, uitloggen. |
| Home-feed | ✅ | Home/Abonnementen geïnterlinieerd, shortsrij, kanaalfilter, paginering, views/datum op kaarten. |
| Abonnementen / kanalen / geschiedenis | ✅ | TVHTML5-feeds, kanaalavatars, kanaalstatistieken, kanaal-Videos/Shorts. |
| Zoeken | ✅ | Suggesties, zoekgeschiedenis en filters (sortering, uploaddatum, type, duur). |
| Watch page | ✅ | Titel, views/datum, kanaalstats, like/dislike, share (met tijdstip), save, queue, playlist, beschrijving met timestamps, hoofdstukken, SponsorBlock-tijdlijn, comments, Up next (met thumbnails; 2026 `image.sources`-formaat gefixt). |
| Speler | 🟡 | **Besluit: TOS-embed blijft default** (WKWebView), AVPlayer alleen fallback; HLS/DASH, **PiP/auto-PiP bij verlaten app in code** (AVKit-videocall-PiP via `AVPictureInPictureController`, PiP-knop, Settings-toggle), achtergrondaudio, snelheid, ondertitels/audiotracks, slaaptimer, loop/shuffle, mini-player, landschap fullscreen. Wacht op Mac-build + toestel-rooktest. |
| Advertentievrij | 🟡 | De TOS-embed kan advertenties tonen; de speler blijft ongewijzigd. De claim wordt na de rooktest gemeten en zo nodig genuanceerd; geen native ad-skip-traject. |
| Shorts | 🟡 | Feed, aparte speler en metadata; ads/gedrag en kwaliteit nog verifiëren. |
| SponsorBlock | ✅ | Per categorie skip/toast/nothing, undo, minimale lengte, kanaal-uitsluitingen, tijdlijn. |
| DeArrow | ✅ | Titel- en thumbnail-overrides via cache. |
| Return YouTube Dislike | ✅ | Community-dislikes + ratio-balk, schakelbaar in Settings, met cache/fallback. |
| Kanaalpagina | 🟡 | Stats + **tabs Videos/Shorts/Live/Playlists/About** in code; playlists openen in `PlaylistView`; About toont beschrijving/stats uit kanaalmetadata (geen joined-date/totaalviews). Wacht op Mac-build. |
| Abonneren op kanaal | 🟡 | **Subscribe/afmelden in code** op kanaalpagina en watch page (optimistische UI + rollback, status uit kanaalheader//next); bel-instellingen ontbreken nog; wacht op Mac-build/rooktest. |
| Playlists | 🟡 | Bestaande playlists bekijken, video toevoegen/verwijderen/kopiëren/verplaatsen; **nieuwe privéplaylist maken (met video), hernoemen en verwijderen** in de playlist-picker; **volgorde wijzigen** (Move Up/Down in PlaylistView). Lege playlist maken en beheer vanuit Library ontbreken nog. Wacht op Mac-build. |
| Comments | 🟡 | Eerste pagina + **meer pagina's laden** + **reply-threads** + **likes geven** (optimistisch, TV `perform_comment_action`, like-status uit TV-votes) + **sortering Top/Nieuwste** in code; echte like-counts uit toolbar-entities. Nog geen reacties plaatsen. Wacht op Mac-build. |
| Library | 🟡 | Subs, geschiedenis, playlists, RSS; een aparte "Liked videos"-sectie ontbreekt. |
| Notificaties | 🟡 | **Foreground-polling in code:** opt-in schakelaar; bij app-activering worden abonnementen/lokale follows via kanaal-RSS gepolled (15 min throttle, baseline zonder spam) en nieuwe uploads als lokale meldingen getoond. Geen achtergrond-push; tik op melding opent (nog) geen deep link. Wacht op Mac-build. |
| Live streams / live chat | 🟡 | Live video's kunnen afspelen; live chat, DVR en live-specifieke UI ontbreken. |
| Instellingen | ✅ | Uitgebreid: speler, interface, watch page, SponsorBlock, DeArrow, RYD, parental PIN, reset. |
| Lokalisatie | 🟡 | **Engels + Nederlands:** stringcatalogus volledig gevuld (361 keys, 360 NL; native review nodig). Relatieve datumlabels zijn nu locale-bewust via `RelativeDateTimeFormatter` (feed + watch page); “Scheduled:”-prefix en resterende hardcoded strings moeten nog. |
| Toegankelijkheid / iPad | 🟡 | Accessibility-ID's + VoiceOver-labels op icon-only knoppen (kaartmenu’s, TOS-topbalk, accountknop, comment-like/dislike, kanaalavatar). Dynamic Type, contrast en iPad/Stage Manager nog uitwerken. |
| Tests & CI | 🟡 | 1032 unit-tests in 154 suites; `swift test --parallel` / `just test-unit` is groen. `.github/workflows/pr.yml` heeft Xcode-detectie en iOS/tvOS/macOS-compilechecks; nog te bevestigen als groen op de Tufein-repo. |
| Distributie | 🟡 | **Besluit: persoonlijke zip + Xcode-build** (Personal Team), geen TestFlight/App Store. GitHub-repo bestaat maar is nog niet gevuld/getagd. |
| Documentatie | ✅ | README, release notes, architectuur en deze roadmap. |

### 1.2 Sterke punten om te behouden

- Echte native SwiftUI-navigatie en -layout; geen WebView als app-shell.
- Zeer complete watch page en instellingen voor een persoonlijke client.
- SponsorBlock/DeArrow/RYD als differentiators.
- Goede scheiding: `SmartTubeIOSCore` (Foundation-only modellen/API) en
  `SmartTubeIOS` (SwiftUI/player).
- Bestaande testcultuur (115 testbestanden) en uitvoerige documentatie.

### 1.3 Belangrijkste risico's nu

1. **Spelerkeuze is vastgesteld, maar embed-beperkingen blijven:** TOS is robuust
   tegen YouTube-blokkades, maar kan advertenties tonen en beperkt kwaliteits-/
   ad-skip-controle. Dit is geaccepteerd; alleen de claim en verwachtingen moeten
   kloppen.
6. **Performance (15 dec):** per-kaart prefetch op iOS uitgeschakeld (was tot 5 netwerkfetches per zichtbare kaart; de TOS-speler fetcht cache-first bij openen), thumbnails worden gedownsampled naar max. 1080px met pixel-accurate cachekosten, en dure JSON-logdumps in de feedparser zijn begrensd. Nog te meten op een echt toestel (Instruments).
7. **PiP op WKWebView (16 dec):** de eerdere WebKit-manier (`video.webkitSetPresentationMode('picture-in-picture')` via geëvalueerde JS) bleek op toestel niet te werken: `evaluateJavaScript` heeft op iOS geen user activation en WebKit weigert de PiP-aanroep. Vervangen door de publieke AVKit-videocall-PiP: `AVPictureInPictureVideoCallViewController` + `AVPictureInPictureController.ContentSource(activeVideoCallSourceView:contentViewController:)` met `canStartPictureInPictureAutomaticallyFromInline`. Tijdens PiP verhuist de WKWebView naar de view van de PiP-viewcontroller en zet Swift `window.__tufeinPiPHold`, zodat `stateDetectionJS` page-hidden-events maskeert en de `Document.prototype`-visibility-getters `visible` blijven melden; bij stoppen gaat de webview terug naar de host-container (full-screen of mini-player). Het PiP-venster volgt de beeldverhouding van de bronview (portrait Shorts → portrait PiP, landschap → landschap, 16:9-fallback), YouTube's chrome/overlays worden tijdens PiP verborgen (`.ytp-chrome-*` etc.), en de mini-player-broncontainer is 88×50 zodat de videocall-bron aan de gangbare ≥80×50-heuristiek voldoet. Na de webview-transplantatie naar PiP wordt WebKit-media ge-unsuspend en playback hervat; herstel zet de webview altijd terug in de host-container en de pauze/play-race (late `pauseAllMediaPlayback`) is afgevangen met een pause-taak, epoch en verifyPlay. Het PiP-venster blijft bij terugkeer boven de app zweven — tik op het PiP-venster om inline te herstellen (Element X-gedrag). Dit blijft op één engine (geen AVPlayer-handoff, conform ADR-0007) maar is nog niet op een echt toestel getest; de simulator ondersteunt geen PiP.
2. **Geen compile/CI in de agentomgeving:** elke build moet op de Mac worden
   bevestigd; zonder CI blijven regressies lang onopgemerkt.
3. **YouTube-schema's veranderen vaak:** TVHTML5/WEB-renderers kunnen zonder
   waarschuwing wijzigen (zoals de views/datum-bug van december).
4. **Third-party API's:** SponsorBlock, RYD en DeArrow kunnen tijdelijk uitvallen.
5. **Signing/distributie:** Personal Team + persoonlijke zip is de vaste route;
   extensies blijven optioneel. GPL-3.0 en YouTube-merk/ToS vragen om duidelijke
   kaders bij bredere distributie.

---

## 2. Kwaliteitslat en Definition of Done

Een release is pas "klaar" als:

- [ ] Xcode-build slaagt op iPhone + simulator met **0 errors** (waarschuwingen
      beoordeeld; geen nieuwe waarschuwingen in gewijzigde bestanden).
- [ ] Geen handmatige `project.pbxproj`-wijzigingen; synchronized folders blijven werken.
- [ ] `just format` en `just lint` slagen (of de bekende baseline is gedocumenteerd).
- [ ] Unit tests voor de gewijzigde Core/parser-code slagen; nieuwe fixtures waar nodig.
- [ ] Rooktest hieronder is op een echt apparaat uitgevoerd.
- [ ] 1 uur afspelen, 10 min achtergrond, 20× roteren/mini-player en een
      wifi↔5G-wissel zonder crash of audio-overlap.
- [ ] README/release notes bijgewerkt; versie en tag kloppen.
- [ ] Zip is reproduceerbaar, `testzip` OK, geen `.git`/secrets erin.
- [ ] Nieuwe UI-teksten staan in **EN én NL** (zodra de localisatie-infrastructuur er is).
- [ ] GPL-broncode staat openbaar (bij bredere distributie).

### Rooktest (elke release)

1. Koud starten, splash en feed laden.
2. Inloggen en kanaal wisselen (Brand Account).
3. Home, Abonnementen, Geschiedenis, Kanalen, RSS.
4. Zoeken + filters toepassen.
5. Video openen, afspelen, pauzeren, spoelen, snelheid wijzigen.
6. Like/dislike, RYD-ratio, share met tijdstip, opslaan in Watch Later.
7. SponsorBlock-skip + undo; DeArrow-titel/thumbnail.
8. Comments laden; beschrijving/timestamps; hoofdstukken.
9. Up next / swipe next; queue en playlist.
10. Shorts openen en sluiten.
11. PiP aan/uit; achtergrondaudio; lock screen/Control Center.
12. Mini-player minimaliseren, uitbreiden, sluiten.
13. Roteren, landschap fullscreen, terug naar portret.
14. Wifi uitzetten/tijdens playback wisselen; foutmelding en retry.
15. Instellingen: alle nieuwe toggles aan/uit; parental PIN; reset.
16. Kanaalpagina: stats, video's, shorts, follow/subscribe.
17. App naar achtergrond en weer terug (audio, UI-state).
18. Donker/licht thema en Dynamic Type (grote tekst).
19. Interface in het Nederlands controleren (na fase 4).
20. Zip/release-artifact en versienummer controleren.

---

## 3. Roadmap in fasen

### Fase 0 — Groene build & release 1.2.1 (nu, 1–3 dagen)

**Doel:** de huidige fixes veilig op je iPhone krijgen en een betrouwbaar
releasepunt maken.

| ID | Prio | Taak | Gereed als |
|---|---|---|---|
| T0.1 | P0 | Build groen krijgen na de `Sendable`-fix; eventuele resterende Swift 6-fouten oplossen. | Xcode: 0 errors op iPhone en simulator. |
| T0.2 | P0 | Rooktest uitvoeren (zie §2) op een echt apparaat. | Alle 20 punten doorlopen; bevindingen genoteerd. |
| T0.3 | P0 | Testsuite weer laten draaien: bestaande `just test-unit`-blokkade (macOS/TOS compile) oplossen of de Core-tests apart draaien. | Minimaal Core/parser-tests groen; nieuwe feed/RYD-tests groen. |
| T0.4 | P0 | Versie gelijktrekken: `MARKETING_VERSION` 5.6 → Tufein-semver (bijv. 1.2.1), buildnummer ophogen, About/README/notes gelijk. | About toont dezelfde versie als de release notes. |
| T0.5 | P0 | GitHub vullen: branch, README, roadmap, release notes, tag `v1.2.1`; zip opnieuw genereren. | `Tufein/TufeinTube` bevat de bron + tag; zip is reproduceerbaar. |
| T0.6 | P1 | Waarschuwingsbeleid: ongebruikte variabele in `InnerTubeAPI+Player.swift`, "recommended settings" en Run Script-output beoordelen. | Bewust geaccepteerd of opgelost; geen verrassingen meer. |

**Exit:** groene build, rooktest uitgevoerd, tag + zip klaar.

---

### Fase 1 — Stabiel dagelijks gebruik (1–2 weken)

**Doel:** playback en netwerkfouten zouden "gewoon moeten werken", ook na
langdurig gebruik en bij wisselende netwerken.

| ID | Prio | Taak | Gereed als |
|---|---|---|---|
| T1.1 | P0 | **TOS-speler handhaven (besluit):** meet op een echt apparaat of de embed advertenties toont, hoe kwaliteit/live werkt en waar de grenzen liggen. AVPlayer blijft alleen fallback; README/claim wordt op de meting afgestemd. | Meting vastgelegd; README-claim klopt; geen nieuwe native-spelerinvestering. |
| T1.2 | P0 | Playback-hardening: audio-overlap, dubbele mini-player, WKWebView-lifecycle, netwerkverlies, achtergrond/lock screen, PiP, Now Playing. | 1 uur soak + 10 min achtergrond + 20× minimaliseren zonder crash/audio-bug. |
| T1.3 | P1 | SponsorBlock-robuustheid: cache, undo, segmentgrenzen, kanaal-uitsluitingen en tests. | Bestaande + nieuwe SponsorBlock-tests groen; geen skip-lussen. |
| T1.4 | P1 | API-resilience: opgenomen JSON-fixtures voor tile/lockup/videoRenderer/next, contracttests en duidelijke logs bij schemawijzigingen. | Nieuwe rendererwijziging faalt in een test, niet stil in de feed. |
| T1.5 | P1 | Performance: thumbnail-cachegrenzen, launch-tijd, paginering, prefetch-throttling, geheugen op oudere toestellen (Instruments). | Geen geheugengroei bij 15 min scrollen; stabiele 60 fps-feed. |
| T1.6 | P1 | Fout-/offline-UX: duidelijke retry, geen eeuwige spinners, API-fouten niet als lege feed tonen. | Vliegtuigmodus toont begrijpelijke melding + retry. |
| T1.7 | P1 | Embed-pariteit voor kwaliteit/audio: gebruik het YouTube-kwaliteitsmenu waar de embed dat toelaat, "remember quality" alleen als het betrouwbaar kan, audio-only en ondertitelstijl documenteren. | Wat kan werkt; de rest staat expliciet als TOS-embedbeperking in de docs. |

**Exit:** dagelijks gebruik voelt stabiel; advertentiemeting gedaan en claim
afgestemd; API-fixtures beschermen de feed.

---

### Fase 2 — YouTube-pariteit (3–6 weken)

**Doel:** de app laten aanvoelen als de echte YouTube-app, niet als een
video-player met een feed.

| ID | Prio | Taak | Gereed als |
|---|---|---|---|
| T2.1a | P0 | **Abonneren/afmelden** op kanaalpagina en watch page (optimistische UI, foutrollback, echte status uit de API). | **In code gereed**; wacht op Mac-build + rooktest: in/uit abonneren en herstart. |
| T2.1b | P0 | **Bel-instellingen** (alleen meldingen / gepersonaliseerd / geen) naast de subscribe-knop. Vereist nog een ingelogde sample van de opaque `params`/`secondaryParams` van `notification/modify_channel_preference`. | Bell-menu werkt en overleeft herstart. |
| T2.2 | P1 | **Kanaalpagina-tabs:** Videos, Shorts, Live, Playlists, About; kanaalplaylists openen. | **In code gereed**; wacht op Mac-build + rooktest. About gebruikt kanaalmetadata; joined-date/totaalviews volgen later. |
| T2.3a | P1 | **Playlist maken (met video), hernoemen en verwijderen** via de playlist-picker (`playlist/create`, `playlist/delete`, `ACTION_SET_PLAYLIST_NAME`). | **In code gereed**; wacht op Mac-build + rooktest. Systeem-playlists (WL/LL) zijn beschermd. |
| T2.3b | P1 | **Playlist-volgorde wijzigen:** Move Up/Down in PlaylistView via `ACTION_MOVE_VIDEO_AFTER` (optimistisch, rollback bij fout), alleen voor eigen playlists. | **In code gereed**; wacht op Mac-build + ingelogde rooktest. |
| T2.3c | P1 | Playlistbeheer afronden: lege playlist maken vanuit Library (+), hernoemen/verwijderen vanuit PlaylistView-toolbar (eigen playlists), playlistcover/omschrijving. | **In code gereed**; wacht op Mac-build + rooktest. |
| T2.4a | P1 | **Comments-paginering:** "Load more comments" met echte tokens, deduplicatie en foutretry. | **In code gereed**; wacht op Mac-build + rooktest. |
| T2.4b | P1 | **Reply-threads:** "View N replies", antwoorden laden, "Show more replies", verbergen en retry; reply-counts en like-status uit toolbar-entities. | **In code gereed**; wacht op Mac-build + rooktest. |
| T2.4c | P1 | **Comment-likes + sortering:** like/unlike (ook op replies) via `comment/perform_comment_action` met protobuf-action, optimistische UI/rollback, en Top/Nieuwste-sortering via `sortFilterSubMenuRenderer`-tokens. | **In code gereed**; wacht op Mac-build + ingelogde rooktest. |
| T2.4d | P1 | **Reacties plaatsen + dislikes:** top-level composer (`comment/create_comment` met geconstrueerde protobuf-params), reply-composer (`comment/create_comment_reply` met server-params, fallback geconstrueerd), comment-dislike-toggle (type 4, tri-state met like) en dislike-status uit TV-votes. | **In code gereed**; wacht op Mac-build + ingelogde rooktest. |
| T2.5 | P1 | Zoekresultaten: kanalen en playlists als resultaattype, doorklikken en "did you mean". | Zoeken op kanaal/playlist werkt naast video's. |
| T2.6 | P1 | Library: "Liked videos" en geschiedenisbeheer (wissen, item verwijderen). | Liked-videos-sectie en wis-actie werken. |
| T2.7a | P2 | **Notificaties voor nieuwe uploads via RSS-polling (foreground):** opt-in in Settings, baseline per kanaal, max 3 meldingen per kanaal per poll, geen dubbele meldingen via seen-store. | **In code gereed**; wacht op Mac-build + rooktest (toestemmingsvraag). |
| T2.7b | P2 | Notificaties verfijnen: **per-kanaal dempen** (About-tab, alleen zichtbaar als meldingen aan staan), **badge-teller** voor nieuwe uploads (wordt bij openen van de app gewist) en tik-op-melding deep link zijn **in code gereed**. Optioneel achtergrond-pollen (BGTask) volgt later. | Inschakelbaar per kanaal; melding opent de video. |
| T2.8 | P2 | Live: live-badges, DVR/seek, read-only live chat, "live now" in abonnementen. | Live-video opent met stabiele playback en chatpaneel. |
| T2.9 | P2 | Watch page-uitbreiding: end screens, playlistpaneel en "watch on YouTube" waar de embed dit toelaat. | Functioneel of expliciet als embed-beperking vastgelegd. |
| T2.10 | P1 | **PiP/mini-popup bij verlaten app (AVKit-videocall-PiP):** TOS-speler bereidt op `willResignActive` de `AVPictureInPictureController` voor en iOS start automatisch het systeem-PiP-venster; de webview verhuist naar de PiP-viewcontroller (bij afwezig PiP-venster uitgesteld tot `didStart`) en playback wordt na de transplantatie ge-unsuspend en hervat (`resumePlaybackForPiP`). PiP-formaat volgt de beeldverhouding van de bron (Shorts portrait), YouTube-chrome verborgen tijdens PiP, herstel zet de webview altijd terug in de host-container (nooit superview-loos), pauze/play-race is beschermd met een pauseAllMediaTask + `playPauseEpoch` + verifyPlay, en het PiP-venster blijft boven de app zweven bij terugkeer (tik op het PiP-venster om inline te herstellen, zoals Element X). Verder mini-player-bron 88×50, PiP-knop in de spelerbalk en toggle in Instellingen > Player; `window.__tufeinPiPHold` + page-hidden-maskering/getter-patch tijdens PiP. | **In code gereed**; wacht op Mac-build + toestel-rooktest (simulator ondersteunt geen PiP). |

**Exit:** abonneren, kanaaltabs, playlists en comments voelen compleet; de
app is voor dagelijks gebruik niet meer afhankelijk van de browser.

---

### Fase 3 — Vanced/ReVanced-achtige features (parallel, 2–4 weken)

**Doel:** de power-user-opties die Vanced/ReVanced populair maken, zonder de
UI vol te zetten met knoppen op video's. Alles hoort in **Instellingen** of in
het bestaande player-menu.

**Al klaar:** Return YouTube Dislike (counts + ratio), SponsorBlock,
DeArrow, achtergrond/PiP, snelheid, slaaptimer, loop/shuffle, hide shorts/
premieres/watched, kanaalfilter, incognito per video, keep-screen-on,
beschrijving verbergen.

| ID | Prio | Taak | Gereed als |
|---|---|---|---|
| T3.1 | P1 | Instelbare seek-intervallen (5–60 s) en dubbele-tik-seek/houd-vast-voor-2×. Seek-pickers staan nu ook op iOS; TOS-embed heeft zijn eigen gebaren. | Seek-intervallen **in code klaar**; TOS-dubbele-tik apart verifiëren. |
| T3.2 | P1 | Gebaren instelbaar: gevoeligheid, links/rechts voor volume/helderheid, HUD. | Gebaren aan/uit en gevoeligheid instelbaar; geen conflict met scrollen. |
| T3.3 | P1 | **Snelheid onthouden per kanaal** (TOS-speler): picker schrijft globale + kanaal-snelheid; nieuwe video van dat kanaal start ermee. | **In code gereed**; wacht op Mac-build + rooktest. Reset via globale snelheid wijzigen. |
| T3.4 | P1 | Standaardkwaliteit + "remember quality" op iOS voor zover de TOS-embed dit toelaat; anders als embed-beperking documenteren. | Keuze overleeft video's/herstart of is duidelijk gedocumenteerd. |
| T3.5 | P3 | Native-only opties (end cards/watermerk/ambient verbergen, HDR/AV1/H.264-keuze). | **Geparkeerd:** alleen relevant bij een toekomstige AVPlayer-default; niet in de TOS-route. |
| T3.6 | P2 | Globaal incognito / geschiedenis pauzeren (naast per-video incognito). | Schakelaar in Settings; geen history-writes zolang actief. |
| T3.7 | P2 | RYD-uitbreiding: exacte aantallen/percentage tonen, ratio-stijl kiezen. | Instelbaar; fallback blijft netjes. |
| T3.8 | P2 | SponsorBlock/RYD/DeArrow-statuspaneel in Settings (API-health, cache wissen). | Gebruiker ziet of een dienst tijdelijk uitligt en kan retry'en. |

**Exit:** de belangrijkste Vanced/ReVanced-verwachtingen zitten in Settings;
geen extra knoppen op de feedkaarten.

---

### Fase 4 — UX, toegankelijkheid & lokalisatie (2–3 weken)

**Doel:** de app voelt persoonlijk, Nederlands en toegankelijk; ook op iPad.

| ID | Prio | Taak | Gereed als |
|---|---|---|---|
| T4.1 | P1 | **Tweetalige localisatie (EN + NL):** stringcatalogus is gevuld (361 keys); relatieve datumlabels zijn locale-bewust (`RelativeDateTimeFormatter`). Nu native review, “Gepland: …”-prefix en resterende hardcoded/ternary-strings. | Taal volgt de systeemtaal; zowel Engels als Nederlands is compleet en gecontroleerd voor dagelijks gebruik. |
| T4.2a | P1 | **VoiceOver-labels** op icon-only controles in de hoofdschermen (meer-opties, terug, landschap-lock, account, like/dislike, kanaalavatar). | **In code gereed**; wacht op Mac-build + VoiceOver-rooktest. |
| T4.2b | P1 | Dynamic Type, contrast en "reduce motion" uitwerken. | Grote tekst breekt layouts niet; reduce-motion wordt gerespecteerd. |
| T4.3 | P1 | iPad/Stage Manager: grootteklassen, split view, kolommen, toetsenbord/muis. | Watch page + feed bruikbaar in landscape en mult-task. |
| T4.4 | P1 | Onboarding en privacy-uitleg: Google-login, SponsorBlock/RYD/DeArrow als externe diensten, geen affiliatie met YouTube. | Bij eerste start duidelijk wat de app doet en welke data waarheen gaat. |
| T4.5 | P1 | Empty/error/loading-states en skeletons consistent maken. | Geen kale "0 videos"-schermen zonder uitleg/retry. |
| T4.6 | P2 | Instellingen doorzoekbaar maken en per sectie kunnen resetten. | Zoeken vindt elke toggle; reset raakt alleen de sectie. |
| T4.7 | P2 | Thema's/OLED-zwart, alternatieve iconen, accentkleuren afronden. | Minimaal donker/licht/OLED werken zonder contrastproblemen. |

**Exit:** Nederlandse, toegankelijke app die ook op iPad goed voelt.

---

### Fase 5 — Distributie, onderhoud & juridisch (doorlopend)

**Doel:** helder maken hoe TufeinTube veilig en legaal bij gebruikers komt en
blijft werken als YouTube verandert.

| ID | Prio | Taak | Gereed als |
|---|---|---|---|
| T5.1 | P0 | GPL-3.0-naleving: broncode openbaar, notices, geen niet-vrije assets; duidelijke "geen affiliatie met YouTube/Google"-disclaimer. | GitHub bevat bron + LICENSE + notices; README vermeldt GPL en disclaimer. |
| T5.2 | P0 | **Distributie handhaven: persoonlijke zip + Xcode-build** (Personal Team). Geen TestFlight/App Store; installatie- en teamstappen duidelijk documenteren, extensies optioneel. | README installatie werkt zonder betaald account; geen TestFlight-afhankelijkheid. |
| T5.3 | P1 | CI op GitHub Actions (macOS): format, lint, Core-tests en simulator-build. `pr.yml` draait `just ci` + iOS/tvOS/macOS builds (Xcode-detectie i.p.v. hardcoded pad); `just test-unit` is groen. Nog verifiëren op de Tufein-repo. | Workflow draait groen of faalt luid op de Tufein-repo. |
| T5.4 | P1 | Releasecadans: maandelijks API-compatibiliteit checken, versie/tag/changelog, fixture-updates. | Minimaal één release per kwartaal + hotfix-flow bij YouTube-wijzigingen. |
| T5.5 | P2 | Optionele crashrapportage/diagnostics met privacyverklaring; analytics standaard uit. | Alleen met expliciete opt-in; reset/verwijderen mogelijk. |
| T5.6 | P2 | Community: issue-template, bijdragerichtlijnen, roadmap bijwerken, bekende beperkingen. | Nieuwe bijdragen kunnen zonder contextverlies starten. |

**Exit:** voorspelbare releases en een onderhoudsproces dat niet van één Mac
afhankelijk is.

---

### Fase 6 — Later / parkeerplaats

Deze items zijn interessant maar pas zinvol na fase 1–3:

- macOS/tvOS-pariteit (upstream targets bestaan al).
- Widgets, App Intents/Siri, Share- en Safari-extensie afronden.
- AirPlay (native) en eventueel Chromecast.
- Downloads (grote juridische/opslagimpact; nu bewust uitgecompileerd).
- Live chat schrijven, comments plaatsen, kanaalmemberships.
- Watch party/synchroniseren, CarPlay, Apple Watch-remote.
- Meerdere accounts naast Brand Accounts, profielen.
- Geavanceerde aanbevelingsfilters en "not interested"-geschiedenis.

---

## 4. Tijdlijn en mijlpalen

| Mijlpaal | Periode | Resultaat |
|---|---|---|
| **M0 — Groene build** | 15–19 dec 2026 | Build 0 errors, rooktest, tag `v1.2.1`, zip. |
| **M1 — Stabiel** | 20 dec – 5 jan | Playback/API hardening, tests + eerste CI, advertentiemeting en claim afgestemd. |
| **M2 — Pariteit + power-user** | jan–feb 2027 | Abonneren, kanaaltabs, playlists, comments én parallel gestures, speed memory, RYD-uitbreiding. |
| **M3 — Polish** | feb–mrt 2027 | Engelse + Nederlandse UI, iPad, VoiceOver, onboarding. |
| **M4 — Releaseflow** | mrt 2027 | CI, persoonlijke zip/Xcode-flow, GPL/notices, releasecadans. |
| **M5 — Verder** | Q2 2027 | Live, notificaties, mac/tvOS, parked features. |

> De planning is relatief: elke YouTube-schemawijziging of Swift/Xcode-update
> kan een hotfix vragen. M0 en M1 hebben voorrang boven nieuwe features.

---

## 5. Risico's en mitigaties

| Risico | Kans | Impact | Mitigatie |
|---|---|---|---|
| YouTube wijzigt InnerTube-renderers | Hoog | Feed/zoeken/metadata breekt | Fixtures + contracttests, small parserfuncties, snelle hotfix-flow, logs met rendererkeys. |
| TOS-embed toont ads of blokkeert | Middel | "Ad-free"-belofte en playback | Speler blijft TOS (besluit); ads meten, claim/README aanpassen, AVPlayer alleen als fallback. |
| Geen compile/CI in agentomgeving | Zeker | Regressies pas laat zichtbaar | Mac-build als harde gate + GitHub Actions macOS-workflow. |
| WKWebView-geheugen/langzame start | Middel | Crash of traagheid | Lifecycle-hygiëne, view-hergebruik, soak-tests, Instruments. |
| Third-party API down (SB/RYD/DeArrow) | Middel | Ontbrekende features | Cache, korte time-out, UI verbergen i.p.v. fout tonen, retry. |
| Personal Team / signing | Laag | Geen TestFlight/App Store | Vaste route: persoonlijke zip + Xcode (Personal Team); extensies optioneel; geen betaald account nodig. |
| GPL/merk/ToS | Middel | Juridische claims | Bron openbaar, duidelijke disclaimer, geen YouTube-logo's als eigen merk, persoonlijk gebruik. |
| Versie-/doc-drift | Middel | Verwarrende releases | Eén semver-bron, releasechecklist, tag + notes. |

---

## 6. Genomen beslissingen

| Onderwerp | Besluit | Gevolg voor de roadmap |
|---|---|---|
| **Speler** | TOS-embed blijft de standaard; AVPlayer alleen fallback. | T1.1 wordt "meten en claim afstemmen" i.p.v. een spelerkeuze; T3.5 (native-only opties) gaat naar de parkeerplaats. |
| **Distributie** | Persoonlijke zip + Xcode-build met Personal Team; geen TestFlight/App Store. | T5.2 is geen keuze meer maar een vaste, gedocumenteerde flow; extensies blijven optioneel. |
| **Talen** | Engels én Nederlands, beide volwaardig. | T4.1 wordt tweetalig; alle nieuwe UI-teksten moeten meteen beide talen krijgen. |
| **Scope** | YouTube-pariteit én Vanced/ReVanced, parallel. | Fase 2 en 3 worden gecombineerd in de planning: elke release mixt pariteits- en power-user-items. |

**Enige open punt:** de exacte formulering van de "ad-free"-claim. Die wordt
bepaald na de advertentiemeting in T1.1; de spelerkeuze zelf staat vast.

---

## 7. Eerstvolgende vijf acties

1. **Mac:** nieuwe zip downloaden, Clean Build Folder, Run; eventuele
   resterende buildfouten terugkoppelen.
2. **Mac:** rooktest uitvoeren en bijzonderheden noteren (ads, audio, rotate,
   achtergrond, RYD); vooral de advertentiemeting voor T1.1.
3. **Code:** `just test-unit`-blokkade oplossen en de nieuwe feed/RYD-tests
   draaien; daarna GitHub Actions toevoegen.
4. **Code (parallel):** abonneren/afmelden, comments (paginering, replies,
   likes, sortering), kanaaltabs en playlist maken/hernoemen/verwijderen
   zijn in code gereed; nu playlist-volgorde/Library-beheer,
   gestures/speed-memory en datumlabels als volgende slices.
5. **Release:** versie gelijktrekken, GitHub vullen en `v1.2.1` taggen met
   bijgewerkte README/release notes en zip. De EN/NL-stringcatalogus is gevuld;
   volgende stap is native review + datumlabels.

---

## 8. Definition of Done per fase (kort)

- **Fase 0:** build groen + rooktest + tag.
- **Fase 1:** 1 uur soak, netwerk-/achtergrondtest, API-fixtures, advertentiemeting + claim afgestemd.
- **Fase 2:** abonneren, kanaaltabs, playlists en comments functioneel.
- **Fase 3:** Vanced-opties in Settings, geen UI-rommel op kaarten.
- **Fase 4:** Engelse én Nederlandse UI, VoiceOver/Dynamic Type, iPad werkbaar.
- **Fase 5:** CI groen, persoonlijke zip/Xcode-flow, GPL/disclaimer, release- en hotfixflow vastgelegd.
