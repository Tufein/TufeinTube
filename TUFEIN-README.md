# TufeinTube (iOS)

Een volwaardige native YouTube-client voor iPhone/iPad, als gebrande fork van
[SmartTubeIOS](https://github.com/milika/SmartTubeIOS) (GPL-3.0). Geen first-party
advertenties of tracking; de TOS-embed (WKWebView) kan wel YouTube's eigen advertenties
tonen (dat wordt op toestel gemeten en de claim wordt daarop afgestemd — zie de roadmap).
Met o.a.:

> **Roadmap:** zie [`TUFEIN-2.0-ROADMAP.md`](TUFEIN-2.0-ROADMAP.md) voor de masterplanning
> ("Best App Ever"), [`TUFEIN-FEATURE-ROADMAP.md`](TUFEIN-FEATURE-ROADMAP.md) voor de
> featureplanning/status per release en [`TUFEIN-ROADMAP.md`](TUFEIN-ROADMAP.md) voor
> kwaliteitslat en risico's.

> **Geen affiliatie:** TufeinTube is een onafhankelijk open-sourceproject en is **niet
> verbonden aan, goedgekeurd door of gesponsord door YouTube, Google LLC of het upstream
> SmartTube-project**. YouTube en Google zijn handelsmerken van Google LLC. Gebruik van
> YouTube valt onder Google's voorwaarden en privacybeleid.

> **GPL-3.0 bronvermelding:** TufeinTube is vrije software onder GPL-3.0 (zie `LICENSE`).
> De volledige corresponderende broncode staat in deze repository
> (<https://github.com/Tufein/TufeinTube>) en upstream
> (<https://github.com/milika/SmartTubeIOS>). Bij publieke distributie van een build of
> aangepaste versie moet je de bron onder GPL-3.0 openbaar beschikbaar stellen en de
> notices in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md) bewaren. Zie ook
> [`PRIVACY_POLICY.md`](PRIVACY_POLICY.md) voor wat lokaal wordt opgeslagen en welke
> netwerkverzoeken de app doet.

- **SponsorBlock per categorie** instelbaar (zie onderaan), inclusief skip-melding,
  undo en report-pariteit op TOS, AVPlayer én Shorts
- **Meerdere Google-accounts** met accountswitcher, Brand Accounts, per-account Keychain
  en foreground token-refresh
- **Live-badges, scheduled staten en read-only livechat** (experimenteel met nette
  fallback), plus end-cards en een playlist/queue-paneel op de watch page
- **Picture-in-Picture**, Shorts (mute-persistentie, loop-toggle, pauze-controls),
  Home/Abonnementen/Zoeken/Geschiedenis, **kanaalzoeken/ bell-menu**, **playlist
  drag-reorder/cover/omschrijving** en comments met pinned/creator/hearted-badges
- **Upload-meldingen** (opt-in) met permissie-UI, per-kanaal mute-overzicht en
  BGAppRefreshTask-achtergrondplanning
- **HLS/DASH-streaming** (AVPlayer op tvOS/macOS) en TOS-embed (standaard op iOS),
  custom speeds/per-kanaal snelheid, slaaptimer, AirPlay-kiezer en 2-koloms iPad-watch page
- DeArrow-titels/thumbnails, ondertitels/audiotracks (waar embed/AVPlayer het toelaat)

**Nuance over downloads:** downloads zijn standaard **niet** gecompileerd.
`ENABLE_DOWNLOADS` staat nergens aan (de downloadcode zit achter `#if ENABLE_DOWNLOADS`),
dus de downloadfunctie zit er in een gewone build niet in.

**Platforms en macOS:** primair doel is iPhone/iPad (iOS/iPadOS 17+), geleverd als bron +
persoonlijke Xcode-build (Personal Team), niet via App Store/TestFlight. Het Xcode-project
bevat daarnaast een **native macOS 14+ target** (géén Mac Catalyst; compile-check met
`just build-macos`) en het upstream tvOS-target (`just build-tvos`); die targets blijven
compileren maar horen niet bij de persoonlijke TufeinTube iPhone-zip/flow.

Dit pakket is hier **niet** met Xcode gebouwd (dat kan alleen op je Mac). Let op:
in `project.pbxproj` staat `MARKETING_VERSION` inmiddels op **1.2.2** (build 25) —
de bump van upstream 5.6/24 naar 1.2.2/25 is door de maintainer in de **Xcode UI**
gedaan (agents mogen `project.pbxproj` niet aanpassen; volgende bumps horen daar
ook thuis). `SmartTubeApp/Config/Base.xcconfig` bevat dezelfde waarden (1.2.2/25),
maar is **niet** aan het project gekoppeld; aanpassingen daar hebben geen effect.
Zie [`docs/how-to/release.md`](docs/how-to/release.md).

## Snelste route met een gratis Personal Team

> **Al gedaan in dit project:** de entitlements zijn opgeschoond (geen iCloud en
> geen App Groups meer — zie hieronder). `GoogleService-Info.plist` is gitignored; in
> een verse checkout kopieer je `SmartTubeApp/SmartTubeApp/GoogleService-Info.plist.example`
> naar `SmartTubeApp/SmartTubeApp/GoogleService-Info.plist` (de pbxproj verwijst naar dat
> pad). Je hoeft geen capabilities meer te verwijderen; analytics staat standaard uit,
> dus de voorbeeldwaarden worden niet gebruikt.

Voor een persoonlijke build met een gratis Personal Team:

a. **Kies je Personal Team in Xcode** bij het target **SmartTube**
   (Signing & Capabilities → Team). Voor de extensie-/widgettargets: zie stap c.
b. **iCloud/App Groups:** al verwijderd uit alle entitlements-bestanden van dit
   project (app-sandbox en network.client staan er nog; extensies hebben een
   lege dict). Zie je ze in Xcode toch nog staan (oude gecachte weergave),
   verwijder ze dan daar met de min-knop. De app blijft werken; alleen
   iCloud-sync en gedeelde opslag met extensies vervallen, want de code leest
   de app-group optioneel (`if let`/`guard let` op `UserDefaults(suiteName:)`).
c. **Nog te doen bij de extensies:** kies per extensie-/widgettarget in Xcode
   je Team én een unieke Bundle Identifier (de upstream-id's zoals
   `com.void.smarttube.app.shareextension` zijn al in gebruik bij het
   upstream-team). Gebruik je de extensies niet? Dan is het simpeler: verwijder
   ze uit het app-target (Build Phases → “Embed App Extensions” /
   “Embed Foundation Extensions” → min-knop) en sluit de extensie-targets erna;
   dan hoeven ze ook niet te signeren.
d. **Firebase:** kopieer `GoogleService-Info.plist.example` uit de repo naar
   `SmartTubeApp/SmartTubeApp/GoogleService-Info.plist` als dat bestand nog ontbreekt
   (het is gitignored). Dat volstaat, want **analytics staat in deze fork standaard uit**
   (`disableAnalytics = true` in `AppSettings.swift`), dus `FirebaseApp.configure()` wordt
   overgeslagen en de nep-waarden worden niet gebruikt. Let op: had je de app al eerder
   geïnstalleerd, dan kan in je bewaarde instellingen nog “analytics aan” staan. Zet dan
   in de app onder **Instellingen > About** de schakelaar “Disable Analytics & Crash
   Reporting” **aan** en herstart de app (of verwijder de app en installeer vers).
   Faalt de build op het Crashlytics Run Script, zet die fase dan in Xcode uit
   (Build Phases → de “Run Script”-fase van target SmartTube; zie ook stap 2).
e. **Run (⌘R)** op je iPhone. Eerste keer: ontwikkelaarsprofiel vertrouwen via
   **Instellingen > Algemeen > VPN & Apparaatbeheer** op de iPhone.
f. Wil je later écht iCloud of Firebase/analytics? Dan heb je een **betaald
   Developer-account** nodig voor iCloud (capabilities weer aanzetten in Xcode;
   die voegt ze dan weer aan de entitlements toe) of een **gratis
   Firebase-project** met een echte plist (analytics weer aanzetten).

De gedetailleerde stappen hieronder blijven gelden, met deze snelste route als
uitgangspunt.

## Uiterlijk, icoon & layout

- **Icoon:** YouTube-achtige rode afspeelknop op donkere Tufein-achtergrond,
  met mintkleurige baanring en sterretje als signatuur. Zowel het grote
  1024-formaat als alle kleinere formaten zijn vernieuwd.
- **Splashscreen:** donker (`#06080D`) met het logo, de naam "TufeinTube" en
  de regel "Video zonder reclame · SponsorBlock". Omdat de app zelf ook in
  dat donker opent, loopt het splashscreen naadloos in de app over (geen
  witte flits).
- **Layout in de app:** altijd donker thema (iOS), achtergrond overal
  `#06080D`, tint volgt je accent-instelling in de app, en
  tab-overgangen zijn soepel geanimeerd (0,25s ease-in-out), zodat de
  schermen rustig in elkaar overvloeien.
- **Na deze update:** verwijder de oude app van je iPhone en doe in Xcode
  een Clean Build Folder (**⌘⇧K**) voordat je opnieuw Run drukt — iOS
  cached iconen en lanceerschermen anders nog even.
- **Geanimeerde intro:** bij het opstarten verschijnt kort het splashlogo
  met een zachte veer-animatie en fade-out naar de app (tikken = overslaan).
- **Videokaarten:** grotere hoekradius (16pt), zachte schaduw en steviger
  titeltypografie in de feeds, zodat alles rustiger en moderner oogt.
- **Tabbalk:** op iOS 26 automatisch Liquid Glass (systeemstijl); of dat
  aanstaat, stel je in via de instelling daarvoor in de app.
- **Bundle-ID's staan al uniek ingesteld** (`com.tufein.tube.app` voor de
  app, `…shareextension` / `…safariextension` / `…downloadwidget` voor de
  extensies, `…uitests` voor de tests) en het upstream-team is leeggemaakt —
  je hoeft alleen in Xcode je eigen Team te kiezen.
- **Watch page (iOS, portret):** onder de speler staan nu titel, weergaven/datum,
  kanaalrij, Like/Dislike, Share, Save, de beschrijving, comments en "Up next"
  related video's, net als in de YouTube-app. Liggend blijft de speler fullscreen.
- **Watch page extra's:** klikbare hoofdstukken en timestamps, wachtrij
  (toevoegen/volgende), opslaan in playlists, delen op het huidige tijdstip,
  SponsorBlock-indicator, echte kanaalavatar, Watch Later met bevestiging en
  haptics bij Like/Dislike.
- **Abonneren/afmelden:** in-app subscribe/afmelden op de kanaalpagina en
  watch page, met de echte abonneestatus uit YouTube en rollback bij een
  fout. Kanaal- en watch-page-belmenu's persisteren een lokale mute-keuze
  (`ChannelNotificationSeenStore`), die ook door uploadmeldingen wordt gehonoreerd.
- **Comments met paginering, replies, likes, dislikes, sortering en plaatsen:** op de
  watch page kun je meer reacties laden, reply-threads openen/verbergen, liken/disliken,
  sorteren en zelf reageren; pinned/creator/hearted-badges en retry-states zijn
  toegevoegd. Edit/delete/pin-acties wachten nog op geverifieerde InnerTube-payloads.
- **Kanaaltabs:** Videos, Shorts, Live, Playlists en About op de
  kanaalpagina; playlistkaarten openen in de playlistweergave en About
  toont de volledige beschrijving en statistieken.
- **Playlistbeheer:** nieuwe privéplaylist maken (met de huidige video),
  bestaande playlists hernoemen/verwijderen, multi-video add, cover/titel/omschrijving
  tonen en volgorde wijzigen met drag-reorder (`Reorder`-modus) of Move Up/Move Down;
  Watch Later/Liked Videos zijn beschermd. Lege playlists maak je met de +-knop in
  Library (tab Playlists); hernoemen/verwijderen kan ook vanuit de playlistweergave.
- **Reacties plaatsen:** top-level reacties en antwoorden plaatsen vanaf
  de watch page (met foutmelding als YouTube weigert).
- **Speler-details:** seek-intervallen instelbaar (ook op iOS), snelheid
  per kanaal onthouden, en datumlabels in de systeemtaal (EN/NL).
- **Nederlands + Engels:** de UI-stringcatalogus bevat nu **948 keys** met EN + NL
  (inclusief alle W2-schermen; Nederlands deels automatisch vertaald — native review
  blijft mensenwerk). De app volgt de systeemtaal en relatieve datums zijn locale-bewust.
- **SponsorBlock-tijdlijn & About-branding:** op de watch page staat een
  gekleurde SponsorBlock-tijdlijn boven de hoofdstukken (kleur per categorie,
  tikken springt naar dat punt of naar het segment; te verbergen via
  Instellingen > Watch Page > Show SponsorBlock Info). De About-sectie in
  Instellingen opent met het TufeinTube-logo, links naar deze fork op GitHub
  én upstream SmartTubeIOS, plus de GPL-3.0-licentievermelding.
- **Weergaven & uploadleeftijd op elke feedkaart (15 dec):** de Home-feed,
  abonnementen, kanaalvideo's en Shorts-kaarten tonen nu de views en de
  uploadtijd onder de kanaalnaam, in YouTube-notatie (`131K`, `5mo ago`,
  `17y ago`). De parser leest de 2026-indeling van zowel TVHTML5-tiles
  (alles op één regel) als WEB-lockups (één of twee regels), plus de
  compacte datumnotatie en een fallback naar de ruwe API-tekst.
- **Kanaalstatistieken (15 dec):** de kanaalkop toont de `@handle`, het
  aantal abonnees en het aantal video's (bijv. `4.57M subscribers · 445 videos`),
  inclusief kanaalbeschrijving en avatar; de watch page-kanaalrij toont het
  aantal abonnees en het like-knopje het echte like-aantal van YouTube.
- **Return YouTube Dislike (15 dec):** schakelbaar onder **Instellingen >
  Return YouTube Dislike**. Op de watch page zie je dan de geschatte
  dislike-count naast de duim-omlaag-knop en een like/dislike-ratiobalk
  (mint = likes, rood = dislikes); de likes komen uit YouTube zelf, de
  dislikes uit `returnyoutubedislikeapi.com` (met cache en nette fallback
  als de API niet bereikbaar is).
- **Extra Vanced/ReVanced-achtige opties (15 dec):**
  **Instellingen > Player > Keep Screen On While Playing** houdt het scherm
  wakker tijdens afspelen, en **Instellingen > Watch Page > Show Description**
  verbergt desgewenst het beschrijvingsblok.

## W2-ronde — "Best App Ever" (17 december 2026)

In deze ronde zijn o.a. toegevoegd: multi-account/switcher, achtergrond-uploadmeldingen
met permissie- en kanaalbeheer, live-badges/read-only livechat/DVR-seek, end-cards en
playlist/queue-paneel op de watch page, kanaalzoeken/bell/header-links, persistente
feedfeedback, playlist drag-reorder/header, comment-badges/retry, SponsorBlock-pariteit
(undo/report) op alle spelers, Shorts mute/loop/pauze-controls, TOS custom speeds/AirPlay/
DeArrow, iPad 2-koloms watch page, breed toegankelijke empty/error/offline-states,
veilige diagnostics/Service Health/performance-signposts, App Group-vrije Share/Siri-
deeplinks en widget-snapshots. Zie `TUFEIN-2.0-ROADMAP.md` en `TUFEIN-FEATURE-ROADMAP.md`
§11 voor de volledige status en eerlijke restpunten (TOS-embedbeperkingen, API-blocked
acties, versiebump in Xcode UI, toestel-rooktest/soak).

## Vereisten

- Mac met **Xcode 26+** en internet (Xcode downloadt o.a. het SPM-pakket
  `firebase-ios-sdk` automatisch)
- Een **Apple-team** voor signing (gratis Personal Team: zie de snelste route
  hierboven; betaald account: zie stap 4)
- Een iPhone met iOS 17+ om op te draaien
- `GoogleService-Info.plist` in `SmartTubeApp/SmartTubeApp/` (gitignored; kopieer het
  voorbeeldbestand als het ontbreekt — zie stap 2)

## Stap 1: uitpakken

Pak de zip uit, bv. op je Bureaublad. De map heet `SmartTubeIOS`.

## Stap 2: Firebase / Crashlytics

De iOS-build verwacht een bestand `GoogleService-Info.plist` in
`SmartTubeApp/SmartTubeApp/` (dat staat in de Resources-stap van de pbxproj).
Zonder dat bestand **faalt de build** met *“Build input file cannot be found”*.

In deze fork is dat alvast opgelost:

- **Kopieer het voorbeeld:** `GoogleService-Info.plist` is gitignored en staat niet in
  een verse clone. Kopieer `SmartTubeApp/SmartTubeApp/GoogleService-Info.plist.example`
  naar `SmartTubeApp/SmartTubeApp/GoogleService-Info.plist` (de pbxproj verwijst naar dat
  pad). Analytics staat standaard uit (`disableAnalytics = true`), waardoor
  `AppEntry.swift` `FirebaseApp.configure()` helemaal overslaat; de voorbeeldwaarden
  worden dan niet gebruikt en de app start gewoon. Alle `CrashlyticsLogger`-aanroepen
  zijn bovendien bewaakt met `guard isEnabled` (standaard `false` in tests/buiten de app),
  dus ze raken Crashlytics nooit aan als analytics uit staat.
- **Alleen als je analytics wél wilt:** maak een gratis Firebase-project aan,
  voeg een iOS-app toe met jouw bundle-id (zie stap 4), download de echte
  `GoogleService-Info.plist`, vervang daarmee het bestand in
  `SmartTubeApp/SmartTubeApp/` en zet “Disable Analytics & Crash Reporting”
  in de app uit.
- **Crashlytics Run Script uitzetten:** het script dat bij de build de
  Crashlytics-symbolen verwerkt is een gewone Run Script-fase van het target:
  **SmartTube → Build Phases → “Run Script”** (de onbenoemde shell-scriptfase
  in `SmartTubeApp/SmartTubeApp.xcodeproj/project.pbxproj` met
  `firebase-ios-sdk/Crashlytics/run` en `-gsp .../GoogleService-Info.plist`).
  Vink die fase uit of verwijder hem in Xcode als de build daarop faalt.
  (Het tvOS-target “Smart Tube” heeft eenzelfde fase; het iOS-target is degene
  die je voor TufeinTube gebruikt.)

## Stap 3: openen en Team kiezen

```bash
open SmartTube.xcworkspace
```

Kies het schema **SmartTube** en selecteer je iPhone als bestemming. Zet bij het
target **SmartTube** onder **Signing & Capabilities** je eigen **Team** aan — de
pbxproj heeft namelijk een hardcoded upstream `DEVELOPMENT_TEAM`. Bij de
extensie-/widgettargets doe je hetzelfde (Team + unieke Bundle Identifier), of
je verwijdert ze uit de Embed-fasen zoals in de snelste route (stap c).

Let op: de `.xcconfig`-bestanden in `SmartTubeApp/Config/` worden door dit
Xcode-project **niet** gebruikt. Vul daar geen Team-ID in en verwacht er geen
effect van; signing stel je in Xcode zelf in. De versiebump naar 1.2.2 (build 25)
is al gedaan; verdere bumps gebeuren in Xcode UI (target **SmartTube** →
General/Identity); agents kunnen `project.pbxproj` niet aanpassen en
`Base.xcconfig` (1.2.2/25, maar niet gekoppeld) heeft geen effect.

## Stap 4: bundle-ID's (vooral interessant bij een betaald account)

De upstream bundle-id in de repo is `com.void.smarttube.app`. In jouw eigen
Xcode heb je die inmiddels al aangepast naar **`com.tufeintube.app`**; de
app-group heet daar **`group.com.tufeintube.app`**. In de bestanden van dit
project zijn de entitlements inmiddels opgeschoond, dus iCloud/App Groups
hoeven voor een gratis Personal Team niet meer verwijderd te worden.

Alleen als je ze later mét een **betaald** account weer wilt gebruiken, zet je
de capabilities in Xcode weer aan (Xcode voegt ze dan weer aan de entitlements
toe) en zorg je dat bundle-id, app-group en iCloud-container bij elkaar passen.
Bijwerken van de app-group is aan te raden boven verwijderen als je de gedeelde
opslag met extensies wilt behouden; de code in deze repo gebruikt upstream nog
`group.com.void.smarttube` voor `UserDefaults(suiteName:)`, dus naam en code
moeten uiteindelijk overeenkomen. De keychain-service `com.smarttube.auth`
(in `TokenManager.swift`) kan gewoon blijven staan.

## Stap 5: Run

Druk op **Run (⌘R)** met je iPhone geselecteerd. Eerste keer op de iPhone: ga naar
**Instellingen > Algemeen > VPN & Apparaatbeheer** en vertrouw je
ontwikkelaarsprofiel, daarna start TufeinTube gewoon vanaf het homescreen.

## Weergavenaam

De Info.plist van het iOS-target (`SmartTubeApp/SmartTubeApp/Info.plist`, en de
macOS-variant) heeft `CFBundleDisplayName = TufeinTube` en dat bepaalt de
weergavenaam: dit target gebruikt geen `GENERATE_INFOPLIST_FILE`, dus de
`INFOPLIST_KEY_CFBundleDisplayName` in de pbxproj wordt genegeerd. Zie je in
Xcode toch nog “Smart Tube” staan, pas de naam dan daar aan.

## Icoon

Het 1024×1024-formaat in
`SmartTubeApp/SmartTubeApp/Assets.xcassets/AppIcon.appiconset/` is vervangen door
het Tufein-raketicoon (ook de dark-variant). De kleinere formaten in die set zijn
nog de originele SmartTube-iconen; in Xcode kun je ze desgewenst opnieuw genereren
vanuit de 1024 als je dat mooier vindt.

## SponsorBlock instellen

In de app: **Instellingen > SponsorBlock**. Zet “Enable SponsorBlock” aan en stel
per categorie in: **Skip** (automatisch overslaan), **Show Toast** (melding met
knop om zelf te skippen, met undo) of **Nothing** (gewoon doorspelen). Categorieën:
`sponsor`, `selfpromo`, `interaction`, `intro`, `outro`, `preview`, `filler`,
`music_offtopic` en `poi_highlight`. Standaard staan `sponsor` en `selfpromo` op
Skip en `interaction`, `intro`, `preview` en `music_offtopic` op Show Toast.
Daarnaast zijn er een minimale segmentlengte en een lijst met uitgesloten kanalen.

## Licentie

GPL-3.0 (zie `LICENSE`). Persoonlijk gebruik is geen probleem. Bij publieke
distributie moet de broncode openbaar blijven en onder dezelfde licentie
beschikbaar zijn — dat geldt bij een fork van SmartTubeIOS dus ook voor TufeinTube.
De volledige corresponderende bron staat op <https://github.com/Tufein/TufeinTube>
en upstream op <https://github.com/milika/SmartTubeIOS>. Derden-notices (yt.solver
Unlicense/ISC/MIT, Firebase Apache-2.0, SponsorBlock/DeArrow/RYD-diensten) staan in
[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md); het privacybeleid staat in
[`PRIVACY_POLICY.md`](PRIVACY_POLICY.md). TufeinTube is niet verbonden aan YouTube,
Google of het upstream SmartTube-project.

## Foutoplossing (FAQ)

- **“Build input file cannot be found”** bij `GoogleService-Info.plist` → het
  bestand is gitignored; kopieer `GoogleService-Info.plist.example` naar
  `SmartTubeApp/SmartTubeApp/GoogleService-Info.plist`. Faalt de build op de
  Crashlytics-fase, zet dan in Xcode bij target SmartTube de “Run Script”-fase
  onder Build Phases uit of weg.
- **Signing-error bij extensies/widget, of “bundle identifier is not available”**
  → kies per extensie-/widgettarget in Xcode je Team en een unieke Bundle
  Identifier, of verwijder de extensies uit de Embed-fasen van het app-target
  (zie snelste route, stap c). iCloud/App Groups hoef je niet meer te verwijderen:
  die zijn uit de entitlements van dit project gehaald. De `.xcconfig`-bestanden
  hebben hierop geen invloed.
- **Crash direct bij het opstarten** → bijna altijd Firebase/analytics. Controleer
  dat `disableAnalytics` aan staat (standaard **aan** in deze fork; bij een bestaande
  installatie de schakelaar in Instellingen > About zelf aanzetten en herstarten,
  of de app vers installeren) én dat er een `GoogleService-Info.plist` in
  `SmartTubeApp/SmartTubeApp/` ligt. Zet je analytics bewust aan, dan heb je een
  echte plist van een Firebase-project met jouw bundle-id nodig.
- **Versie in de app is niet 1.2.2 (build 25)** → controleer in Xcode UI (target
  SmartTube → General/Identity) dat Version op 1.2.2 en Build op 25 (of hoger) staan;
  `project.pbxproj` mag niet met de hand worden bewerkt en `Base.xcconfig` is niet
  gekoppeld.
