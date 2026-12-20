# TufeinTube v4.0 — AltStore-release + alle resterende concurrentie-kloven

- **Laatst bijgewerkt:** 20 december 2026
- **Basis:** v3.1.0 op `main` — 2599 tests groen, alle builds groen, app op Stefan's iPhone gestart.
- **Doel:** de grootste golf tot nu toe. v4.0 verschijnt via **AltStore** (sideloading met eigen Apple-ID): een reproduceerbare ongetekende `.ipa` uit de releasepijplijn + een AltStore-bron (JSON) waarmee de app direct op het toestel te installeren en te verversen is. Daarnaast alle resterende feature-kloven uit eerdere vergelijkingen.

---

## 1. AltStore-voorbereiding (bindend)

### Release-artefacten
- `scripts/build_altstore_ipa.sh` bouwt een **ongetekende** IPA (archive met manual signing / lege identity, `_CodeSignature` + `embedded.mobileprovision` gestript), met `Payload/SmartTube.app` inclusief `PlugIns/` (Share/Safari-widgets) en `Frameworks/` (GoogleCast e.a.), en verifieert de structuur (`unzip -t`, bundle-ID, versie, geen profiel). AltStore tekent opnieuw met de Apple-ID van de gebruiker — de IPA mag dus géén geldige ontwikkelaarssignatuur nodig hebben.
- Release v4.0.0 publiceert naast de bron-zip óók `TufeinTube-4.0.0.ipa` als GitHub-release-asset (stabiele `downloadURL` voor de bron).
- Bundle-ID blijft `com.tufein.tube.app` (databehoud bij overstappen van Xcode-installatie; extensie-ID's zijn al correct geprefixd).

### AltStore-bron
- `scripts/generate_altstore_source.py` genereert `altstore/source.json` (schema geverifieerd tegen de officiële AltStore-documentatie) met naam, bundle-ID, versie/versiedatum/beschrijving, `downloadURL`, `size`, `sha256`, icoon-URL (1024-asset uit de repo), tint en permissies die de app echt heeft (achtergrond-audio e.d.). Integrator draait het script ná de IPA-upload en commit de ingevulde bron; de URL is de ruwe GitHub-URL van `altstore/source.json` op `main`, zodat AltStore updates direct oppikt.

### Resign-audit
- Audit vóór release: entitlements (App Groups blijven uit — Personal Team), `UIBackgroundModes` ↔ entitlements, BGTask-identifiers, PrivacyInfo-declaraties vs. werkelijk API-gebruik (incl. W17-code), Firebase-config (`GoogleService-Info.plist` blijft werken na her-signering; geen build-tijdige upload-afhankelijkheid in de IPA), GoogleCast-resources, extensieplattegrond (Share/Safari/Download-widget draaien zonder App Group op hun fallback-paden). Kleine Info.plist/PrivacyInfo-correcties zijn toegestaan in de audit-scope; structurele blockers worden gedocumenteerd, niet verzonnen.

## 2. Feature-kloven (agents)

| # | Agent | Kern |
|---|---|---|
| 1 | **altstore-ipa** ⭐ | `build_altstore_ipa.sh` + `ExportOptions.plist`; echte IPA-build als bewijs (xcodebuild toegestaan voor deze agent), structuurverificatie |
| 2 | **altstore-source** ⭐ | Source-generator + `altstore/source.json`-template; schema uit officiële docs geverifieerd |
| 3 | **altstore-audit** | Resign-/sideload-audit (entitlements, plist, PrivacyInfo, frameworks, extensies); kleine correcties |
| 4 | **ws4-step4** | `AndroidVRStreamSource` uit racePathC extraheren (laatste WS4-stap), log-pariteit |
| 5 | **search-filters** | Duur + upload-datum zoekfilters — alleen met geverifieerde sp-params uit publieke clientbron; anders gren-zen-docs |
| 6 | **downloads-archive** | Downloadarchief: reeds-gedownloade video's overslaan in playlist/wachtrij-downloads; hoofdstuk-metadata embedden alleen als AVAssetWriter het eerlijk kan (empirisch proben) |
| 7 | **playlist-transfer** | Playlists exporteren/importeren als M3U/tekst-URL-lijsten (gast + account-weergave) |
| 8 | **sb-privacy-hash** | Gehashte SponsorBlock-segmentqueries (DeArrow-patroon) als de publieke API het ondersteunt; anders gren-zen-docs |
| 9 | **tos-cast-url** | TOS-cast-knop alleen als een directe HTTPS-stream-URL betrouwbaar in de VM ligt; anders verborgen + uitleg (geen nepknop) |
| 10 | **docs-qa-v4** | Smoke §13 (AltStore-installatie/refresh, cast op echte Chromecast, filters/transfer/archief), release-notes 4.0, README + `docs/how-to/install-altstore.md`, XCUI-append |

## 3. Eigenaarschap (strikt)

| Agent | Exclusieve bestanden |
|---|---|
| altstore-ipa | nieuw `scripts/build_altstore_ipa.sh`, nieuw `SmartTubeApp/AltStore/ExportOptions.plist` |
| altstore-source | nieuw `scripts/generate_altstore_source.py`, nieuw `altstore/source.json` |
| altstore-audit | `SmartTubeApp/SmartTubeApp/Info.plist`, `SmartTubeApp/SmartTubeApp/PrivacyInfo.xcprivacy`, extensie-Info.plists (alleen indien nodig), evt. nieuw audit-doc-comment in release-notes (docs via docs-agent) |
| ws4-step4 | `PlaybackViewModel+Fallback.swift` (enige agent), nieuw `Services/AndroidVRStreamSource.swift`, tests |
| search-filters | `SearchViewModel.swift` (Core), `SearchView.swift` (filter-UI), zoek-API-bestand (alleen sp-paramconstructie), tests |
| downloads-archive | `VideoDownloadService.swift`, `DownloadStore.swift`, tests |
| playlist-transfer | nieuw Core `PlaylistTransfer.swift`, `LibraryView.swift` (alleen playlists-sectie), tests |
| sb-privacy-hash | `SponsorBlockService.swift` (Core), `SponsorBlockSettingsSection.swift` (alleen indien toggle nodig blijkt), tests |
| tos-cast-url | `TOSPlayerViewModel.swift` + `TOSPlayerViewModel+Navigation.swift` (alleen URL-bloottelling), `TOSPlayerView.swift` (alleen cast-knop-hunk), tests |
| docs-qa-v4 | `docs/how-to/device-smoke-checklist.md`, nieuw `docs/how-to/install-altstore.md`, `TUFEIN-RELEASE-NOTES.md`, `README.md`, bestaande UITest-bestanden (append) |

**Verboden:** `project.pbxproj` (behalve integrator-bump), entitlements wijzigen, App Group aanzetten, catalogus (i18n centraal), `AppSettings.swift` (geen agent deze golf), `xcodebuild` tijdens parallel werk (altstore-ipa uitgezonderd voor zijn buildbewijs), vaste sleeps, endpoints/sp-params verzinnen, nep-knoppen.

## 4. Integratie & release

1. Cherry-pick per agent (ipa/source/audit eerst beoordelen; menu-hunks minimaal).
2. Integrator: IPA bouwen uit getagde boom → release-asset → source genereren met echte URL/hash → commit. AccessibilityIDs centraal, `just lint-baseline` indien nodig, i18n-agent.
3. Integrator bumpt naar **4.0.0 (build 36)** vóór de poort.
4. Poort: `just ci` + `just build` + `just build-macos` + `just build-tvos` + signed device-build + **IPA-structuurverificatie uit het script**; versiebewijs uit gebouwde app én IPA.
5. **Push main → tag v4.0.0 → zip + IPA → GitHub-release → source.json bijwerken/committen → installatie op Stefan's iPhone.**

## 5. Definition of Done ("no mistakes")

- [x] `TufeinTube-4.0.0.ipa` ongetekend en structureel geverifieerd (Payload/app/PlugIns/Frameworks, versie 4.0.0, bundle-ID behouden), als release-asset live.
- [x] `altstore/source.json` op `main` wijst met correcte sha256/size naar die IPA; installatie-instructies (`install-altstore.md`) dekken AltServer→AltStore→bron→refresh.
- [x] Resign-audit groen (2 PrivacyInfo-gaten gefixt); geen App Group-entitlements.
- [x] WS4 voltooid (stap 4); zoekfilters (wirefix), archief-skip, playlist-transfer, gehashte SB-queries geïmplementeerd uit bewijs; hoofdstuk-embed + TOS-cast eerlijk gedocumenteerde grenzen.
- [x] `just ci` groen (2651/402) + alle builds groen; app toont **4.0.0 (36)**; gepusht; release live; iPhone bijgewerkt via kabel (AltStore-installatie door gebruiker via de gids).

---

## 6. Uitvoeringsstatus V4 (20 december 2026)

Alle tien agents geïntegreerd op `main`. Integratiewerk: centrale AccessibilityIDs (trending/screenshot/submit/download-format/transcript/replay/queue/translate/playlists). i18n loopt; daarna definitieve poort + IPA/release.

| Agent | Resultaat | Commit op main |
|---|---|---|
| altstore-source ⭐ | Generator + source.json-template (schema uit officiële docs/code) | `6b5f215` |
| docs-qa-v4 | Installatiegids + smoke §13 + release-notes/README/XCUI | `f5a0c1a` |
| altstore-audit | Geen resign-blockers; 2 PrivacyInfo-gaten gefixt; integratienotities | `24cba5e` |
| ws4-step4 | AndroidVRStreamSource bedraad — **WS4 compleet** | `9a60cdd` |
| tos-cast-url | Docs-only: geen betrouwbare TOS-stream-URL, knop blijft verborgen (evidentie in code) | `cac8c95` |
| downloads-archive | Archive-skip in playlist/wachtrij; hoofdstuk-embed empirisch geblokkeerd (gedocumenteerd) | `68ec3a9` |
| search-filters | Bestaande filters bleken correct behalve verwisselde medium/long-wirewaarden — gefixt + golden tests | `5dc5407` |
| sb-privacy-hash | Gehashte SB-queries live geverifieerd + geïmplementeerd (fallback op full-ID) | `c2e1b8b` |
| playlist-transfer | M3U/tekst export+import met preview (gast bulk / account per-video) | `be12c41` |
| altstore-ipa ⭐ | Ongetekend IPA-script end-to-end geverifieerd (Payload/PlugIns/GoogleCast, geen handtekening/profiel) | `393f167` |
