# TufeinTube — W12-roadmap: wat soortgelijke apps ons nog leren

- **Laatst bijgewerkt:** 19 december 2026
- **Methode:** featurelijsten van de vier bekendste open-source soortgenoten opgehaald uit hun officiële repo's (NewPipe, LibreTube, SmartTube (Android-TV), Seal) en vergeleken met de TufeinTube-stand na W11 (v2.0.0). Alleen items die wij nog **niet** (volledig) hebben, staan hieronder; alles wat al af is, is weggelaten.

---

## 1. Vergelijking (bron: officiële README's, december 2026)

| Feature | NewPipe | LibreTube | SmartTube TV | Seal | TufeinTube |
|---|---|---|---|---|---|
| Achtergrond/popup-speler | ✅ | ✅ | ✅ | n.v.t. | ✅ (W7/W8 PiP-pop-up) |
| Downloads (+ondertitels) | ✅ | ✅ | — | ✅ (+aria2, subs embed) | 🟡 aan (W11), subs/audio/playlist-download open |
| SponsorBlock / RYD / DeArrow | deels | ✅ alle drie | SB ✅ | — | ✅ alle drie + undo/report |
| Live chat kijken | — | — | ✅ | — | ✅ read-only (W2) |
| Transcripten | — | — | — | — | ✅ (W11) |
| Voice search | — | — | ✅ | — | ✅ (W11) |
| Abonnementsgroepen | ✅ kanalen groeperen | ✅ Subscription Groups | — | — | ❌ alleen losse kanaalfilter |
| Playlist-bookmarks (zonder account) | ✅ remote playlists | ✅ Playlist Bookmarks | — | — | ❌ alleen account-playlists |
| Gast-lokale playlists | ✅ lokale playlists | ✅ user playlists | — | — | ❌ playlists vergen account |
| Volledige backup/restore | ✅ DB export/import | deels | ✅ backup | — | 🟡 settings+history apart |
| Zoekregio/-taal instellen | ✅ content language | — | — | — | ❌ (vaste API-context) |
| Aanpasbare spelerknoppen | — | — | ✅ customizable buttons | — | ❌ vaste balk |
| In-app updatecheck | via F-Droid | via F-Droid | ✅ built-in updater | via releases | ❌ handmatige zip |
| Comments plaatsen/liken | ✅ | ✅ | onstabiel | — | ✅ (pin geblokkeerd) |
| Comment-acties (edit/delete) | ✅ | ✅ | onstabiel | — | ✅ edit/delete (W10), pin ⛔ |

## 2. Voorgestelde W12-features (prioriteit → effort)

| # | Feature | Bron-app | Effort | Kern |
|---|---|---|---|---|
| 1 | **Abonnementsgroepen** | NewPipe, LibreTube | M | Benoemde groepen van kanalen (lokaal, account-onafhankelijk), chips in Abonnementen filteren per groep; groepsfeed = verenigde video's van de groep |
| 2 | **Download-plus**: ondertitels meedownloaden (+ naast video als .vtt), "Download playlist" (alle video's met voortgang/annuleren), audio-only-modus (alleen geluid opslaan) | NewPipe, Seal | L | Bouwt voort op de W11-downloads; voortgangs-UI bestaat al, dit verbreedt de inhoud |
| 3 | **Volledige backup & restore** | NewPipe | M | Eén zip: instellingen (PIN-redactie zoals export), lokale geschiedenis, abonnementen + groepen, queue, downloads-index; restore met conflictvrije merge + preview |
| 4 | **Playlist-bookmarks + gast-playlists** | LibreTube, NewPipe | M | Externe playlist-URL/ID bookmarken zonder account; lokale playlists aanmaken voor gastmodus; openen in bestaande PlaylistView |
| 5 | **Zoekregio/-taal** | NewPipe | S | Instelling voor API-context (hl/gl) bij zoeken/bladeren; herlaadt feeds met nieuwe context |
| 6 | **Aanpasbare spelerbalk** | SmartTube | M | Knoppen in AVPlayer/TOS-balk verbergen/hervolgen (persistente volgorde, zelfde mechanisme als watch-actiebalk W3) |
| 7 | **In-app updatecheck** | SmartTube | S | About-sectie vraagt GitHub-releases-API, toont “2.0.1 beschikbaar” met link; geen auto-install (sideload blijft handmatig) |
| 8 | **Live-chat versturen (onderzoek)** | SmartTube (kijken ✅), officiële app | M | Alleen implementeren met geverifieerde endpointvorm uit broncode/capture; anders gedocumenteerde blocker zoals pin in W10 |

## 3. Bewust níét in W12

- **aria2/custom-commands (Seal):** yt-dlp-specifiek, past niet op onze InnerTube-downloadpijplijn.
- **Chromecast:** vereist GoogleCast-SDK + entitlement-werk; AirPlay dekt het casten nu. Apart traject als het ooit moet.
- **8K/HDR-vinkjes (SmartTube TV):** codec-/schermafhankelijk; TOS-embed en AVPlayer-streamkeuze dekken dit al waar het toestel het kan.

## 4. Voorstel uitvoering

Zeven agents (één per feature 1–7) + één onderzoeksagent (8), strikte bestandseigenaarschap zoals in W11, daarna `just ci` + alle builds + push + installatie. Versie blijft 2.0.0 tot de integrator een bump naar 2.1.0 doet bij de release.

**Status:** voorstel — uitvoering start na akkoord.
