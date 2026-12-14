# TufeinTube 1.2.0 — release notes

- **Versie:** 1.2.0
- **Datum:** 2026-12-14
- **Basis:** gebrande fork van SmartTubeIOS (milika), GPL-3.0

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
