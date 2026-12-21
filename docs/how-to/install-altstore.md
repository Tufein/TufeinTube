> status: current (2026-12-20)

# Installing TufeinTube via AltStore

**When to use:** installing or updating TufeinTube on your iPhone/iPad without
Xcode, by sideloading the release IPA through the [AltStore](https://altstore.io)
source. AltStore signs the app with **your own Apple ID** (Personal Team) on
your device — there is no developer signature in the download, and no App
Store or TestFlight step.

This guide covers: prerequisites, installing AltServer on your Mac, installing
the AltStore app from the computer, adding the TufeinTube source, installing
TufeinTube from that source, the 7-day certificate refresh, updates, and
troubleshooting. The on-device acceptance pass for this flow is
[device-smoke-checklist.md](device-smoke-checklist.md) §13a.

## Prerequisites

- A **Mac with AltServer installed and running** ([altstore.io](https://altstore.io)),
  on the **same Wi-Fi network** as the iPhone/iPad (first install of AltStore
  itself uses USB; later installs/refreshes can go over Wi-Fi once Wi-Fi sync
  is paired — see below).
- An iPhone or iPad on iOS/iPadOS 17 or newer, **trusted** by the computer
  (unlock it and tap Trust on the computer prompt), with your Apple ID signed
  in to AltStore on the device.
- The TufeinTube source URL, copied from the release page (see step 4). Do
  not type it from memory: the release page links the exact URL for the
  published source.

## 1. Install AltServer on the Mac

1. Download and open AltServer from [altstore.io](https://altstore.io) and
   move it to Applications as its installer suggests.
2. Launch AltServer; its menu-bar icon should appear. Keep AltServer running
   whenever you install, refresh or update sideloaded apps — AltStore talks
   to AltServer on the Mac to do the signing/install work.
3. Connect the iPhone/iPad to the Mac with a cable once, unlock it, and tap
   **Trust** on the Mac if prompted. For later wireless installs, pair
   Wi-Fi sync once (Finder → your device → “Sync with this [device] over
   Wi-Fi” / the equivalent in your macOS version); after that, AltServer can
   reach a device on the same Wi-Fi without the cable.

## 2. Install the AltStore app from the computer

1. With the device connected (USB for this first step), click the AltServer
   menu-bar icon → **Install AltStore** → choose your device.
2. AltServer asks you to sign in with your Apple ID (including any
   two-factor prompt from Apple) so it can sign AltStore for your device.
   Use your own Apple ID, and only install AltStore from altstore.io.
3. Unlock the phone and launch **AltStore** from the Home Screen. iOS will
   refuse the first launch until the developer profile is trusted (see
   troubleshooting → trust certificate).

## 3. Sign in and trust the developer profile

1. Open AltStore and sign in with the same Apple ID under **Settings**
   (gear icon) in AltStore, if AltStore asks.
2. On the iPhone/iPad: **Settings → General → VPN & Device Management** →
   under “Developer App” tap your Apple ID → **Trust**. Until this is done,
   iOS blocks AltStore (and later TufeinTube) from launching.

## 4. Add the TufeinTube source

The source is a JSON file (conventionally `altstore/source.json`) published
with the release; its raw GitHub URL on `main` is the source URL. Copy the
exact URL from the release page. The release workflow regenerates this file
for every tagged release, so a newly published version appears after
refreshing the source list in AltStore (section 7) — you only add the source
once. In the placeholder format used by the release, it looks like this:

```text
https://raw.githubusercontent.com/Tufein/TufeinTube/main/altstore/source.json
```

1. In AltStore, in the **Browse/Sources** area, tap **+** (add source;
   exact wording varies a little by AltStore version) and paste the copied
   URL.
2. Confirm **Add Source**. TufeinTube should now appear in AltStore under
   that source, with the current release version listed. If the URL returns
   a page-not-found, the source has not been published to `main` yet for
   this release — check the release page again rather than guessing a URL.

## 5. Install TufeinTube from the source

1. In AltStore, open the TufeinTube entry and tap **Get** (or the download/
   install button AltStore shows for the app).
2. AltStore downloads the unsigned IPA from the source, signs it with your
   Apple ID via AltServer on the Mac (the Mac must be on and AltServer
   running, on the same Wi-Fi or USB), and installs it.
3. If the Developer App profile for your Apple ID is not trusted yet, trust
   it as in step 3, then launch TufeinTube from the Home Screen.
4. Verify inside the app (About/Diagnostics, exact place per build) that the
   shown version matches the version the source/release page advertises.
   The bundle ID stays `com.tufein.tube.app`, so installing over an existing
   Xcode/personal build for the same bundle ID updates it in place and keeps
   your app data — deleting the old app first is what discards data.

Note on extensions: the IPA contains the app’s PlugIns (Share/Safari
extensions and the Download widget), which AltStore signs along with the
app. Under Personal Team signing there is no App Group shared container, so
those extensions run on their fallback paths (for example the widget’s
empty/snapshot deep-link state and Share/Siri URL handoff) rather than
sharing data through an App Group.

## 6. The 7-day certificate: refresh explained

A free Personal Team provisioning certificate is valid for **7 days**. When
it expires, iOS no longer launches the app (the icon is still there; tapping
it shows the app is no longer available / the developer is no longer
trusted). Your installed app data is not deleted by expiry — refreshing
re-signs and reinstalls the app over the existing installation, and because
the bundle ID matches, your data is kept. Deleting the expired app **does**
discard its data, so refresh instead of delete-and-reinstall whenever you
can.

- **Automatic refresh:** AltStore can refresh apps in the background while
  the iPhone/iPad and the Mac running AltServer are on the same Wi-Fi (Mac
  on, AltServer running). Check the expiry date AltStore shows for
  TufeinTube under **My Apps**, and do not rely on automatic refresh alone:
  it needs iOS Background App Refresh allowed for AltStore, may not run in
  Low Power Mode, and silently does nothing if the Mac is asleep/off or on
  a different network.
- **Manual refresh:** AltStore → **My Apps** → **Refresh All** (or the
  refresh control on TufeinTube’s row), with the Mac reachable over the same
  Wi-Fi or by USB. A successful refresh re-signs in place; launch the app to
  confirm it opens.
- **After expiry:** if you let the certificate lapse, use Refresh/reinstall
  from AltStore over the existing app (do not delete it first — see above).
  If the profile also needs re-trusting, repeat step 3.

Limits to know: a free Apple ID can have only a small number of sideloaded
apps active at once (AltStore itself counts as one of them), and Apple can
revoke a personal-team certificate early — a refresh/reinstall is the fix
in both cases (for the app limit, remove another sideloaded app you are not
using).

## 7. Updating TufeinTube

1. AltStore compares the source version with the installed version. When
   the source advertises a newer version, TufeinTube shows an update
   affordance in AltStore (badge/button in Browse/My Apps, per AltStore
   version). To check sooner than AltStore’s automatic source check,
   refresh the source list in AltStore first.
2. Tap the update control. AltStore downloads the new unsigned IPA from the
   source’s download URL, re-signs it with your Apple ID via AltServer, and
   installs it **over** the existing app — same bundle ID, so settings,
   history and downloads-index data are kept; do not delete the old app
   first.
3. Launch TufeinTube and confirm the new version in About/Diagnostics.

## Troubleshooting

- **“App is no longer available” / untrusted developer:** the certificate
  expired, or the Developer App profile was never trusted. Trust it under
  Settings → General → VPN & Device Management → your Apple ID, then
  refresh in AltStore → My Apps (section 6) instead of deleting the app.
- **Background refresh “not available” / automatic refresh never fires:**
  AltStore’s background-refresh setting is off, or iOS Background App
  Refresh is off for AltStore, or Low Power Mode is on, or the Mac/AltServer
  is off or on a different Wi-Fi. Turn AltStore background refresh on (in
  AltStore settings), allow Background App Refresh for AltStore in iOS
  Settings, turn Low Power Mode off while expecting a refresh, and keep the
  Mac on the same Wi-Fi with AltServer running. Manual refresh (above)
  always works without these conditions.
- **Install/refresh fails to reach the computer:** AltServer is not running
  on the Mac, the device is on a different network (a VPN on the phone or
  Mac commonly breaks local discovery — turn it off for the install), or
  Wi-Fi sync was never paired. Reconnect by USB and retry; confirm the
  AltServer menu-bar icon is present.
- **No update prompt:** the source has not published a newer version yet,
  or AltStore has not re-checked the source. Refresh the source list in
  AltStore, then compare the version in the source entry with the version
  shown in the app’s About/Diagnostics.
- **Install stops at the app limit:** a free Apple ID allows only a few
  active sideloaded apps (AltStore included). Remove a sideloaded app you
  are not using in AltStore, then install again. (Removing the app in
  AltStore removes its data; TufeinTube’s data is only at risk if you
  remove TufeinTube itself.)
- **Widget/extension looks empty:** expected fallback under Personal Team
  signing without an App Group (see the extensions note in step 5): the
  widget shows its snapshot/deep-link fallback and Share/Siri hand off by
  URL. This is a signing limitation, not a failed install.

## Security note

The IPA in the source is **unsigned**; AltStore signs it locally with
**your** Apple ID on **your** devices via AltServer on your Mac. Your Apple
ID belongs only on your own devices — never share it, and only enter it
into AltServer/AltStore obtained from altstore.io. Anyone else who installs
TufeinTube from the source signs it with *their own* Apple ID on *their*
devices; the published IPA itself carries no developer signature to trust
or revoke.
