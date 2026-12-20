# TufeinTube W17 — WS4 stap 3, downloadformaat-keuze, transcript-export, queue→playlist, vertalen/replay-verificatie, AV-ambient

- **Laatst bijgewerkt:** 20 december 2026
- **Basis:** v3.0.0 op `main` — 2509 tests groen, alle builds groen, app op Stefan's iPhone gestart.
- **Aanleiding:** directe doorwerking na v3.0. Resterende eerlijke punten: WS4 heeft nog stap 3+4 (BotGuardWV + AndroidVR), downloads starten altijd met de voorkeurskwaliteit (Seal/NewPipe laten per download kiezen), transcript is alleen te lezen (niet te kopiëren/exporteren), wachtrij is niet als playlist te bewaren, comment-vertaling en livechat-replay zijn onverifieerde restpunten uit eerdere audits, en AVPlayer-Fill heeft geen ambient-achtergrond zoals TOS.

---

## 1. Bindende specificaties

### WS4 stap 3 — BotGuardWVStreamSource (geen gedragsverandering)

- `racePathA` wordt geëxtraheerd naar `BotGuardWVStreamSource: StreamSource` (label volgens W15-mapping), `racePathA` delegeert erheen. Alleen helpers die exclusief door pad A worden gebruikt verhuizen; gedeelde helpers blijven of worden geïnjecteerd (zelfde patroon als stap 2). Log-pariteit 1-op-1, volgorde/timeouts identiek, nul nieuwe branches.

### Downloadformaat-keuze (per download)

- Nieuw menu-item c.q. actie "Download…" (naast de bestaande directe Download-actie, die ongewijzigd blijft) opent een formaatkiezer: beschikbare videoresoluties uit de bestaande formatenlijst (hoogte/codec/mime; grootte alleen als contentLength bekend is), audio-only-optie, en de bestaande ondertitelkeuze waar van toepassing. De keuze stroomt in de bestaande downloadpijplijn (dezelfde service-API; geen nieuwe downloadengine). Annuleren = geen download. Default-gedrag bij directe Download-actie blijft de voorkeurskwaliteit van nu.

### Transcript-export

- Pure SRT-conversie uit de bestaande caption-events (Core, unit-testbaar: timestamps, meerregelige cues, entiteiten, ontbrekende eindtijd). UI op de Transcript-view: "Copy Transcript" (platte tekst met timestamps) + "Export .srt" via share-sheet naar een tempbestand. Lege/onbeschikbare captions → eerlijke lege staat, geen knoppen.

### Wachtrij → playlist

- "Save Queue as Playlist" in Queue Management: maakt een gast-lokale playlist (bestaande `PlaylistBookmarksStore.createLocalPlaylist`) met de huidige wachtrijvolgorde (dedup op video-ID, bestaande volgorde behouden), naam via de bestaande alert/textfield-patternen. Lege wachtrij → uitgeschakeld/eerlijke melding. Optioneel dezelfde actie ook in het speler-meer-menu als de hunks klein blijven.

### Comment-vertaling (verifiëren, dan implementeren)

- Eerst verifiëren uit publieke bron (YouTube.js `PerformCommentActionEndpoint` kent translate-type 22; onze token-probes in `InnerTubeAPI+Comments.swift` halen perform-tokens al uit comment-objecten voor delete/edit): als de tokenbron voor de translate-actie in onze payloads aantoonbaar bestaat, implementeer "Translate" in het comment-menu (resultaattekst tonen, origineel herstelbaar, mislukking = eerlijke fout). Anders: precieze blocker-documentatie in code (welke capture ontbreekt), geen gok.

### Livechat-replay (verifiëren, dan implementeren)

- Voor VOD's met chat: replay-continuation ophalen (vorm verifiëren uit publieke bron, bijv. NewPipeExtractor livechat-code) en als replay-sectie tonen achter de bestaande livechat-sectie-plek; paginagewijs vanuit het begin, verversen haalt volgende pagina's op. Live blijft ongewijzigd. Zonder bewezen vorm: gedocumenteerde grens in code + sectie toont "Chat unavailable" zoals nu.

### AV-ambient (Fill)

- `AmbientBackdropView` krijgt de `.letterboxFill`-stijl terug (volledig scherm, sterker/edge-to-edge, geen halo-clip) als gedeeld type; AVPlayer-immersive toont hem achter de player-host als `videoFitMode == .fill` (host-laag transparant in Fill, zwart in Fit — live wissel via bestaande settings-hooks). TOS-pad blijft ongewijzigd (eigen in-page backdrop).

## 2. Acht agents — strikte eigenaarschap

| Agent | Scope | Exclusieve bestanden |
|---|---|---|
| **ws4-step3** (PRIO) | BotGuardWV-extractie uit racePathA + delegatie, log-pariteit | `PlaybackViewModel+Fallback.swift` (enige agent), nieuw `Services/BotGuardWVStreamSource.swift`, tests |
| **download-quality** (PRIO) | Formaatkiezer vóór download (resolutie/audio-only), bestaande pijplijn | `VideoDownloadService.swift`, nieuw `Views/Common/DownloadFormatPicker.swift`, `VideoCardView.swift` (alleen download-menu), tests |
| **transcript-export** | SRT-conversie (Core) + Copy/Export in Transcript-view | nieuw Core `CaptionExport.swift`, `TranscriptView.swift`, timedtext-parserbestand (alleen indien nodig voor events), tests |
| **queue-to-playlist** | Save Queue as Playlist (gast-lokaal) | `QueueManagementView.swift`, `PlaylistBookmarksStore.swift` (alleen indien API-uitbreiding nodig), tests |
| **comment-translate** | Translate-actie verifiëren + implementeren of blocker-docs | `InnerTubeAPI+Comments.swift`, `CommentsOverlayView.swift`, comment-controllerbestand, tests |
| **livechat-replay** | VOD-chat-replay verifiëren + implementeren of grens-docs | `InnerTubeAPI+LiveChat.swift`, `LiveChatModels.swift`, `TOSLiveChatSection.swift`, tests |
| **av-ambient-fill** | `.letterboxFill` in AmbientBackdropView + AVPlayer-host-achtergrond | `AmbientBackdropView.swift`, `PlayerView+Lifecycle.swift`, `PlayerView+AVLayer.swift`, tests |
| **docs-qa-w17** | Smoke §12, release-notes, README + XCUI-append (alleen deterministisch) | docs/release-notes/README, bestaande UITest-bestanden (append) |

**Verboden:** catalogus (i18n centraal), `project.pbxproj`, entitlements, `AppSettings.swift` (geen agent deze golf), `AmbientBackdropView.swift` door anderen dan **av-ambient-fill**, `PlaybackViewModel+Fallback.swift` door anderen dan **ws4-step3**, nieuwe UITest-bestanden, `xcodebuild` tijdens parallel werk, vaste sleeps, endpoints/params verzinnen, nep-knoppen voor onbewezen paden.

## 3. Integratie & release

1. Cherry-pick per agent (menu-hunks in TOS/Lifecycle minimaal houden; integrator lost conflicten op).
2. Integrator: AccessibilityID-literals centraal, `just lint-baseline` indien nodig, i18n-agent (EN/NL + alle talen, gtx met clients5-fallback).
3. Integrator bumpt naar **3.1.0 (build 35)** vóór de poort.
4. Poort: `just ci` + `just build` + `just build-macos` + `just build-tvos` + signed device-build; versiebewijs uit gebouwde app.
5. **Push main → tag v3.1.0 → zip → GitHub-release → installatie op Stefan's iPhone.**

## 4. Definition of Done ("no mistakes")

- [x] WS4 stap 3: racePathA delegeert naar `BotGuardWVStreamSource`, gedrag/log-pariteit bewezen, tests groen.
- [x] Downloadformaat-keuze werkt vóór de pijplijn (kaart-menu + AVPlayer); directe Download-actie ongewijzigd.
- [x] Transcript kopiëren/exporteren (.srt) werkt met eerlijke lege staten.
- [x] Wachtrij als gast-playlist bewaren werkt met behoud van volgorde.
- [x] Comment-vertaling + livechat-replay: beide geïmplementeerd uit bronbewijs (type-22 perform-actie; get_live_chat_replay-continuation) + integrator-wiring voor de watch page.
- [x] AVPlayer-Fill toont ambient-achtergrond; Fit blijft zwart; TOS ongewijzigd.
- [x] `just ci` groen (2599/395) + alle builds groen; app toont **3.1.0 (35)**; gepusht; release live; iPhone bijgewerkt.

---

## 5. Uitvoeringsstatus W17 (20 december 2026)

Alle acht agents geïntegreerd op `main`. Integratiewerk: AVPlayer-downloadformaatrij bedraad (formaatkiezer nu ook in de AV-speler; TOS blijft kaart-menu, heeft vandaag geen download-rij), replay-wiring in de watch page (`NextInfo.liveChatIsReplay` → VM → `LiveChatSectionMode.resolve`), centrale AccessibilityIDs (trending/screenshot/submit/download-format/transcript/replay/queue/translate). Definitieve poort: CI 2599/395 groen, alle builds groen, versie 3.1.0 (35) bewezen, daarna push + tag + release.

| Agent | Resultaat | Commit op main |
|---|---|---|
| ws4-step3 ⭐ | BotGuardWVStreamSource bedraad (racePathA delegeert), log-pariteit | `78e5f5f` |
| download-quality ⭐ | Formaatkiezer vóór download (kaart-menu + AVPlayer-rij door integrator) | `3613886` + bedrading `01192bd` |
| transcript-export | Copy + SRT-export | `9dc327e` |
| queue-to-playlist | Save Queue as Playlist (gast-lokaal, snapshot-semantiek) | `5790501` |
| comment-translate | Translate geïmplementeerd (type-22 locally-built, YouTube.js-bewijs; overlay-surfaces) | `fadb169` |
| livechat-replay | Replay geïmplementeerd (`get_live_chat_replay`, YouTube.js/yt-dlp-bewijs) + integrator-wiring | `d8087ab` + `628f6cf` |
| av-ambient-fill | `.letterboxFill` + AVPlayer-host transparant in Fill | `3dd972a` |
| docs-qa-w17 | Smoke §12, release-notes, XCUI-probes | `cca0dae` |
