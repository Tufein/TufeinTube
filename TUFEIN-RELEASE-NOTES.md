# TufeinTube — release notes

## W18-ronde — Shorts-mute, watchpage-vertalen, downloads-afwerking en opgeruimde engines (21 december 2026)

- **Shorts SponsorBlock-mute:** de per-categorie actie **Mute** geldt nu ook in
  de Shorts-feed: tijdens een gemute segment blijft de Short gewoon doorspelen
  (geen seek-skip) en wordt het volume via de embed op nul gezet; bij het
  einde van het segment, weg- of terugpagen, pauzeren/hervatten en het
  verlaten van de speler wordt het normale volume hersteld (§15b).
- **Watchpage-reacties vertalen:** de comments-sectie van de watch page biedt
  dezelfde **Translate**-actie als de overlays: een buitenlandse reactie wordt
  in jouw taal getoond en met dezelfde knop weer op het origineel gezet,
  terwijl auteur, tijd en like-status van de reactie zelf blijven. Offline
  faalt het eerlijk (geen verzonnen vertaling). Waar de vorm niet bewezen is,
  blijft de actie verborgen in plaats van een nepknop te tonen (§15c).
- **Downloads afgewerkt:** een playlist-download toont in Downloads hoeveel
  video's **overgeslagen** zijn omdat ze al in het archief zaten; playlist-jobs
  en hun wachtrij **overleven een force-quit/herstart** (hervatten volgens de
  bestaande eerlijke Range-regels, anders een zichtbare verse start); en de
  formaatkiezer toont bij een gemuxed formaat de **totale grootte**
  (video + audio) waar de parser beide lengtes levert. Waar een componentlengte
  onbekend is, blijft de grootte eerlijk weg in plaats van verzonnen (§15d).
- **Transcript-taal onthouden:** de in de transcript-viewer gekozen taal is nu
  een bewaarde instelling: na het sluiten van de viewer én na een herstart
  opent het transcript weer in die taal, met een eerlijke terugval op een
  aangeboden track als een video die taal niet heeft. Zoeken, tikken-op-regel
  en kopiëren/exporteren blijven werken in de gekozen taal (§15e).
- **Pin en playlist-privacy (+cover) — alleen waar bewezen:** de acties zijn
  voor W18 opnieuw tegen actuele publieke vormen geverifieerd. Waar die vorm
  bewezen is, kun je je eigen reactie vastzetten/ontzetten en de privacy (en,
  waar aangeboden, de cover) van je eigen playlist wijzigen, met de nieuwe
  staat die na heropenen/relaunch blijft staan. Waar het bewijs ontbreekt,
  blijven de acties bewust verborgen en als gedocumenteerde grens beschreven
  in plaats van een nepactie te tonen (§15f).
- **Hoofdstukken in downloads — alleen waar een speler ze terugleest:** de
  muxer-verkenning embedt hoofdstukmarkeringen alleen als een externe speler ze
  daadwerkelijk uit het enkele gedownloade bestand kan lezen én de
  audio/video-tracks intact blijven (volledige duur speelbaar). Lukt dat niet,
  dan blijft de bestaande grens gelden (metadata wel, hoofdstukken niet) en
  wordt dat zo gerapporteerd in plaats van ingebedde hoofdstukken te claimen
  (§15g).
- **Interne decomposities — geen gedragsverandering:** de
  fallback-attempt-logica is naar een eigen stream-attempt-engine geëxtraheerd
  en de LibraryView-secties (history/abonnementen/playlists) zijn in eigen
  bestanden gesplitst. Er zijn geen nieuwe knoppen, menu's of gedrag; de
  bestaande tests en de toestel-regressie (§15h) bewaken dat het gedrag
  identiek blijft. Dit is uitsluitend een onderhoudsverbetering.
- **Locale-nazorg:** hardnekkige Engelse feature-labels zijn vertaald in het
  **Oekraïens (uk)**, **Zweeds (sv)**, **Fins (fi)**, **Tsjechisch (cs)**,
  **Hongaars (hu)** en **Roemeens (ro)** (met een controle voor het
  **Grieks (el)**) waar het gewone UI-labels betreft; dit is woordenwerk zonder
  eigen smoke-stap (kruisverwijzing §14f).
- **Release-CI betrouwbaarder (releaseproces, geen app-functie):** de
  TOS-speler type-check die op de release-runner kon time-outen is opgebroken
  (logica naar een viewmodel-helper) en de **SwiftLint-versie in de
  release-workflow is vastgepind**, zodat een getagde release niet struikelt
  over een runner-specifieke type-check of een verschoven lintregel. De
  workflow is bovendien als **dry-run op `main`** te draaien zodat de groene run
  vóór de tag bewezen is; bij een echte tag worden de bron-zip, de ongetekende
  IPA en de AltStore-bron nog steeds automatisch gepubliceerd (zie
  [`docs/how-to/install-altstore.md`](docs/how-to/install-altstore.md)). De
  CI-run zelf is geen toestel-smoke-item (§15a is daar bewust N-A).
- **Nog te verifiëren op toestel (eerlijke kanttekening):** het hoorbare
  mute-gedrag en het volumeherstel in Shorts bij paging/seek, de
  watchpage-vertaling (tonen, origineel terug, offline-eerlijkheid), het
  skipped-aantal en de playlist-job over een herstart, de formaattotalen, de
  transcript-taal na herstart, en de voorwaardelijke pin/privacy- en
  hoofdstuk-legs zijn pas “geverifieerd” na de toestel-smoke
  (`docs/how-to/device-smoke-checklist.md` §15); de simulator kan geen
  PiP/VP9/AV1 draaien en bewijst dit deel dus niet. Dit hoofdstuk noemt bewust
  geen definitieve versie/build: die wordt bij de releasepoort door de
  integrator gebumpt en in de gebouwde app én de IPA geverifieerd vóór tagging.

---

## V5.0-ronde — TOS-cast via resolutie, SponsorBlock-mute, slimmere downloads en acht nieuwe talen (21 december 2026)

- **TOS-casten zodra resolutie kwalificeert (voorwaardelijk):** in de
  TOS-speler verschijnt een cast-knop alleen als deze build erin slaagt de
  stream-URL van de huidige video betrouwbaar te resolven én die URL de
  cast-controle passeert; dan cast je de video naar een Chromecast op
  hetzelfde netwerk en bedien/stop je de sessie vanaf de telefoon. Slaagt
  resolutie niet, dan blijft de knop in TOS bewust verborgen in plaats van
  een nepknop te tonen die niets kan casten — die grens staat in de
  toestelchecklist §14a. Het bestaande casten op de AVPlayer blijft
  ongewijzigd (§13b).
- **SponsorBlock-actie “Mute” per categorie:** naast overslaan, toast en
  niets kun je een categorie nu op **Mute** zetten: tijdens een segment
  wordt het volume op nul gezet (de video blijft gewoon spelen, hij springt
  het segment niet voorbij), en daarna wordt het vorige volume altijd
  hersteld — ook als je uit het segment zoekt, pauzeert/hervat, of de video
  eindigt of wisselt terwijl het segment nog gemuted is. De instelling staat
  per categorie naast de bestaande acties; terugzetten op skip/toast/nothing
  herstelt het oude gedrag (§14b).
- **Downloadformaten mét groottes + parallelle playlist-downloads:** de
  formaatkiezer vóór het downloaden toont nu de bestandsgrootte van een
  formaat **waar de parser de contentLength daadwerkelijk levert** — is de
  lengte onbekend, dan wordt er bewust geen grootte verzonnen. Een hele
  playlist downloaden loopt voortaan parallel binnen de bestaande
  concurrency-instelling (§10c): meerdere downloads vorderen tegelijk, de
  rest wacht in de rij, en het archief-overslaan van al gedownloade video’s
  (§13e) blijft gelden (§14c).
- **Transcript in een gekozen taal:** de transcript-viewer krijgt een
  taalkeuze, inclusief automatisch vertaalde tracks via `tlang` waar de
  captions die aanbieden. De originele caption-events blijven leidend — een
  vertaalde track toont dezelfde regels op dezelfde momenten in de gekozen
  taal — en waar deze build een voorkeurstaal voor transcripten aanbiedt,
  wordt die gevolgd met een eerlijke terugval op een aangeboden track als de
  voorkeurstaal bij een video ontbreekt (§14d).
- **Downloads die doorlopen na suspensie (waar haalbaar):** downloads
  vorderen ook door als je de app verlaat, de telefoon vergrendelt of van app
  wisselt, voor zover het achtergrondpad van deze build dat dekt; kom je
  terug, dan zie je de doorlopende of voltooide download — of, aan de
  gedocumenteerde grens van dit deel, een nette hervatting volgens het
  bestaande eerlijke §10c-gedrag (echte Range-hervatting alleen als de
  server die adverteerde, anders een zichtbaar verse start). Wat precies
  doorloopt en waar de grens ligt, wordt in de toestel-smoke §14e aan waarneembaar
  gedrag gemeten, niet breder geclaimd.
- **Acht nieuwe talen (catalogus naar 25 talen in totaal):** het
  interface vertaald in het **Oekraïens (uk)**, **Pools (pl)**, **Zweeds
  (sv)**, **Fins (fi)**, **Tsjechisch (cs)**, **Hongaars (hu)**, **Roemeens
  (ro)** en **Grieks (el)** — samen met de bestaande talen komt de catalogus
  daarmee op **25 talen in totaal**. De taal volgt de apparaat-/systeemtaal
  (of de per-app-taal als iOS die aanbiedt); een toestel-steekproef met een
  nieuwe taal staat in §14f.
- **Bibliotheek-polish — totale wachtrijduur, playlist klonen, shuffle-play:**
  Queue Management toont de totale duur van de wachtrij (die meebeweegt als
  items worden verwijderd, maar niet verandert van herschikken/shufflen);
  een playlist is te **klonen** via de bestaande account-paden (de kopie
  landt met dezelfde video’s in dezelfde volgorde, het origineel blijft
  ongewijzigd); en playlists kun je **shuffle-play** starten, waarbij de
  weergave in gewillekeurige volgorde begint in plaats van strikt vanaf het
  eerste item (§14g).
- **Playback-intelligentie — codec-voorkeur, mobiele datalimiet, stroomspaarstand:**
  in de spelersinstellingen kies je een **codec-voorkeur** (auto/AV1/VP9/H264
  waar deze build de kiezer aanbiedt) die de streamselectie stuurt waar de
  video die codec aanbiedt, met eerlijke terugval op een aangeboden codec én
  een migratie-veilige instelling voor bestaande installaties. Op mobiel
  (WWAN) begrenst een **cellulaire kwaliteitscap** de gekozen stream waar
  deze build die cap toepast, en in **stroomspaarstand** (Low Power Mode)
  worden de reducties toegepast die deze build daarvoor implementeert —
  bijvoorbeeld ambient-weergave uit en geen automatische kwaliteitsupgrade
  (§14h). De exacte cap- en reductiewaarden volgen wat de instellingen en
  toestelstand op deze build tonen.
- **Release-CI + AltStore-bron werkt zichzelf bij:** een getagde release
  wordt voortaan door GitHub Actions gebouwd (bron-zip én ongetekende IPA als
  release-assets) en de AltStore-bron (`altstore/source.json`) wordt daarbij
  geregenereerd, zodat AltStore een nieuwe versie meteen aankondigt en de
  app met één tik over de bestaande installatie bijwerkt — je hoeft de bron
  niet opnieuw toe te voegen en de app niet eerst te verwijderen (zie
  [`docs/how-to/install-altstore.md`](docs/how-to/install-altstore.md)).
  De CI-build zelf is geen toestel-smoke-item: dit hoofdstuk noemt ’m alleen
  als release-mechanisme (§14 kent hiervoor een eerlijke N-A-notitie).
- **Nog te verifiëren op toestel (eerlijke kanttekening):** TOS-casten tegen
  een echte Chromecast (alleen waar resolutie kwalificeert), het hoorbare
  mute-gedrag en het volumeherstel bij zoeken/pauzeren/einde, formaatgroottes
  en parallelle playlist-voortgang tegen echte downloads, de transcripttaal
  op echte captions, het doorlopen/hervatten van downloads na suspensie, een
  nieuwe taal als apparaatstaal, de bibliotheek-polish-trio en de
  codec-/cellulaire-/stroomspaar-effecten zijn pas “geverifieerd” na de
  toestel-smoke (`docs/how-to/device-smoke-checklist.md` §14); de simulator
  kan geen Cast, PiP of VP9/AV1-decodering draaien en bewijst dit deel dus
  niet. Dit hoofdstuk noemt bewust geen definitieve versie/build: die wordt
  bij de releasepoort door de integrator gebumpt en in de gebouwde app én
  de IPA geverifieerd vóór tagging.

---

## V4.0-ronde — Installeren via AltStore, playlist-overdracht en de resterende kloven (20 december 2026)

- **Installeren via AltStore (hoofdlijn van deze ronde):** naast de
  bron-zip publiceren we een **ongetekende IPA** als release-asset plus
  een AltStore-bron (`altstore/source.json`, schema volgens de officiële
  AltStore-documentatie). Je voegt de bron in AltStore toe met de ruwe
  GitHub-URL van dat bestand op `main` — de exacte URL staat op de
  releasepagina — waarna AltStore de IPA downloadt en met **je eigen
  Apple-ID op je eigen toestel** opnieuw tekent en installeert; een
  geldige ontwikkelaarssignatuur in de IPA is daarvoor niet nodig en zit
  er bewust niet in. De volledige gebruikersgids (AltServer op je Mac →
  AltStore-app → bron toevoegen → installeren) staat in
  [`docs/how-to/install-altstore.md`](docs/how-to/install-altstore.md).
  Persoonlijke-team-certificaten verlopen na **7 dagen**: AltStore ververst
  automatisch zolang telefoon en AltServer-computer op hetzelfde Wi-Fi
  bereikbaar zijn, en handmatig verversen blijft altijd kunnen; bij een
  verlopen certificaat start de app pas weer na zo'n verversing, waarbij
  het her-installeren over de bestaande app (zelfde bundle-ID) je gegevens
  behoudt. Updates lopen via de bron: zodra de bron een nieuwere versie
  aankondigt, werkt AltStore de app in één tik bij over de bestaande
  installatie.
- **Playlists overdragen als M3U/tekst:** playlists exporteren en
  importeren als M3U-bestand of als tekstlijst met één URL per regel —
  in de gast-weergave én in de account-weergave, voor zover deze build de
  bijbehorende invoerpunten aanbiedt. Zo bewaar je een playlist buiten de
  app en speel je 'm op een ander toestel of in een andere client weer
  in op dezelfde volgorde.
- **Downloadarchief slaat al gedownloade video's over:** een
  playlist-/wachtrij-download loopt nu eerst langs het archief: video's
  die al in Downloads staan worden overgeslagen in plaats van dubbel
  gedownload, zodat een bulk-download opnieuw draaien geen duplicaten
  oplevert. Hoofdstuk-metadata wordt in downloads ingebed **waar het
  formaat dat ondersteunt** — of dat op jouw bestand ook echt zichtbaar
  is, hangt af van het formaat en de speler waarmee je het buiten de app
  opent (§13f van de toestelchecklist).
- **Chromecast-casten (AVPlayer; TOS alleen waar een stream-URL
  beschikbaar is):** de bestaande cast-knop in de AVPlayer-speler cast
  naar een Chromecast op hetzelfde netwerk. Voor de TOS-embed wordt
  alleen een cast-knop getoond als deze build daar een direct ophaalbare
  HTTPS-stream-URL betrouwbaar bij heeft; ontbreekt die, dan blijft de
  knop in TOS bewust verborgen in plaats van een nepknop te tonen die
  niets kan casten — die grens staat in de toestelchecklist §13b.
- **Zoekfilters (alleen als op deze build aanwezig):** duur- en
  upload-datumfilters in Zoeken worden alleen geïmplementeerd als de
  vorm daarvoor uit publieke clientbron geverifieerd is. Is die vorm op
  deze build niet bewezen, dan blijven filters bewust afwezig en als
  gedocumenteerde grens beschreven — er worden geen nep-filters getoond
  die niets filteren (zie §13c van de toestelchecklist).
- **SponsorBlock-privacy (intern, geen UI-verandering):** waar de
  publieke SponsorBlock-API het ondersteunt, gaan segmentqueries voortaan
  gehasht de deur uit in plaats van met het kale video-ID; ondersteunt de
  API dat niet, dan blijven de queries ongewijzigd. Er is geen nieuwe
  knop of instelling bij gekomen: segmenten overslaan en zelf een segment
  insturen blijven werken zoals voorheen, en dat wordt in de smoke als
  regressie gecontroleerd (§13g).
- **WS4 stap 4 — interne playback-engine-refactor, geen
  gedragsverandering:** de laatste fallback-stap is nu een eigen
  `AndroidVRStreamSource` waarlangs de race-delegatie loopt, waarmee de
  WS4-decompositie compleet is. Er is geen nieuwe fallback-branch, geen
  andere pogingvolgorde en geen nieuwe knop of instelling; log- en
  uitkomstgedrag blijven identiek. Dit is uitsluitend een
  onderhoudsverbetering van de fallback-engine.
- **Nog te verifiëren op toestel (eerlijke kanttekening):** de
  AltStore-installatie vanuit de bron (inclusief certificaatverversing en
  de update over een bestaande installatie), casten tegen een echte
  Chromecast op beide spelers voor zover de knop er is, de
  playlist-overdracht als rondreis met echte bestanden, het
  archief-overslaan bij een echte bulk-download, hoofdstukken in
  Files/een externe speler, SponsorBlock-inzending en Service Health, en
  de WS4-regressie zijn pas “geverifieerd” na de toestel-smoke
  (`docs/how-to/device-smoke-checklist.md` §13); de simulator kan geen
  AltStore-handtekening, Cast, PiP of VP9/AV1 draaien en bewijst dit deel
  dus niet. Dit hoofdstuk noemt bewust geen definitieve versie/build: die
  wordt bij de releasepoort door de integrator gebumpt en in de gebouwde
  app én de IPA geverifieerd vóór tagging.

---

## W17-ronde — Downloadformaat-keuze, transcript-export, wachtrij-playlist en AV-ambient (20 december 2026)

- **Downloadformaat per download kiezen:** naast de ongewijzigde directe
  Download-actie (voorkeurskwaliteit, start meteen zonder tussenstap) opent
  een nieuwe **"Download…"**-actie vóór het downloaden een formaatkiezer:
  de beschikbare videoresoluties uit de bestaande formatenlijst
  (hoogte/codec/mime; grootte alleen als de contentLength bekend is),
  een audio-only-optie en de bestaande ondertitelkeuze waar van toepassing.
  De keuze stroomt in de bestaande downloadpijplijn (dezelfde service en
  queue-gedrag als voorheen); annuleren in de kiezer start geen download.
- **Transcript kopiëren en exporteren:** in de transcript-viewer staan nu
  **Copy Transcript** (platte tekst met timestamps) en **Export .srt**
  (via de share-sheet naar een bestand), zodat een transcript buiten de app
  te plakken of als SRT-ondertitelbestand te bewaren is. Lege of
  onbeschikbare captions tonen de bestaande eerlijke lege staat en bieden
  bewust geen kopieer-/exportknoppen aan.
- **Wachtrij als playlist bewaren:** **Save Queue as Playlist** in
  Queue Management maakt een gast-lokale playlist (zonder account) met de
  huidige wachtrijvolgorde, gededupliceerd op video-ID met de bestaande
  volgorde behouden; de naam gaat via de bestaande vraagprompts. Een lege
  wachtrij kan niet bewaard worden (uitgeschakeld/eerlijke melding).
- **AVPlayer-Fill met ambient-achtergrond:** in de AVPlayer toont de
  Fill-stand nu een wazige, edge-to-edge backdrop achter de speler-host
  (de host-laag is transparant in Fill, zwart in Fit — live te wisselen via
  de bestaande Video Fit-schakelaar), terwijl de hele videoframe zichtbaar
  blijft en er niets wordt gecropt. Het TOS-pad blijft ongewijzigd met zijn
  eigen in-page backdrop.
- **WS4 stap 3 — interne playback-engine-refactor, geen
  gedragsverandering:** de BotGuardWV-extractie uit `racePathA` is nu een
  eigen `BotGuardWVStreamSource` waarlangs pad A delegeert. Er is geen
  nieuwe fallback-branch, geen andere pogingvolgorde en geen nieuwe knop
  of instelling; log- en uitkomstgedrag blijven identiek. Dit is
  uitsluitend een onderhoudsverbetering van de fallback-engine.
- **Comment-vertaling (alleen als op deze build aanwezig):** een
  Translate-actie in het commentmenu wordt alleen geïmplementeerd als de
  tokenbron voor die actie in onze payloads aantoonbaar uit publieke
  bronvormen geverifieerd is. Is die vorm op deze build niet bewezen, dan
  blijft vertalen bewust afwezig en als gedocumenteerde blocker
  beschreven — er wordt geen nep-knop getoond die niets verstuurt.
- **Livechat-replay (alleen als op deze build aanwezig):** replay van de
  chat bij een afgeronde stream (VOD) wordt alleen geïmplementeerd als de
  replay-continuation-vorm uit publieke bronvormen geverifieerd is; dan
  toont de bestaande livechat-sectie de chat paginagewijs vanuit het begin
  als replay, terwijl live ongewijzigd blijft. Zonder bewezen vorm blijft
  er een gedocumenteerde grens en toont de sectie "Chat unavailable" zoals
  nu.
- **Nog te verifiëren op toestel (eerlijke kanttekening):** de formaatkeuze
  vóór de pijplijn (inclusief annuleren = geen download en de ongewijzigde
  directe Download), Copy/Export met echte captions (inclusief plakken in
  een externe editor en een .srt die buiten de app geopend wordt), de
  bewaarde wachtrij-playlist in exacte volgorde, de AVPlayer-Fill-backdrop
  tegenover zwart in Fit, en — waar aanwezig — comment-vertaling en
  livechat-replay zijn pas “geverifieerd” na de toestel-smoke
  (`docs/how-to/device-smoke-checklist.md` §12); de simulator kan geen
  PiP/VP9/AV1 draaien en bewijst dit deel dus niet. Dit hoofdstuk noemt
  bewust geen definitieve versie/build: die wordt bij de releasepoort door
  de integrator gebumpt en in de gebouwde app geverifieerd vóór tagging.

---

## V3.0-ronde — Casten, abonnementen-overdracht en de resterende concurrentie-features (20 december 2026)

- **Chromecast-casten (waar ondersteund, als op deze build aanwezig):**
  cast-knop in de speler voor de AVPlayer-media (of een via de TOS-pijplijn
  opgeloste stream-URL), cast-toestellen op hetzelfde netwerk ontdekken,
  de huidige video naar de Chromecast sturen, bedienen (spelen/pauzeren/
  zoeken) vanaf de telefoon en de sessie weer stoppen/terugbrengen. Zonder
  Chromecast in het netwerk of zonder cast-knop op deze build gebeurt er
  bewust niets misleidends: er is dan geen nep-knop en dit deel is op de
  toestel-smoke een eerlijke N-A (`docs/how-to/device-smoke-checklist.md`
  §11a), geen stilzwijgende claim dat casten werkt.
- **Abonnementen importeren en exporteren:** abonnementen importeren uit
  een CSV-bestand (Takeout `subscriptions.csv`), een OPML-bestand of een
  tekstlijst (één kanaal per regel), telkens met een preview vóór het
  bevestigen — wat al bestaat wordt als duplicaat getoond in plaats van
  stil opnieuw toegevoegd, en onoplosbare regels worden eerlijk
  gerapporteerd in plaats van weggegooid. Exporteren kan vanuit
  Abonnementen als OPML of CSV.
- **SponsorBlock-segment insturen:** in beide spelers (TOS en AVPlayer) via
  het meer-menu een segment markeren — in/out op de huidige positie zetten
  en een categorie kiezen — en het met de Submit Segment-sheet indienen.
  Annuleren stuurt niets in; alleen echte, zelf bekeken segmenten horen
  ingestuurd te worden, geen test-inzendingen.
- **Downloads met metadata + thumbnail opslaan:** audio-downloads dragen
  nu de titel, het kanaal en het artwork van de video als metadata ín het
  audiobestand zelf; een Save Thumbnail-actie bewaart de thumbnail van de
  video als afbeelding. Ondertitels in een download blijven, tenzij
  eerlijk gebleken is dat inbedden in één bestand betrouwbaar kan, de
  bestaande losse `.vtt`-sidecar — dat is de gedocumenteerde grens van dit
  deel, geen beweerde inbedding.
- **Screenshot-knop in beide spelers:** de actie in het meer-menu bewaart
  het huidige frame naar Foto's — in de TOS-speler via het bestaande
  snapshot-pad, in de AVPlayer via een frame-grab — terwijl de weergave
  gewoon doorloopt.
- **Trending op Home:** een trending-shelf op Home met echte,
  actuele video's plus een volledige trending-lijst via de bestaande
  browse-infrastructuur. Levert de bron niets op dit netwerk/account, dan
  hoort daar een eerlijke lege/foutstatus (of een afwezige shelf) te staan,
  geen oude of verzonnen lijst die als trending wordt gepresenteerd.
- **WS4 stap 2 — interne playback-engine-refactor, geen
  gedragsverandering:** de WebView-HLS-extractie uit stap 1 is nu een
  eigen `WKWebViewHLSStreamSource` waarlangs de racePathB-herschikking
  delegeert. Er is geen nieuwe fallback-branch, geen andere
  pogingvolgorde en geen nieuwe knop of instelling; de uitkomsten blijven
  identiek aan stap 1. Dit is uitsluitend een onderhoudsverbetering van de
  fallback-engine.
- **Comment-pin en playlist-privacy (eerlijke status):** beide acties
  worden alleen geïmplementeerd als de endpointvorm uit publieke
  bronvormen (o.a. NewPipeExtractor/LibreTube) eindverifieerd is. Is die
  vorm op deze build niet bewezen, dan blijven pin en
  privacy-wijzigingen bewust afwezig en als gedocumenteerde blocker
  beschreven — er worden geen nep-acties getoond die niets versturen.
- **Nog te verifiëren op toestel (eerlijke kanttekening):** casten tegen
  een echte Chromecast, importeren/exporteren met echte bestanden
  (inclusief duplicaten en foute bestanden), een echte
  SponsorBlock-inzending, metadata in een externe speler, de thumbnail en
  screenshot in Foto's en de live trending-data zijn pas “geverifieerd”
  na de toestel-smoke (`docs/how-to/device-smoke-checklist.md` §11); de
  simulator kan geen Cast/PiP/VP9/AV1 draaien en bewijst dit deel dus
  niet. Dit hoofdstuk noemt bewust geen definitieve versie/build: die
  wordt bij de releasepoort door de integrator gebumpt en in de gebouwde
  app geverifieerd vóór tagging.

---

## W16-fix — Landschap-layout hersteld (20 december 2026, na v2.3.0)

- **Video blijft na draaien schermgroot (regressie uit W15 hersteld).** In
  v2.3.0 hield de TOS-speler na portret→landschap de portretgrootte
  (402×226) aan in de bovenhoek met zwarte balken, omdat de pinch-gestures
  ná `.id(watchPageLayout)` aan de speler-ZStack waren gehangen; SwiftUI
  hield de representable-host dan op de oude grootte. De gestures hangen nu
  innermost vóór `playerSizing`/`.id(...)` — pinch-zoom blijft volledig
  werken, de lay-out-tactiek van W14 (edge-to-edge fullscreen inclusief safe
  areas, expliciete control-offsets) is ongewijzigd terug.
- **Geverifieerd in simulator (iPhone 17):** gebroken (gestures uitgesloten
  vs. actief) gebisecteerd; met de fix: landschap volledig schermvullend met
  pinch actief, portret-watchpage correct, AVPlayer-landschap ongewijzigd
  correct. Op toestel te bevestigen via `device-smoke-checklist.md` §10a.
  Projectversie **2.3.1 (build 32)**.
- **Nieuw standaardicoon: Midnight.** Het gedempte bordeauxrode Midnight-icoon
  is nu het ingebouwde primaire icoon; het felrode icoon blijft kiesbaar als
  alternatief (Instellingen → Interface → App Icon: Midnight / Red / Mono),
  net als Mono. Bestaande Midnight-selecties blijven correct werken.
  Projectversie **2.3.2 (build 33)**.

---

## W15-ronde — Pinch-zoom zonder crop, downloads-queue en doorzoekbare geschiedenis (20 december 2026)

- **Pinch-zoom in TOS én AVPlayer — standaard blijft alles zichtbaar:**
  knijpen is opt-in bovenop het W14-gedrag. De standaardzoom is **1.0** in
  beide spelers: de hele frame blijft zichtbaar en niets wordt gecropt tot
  de gebruiker actief knijpt. Knijpen zoomt tot maximaal **4×**, met
  éénvinger-pan zolang gezoomd (begrensd aan de schermranden, zodat de
  inhoud nooit voorbij de randen schuift); een dubbeltik reset naar 1.0 als
  gezoomd. De zoom reset bij videowissel en bij portret↔landschap-rotatie
  (TOS), respectievelijk bij videowissel en mini/PiP-intrede (AVPlayer —
  mini/PiP toont altijd schaal 1). Swipe-down-naar-mini/PiP schakelt
  **nooit** in zolang gezoomd is, zodat pannen nooit als sluiten voelt.
  AVPlayer-dubbeltik-arbitrage is expliciet: gezoomd reset een dubbeltik de
  zoom in plaats van seek/aspect-toggle; ongezoomd blijft het bestaande
  dubbeltik-gedrag ongewijzigd. Met Reduce Motion is er geen animatie op
  zoom, pan of reset.
- **WS4 stap 1 — StreamSource-fundering, geen gedragsverandering:** alleen
  de eerste decompositiestap van de fallback-code: het `StreamSource`-
  protocoltype beschrijft het toekomstige attempt-contract en de pure
  HLS-manifest-helpers zijn uit `PlaybackViewModel+Fallback.swift`
  geëxtraheerd naar een apart type (`HLSManifestParsing`), met tests die het
  huidige gedrag op fixtures pinnen. De call-sites roepen daarna alleen nog
  het nieuwe type aan; er is geen nieuwe fallback-branch en geen
  herschikking van de pogingvolgorde — de uitkomsten blijven identiek.
- **Downloads-queue — pauzeren, hervatten, herproberen:** per download in
  Downloads pauzeren/hervatten/herproberen. Pauzeren behoudt het
  deelbestand en de status. Hervatten gebruikt HTTP Range **alleen** als de
  server `Accept-Ranges: bytes` adverteerde in de initiële responseheaders;
  kan dat niet, dan start de download eerlijk opnieuw met een verse status —
  geen nep-pauze en geen nep-hervatting. Herproberen wist de status en
  start opnieuw. Een instelling voor het maximum aantal gelijktijdige
  downloads (standaard **2**, bereik 1–4) begrenst hoeveel downloads tegelijk
  lopen; de rest wacht in FIFO-volgorde.
- **Geschiedenis doorzoekbaar en filterbaar:** de lokale geschiedenis heeft
  een zoekveld (titel/kanaal) en een datumfilter (vandaag / deze week /
  deze maand / alles). De gefilterde resultaten zijn in één keer te
  verwijderen en alles is met bevestiging te wissen; het bestaande
  verwijderen per item blijft werken.
- **Recente zoekopdrachten:** de Zoek-tab toont recents bij een lege query
  (max. 20, een herhaling schuift naar voren zonder duplicaten; per item te
  verwijderen en in één keer te wissen; tikken voert de zoekopdracht uit).
  Alleen een expliciete submit legt iets vast — niet per toetsaanslag —
  nooit in Incognito-modus en nooit een lege/leegruimte-opdracht.
- **Shorts dubbeltik-like (alleen als de schakelaar op deze build bestaat):**
  een dubbeltik op een Short schakelt like in/uit via het bestaande
  like-pad van de Shorts-speler, zonder de single-tap play/pause te breken.
  Bestaat dat pad op deze build niet, dan is er bewust geen nep-actie: de
  ontbrekende schakelaar wordt als blocker gedocumenteerd (zie de
  toestelchecklist §10f) in plaats van een like te veinzen.
- **Nog te verifiëren op toestel (eerlijke kanttekening):** het
  pinch-/pan-/resetgedrag in de echte speleroppervlakken (inclusief
  swipe-down-veiligheid tijdens pan en de dubbeltik-arbitrage), de
  Range-hervatting versus eerlijke herstart, de concurrency/FIFO-wachtrij,
  history-search/filter/bulk-delete, recents inclusief Incognito-gedrag en
  de Shorts-like zijn pas “geverifieerd” na de toestel-smoke
  (`docs/how-to/device-smoke-checklist.md` §10); de simulator kan
  PiP/VP9/AV1 niet draaien en bewijst dit deel dus niet. Dit hoofdstuk noemt
  bewust geen definitieve versie/build: die wordt bij de releasepoort door
  de integrator gebumpt en in de gebouwde app geverifieerd vóór tagging.

---

## W14-fix — Video volledig zichtbaar + schermvullend (20 december 2026, na v2.2.0)

- **Niets meer afgekapt: de hele video is altijd zichtbaar.** De W13
  Fill-modus schaalde de video op (cover) om het scherm te vullen, waardoor
  boven-/onderkant en ondertitels werden afgesneden; daarnaast bleef de
  speler op iOS binnen de safe-area begrensd (zwarte stroken links/rechts/
  onder en een afgekapte onderrand). W14 verwijdert de cover-schaling volledig:
  zowel **Fit** als **Fill** tonen het volledige videokader op de intrinsieke
  aspectverhouding, zonder crop. **Fill** maakt de player-achtergrond
  transparant en toont een wazige, verzadigde thumbnail-backdrop in de
  letterbox-ruimte rond de video in plaats van zwarte balken; **Fit** houdt de
  zwarte balken. De video-instellingen-footer en de AVPlayer-mapping zijn
  aangepast (AVPlayer gebruikt altijd aspect-fit, nooit `resizeAspectFill`).
- **Volledige schermvulling op iOS (safe areas inbegrepen).** De TOS-speler
  root is nu edge-to-edge: de WKWebView/het speler-oppervlak vult het hele
  fysieke scherm (inclusief notch-zij-insets en de home-indicator-rand) en de
  webviewport krijgt de volledige hoogte (`contentInsetAdjustmentBehavior =
  .never`), zodat de onderste ~20pt van de video/ondertitels niet meer wordt
  afgekapt. Portret-watchpage behoudt zijn bestaande veilige plaatsing;
  landschap-controls/toasts/stats krijgen expliciete safe-area-offsets. Bij
  portret↔landschap-rotatie wordt de representable-host opnieuw opgebouwd
  (`.id(watchPageLayout)`) zodat de volledige schermafmetingen worden gebruikt.
- **Getest in simulator (iPhone 17, iOS 27.2):** Fit- en Fill-modus in
  landschap gecontroleerd op 874×402: `window.innerWidth/innerHeight` =
  874×402, videokader 715×402 (16:9) volledig zichtbaar, geen transform, geen
  afgekapte onderrand; Fill toont de geblurde backdrop tot aan de schermranden.
  Op toestel nog te bevestigen met `docs/how-to/device-smoke-checklist.md` §9
  (a2). Projectversie **2.2.1 (build 30)**.

---

## W13-ronde — Video Fit en service-404-fix (19 december 2026, na v2.1.0)

- **Video Fit — Fill-modus in TOS én AVPlayer (standaard Fit):** nieuwe
  persistente voorkeur Fit/Fill, met **Fit als standaard** (= huidig
  letterbox-gedrag, dus geen regressie bij bestaande installaties; de hele
  frame blijft zichtbaar). **Fill** vult het spelersoppervlak met behoud van
  aspectverhouding — het overschot wordt gecropt (bij een 16:9-video in
  portrait dus aan de zijkanten). De toggle staat in het speler-meer-menu
  (met bijbehorende instelling in de Player-instellingen); de stand blijft
  behouden bij videowissel en na herstart, wordt live toegepast en wordt
  geërfd door mini/PiP. De stats-overlay toont de actieve stand als rij
  (“Video Fit: Fit/Fill”).
- **SponsorBlock: 404 betekent “geen segmenten”, geen fout meer:** een
  `404` bij een video zonder SponsorBlock-segmenten is normaal API-gedrag
  (lege uitkomst), geen uitval. De client behandelt dit nu als lege
  segmentlijst in plaats van als fout.
- **DeArrow gemigreerd naar het hash-prefix-endpoint:** het oude padtype
  (`/api/branding/<videoId>`, dat nu een `400` geeft) is vervangen door de
  live-geverifieerde vorm met het hash-prefix (eerste vier hex-tekens van
  de SHA-256-hash van de video-ID) op hetzelfde branding-domein; de entry
  voor de video wordt uit de teruggegeven map geselecteerd. Geen entry =
  geen branding voor die video, geen fout.
- **Service Health: “geen data” apart van echte uitval:** SponsorBlock
  zonder segmenten en DeArrow zonder branding tonen nu een no-data-status
  (gezond/geen data) in plaats van een valse failure/404. Echte uitval
  (5xx, timeout, DNS) blijft als fout zichtbaar; voor Return YouTube
  Dislike wordt “geen data” eveneens apart geclassificeerd.
- **Nog te verifiëren op toestel (eerlijke kanttekening):** de
  endpointvormen zijn op 19 december live gecontroleerd (zie
  `TUFEIN-W13-ROADMAP.md`), maar het gedrag in de gebouwde app — Fill-crop
  en live-toggle in TOS/AVPlayer, persistentie na herstart, mini/PiP-erfenis
  en de no-data-statussen in Service Health — is pas “geverifieerd” na de
  toestel-smoke op een echte iPhone (`docs/how-to/device-smoke-checklist.md`
  §9); de simulator kan PiP/VP9/AV1 niet draaien en bewijst dit deel dus
  niet. De definitieve versie/build van deze ronde wordt bij de releasepoort
  in de gebouwde app geverifieerd vóór tagging.

---

# TufeinTube — release notes

## W12-ronde — Laatste versie-hoofdstuk 2.1.0 (19 december 2026)

- **Live chat versturen:** berichten versturen naar livechat (geverifieerde endpointvorm uit publieke broncode; vereist SAPISID-sessie).
- **Downloads-plus:** ondertitels als .vtt meedownloaden (“Subtitles · EN” badge), hele playlists in één keer (met annuleerbare voortgang) en audio-only-downloads (.m4a).
- **Abonnementsgroepen:** organiseer kanalen in benoemde groepen en filter je feed per groep.
- **Volledige backup:** één zip met instellingen/history/abonnementen/queue/downloads-index, met preview en bevestiging bij herstellen.
- **Bookmarks & gast-playlists:** playlists bookmarken zonder account en lokale playlists maken.
- **Zoekregio/-taal:** stel de taal/region voor zoek- en browse-resultaten in.
- **Aanpasbare spelerknoppen:** AVPlayer-knoppenbalk verbergen/hervolgen naar eigen voorkeur.
- **Updatecheck:** About → “Check for Updates” vergelijkt met de nieuwste GitHub-release.

---

# TufeinTube — release notes

## V2.0-ronde — Versie 2.0.0 (19 december 2026)

- **Downloads (aan, persoonlijke build):** de downloadfunctie is nu in deze
  persoonlijke build ingeschakeld — downloaden vanuit speler/kaart, afspelen en
  verwijderen vanuit Library → Downloads. Dit is uitsluitend een persoonlijke
  Personal Team-build (geen App Store-build): downloaden is je eigen
  verantwoordelijkheid; gebruik het alleen voor content waarvoor je de rechten
  of toestemming hebt. De parkeerplaats voor distributie buiten deze persoonlijke
  build blijft gelden.
- **Shorts pop-up:** ook Shorts opent bij een swipe-down in de bovenste zone nu
  eerst de portrait PiP-pop-up; tikken herstelt inline, sluiten stopt, en
  mini/dismiss blijft de terugval als PiP niet kan starten.
- **Shorts-comments:** comments-knop en sheet op Shorts — reacties laden en
  replies openen (liken waar deze build de knop aanbiedt), en daarna zonder je
  plek te verliezen terug naar de Short.
- **Transcript:** transcript-sheet op de watch page met timestamps — zoeken in
  het transcript en tikken op een regel springt naar dat moment in de video.
- **Voice search:** microfoonknop in Zoeken — dicteer je zoekopdracht
  (on-device herkenning waar beschikbaar, eerlijke permissieflow met terugval op
  typen als toegang geweigerd/beperkt is).
- **Queue-beheer:** vanuit Library de wachtrij herschikken, items verwijderen,
  gespeelde items wissen en shufflen; de huidige en komende video's blijven bij
  "gespeeld wissen" behouden.
- **Notificatiegeschiedenis:** recente uploadmeldingen terugvinden in
  Instellingen; tikken opent dezelfde video als de systeemmelding.
- **Geschiedenis import/export:** lokale kijkgeschiedenis exporteren (JSON/CSV
  via Diagnostics) en een Google Takeout `watch-history.json` importeren met
  merge zonder duplicaten.
- **DeArrow lokaal:** een eigen lokale override (titel/thumbnail, waar de editor
  die aanbiedt) per video instellen en weer verwijderen — alleen op dit toestel
  en alleen voor die ene video.
- **Ondertitelvertaling:** in de caption-picker een vertaalde timedtext-track
  (`tlang`) kiezen naast de originele track.
- **Versie:** 2.0.0 (build 27) in de projectinstellingen
  (`MARKETING_VERSION`/`CURRENT_PROJECT_VERSION`); de gebouwde app moet dit
  tonen in About/Diagnostics en dat wordt vóór tagging in de gebouwde app
  geverifieerd (zie `docs/how-to/device-smoke-checklist.md` §8).
- TAALDEKKING: alle 16 talen compleet (1101/1102 keys per taal na W11; V2-strings aangevuld tot 1134/1135) — placeholder-pariteit schoon.
  invullen; overige talen via alternatieve bron (gtx-route). Per taal hier pas
  resultaat rapporteren als de keys echt geschreven zijn; nooit Engels als
  nepvertaling in een andere taal zetten.>

---

# TufeinTube — release notes

## W11-ronde — Laatste versie 1.3.0 (19 december 2026)

- **Shorts pop-up:** ook Shorts opent nu een portrait PiP-pop-up bij swipe-down (mini/dismiss als terugval); paging blijft onaangeroerd.
- **Comments bewerken:** eigen reacties bewerken en verwijderen vanuit de watch page én de speler-overlay (geverifieerde endpointvormen uit W10), met rollback bij falen.
- **Voice search:** microfoonknop in Zoeken — dicteer je zoekopdracht (on-device herkenning waar beschikbaar, eerlijke permissieflow).
- **AVPlayer-stats:** “Stats for nerds” ook in de AVPlayer (resolutie/codec/bitrate alleen als de stream ze echt rapporteert).
- **Queue-beheer:** vanuit Library de wachtrij herschikken, items verwijderen, gespeelde items wissen en shufflen.
- **Notificatiegeschiedenis:** recente uploadmeldingen terugvinden en openen in Instellingen.
- **Meer:** kijkgeschiedenis exporteren (JSON/CSV), macOS-speelcommando’s (⌥⌘-menu), adaptieve embed-polling.
- **Versie:** project staat op 1.3.0 (build 26), aantoonbaar in de gebouwde app.

---

# TufeinTube — release notes

## W10-ronde — Laatste gaten (19 december 2026, na v1.2.2)

- **Comments:** eigen reacties verwijderen en bewerken werken nu echt (endpointvormen uit publieke broncode geverifieerd; verwijderen is optimistisch met rollback). Vastzetten blijft geblokkeerd tot een creator-capture de vorm bewijst.
- **Playlists:** beschrijving bewerken toegevoegd (geverifieerde `ACTION_SET_PLAYLIST_DESCRIPTION`); privacy/cover-bewerken heeft nog geen verifieerbare vorm.
- **PiP-pop-up:** als de pop-up-start asynchroon faalt, land je alsnog op mini-speler + Home in plaats van te blijven hangen.
- **Iconen:** Mono- en Midnight-alternatieven zijn nu actief in de build — kies je icoon in Instellingen → Interface.
- **Settings-zoeken:** alle 98 instellingenrijen zijn nu vindbaar (o.a. Focus Mode en Service Health toegevoegd aan de index).
- **Embed-efficiëntie:** de speler stopt met pollen als hij verborgen is en vertraagt als hij gepauzeerd is.

---

# TufeinTube — release notes

## W9-ronde — Pop-up landt op Home (19 december 2026, na de W8-ronde)

- **Swipe-down landt op Home:** na een geslaagde veeg omlaag (drempel gehaald) start
  eerst de pop-up en selecteert de app meteen de Home-tab, zodat je daar meteen
  verder kunt bladeren en een video kunt kiezen terwijl de pop-up blijft spelen —
  in zowel de TOS- als de AVPlayer-speler. Tikken op de pop-up herstelt de volledige
  speler zoals voorheen; sluiten stopt volgens het bestaande gedrag.
- **Mini-player blijft zwevende terugval:** kan PiP niet starten, dan volgt dezelfde
  terugval naar de in-app mini-player mét Home-return, en die mini-player sleep je
  als zwevend venster over het scherm (hij snapt naar een hoek en de weergave loopt
  door). Op de simulator is die terugval het verwachte gedrag; de echte pop-up is
  alleen op een toestel te verifiëren.
- **Korte veeg = geen navigatie, Shorts ongewijzigd:** een veeg onder de drempel
  veert terug zonder tabwissel; bij Shorts sluit alleen een veeg die bovenaan begint
  de speler — pagineren blijft exact zoals in W7/W8.
- **Versie in projectinstellingen:** `MARKETING_VERSION` staat nu op 1.2.2, build 25
  (in de projectinstellingen bijgewerkt; niet meer de upstream 5.6 uit eerdere
  notities).

---

# TufeinTube — release notes

## W8-ronde — Pop-up eerst (19 december 2026, na de W7-ronde)

- **Swipe-down wordt pop-up (primair):** omlaag vegen in de volledige speler opent nu
  eerst het Picture-in-Picture-venster (zwevend boven andere apps), in zowel de TOS-
  als de AVPlayer-speler, bij dezelfde drempels als W7 (≥ 90pt of ≥ 800pt/s). Tikken
  op de pop-up herstelt inline; sluiten met ✕ stopt de weergave volgens het bestaande
  gedrag.
- **Mini-player blijft terugval:** kan PiP echt niet starten (geen controller/bron of
  niet ondersteund), dan volgt de bestaande terugval naar de in-app mini-player, met
  één logregel die zegt waarom PiP niet startte. Op de simulator is die terugval het
  verwachte gedrag; de echte pop-up is alleen op een toestel te verifiëren.
- **Mini-player versleepbaar:** die terugval-miniplayer zweeft in de app en sleep je
  over het scherm; hij snapt naar een hoek en de weergave loopt door. Het
  systeem-PiP-venster verplaats je zoals altijd met de gebaren van iOS zelf.
- **Shorts ongewijzigd:** alleen een veeg die bovenaan begint sluit de speler; het
  pagineren omhoog/omlaag blijft exact zoals in W7.
- **Comments ongewijzigd (W6):** edit/delete/pin blijft gegate op tokens uit de
  serverpayload — alleen aangeboden als zo'n token bestaat — en er wordt niets
  verstuurd zonder geverifieerde endpointvorm.
- TAALDEKKING: alle 16 talen compleet (1054/1055 keys per taal; EN als bron-impliciet) — de 15 overige talen zijn via een alternatieve vertaalbron (Google gtx-endpoint, placeholder-beschermd) gevuld; bestaande 275 upstream-vertalingen per taal ongewijzigd behouden.
  per taal.)* De resterende talen worden gevuld via een alternatieve bron (de oude
  endpoint geeft HTTP 429); per taal alleen volledig en placeholder-veilig schrijven,
  nooit Engels als nepvertaling. Uitgangspunt uit de W8-roadmap was 275/1055 keys
  voor de 15 resterende talen — vul hier per taal in of hij compleet is, of eerlijk
  als onvoldoende gerapporteerde bron.

---

# TufeinTube — release notes

## W7-ronde — Swipe-down pop-up (19 december 2026, na v1.2.1)

- **Swipe-down naar pop-up venster (prioriteit):** in de volledige speler omlaag vegen
  brengt de video interactief naar de mini-player — in zowel de TOS- als de AVPlayer-speler.
  De inhoud volgt je vinger (schaal + hoekradius), loslaten boven 90pt of met snelheid
  sluit naar de pop-up, daaronder veert alles terug. Botsingsvrij met scrubben,
  volume/helderheid en swipe-navigatie via een gedeelde gesture-arbitrage in Core.
- **Shorts:** alleen een trek die bovenaan (bovenste 12%) begint sluit de speler;
  omhoog/omlaag vegen voor vorige/volgende Short blijft overal elders exact gelijk.
- **Pop-up-gebaren:** op de mini-player zelf veeg je omhoog om uit te klappen en omlaag
  om te sluiten (ook als VoiceOver-acties beschikbaar).
- **PiP-keten opgeschoond:** swipe-down → mini-player → achtergrond → auto-PiP is nu
  dubbel-event-vrij en herstelt zichzelf na embed-reloads.
- **Embed-efficiëntie:** de TOS-embed verstuurt geen identieke status-ticks meer als de
  video gepauzeerd of verborgen is.

---

# TufeinTube — release notes

## W6-ronde — Compleet & gereleaset (19 december 2026)

- **Grotere bestanden opgesplitst** zonder gedragsverandering: TOS-speler-VM
  (1994→1488), playback-loading (1645→1238) en spelercontrols (1206→437 + twee nieuwe
  bestanden). JS-strings hash-identiek verplaatst.
- **Comments:** edit/delete/pin-tokens worden uit serverpayloads geparst en de UI
  toont acties alleen als een token bestaat; versturen volgt zodra een geverifieerde
  endpointvorm is vastgelegd (bewust niets verzonnen).
- **Polish:** ontbrekende typografie-tokens, Reduce Motion op alle PlayerView-overlays,
  macOS Navigation-menu en gerepareerde tvOS-focusrouting (kolom-behoudend).
- **Embed-laadtijd** is nu een meetbare metric (`tosEmbedReady`); identieke idle-ticks
  worden Swift-zijdig gededupeerd.
- **Tests:** hermetische UI-smoke voor focus-mode, actievolgorde, stats-overlay en radio.
- **Release:** deze ronde wordt gepubliceerd als v1.2.1 (bron-zip + tag). Let op:
  `MARKETING_VERSION` in het Xcode-project staat nog op upstream 5.6 — de bump naar
  1.2.1 doet de maintainer in Xcode UI (agents mogen `project.pbxproj` niet bewerken).

---

# TufeinTube — release notes

## W5-ronde — Optimaliseer alles (18 december 2026)

- **Start:** alleen kritiek werk vóór de eerste interactie; widget/Spotlight/polling
  starten uitgesteld en annuleerbaar na first-active. Splash respecteert Reduce Motion
  volledig.
- **Overal mooi en consistent:** Home/Browse/Search/Library, alle speleroppervlakken,
  Settings/onboarding/sign-in en Kanaal/Playlist/RSS zijn gemigreerd naar semantische
  design tokens; 44pt targets en VoiceOver-labels op de resterende icon-only knoppen.
- **Vloeiender feeds:** Browse/Home/Library lezen gecachte, gefilterde lijsten uit de
  viewmodels in plaats van per render opnieuw te filteren.
- **Code op orde:** `InnerTubeAPI+Social` gesplitst (1236→519 regels + nieuwe
  `+Comments`-extensie), dode spike-/standby-/legacycode verwijderd, en de
  SwiftLint-schuld in tests/BotGuardClient vrijwel volledig weggewerkt.

---

# TufeinTube — release notes

## W4-ronde — Signature (17 december 2026)

- **Smart Queue:** Start Radio en Play Next bouwen een wachtrij uit gerelateerde
  video's (`RadioQueueBuilder` in Core, cap 25 met gedocumenteerde Shorts/live-regels).
- **Focus-mode:** nieuwe instelling (Alles / Geen Shorts / Geen Live / Rustig) filtert
  Home en abonnementen met veilige datamigratie.
- **Speler:** TOS Stats-for-nerds overlay (alleen echte embed-staat) en één gedeelde
  NowPlaying-metadata­builder voor AVPlayer én TOS.
- **iPad:** twee kolommen voor Zoeken/Library in regular width, pointer-hover op kaarten.
- **Diagnostics:** performance-budgetevaluator met dashboard in Diagnostics én
  Service Health (`noData` wordt nooit als falen getoond).
- **Iconen:** Mono- en Midnight-alternatieve iconen voorbereid (assets + Info.plist);
  de build-setting in Xcode UI zet de maintainer nog zelf aan.
- **Kwaliteit:** 39 nieuwe parser-contracttests en een toestel-smokechecklist
  (`docs/how-to/device-smoke-checklist.md`). Zie `TUFEIN-W4-ROADMAP.md` voor status en
  restpunten.

---

# TufeinTube — release notes

## W3-ronde — Fluid (17 december 2026)

- **Vloeiender scrollen:** thumbnaildownloads gecoalesceerd, decodering off-main en
  display-aware decodegroottes; per-card logruis verwijderd.
- **Netwerkherstel:** offline-banner in Browse/Search/Library, retry-once bij terugkeer
  van het netwerk en begrensd playback-reconnect-herstel voor TOS/AVPlayer.
- **iPad:** systeem-sidebar (`sidebarAdaptable`, iOS 18+) in regular width met tabbalk in
  compact, plus ⌘1–⌘4/⌘F-navigatie.
- **Design/accessibility:** semantische tokens op Home/Channel/Playlist/ShortsCard,
  reduce-motion overal op aangeraakte schermen en volledige VoiceOver-labels met
  statuswaarden op alle spelerknoppen.
- **Watch page:** instelbare actiebalk (volgorde + zichtbaarheid) en livechat-polling
  met continuation/backoff.
- **Platform:** Spotlight “Verder kijken”, widget accessory-extraLarge/circular-families
  en Safari-contextacties (na `contextMenus`-permissie in het manifest).
- **Localisatie:** catalogus 992 keys (EN + NL). Zie `TUFEIN-FLUID-ROADMAP.md` voor de
  status en eerlijke restpunten (toestelmetingen, embedgrenzen, maintainer-versiebump).

---

# TufeinTube — release notes

## W2-ronde — "Best App Ever" (17 december 2026, in ontwikkeling)

- **Versie:** project staat nog op 5.6 (maintainer-bump naar 1.2.1 in Xcode UI); W2 is
  geïntegreerd op `main` en geïnstalleerd op Stefan's iPhone.
- **Multi-account:** meerdere Google-accounts met geïsoleerde Keychain-tokens,
  accountswitcher, toevoegen/opnieuw inloggen/verwijderen, cookie/cache-isolatie en
  foreground token-refresh.
- **Meldingen 2.0:** opt-in uploadmeldingen met permissie-status/Open Settings,
  per-kanaal mute-overzicht, veilige badge-reset en BGAppRefreshTask-planning
  (`com.tufein.tube.app.notifications.refresh`).
- **Live & watch page:** live/upcoming-badges, "watching"-tekst, read-only livechat-paneel
  (experimenteel met "Chat unavailable"-fallback), DVR-seekclamping, end-cards overlay,
  playlist/queue-paneel en kanaal-belmenu op de watch page.
- **Pariteit:** persistente "Not interested"/"Don't like"-feedback, Home error/empty/retry,
  kanaalzoeken/banner/links/About, playlist drag-reorder + cover/omschrijving,
  comment pinned/creator/hearted-badges + retry-states.
- **Speler:** TOS custom speed-editor, AirPlay-kiezer, DeArrow op TOS, fatal-error banner
  en veilige teardown; Shorts mute-persistentie, pauze-controls, loop-toggle, echte
  historie-metadata; SponsorBlock undo/report op TOS, AVPlayer én Shorts.
- **UX/toegankelijkheid:** gedeelde laad-/fout-/leegtestaten met retry in de hoofdschermen,
  semantische design tokens/contrasthelpers, VoiceOver-labels/44pt/`@ScaledMetric` en
  reduce-motion op aangeraakte schermen, 2-koloms iPad-watch page in regular width.
- **Diagnostics/platform:** redacted logs, cache- en geheugendiagnostics, Service Health
  voor InnerTube/BotGuard, monotone launch/first-frame/cache-signposts, App Group-vrije
  URL-handoff voor Share/Siri en uitgebreide widget-snapshot/Spotlight-sync.
- **Localisatie:** catalogus 948 keys, alle nieuwe statische UI-strings EN + NL.
- **Kwaliteit:** 1413 tests in 229 suites groen; `just ci`, iOS-simulator-, macOS-, tvOS- en
  signed device-build groen. Zie `TUFEIN-2.0-ROADMAP.md` §5/§10 voor restpunten
  (TOS-embedgrenzen, API-blocked acties, alternatieve iconen, toestel-rooktest/soak,
  versiebump/tag).

---

# TufeinTube 1.2.0 — release notes

- **Versie:** 1.2.0 (bijgewerkt 15 december 2026)
- **Datum:** 2026-12-15
- **Basis:** gebrande fork van SmartTubeIOS (milika), GPL-3.0

## Nieuw in deze bijgewerkte build (15 dec 2026)

- **Mini-pop-up/PiP-speler:** als je de app verlaat terwijl de TOS-speler
  speelt (ook vanuit de in-app mini-player), start de video automatisch in
  het systeem-Picture-in-Picture-venster zodat je verder kunt kijken. Dit
  gebruikt nu de AVKit-videocall-PiP (`AVPictureInPictureController` met
  `AVPictureInPictureVideoCallViewController`); de WKWebView verhuist tijdens
  PiP naar de PiP-viewcontroller zodat het videobeeld live blijft en gaat bij
  stoppen terug naar de speler of mini-player. Het PiP-venster volgt de
  beeldverhouding van het beeld (portrait bij Shorts, landschap bij gewone
  video's, 16:9 als fallback) en YouTube's bedieningsbalk/overlays worden
  tijdens PiP verborgen zodat je alleen de video ziet. Playback wordt na het
  verplaatsen naar het PiP-venster automatisch ge-unsuspend en hervat, en de
  webview wordt bij herstel altijd netjes teruggezet in de speler of
  mini-player. Een snelle pauze/play-wissel wordt afgevangen zodat een late
  pauze de video niet opnieuw stopt. Het PiP-venster blijft boven de app
  zweven als je terugkeert; tik op het PiP-venster om de video weer inline te
  herstellen (zoals Element X). De mini-player gebruikt een 88×50-bronvenster
  voor de videocall-PiP. Daarnaast is er een PiP-knop in de spelerbalk en een
  schakelaar in Instellingen > Player. (Moet nog op de Mac gebouwd en op een
  echt toestel gerookt worden; de simulator ondersteunt geen PiP.)
- **Up-next-thumbnails gefixt:** de 2026 `/next`-lockups leveren thumbnails
  in `thumbnailViewModel.image.sources` in plaats van het oudere
  `thumbnails`-array. De parser leest nu beide en kiest de grootste
  afbeelding; de Up-next-rij gebruikt bovendien de gecachte thumbnail-loader
  met CDN-fallback.
- **Views en uploadtijd op feedkaarten:** de Home-feed, abonnementen,
  kanaalvideo's en Shorts tonen weer weergaven en uploadleeftijd onder de
  kanaalnaam (`131K · 5mo ago`). Gefixt voor zowel de 2026 TVHTML5-tile-
  metadata (views/datum staan in dezelfde eerste regel als de kanaalnaam)
  als de WEB-lockup-metadata (één regel op de kanaalvideo's, twee regels op
  Home/Next), inclusief compacte datums (`5mo ago`, `17y ago`, `3w ago`) en
  Nederlandse varianten.
- **Kanaalstatistieken:** kanaalkop met `@handle`, abonnees en aantal video's
  (`4.57M subscribers · 445 videos`), kanaalbeschrijving/avatar, en het
  abonneeaantal + like-aantal op de watch page.
- **Return YouTube Dislike:** instelbaar onder Instellingen > Return YouTube
  Dislike. Toont de geschatte dislikes en een like/dislike-ratiobalk op de
  watch page (bron: returnyoutubedislikeapi.com, met cache).
- **Abonneren/afmelden:** op de kanaalpagina en watch page kun je nu
  in-app abonneren en afmelden, met optimistische UI en rollback bij een
  fout. De abonneestatus wordt uit de kanaalheader en `/next` gelezen.
  (Moet nog op de Mac gebouwd en gerookt worden.) De bel-instellingen
  volgen in een latere slice.
- **Comments:** op de watch page kun je nu meer reacties laden dan de
  eerste pagina ("Load more comments"), met deduplicatie en retry bij een
  fout. Ook kun je reply-threads openen ("View N replies"), meer antwoorden
  laden en ze weer verbergen; like-counts en like-status komen uit de echte
  toolbar-entities. Reacties (en antwoorden) kun je liken/unliken, en de
  lijst is te sorteren op Top of Nieuwste. (Moet nog op de Mac gebouwd en
  gerookt worden; likes vereisen een ingelogde sessie.)
- **Kanaaltabs:** de kanaalpagina heeft nu tabs voor Videos, Shorts, Live,
  Playlists en About. Shorts/Live/Playlists komen uit de echte
  YouTube-tabs, playlistkaarten openen in de playlistweergave en About
  toont de volledige beschrijving en kanaalstatistieken. (Moet nog op de
  Mac gebouwd en gerookt worden.)
- **Playlistbeheer:** in de "Copy/Move to Playlist"-sheet kun je nu een
  nieuwe privéplaylist maken (met de huidige video erin), en bestaande
  playlists hernoemen of verwijderen via het ellipsis-menu. Watch Later en
  Liked Videos zijn beschermd tegen hernoemen/verwijderen. In een eigen
  playlist kun je de volgorde wijzigen met Move Up/Move Down in het
  kaartmenu. (Moet nog op de Mac gebouwd en gerookt worden.)
- **Reacties plaatsen:** op de watch page kun je nu zelf top-level
  reacties en antwoorden plaatsen (inclusief foutmelding in de UI).
  (Moet nog op de Mac gebouwd en gerookt worden; vereist login.)
- **Comment-dislikes:** reacties en antwoorden kun je nu ook disliken
  (tri-state met liken: disliken maakt je like ongedaan en omgekeerd),
  met je eigen dislike-status bij het laden.
- **Playlistbeheer in PlaylistView:** eigen playlists kun je vanuit de
  playlistweergave hernoemen of verwijderen via het actiemenu. In Library
  kun je met de +-knop (tabbladen: Playlists) ook een lege playlist maken.
- **Speler-instellingen:** de seek-intervallen (terug/vooruit) zijn nu ook
  op iOS instelbaar, en de TOS-speler onthoudt je snelheid per kanaal.
  Datumlabels op kaarten en de watch page volgen nu de systeemtaal
  (bijv. Nederlands “5 maanden geleden”, “Gepland: …”).
- **Upload-meldingen (opt-in):** met “Notify About New Uploads” in
  Instellingen controleert de app bij het openen van de app je kanalen op
  nieuwe video's en stuurt een lokale melding. Tikken op de melding opent
  de video. Geen achtergrond-push. (Moet nog op de Mac gebouwd en gerookt
  worden.)
- **Nederlandse localisatie:** de stringcatalogus is voor 320/321 keys
  van Nederlandse vertalingen voorzien (EN blijft de bron). De vertalingen
  zijn automatisch gegenereerd en moeten nog door een Nederlandstalige
  worden gecontroleerd; datum-/relatieve labels volgen in de polish-slice.
- **Extra opties:** "Keep Screen On While Playing" (Instellingen > Player)
  en "Show Description" (Instellingen > Watch Page).
- **Fix kanaalvideo's/Shorts:** de lockup-parser laat de eerste metadata-regel
  niet meer weg, zodat video's in de kanaal-Videos-tab en gerelateerde
  video's ook views/datum krijgen; de Shorts-parser herkent nu ook
  `lockupViewModel`/`shortsLockupViewModel` in shelves.

## Hoogtepunten

- **YouTube 2026 + Liquid Glass UI:** de app volgt de huidige YouTube-look,
  met op iOS 26 automatisch het Liquid Glass-systeemmateriaal (tabbalk en
  oppervlakken); via Instellingen > Interface uit te zetten ("Disable Liquid
  Glass").
- **1-koloms HD-feed:** de home-feed toont één kolom met grote videokaarten
  in hoge resolutie, zodat thumbnails en titels goed leesbaar blijven.
- **Watch page naar YouTube-model:** onder de speler staan nu titel,
  weergaven/datum, kanaalrij met echte avatar, Like/Dislike, Share, Save,
  Queue en Playlist, de beschrijving met klikbare timestamps, hoofdstukken,
  comments en "Up next" met gerelateerde video's. Liggend blijft de speler
  fullscreen.
- **SponsorBlock-tijdlijn:** boven de hoofdstukken toont een gekleurde balk
  per segment waar sponsors, intros, outros en andere categorieën zitten,
  met een witte voortgangsindicator. Tikken op de balk springt naar dat
  punt; tikken op een segment springt naar het begin van dat segment.
- **Instelbare Watch Page-sectie in Settings:** onder Instellingen >
  Watch Page stel je per onderdeel in of het zichtbaar is (actieknoppen,
  hoofdstukken, comments, Up next en SponsorBlock-info).
- **Gesture-fixes:** verbeterde gebaren op de speler en watch page, zodat
  tikken, scrubben en vegen betrouwbaar werken zonder de pagina te
  verstoren.
- **Vloeiendere scrolling via thumbnail-cache:** de feed hergebruikt
  thumbnails uit een cache, wat haperingen bij snel scrollen vermindert.
- **Eigen icoon, splash en branding:** YouTube-achtig rood icoon met
  mintkleurige Tufein-signatuur, donker splashscreen, donker thema
  (`#06080D`) en een eigen About-sectie met TufeinTube-branding, links naar
  GitHub (fork en upstream) en GPL-3.0-vermelding.
- **Unieke bundle-ID's:** de app en extensies staan al op unieke ID's
  (`com.tufein.tube.app` en afgeleiden), zodat ze naast upstream-installaties
  kunnen bestaan.

## Bekende beperkingen

- **Geen compile-check op de Linux-server:** dit pakket is op de
  buildserver niet met Xcode gecompileerd; de eerste build moet op je Mac
  gebeuren. Controleer direct na de eerste build of alles compileert.
- **Downloads zijn uitgecompileerd:** `ENABLE_DOWNLOADS` staat nergens aan,
  dus de downloadfunctie zit in een gewone build niet in de app.
- **Personal Team — bundle-ID en app-group:** kies in Xcode je eigen Team.
  Controleer per target dat de bundle-ID uniek is en, als je een app-group
  gebruikt, dat bundle-ID en app-group bij elkaar passen; verwijder de
  extensies anders uit de Embed-fasen zoals beschreven in `TUFEIN-README.md`.
- **Comments is één pagina:** de watch page laadt één pagina comments;
  "Show all" toont alles van die ene pagina, er is geen verdere paginering.

## Upgraden

Verwijder zo nodig de oude app van je iPhone en doe in Xcode een Clean
Build Folder (**⌘⇧K**) voordat je opnieuw Run drukt, zodat oude iconen,
splashscreens en builds niet blijven hangen.
