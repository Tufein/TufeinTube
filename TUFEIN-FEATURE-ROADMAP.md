# TufeinTube — Feature-roadmap 2026–2027

- **Laatst bijgewerkt:** 16 december 2026
- **Basis:** TufeinTube 1.2.x (fork van SmartTubeIOS, GPL-3.0)
- **Doel:** van een goede persoonlijke YouTube-client naar de **beste native YouTube-ervaring op iPhone en iPad**: betrouwbaar, snel, mooi, privé en vol power-user-opties — zonder de TOS-spelerkeuze of persoonlijke distributie los te laten.
- **Relatie tot de andere docs:** [`TUFEIN-ROADMAP.md`](TUFEIN-ROADMAP.md) blijft de bron voor status, fasen, kwaliteitslat en risico's. Dit document is de **featuregerichte planning**: welke ervaringen we per release bouwen en waarom.

> **Stand van vandaag (16 dec 2026):** de simulator- én toestelbuild zijn groen (0 errors), de nieuwe app staat op Stefan's iPhone en de PiP-flow is op toestel geverifieerd: handmatige PiP via de JS-route (met AVKit-fallback), automatische PiP bij backgrounden via de AVKit-videocall-route, schone video zonder YouTube-chrome, en inline herstel na tikken op het PiP-venster. De `[pip]`/`[ytCallback]`-logs zijn gecontroleerd; de dubbele-PiP- en audio-interruptieproblemen die daarbij boven kwamen zijn gefixt.

---

## 1. De Noordster

> **TufeinTube moet de app zijn die je pakt als je écht wilt kijken — niet omdat het moet, maar omdat alles sneller, rustiger en completer voelt dan de YouTube-webapp of de officiële app zonder de ruis.**

### Wat "geweldige hoogtes" concreet betekent

1. **Playback is onberispelijk.** Openen, afspelen, pauzeren, spoelen, rotaten, minimaliseren, achtergrond, PiP, lock screen en netwerkverlies werken op een echt toestel — elke keer, zonder audio-overlap of vastlopers.
2. **De app voelt sneller dan de browser.** Snelle koude start, vloeiende 60 fps-feed, directe thumbnails, geen eeuwige spinners en duidelijke fout/offline-states.
3. **YouTube-pariteit voelt compleet.** Home, abonnementen, zoeken, watch page, kanalen, playlists, comments, Shorts, live en meldingen voelen niet als "bijna" maar als af.
4. **Vanced/ReVanced-kracht zonder rommel.** Alle power-user-opties zitten in Instellingen en het spelermenu, niet op feedkaarten. SponsorBlock, DeArrow en Return YouTube Dislike zijn merkbaar betrouwbaar en transparant.
5. **Het ziet en voelt als een eigen product.** Eigen donkere identiteit, Liquid Glass waar het past, OLED-zwart, doordachte motion, thema's en iconen — geen verzameling losse schermen.
6. **Iedereen kan het gebruiken.** Nederlands én Engels zijn native gereviewd; VoiceOver, Dynamic Type, contrast en reduce-motion zijn geen bijzaak; iPad en Stage Manager voelen eersteklas.
7. **Vertrouwen en vakmanschap.** Geen advertentieclaim zonder meting, privacy-first (analytics standaard uit), GPL-naleving, reproduceerbare releases en groene CI.

### Vastgehouden keuzes (niet opnieuw ter discussie in deze roadmap)

- **Speler:** TOS-embed (WKWebView) blijft de standaard op iOS; AVPlayer blijft alleen fallback (ADR-0006/0007). Geen aparte native/ad-free spelerinvestering.
- **Advertentievrij:** alleen claimen wat de embed aantoonbaar toelaat; na de advertentiemeting wordt de README-claim bijgesteld, niet de spelerkeuze.
- **Distributie:** persoonlijke zip + Xcode-build (Personal Team); geen TestFlight/App Store-afhankelijkheid in deze roadmap.
- **Talen:** Engels én Nederlands zijn beide volledig in scope; nieuwe UI-teksten komen meteen in beide talen.
- **Scope:** YouTube-pariteit én Vanced/ReVanced-opties lopen parallel per release.
- **Architectuur:** Swift 6 strict concurrency, `@MainActor @Observable`, Foundation-only `SmartTubeIOSCore`, geen handmatige `project.pbxproj`-wijzigingen, één definitie per constante/identifier.
- **Parkeerstukken:** downloads (juridisch/opslag), live chat schrijven, watch party, CarPlay, Apple Watch-remote en Chromecast zijn geen doel voor v2.0.

---

## 2. Kwaliteitslat: Definition of Awesome

Een release mag pas "klaar" heten als:

- [ ] **Build:** simulator + toestel bouwen met 0 errors; geen nieuwe waarschuwingen in gewijzigde bestanden.
- [ ] **Toestel:** de 20-punts rooktest uit `TUFEIN-ROADMAP.md` is op een echt toestel doorlopen en vastgelegd.
- [ ] **Playback:** 1 uur afspelen, 10 minuten achtergrond, 20× minimaliseren/roteren en wifi↔5G-wissel zonder crash of audio-overlap.
- [ ] **PiP:** handmatige knop, auto-PiP bij backgrounden, Shorts-portrait, mini-player, rotatie en inline herstel werken op toestel; logs tonen één PiP-pad (geen dubbele sessie).
- [ ] **Kwaliteit:** `just format-check`, `just lint` en `just test-unit` slagen; Core/parser-tests en relevante UI-smoke-tests zijn groen.
- [ ] **UX:** geen kale spinners/lege schermen zonder uitleg; foutmelding met retry; offline begrijpelijk.
- [ ] **Toegankelijkheid:** VoiceOver-labels op alle icon-only knoppen, Dynamic Type tot grote maten zonder afgekapte UI, reduce-motion gerespecteerd.
- [ ] **Localisatie:** nieuwe en gewijzigde strings in EN én NL; datum-/getalnotatie locale-bewust.
- [ ] **Performance:** koude start en feed-scroll blijven binnen de afgesproken budgetten; geen geheugengroei over 15 minuten scrollen.
- [ ] **Release:** versie gelijk in project, About, README en release notes; changelog bijgewerkt; zip reproduceerbaar; `secrets-check` schoon; tag gezet.

### Performance- en betrouwbaarheidsbudgetten (streefwaarden)

| Gebied | Budget |
|---|---|
| Koude start tot interactieve Home | ≤ 2,5 s op iPhone (warm netwerk) |
| Eerste video-frame TOS-speler | ≤ 4 s (warm), ≤ 7 s (koud) |
| Feed-scroll | 60 fps, geen hitch > 100 ms bij thumbnails |
| Geheugen | Stabiel over 15 min scrollen; geen onbegrensde cachegroei |
| Crashvrij | 0 crashes in soak en 20× mini-player/roteren |
| Netwerk | Duidelijke fout + retry binnen 2 s bij verlies; herstel zonder audio-overlap |
| Release | 0 build-errors; CI groen vóór tag |

---

## 3. Strategie: vier sporen, één release-trein

We werken parallel aan vier sporen en bundelen ze per release tot een merkbaar betere app:

1. **Speler & betrouwbaarheid** — eerst de basis: als playback of PiP hapert, doet geen enkele feature ertoe.
2. **YouTube-pariteit** — de app moet compleet voelen voor dagelijks gebruik.
3. **Power-user / Vanced-features** — de reden om TufeinTube boven de officiële app te kiezen.
4. **Ontwerp, platform & ecosysteem** — de "geweldige hoogtes": iPad, toegankelijkheid, thema's, widgets, Siri en een releaseflow die blijft werken.

### Release-trein

| Release | Thema | Streefdatum | Kernresultaat |
|---|---|---|---|
| **v1.2.1 — Groene basis** | Betrouwbaar startpunt | 19 dec 2026 | Build/rooktest groen, tests/CI op orde, versie gelijk, tag + zip |
| **v1.3 — Dagelijkse driver** | Snel, stabiel, compleet genoeg | begin jan 2027 | Playback-hardening, PiP-polish, library/search/notifications, fout-UX, performance |
| **v1.4 — Pariteit compleet** | YouTube-gevoel | eind jan 2027 | Live, watch page-extra's, kanaal/playlists/comments, Shorts, meldingen |
| **v1.5 — Power-user** | Vanced/ReVanced-kracht | eind feb 2027 | Incognito, filters, gebaren, RYD/SB/DeArrow-hub, thema's, parental controls |
| **v2.0 — Signature** | Mooi, snel, overal | eind mrt 2027 | Design system, onboarding, iPad/Stage Manager, accessibility, widgets/Siri, EN/NL-review |
| **Daarna** | Schaal & moonshots | Q2 2027+ | Multi-account, sync, macOS/tvOS-pariteit, goodies uit de parkeerplaats |

> Datums zijn streefdata, geen harde beloftes: een YouTube-schemawijziging of Xcode-update kan altijd een hotfix voorrang geven. De volgorde en Definition of Awesome zijn leidend.

---

## 4. Feature-catalogus per pijler

Prioriteit: **P0** = must-have voor de release, **P1** = belangrijke waarde, **P2** = nice-to-have/verfijning.
Effort: **S** = dagen, **M** = 1 week, **L** = 2–3 weken, **XL** = 4+ weken (grof, inclusief testen).

### 4.1 Speler & playback

| ID | Feature | Prio | Release | Wat het oplevert | Gereed als | Effort |
|---|---|---|---|---|---|---|
| PL-01 | **Playback hardening & soak** | P0 | v1.3 | Audio-overlap, dubbele mini-player, WKWebView-lifecycle, netwerkverlies, lock screen/Now Playing en achtergrond worden betrouwbaar. | 1 uur soak + 10 min achtergrond + 20× minimaliseren/roteren + wifi↔5G zonder crash/audio-bug; bevindingen in docs. | L |
| PL-02 | **PiP 2.0** | P0 | v1.3 | Handmatige PiP, auto-PiP, Shorts-portrait, mini-player-bron, rotatie, captions en chrome-loze weergave werken voorspelbaar op toestel; één PiP-sessie per keer. | Matrix op toestel groen: knop, background, Shorts, mini-player, landscape/portrait, herstel inline; `[pip]`-logs schoon; AVKit/JS-gedrag gedocumenteerd. | M |
| PL-03 | **Continue watching & resume-continuïteit** | P1 | v1.3 | Watch-posities van TOS, AVPlayer-fallback en Shorts zijn consistent; een "Verder kijken"-shelf maakt hervatten één tik. | Positie overleeft app-herstart, minimaliseren, video wisselen en fallback; shelf toont maximaal 10 items; verwijderen kan. | M |
| PL-04 | **Captions, audiotracks & audio-only** | P1 | v1.3 | Ondertitelstijl (grootte/achtergrond), preferred audiotaal en audio-only-modus werken betrouwbaar in de TOS-speler waar de embed het toelaat. | Taalkeuze overleeft video's/herstart; captions aan/uit en stijl werken; audio-only speelt door met scherm uit; beperkingen gedocumenteerd. | M |
| PL-05 | **Queue & autoplay 2.0** | P1 | v1.3 | Wachtrij is echt bruikbaar: volgorde aanpassen, wissen, shuffle, repeat, "speel volgende", queue als playlist opslaan en betrouwbare autoplay. | Queue-acties werken en overleven video wisselen; autoplay-toggle heeft voorspelbaar effect; UI bereikbaar vanuit speler en watch page. | M |
| PL-06 | **AVPlayer-fallback hardenen** | P2 | v1.3 | Als de embed écht faalt (embedding disabled/not found), is de fallback helder, zonder dubbele spelers of audio-overlap. | Fallback start alleen bij fatale embed-fout; één audio-stream; duidelijke fout + retry; TOS blijft default. | M |
| PL-07 | **SponsorBlock 2.0** | P1 | v1.3 | Geen skip-lussen of gemiste segmenten; robuuste cache, undo, grenzen en kanaal-uitsluitingen. | SB-categories, undo, min-lengte en exclusions hebben tests; offline cache; log bij API-fout zonder playback te breken. | M |
| PL-08 | **Shorts-speler 2.0** | P1 | v1.4 | Korte video's voelen native: preload volgende, betrouwbare verticale swipe, pauzeren/scrubben, mute onthouden, loop en portrait-PiP. | 10× swipen zonder hapering of verkeerde video; mute/loop gedrag consistent; Shorts-PiP op toestel gevalideerd. | L |
| PL-09 | **Live playback & DVR** | P1 | v1.4 | Live streams openen stabiel met live-badge, live-rand en DVR/seek waar YouTube het toestaat. | Live video speelt ≥ 10 min stabiel; live-badge klopt; seek werkt of is gedocumenteerde embed-beperking. | M |
| PL-10 | **Slaaptimer 2.0** | P2 | v1.5 | Slaaptimer met "einde video", vaste minuten, fade-out en duidelijke status in speler/lock screen. | Timer overleeft achtergrond; stopt precies; aftellen zichtbaar; annuleren werkt overal. | S |
| PL-11 | **Advertentiemeting TOS-embed** | P0 | v1.3 | We weten aantoonbaar of/en hoeveel advertenties de embed toont; README-claim wordt eerlijk. | Meetprotocol + resultaten vastgelegd (start, mid-roll, banners); README/release notes afgestemd zonder spelerkeuze te heropenen. | S |

### 4.2 YouTube-pariteit

| ID | Feature | Prio | Release | Wat het oplevert | Gereed als | Effort |
|---|---|---|---|---|---|---|
| YT-01 | **Library 2.0** | P1 | v1.3 | "Liked videos" als eigen sectie, geschiedenis beheren (item verwijderen, wissen), Watch Later en continue-watching overzicht. | Eigen playlist/sectie werkt ingelogd; history-acties werken en zijn bevestigd; lege/error-states netjes. | M |
| YT-02 | **Zoeken 2.0** | P1 | v1.3 | Kanalen en playlists als resultaattype, did-you-mean, voice search en beter beheer van zoekgeschiedenis/filters. | Kanaal/playlist-resultaten openen correct; did-you-mean werkt; filters blijven behouden; geschiedenis wissen kan. | M |
| YT-03 | **Home & abonnementen 2.0** | P1 | v1.3 | Feed aanvoelt persoonlijk en rustig: secties verbergen/ordenen, "niet geïnteresseerd"/kanaal niet aanbevelen, betere lege/offline-states. | Feedback-acties verbergen item direct en persisteren; feed herstelt na netwerkfout; geen dubbele kaarten. | M |
| YT-04 | **Watch page 2.0** | P1 | v1.4 | End screens, playlistpaneel, "Watch on YouTube" waar toegestaan, pinned/live-badges en een instelbare actiebalk. | Alle acties werken zonder dubbele knoppen; playlistpaneel springt naar juiste video; embed-beperkingen expliciet. | L |
| YT-05 | **Kanaal 2.0** | P1 | v1.4 | Bel-instellingen naast subscribe, banner/links, zoeken binnen kanaal, kanaalplaylists en rijkere About-metadata. | Bell-menu overleeft herstart; kanaalplaylists openen; About toont beschrijving/stats; subscribe-status blijft kloppen. | M |
| YT-06 | **Comments 2.0** | P2 | v1.4 | Eigen reacties bewerken/verwijderen, pinned/hearted-markering, mentions en robuustere retry/foutmeldingen. | Eigen comment-acties werken met optimistische UI + rollback; pinned/hearted zichtbaar; fout verbergt geen bestaande comments. | M |
| YT-07 | **Live 2.0** | P1 | v1.4 | Live-badges in feeds, "live nu" in abonnementen, DVR/seek en een read-only livechat-paneel met auto-scroll. | Live streams openen met badge; chat laadt en scrollt; DVR of duidelijke beperking; live stream beëindigen valt netjes terug. | L |
| YT-08 | **Playlists 2.0** | P1 | v1.4 | Drag-reorder, playlistcover/omschrijving, meerdere video's toevoegen, queue opslaan als playlist en betere playlistweergave. | Reorder is optimistisch met rollback; cover/omschrijving zichtbaar; queue opslaan werkt; systeem-playlists beschermd. | M |
| YT-09 | **Meldingen 2.0** | P1 | v1.4 | Per-kanaal dempen/bell, achtergrond-refresh (BGTask), badge-teller, groepering en tikken opent direct de juiste video. | Permission-flow duidelijk; max 3 meldingen/kanaal/poll; geen duplicaten; deep link landt op video; badge wist bij openen. | M |
| YT-10 | **Account & sessies** | P2 | v2.0 | Meerdere Google-accounts naast Brand Accounts, sessieherstel en duidelijke loginstatus; sneller wisselen tussen accounts. | Accountwissel werkt zonder app-herstart; token-refresh faalt niet stil; uitloggen wist juiste staat. | L |

### 4.3 Vanced/ReVanced power-user

| ID | Feature | Prio | Release | Wat het oplevert | Gereed als | Effort |
|---|---|---|---|---|---|---|
| VX-01 | **Globaal incognito / geschiedenis pauzeren** | P1 | v1.5 | Eén schakelaar in Instellingen stopt alle history-writes (lokaal + YouTube) met zichtbare indicator. | Zowel TOS als fallback schrijven niets; per-video incognito blijft werken; indicator zichtbaar in speler. | S |
| VX-02 | **Contentfilters** | P1 | v1.5 | Trefwoord-/kanaal-/titelblokkering voor feed en zoeken, bovenop hide-shorts/watched/premieres en kanaalfilter. | Filters persisteren en syncen; geblokkeerde items verdwijnen direct; beheerbaar en uitschakelbaar. | M |
| VX-03 | **Interface-clutter verbergen** | P2 | v1.5 | Per onderdeel verbergen van watch page-delen, shorts-rij, "More videos"/overlays waar de embed het toestaat. | Instellingen werken live; geen kapotte layout; embed-beperkingen gedocumenteerd. | S |
| VX-04 | **RYD/SB/DeArrow-hub** | P1 | v1.5 | Gezondheidspaneel in Settings: API-status, laatste fetch, cachegrootte, wissen/retry; RYD met exacte aantallen/percentage/ratiostijl. | Status klopt bij storing; cache wissen werkt; RYD-fallback breekt watch page niet; instellingen overleven herstart. | M |
| VX-05 | **Gebaren & seek 2.0** | P1 | v1.5 | Instelbare gevoeligheid, links/rechts zones, double-tap seek, hold-voor-2×, HUD-stijl en haptics-sterkte. | Geen conflict met scrollen/scrubben; instellingen werken live; geschikt voor links- en rechtshandig. | M |
| VX-06 | **Kwaliteit, snelheid & audio-only 2.0** | P1 | v1.5 | Snelheid per kanaal (bestaat), custom speeds, standaardkwaliteit/remember quality binnen TOS-grenzen en duidelijke audio-only-toggle. | Keuze overleeft video's/herstart waar mogelijk; anders expliciet als embed-beperking; snelheid werkt direct in speler. | M |
| VX-07 | **Thema's, OLED & personalisatie** | P1 | v1.5 | OLED-zwart, dynamische accenten, alternatieve app-iconen, thumbnailstijlen en compact/comfortabel-dichtheid. | Alle thema's halen contrastcheck; icoon wisselt zonder herstart; keuzes syncen en resetten netjes. | M |
| VX-08 | **Parental controls 2.0** | P2 | v1.5 | Face ID/PIN app-lock, settings-lock, verbergen van gewelddadige/live/shorts-secties en veilige modus. | Lock werkt bij koude start en terugkeer; PIN niet resetbaar zonder auth; nood-ontgrendeling gedocumenteerd. | M |

### 4.4 Ontwerp, iPad, toegankelijkheid & localisatie

| ID | Feature | Prio | Release | Wat het oplevert | Gereed als | Effort |
|---|---|---|---|---|---|---|
| UX-01 | **Design system & motion** | P1 | v1.3→v2.0 | Consistente tokens voor kleur, typografie, radius, spacing en motion; herbruikbare kaarten/knoppen/sheets; Liquid Glass-consistentie. | Geen losse one-off stijlen in nieuwe UI; reduce-motion gerespecteerd; light/dark/OLED gecontroleerd. | L |
| UX-02 | **Onboarding & privacy-uitleg** | P1 | v1.3 | Eerste start legt uit: Google TV-login, wat SponsorBlock/RYD/DeArrow doen, geen affiliatie met YouTube, analytics standaard uit. | Onboarding overslaanbaar; privacytekst bereikbaar; guest/demo zonder login werkt; keuze analytics expliciet. | S |
| UX-03 | **Empty/error/loading/offline states** | P1 | v1.3 | Geen kale "0 videos" of eeuwige spinner: skeletons, duidelijke uitleg, retry en offline-banner. | Elke hoofdweergave heeft loading/empty/error/offline; retry werkt; API-fout != lege feed. | M |
| UX-04 | **Instellingen 2.0** | P1 | v1.4 | Doorzoekbare instellingen, reset per sectie, export/import van instellingen en duidelijke diagnostiek-sectie. | Zoeken vindt elke toggle/keuze; reset raakt alleen sectie; import valideert en herstelt veilig. | M |
| UX-05 | **Localisatie EN/NL afronden** | P0 | v1.3 | Alle strings native gereviewd (geen automatische ruwe vertalingen), pluralisatie, "Gepland:", datums, getallen en relatieve tijden. | Beide talen 100% gedekt; geen hardcoded strings in hoofdflows; taalwissel test; review vastgelegd. | M |
| UX-06 | **Toegankelijkheidsaudit** | P1 | v2.0 | VoiceOver-labels/hints/volgorde, Dynamic Type XXXL, contrast, kleurenblindvriendelijke SB-kleuren, rotor-acties en tap-targets. | Audit op alle hoofdschermen; geen afgekapte tekst op grote maten; VoiceOver-rooktest geslaagd. | L |
| UX-07 | **iPad & Stage Manager** | P1 | v2.0 | Eersteklas iPad: sidebar/split view, 2-koloms watch page, toetsenbord/muis, hover, multitasking en venstermaten. | Watch page + feed bruikbaar in portrait/landscape/split; shortcuts voor play/pause/seek/back; geen layoutbreuk. | L |
| UX-08 | **Thema- en contrastpolish** | P2 | v2.0 | Licht/donker/OLED en accenten tot in lege staten, sheets, toetsenbord en widgets; consistente focusringen. | Contrastcheck (WCAG AA) op tekst/controls; alle surfaces volgen thema. | M |

### 4.5 Ecosysteem & integraties

| ID | Feature | Prio | Release | Wat het oplevert | Gereed als | Effort |
|---|---|---|---|---|---|---|
| ECO-01 | **Share- & Safari-extensie 2.0** | P1 | v1.4 | Delen vanuit YouTube/Safari/andere apps landt altijd op de juiste video; extensies hebben duidelijke foutfallback. | URL-parsing dekt shorts/youtu.be/live/embed; gedeelde link opent in app; UI-tests/unit-tests groen. | M |
| ECO-02 | **Widgets & Live Activities** | P1 | v2.0 | Home/Lock Screen/StandBy-widgets voor "Verder kijken" en nieuwe uploads; Live Activity met afspelen/pauzeren/voortgang waar mogelijk. | Widgets tonen actuele data en deep-linken; refreshbudget netjes; lege staat netjes; geen geheugendrain. | M |
| ECO-03 | **Siri, Shortcuts & Spotlight** | P1 | v2.0 | App Intents voor "speel video/kanaal", "zoek", "verder kijken" en queue-acties; Spotlight indexeert recente/opgeslagen video's. | Intents werken vanuit Shortcuts/Siri; resultaten openen juiste scherm; geen dubbele deep-link-paden. | M |
| ECO-04 | **Now Playing, AirPlay & lock screen** | P1 | v1.4 | Betrouwbare lock screen/Control Center-controls, AirPlay-routekiezer en nette onderbreking/hervatting. | Metadata/hoofdstuk/tijdlijn kloppen; AirPlay schakelt zonder audio-overlap; onderbreking hervat volgens keuze. | M |
| ECO-05 | **macOS/tvOS-pariteit (optioneel)** | P2 | na v2.0 | Houd de upstream-targets bouwbaar en breng kernfeatures (PiP/instellingen) waar relevant in lijn. | `build-tvos` groen; macOS TOS compile-break gefixt; geen regressies in iOS. | L |

### 4.6 Kwaliteit, engineering & release

| ID | Feature | Prio | Release | Wat het oplevert | Gereed als | Effort |
|---|---|---|---|---|---|---|
| ENG-01 | **CI & gates** | P0 | v1.2.1 | GitHub Actions op macOS: secrets-check, format, lint, Core-tests en simulator-build bij elke PR. | Workflow groen op main/PR; falen is luid en logt artefacts; branch-bescherming beschreven. | S |
| ENG-02 | **Testsuite & API-fixtures** | P0 | v1.2.1 | `just test-unit` weer groen (macOS/TOS compile-break fix); fixtures voor tile/lockup/next/player/channel/comments/Shorts/RYD. | Core/parser-tests groen; nieuwe rendererwijziging faalt in test; UI-smoke stabiel zonder sleeps. | L |
| ENG-03 | **Diagnostiek & health** | P1 | v1.4 | In-app log-export/deelbare diagnostics, API-health (SB/RYD/DeArrow/InnerTube/BotGuard), cachebeheer en debug/feature flags. | Export bevat relevante logs zonder secrets; statuspaneel toont storing; cache wissen werkt per soort. | M |
| ENG-04 | **Performance & batterij** | P1 | v1.3 | Meet en bewaakt launch, feed-scroll, thumbnailcache, geheugen, batterij/thermiek met Instruments-opnames. | Budgetten uit §2 gehaald op toestel; meting vastgelegd; geen regressie in CI/smoke. | M |
| ENG-05 | **Releaseflow & versie** | P0 | v1.2.1 | Eén semver-bron: project/About/README/notes gelijk (1.2.x), changelog via conventies, reproduceerbare zip, tag + checklist. | v1.2.1 tag + zip; About toont juiste versie; zip `testzip` OK en zonder `.git`/secrets. | M |
| ENG-06 | **Architectuur-opruiming** | P2 | v1.3→v2.0 | WS4 `StreamSource`-decompositie, gedeelde `PlaybackSession` voor TOS/AVPlayer/Shorts en `AppRouter` voor navigatie. | Fallback-branches verdwijnen naar sources; drie players delen sessie/Now Playing/SB-hooks; ADRs bijgewerkt. | XL |
| ENG-07 | **Juridisch & vertrouwen** | P1 | v1.2.1 | GPL-bron openbaar, notices, privacyverklaring, duidelijke "geen affiliatie met YouTube/Google"-disclaimer. | LICENSE/notices/privacy in repo en About; README/disclaimer kloppen; geen niet-vrije assets. | S |

---

## 5. Wat er per release gebeurt (samengevat)

### v1.2.1 — Groene basis (nu)
**Doel:** een betrouwbaar releasepunt waarop alles voortbouwt.
- Build simulator + toestel groen; PiP-rooktest op toestel afgerond (basis staat).
- `ENG-01` CI, `ENG-02` testsuite/fixtures, `ENG-05` versie/tag/zip, `ENG-07` juridisch/notices.
- `UX-05` localisatie-review starten, `PL-11` advertentiemeting uitvoeren.
- Volledige 20-punts rooktest op toestel.

### v1.3 — Dagelijkse driver
**Doel:** je pakt TufeinTube zonder nadenken in plaats van de browser.
- Speler: `PL-01` soak, `PL-02` PiP 2.0, `PL-03` continue watching, `PL-04` captions/audio, `PL-05` queue, `PL-07` SponsorBlock 2.0.
- Pariteit: `YT-01` Library, `YT-02` Zoeken, `YT-03` Home/abonnementen.
- Polish: `UX-01`, `UX-02`, `UX-03`, `UX-05`; performance `ENG-04`.
- Transparantie: `PL-11` advertentiemeting + README-claim.

### v1.4 — Pariteit compleet
**Doel:** de app voelt als een volwaardige YouTube-client.
- `YT-04` Watch page, `YT-05` Kanaal, `YT-06` Comments, `YT-07` Live, `YT-08` Playlists, `YT-09` Meldingen.
- `PL-08` Shorts 2.0, `PL-09` Live playback, `ECO-01` extensies, `ECO-04` Now Playing/AirPlay.
- `UX-04` Instellingen 2.0, `ENG-03` diagnostiek/health.

### v1.5 — Power-user
**Doel:** de Vanced/ReVanced-ervaring, netjes georganiseerd in Settings en spelermenu.
- `VX-01` incognito, `VX-02` contentfilters, `VX-03` clutter verbergen, `VX-04` RYD/SB/DeArrow-hub.
- `VX-05` gebaren/seek, `VX-06` kwaliteit/snelheid/audio-only, `VX-07` thema's/OLED/iconen, `VX-08` parental controls.
- `PL-10` slaaptimer 2.0.

### v2.0 — Signature
**Doel:** de app voelt als een echt premium product en werkt overal soepel.
- `UX-01` design system afronden, `UX-06` accessibility, `UX-07` iPad/Stage Manager, `UX-08` thema/contrast.
- `ECO-02` widgets/Live Activities, `ECO-03` Siri/Shortcuts/Spotlight, `YT-10` accounts/sessies.
- `ENG-06` architectuur-opruiming afronden waar nodig; releasekwaliteit borgen.

---

## 6. Eerstvolgende tien acties (praktisch)

1. **v1.2.1 afronden:** `MARKETING_VERSION`/build gelijktrekken met 1.2.1, About/README/release notes bijwerken, changelog, tag en reproduceerbare zip.
2. **Testblokkade oplossen:** `TOSPlayerView`/`TOSPlayerViewModel+WebBridge` native-macOS compile-break fixen zodat `just test-unit` groen wordt.
3. **CI aanzetten:** macOS-workflow met secrets-check, format, lint, unit tests en simulator-build; groen op main.
4. **Toestel-rooktest 20 punten** volledig doorlopen en bevindingen (ads, audio, rotate, background, RYD, PiP) vastleggen.
5. **Advertentiemeting TOS-embed** doen en README-claim eerlijk bijstellen.
6. **PiP-polish:** Shorts-portrait, mini-player, rotatie en captions op toestel testen; uitkomsten in `docs/how-to/device-logs.md`-stijl vastleggen.
7. **Library 2.0:** Liked videos-sectie + geschiedenisbeheer als eerste zichtbare pariteitswinst.
8. **Zoeken 2.0:** kanaal/playlist-resultaten en did-you-mean; direct daarna Home-feedback ("niet geïnteresseerd").
9. **Notificaties 2.0:** per-kanaal dempen, badge en deep link; BGTask als volgende stap.
10. **Design & localisatie:** design tokens + onboarding + native NL/EN-review plannen zodat v2.0 niet op het laatste moment hoeft.

---

## 7. Risico's, grenzen & parkeerplaats

### Risico's en mitigaties

| Risico | Kans | Impact | Mitigatie |
|---|---|---|---|
| YouTube wijzigt InnerTube-renderers | Hoog | Feed/zoek/watch breekt | Fixtures + contracttests (`ENG-02`), kleine parsers, snelle hotfix-flow, logs met rendererkeys. |
| TOS-embed toont ads of blokkeert | Middel | Claim/playback | Meting (`PL-11`), eerlijke README, geen native ad-skip; AVPlayer alleen fallback. |
| WebKit/TOS PiP-gedrag verandert per iOS | Middel | PiP/focus | PiP-matrix op toestel (`PL-02`), duidelijke keuze JS vs AVKit in code/docs, logs `[pip]`/`[ytCallback]`. |
| Personal Team / signing-limieten | Laag | Geen TestFlight | Persoonlijke zip/Xcode-flow (`ENG-05`), extensies optioneel, Team-stappen in README. |
| Te veel features tegelijk | Middel | Kwaliteit lijdt | Release-trein + Definition of Awesome; max één blokkerende P0 per release; taken kleiner dan 1 week knippen. |
| Localisatie/accessibility blijft liggen | Middel | Minder bruikbaar | `UX-05`/`UX-06` als vaste release-checks, niet als "later". |
| GPL/merk/ToS | Middel | Juridisch | `ENG-07`: bron openbaar, notices, disclaimer, persoonlijk gebruik. |

### Parkeerplaats / later

- **Downloads & offline video** — grote juridische/opslagimpact; bewust uitgecompileerd tot expliciet besluit.
- **Live chat schrijven, watch party/sync, CarPlay, Apple Watch-remote, Chromecast** — tof, maar niet nodig voor de kernervaring.
- **eigen aanbevelingsfilters / ML-feed** — eerst API- en filterbasis stabiel.
- **macOS/tvOS volledige pariteit** — alleen na v2.0, tenzij een kleine fix nodig is om builds groen te houden.
- **Native AVPlayer-default of hybride handoff** — blijft buiten scope (ADR-0006/0007); alleen fallback onderhouden.

---

## 8. Hoe we prioriteren en bijsturen

- **Elke release heeft één thema en een meetbare exit.** Geen nieuwe feature zonder plek in de release-trein of parkeerplaats.
- **Eerst vertrouwen, dan gemak, dan kracht, dan glans.** Een mooie feature op een haperende speler telt niet.
- **Toestel is de waarheid.** "In code gereed" betekent pas "klaar" na een groene toestelcheck en logs.
- **Documentatie loopt mee:** nieuwe feature → README/release notes/TUFEIN-ROADMAP-status bijwerken; afwijkingen vastleggen in ADR of `docs/explanation/`.
- **Eén bron voor versie en kwaliteit:** `ENG-05` en `ENG-01` bewaken dat About, tag, zip, CI en tests niet uit elkaar lopen.

---

## 9. Statusnotities (16 december 2026)

- **ENG-01:** `.github/workflows/pr.yml` detecteert nu de beschikbare Xcode (`/Applications/Xcode*.app` / `xcode-select`) in plaats van een hardcoded `Xcode_26.6.app`; `just build-macos` is toegevoegd en draait mee in de PR-buildstap.
- **ENG-02:** `cd SmartTubeIOS && swift test --parallel` is groen (incl. de voorheen flaky parallel-suites): `CrashlyticsLogger.isEnabled` default `false`, injecteerbare `NotificationCenter`/`CurrentQueueStore` in tests, en polling op condities i.p.v. vaste `Task.sleep`-delays. `just test-unit` gebruikt dit pad.
- **ENG-05:** `scripts/release_zip.sh <versie>` maakt een reproduceerbare source-zip vanaf `HEAD` (zonder `.git`, `Secrets.xcconfig`, `GoogleService-Info.plist`, `.build`, `DerivedData`) en draait `unzip -tq`; gedocumenteerd in `docs/how-to/release.md`. **Open:** de versiebump in `project.pbxproj` van 5.6 → 1.2.1/build ophogen moet in Xcode UI door de maintainer (agents mogen pbxproj niet bewerken); `Base.xcconfig` is niet gekoppeld en heeft nog 5.1/3. Tag `v1.2.1` + zip moeten na die bump nog worden gemaakt.
- **ENG-07:** `THIRD_PARTY_NOTICES.md` (yt.solver Unlicense/ISC/MIT, Firebase Apache-2.0, SponsorBlock/DeArrow/RYD-diensten), herschreven `PRIVACY_POLICY.md`, en GPL-3.0-bronvermelding + "geen affiliatie met YouTube/Google"-disclaimer in `README.md`/`TUFEIN-README.md`. Daar ook de downloads-claim (niet gecompileerd zonder `ENABLE_DOWNLOADS`) en macOS-claim (native macOS-target, geen Catalyst) gecorrigeerd.

---

## 10. Implementatiestatus na de grote uitwerkronde (16 december 2026)

**Kwaliteitsgates:** iOS-simulatorbuild, macOS-build, tvOS-build en signed iOS-device-build (`generic/platform=iOS`, team `87AUAV66A3`) zijn groen; `just ci` (secrets, doc-links, format-check, lint, unit tests) is groen. De package-testrun telt **1211 tests in 188 suites**.

Legenda: ✅ uitgewerkt · 🟡 grotendeels uitgewerkt / restpunt · ⛔ nog open (bewust of geblokkeerd)

| ID | Status | Toelichting / restpunt |
|---|---|---|
| ENG-01 | ✅ | `pr.yml` detecteert Xcode; `just build-macos` toegevoegd en in CI; `build.yml` bijgewerkt. |
| ENG-02 | ✅ | `swift test --parallel` stabiel; parallelle races geïsoleerd met injecteerbare `NotificationCenter`/`CurrentQueueStore`; 1211 tests groen. |
| ENG-05 | 🟡 | `scripts/release_zip.sh` + release-docs klaar. Versiebump 5.6→1.2.1 en tag vereisen maintainer-actie in Xcode UI (pbxproj-hook). |
| ENG-07 | ✅ | `THIRD_PARTY_NOTICES.md`, accurate `PRIVACY_POLICY.md`, README/TUFEIN-README GPL-/affiliatie-disclaimer en gecorrigeerde claims. |
| ENG-03 | ✅ | Diagnostiekview (logs met redactie, export, metadata) + Service Health-paneel (RYD/SB/DeArrow-status, cache wissen/retry). |
| ENG-04 | 🟡 | Launch/feed-hardening aanwezig; 1-uur soak en Instruments-meting op toestel nog uitvoeren. |
| ENG-06 | 🟡 | `AppSettings`/queue-seams opgeschoond; volledige WS4/WS5/WS7-decompositie blijft meerwerk. |
| PL-01 | 🟡 | PiP/audio/Now Playing-hardening en tests; 1-uur soak + 10 min achtergrond-matrix nog op toestel. |
| PL-02 | 🟡 | Handmatige PiP (JS) + auto-PiP (AVKit), chrome-vrij, audio-sessiefix en inline herstel op toestel getest; Shorts-portrait/rotatie/mini-player-matrix nog formeel doorlopen. |
| PL-03 | ✅ | Continue watching-shelf op Home (max 10, voortgang, verwijderen), resume-consistentie, minimize-save en Shorts-historie. |
| PL-04 | 🟡 | Caption-stijl (grootte/opacity/hoog contrast) live; audiotalen-picker ook op iOS; audio-only-instelling; TOS-captions/audiotracks blijven embed-beperking. |
| PL-05 | ✅ | Gedeelde `QueuePlaybackPolicy`, repeat off/one/all, shuffle, autoplay, queue leegmaken bij uitputting, Save Queue as Playlist. |
| PL-06 | 🟡 | Fallback-branch ongewijzigd; hardening nog niet uitgewerkt. |
| PL-07 | 🟡 | SponsorBlock-fouten worden niet meer gecachet, health-store en cachebeheer toegevoegd; volledige undo/report-pariteit op AVPlayer nog open. |
| PL-08 | 🟡 | Shorts-historie geregistreerd; bestaande swipe/standby-flow behouden; preload/portrait-PiP-matrix nog open. |
| PL-09 | ⛔ | Live 2.0/DVR nog niet uitgewerkt. |
| PL-10 | ✅ | Deadline-gebaseerde slaaptimer met einde-video-modus, fade-out, countdown in speler/menu's; timer overleeft background-foreground. |
| PL-11 | ⛔ | Advertentiemeting TOS-embed nog niet formeel uitgevoerd/vastgelegd. |
| YT-01 | ✅ | Liked videos (`LL`), geschiedenis per item verwijderen/wissen, Watch Later-membership/paginering en continue watching. Remote history-delete blijft API-beperking. |
| YT-02 | ✅ | Kanalen/playlists/did-you-mean in zoekresultaten, navigatie, filterpersistentie, tests (voice search niet toegevoegd). |
| YT-03 | 🟡 | Contentfilters/blocked-channels/safe mode en bestaande hide-opties; volledige feed-sectie-herordening en offline-UX nog deels open. |
| YT-04 | 🟡 | Watch page uitgebreid met incognito-badge/RYD/clutter-gates; end screens/playlistpaneel/"Watch on YouTube" nog open. |
| YT-05 | 🟡 | Bestaande subscribe/bell-mute in About; rijkere kanaalkop/zoeken in kanaal nog open. |
| YT-06 | 🟡 | Bestaande paginering/replies/likes/sortering/plaatsen/dislikes; bewerken/verwijderen/pinned nog open. |
| YT-07 | ⛔ | Live-badges/DVR/livechat nog niet uitgewerkt. |
| YT-08 | 🟡 | Save queue as playlist, multi-add API + multi-video picker, bestaande reorder; playlistcover/omschrijving/drag-reorder nog open. |
| YT-09 | 🟡 | Injectable notification service, round-robin poll, grouping, tap-cleanup/badge, pending cold-start deep link, permission helpers en tests; BGTask-registratie en uitgebreide permission-UI nog open. |
| YT-10 | ⛔ | Multi-account/sessiebeheer nog niet uitgewerkt. |
| VX-01 | ✅ | Globale incognito + history-pause gehandhaafd in TOS, Shorts, AVPlayer, WatchtimeTracker en lokale historie; badge op watch page. |
| VX-02 | ✅ | `ContentFilterPolicy` (keywords titel/kanaal/beschrijving, blocked channels, safe mode) toegepast op feeds/zoek/kanaal/playlist/RSS/Shorts/related. |
| VX-03 | ✅ | Hide shorts-rij, player-topcontrols en SponsorBlock-toasts (TOS); YouTube-embedchrome blijft embed-beperking. |
| VX-04 | ✅ | RYD exact/percentage/ratio-stijl, TTL/limiet/cache-statistieken, foutdetectie zonder negatieve cache, Service Health-paneel + cache wissen. DeArrow-rendering op TOS-kaarten blijft bestaand aandachtspunt. |
| VX-05 | ✅ | Configureerbare gevoeligheid/zones/double-tap/hold-for-speed/HUD/haptics in AVPlayer en TOS + Core-tests. |
| VX-06 | 🟡 | Custom speeds, per-kanaal snelheid, quality-memory, audio-only-instelling en live settings-propagatie; TOS-kwaliteit/audio-only blijft embed-beperking, custom-speed-editor in TOS-menu niet toegevoegd. |
| VX-07 | 🟡 | OLED/dark/light toegepast op iOS, design tokens, dichtheid; alternatieve app-iconen vereisen pbxproj-assetconfiguratie (niet toegestaan). |
| VX-08 | ✅ | PIN/Face ID-app-lock, settings-lock met biometrie, safe mode, PIN-toegankelijkheid; nood-ontgrendeling blijft gedocumenteerd aandachtspunt. |
| UX-01 | 🟡 | Tokens/palettes/motion toegevoegd en op hoofdschermen toegepast; niet elke legacy hardcoded stijl is gemigreerd. |
| UX-02 | ✅ | Eerste-start onboarding (login/guest, externe diensten, geen affiliatie, analytics-opt-in), privacyview, replay vanuit Settings. |
| UX-03 | 🟡 | Verbeterde lege/error-toestanden op nieuwe schermen; volledige audit van alle hoofdweergaven nog open. |
| UX-04 | ✅ | Doorzoekbare Settings, per-sectie reset, export/import met PIN-redactie, diagnostics. |
| UX-05 | 🟡 | Catalogus bijgewerkt met nieuwe EN/NL-strings; native NL-review blijft mensenwerk. |
| UX-06 | 🟡 | `AccessibilityID`-register, VoiceOver-labels in nieuwe views/PIN, deels Dynamic Type; grootschalige migratie van 225 raw IDs en volledige Dynamic Type-audit nog open. |
| UX-07 | ⛔ | Adaptieve iPad/Stage Manager-root bewust uitgesteld wegens regressierisico; bestaande iPad-rotatie/grids blijven. |
| UX-08 | 🟡 | Theme/OLED/contrast op nieuwe oppervlakken; volledige audit nog open. |
| ECO-01 | ✅ | URL-parsing uitgebreid (`live/embed/no-cookie`), Safari-content-SPA-detectie, Share-activatieregels; App Group-entitlement teruggedraaid voor Personal Team-builds. |
| ECO-02 | 🟡 | Widget-accessory-families en deep links verbeterd; App Group-entitlement kan niet mee met Personal Team-profielen, dus gedeelde widgetcontainer blijft fallback/leeg tot capability beschikbaar is. |
| ECO-03 | 🟡 | Extra App Intents (kanaal/Watch Later/queue/previous/audio-only), Spotlight-domeinen voor Watch Later/queue en AppEntry-sync; tvOS-intents nog open. |
| ECO-04 | 🟡 | Gedeelde `NowPlayingCommandCenter` tegen `removeTarget(nil)`-clash, instelbare skip-intervals, rijkere metadata, TOS `isLive`; TOS-AirPlay-kiezer nog open. |
| ECO-05 | ✅ | iOS-simulator, macOS en tvOS builds groen (tvOS-destination naar generic simulator; tvOS-unavailable APIs geguard). |

---

## 11. W2-uitwerkronde — "Best App Ever" (17 december 2026)

De masterplanning en volledige backlog staan in [`TUFEIN-2.0-ROADMAP.md`](TUFEIN-2.0-ROADMAP.md). Zeven parallelle agents plus twee follow-up-agents en een i18n-agent hebben de volgende statuswijzigingen opgeleverd. Kwaliteitsgates: **1413 tests in 229 suites**, `just ci` groen, iOS-simulator-, macOS-, tvOS- en signed iOS-device-build groen; catalogus **948 keys** (EN + NL).

| ID | Status | W2-resultaat / restpunt |
|---|---|---|
| PL-04 | 🟡 | Live settings-propagatie in AVPlayer/TOS/Shorts, custom speed-editor, DeArrow op TOS, audio-only swap; TOS-captions/audiotracks/audio-only blijven embedbeperking. |
| PL-06 | 🟡 | Veilige TOS-teardown/cancel + fatal-error banner; iOS AVPlayer-route alleen voor `signInRequired` (ADR-0006), fatale embedfouten tonen sluiten/opnieuw. |
| PL-07 | ✅ | SponsorBlock undo/report/toast-pariteit op TOS, AVPlayer én Shorts (`hideSponsorToasts` gerespecteerd) met tests. |
| PL-08 | 🟡 | Shorts mute-persistentie, pauze-controls, loop-toggle, echte historie-metadata en live settings; standby-preload blijft uit (ADR-0008) en portrait-PiP is device-blocked. |
| PL-09 | ✅ | Live/upcoming-parsing, live-badges, live-status, `LiveSeekPolicy`-clamping, JS `seekable`-rapportage en finite-window DVR-seek. |
| YT-03 | ✅ | Persistente hidden-video store (Not interested/Don't like), kanaal blokkeren, immediate hide, Home empty/error/retry met behoud van laatste feed. |
| YT-04 | 🟡 | End-cards overlay, playlist/queue-paneel op watch page, live/upcoming-badges, Watch on YouTube; instelbare actiebalk/YouTube-eigen end-screen verbergen blijft open/embedbeperking. |
| YT-05 | ✅ | Bell/mute-menu (lokaal gepersisteerd), client-side kanaalzoeken, banner/links/About-metadata en playlists-paginering; server-side bell-API is opaque. |
| YT-06 | 🟡 | Pinned/creator/hearted-badges, retry/load-error states; comment edit/delete/pin-endpoints blijven API-blocked. |
| YT-07 | 🟡 | Live-badges + read-only livechat-paneel met tolerante parser en graceful "Chat unavailable"; live-endpointrespons nog niet op toestel geverifieerd. |
| YT-08 | 🟡 | Playlist-header cover/titel/count/omschrijving tonen + drag-reorder/`.onMove` + multi-add; cover/omschrijving bewerken is API-blocked. |
| YT-09 | ✅ | BGAppRefreshTask-geregistreerd/gepland, permissie-status + Open Settings, per-kanaal mute-overzicht, badge-reset alleen foreground, pending-tap fallback zonder App Group, planner-tests. |
| YT-10 | ✅ | Meerdere accounts met geïsoleerde Keychain-services, accountswitcher, add/reauth/remove, per-account page ID, cookie/cache-evictie, foreground refresh en tests. |
| VX-06 | 🟡 | Custom-speed-editor in TOS-menu, snelheid bij pauze/ready, live settings; TOS-kwaliteit/audio-only/quality-memory blijven embedbeperking. |
| VX-07 | 🟡 | `appIconName`-instelling, picker met unavailable-uitleg en controller voorbereid; echte alternatieve iconen vereisen pbxproj/Info.plist/asset-actie in Xcode UI. |
| UX-01 | 🟡 | Semantische kleuren/typografie/tokens uitgebreid en toegepast op nieuwe state-views/RootView/Settings; legacy hardcoded stijlen blijven deels. |
| UX-03 | ✅ | `LoadStateViews`/`InlineErrorView` met retry/dismiss in Search, Library, Browse, RSS, Home, Channel, Playlist, Watch comments en ChannelSwitcher. |
| UX-05 | ✅ | 948 keys, alle nieuwe statische UI-strings EN + NL; native NL-review blijft mensenwerk. |
| UX-06 | 🟡 | Labels/44pt/`@ScaledMetric` en reduce-motion op aangeraakte schermen, `AccessibilityID` uitgebreid; volledige legacy-migratie/Dynamic Type-audit blijft open. |
| UX-07 | 🟡 | Veilige iPad-slice: 2-koloms watch page in regular width/Stage Manager; volledige sidebar/adaptieve root uitgesteld wegens UI-testregressierisico. |
| UX-08 | 🟡 | WCAG-contrasthelpers + tests voor dark/light/OLED; volledige audit van legacy-oppervlakken blijft open. |
| ECO-02 | ✅ | Widget-snapshot met Continue Watching/nieuw-upload-metadata, pure renderer, progress/fallback deep links en tests; App Group blijft optioneel. |
| ECO-03 | ✅ | App Group-vrije URL-handoff voor Share/Siri, Spotlight-identifier-mapping en sync/clear-hooks; macOS/tvOS App Intents blijven iOS-only. |
| ECO-04 | ✅ | TOS AirPlay-kiezer toegevoegd; gedeelde Now Playing-commandostructuur, skip-intervals en metadata bestonden al; AirPlay-routing is toestelvalidatie. |
| ENG-03 | ✅ | Redacted logs, cache/memory-diagnostics, Service Health uitgebreid met InnerTube/BotGuard. |
| ENG-04 | 🟡 | `PerformanceMetrics`/`PerformanceSignposts` + diagnostics/tests; formele 1-uur soak/15-min scroll-meting op toestel nog uitvoeren. |
| ENG-05 | 🟡 | Reproduceerbare zip opnieuw gegenereerd; versiebump 5.6→1.2.1/build en tag `v1.2.1` blijven maintainer-actie in Xcode UI. |
| ENG-06 | 🟡 | Logger-subsystemen/cache-seams/live settings opgeschoond; volledige WS4/WS5-decompositie blijft meerwerk. |

**Nog steeds bewust open:** PL-11 (advertentiemeting op toestel), comment/playlist/server-bell API-acties zonder geverifieerde payloads, TOS-embedgrenzen (captions/audiotracks/kwaliteit/audio-only/DVR-venster), iPads volledige sidebar-root, alternatieve iconen, macOS/tvOS App Intents, toestel-rooktest/soak en de versiebump/tag. Zie [`TUFEIN-2.0-ROADMAP.md`](TUFEIN-2.0-ROADMAP.md) §5 en §10 voor de volledige lijst.


---

## 12. W3-uitwerkronde — Fluid (17 december 2026)

Zie [`TUFEIN-FLUID-ROADMAP.md`](TUFEIN-FLUID-ROADMAP.md) voor de volledige planning en uitvoeringsstatus. Acht agents + i18n zijn geïntegreerd; catalogus **992 keys**.

- **PL-01/ENG-04 🟡:** off-main/gecoalesceerde thumbnailpipeline, display-aware decode en begrensd reconnect-herstel; formele toestelsoak/metingen nog open.
- **PL-11 🟡:** advertentiemetingprotocol in `docs/how-to/tos-ad-measurement.md`; meting zelf nog op toestel.
- **YT-04 🟡:** instelbare watch-actiebalk (migratie-safe) toegevoegd; YouTube-eigen end-screen blijft embedbeperking.
- **YT-07 🟡:** livechat pollt nu met continuation/`pollIntervalMs`/backoff; endpointverificatie op toestel nog open.
- **UX-01/UX-08 🟡:** Home/Channel/Playlist/ShortsCard op semantische tokens met reduce-motion en contrasttests.
- **UX-06 🟡:** speler volledig gelabeld (statuswaarden) en AccessibilityID’s centraal; legacy-restant blijft.
- **UX-07 🟡:** `.sidebarAdaptable` + ⌘-navigatie; toestelcheck van sidebar-inzet/Liquid Glass nodig.
- **S3/resilience:** offline-banner + retry-once auto-retry voor Browse/Search/Library; spelerherstel via `PlaybackReconnectPolicy`.
- **ECO-02/ECO-03 ✅:** Spotlight Continue Watching, widget accessory/systemExtraLarge-families, Safari-contextacties (inert tot `contextMenus`-permissie in manifest).


---

## 13. W4-uitwerkronde — Signature (17 december 2026)

Zie [`TUFEIN-W4-ROADMAP.md`](TUFEIN-W4-ROADMAP.md). Acht agents geïntegreerd; EN/NL-catalogus volgt in dezelfde ronde.

- **S1 Smart Queue/Radio:** Start Radio + Play Next uit related video's (`RadioQueueBuilder`, cap 25, Shorts/live-regels gedocumenteerd).
- **S2 Focus-mode:** FeedFocusMode all/noShorts/noLive/calm met migratie; filtert Home/Subscriptions in de viewmodels, picker in Interface-instellingen.
- **S4 Player-stats:** TOS Stats-for-nerds overlay uit bestaande VM-staat, sessie-toggle, geen verzonnen streamwaarden.
- **UX-07 🟡:** regular-width twee kolommen in Zoeken/Library + pointer-hover; sidebar uit W3 ongewijzigd.
- **ENG-06 🟡:** één Core NowPlaying-builder voor AVPlayer/TOS met pariteitstests.
- **ENG-04 🟡:** budgetevaluator + dashboard in Diagnostics/Service Health (`noData` is nooit falen).
- **VX-07 🟡:** Mono/Midnight-iconsets + `CFBundleIcons` klaar; build-setting is maintainer-actie in Xcode UI.
- **S6/ENG-02:** 39 parser-contracttests + `docs/how-to/device-smoke-checklist.md` voor de toestelronde.


---

## 14. W5-uitwerkronde — Optimaliseer alles (18 december 2026)

Zie [`TUFEIN-W5-ROADMAP.md`](TUFEIN-W5-ROADMAP.md) voor planning en status per agent.

- **Start:** niet-kritiek launchwerk uitgesteld tot na first-active (annuleerbaar); splash-timing puur en Reduce-Motion-veilig.
- **Surfaces browse/player/settings/channel:** tokenmigratie afgerond op alle hoofdschermen; speler-identifiers centraal (byte-identiek), browse-feeds lezen gecachte VM-lijsten i.p.v. per-render filteren.
- **ENG-06 🟡:** `InnerTubeAPI+Social` 1236→519 regels via nieuwe `+Comments`-extensie; Channel deels gesplitst. Grote spelerbestanden blijven vervolg-decompositie.
- **Dead code:** legacy app-struct, Shorts-spike en onbereikbare standby-promotie verwijderd (ADR-0008 gerespecteerd).
- **Lint:** niet-lengte-overtredingen in tests/BotGuardClient 128+21 → 5 resterend; baseline vernieuwd bij integratie.
- **i18n:** EN/NL voor W5 in dezelfde ronde; overige talen via `translate_strings.py` (uitkomst in §5 van de W5-roadmap).


---

## 15. W6-uitwerkronde — Compleet & gereleaset (19 december 2026)

Zie [`TUFEIN-W6-ROADMAP.md`](TUFEIN-W6-ROADMAP.md) voor planning, status en releaseprocedure.

- **ENG-06 🟡:** TOS-VM 1994→1488, Loading 1645→1238, Controls 1206→437 regels via mechanische splitsingen met identiteitscontroles.
- **YT-06 🟡:** comment edit/delete/pin-tokens worden defensief geparst en de UI ge-gate; versturen bewust niet geïmplementeerd (geen geverifieerde endpointvorm — niets verzonnen).
- **UX-01/UX-06:** ontbrekende typografie-tokens toegevoegd; Reduce Motion nu ook op PlayerView-overlays.
- **UX-07:** macOS Navigation-menu + tvOS-focusrouting gerepareerd (kolom-behoudend, dode Zoekknoppen werken weer).
- **ENG-04:** TOS-embedlaadtijd meetbaar (`tosEmbedReady`) + idle-tick-dedupe aan Swift-zijde.
- **S6:** hermetische UI-smoke voor W2–W5-features in bestaande UITest-bestanden.
- **Release:** push + tag `v1.2.1` + GitHub-release met reproduceerbare zip (zie W6-roadmap §2); `MARKETING_VERSION` blijft maintainer-bump in Xcode UI.


---

## 16. W7-uitwerkronde — Swipe-down pop-up (19 december 2026)

Zie [`TUFEIN-W7-ROADMAP.md`](TUFEIN-W7-ROADMAP.md). Prioriteit: swipe-down naar pop-up venster.

- **⭐ Swipe-down → mini-player in TOS én AVPlayer:** interactieve animatie (offset/scale/radius), drempel 90pt of 800pt/s, terugvering eronder, Reduce Motion-only drempel; botsingsvrij met scrub/volume/brightness/swipe-nav via de gedeelde modifier + pure `SwipeDownIntent`-arbitrage in Core.
- **Shorts:** alleen een trek die in de bovenste 12% begint kan dismissen; paging blijft overal elders exact gelijk.
- **Pop-up zelf:** swipe-up klapt uit, swipe-down sluit, met VoiceOver-acties.
- **PiP-keten:** mini → achtergrond → auto-PiP opgeschoond (duplicaat-JS-events gededupeerd, stuck flags na reload gefixt).
- **Embed:** JS pauzeert identieke ticks bij gepauzeerd/verborgen video.


---

## 17. W10-uitwerkronde — Laatste gaten (19 december 2026)

Zie [`TUFEIN-W10-ROADMAP.md`](TUFEIN-W10-ROADMAP.md).

- **Comments:** delete/edit versturen geïmplementeerd uit geverifieerde publieke bronvormen (optimistisch + rollback); pin blijft geblokkeerd tot een creator-capture de vorm bewijst.
- **Playlists:** beschrijving bewerken geïmplementeerd (`ACTION_SET_PLAYLIST_DESCRIPTION`, YouTube.js-bewijs); privacy/cover geen verifieerbare vorm gevonden.
- **PiP:** async start-falen landt op mini + Home via pure policy.
- **Iconen:** Mono/Midnight actief in de build (bewijs in `Assets.car`); kiesbaar in Instellingen → Interface.
- **Settings-zoeken:** 98/98 rijen vindbaar (Focus Mode + Service Health toegevoegd).
- **Embed:** adaptieve JS-cadans (verborgen = stop, pauze = 1000ms).
- **Fallback-dedupe:** bewust níét gedaan — de twee clientenlijsten verschillen semantisch; WS4 StreamSource blijft de route.
