# TufeinTube v5.0 — de beste versie ooit: alles eruit

- **Laatst bijgewerkt:** 21 december 2026
- **Basis:** v4.0.0 op `main` — AltStore-release live (zip + IPA + bron), 2651 tests groen, alle builds groen, app via kabel op Stefan's iPhone gestart.
- **Belofte:** de grootste golf tot nu toe. TOS-casten ontsluiten via bestaande formaat-resolutie, SponsorBlock mute-actie, downloadformaten mét groottes + parallelle playlist-downloads, transcript-talen, achtergronddownloads, acht nieuwe talen, release-CI, library-polish en playback-intelligentie (codec-voorkeur, mobiele datalimiet, stroomspaarstand).

---

## 1. Agents (tien) — strikte eigenaarschap

| Agent | Scope | Exclusieve bestanden |
|---|---|---|
| **tos-cast-resolve** (PRIO) | TOS cast-knop: bij tik formaat-URL resolven via bestaande `fetchDownloadFormatOptions`-pijplijn, `CastMediaURLPolicy`-check, dan casten met `CastController.shared`; knop alleen zichtbaar als resolutie slaagt (mislukt = eerlijke melding, geen nepknop) | `TOSPlayerView.swift` (alleen cast-knop + sheet), `TOSPlayerViewModel.swift` (alleen cast-URL-state), tests |
| **sb-mute-action** (PRIO) | SponsorBlock-actie "Mute": volume 0 tijdens segment, herstel daarna (AVPlayer `volume`, TOS `setVideoVolume`); instelling per categorie naast skip/toast/nothing | Core SB-modellen (`SponsorBlockService.swift` + modelbestand), `PlaybackViewModel+SponsorBlock.swift`, `TOSPlayerViewModel+SponsorBlock.swift`, `SponsorBlockSettingsSection.swift`, tests |
| **download-sizes-parallel** | `contentLength` in Core VideoFormat-parser → groottes in formaatkiezer; playlist-downloads parallel volgens bestaande concurrency-instelling | Core-formatparserbestand, `VideoDownloadService.swift`, `DownloadFormatPicker.swift`, tests |
| **transcript-language** | Transcript-taalkiezer incl. `tlang`-auto-vertalingen; voorkeurstaal uit instellingen; events blijven leidend | `TranscriptView.swift`, transcript-specialisatie in Core (parser/vm-bestand), tests |
| **background-downloads** | Downloads lopen door bij suspensie: background-URLSession voor het directe-pad waar haalbaar; pauzeer/hervat-partieelmodel intact; wat niet kan, eerlijk gedocumenteerd | `VideoDownloadService.swift`, tests |
| **locales-expansion** (PRIO) | Acht nieuwe talen volledig: uk, pl, sv, fi, cs, hu, ro, el (alle keys, bewezen gtx-route, per-taal atomiciteit) | alleen `Localizable.xcstrings` |
| **ci-release-workflow** | GitHub Actions op tag `v*`: zip + IPA bouwen, release aanmaken met beide assets, source.json regenereren + committen | nieuw `.github/workflows/release.yml`, evt. kleine script-aanpassingen in `scripts/` |
| **library-polish** | Wachtrij totale duur; playlist klonen (account, bestaande create+add-paden); shuffle-play op playlists | `QueueManagementView.swift`, `PlaylistView.swift` (exact pad zoeken), playlist-API/Core (alleen indien nodig), tests |
| **playback-intelligence** | Codec-voorkeur (AV1/VP9/H264/auto, vervangt Bool-dimensie met migratie), mobiele-kwaliteitscap (WWAN), stroomspaarstand-reducties (ambient uit, geen auto-upgrade) | `AppSettings.swift` (enige agent), streamselectie (`PlaybackViewModel+Quality.swift` + Fallback-helpers alleen-lezen/aanroepen), `PlayerSettingsSection.swift`, tests |
| **docs-qa-v5** | Smoke §14, release-notes 5.0, README (AltStore als hoofdroute + 25 talen), XCUI-append (alleen deterministisch) | docs/release-notes/README, bestaande UITest-bestanden (append) |

**Verboden:** catalogus buiten locales-expansion, `project.pbxproj` (behalve integrator-bump), entitlements/App Groups, `PlaybackViewModel+Fallback.swift` (alleen-lezen voor playback-intelligence; geen bewerkingen — WS4 is compleet), nieuwe UITest-bestanden, `xcodebuild` tijdens parallel werk (ci-workflow-agent mag lokaal YAML/lint verifiëren), vaste sleeps, endpoints/params verzinnen, nep-knoppen.

## 2. Integratie & release

1. Cherry-pick per agent (AppSettings alleen door playback-intelligence).
2. Integrator: AccessibilityIDs centraal, `just lint-baseline` indien nodig, i18n-agent voor resterende nieuwe strings (locales-expansion dekt de bestaande catalogus; nieuwe UI-strings via integrator-i18n).
3. Integrator bumpt naar **5.0.0 (build 37)** vóór de poort.
4. Poort: `just ci` + alle builds + signed device-build + IPA-script end-to-end; versiebewijs uit app én IPA.
5. **Push main → tag v5.0.0 → zip + IPA → GitHub-release → source.json regenereren/committen → kabel-installatie op Stefan's iPhone.**

## 3. Definition of Done ("no mistakes")

- [ ] TOS-cast werkt met geresolvde HTTPS-URL of knop blijft eerlijk verborgen; geen nep-UI.
- [ ] SB mute-actie werkt in AVPlayer én TOS, herstelt volume altijd (ook bij seek/pause/einde).
- [ ] Formaatgroottes zichtbaar waar de parser ze levert; playlist-downloads parallel binnen de concurrency-instelling.
- [ ] Transcript in gekozen/auto-vertaalde taal; achtergronddownloads werken of de grens is exact gedocumenteerd.
- [ ] 25 talen volledig (alleen `""` ontbreekt); release-workflow syntactisch geldig en gedocumenteerd getest voor zover lokaal kan.
- [ ] Library-polish + playback-intelligentie live met migratie-veilige instellingen.
- [ ] CI + alle builds + IPA groen; app toont **5.0.0 (37)**; gepusht; release live; iPhone bijgewerkt via kabel.
