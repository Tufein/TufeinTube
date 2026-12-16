# Privacy Policy

Last updated: December 16, 2026

This Privacy Policy describes how **TufeinTube** (the "app"), a personal open-source fork
of SmartTubeIOS, handles information. TufeinTube is not affiliated with, endorsed by, or
sponsored by YouTube, Google LLC, or the upstream SmartTube Android project.

TufeinTube has no developer-operated backend and does not sell, rent, or share personal
information. The app runs on your device and connects directly to the third-party services
described below. This policy explains what is stored on your device, what leaves your
device and to where, and the controls you have.

## Summary

- **Settings, history, and preferences** are stored locally on your device (and optionally
  in your private iCloud key-value store if you enable iCloud sync in a build that has
  iCloud capability configured).
- **Google sign-in** uses the YouTube TV device-code OAuth flow. OAuth tokens and related
  session values are stored in the iOS/macOS Keychain on your device and are sent only to
  Google/YouTube endpoints to authenticate your requests.
- **Analytics and crash reporting are off by default** (`disableAnalytics = true`). When
  disabled, Firebase is never configured and the app makes no Crashlytics/Firebase network
  calls. If you explicitly opt in, crash reports and diagnostic breadcrumbs are sent to
  Firebase Crashlytics (Google).
- **Network requests** go to YouTube/Google (content and sign-in), and—when the related
  features are enabled—to SponsorBlock/DeArrow (`sponsor.ajay.app`) and Return YouTube
  Dislike (`returnyoutubedislikeapi.com`).
- **No sale of personal information**, no advertising SDKs, no cross-app tracking, and no
  developer-operated accounts or servers.

## Data stored on your device

TufeinTube stores the following locally (for example in `UserDefaults`, app container
files, a local disk cache, and the Keychain):

- App settings (playback quality/speed, SponsorBlock and DeArrow preferences, theme,
  interface options, blocked channels/keywords, parental PIN hash if enabled, and the
  analytics opt-in/out flag).
- Local watch history, watch progress, subscriptions/local channel follows, RSS feed
  subscriptions, queue state, and search history.
- Cached API responses, thumbnails, video/manifest metadata, and cached SponsorBlock,
  DeArrow, and Return YouTube Dislike data used for offline/quick display.
- If you sign in: the Google OAuth access token, refresh token, selected Brand Account
  page ID, SAPISID cookie value, and basic account/channel display info in the Keychain
  and local state. Signing out clears this local auth state.
- If you use "Report incorrect segment" on a SponsorBlock segment, the app creates and
  stores a random, non-account-linked `userID` in `UserDefaults` so SponsorBlock can rate
  limit anonymous votes.

If iCloud sync is enabled (`iCloudSyncEnabled`, off by default) and the build has iCloud
capabilities configured, supported stores (settings, subscriptions, RSS feeds, watch
state, queue) may sync through your private iCloud key-value store (`NSUbiquitousKeyValueStore`).
That data is stored in your Apple iCloud account and is governed by Apple's terms; the
TufeinTube developer does not receive it. TufeinTube's default entitlements remove iCloud
capabilities, so sync remains inactive unless you add them in Xcode with your own team.

## Google sign-in and YouTube requests

TufeinTube can sign in to YouTube using Google's OAuth 2.0 device-code flow for the
YouTube TV client. When you sign in:

- The app obtains a device code and tokens directly from
  `oauth2.googleapis.com` and YouTube endpoints. Your Google account credentials are
  entered on Google's verification page (e.g. `youtube.com/activate`) and are not seen by
  TufeinTube.
- The OAuth token and related session values are stored in the device Keychain and sent
  as a Bearer token (plus selected Brand Account `X-Goog-Pageid` header) only to Google's
  YouTube/InnerTube endpoints (`youtubei.googleapis.com`, `www.youtube.com`, Google
  video/thumbnail/CDN domains) to load your subscriptions, history, playlists, feed, and
  streams, and to perform actions you request (like, subscribe, comment, save, etc.).
- Google receives your IP address, device/OS and app request metadata, account identity
  when signed in, and your activity as necessary to serve those requests. Google's own
  Privacy Policy and Terms of Service apply to that processing. TufeinTube does not
  operate or receive a copy of those server-side requests.
- Without signing in, the app still contacts YouTube publicly to browse/search, fetch
  public channel/RSS feeds, and play videos (with no Google account token).

## Third-party community services

These requests are made by your device directly to the service and include your IP
address, user agent, and the video ID / segment UUID involved. They are made only when
the relevant feature is enabled or used:

- **SponsorBlock** (`sponsor.ajay.app`): when SponsorBlock is enabled (enabled by default
  in settings), the app requests skip segments for the current video ID. If you report a
  segment as incorrect, it sends the segment UUID, your locally generated SponsorBlock
  `userID`, and a downvote. See SponsorBlock's privacy policy/terms.
- **DeArrow** (`sponsor.ajay.app/api/branding`): when DeArrow is enabled (off by default),
  the app requests community titles/thumbnail timestamps for the current video ID.
- **Return YouTube Dislike** (`returnyoutubedislikeapi.com`): when Return YouTube Dislike
  is enabled (on by default in settings), the app requests community dislike estimates
  for the current video ID.

You can disable SponsorBlock, DeArrow, and Return YouTube Dislike in the app's Settings.
Disabling a feature stops the corresponding requests for future videos; local caches may
remain until cleared or the app is uninstalled.

## Analytics, crash reporting, and diagnostics (opt-in)

TufeinTube ships with **"Disable Analytics & Crash Reporting" ON by default**
(`disableAnalytics = true`). In that state:

- `FirebaseApp.configure()` is not called and no Crashlytics/Firebase SDK network
  requests are made; Crashlytics logging calls are skipped.
- The "Send Diagnostic Report" button is disabled.

If you explicitly turn analytics/crash reporting on in Settings (requires restart, and a
Firebase project / `GoogleService-Info.plist` configured for the build):

- Firebase Crashlytics (Google) collects crash reports, non-fatal errors, breadcrumb log
  messages from the app's logger, custom diagnostic keys (such as active/intended video
  IDs, titles, stream type, timing, and a random per-session report ID), and device/app
  diagnostic metadata (such as device model, OS version, app version, and installation
  identifier). This information is used solely to diagnose crashes and playback failures.
- The "Send Diagnostic Report" button sends a user-triggered diagnostic event with the
  session report ID and breadcrumb logs.
- Firebase/Google processes this data under Google's privacy policy; TufeinTube's
  developer can view it in the Firebase console but does not sell it or use it for
  advertising or cross-app tracking. Apple's App Privacy details in
  `PrivacyInfo.xcprivacy` mark tracking as false.
- Turning the setting off again stops reporting after restart.

## Data sharing and retention

- TufeinTube does not sell, rent, trade, or share personal information with data brokers
  or advertisers.
- There is no TufeinTube account or developer server, so the developer holds no personal
  data to retain or delete. Data stored on your device is removed when you delete the app
  (Keychain items may require explicit sign-out/uninstall behavior depending on iOS
  Keychain persistence) or clear app data.
- Third-party services (Google/YouTube, SponsorBlock, DeArrow, Return YouTube Dislike,
  and Firebase if opted in) retain data according to their own policies.

## Security

OAuth tokens and session secrets are stored in the system Keychain with
`kSecAttrAccessibleAfterFirstUnlock`. Network requests use HTTPS. No method of
transmission or storage is completely secure; use the app at your own risk and revoke
Google access from your Google Account if you stop using a device.

## Children's privacy

TufeinTube is not directed to children under 13 (or the minimum age required in your
jurisdiction) and the developer does not knowingly collect personal information from
children. Third-party services (YouTube/Google, SponsorBlock, DeArrow, Return YouTube
Dislike) have their own age requirements.

## Links to other websites

The app and repository may link to third-party websites or services (for example
YouTube, GitHub, SponsorBlock, DeArrow, Return YouTube Dislike). Those sites have their
own privacy policies and terms; the developer is not responsible for their practices.

## Changes to this policy

Changes will be posted in this file with an updated "Last updated" date. Continued use
after changes means you accept the updated policy.

## Contact

Questions or requests about this policy can be raised via the project's issue tracker:
<https://github.com/Tufein/TufeinTube/issues>.

## License and source

TufeinTube is licensed under GPL-3.0 (see [`LICENSE`](LICENSE)). The complete
corresponding source is available at <https://github.com/Tufein/TufeinTube> and upstream
at <https://github.com/milika/SmartTubeIOS>. See [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md)
for third-party notices.
