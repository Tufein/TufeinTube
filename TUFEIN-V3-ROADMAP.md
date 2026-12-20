# TufeinTube v3.0 — alle functies van soortgelijke apps overnemen

- **Laatst bijgewerkt:** 20 december 2026
- **Basis:** v2.3.2 op `main` — W15-features live (pinch-zoom, WS4 stap 1, downloads-queue, history-search, recents, Shorts-like), W16-fix (fullscreen na rotatie) + Midnight-icoon als standaard. 2422 tests groen, alle builds groen.
- **Methode (zoals W12):** officiële featurelijsten van NewPipe, LibreTube, SmartTube (Android-TV) en Seal (december 2026) vergeleken met de TufeinTube-README/stand. Alleen items die wij nog **niet** (volledig) hebben, staan hieronder.

---

## 1. Vergelijking (bron: officiële repo's, december 2026)

Al overgenomen (geen actie): achtergrond/PiP-pop-up, downloads (+subs/playlist/audio), SponsorBlock/RYD/DeArrow, livechat kijken+versturen, transcripten, voice search, abonnementsgroepen, playlist-bookmarks + gast-playlists, volledige backup-zip, zoekregio/-taal, aanpasbare spelerknoppen, in-app updatecheck, comment edit/delete/like/reply, pinch-zoom, history-search, zoekrecents, Shorts double-tap-like, ambient backdrop, alternate iconen.

| # | Kloof | Bron-app | TufeinTube nu | Kern |
|---|---|---|---|---|
| 1 | **Chromecast-casten** | SmartTube (casting), NewPipe (Kodi-cast-achtig) | ❌ alleen AirPlay | Google Cast SDK: cast-knop, sessie, cast huidige video (AVPlayer-URL), stop/return |
| 2 | **Abonnementen import/export** | NewPipe, LibreTube, FreeTube | 🟡 alleen eigen backup-zip | CSV (Takeout `subscriptions.csv`) + OPML + tekstlijst importeren met preview; OPML/CSV exporteren |
| 3 | **SponsorBlock-segment insturen** | SB-extensie (NewPipe-forks) | 🟡 downvote/report wel, insturen niet | In het meer-menu: start/eind/kategorie markeren en indienen |
| 4 | **Download-metadata + thumbnail** | Seal (mutagen-embed) | 🟡 losse datastroom, .vtt-sidecar | Titel/kanaal/artwork in audio-downloads embedden; thumbnail opslaan |
| 5 | **Screenshot-knop in speler** | FreeTube, NewPipe-extensies | ❌ | Huidige frame naar Foto's (TOS snapshot-pad bestaat al voor tests) |
| 6 | **Trending/Explore** | NewPipe, LibreTube, Piped | ❌ alleen zoek-suggestie-seed | Trending-shelf op Home + volledige lijst (browse-context, eerlijke fallback) |
| 7 | **WS4 stap 2** | intern (geen concurrent) | 🟡 protocol + extractie klaar | `WKWebViewHLSStreamSource` uit `tryWebViewHLS`, racePathB delegeert, nul gedragsverandering |
| 8 | **Comment-pin + playlist-privacy** | NewPipe/LibreTube (extractor-bron) | ⛔ gedocumenteerde blockers | Eindverificatie uit publieke bronvormen; implementeren als de vorm bewezen is, anders precieze unblock-spec |
| 9 | **Ondertitels in download embedden** | Seal | 🟡 sidecar-.vtt wel | Alleen als AVFoundation het eerlijk kan; anders gedocumenteerde grens (zie agent 4) |

**Bewust níét in v3.0:** aria2/custom yt-dlp-kommando's en andere diensten (PeerTube/Bandcamp/SoundCloud — Seal/NewPipe yt-dlp-/multi-service-specifiek, past niet op onze InnerTube-TOS-pijplijn); Kodi-cast (smartphone→Kodi is een niche-protocol zonder iOS-ecosysteem); Trakt-scrobbling (vereist eigen API-sleutels per gebruiker, geen eerlijke default); albums in zoeken (YouTube Music-context, buiten scope van deze client).

## 2. Negen agents — strikte eigenaarschap

| Agent | Scope | Exclusieve bestanden |
|---|---|---|
| **cast-send** (PRIO) | Google Cast SDK (SPM) + discovery-permissies + cast-knop/sessie voor AVPlayer-media; TOS alleen via opgeloste stream-URL of eerlijk verborgen | `Package.swift` (alleen dependency), `SmartTubeApp/Info.plist`, nieuw `Services/CastController.swift`, `PlayerView+TopBar.swift` (cast-knop), `TOSPlayerView.swift` (alleen cast-knop in backButton-rij), tests |
| **subs-import-export** (PRIO) | CSV/OPML/tekst import met preview + OPML/CSV export, via bestaande subscribe-paden | nieuw Core `SubscriptionTransfer.swift`, `LibraryView.swift` (alleen subs-sectie), `SettingsSection.swift` (alleen keywords/rijen), `InnerTubeAPI+Channel.swift` (alleen indien handle-resolutie nodig blijkt), tests |
| **ws4-step2** (PRIO) | `tryWebViewHLS` extraheren naar `WKWebViewHLSStreamSource`, racePathB delegeert; karakterisatietests | `PlaybackViewModel+Fallback.swift` (enige agent deze golf), nieuw `Services/WKWebViewHLSStreamSource.swift`, tests |
| **downloads-metadata** | Metadata/artwork embedden in audio-downloads (AVAssetWriter-passthrough) + thumbnail opslaan; sub-embed alleen als eerlijk haalbaar | `VideoDownloadService.swift`, `VideoCardView.swift` (alleen download-menu), tests |
| **player-screenshot** | Screenshot-actie TOS (snapshot→Foto's) + AVPlayer (frame-grab→Foto's), meer-menu-rijen | nieuw `Services/PhotoSaver.swift`, `TOSPlayerViewModel+WebBridge.swift`, `TOSPlayerView.swift` (alleen meer-menu-rij), `PlayerView+Lifecycle.swift` (alleen meer-menu/grab), tests |
| **trending-explore** | Trending-shelf op Home + volledige trending-lijst via bestaande browse-infrastructuur | `HomeView.swift`, browse-API-bestand (exact pad zoeken), tests |
| **sb-submit** | Segment markeren (in/out + categorie) en indienen; endpoint eerst verifiëren uit SB-docs/bron (nooit test-rotzooi indienen) | `SponsorBlockService.swift` (Core), nieuw `SubmitSegmentSheet.swift`, `TOSPlayerView.swift` (alleen meer-menu-items), `PlayerView+Lifecycle.swift` (alleen meer-menu-items), tests |
| **pin-privacy-verify** | Comment-pin + playlist-privacy verifiëren uit publieke broncode (NewPipeExtractor/LibreTube); implementeren bij bewijs, anders unblock-spec | `InnerTubeAPI+Comments.swift`, playlist-API-bestand, `CommentsOverlayView.swift`, PlaylistView-bestand, tests |
| **docs-qa-v3** | Smoke §11, release-notes v3.0, README + XCUI-append (alleen deterministisch) | docs/release-notes/README, bestaande UITest-bestanden (append) |

**Verboden:** catalogus (i18n centraal), `project.pbxproj` (behalve integrator-bump + cast-agent alleen voor de SPM-frameworklink indien strikt nodig, met uitleg), entitlements, `PlaybackViewModel+Fallback.swift` door iedereen behalve **ws4-step2**, `AppSettings.swift` (geen agent deze golf — alcoholvrije scope: pin/privacy/screenshot gebruiken bestaande settings), `AmbientBackdropView.swift`, nieuwe UITest-bestanden, `xcodebuild` tijdens parallel werk (cast-agent uitgezonderd voor zijn SDK-buildbewijs), vaste sleeps, endpoints verzinnen, nep-knoppen voor niet-werkende paden.

## 3. Integratie & release

1. Cherry-pick per agent; menu-rij-conflicten (cast/screenshot/sb-submit in TOS/AVPlayer) lost integrator op met minimale hunks.
2. Integrator: AccessibilityID-literals centraal registreren, `just lint-baseline` indien nodig, i18n-agent (EN/NL + alle talen; gtx met `clients5`-fallback bij 429).
3. Integrator bumpt naar **3.0.0 (build 34)** vóór de poort.
4. Poort: `just ci` + `just build` + `just build-macos` + `just build-tvos` + signed device-build; versiebewijs uit gebouwde app.
5. **Push main → tag v3.0.0 → zip → GitHub-release → installatie op Stefan's iPhone.**

## 4. Definition of Done ("no mistakes")

- [ ] Cast werkt met een echte Chromecast (of eerlijk gedocumenteerde blocker met bewijs), geen nep-knop.
- [ ] Abonnementen importeren (CSV/OPML/tekst) + exporteren (OPML/CSV) met preview en eerlijke foutrapportage.
- [ ] WS4 stap 2: racePathB delegeert naar `WKWebViewHLSStreamSource`, gedrag identiek, tests groen.
- [ ] Audio-downloads dragen metadata/artwork (of eerlijke grens), thumbnail opslaan werkt, screenshot-knop werkt in TOS+AVPlayer.
- [ ] Trending-shelf/-lijst toont echte data (of eerlijke fallback), SB-segmenten insturen werkt met geverifieerde vorm.
- [ ] Pin/privacy: geïmplementeerd uit bronbewijs óf eindstatus met precieze unblock-spec gedocumenteerd.
- [ ] CI + alle builds groen; app toont **3.0.0 (34)**; gepusht; release live; iPhone bijgewerkt.

---

## 5. Uitvoeringsstatus V3 (20 december 2026)

Alle negen agents geïntegreerd op `main`. Integratiewerk: centrale AccessibilityID-registraties (Trending, Screenshot, SubmitSegment, SaveThumbnail, Subscriptions-transfer, Cast). Definitieve poort: CI 2509/387 groen, alle builds groen (incl. tvOS-timestampfix + lintfix), versie 3.0.0 (34) bewezen, daarna push + tag + release.

| Agent | Resultaat | Commit op main |
|---|---|---|
| cast-send ⭐ | Google Cast SDK 4.8.6 (officiële static zip, checksum-gepind) + sessie/discovery; TOS bewust zonder cast-knop (embed-MSE, gedocumenteerd) | `8ba31cc` |
| subs-import-export ⭐ | CSV/OPML/tekst-import met preview + OPML/CSV-export via bestaande subscribe-paden | `9d27eb5` |
| ws4-step2 ⭐ | `WKWebViewHLSStreamSource` bedraad, racePathB delegeert, 28/28 log-pariteit | `6490bed` |
| downloads-metadata | Metadata/artwork + wvtt-subtiteltrack ingebed (atomisch), Save Thumbnail | `593f1b3` |
| player-screenshot | Screenshot naar Foto's in TOS (snapshot) + AVPlayer (frame-grab) | `51a5c24` |
| trending-explore | Trending-shelf + lijst; FEtrending live 400 → eerlijke search-fallback | `cf8e17c` |
| sb-submit | Segment insturen (`POST /api/skipSegments`, live geverifieerd, geen test-submissions) | `5137602` |
| pin-privacy-verify | Beide blockers her-geverifieerd uit publieke bron: blijven geblokkeerd, unblock-specs in code | `7a8e136` |
| docs-qa-v3 | Smoke §11, release-notes, README + XCUI-probes | `73c3a05` |
