> status: current (2026-12-21)

# On-device smoke checklist (W2 + W3 + W9 pop-up + V2.0 + W13 + W15 + V3.0 + W17 + V4.0 + V5.0 + W18)

**When to use:** after installing a new build on Stefan's iPhone, run this one pass over
everything shipped in W2 and W3 — plus the W9 pop-up swipe-down with Home return
(building on W8) in §2 — before calling
the build good. It complements — never replaces — the unit/UI suites
(`just test-unit`, `just test-smoke`): PiP, AirPlay,
background tasks, live chat and real ad serving cannot be meaningfully checked in the
Simulator (no VP9/AV1 decode, no PiP), so anything marked *on device only* below needs
the physical phone. Background: [TUFEIN-FLUID-ROADMAP.md](../../TUFEIN-FLUID-ROADMAP.md)
(W3 scope and honest leftovers in §5). For a build claiming V2.0, also run §8
below; on older builds mark §8 N-A ("not in this build") rather than failing it.
For a build claiming W13, also run §9 below; on older builds mark §9 N-A
("not in this build") rather than failing it.
For a build claiming W15, also run §10 below; on older builds mark §10 N-A
("not in this build") rather than failing it.
For a build claiming V3.0, also run §11 below; on older builds mark §11 N-A
("not in this build") rather than failing it. Inside §11, cast (§11a) and
comment-pin/playlist-privacy (§11h) carry their own honest N-A conditions —
read those before judging an absence there.
For a build claiming W17, also run §12 below; on older builds mark §12 N-A
("not in this build") rather than failing it. Inside §12, comment-translate
(§12d) and livechat-replay (§12e) carry their own honest N-A conditions —
either may legitimately stop at its documented boundary on this build —
and WS4 step 3 (§12g) is internal/regression-only: read those before
judging an absence there.
For a build claiming V4.0, also run §13 below; on older builds mark §13 N-A
("not in this build") rather than failing it. Inside §13, cast (§13b) and
chapters (§13f) are conditional on the button/embedding existing on this
build, search filters (§13c) may legitimately stop at a documented
boundary, and WS4 step 4 (§13h) is internal/regression-only — read those
before judging an absence there. §13a follows
[install-altstore.md](install-altstore.md) (AltStore install/refresh/update
cannot be exercised in the Simulator at all).
For a build claiming V5.0, also run §14 below; on older builds mark §14 N-A
("not in this build") rather than failing it. Inside §14, TOS cast (§14a) is
conditional on format-URL resolution qualifying on this build, background
downloads (§14e) may legitimately be partial and are judged only on observable
behaviour after suspension, SponsorBlock mute (§14b) and the library/playback
items (§14g/§14h) carry their own honest N-A wording where a control is absent,
and WS4/regression sanity (§14i) is internal/regression-only — read those
before judging an absence there. The release-CI pipeline itself is not a
device-smoke item: there is nothing to tap on the phone for it, so mark that
leg N-A here ("release CI — covered by the release notes/workflow, not device
smoke") rather than failing the build for it.
For a build claiming W18, also run §15 below; on older builds mark §15 N-A
("not in this build") rather than failing it. Inside §15, the release-workflow
dry-run (§15a) is recorded N-A on device by design (there is nothing to tap on
the phone for it), Shorts mute (§15b), downloads finishing (§15d) and
transcript-language persistence (§15e) are the new user-visible behaviour,
pin/privacy (§15f) and embedded chapters (§15g) are conditional — either may
legitimately stay at its documented boundary on this build, honestly recorded —
and the decompositions (§15h) are internal/regression-only: read those before
judging an absence there.

**How to record:** for every item write Pass / Fail / N-A plus one line of notes (what
you saw, video id, account state). Copy the template at the bottom into the
[Results](#results) section of this file — append a new dated entry, newest last, and
never overwrite older entries. Raw logs/recordings stay on the device; see
[device-logs.md](device-logs.md) for capture. If something fails, note the exact steps,
the video/channel used, and whether you were signed in, signed out, or on Premium.

## Before you start

- [ ] Record: device model, iOS version, app version/build, and source commit
      (`git rev-parse --short HEAD` in the checkout the build came from).
- [ ] Force-quit the app so you start from a cold launch.
- [ ] Note the account state for the whole run (signed-out / free / Premium) and the
      network path (Wi-Fi / cellular, VPN on/off). Premium suppresses ads and can mask
      notification behaviour — record it, don't discover it afterwards.

## 1. Accounts and notifications (W2) — on device only

Multi-account switch:

- [ ] With two accounts signed in (or sign a second one in), switch the active account
      from the account picker; confirm Home/Subscriptions/Library reload for the new
      account and no videos from the previous account linger.
- [ ] Switch back; confirm the first account's feeds return, and playback position /
      "Continue Watching" still belong to the account that produced them.
- Pass when: switching never mixes accounts' feeds, subscriptions, or history.

Channel notifications (BGTask):

- [ ] Enable channel notifications in Settings and allow the notification permission
      when iOS prompts (or via iOS Settings → Notifications for the app if you declined
      earlier — note which path you took).
- [ ] Leave the app in the background / locked for a while (BGTask delivery is
      scheduled by the system, not instant); when a subscribed channel uploads, confirm
      a notification arrives.
- [ ] Tap the notification; confirm it opens the app on the right channel/video and
      does not land on stale or wrong-account content. If no notification arrives
      within a reasonable wait, record "not delivered" honestly instead of retrying
      in a loop — delivery timing is the OS's call.
- Pass when: permission grants cleanly, at least one real notification delivers, and
  the tap-through opens the correct content.

## 2. Playback extras — on device only

Picture-in-picture:

- [ ] Start any video (TOS embed and, if reachable, the AVPlayer fallback), tap the
      PiP button (manual PiP): playback continues in the floating window; play/pause
      and seek from PiP work.
- [ ] Auto PiP: with a video playing, press Home / swipe up without touching PiP;
      playback should continue in PiP if auto-start is on. Return to the app: playback
      resumes inline without duplicate audio. Repeat once with auto-start off if there
      is a setting on this build — the video should simply pause/stop cleanly.
- Pass when: no frozen frame, no double audio, and returning to the app is seamless.

AirPlay:

- [ ] Open the AirPlay route picker in the player (AVPlayer and TOS surfaces both have
      one). Confirm the picker opens without crashing.
- [ ] If an AirPlay receiver is available, route playback to it: audio/video follow,
      scrubbing still works, and disconnecting returns playback to the phone.
      If no receiver is available, mark N-A with "no receiver in range".
- Pass when: the picker opens reliably and routing (where testable) is reversible.

Live chat (open a stream that is currently live):

- [ ] Open a live stream; confirm the chat section loads messages instead of an error
      or an endless spinner.
- [ ] Leave the chat polling for ~a minute: new messages should appear on their own
      (server-suggested interval with backoff), not only after manual refresh.
- [ ] Scroll up into earlier messages, then back down: no duplicated messages and no
      jump-to-bottom fighting with your scroll position.
- [ ] If chat is unavailable for that stream, confirm the graceful "unavailable"
      state shows and the video itself keeps playing.
- Pass when: first load, ongoing polling, and failure state all behave; note the
  stream id used — live-chat shapes are unverified against every stream type.

Custom speed:

- [ ] In the player speed picker, choose a preset (e.g. 1.5×), then enter a custom
      value inside 0.25–3.0 (try a comma decimal like `1,25` if your locale uses one):
      playback speed changes audibly and the chosen value is retained in the picker.
- [ ] Try an out-of-range custom value (e.g. `9`): it should be rejected/clamped
      rather than freezing or speeding playback absurdly. Reset to 1.0× and confirm
      normal speed.
- Pass when: presets and custom values apply immediately and invalid input cannot
  wedge the player.

Pop-up (PiP) swipe-down (W9; builds on W8) — on device only:

Threshold for every step below: a deliberate downward swipe starting on the video
surface (not the scrub bar), released past the W7/W8 threshold (at least 90pt, or a
fast flick at or above 800pt/s). A shorter/slower swipe is step (c), not a failed
pop-up.

- [ ] **(a) TOS video — primary pop-up, Home return, restore, then close:** start a
      normal video (TOS embed) and let it play. Swipe down past the threshold: the
      floating PiP pop-up appears and playback continues in it — no frozen frame and
      no double audio — and the app switches to the **Home tab with the Home feed
      visible** (W9 Home return). Scroll the Home feed while the pop-up keeps
      playing (do not open another video yet — that is step (h)). Tap the pop-up
      (or its restore/fullscreen button if PiP controls are showing): playback
      returns inline in the full player. Swipe down past the
      threshold again to re-open the pop-up, then close it with the pop-up's ✕: per
      existing behaviour playback stops when the pop-up closes (no orphan audio and
      no mini-player still playing).
- [ ] **(b) AVPlayer path — same outcome:** if this build/device reaches the AVPlayer
      player (fallback or manual path — note how you got there, plus video id and
      account state), repeat (a): swipe-down past threshold → floating PiP pop-up →
      tap restores inline → swipe down again → ✕ closes and playback stops. If
      AVPlayer is not reachable on this build, mark N-A with that reason instead of
      forcing a fallback mid-test.
- [ ] **(c) Short swipe springs back:** from the full player, drag down only a short
      distance and release well before the threshold (try 2–3 times, varying speed).
      The player should follow the finger briefly, then spring back inline; playback
      continues uninterrupted, no PiP pop-up or mini-player appears, and **no
      navigation happens** (no Home-tab switch — you stay on the tab/screen you
      started from).
- [ ] **(d) Swipe-down → mini-player → Home → auto-PiP:** swipe down past the
      threshold; where that lands in the mini-player (the fallback path, see f),
      press Home / swipe up to leave the app without pausing: auto-PiP should start
      from the mini-player and playback continues in the floating window. Return to
      the app: playback resumes inline or in the mini-player with no duplicate
      audio. If (a) already entered PiP directly, mark this mini-player transition
      N-A and say so — the floating pop-up alone is not this step.
- [ ] **(e) Shorts — top-zone dismiss + paging sanity:** open the Shorts feed. A
      swipe-down that starts in the top zone (top 12%) dismisses the Shorts player
      instead of paging. Then sanity-check paging: swipe up/down between Shorts 5× in
      each direction — each swipe pages exactly once, the new Short plays, and
      nothing gets stuck, double-pages, or dismisses. Also confirm a swipe-down
      starting below the top zone still pages to the previous Short instead of
      dismissing the player. W9 must not change any of this: Shorts dismiss/paging
      is unchanged and does **not** force a Home-tab switch.
- [ ] **(f) PiP unavailable → mini-player fallback:** on the Simulator (PiP is
      unsupported there), an older OS/device without PiP, or any attempt where PiP
      cannot start: swipe down past the threshold in TOS and (if reachable) AVPlayer
      — the in-app mini-player appears instead, with the same W9 Home return (Home
      tab selected, Home feed visible behind/around the mini-player), playback
      continues in it, and the app does not crash, freeze, or play double audio. On
      the Simulator this
      fallback is the expected Pass, not a failure; on a device, record why PiP was
      unavailable.
- [ ] **(g) Fallback mini-player is draggable:** while the mini-player from (f) (or any
      mini-player) is playing, drag it by its video surface (not its buttons) to a
      different corner/edge: it follows the finger, snaps on release, stays above
      the content, and playback continues; swipe-up still expands it inline.
- [ ] **(h) W9 Home return — pick another video while the pop-up/mini plays:** fresh
      attempt from a playing full-player video: swipe down past the threshold →
      pop-up floats (or fallback mini-player appears) **and** the Home feed is
      visible; scroll the feed while playback continues in the pop-up/mini-player,
      then open another video from Home: the new video's playback takes over
      cleanly — exactly one audio stream, no frozen/orphaned pop-up of the previous
      video. On a separate attempt, closing the pop-up/mini-player with ✕ stops
      playback (per (a)) and leaves the Home tab in place. In landscape fullscreen
      (and iPad watch page, if available) the same Home return applies — note the
      form factor used, or record which form factors you could actually try.
- Logs to check for the whole block: capture device logs (see
  [device-logs.md](device-logs.md)) and filter for the `[pip]` prefix around each
  attempt. TOS success should show `[pip] start()` / `willStartPictureInPicture` /
  `didStartPictureInPicture`, and inline restore should show
  `didStopPictureInPicture` + `restored webView`. A fallback must be explained by a
  `[pip]` line (e.g. no prepared controller, PiP not yet possible, or
  `failedToStartPictureInPicture: <error>`) — copy the exact line(s) into your
  notes; for AVPlayer, record the PiP start/stop or fallback-reason line you saw.
- Pass when: (a)/(b) pop up, land on Home, and restore/close cleanly on device, (c)
  springs back with no navigation, (d) auto-PiPs from the mini-player, (e) Shorts
  dismiss/paging are unaffected (no forced Home switch), (f) falls back to a playing
  mini-player on Home (expected on the Simulator), (g) the mini-player drags/snaps
  without breaking playback, and (h) picking another video from Home while the
  pop-up/mini-player plays takes over cleanly with a single audio stream. Note per
  path: TOS vs AVPlayer vs Simulator, OS version, and any `[pip]` fallback reason.

## 3. Network loss and recovery (W3) — on device only

- [ ] Offline banner: during Home/Search/Library browsing, enable Airplane Mode.
      Confirm the calm offline banner appears (no crash, no spinner forever) and
      already-loaded content stays readable/scrollable.
- [ ] Feed recovery: disable Airplane Mode. Confirm Browse/Search/Library retry
      automatically and repopulate — exactly once per reconnect, not in a retry loop
      (watch for flicker/rapid reloads for ~30 seconds).
- [ ] Player recovery: start a video, enable Airplane Mode mid-playback for
      15–30 seconds, then disable it. Confirm playback either resumes on its own or
      shows a clean recoverable error with a working retry — never a dead player,
      duplicate audio, or an app restart. (This is also run R4 of the PL-11 protocol;
      when you are doing a full PL-11 pass, record it there too.)
- Pass when: offline is visible and calm, feeds recover once network returns, and the
  player always reaches a listenable/watchable state again.

## 4. Adaptive layout (W3)

iPhone (compact width):

- [ ] Confirm the tab bar layout is unchanged and all tabs, the miniplayer, and
      deep links still work after a cold start.
- Pass when: nothing about the phone layout regressed.

iPad (only if an iPad is available — otherwise mark N-A):

- [ ] In regular width, confirm the system sidebar (`sidebarAdaptable`, iOS 18+)
      appears instead of the tab bar; switch tabs from the sidebar, start a video,
      and confirm the miniplayer still collapses/expands correctly in sidebar mode.
- [ ] With a keyboard attached, try ⌘1–⌘4 (tabs) and ⌘F (search).
- Pass when: sidebar navigation, miniplayer, and keyboard shortcuts all work;
  shrinking to compact width returns the iPhone-style tab bar.

## 5. Watch page (W3)

- [ ] Configurable action bar: reorder and hide/show watch actions in Settings,
      play a video, and confirm the action bar reflects the new order/visibility.
      Relaunch the app and confirm the configuration persisted (existing settings
      from older builds must migrate, not reset).
- [ ] VoiceOver spot-check (accessibility wave): with VoiceOver on, swipe through the
      player's icon-only buttons — each should announce a label plus its current
      state (e.g. play/pause, mute, speed), and every target should be comfortably
      tappable with a thumb.
- Pass when: customisation persists across relaunch and player controls are fully
  operable eyes-free.

## 6. Not in this build — W4 only (do not fail the build)

The following are planned for the W4 signature wave and are **not** expected in the
current W2+W3 build; skip them (mark N-A / W4) until W4 lands:

- [ ] **Smart Queue / Radio** (S1) — auto-queue and radio-style playback.
- [ ] **Focus mode / feed controls** (S2) — hiding feed sections per preference.

If either appears in this build already, test it opportunistically and note that;
absence is not a failure.

## 7. PL-11 ad measurement (pointers only)

- [ ] Ads in the TOS embed are **not** judged by this checklist. Follow the dedicated
      protocol in [tos-ad-measurement.md](tos-ad-measurement.md): at least two
      ≥10-minute videos, cold-start runs per account state, screen recording + log
      capture, and classification A/B/C only after the full matrix. A single no-ad
      run in this smoke pass proves nothing.
- [ ] Paste each PL-11 run's recording form into the Results log at the bottom of
      [tos-ad-measurement.md](tos-ad-measurement.md) (append dated entries, newest
      last); keep recordings and full logs local, referenced by path only.
- Pass when: this checklist's §3 player-recovery observations are cross-referenced
  from PL-11 run R4, and PL-11 itself is tracked in its own document.

## 8. V2.0 additions — on device only

Run this section only on a build that claims to include the V2.0 integration. If a
capability below is absent on this build (no Downloads chip, no transcript entry
point, and so on), mark that sub-item N-A with "not in this build" and note where
you looked — absence on an older build is not a failure, but absence on the V2.0
candidate build is. The Shorts PiP block below supersedes the §2e expectation
that a Shorts top-zone swipe-down simply dismisses: on a V2.0 device build the
PiP pop-up is attempted first, with dismiss/mini-player as the fallback.

Downloads (personal build, compile-time gated):

- [ ] Gating first: there is no Downloads settings toggle to switch on.
      `DownloadsView` and the Library Downloads chip are compiled in only under
      `#if ENABLE_DOWNLOADS`, so on an iPhone/iPad V2.0 candidate the Library
      should show a **Downloads** chip (on tvOS its absence is expected). If the
      chip is missing on the phone, record "not compiled in" — do not hunt for a
      setting. Note the app version/build from *Before you start*: the built app
      must show 2.0.0 (27) for this release.
- [ ] Pick a short video you have the rights/permission to test-download (note
      the video id; use your own or freely reusable test content for the smoke
      run where possible). Start the download from the player more-menu
      ("Download to Gallery") or a video card's context menu. Allow the Photos
      permission prompt if iOS shows one (a download saves to Photos and to the
      in-app store). Expected: "Downloading…" while active, then a clean
      completion with the action enabled again — no stuck spinner.
- [ ] Open **Library → Downloads**: the row appears with title, channel,
      duration, file size and download date. Turn Airplane Mode on (optional but
      proves the point) and tap the row: the video plays from the local file.
- [ ] Storage/delete: note the file size shown, swipe the row and confirm the
      Delete alert. Expected: the confirmation copy says the video is removed
      from the device and can be re-downloaded from the player; the row
      disappears and is still gone after relaunching the app (the in-app
      MP4 + manifest record are removed together). If a separate Photos-library
      copy is still visible in Photos, note that separately — it alone is not a
      failure of the in-app delete.
- Logs to check: capture device logs (see [device-logs.md](device-logs.md)) and
  filter for `[download]` (category Download). Success should show a completion
  line (e.g. `download complete bytes=…` / saved-to-Photos) and
  `[download] registered in DownloadStore <videoId>`; a Photos denial should
  name the Settings → Privacy & Security → Photos path. Copy the exact line(s)
  into your notes.
- Pass when: the Downloads chip is present on iOS, a short video downloads and
  plays from Downloads (offline if tested), and swipe-delete persists across
  relaunch.

Shorts PiP pop-up + restore — on device only:

- [ ] Open the Shorts feed and let a Short play full-screen. Swipe down starting
      in the top zone, released past the same threshold as §2 (at least 90pt, or
      a fast flick at or above 800pt/s): a **portrait** PiP pop-up appears first
      and the Short keeps playing in it — no frozen frame, no landscape window,
      no double audio.
- [ ] Restore: tap the pop-up (or its restore/fullscreen button if PiP controls
      are showing): playback returns inline in the full-screen Shorts player.
      Paging up/down to neighbouring Shorts still works exactly once per swipe.
- [ ] Close, on a separate attempt: swipe down into the pop-up again, then close
      it with the pop-up's ✕: playback stops with no orphan audio (record the
      actual behaviour if this build stops differently).
- [ ] Fallback: on the Simulator (PiP unsupported there), on an older OS/device
      without PiP, or any attempt where PiP cannot start, the top-zone swipe-down
      must fall back cleanly — dismiss/mini-player per this build — without
      crashing or freezing, and paging below the top zone must still page instead
      of dismissing (cross-reference §2e).
- Logs to check: filter for `[pip]` (Shorts lines carry a `vmN` tag). Expect
  `swipe-down pop-up attempt started=…`, then `willStart` / `didStart` on
  success and `restore — webview returned inline` on restore; a fallback must be
  explained by a `[pip]` line (e.g. `swipe-down pop-up unavailable … falling back`
  or `failedToStart…`). Copy the exact line(s) into your notes.
- Pass when: the portrait pop-up starts on device, tapping restores the Short
  inline, closing stops cleanly, and any fallback is explained by a `[pip]` log
  line.

Shorts comments (capability-phrased):

- [ ] Open the Shorts feed with a Short playing and tap the comments control
      this build offers on the Shorts overlay (note the icon/label you used). A
      comments **sheet opens** over the Shorts player.
- [ ] Load: the first page of comments loads (author, text, relative time), or
      an honest empty/error state with Retry appears for a comment-less or
      failing load — no endless spinner. Scroll the sheet.
- [ ] Replies: on a comment that has replies, open its replies thread: replies
      load (and more replies load if this build offers that) and the thread can
      be collapsed again.
- [ ] Like: only if this build offers a like control in the Shorts comments
      sheet — tap it and confirm the like state/count toggles (and toggles back
      where supported). If no like control is offered, record "read/replies only
      on this build": that is a Pass for the read capability, not a failure. Do
      not expect posting a new comment from the Shorts sheet unless this build
      offers a composer there; if it does, note the account state used.
- [ ] Dismiss the sheet (✕ or scrim tap): you return to the same Short in the
      feed, paging still works, and nothing has crashed or lost your place.
- Pass when: the sheet opens and dismisses cleanly, comments and replies load,
  the feed/playback is intact afterwards, and liking (where offered) behaves.

Transcript (watch page):

- [ ] Open a video that has captions on the watch page (note the video id,
      player path — TOS or AVPlayer — and caption language). Open the transcript
      entry point this build offers (note where you found it).
- [ ] The sheet shows caption text as timestamped lines and scrolls without
      freezing on a longer video; the current line follows playback if this
      build highlights it.
- [ ] Search: type a word you can see in the transcript. Expected: matching
      lines are found/highlighted (or the sheet jumps to matches, per this
      build); clearing the search restores the full transcript.
- [ ] Tap a timestamped line well ahead of (and then well behind) the current
      position: playback seeks to approximately that moment — note the actual
      position reached, allowing for embed tolerance — and keeps playing.
- [ ] Negative case: on a video without captions (or where the transcript is
      unavailable for that stream), an honest empty/unavailable state shows and
      the video itself keeps playing.
- Logs: no specific marker is prescribed here — if a transcript/timedtext load
  failure line appears in the log while testing a failure above, copy it into
  your notes; the UI result is the primary evidence for this sub-item.
- Pass when: the transcript opens with timestamps, search finds lines, tapping
  a line seeks, and missing captions degrade gracefully.

Voice search:

- [ ] Granted path: open **Search**, tap the microphone button and allow the
      Speech Recognition and Microphone prompts when iOS asks (note which
      prompts you saw). Dictate a short query (e.g. a channel name): interim
      text streams into the search field while listening, and on stop/final
      result the search runs once with that text and shows relevant results.
      Leaving Search must stop the microphone (no stuck "listening" glyph).
- [ ] Denied path: turn Microphone and/or Speech Recognition off for TufeinTube
      in iOS Settings → Privacy & Security, return to Search and tap the mic
      button again. Expected: the "Voice Search Unavailable" alert explains that
      access is off/restricted and points at Settings (or typing instead), the
      microphone is not left running, and typed search still works. Re-enable
      the permissions afterwards if the rest of your run needs them.
- Logs to check: filter by category `VoiceSearch`. Success should show
  `Dictation started (onDevice: …)`, and a failure after dictation started
  should show `Dictation failed: …`. A pure permission denial may show no log
  line at all — the alert above is the primary evidence there. Copy any exact
  line(s) you see into your notes.
- Pass when: dictation fills and runs the search when permitted, and denial
  produces the honest alert with typed search unaffected.

Queue management:

- [ ] Set up a queue of at least 3–4 videos (Play Next / Start Radio / queue
      actions), then play into the middle of it so there are played items before
      the current one. Open **Library → Current Queue → Manage Queue** (the
      manage button on the Current Queue row). Expected: the sheet lists the
      queue in order with the current video marked "Now Playing".
- [ ] Move: use a row's up/down buttons to move an item. Expected: the order
      changes immediately, the end buttons are disabled at the top/bottom, and
      the new order persists after dismissing and reopening the sheet.
- [ ] Remove: swipe-to-remove one non-current item (iOS). Expected: it
      disappears, the count drops by one, and the current video is unaffected.
- [ ] Clear played: tap **Clear Played** and confirm the alert. Expected: only
      the videos before the current one are removed; the current and upcoming
      videos remain, in order. (If nothing from the queue is playing, the button
      should be disabled — note that instead of forcing it.)
- [ ] Shuffle: note the order, tap **Shuffle Queue** (needs at least 2 items).
      Expected: every item is still present exactly once (repeat once if a
      3–4-item shuffle coincidentally looks unchanged) and playback of the
      current video is not interrupted.
- Pass when: move, remove, clear-played and shuffle all persist, the count stays
  correct after dismissing, and the current/upcoming items survive clear-played.

Notification history:

- [ ] Prerequisite: at least one upload notification recorded on this device
      (see §1). If Notification History is empty because nothing was recorded,
      mark N-A with that reason instead of waiting in a loop.
- [ ] Open **Settings → Notification History** (note the section where you found
      it). Expected: recent entries are listed newest-first with title, channel
      and relative time; unread entries are visually marked.
- [ ] Tap an entry: the app opens that exact video — the same result as tapping
      the system notification itself — and the entry is marked read (unread
      mark gone when you return/reopen the list).
- [ ] Remove one entry (swipe or its remove action) and confirm it disappears
      while the others remain. Only after the tap test above, optionally use
      **Clear All** and confirm the empty "No Notification History" state.
- Pass when: recorded notifications are listed, tapping opens the right video
  and marks it read, and removal/clear behave as described.

History export file sanity:

- [ ] Make sure local history is non-empty (watch a video first if needed; note
      the entry count shown in the History tab). Open **Settings → Diagnostics**
      and export as JSON, saving the file via the file exporter.
- [ ] Open the saved JSON outside the app (Files/quick look): it is valid JSON
      with the local-only scope (`local-watch-history-only`), a `count` matching
      the entries, newest first, and per entry at least videoId, title,
      channelTitle, watchedAt and the derived youtube.com/watch URL. It must
      contain no tokens, passwords, cookies or authorization headers, and it
      covers only this device's local history — not server/account history.
- [ ] Export as CSV the same way: a header row plus one row per entry, and
      commas/quotes inside a title do not break the columns (check against an
      entry whose title contains a comma if one is available; otherwise note
      that). With cleared/empty local history the export buttons should be
      disabled/unavailable rather than producing an empty file silently.
- Pass when: both files save cleanly and survive a basic content sanity check
  outside the app.

Takeout import (tiny sample file):

- [ ] Prepare the sample *before* the on-device session: a tiny
      `watch-history.json` in real Google Takeout shape with exactly two
      entries — one video already in this device's local history and one new
      video never watched on this device. Use the field names from a real
      Takeout export rather than inventing a schema, and note both video ids.
- [ ] Find the import action this build offers for watch history in
      Diagnostics/About (note the exact label and place you found it — do not
      confuse it with "Import Settings") and pick the sample file.
- [ ] Expected: the import reports success (a count/message if this build shows
      one) and the History tab gains **exactly one** net new entry — the new
      video appears once, the duplicate is not duplicated — ordered sensibly by
      watch date, and still present after relaunching the app.
- [ ] Optional failure sanity: pick a malformed/wrong-type file instead.
      Expected: an honest import-failed error, the existing history unchanged,
      and no crash.
- Pass when: the tiny sample merges with no duplicates and persists; a bad file
  (if tested) is rejected cleanly.

DeArrow local override (apply/remove):

- [ ] Pick a test video and find the local DeArrow override action this build
      offers on its card/watch page (note the menu/label where you found it). If
      no such action exists on this build, mark N-A ("not in this build") and
      say where you looked — community DeArrow on/off in Settings is a separate
      control and is not this test.
- [ ] Apply: set a custom local title for that one video (and a custom local
      thumbnail only if this build's editor offers one), then save/apply.
      Expected: that video now shows the custom title on the card/watch surface
      where you applied it, and other videos are unchanged.
- [ ] Persistence: navigate away and back (and relaunch if time permits): the
      override is still applied to that video id only.
- [ ] Remove: use the remove/clear local override action for the same video.
      Expected: the original (or community DeArrow, per the Settings state)
      title returns, other videos are still unchanged, and the removal persists
      after relaunch. The override is local to this device — nothing should
      claim it was published anywhere.
- Pass when: apply and remove both work, stick across relaunch, and affect only
  the one video.

Translated captions:

- [ ] Pick a video whose caption tracks offer translations (note the video id)
      and reach a player surface with this build's own caption picker; record
      the player path (AVPlayer vs TOS embed — TOS native caption menus are
      YouTube's own and are not this test).
- [ ] Open the caption picker and choose a **translated track** in a different
      language from the original (e.g. original English → a Dutch/German
      variant, listed via timedtext `tlang`). Expected: the translated track
      shows as selected, captions render in the chosen language (spot-check
      that the lines differ in meaning from the original where you can judge),
      and playback continues uninterrupted.
- [ ] Switch to another translated track, then back to the original track, then
      Off: the selection changes each time, Off removes the captions, and the
      choice is still shown selected when you reopen the picker in the same
      viewing session.
- [ ] If the first video offers no translated variants, that alone is not a
      failure — try a second captioned video before marking N-A, and record the
      ids tried.
- Logs: if a selected translated track shows no captions, copy any
  caption/timedtext error line from the log into your notes; the on-screen
  result is the primary evidence for this sub-item.
- Pass when: a translated track can be picked, renders in that language, and
  switching back/off behaves as described.

## 9. W13/W14 additions — Video Fit (no-crop, full-bleed) + service no-data — on device only

Run this section only on a build that claims to include W13/W14. If a capability
below is absent on this build (no Video Fit toggle, no Video Fit stats row, and
so on), mark that sub-item N-A with "not in this build" and note where you
looked — absence on an older build is not a failure, but absence on the W13/W14
candidate build is.

Video Fit — TOS embed (portrait + landscape):

- [ ] **(a) TOS Video Fit — whole video always visible, Full-bleed landscape,
      mode persists:** open a 16:9 video in portrait (phone upright, not
      landscape fullscreen; note the video id). On a build/install where Video
      Fit has never been toggled, the default mode is **Fit**: the video is
      letterboxed (black bars where needed) with the whole frame visible. If
      this install was already toggled to Fill in an earlier test, set **Fit**
      first and note that — the untouched-default check only applies before any
      toggle (or on a fresh install). Toggle **Fill** in the player menu (the
      player's more-menu; note the exact label/place where you found it).
      Expected: the video stays the same fully-visible size (aspect preserved,
      nothing cropped) and the letterbox area fills with a blurred thumbnail
      backdrop instead of black bars. Toggle back to **Fit** in the same menu:
      the black bars return, the full frame remains visible, and playback
      continues uninterrupted. Persistence: set **Fill** again, force-quit and
      relaunch the app, then open a 16:9 video — it should still be in Fill
      without re-toggling. Finally set Fit again for the rest of the run and
      note the final mode you left. Where this build offers a Video Fit picker
      in Player settings, it should show the same mode as the player menu after
      toggling.
- [ ] **(a2) TOS landscape full-bleed + no cut-off:** rotate a playing video to
      landscape fullscreen (in both Fit and Fill, or at least the mode you use).
      Expected: the player/video surface covers the full physical screen edge-
      to-edge — no black safe-area strips at the left/right notch side or the
      bottom home-indicator edge — and the **entire video frame, including
      bottom subtitles/credits, is visible** (never cut off at the bottom or
      cropped at the sides). In Fill, the area around the video shows the
      blurred backdrop all the way to the screen edges; in Fit the bars are
      black. Rotate back to portrait: the watch page returns normally and
      playback continues. This is the regression the W14 fix addresses — note
      explicit Pass/Fail with a video id that has bottom subtitles if possible.
- Pass when: default/current Fit letterboxes, Fill fills the surrounding area
  with a blurred backdrop while keeping the whole frame visible (aspect
  preserved, no crop), toggling back restores the letterbox, the chosen mode
  survives a force-quit/relaunch, and landscape fullscreen shows the entire
  video with subtitles visible and no safe-area black strips.

Video Fit — AVPlayer path:

- [ ] **(b) AVPlayer Video Fit — same toggle, always no-crop:** if this
      build/device reaches the AVPlayer player (fallback or manual path —
      note how you got there, plus video id and account state), repeat (a)
      on that path: toggle **Fill** in the player menu → the whole video
      frame stays visible at aspect-fit (no sides cropped, no cut-off
      subtitles), toggle back to **Fit** → same full frame, and the mode
      persists across a force-quit/relaunch (set Fill, relaunch, still Fill).
      If AVPlayer is not reachable on this build, mark N-A with that reason
      instead of forcing a fallback mid-test.
- Pass when: the whole video frame stays visible in both modes on the AVPlayer
  path, live toggle/persistence hold, and note the path used or the N-A reason.

Service Health — no-data is not a failure:

- [ ] **(c) SponsorBlock with no segments:** play a video expected to have
      **no SponsorBlock segments** (note the video id; if the first pick
      turns out to have segments, try another video before concluding) and
      let playback/service checks run. Open **Service Health** (in
      Diagnostics — note the exact place/label where you found it).
      Expected: the SponsorBlock row shows a **no-data / healthy** state for
      this video — **not** a failure/error and **not** a 404 error. A 404
      when a video has no segments is normal API behaviour (empty result),
      not an outage.
- [ ] **DeArrow without branding:** play or trigger a check for a video
      **without branding** — no DeArrow entry on file for that video (note
      the video id). Expected: the DeArrow row likewise shows healthy /
      no-data (no branding for this video), **not** a failure and not a
      400/404-style error. An absent entry means "no community branding for
      this video", not "service down". Do not manufacture a 5xx/timeout/DNS
      failure to prove the contrast — genuine outages should still show as
      failures, but inducing one is not required for a Pass here; if you
      happen to observe one during the run, note it separately.
- Pass when: SponsorBlock (no segments) and DeArrow (no branding) both show
  no-data/healthy in Service Health, and neither is reported as a
  failure/404.

Stats overlay — Video Fit row:

- [ ] **(d) Stats overlay shows the current Video Fit:** with playback
      running, open the stats-for-nerds overlay this build offers (note
      where you found it), on the TOS path and, if reachable, the AVPlayer
      path. Expected: a **Video Fit** row shows the current mode (e.g.
      "Video Fit: Fit" or "Video Fit: Fill" — note the exact wording).
      Toggle Fit ↔ Fill in the player menu and re-check the overlay:
      the row must match the new mode without restarting playback or
      switching videos. Note the player path(s) you could test; a path you
      could not reach is N-A with its reason, not a Pass.
- Logs: no specific marker is prescribed here — the on-screen row is the
  primary evidence. If the row is missing or shows the wrong mode, note the
  exact mode set, the mode shown, the player path and the video id.
- Pass when: the Video Fit row exists, matches the current mode before and
  after toggling, on each path tested.

## 10. W15 additions — Pinch-zoom, downloads queue, history/search, Shorts like — on device only

Run this section only on a build that claims to include W15. If a capability
below is absent on this build (no pinch-zoom, no downloads pause, no history
search field, and so on), mark that sub-item N-A with "not in this build" and
note where you looked — absence on an older build is not a failure, but absence
on the W15 candidate build is. Pinch-zoom is opt-in: the default scale is 1.0
in both players, so until the user pinches the W14 behaviour (whole frame
visible, nothing cropped) is unchanged.

Pinch-zoom — TOS embed (portrait + landscape):

- [ ] **(a) TOS pinch-zoom — zoom to 4×, pan, reset cases, swipe-down safety:**
      open a 16:9 video in portrait (note the video id). Default check first:
      the whole frame is visible exactly as in §9 (Fit letterbox, or the Fill
      backdrop if you left it on Fill), with no crop introduced by default.
      Pinch out on the video surface: the image zooms in, up to **4× maximum**
      — pinch further and it must not zoom past 4×, glitch, or crash. While
      zoomed, drag with one finger: the zoomed image pans, and panning stops
      at the edges (the zoomed content never pans past the viewport edges and
      never reveals empty space beyond the image). Pan to each edge and back;
      playback continues throughout. **Double-tap reset:** while zoomed,
      double-tap the surface — the zoom and pan reset to 1.0 and the whole
      frame is visible again. Then run each reset case separately:
      (i) zoom in, then change video (back + pick another video, or up-next) —
      the new video starts at 1.0, whole frame visible;
      (ii) zoom in, then rotate portrait ↔ landscape — after the rotation the
      zoom is reset to 1.0 and the whole frame is visible (in landscape also
      re-check §9a2: edge-to-edge, subtitles fully visible, nothing cut off).
      Landscape from the start: rotate to landscape fullscreen first, then
      pinch to zoom, pan, and double-tap to reset — same 4× cap, same pan
      clamping, same whole-frame reset. **Swipe-down safety while zoomed:**
      zoom in past 1.0, then swipe down past the §2 threshold (at least 90pt,
      or a fast flick at or above 800pt/s) starting on the video surface.
      Expected: swipe-down-to-mini/PiP + Home return (§2) does **not** engage
      while zoomed — the drag pans instead, you stay fullscreen in the same
      video, and playback continues (no mini-player, no pop-up, no tab
      switch). Double-tap to reset to 1.0 and repeat the same swipe-down:
      now §2 behaviour applies again (pop-up/mini + Home return). Try the
      zoomed swipe-down 2–3 times, varying direction, before concluding.
- Pass when: default 1.0 keeps the whole frame visible, pinch zooms to at
  most 4×, one-finger pan works while zoomed and clamps at the edges,
  double-tap resets only-when-zoomed behaviour holds, zoom resets on video
  change and on portrait↔landscape rotation in both orientations, a
  past-threshold swipe-down never engages mini/PiP/Home-return while zoomed
  (and works again after reset), and playback never freezes or crashes.

Pinch-zoom — AVPlayer path:

- [ ] **(b) AVPlayer pinch-zoom + double-tap arbitrage:** if this
      build/device reaches the AVPlayer player (fallback or manual path —
      note how you got there, plus video id and account state), repeat the
      core of (a) on that path: default 1.0 with the whole frame visible,
      pinch zooms to at most 4×, one-finger pan while zoomed clamps at the
      edges, a past-threshold swipe-down does not engage mini/PiP while
      zoomed, and zoom resets on video change. Mini/PiP reset: zoom in, then
      minimize via the back button (after resetting, if swipe-down is what
      you normally use) — the mini-player/PiP entry must show scale 1.0, and
      reopening fullscreen also starts at 1.0. **Double-tap arbitrage
      (explicit):** while zoomed, double-tap must reset the zoom *instead
      of* the existing double-tap actions — no seek jump (playhead does not
      jump forward/back by the usual seek increment) and no aspect toggle;
      only the zoom resets to 1.0. While **not** zoomed, double-tap keeps
      the build's existing behaviour unchanged — note what it did (seek
      and/or aspect toggle) and confirm that still happens at 1.0. If
      AVPlayer is not reachable on this build, mark N-A with that reason
      instead of forcing a fallback mid-test.
- Pass when: pinch/pan/reset match (a) on the AVPlayer path, mini/PiP entry
  is always scale 1.0, double-tap while zoomed resets zoom only (no seek, no
  aspect change), and double-tap while unzoomed behaves exactly as before.

Downloads queue — pause/resume/retry + concurrency:

- [ ] **(c) Downloads pause/resume (Range-restart honesty)/retry/concurrency:**
      prerequisite: Downloads compiled in as in §8 (personal build; only
      download content you have the rights/permission to test with, and note
      the video ids). Find the max-concurrent-downloads setting on this build
      (note the exact label/place; the default on a fresh/reset install is
      **2**, range 1–4 where offered). Concurrency first: with the setting at
      its default 2, start three downloads — at most two should be active at
      once and the third should wait (queued/waiting state, not failed);
      when one finishes or is paused, the waiting download starts next, in
      the order started (FIFO). Set the limit to 1 and confirm only one
      download is active while the rest wait; set it to the maximum offered
      and confirm more downloads run in parallel (note the states you
      actually saw — network-dependent timing is not a failure). Pause/resume:
      pause an active download part-way and note its progress; leave
      Downloads (and relaunch the app once if time permits) — the paused
      state and partial progress must survive. Resume it and watch the
      progress counter immediately: **either** it continues from the paused
      progress (honest HTTP Range resume — only possible when the server
      advertised `Accept-Ranges: bytes` in the initial response) **or** it
      restarts from zero with a visibly fresh status. A restart presented as
      a resume from the partial file (or a progress jump that fakes it) is a
      Fail — the honesty check is the point of this step; record the
      progress before pause, right after resume, and which of the two
      behaviours happened. Retry: retry a paused or failed download —
      expected: its status/progress clears and the download starts again;
      completed downloads are unaffected. Finish with the limit back at the
      default 2 and note the final setting you left.
- Logs to check: filter for `[download]` (category Download) around the
  pause/resume/retry attempts and copy the exact pause/resume/restart
  line(s) into your notes if this build logs them; the on-screen progress
  behaviour above is the primary evidence for the Range-restart honesty
  check.
- Pass when: the concurrency limit is honoured with FIFO waiting, pause
  keeps partial progress/status across navigation and relaunch, resume
  either truly continues (Range) or visibly restarts fresh — never fakes a
  resume — retry restarts a paused/failed download cleanly, and no download
  is lost or duplicated.

History search/filter/bulk-delete:

- [ ] **(d) History search, date filter, bulk delete:** make sure local
      history is non-empty first (watch a few videos if needed; note roughly
      how many entries and a distinctive title word and channel name). Open
      **Library → History** (note where the search field sits on this build).
      Search: type a word from a known title — expected: the list filters to
      matching entries live as you type (or on submit, per this build — note
      which). Clear it, then search by channel name — the same entry must be
      found by channel too. Type nonsense: an honest empty/no-results state,
      no crash, and clearing restores the full list. Date filter: apply each
      filter this build offers (Today / This week / This month / All — note
      the exact labels) — the count should shrink sensibly (Today ⊆ week ⊆
      month ⊆ All) and returning to All restores everything. Per-item delete
      first: remove one entry the existing way and confirm only it disappears.
      Bulk delete filtered: apply a filter/search that matches a subset, then
      delete the filtered results and confirm the confirmation dialog —
      expected: only the filtered subset is removed; entries outside the
      filter remain (clear the filter/search and verify). Finally use
      clear-all/wis-alles with its confirmation: history empties, stays empty
      after relaunch, and the per-item flow is unaffected on whatever entries
      remain if you test it before the clear-all.
- Pass when: title and channel search both find entries, nonsense shows an
  honest empty state, date filters nest sensibly, filtered bulk-delete
  removes only the subset, clear-all empties persistently, and single-item
  delete still works.

Search recents + Incognito:

- [ ] **(e) Search recents, Incognito records nothing, clear:**
      open **Search** with an empty query (note whether a recents section is
      shown and what it contains — on a fresh install it may legitimately be
      empty; say so instead of failing it). Submit a distinctive search the
      real way — type it and press return/search (not per-keystroke
      suggestions). Clear the query back to empty: the submitted term now
      appears in the recents. Submit the same term again — expected: it
      moves to the front with no duplicate entry (recents are capped; the
      cap is 20 — only submit 20+ distinct terms if you have time, and note
      whether you tested the cap or not). Tap a recent: that exact search
      runs. Removal: remove one recent with its per-item action if this build
      offers one, then use clear-all-recents and confirm — expected: the
      list is empty and stays empty after relaunch. **Incognito:** turn
      Incognito mode on (note where you found it), submit a distinctive
      search, turn Incognito off, and clear the query: that term must **not**
      appear in the recents. Afterwards, one normal (non-Incognito) submit
      must still be recorded, proving recording itself still works.
- Pass when: only explicit submits are recorded (once per term, moved to
  front on re-submit, capped at 20), tapping a recent runs it, per-item and
  clear-all removal persist across relaunch, and an Incognito search records
  nothing while normal recording still works afterwards.

Shorts double-tap like (conditional):

- [ ] **(f) Shorts double-tap like — only if the toggle exists on this build:**
      first establish whether this build has the toggle at all: double-tap a
      Short you have not liked and look for a like state change (like
      button/count/heart), noting any like toggle this build offers in the
      Shorts overlay. **If no double-tap-like toggle exists on this build,
      mark N-A with "no double-tap-like toggle on this build"** (a like path
      may be unavailable on this build — that is a documented blocker, not
      something to fake) and still do the play/pause sanity check below.
      If the toggle exists: double-tap an unliked Short — expected: it
      becomes liked (button/count/heart state changes; a heart animation may
      show, but not when Reduce Motion is on — note which you saw), and
      double-tap again unlikes it. Note the account state used: liking needs
      a signed-in account, so a signed-out attempt may honestly no-op or
      prompt — record what actually happened instead of forcing it.
      Play/pause sanity (either branch): single-tap toggles play/pause
      exactly once on the same Short and never likes/unlikes it; page up/down
      between Shorts still pages once per swipe (§2e/§8 unchanged). Note any
      pause delay you observe from double-tap detection — a short, documented
      delay is acceptable, a lost or doubled toggle is not.
- Pass when: either the toggle exists and like/unlike via double-tap works
  with play/pause intact, or its absence is documented as N-A above with
  play/pause and paging sanity still passing.

## 11. V3.0 additions — Cast, subscription transfer, SponsorBlock submission, download metadata/thumbnail, screenshot, trending, WS4 step 2, pin/privacy — on device only

Run this section only on a build that claims to include V3.0. If a capability
below is absent on this build (no cast button, no subscription import entry
point, and so on), mark that sub-item N-A with "not in this build" and note
where you looked — absence on an older build is not a failure, but absence on
the V3.0 candidate build is. Two sub-items are exceptions to that rule and
carry their own honest N-A conditions, stated in place: (a) cast without a
Cast device on the network, and (h) comment-pin/playlist-privacy if those
actions remain blocked on this build. Record the app version/build from
*Before you start* plus the network path for the whole section — cast (a) and
trending (f) in particular cannot be judged without them.

Chromecast casting (conditional — only if present on this build):

- [ ] **(a) Cast to a real Chromecast (if present on this build):** put the
      phone and a Chromecast on the **same Wi-Fi/network** (note the device
      name and network; turn a VPN off for this step if one is on, since VPNs
      commonly break local discovery). Allow the Local Network permission
      prompt if iOS shows one. Open a video on the AVPlayer path (note how
      you reached that path, the video id and the account state; cast uses
      the resolved stream URL, so note whether the TOS path offers cast on
      this build at all). Look for the cast button on the player (note the
      exact place/label where you found it).
      **If present on this build:** tap it with a Cast device in range —
      expected: a device list showing that device by name; select it and
      expected: playback moves to the TV/Chromecast, the phone shows the
      casting state, and play/pause and seek from the phone control the TV
      playback. Stop/return cast from the phone: playback comes back locally
      (or stops cleanly, per this build — record which) with no duplicate
      audio and no orphaned TV session. **Honest N-A conditions:** if no Cast
      device is on the network, or the discovery list is honestly empty, mark
      N-A with "no Chromecast on network" instead of failing it; if there is
      no cast button at all on this build, mark N-A with "cast not present on
      this build" and say where you looked (AVPlayer top bar, TOS top bar) —
      per §11's rule that absence alone is a failure only on a build that
      claims this feature, and the integrator records the shipped/blocked
      status in the release notes. A cast button that is visible but opens
      nothing, or discovers nothing despite a device being in range, is a
      Fail — a fake button is not an N-A.
- Pass when: cast starts, controls and stops cleanly against a real device
  on the same network, **or** the honest N-A condition above is recorded
  with device/network state and the places looked — never a dead button.

Subscription import/export:

- [ ] **(b) Import CSV/OPML/text with preview + export OPML/CSV:** prepare
      the sample files *before* the session: (i) a tiny Takeout-shaped
      `subscriptions.csv` with exactly two channels — one already subscribed
      on this device/account and one new — using real channel ids/handles
      from a real export rather than invented ones; (ii) a tiny OPML file
      with one other new channel; (iii) a plain-text list (one channel id,
      handle or URL per line) with one more new channel. Note every id used
      and whether you are signed in (local vs account subscriptions differ —
      record which surface the imported channels land on). Find the import
      entry point this build offers from **Subscriptions** (note the exact
      label/place — Library → Subs section, and/or a Settings row findable
      by searching "Import"; do not confuse it with the backup-zip restore
      or the §8 Takeout watch-history import). Import the CSV first.
      Expected: a **preview** lists what will be added before anything is
      confirmed — the already-subscribed channel is marked/shown as a
      duplicate rather than silently re-added, and the new channel is
      offered. Cancel one preview attempt before confirming: nothing
      changes. Then confirm: Subscriptions gains **exactly one** net new
      channel, the duplicate is not duplicated, and the result persists
      after relaunch. Repeat with the OPML and the text list the same way
      (preview → confirm → net-new count matches → persists). Honest
      failure reporting: import one malformed/wrong-type file — expected: a
      readable error naming the problem, subscriptions unchanged, no crash;
      any line/entry the build cannot resolve must be reported in the
      preview/result, not silently dropped.
- [ ] **Export:** from Subscriptions, export as **OPML** and as **CSV**
      (note the exact labels/places), saving via the file exporter/share
      sheet. Open both files outside the app: the OPML is well-formed XML
      carrying the channel titles/ids/URLs, the CSV has a header row plus
      one parseable row per channel (commas/quotes in a title do not break
      the columns), and both counts match the subscriptions shown in the
      app. Neither file may contain tokens, cookies or authorization
      headers — only the subscription list itself.
- Pass when: CSV, OPML and text imports each preview first, dedupe
  honestly, land exactly the net-new channels, persist across relaunch and
  report bad files/entries without crashing; and both exports save cleanly
  and survive a content sanity check outside the app.

SponsorBlock submission:

- [ ] **(c) Submit Segment (in/out/category) in both players:** open a video
      you have actually watched and that genuinely contains a segment worth
      marking (note the video id, the segment you intend to mark and the
      account state — never submit test/fake segments merely to probe the
      endpoint). On the **TOS** player, open the more menu and find the
      Submit Segment action this build offers (note the exact label/place).
      Expected: a sheet opens the current position as the provisional start;
      set the **in** point, scrub/play to the segment end and set the **out**
      point, then pick a **category** from what this build offers (note the
      labels). First cancel out of the sheet: playback resumes where it
      left off and nothing was submitted. Validation sanity: try an invalid
      combination this build is able to express (out at or before in, or no
      category chosen) — expected: an honest blocked/validation message and
      no submission, not a silent send. Then, only for the genuine segment,
      submit once. Expected: an honest success confirmation if the
      SponsorBlock API accepts it (record the exact response wording; the
      segment may enter community review rather than appearing instantly —
      do not re-submit in a loop to force visibility).
      Repeat on the **AVPlayer** path if this build/device reaches it (note
      how you got there): open the sheet, set in/out/category, cancel once
      (nothing submitted); a second genuine submission is only needed if
      this path's submit is not already proven by the TOS attempt — if not
      performed, say so rather than claiming it. If AVPlayer is not
      reachable, mark that path N-A with the reason.
- Pass when: the sheet opens in each path tested with in/out setters and a
  category choice, cancel submits nothing, invalid input is blocked
  honestly, a genuine submission (where performed) gets an honest
  success/error answer, and playback is intact afterwards.

Download metadata + Save Thumbnail:

- [ ] **(d) Audio downloads carry metadata/artwork; Save Thumbnail saves to
      Photos:** prerequisite: Downloads compiled in as in §8/§10c, and only
      download content you have the rights/permission to test with (note the
      video ids). Download an **audio-only** version of a short video, then
      inspect the resulting audio file with a *second* player outside the
      app (Files/quick-look, a music player, or whatever this device offers
      — note which player you used): expected: the file itself carries the
      **video title** as its title metadata, the **channel** as
      artist/author metadata, and the **video thumbnail as embedded
      artwork** — not merely a sidecar image or a filename. If the first
      inspecting player shows nothing, try a second one before concluding:
      some players ignore embedded tags, and that alone is not a Fail of the
      embedding — record both players tried either way. **Save Thumbnail:**
      find the Save Thumbnail action this build offers for that download or
      video (note the exact menu/label/place) and tap it, allowing the
      Photos permission prompt if iOS shows one. Expected: the video's
      thumbnail image is saved to **Photos** (open Photos and verify the
      actual image is this video's thumbnail, and note the date shown); a
      denied Photos permission produces an honest message and the download
      itself keeps playing. **Subtitle boundary:** record what this build
      actually does with subtitles in a download — embedded in the file, or
      the separate `.vtt` sidecar as before. A sidecar-only result is the
      documented boundary for this item, not a Fail here, but do not record
      "embedded subtitles" unless a single downloaded file plays with
      subtitles in a player that has no access to any sidecar.
- Pass when: the audio file shows embedded title/channel/artwork in an
  external player, Save Thumbnail lands the real thumbnail in Photos (or an
  honest permission denial), and the subtitle state (embedded vs sidecar) is
  recorded exactly as observed.

Player screenshot:

- [ ] **(e) Screenshot in both players saves the current frame to Photos:**
      **TOS:** open a video and let it play (note the video id and roughly
      where in the video you are). Open the more menu and tap the Screenshot
      action this build offers (note the exact label/place), allowing the
      Photos permission prompt if iOS shows one. Expected: a confirmation if
      this build shows one, playback continues uninterrupted (not paused,
      restarted or dismissed), and **Photos gains a new image that is the
      frame at capture time** — open Photos and verify it is a recognisable
      frame from this video at about that moment, not a black cover, splash
      or unrelated image. **AVPlayer:** if this build/device reaches the
      AVPlayer player (note how you got there, plus video id), repeat the
      same action there: more-menu Screenshot → current frame in Photos →
      playback uninterrupted. If AVPlayer is not reachable, mark that path
      N-A with the reason instead of forcing a fallback mid-test. Denied
      Photos permission (either path): an honest message, playback keeps
      going, and no fake "saved" claim.
- Pass when: each path tested saves a recognisable current frame to Photos
  without interrupting playback, and a permission denial (if tested) is
  honest.

Trending / Explore:

- [ ] **(f) Trending shelf on Home + full trending page:** cold-launch the
      app (note the account state and, if this build shows them, the
      search region/language in effect) and open **Home**. Find the Trending
      shelf this build offers (note its exact title and where it sits in
      the feed). Expected: the shelf shows real video cards (thumbnail,
      title, channel) for currently trending videos — not placeholder
      spinners forever and not a recycled/seeded list presented as trending.
      Tap a shelf card: that exact video opens and plays. Then open the
      full trending page/list this build offers ("see all" from the shelf,
      or the Trending entry point — note which you used): expected: the
      full list loads, scrolling reaches further entries without duplicates
      or a stuck spinner, and going back returns to Home with playback/feed
      state intact (a mini-player continuing is fine). **Honest empty
      case:** if the trending source returns nothing on this network/account
      state, expected is an honest empty/error-with-retry state (or a shelf
      that is simply absent) — a fabricated list, a crash, or an endless
      spinner is a Fail; record the state you actually saw and one retry.
- Pass when: the shelf shows live trending cards that open the right
  videos, the full page (where offered) browses cleanly, and an empty/error
  outcome is honest rather than faked.

WS4 step 2 (internal — no user-visible change expected):

- [ ] **(g) Playback regression only:** this step is an internal
      playback-engine refactor (the WKWebView HLS path delegated to its own
      stream source) with **no new buttons, menus or behaviour** — there is
      nothing new to tap. Run a short regression pass instead: on TOS, play
      a normal video — it reaches ready/playing, the playhead advances,
      pause/resume and seek work, and changing to another video works; if
      this build/device reaches AVPlayer, do the same there (note how you
      got there). Quick swipe-down sanity (§2): a past-threshold swipe-down
      still lands on the mini-player/pop-up fallback with Home return on
      this device, with no frozen frame or double audio. Compare against
      your §2/§8 passes from this same run: any *new* dead player, stuck
      buffering, lost fallback or error banner where those steps passed is
      a Fail for this item — note the video id, player path and steps, and
      copy any `[pip]`/playback error line from the log. Note explicitly:
      "no user-visible change observed" is the expected Pass wording for
      this item; this step cannot be proven beyond regression.
- Pass when: the quick TOS (and AVPlayer, if reached) regression passes,
  swipe-down fallback behaves as in §2, and no user-visible change is
  observed.

Comment pin + playlist privacy (conditional — may remain blocked):

- [ ] **(h) Pin own comment / change own playlist privacy — only if present
      on this build:** test only on content **you own** with a signed-in
      creator/owner account (note the account state; never pin, unpin or
      change privacy on anyone else's content). **Pin:** post or find your
      own comment on a video of yours, open its actions, and look for a pin
      action (note the exact label/place). **Playlist privacy:** open one of
      your own playlists' settings/menu and look for a private/public (or
      equivalent) privacy action (note the exact label/place and the state
      it shows now). **If an action is present on this build:** pin your own
      test comment — expected: the pinned comment is shown in the pinned
      position/badge per this build, survives leaving and reopening the
      comments, and unpinning restores the normal order; then change your
      own test playlist's privacy — expected: the new state is shown in the
      playlist/library UI and persists after a relaunch. **If absent on this
      build:** mark N-A with "pin/privacy not in this build — documented
      blocker" and list exactly where you looked (own-comment actions,
      playlist settings/menu, watch-page playlist sheet) — that is the
      honest outcome while the endpoint shapes remain unverified, and the
      release notes carry the status; absence here is not a Fail of the
      smoke pass on its own. Any visible pin/privacy control that does
      nothing, or silently claims a change that did not persist, *is* a
      Fail.
- Pass when: either both actions work end-to-end on your own content and
  persist, or their absence is recorded N-A above with the places looked
  and no fake controls are shown.

## 12. W17 additions — Download format picker, transcript export, save queue as playlist, conditional translate/replay, AV ambient Fill, WS4 step 3 — on device only

Run this section only on a build that claims to include W17. If a capability
below is absent on this build (no "Download…" entry, no Copy/Export in the
transcript viewer, and so on), mark that sub-item N-A with "not in this build"
and note where you looked — absence on an older build is not a failure, but
absence on the W17 candidate build is. Four exceptions carry their own honest
N-A conditions, stated in place: (d) comment-translate and (e) livechat-replay
may legitimately stop at a documented boundary on this build (the integrator
records the shipped/blocked status in the release notes), (f) needs a
reachable AVPlayer path, and (g) WS4 step 3 is internal with nothing new to
tap. Record the app version/build from *Before you start* plus the account
state for the whole section.

Download format picker ("Download…") — before the download starts:

- [ ] **(a) "Download…" opens the format picker; direct Download is
      unchanged:** prerequisite: Downloads compiled in as in §8 (personal
      build; only download content you have the rights/permission to test
      with — note the video ids). If the §8 Downloads chip is missing on this
      iOS build, mark N-A with "downloads not compiled in" and stop here.
      Find the download menu this build offers for a video (note the exact
      place/label — video-card context menu and/or player more-menu) and look
      for **two** distinct actions: the existing direct **Download** action
      and the new **"Download…"** action (note the exact labels). First the
      regression: tap direct **Download** — expected: **no picker appears**,
      the download starts immediately at the preferred quality (the §8/§10c
      behaviour), and it completes and plays from Library → Downloads as
      before. Then **"Download…"**: expected: the format picker opens
      **before** anything downloads, offering the available video resolutions
      (height/codec/mime from the existing format list; file size only where
      that format's content length is actually known — a missing size where
      the length is unknown is expected, not a failure), an **audio-only**
      option, and the existing subtitle choice where it applies (note the
      exact labels/values offered). Cancel the picker: expected **no download
      starts** — no new progress row in Downloads and the §10c queue is
      unchanged. Then pick a resolution **below** the preferred quality and
      confirm: expected: the download runs through the existing pipeline
      (same queue/pause behaviour as §10c), completes, and plays from
      Downloads at the picked format — note the chosen label and the file
      size shown; it must not silently be the preferred quality again (the
      direct-download size above is only a rough sanity comparison, not a
      byte-exact claim). Finally pick **audio-only** in the picker:
      expected: an audio download completes and plays from Downloads like
      the §11d audio download. If there is no "Download…" entry on this build
      at all, mark N-A with "format picker not in this build" and list where
      you looked (card menu, player more-menu) — on a W17 candidate build
      that absence is a failure of this item, per the rule above.
- Logs to check: filter for `[download]` (category Download) around the
  picker and direct attempts; copy any exact line(s) into your notes if this
  build logs the chosen format — the on-screen picker behaviour above is the
  primary evidence.
- Pass when: direct Download still starts instantly at the preferred quality
  with no picker, "Download…" opens the picker before downloading (cancel
  starts nothing), a picked lower resolution and a picked audio-only format
  each download through the existing pipeline and play from Downloads as
  chosen, and no download is lost or duplicated in the §10c queue.

Transcript copy/export:

- [ ] **(b) Copy Transcript + Export .srt from the transcript viewer:** open
      a video **with captions** on the watch page (note the video id, player
      path — TOS or AVPlayer — and caption language; cross-reference the §8d
      transcript steps) and open the transcript viewer this build offers
      (note where you found the entry point). The sheet shows timestamped
      lines as in §8d. **Copy:** tap the Copy Transcript action this build
      offers (note the exact label/place). Expected: plain text is copied —
      verify outside the app by pasting into Notes or any text field: the
      pasted text carries the caption lines **with their timestamps**, in
      transcript order, and its first/last lines match the sheet.
      **Export:** tap Export .srt (note the exact label) — expected: the
      share sheet opens; use it once to save/share the file, then a second
      time cancel out of it (expected: nothing extra is saved and the
      transcript sheet is still usable). Open the saved `.srt` outside the
      app (Files/quick look or a text editor — note which): expected: valid
      SRT cues — sequential numbering, `HH:MM:SS,mmm --> HH:MM:SS,mmm`
      timestamp pairs, cue text (multi-line cues stay multi-line, entities
      are plain text), timestamps ascending, and a cue count matching the
      transcript lines shown. **Honest empty case:** on a video **without**
      captions (or where the transcript is unavailable), expected: the
      honest empty/unavailable state from §8d and **no Copy/Export actions
      offered** — a copy/export control on an empty transcript is a Fail.
      Search and tap-to-seek (§8d) still work afterwards.
- Pass when: Copy lands timestamped plain text matching the sheet, Export
  .srt saves a valid, ordered SRT matching the transcript, cancelling the
  share sheet saves nothing, and an empty/unavailable transcript offers no
  copy/export actions.

Save queue as playlist:

- [ ] **(c) Save Queue as Playlist keeps the queue order:** set up a queue of
      at least 3 videos (Play Next / Start Radio / queue actions; note the
      video ids in queue order — queue the same video twice only if this
      build's queue actions let you, and say whether your setup queue had a
      duplicate). Open **Library → Current Queue → Manage Queue** as in §8f
      (note the exact place/labels). With the queue non-empty, find **Save
      Queue as Playlist** (note its exact label/place in the sheet) —
      expected: it is present and enabled. Cancel first: tap it, then cancel
      the name prompt this build offers (note the prompt/labels) — expected:
      no playlist is created (the Playlists list is unchanged) and the queue
      itself is untouched. Then save for real with a distinctive test name:
      expected: a new **guest-local** playlist with that name appears in
      Library → Playlists (no account is required for it — note the account
      state you ran this signed in or out under), and opening it shows the
      queued videos in **exactly the queue order** from the sheet, each video
      once (deduplicated on video id if your setup queue contained a
      duplicate). Relaunch the app: the playlist and its order persist, and
      the live queue is unchanged by saving. **Empty-queue case (do last —
      it destroys the setup):** clear/remove every queued video, reopen
      Manage Queue — expected: the honest empty-queue state, and Save Queue
      as Playlist is disabled or absent (record which; either is honest, a
      tappable save on an empty queue is not).
- Pass when: cancelling creates nothing, confirming creates a guest-local
  playlist in the exact queue order (deduplicated on video id), it persists
  across relaunch without disturbing the live queue, and an empty queue
  cannot be saved.

Comment-translate (conditional — only if present on this build):

- [ ] **(d) Translate a comment, restore the original:** find a video with
      comments **in a language different from your device language** (note
      the video id, the comment's language and the account state) and open a
      foreign-language comment's actions, looking for a **Translate** action
      (note the exact label/place — comment menu on the watch page and/or the
      §8 Shorts comments sheet). **If present on this build:** tap Translate
      — expected: the comment's text is replaced by a translation into your
      language (note the exact wording/state shown) while author, time and
      like state stay the comment's own; then restore the original with
      whatever this build offers (show-original action, or toggling Translate
      off — note which) — expected: the original text returns verbatim.
      Failure sanity: with Airplane Mode on, translate another
      foreign-language comment — expected: an honest error (or an honestly
      unchanged comment), never a fake translation presented as real; turn
      networking back on afterwards. **If absent on this build:** mark N-A
      with "comment-translate not in this build — documented blocker" and list
      exactly where you looked (actions of at least two foreign-language
      comments, watch page and Shorts sheet if reachable, account state) —
      that is the honest outcome while the translate token/shape remains
      unverified, the release notes carry the status, and the absence alone
      is not a Fail of this smoke pass. A visible Translate control that does
      nothing, or shows invented text, *is* a Fail.
- Pass when: either Translate shows a real translation, restores the
  original verbatim, and fails honestly offline — or its absence is recorded
  N-A above with the places looked and no fake control is shown.

Livechat replay (conditional — only if present on this build):

- [ ] **(e) Chat replay on a finished stream (VOD):** find a **finished**
      live stream (a VOD) that had live chat (note the video id and, if the
      UI shows it, the original stream date). Open the watch page's livechat
      section (the §2 live-chat surface; note the exact place/label).
      **If this build offers replay here:** expected: the section shows the
      original chat as a **replay from the beginning**, recognisable as
      replay rather than live (note any replay label/indicator and any
      timestamps shown); messages load page by page in order — refreshing /
      loading more fetches the next page without duplicating or skipping
      messages (spot-check the order against any timestamps shown), and
      reaching the end of the replay ends cleanly (record the end state you
      saw; an endless spinner or a crash while paging is a Fail). Playback
      of the VOD itself is unaffected throughout. **If no replay is offered
      on this build:** expected: the existing honest "Chat unavailable"
      state for this VOD while the video plays normally — mark N-A with
      "livechat replay not in this build — documented boundary", note the
      video id tried, and try a second chat VOD before concluding (the first
      VOD may simply have no chat data). That absence alone is not a Fail of
      this smoke pass; the release notes carry the status. **Live unchanged:**
      if a currently-live stream is reachable in this run, cross-reference
      the §2 live-chat result (or do a one-minute §2 spot check) — replay
      work must not change live chat.
- Pass when: either replay loads paged from the beginning in order, ends
  cleanly, and leaves the VOD playing — or its absence is recorded N-A above
  (video ids tried, honest unavailable state, live chat unchanged) with no
  fake replay section shown.

AVPlayer ambient backdrop in Fill:

- [ ] **(f) AVPlayer Fill shows the blurred backdrop; Fit stays black:** if
      this build/device reaches the AVPlayer player (fallback or manual path
      — note how you got there, plus video id and account state), repeat the
      core of §9b on that path with attention to the backdrop: set **Fill**
      (player menu or Player settings) — expected: the whole video frame
      stays visible at aspect-fit (nothing cropped — §9b), and the area
      around the video now shows a **blurred backdrop derived from the
      video** (thumbnail/artwork, blurred edge-to-edge behind the player
      surface — describe what you actually saw). Toggle back to **Fit**
      live, without restarting playback or changing video: expected: black
      bars return and no backdrop remnant/ghosting remains. Toggle Fill
      again: the backdrop returns live. Persistence: leave it on Fill,
      force-quit and relaunch, open a video on the AVPlayer path — still
      Fill with the backdrop, no re-toggling. Note, without failing this
      item for it, what the mini-player/PiP entry shows from Fill if you
      minimize during the test. Quick TOS regression: cross-reference the
      §9a result from this same run (or spot-check TOS Fill/Fit once) — the
      TOS in-page backdrop must be unchanged. If AVPlayer is not reachable
      on this build, mark N-A with that reason instead of forcing a fallback
      mid-test.
- Pass when: AVPlayer Fill keeps the whole frame visible and fills the
  surrounding area with the blurred video backdrop (live toggle both ways,
  no ghosting in Fit, persisted across relaunch), and TOS Fill/Fit are
  unchanged from §9a.

WS4 step 3 (internal — regression only):

- [ ] **(g) Playback still starts via all paths:** this step is an internal
      playback-engine refactor (the BotGuardWV fallback path delegated to
      its own stream source) with **no new buttons, menus or behaviour** —
      there is nothing new to tap. Run a short regression pass proving
      playback still **starts** through every path reachable here, against
      your §2/§8/§9/§11 results from this same run: on TOS, play a normal
      video — it reaches ready/playing, the playhead advances, and
      pause/resume, seek and changing to another video all work; on Shorts,
      play one Short and page once each way; if this build/device reaches
      AVPlayer, do the same there (note how you got there); if a fallback
      attempt occurs during this run (note the video id, path and the steps
      that led there — never force one mid-test), it still reaches a
      listenable/watchable state, or the same honest error as before this
      step with a working retry. Quick swipe-down sanity (§2): a
      past-threshold swipe-down still lands on the mini-player/pop-up
      fallback with Home return on this device, with no frozen frame or
      double audio. Compare against those earlier sections from this same
      run: any *new* dead player, stuck buffering, lost fallback or error
      banner where those steps passed is a Fail for this item — note the
      video id, player path and steps, and copy any `[pip]`/playback error
      line from the log. Note explicitly: "no user-visible change observed"
      is the expected Pass wording for this item; this step cannot be
      proven beyond regression.
- Pass when: playback starts and behaves as before on TOS, Shorts and
  AVPlayer (each path reached, or its N-A reason recorded), the swipe-down
  fallback behaves as in §2, and no user-visible change is observed.

## 13. V4.0 additions — AltStore install/refresh/update, cast on a real Chromecast, conditional search filters, playlist transfer, download archive skip, conditional chapters, SponsorBlock submission regression, WS4 step 4 — on device only

Run this section only on a build that claims to include V4.0. Record the app
version/build from *Before you start*, the install source (Xcode Personal
Team vs AltStore source — §13a only makes sense for the latter), and the
account/network state for the whole section. Conditional items carry their
own honest N-A conditions, stated in place: (b) the TOS cast button and
(f) embedded chapters may legitimately be absent on this build, (c) search
filters may stop at a documented boundary, and (h) WS4 step 4 is internal
with nothing new to tap. Absence on an older build is not a failure;
absence on the V4.0 candidate build is — unless the sub-item states its
own boundary below.

AltStore install from source + refresh + update path:

- [ ] **(a) Install TufeinTube from the AltStore source, refresh its
      certificate, and update over the existing install:** follow
      [install-altstore.md](install-altstore.md) end to end on this device.
      Record: Mac/AltServer state (same Wi-Fi or USB, note which), AltStore
      version if shown, the exact source URL you pasted (copied from the
      release page — the raw `altstore/source.json` URL on `main`), and the
      TufeinTube version AltStore lists for the source. Install TufeinTube
      from that source (expected: AltStore downloads the unsigned IPA,
      signs it with your Apple ID via AltServer, installs it; trust the
      Developer App profile under Settings → General → VPN & Device
      Management if iOS asks). Launch TufeinTube cold (force-quit first):
      expected: the app opens, Home loads, and the version shown in
      About/Diagnostics matches the source/release listing — record both
      strings. **Data-preservation variant (only if this device already had
      TufeinTube installed under the same bundle ID, e.g. an Xcode build):**
      note one observable datum before installing (a history entry, a
      setting, a download row) and confirm it is still there after the
      AltStore install — installing over the same bundle ID updates in
      place; record the datum you checked. **Certificate refresh:** in
      AltStore → My Apps, record the certificate/expiry date shown for
      TufeinTube, then run a manual refresh (Refresh All / the app’s refresh
      control) with the Mac reachable (same Wi-Fi, VPN off, or USB):
      expected: refresh completes and the app still launches afterwards;
      note the new expiry date shown. Do **not** wait out the
      real 7-day expiry for this pass — record “expiry observed via refresh
      only” if you did not let it lapse. Note whether AltStore background
      refresh is on for this install (and, honestly, that automatic refresh
      can only be proven by watching it happen near expiry — its setting
      state is the record here, not a forced wait). **Update path:** refresh
      the source list in AltStore and compare the source version with the
      installed version. If the source advertises a newer version: tap the
      update affordance AltStore shows — expected: it downloads, re-signs
      and installs **over** the existing app, the app relaunches on the new
      version, and your pre-install datum (if you recorded one) is still
      present. If no newer version is published yet, mark the update leg
      N-A with “no newer source version published at smoke time” plus the
      two version strings compared — that is honest, a faked update claim
      is not.
- Pass when: the app installs from the source with your Apple ID, launches
  cold on the advertised version (existing same-bundle-ID data kept where
  checked), a manual certificate refresh completes and the app still
  launches, and the update path either updates over the install cleanly or
  is recorded N-A above with both version strings.

Cast on a real Chromecast (AVPlayer; TOS only if a cast button is present):

- [ ] **(b) Cast to a real Chromecast — AVPlayer necessarily, TOS
      conditionally:** put the phone and a Chromecast on the **same
      Wi-Fi/network** (note the device name and network; turn a VPN off for
      this step, since VPNs commonly break local discovery). Allow the
      Local Network permission prompt if iOS shows one.
      **AVPlayer (cross-reference §11a if you cast successfully there this
      run, else do it here):** open a video on the AVPlayer path (note how
      you reached it, the video id and account state), tap the cast button
      (`player.castButton` in the top bar — note the exact place/label):
      expected: a device list showing that Chromecast by name; select it —
      playback moves to the TV, the phone shows the casting state, and
      play/pause/seek from the phone control the TV playback. Stop/return
      cast from the phone: playback comes back locally (or stops cleanly,
      per this build — record which), no duplicate audio, no orphaned TV
      session. **TOS:** open a video on the TOS player and look for a cast
      button in its top bar (note exactly where you looked). **Only if a
      TOS cast button is present on this build:** tap it and repeat the same
      cast → control → stop cycle against the same Chromecast, recording
      the video id and what stream the TV actually played. **If no TOS cast
      button is present:** mark the TOS leg N-A with “no TOS cast button on
      this build — documented boundary (no directly fetchable stream URL
      exposed)” and say where you looked; a missing TOS button alone is not
      a Fail of this pass (there must be no fake button standing in for
      it), while a visible TOS cast button that opens nothing or discovers
      nothing in range *is* a Fail. **Honest N-A for both paths:** no
      Chromecast on the network / honestly empty discovery list → N-A with
      “no Chromecast on network”, never a pass claim for casting.
- Pass when: AVPlayer casts to the real device and stops cleanly (or the
  honest no-device N-A is recorded), and the TOS leg either casts the same
  way **or** its absence is recorded N-A above with the places looked and
  no dead button shown.

Search filters (conditional — only if present on this build):

- [ ] **(c) Duration / upload-date filters narrow the results:** first
      establish whether this build offers search filters at all: open
      **Search**, submit a distinctive query the real way (type + return;
      note the query), and look for a filter control this build offers
      (note the exact label/place). **If present:** note every filter and
      option offered (duration buckets, upload-date ranges — exact labels
      as shown), then apply each kind separately: a duration filter
      (e.g. “long”) must visibly narrow the list to videos matching it
      (spot-check durations where shown), an upload-date filter must
      narrow to that window (spot-check relative dates where shown); a
      no-match combination must show an honest empty state, not a frozen
      list. Clear/reset the filters: the unfiltered results for the same
      query return. Only combine filters if this build offers combining —
      note what it offered. **If absent on this build:** mark N-A with
      “search filters not in this build — documented boundary” and list
      exactly where you looked (Search with a submitted query, filter
      controls/menus on the results surface, account state) — that is the
      honest outcome while no verified filter form ships, the release
      notes carry the status, and the absence alone is not a Fail of this
      smoke pass. A visible filter control that changes nothing *is* a
      Fail — a fake filter is worse than none.
- Pass when: either each offered filter genuinely narrows (and clearing
  restores) the same query’s results with an honest empty state on
  no-match — or the absence is recorded N-A above with the places looked
  and no inert filter control is shown.

Playlist transfer (M3U/text export + import round-trip):

- [ ] **(d) Export a playlist and re-import the exported file:** prepare
      the source material *before* the session: a playlist with at least
      three known videos in a known order (note the video ids and the
      surface — guest-local playlist and/or account playlist; record which
      you used and the account state). Find the transfer entry points this
      build offers for that playlist (note the exact labels/places — e.g.
      an export action on the playlist/Library surface and an import
      action in the Playlists section). **Export as M3U** (note the exact
      label): save via the share sheet/file exporter, then open the file
      outside the app: expected: a valid M3U text file — `#EXTM3U` header
      plus one entry per video, in playlist order, each entry carrying
      that video’s URL (and title metadata where this build writes it;
      record exactly what a typical entry line looks like). **Export as
      text URL list** likewise: one video URL per line, same count and
      order, nothing else (no tokens/cookies/headers in either file).
      **Round-trip:** import one of the exported files back through this
      build’s import action (note its label/place; pick the file, confirm
      any preview this build shows): expected — the imported playlist/list
      contains **exactly** the exported videos, each once, in the exported
      order (compare against your prepared ids; a re-imported copy with a
      build-chosen name is fine — note the name). Importing the same file
      a second time, if the build lets you, must not silently corrupt the
      first import — record what it did (duplicate playlist vs honest
      dedupe message). **Honest failure:** import a malformed/wrong-type
      file: expected a readable error, existing playlists unchanged, no
      crash, and unresolvable lines reported rather than silently dropped
      where the build parses line-by-line. **If no transfer entry points
      exist on this build:** mark N-A with “playlist transfer not in this
      build” and list where you looked (playlist actions/menu, Library →
      Playlists, account state) — the integrator records the
      shipped/blocked status; on a build claiming this feature that
      absence is a failure of this item.
- Pass when: both exports save cleanly and open outside the app with the
  right count/order, a re-import of an exported file lands exactly the
  same videos in the same order, malformed input fails honestly without
  touching existing playlists, and neither file contains credentials.

Download archive — skip already-downloaded in playlist downloads:

- [ ] **(e) Playlist/queue download skips videos already in the archive:**
      prerequisite: Downloads compiled in as in §8 (personal build; only
      download content you have the rights/permission to test with — note
      the video ids). Pick a playlist (or queue source this build offers
      for bulk download; note which) containing at least three downloadable
      videos. Download two of them individually first (or run the bulk
      download once and note the state), confirming both rows are present
      in **Library → Downloads**. Then run the playlist/queue bulk download
      for the whole source. Expected: the two already-downloaded videos are
      **skipped** — no duplicate rows appear for them in Downloads (count
      grows only by the not-yet-downloaded videos), the remaining video(s)
      download and play from Downloads, and the progress/status the build
      shows distinguishes “skipped (already downloaded)” from “downloaded”
      if it reports per-item states (record the exact wording/states you
      saw; an honest generic completion with the correct final count is
      acceptable, a duplicate row is not). Logs: filter for `[download]`
      around the bulk run and copy any skip/already-downloaded line into
      your notes if this build logs one. **If this build has no archive
      skip:** record exactly what happened instead (e.g. duplicate rows
      created) — on a build claiming this feature that observation is a
      Fail for this item; if the feature did not ship, the release notes
      carry that boundary and the duplicates are the evidence. Finish by
      deleting any duplicate test rows you created so the archive is left
      as you found it, and note that you did.
- Pass when: re-running a playlist/queue download creates no duplicate
  rows for already-downloaded videos (only genuinely new videos are
  added and play), with the skip behaviour (wording/log line if any)
  recorded — or the duplicate-creating behaviour is recorded exactly as
  this item’s failure evidence.

Downloaded chapters in Files / third-party players (conditional):

- [ ] **(f) Chapters visible in the downloaded file where supported:**
      prerequisite: Downloads compiled in as in §8, and a downloadable
      video **known to have chapters** (note the video id and the chapter
      titles/times as the watch page shows them). Download it (note the
      format you picked if §12a’s picker was used). Locate the downloaded
      file and open it **outside the app**: Files quick-look first, then a
      third-party player that supports embedded chapters if one is
      available on this device (note the exact player(s) used). Expected,
      **only where the container/player support embedded chapters:**
      chapter markers/titles appear in that player and seeking to a chapter
      lands at the right moment. **Honest boundary case:** if neither
      player shows chapters, try the second player before concluding;
      then record “no embedded chapters observed in <players> — documented
      boundary” and what the file does carry instead (title/metadata as in
      §11d, sidecar subtitles or none). A player ignoring chapters alone
      is not a Fail of embedding — but do not record “chapters embedded”
      unless a single downloaded file, opened in a player with no access
      to any sidecar, actually shows chapter navigation. If this build
      does not embed chapters at all, that absence (with both players
      named) is the expected N-A/pass wording for this item, matching the
      §11d subtitle-boundary precedent.
- Pass when: either the downloaded file shows working chapters in a
  supporting external player — or the absence is recorded exactly as
  above (players tried, file opened standalone) with no embedded-chapters
  claim made anywhere it was not observed.

SponsorBlock submission regression + Service Health (privacy-hash change is internal):

- [ ] **(g) Submit Segment still works; Service Health stays sane:** this
      item is a **regression** pass over §11c/§9c for any internal
      SponsorBlock query change on this build (e.g. hashed segment
      queries) — that change has no new button or setting to tap, so
      nothing new is looked for; what must still work is submitting and
      skipping. **Submission (abbreviated §11c):** open a video you have
      actually watched that genuinely contains a segment worth marking
      (note the video id and segment; never submit test/fake segments).
      In the player more menu’s Submit Segment sheet (TOS and, if this
      build/device reaches it, AVPlayer — note paths tried), set in/out/
      category, **cancel once** (expected: playback resumes, nothing
      submitted), then submit the one genuine segment once and record the
      exact success/error wording (a segment entering community review
      rather than appearing instantly is normal — do not re-submit in a
      loop). **Skip still honoured:** play a *different* video with a
      known SponsorBlock segment and confirm the segment is skipped/
      toasted per your SponsorBlock settings exactly as in §11/§9
      behaviour (note the video id, category and what happened) — this is
      the observable proof that segment lookup still answers after any
      query-shape change. **Service Health:** open **Service Health** in
      Diagnostics (note the place/label): expected: SponsorBlock shows a
      healthy/no-data state for segment-less videos — **not** a
      failure/404 (cross-reference §9c) — and no row reports a false
      failure for an ordinary successful lookup this run; record the exact
      SponsorBlock (and DeArrow, if shown on the same screen) status
      wording. Genuine 5xx/timeout/DNS failures must still surface as
      failures if one happens to occur — note it separately, do not
      induce one.
- Pass when: cancel submits nothing, one genuine submission (where
  performed) gets an honest answer, a known segment still skips/toasts
  per settings, and Service Health shows sane healthy/no-data wording
  with no false SponsorBlock failure.

WS4 step 4 (internal — regression only):

- [ ] **(h) Playback still starts via all paths:** this step is an internal
      playback-engine refactor (the last fallback path’s stream source
      extracted, delegating where the previous code ran inline) with
      **no new buttons, menus or behaviour** — there is nothing new to tap.
      Run a short regression pass proving playback still **starts** through
      every path reachable here, against your §2/§8/§9/§11/§12 results from
      this same run: on TOS, play a normal video — it reaches
      ready/playing, the playhead advances, and pause/resume, seek and
      changing to another video all work; on Shorts, play one Short and
      page once each way; if this build/device reaches AVPlayer, do the
      same there (note how you got there); if a fallback attempt occurs
      during this run (note the video id, path and the steps that led
      there — never force one mid-test), it still reaches a
      listenable/watchable state, or the same honest error as before this
      step with a working retry. Quick swipe-down sanity (§2): a
      past-threshold swipe-down still lands on the mini-player/pop-up
      fallback with Home return on this device, with no frozen frame or
      double audio. Compare against those earlier sections from this same
      run: any *new* dead player, stuck buffering, lost fallback or error
      banner where those steps passed is a Fail for this item — note the
      video id, player path and steps, and copy any `[pip]`/playback error
      line from the log. Note explicitly: "no user-visible change observed"
      is the expected Pass wording for this item; this step cannot be
      proven beyond regression.
- Pass when: playback starts and behaves as before on TOS, Shorts and
  AVPlayer (each path reached, or its N-A reason recorded), the swipe-down
  fallback behaves as in §2, and no user-visible change is observed.

## 14. V5.0 additions — TOS cast (conditional), SponsorBlock mute, format sizes + parallel playlist downloads, transcript language, background downloads, new locales, library polish, playback intelligence, regression sanity — on device only

Run this section only on a build that claims to include V5.0. Record the app
version/build from *Before you start*, the account state and the network path
(Wi-Fi/cellular, VPN on/off) for the whole section. Conditional items carry
their own honest N-A conditions, stated in place: (a) the TOS cast button
appears only if format-URL resolution qualifies on this build, (e) background
downloads may be partial and are judged on what is observable after
suspension, (b)/(d)/(g)/(h) each leg may record an honest N-A where its
control is absent on this build, and (i) is internal/regression-only. Absence
on an older build is not a failure; absence on the V5.0 candidate build is —
unless the sub-item states its own boundary below.

TOS cast (conditional — only if URL resolution qualifies on this build):

- [ ] **(a) TOS cast button — shown only when a resolved URL qualifies:**
      put the phone and a Chromecast on the **same Wi-Fi/network** (note the
      device name and network; turn a VPN off for this step, since VPNs
      commonly break local discovery). Allow the Local Network permission
      prompt if iOS shows one. Open a normal video on the **TOS** player
      (note the video id and account state) and look for a cast button in
      its controls/top bar (note exactly where you looked — this build may
      place it differently from the AVPlayer `player.castButton`).
      **Only if a TOS cast button is present on this build:** tap it with a
      Cast device in range — expected: a device list showing that device by
      name; select it and expected: playback moves to the TV playing the
      URL this build resolved for the current video (note what actually
      played), the phone shows the casting state, and play/pause/seek from
      the phone control the TV playback. Stop/return cast from the phone:
      playback comes back locally (or stops cleanly, per this build —
      record which), with no duplicate audio and no orphaned TV session.
      **If no TOS cast button is present:** mark N-A with “no TOS cast
      button on this build — format-URL resolution did not qualify /
      documented boundary” and say where you looked; a missing button alone
      is not a Fail of this pass (there must be no fake/dead button standing
      in for it), while a visible button that opens nothing, discovers
      nothing in range, or claims to cast without a resolvable URL *is* a
      Fail. **Honest N-A for the session itself:** no Chromecast on the
      network → N-A with “no Chromecast on network”, never a pass claim for
      casting. The AVPlayer cast leg is unchanged — cross-reference §13b if
      you did it this run rather than repeating the whole cycle here.
- Pass when: the TOS leg either casts a resolved URL to the real device and
  stops cleanly — or its absence is recorded N-A above with the places
  looked and no dead button shown — and no fake cast claim is made anywhere
  resolution did not qualify.

SponsorBlock mute action (per category; volume restored in every exit path):

- [ ] **(b) Mute silences a segment and always restores the volume:** open
      **Settings → SponsorBlock** (note the exact section/labels) and find
      the per-category action control this build offers (skip/toast/nothing
      rows, plus the new **Mute** action where present — note the exact
      wording/place). **If no Mute action exists on this build:** mark N-A
      with “SponsorBlock mute action not in this build” and list where you
      looked (per-category rows for at least two categories) — that is the
      honest outcome if this sibling did not land a mute row here, and a
      visible mute control that does nothing *is* a Fail. **If present:**
      set one category you have a known segment for to **Mute** (note the
      category and the video id) and leave a second category at its previous
      action. Play that video on the **TOS** player (and repeat the core
      check on AVPlayer if this build/device reaches it — note how you got
      there, or mark that path N-A with its reason). Expected during the
      segment: the video keeps playing visually, the segment is **not**
      seek-skipped past, and the audio is **audibly muted** (volume 0 — the
      deliberate audible check is the point; note that you heard silence,
      not merely a toast). Expected at every exit from the segment: the
      volume returns to what it was before the segment. Exercise each exit
      separately and record the outcome per exit: (i) letting the segment
      end naturally; (ii) seeking forward out of the segment while muted;
      (iii) seeking back into/before the segment while muted; (iv) pausing
      inside the segment, then resuming; (v) the video ending (or closing
      the player / switching video) while muted — the next video must start
      at normal audible volume, never stuck muted. Finally set the category
      back to its previous action and confirm that action (skip/toast)
      behaves as in §11c/§13g again.
- Pass when: Mute is offered per category, audio is audibly silent only
  during the muted segment on the path(s) tested, and the pre-segment volume
  is restored on natural end, seek out, seek back, pause/resume and
  video-end/switch — or the absence is recorded N-A above with no inert
  mute control shown.

Download format sizes + parallel playlist downloads:

- [ ] **(c) Sizes shown where the parser delivers them; playlist downloads
      run in parallel within the concurrency setting:** prerequisite:
      Downloads compiled in as in §8 (personal build; only download content
      you have the rights/permission to test with — note the video ids).
      **Sizes:** open the **"Download…"** format picker as in §12a (note the
      labels offered). Expected: a format row shows its **file size where
      that format’s content length is actually known** (note one format
      with a size and the exact wording, e.g. MB/GB); a format with no known
      length may honestly show no size — a missing size there is expected,
      an invented/guessed size is a Fail. Download one picked format with a
      shown size and compare against the size recorded for the completed
      row in **Library → Downloads** (note both — allow for container/
      rounding differences; a wildly different magnitude is worth noting,
      byte-exactness is not the claim). **Parallel playlist:** pick a
      playlist with at least three not-yet-downloaded videos (note the
      playlist and ids; including one already-downloaded video is fine and
      should still be archive-skipped per §13e — no duplicate row), confirm
      the max-concurrent-downloads setting from §10c (note label/value;
      default 2 where offered), then start the playlist bulk download.
      Expected: up to that many downloads progress **at the same time**
      (two progress rows advancing together at the default 2), the rest
      wait queued rather than failed; when one finishes or is paused, the
      next waiting download starts. If the build instead downloads strictly
      one-by-one despite a concurrency setting above 1, record the exact
      states you saw — parallelism within the setting is the claim of this
      item. Finish the run (or pause/cancel cleanly) and confirm every
      completed video plays from Downloads.
- Logs to check: filter for `[download]` around the picker and the bulk run;
  copy any exact size/parallel/skip line(s) into your notes if this build
  logs them — the on-screen sizes and simultaneous progress are the primary
  evidence.
- Pass when: sizes appear exactly where a content length was delivered (and
  are absent, not invented, where it was not), a sized format downloads at
  roughly the shown size, playlist downloads progress in parallel within
  the concurrency setting with the remainder queued (archive skip intact),
  and no download is lost or duplicated.

Transcript language switch:

- [ ] **(d) Transcript follows the chosen language (incl. auto-translation):**
      open a video **with captions in more than one language/track** on the
      watch page (note the video id, player path — TOS or AVPlayer — and the
      tracks/languages this build offers; try a second captioned video
      before concluding if the first offers only one language). Open the
      transcript viewer as in §8d (note the entry point) and find the
      **transcript language picker** this build offers (note the exact
      label/place and the options shown — original track, other tracks,
      and any auto-translated `tlang` options). Switch away from the
      original/default language to a different one (e.g. English → Dutch).
      Expected: the transcript lines re-render in the chosen language
      (spot-check that meaning follows the original lines where you can
      judge), timestamps stay aligned with the same moments, and §8d/§12b
      behaviour (search, tap-to-seek, copy/export where offered) still
      works in the switched language. Switch to a second language, then
      back to the original: each switch takes effect without reopening the
      video. **Preference:** if this build offers a preferred transcript
      language in Settings (note the label/place), set it to the non-original
      language, reopen the transcript on this or another captioned video:
      expected: that language/track is selected where the video offers it;
      where a video does not offer the preferred language, an honest
      fallback to an offered track (record which) — the original caption
      events remain the source, never invented lines. **If no language
      picker/preference exists on this build:** mark N-A with “transcript
      language picker not in this build”, list the video ids tried and where
      you looked (transcript sheet, player caption menu, Settings search) —
      §8d/§12b behaviour itself is unchanged and cross-referenced, not
      re-failed here by this item alone (on a build claiming this feature,
      however, a missing picker is this item’s failure evidence).
- Pass when: switching the transcript language (incl. an auto-translated
  track where offered) re-renders the same timed lines in that language
  with search/seek intact and switching back restores the original — or
  the honest N-A above is recorded with the videos/places tried.

Background download continuation (observable behaviour only):

- [ ] **(e) Downloads still advance (or cleanly resume) after suspension:**
      prerequisite: Downloads compiled in as in §8, and a download large
      enough to still be running after you leave the app (note the video
      id, format/size if §14c showed one, and the progress shown when you
      leave). Start the download, confirm it is actively progressing in
      **Library → Downloads**, then **lock the phone / press Home and switch
      to another app** for a while (note roughly how long you were away and
      whether the device locked). Return and reopen Downloads. Expected
      observable behaviour, in order of strength: **either** progress
      advanced while you were away or the download completed in the
      background (reopening shows the advanced progress / completed row,
      and it plays), **or** — the documented partial boundary — the
      download cleanly kept its paused/partial state and resumes per §10c
      honesty on return (true Range continue only where the server
      advertised it, otherwise a visibly fresh restart, never a faked
      resume). Record exactly which behaviour you observed, with the
      before/after progress values. Do not claim “continued in background”
      from a download that merely finished quickly while the app was still
      foregrounded — if you cannot separate the two timings, say so and
      record the timings honestly. Also confirm the §10c queue state
      (concurrency/pause/retry) survives the suspension intact and no row is
      lost or duplicated afterwards. **If this build makes no background
      progress and suspension loses/restarts the download without the §10c
      honesty above:** record the exact observed boundary — on a build
      claiming full background downloads that is a Fail for this item; where
      the release notes document a partial boundary, an exact-boundary
      record (advanced vs resumed vs restarted, with timings) is the honest
      N-A/pass wording for that leg instead of a blanket claim either way.
- Logs to check: filter for `[download]` around suspension/return and copy
  any exact background/resume/restart line(s) into your notes if this build
  logs them; the before/after progress on screen is the primary evidence.
- Pass when: after suspension the download observably advanced/completed in
  the background, or cleanly resumed with §10c honesty and queue state
  intact (partial boundary recorded exactly) — never a lost, duplicated or
  fake-resumed download presented as background progress.

New locales spot-check (device/system language):

- [ ] **(f) A new v5 locale renders the interface (system-language path):**
      the eight v5 locales are **uk, pl, sv, fi, cs, hu, ro, el**. This app
      follows the system/device language for interface strings (standard
      string-catalogue behaviour): there is **no separate in-app language
      picker to hunt for unless this build shows one** — note if you find
      one, and use it instead of the system path if so. Pick **one** new
      locale (e.g. Ukrainian `uk`): set it via iOS **Settings → General →
      Language & Region** (add/select it as preferred language), or via the
      per-app path **Settings → TufeinTube → Language** if iOS offers one
      for this build — note the exact path you used. Force-quit and relaunch
      the app. Expected: the main interface renders in the chosen language
      — tab names, Settings section/row labels, and at least one player
      control label (reveal the controls) are in that language rather than
      falling back to English for the main strings, with no raw
      localization keys/placeholders shown and nothing so truncated that
      navigation breaks (note the exact labels you saw). Switch to a second
      new locale (e.g. Polish `pl`) if time permits and spot-check Settings
      the same way. Afterwards restore your original device language and
      relaunch once to confirm the interface follows it back. **Honest
      boundaries:** if the chosen locale cannot be selected at device/app
      level, or the app falls back to English, record the locale, the exact
      selection path tried and what the app showed — that is the evidence
      for this item (a locale missing from this build’s catalogue/regions
      is recorded here, not papered over); do **not** claim all eight
      locales were device-checked from a one/two-locale spot-check.
- Pass when: at least one new v5 locale is selectable and demonstrably
  renders the main interface in that language after relaunch (second locale
  noted if tried), the original language restores cleanly — or the exact
  selection/fallback failure above is recorded per locale tried.

Library polish trio — queue total duration, playlist clone, shuffle-play:

- [ ] **(g) Queue total, clone a playlist, shuffle-play a playlist:** three
      legs; record each leg’s result separately (a leg blocked by its
      account precondition is N-A for that leg, not a pass for the trio).
      **Queue total duration:** set up a queue of at least 3 videos with
      known durations (Play Next / Start Radio; note the ids/durations),
      open **Library → Current Queue → Manage Queue** as in §8f. Expected:
      a **total duration** for the queue is shown (note the exact
      wording/label and where it sits); spot-check the arithmetic against
      the individual durations (allow rounding to whole minutes/seconds as
      displayed). Remove one non-current item (§8f): expected the total
      drops accordingly. Reorder/shuffle the queue: expected the total is
      unchanged by order. Clear the setup queue afterwards if it is no
      longer needed. **Playlist clone (account path):** signed in, open a
      playlist you own (note the playlist, account state and video ids; use
      a test playlist you may freely copy) and find the clone/copy action
      this build offers (note the exact label/place). Expected: a cloned
      playlist appears in your library with the same videos in the same
      order (note the name this build gives the copy), and the original is
      unchanged; relaunch persists both. If clone is only offered signed-in
      and you ran signed-out, record that state rather than forcing it.
      **Shuffle-play:** open a playlist with at least 3 videos (note which)
      and find its shuffle-play action (note the exact label/place).
      Expected: playback starts on a playlist video in shuffled order — the
      first track may be any playlist item (note which played first), and
      where the queue/up-next surface shows the order, it is a permutation
      containing each video once; playing the playlist normally afterwards
      (where offered) restores playlist order. **If a leg’s control is
      absent on this build:** mark that leg N-A with “<leg> not in this
      build” and list where you looked (queue sheet header/total area,
      playlist actions/menu, playlist header buttons) — on a build claiming
      this feature that absence is the leg’s failure evidence; a visible
      control that does nothing is a Fail in any case.
- Pass when: each leg is observed directly — the queue total is shown and
  arithmetically sane under remove/reorder, a clone lands as an unchanged-
  original-preserving copy in order, and shuffle-play starts shuffled
  playback of the playlist — or the leg’s honest N-A/blocker above is
  recorded with account state and places looked.

Playback intelligence — codec preference, cellular cap, Low Power reductions:

- [ ] **(h) Codec picker takes effect; cellular cap and Low Power Mode are
      honoured where testable:** three legs, recorded separately. **Codec
      preference:** find the codec preference picker in Player settings
      (search Settings for “Codec” if needed; note the exact label, the
      offered values — e.g. Auto/AV1/VP9/H264 — and the value you started
      from). Note any migration from an older on/off setting only if this
      build shows it (record the wording; persistence across relaunch is
      the observable). Pick a video offering multiple codecs (note the id)
      and a non-Auto preference: expected the selection is honoured during
      stream selection **where that codec is offered for this video** —
      evidenced by the stats-for-nerds overlay / quality picker showing the
      preferred codec on the started stream (note the exact readout), with
      playback starting normally. The Simulator cannot decode VP9/AV1, so
      on Simulator judge *selection* (stats/picker readout), never decoding
      (§14i/AGENTS note), and say so. Switch preference and replay/change
      video: the readout follows the new preference; back to Auto restores
      the build’s default choice. Where the preferred codec is not offered
      for a video, an honest fallback to an offered codec (recorded) is
      expected, not a stuck/dead player. **Cellular cap:** testable only on
      a real WWAN path — turn Wi-Fi **off** (cellular on; note device/carrier
      path and iOS Low Data Mode state if on), find the cellular/WWAN cap
      control or readout this build offers (note label/value/place; the cap
      may be a fixed behaviour rather than a picker — record exactly what
      the build shows). Play a video: expected the started stream/quality
      respects the cap as shown (stats/quality readout, note it). Re-enable
      Wi-Fi: expected the cap no longer applies (higher quality selectable
      again). **If no real cellular path is available** (Simulator, or a
      Wi-Fi-only device): mark this leg N-A with “no cellular path on this
      device/simulator” — do not fake it by throttling Wi-Fi. **Low Power:**
      turn iOS **Low Power Mode** on (Settings → Battery; and note separately
      if this build also offers its own low-power toggle — test the one(s)
      offered, do not conflate them), then play a video: expected the
      reductions this build implements under low power are applied — record
      the exact observable behaviour you can actually see (e.g. ambient/
      backdrop visuals reduced or off, automatic quality upgrade held back,
      stats/readouts/settings state if shown); effects with no on-screen
      readout are recorded as “not observable here”, not claimed. Turn Low
      Power Mode off: expected normal behaviour resumes. **If a leg’s
      control/readout is absent on this build:** mark that leg N-A with
      “<leg> not in this build” and list where you looked (Settings search
      terms used, Player settings, stats overlay) — a visible picker that
      changes nothing is a Fail in any case.
- Pass when: the codec preference demonstrably steers stream selection
  (readout evidence; fallback where the codec is unoffered is honest), the
  cellular cap is observed on a real WWAN path or honestly N-A’d without
  cellular, and Low Power Mode’s reductions/restoration are observed for
  the reductions this build exposes — toggling any of them never breaks
  playback startup.

Regression sanity (internal — no new behaviour expected from the engines):

- [ ] **(i) Playback and cold start still behave as in §2–§13:** there is
      nothing new to tap for this leg. Run a short regression pass against
      your earlier results from this same run: cold-launch (force-quit),
      Home/Library/Settings load without a new error/empty regression;
      on TOS play a normal video — ready/playing, playhead advances,
      pause/resume/seek/change-video work; on Shorts page once each way; if
      this build/device reaches AVPlayer, the same there (note how you got
      there, or its N-A reason); quick swipe-down sanity (§2) once. Compare
      against §2/§8/§9/§11/§12/§13 of this run: any *new* dead player, stuck
      buffering, lost fallback or error banner where those steps passed is
      a Fail for this leg — note the video id, player path and steps, and
      copy any `[pip]`/playback error line from the log. Note explicitly:
      "no user-visible change observed" is the expected Pass wording for the
      engine side of this leg; the v5 user-visible features are §14a–§14h
      above, not this item.
- Pass when: cold start and playback start/behave as before on TOS, Shorts
  and AVPlayer (each path reached, or its N-A reason recorded), the
  swipe-down fallback behaves as in §2, and no user-visible regression is
  observed.

## 15. W18 additions — release-CI dry-run (N-A on device), Shorts SponsorBlock mute, watch-page comment translate, downloads finishing, transcript-language persistence, conditional pin/privacy + chapters, decompositions regression — on device only

Run this section only on a build that claims to include W18. Record the app
version/build from *Before you start*, the account state and the network path
(Wi-Fi/cellular, VPN on/off) for the whole section. Conditional items carry
their own honest N-A conditions, stated in place: (a) is recorded N-A on
device by design, (f) pin/privacy and (g) embedded chapters may legitimately
stop at a documented boundary on this build, and (h) the decompositions are
internal/regression-only. Absence on an older build is not a failure; absence
on the W18 candidate build is — unless the sub-item states its own boundary
below.

Release workflow dry-run proof (not a device item — record N-A here):

- [ ] **(a) Release CI green on `main` (dry-run dispatch):** there is nothing
      to tap on the phone for this leg, so record it **N-A on device** with
      the wording “release CI — covered by the workflow run, not device
      smoke” and fill in the evidence instead of a device observation: the
      dry-run dispatch of the release workflow on the exact commit this
      build came from (note the run URL/number and its final status), and
      what the run proved — the TOS player type-check passing on the runner
      and the pinned lint version holding. If the workflow produced release
      assets for the dispatch, note which (source zip / unsigned IPA /
      regenerated `altstore/source.json`) and where they landed; a dry-run
      that produces no assets is fine as long as the green run itself is the
      recorded proof. **If the run is red:** record the precise runner
      blocker (the exact failing step and error line from the run log) —
      that is the honest outcome for this leg, never a pass claim and never
      a device Fail. Do not block the rest of §15 on this leg’s device N-A;
      the integrator records the workflow status at the release gate.
- Pass when: this leg is recorded N-A on device with the workflow run
  (green, or the precise blocker with its log line) attached — the release
  pipeline is judged in the workflow/release notes, not on the phone.

SponsorBlock mute in Shorts:

- [ ] **(b) Mute silences a Short segment; volume restored after paging/seek:**
      set one SponsorBlock category you have a known segment for to **Mute**
      in Settings (**Settings → SponsorBlock**, cross-reference §14b for the
      picker; note the category). **If no Mute action exists in those
      settings on this build:** mark N-A with “SponsorBlock mute action not
      in this build” and list where you looked — the Shorts leg below then
      has nothing to wire and is not a separate failure. **If present:** open
      the **Shorts** feed and find a Short that carries a segment in the
      muted category (note the Short id and category; if the first Short has
      no such segment, page a few more before concluding). Let that Short
      play into the segment. Expected: the Short keeps playing visually, the
      segment is **not** seek-skipped past, and the audio is **audibly
      silent** while the segment runs (the deliberate audible check is the
      point — actually listen, do not infer from a toast). Expected at every
      exit from the muted segment, recorded per exit: (i) letting the segment
      end naturally — the following audio returns at the pre-segment volume;
      (ii) **paging away** to the next Short while muted — the new Short
      starts at normal audible volume, never stuck muted; (iii) paging (or
      seeking, where this build offers seek in Shorts) **back out of** the
      segment, then paging away and back again — volume is the normal one
      each time; (iv) pausing and resuming inside the segment where this
      build offers pause controls — silence only while the segment runs and
      playback is ongoing, restored volume on segment end; (v) leaving the
      Shorts player / closing it while muted, then playing a normal video —
      that video starts audibly normal. Finally set the category back to its
      previous action and confirm §14b behaviour (skip/toast) again. A Short
      whose muted segment keeps playing **audibly** is a Fail for this item
      (the setting exists but Shorts ignores it); a Short stuck silent after
      the segment or after paging is likewise a Fail — record the Short id,
      category and the exact exit that failed.
- Pass when: in Shorts, a Mute category audibly silences only its segment
  (no skip-past), and the pre-segment volume is restored on natural end,
  paging away/back, pause/resume and leaving the player — or the honest
  settings-level N-A above is recorded with the places looked.

Watch-page comment translate:

- [ ] **(c) Translate a watch-page comment; restore the original:** open a
      video with comments **in a language different from your device
      language** on the **TOS watch page** (note the video id, the comment’s
      language and the account state), scroll to the watch page’s comments
      section (note what you found there — comment count, sort menu, or the
      “Load comments” entry this build offers) and load the comments. If the
      section shows its honest empty/error state instead, record that exact
      state, try a second video, and only then conclude the section was
      unreachable this run (record both video ids). On a loaded
      foreign-language comment, look for a **Translate** action on the watch
      page (note the exact label/place — an inline control under the comment
      as the overlays offer, or inside the comment’s action menu; record
      which). **If present on this build:** tap Translate — expected: the
      text is replaced by a translation into your language (note the wording
      shown) while author, time and like state stay the comment’s own; then
      restore the original with the build’s show-original/toggle control —
      expected: the original text returns verbatim. Failure sanity: with
      Airplane Mode on, translate another foreign-language comment —
      expected an honest error or an honestly unchanged comment, never
      invented text presented as a translation; turn networking back on
      afterwards. **If absent on this build:** mark N-A with “watch-page
      comment translate not in this build — documented boundary” and list
      exactly where you looked (the comments section of at least two videos,
      actions of at least two foreign-language comments each, account
      state). Cross-reference §12d: the overlays’ translate, where this build
      offers it, is a separate surface — record precisely which surface(s)
      have it and which do not, and do not credit watch-page coverage from
      an overlay pass. A visible Translate control that does nothing, or
      shows text that is not a translation of that comment, *is* a Fail.
- Pass when: either the watch page shows a real translation, restores the
  original verbatim and fails honestly offline — or its absence is recorded
  N-A above with the places looked, the overlay/watch-page distinction made
  explicit, and no fake control shown.

Downloads finishing — skipped count, playlist jobs across relaunch, total sizes:

- [ ] **(d) Skipped count visible; playlist job survives relaunch; format
      sizes are totals:** prerequisite: Downloads compiled in as in §8
      (personal build; only download content you have the rights/permission
      to test with — note the video ids). Three legs, recorded separately.
      **Skipped count:** following §13e’s setup (playlist with at least
      three videos, at least one already in **Library → Downloads**), run
      the playlist bulk download. Expected: Downloads shows a **skipped
      count** for that job/run (note the exact wording and the place it
      appears — job header/summary line) and the number matches the
      already-downloaded videos that were not re-downloaded (no duplicate
      rows, §13e intact). **Playlist job across relaunch:** start a playlist
      download with at least three not-yet-downloaded videos, pause it
      part-way (or leave it running and note the progress), then **force-quit
      the app and relaunch** and reopen Downloads. Expected: the playlist
      job and its queue are still there with their state (paused/progress
      per the §10c honesty rules — true Range continue only where the server
      advertised it, otherwise a visibly fresh restart, never a faked
      resume), nothing is lost or duplicated, and resuming/finishing it
      completes with every video playable from Downloads. Record the exact
      before-quit and after-relaunch states you saw. **Total sizes:** open
      the **"Download…"** format picker as in §12a/§14c (note the labels).
      Expected: where a format’s size is shown, it is the **combined total
      (video + audio)** for a muxed pick — note one format’s shown total and
      the wording — and a format whose component lengths are not both known
      shows no invented total (an honest absent/partial size there is
      expected, an invented number is a Fail). Spot-check one total:
      download that format and compare against the completed row’s size in
      Downloads (allow rounding/container differences; a wildly different
      magnitude is worth noting). **If the skipped count, the cross-relaunch
      job state, or the totals are absent on this build:** mark that leg
      N-A with “<leg> not in this build”, list where you looked (Downloads
      header/job rows and summary areas, after-force-quit Downloads,
      format-picker rows), and record what is shown instead — on a build
      claiming this finishing work that absence is the leg’s failure
      evidence. Logs: filter for `[download]` around the bulk run, the
      relaunch and the picker; copy any exact skipped/resume/size line(s)
      into your notes if this build logs them — the on-screen count, job
      state and sizes are the primary evidence.
- Pass when: the skipped count is visible and matches the archive-skipped
  videos (no duplicates), a playlist job’s state survives a force-quit +
  relaunch and finishes cleanly, and picker sizes are honest combined
  totals (video + audio) where shown — or each absent leg is recorded N-A
  above with the places looked and what was shown instead.

Transcript language persistence across relaunch:

- [ ] **(e) Chosen transcript language is still selected after relaunch:**
      open a video with captions in **more than one language/track** on the
      watch page (note the video id, player path and the tracks offered;
      try a second captioned video before concluding if the first offers
      only one language). Open the transcript viewer as in §8d/§14d and
      switch the transcript language to a **non-default** one (e.g. Dutch;
      note the exact track/label picked). Close the viewer, **force-quit
      the app and relaunch**, then reopen the transcript on the same video:
      expected: the previously chosen language/track is selected again
      without re-picking (the lines render in that language, timestamps
      aligned), and search/tap-to-seek/copy-export (§8d/§12b) still work.
      If this build offers a preferred transcript language in Settings (note
      the label/place), cross-check it: the persisted per-viewer choice and
      the preference must not fight — record which one won and the exact
      labels shown. Where a reopened video does not offer the persisted
      language, an honest fallback to an offered track is expected (record
      which) — reopen a video that does offer it to confirm the choice
      itself survived. **If no language picker exists on this build:** mark
      N-A with “transcript language picker not in this build” per §14d’s
      wording, with the video ids/places tried — §8d/§12b behaviour is
      cross-referenced, not re-failed by this item alone (on a build
      claiming persistence, however, a picker that **resets to the default
      after relaunch** is this item’s failure evidence: record the language
      picked before quit and the selection shown after relaunch).
- Pass when: the chosen transcript language survives force-quit + relaunch
  and is rendered without re-picking (honest fallback only where a video
  does not offer it), with search/seek intact — or the §14d N-A above is
  recorded, and no silently-reset choice is passed off as persistence.

Comment pin + playlist privacy re-verification (conditional — may stay blocked):

- [ ] **(f) Pin own comment / change own playlist privacy+cover — only if
      present on this build:** this leg’s honest status on this build is
      whatever you observe now: the actions were re-verified against current
      public shapes for W18, so either they shipped (test them end-to-end
      below) or they stay at the documented blocker (record the absence
      exactly). Test only on content **you own** with a signed-in
      owner/creator account (note the account state; never pin/unpin or
      change privacy/cover on anyone else’s content). **Pin:** find/post
      your own comment on your own video, open its actions on the watch page
      (and the overlay, if reachable) and look for a pin action (note the
      exact label/place). **Playlist privacy (+cover):** open one of your
      own playlists’ settings/menu and look for a private/public (or
      equivalent) privacy action and, where this build offers it, a cover
      action (note the exact labels/places and the state shown now).
      **If an action is present on this build:** pin your own test comment —
      expected: the pinned position/badge shows per this build, survives
      leaving and reopening the comments, and unpinning restores the normal
      order; change your own test playlist’s privacy (and cover, where
      offered) — expected: the new state shows in the playlist/library UI
      and persists after a relaunch. **If absent on this build:** mark the
      leg N-A with “pin/privacy not in this build — documented boundary
      (re-verified for W18, no proven shape shipped)” and list exactly where
      you looked (own-comment actions on at least two comments, each surface
      tried; own-playlist settings/menu; account state) — that absence alone
      is not a Fail of this smoke pass, and the release notes carry the
      shipped/blocked status; record per action (pin / privacy / cover)
      which side you observed, never a blanket claim for the trio. Any
      visible pin/privacy/cover control that does nothing, or claims a
      change that did not persist, *is* a Fail.
- Pass when: each action either works end-to-end on your own content and
  persists (pin/unpin, privacy, cover where offered), or its absence is
  recorded N-A above per action with the places looked and no fake controls
  shown.

Embedded chapters in downloads via the muxer (conditional):

- [ ] **(g) Chapters visible in the downloaded file; tracks intact:** this
      leg is conditional in both directions: the W18 muxer work ships
      embedded chapters only if a supporting player actually reads them back
      with the audio/video tracks intact — judge only what you observe on
      this build, per §13f’s boundary wording. Prerequisite: Downloads
      compiled in as in §8, and a downloadable video **known to have
      chapters** (note the video id and the chapter titles/times as the
      watch page shows them). Download it (note the format you picked if
      §12a’s picker was used). Locate the downloaded file and open the
      **single file standalone** outside the app (no sidecar next to it):
      Files quick-look first, then a third-party player that supports
      embedded chapters if one is available (note the exact player(s) used).
      Expected where this build embeds and the player supports it: chapter
      markers/titles appear, seeking to a chapter lands at the right moment,
      **and the tracks are intact** — the file plays its full duration with
      normal audio/video in that player (a muxer that breaks playback or
      truncates the file is a Fail even if chapters show). **If no player
      shows chapters:** try the second player before concluding, then record
      “no embedded chapters observed in <players> — documented boundary”
      exactly as in §13f, plus what the file does carry instead (metadata as
      in §11d, track-intact playback result). Do not record “chapters
      embedded” unless the single standalone file, in a player with no
      sidecar access, actually shows chapter navigation; a player ignoring
      chapters alone is not a Fail of embedding, and the smoke records this
      build’s shipped-or-boundary status either way.
- Pass when: either the downloaded file shows working chapters with intact
  tracks in a supporting external player — or the absence is recorded
  exactly as above (players tried, standalone file, track-intact result)
  with no embedded-chapters claim made anywhere it was not observed.

Decompositions (internal — regression only):

- [ ] **(h) Fallback engine + Library sections behave exactly as before:**
      these W18 steps are internal refactors with **no new buttons, menus or
      behaviour** — there is nothing new to tap. Run a short regression pass
      against your earlier results from this same run: on TOS play a normal
      video — ready/playing, playhead advances, pause/resume, seek and
      changing video work; on Shorts page once each way; if this
      build/device reaches AVPlayer, the same there (note how you got
      there, or its N-A reason); if a fallback attempt occurs during this
      run (note the video id, path and steps — never force one mid-test), it
      reaches a listenable/watchable state or the same honest error as
      before, with a working retry. **Library:** open **Library** and switch
      every segment this build offers (History / Subs / Playlists, plus
      Downloads where compiled in): each loads its content or honest
      empty/error state, switching segments loses nothing, and where you
      use it, the §12c/§14g queue surfaces still open from Library.
      Compare against §2/§8/§10/§11/§12/§13/§14 of this run: any *new* dead
      player, stuck buffering, lost fallback, missing/broken Library
      section or new error banner where those steps passed is a Fail for
      this item — note the video id, player path/section and steps, and
      copy any `[pip]`/playback error line from the log. Note explicitly:
      “no user-visible change observed” is the expected Pass wording for
      this item; these steps cannot be proven beyond regression. (The W18
      locale-label polish is wording-only and carries no smoke step of its
      own; cross-reference §14f if you spot-check a locale this run.)
- Pass when: playback starts and behaves as before on TOS, Shorts and
  AVPlayer (each path reached, or its N-A reason recorded), every Library
  section loads and switches cleanly, the swipe-down fallback behaves as
  in §2, and no user-visible change is observed.

## Results

Append one dated entry per device pass (newest last). Copy this template:

### <YYYY-MM-DD> — <device, iOS, app build, commit>

| Section                                   | Result           | Notes (video/channel ids, account state) |
| ----------------------------------------- | ---------------- | ---------------------------------------- |
| 1. Accounts + BGTask notifications        | Pass/Fail/N-A    |                                          |
| 2a. PiP manual / auto                     | Pass/Fail/N-A    |                                          |
| 2b. AirPlay picker                        | Pass/Fail/N-A    |                                          |
| 2c. Live chat                             | Pass/Fail/N-A    |                                          |
| 2d. Custom speed                          | Pass/Fail/N-A    |                                          |
| 2e. Pop-up (PiP) swipe-down (W9)          | Pass/Fail/N-A    | TOS/AVPlayer? Home return? pick-another clean? Shorts? mini-drag? `[pip]` fallback reason if any |
| 3. Offline banner + feed/player recovery  | Pass/Fail/N-A    |                                          |
| 4. iPhone layout / iPad sidebar (if any)  | Pass/Fail/N-A    |                                          |
| 5. Watch action bar + VoiceOver           | Pass/Fail/N-A    |                                          |
| 6. W4-only items (Radio/Focus) — expected | N-A until W4     | present or absent on this build?             |
| 7. PL-11 cross-reference                  | recorded in tos-ad-measurement.md | link/date of entry |
| 8a. Downloads (personal build)            | Pass/Fail/N-A    | video id, Photos prompt?, size shown, `[download]` line |
| 8b. Shorts PiP pop-up + restore           | Pass/Fail/N-A    | portrait? restore? close? `[pip]` fallback reason if any |
| 8c. Shorts comments                       | Pass/Fail/N-A    | sheet found where, replies?, like offered? |
| 8d. Transcript (search + tap-to-seek)      | Pass/Fail/N-A    | video id, player path, actual seek position |
| 8e. Voice search (granted + denied)       | Pass/Fail/N-A    | prompts seen, denied alert?, `VoiceSearch` log line |
| 8f. Queue management                      | Pass/Fail/N-A    | move/remove/clear-played/shuffle each persisted? |
| 8g. Notification history                  | Pass/Fail/N-A    | tap opened right video? marked read? |
| 8h. History export (JSON/CSV sanity)      | Pass/Fail/N-A    | file opened outside app? count/scope match? |
| 8i. Takeout import (tiny sample)          | Pass/Fail/N-A    | net +1 entry? no duplicates? malformed rejected? |
| 8j. DeArrow local override                | Pass/Fail/N-A    | applied/removed, persisted, single video only? |
| 8k. Translated captions                   | Pass/Fail/N-A    | original → translated track picked, renders? |
| 9a. Video Fit TOS (W13/W14)               | Pass/Fail/N-A    | video id, default Fit letterbox?, Fill keeps whole frame + blurred backdrop?, landscape full-bleed + subtitles fully visible (a2)? back to Fit?, persisted after relaunch? |
| 9b. Video Fit AVPlayer (W13/W14)          | Pass/Fail/N-A    | how AVPlayer reached, whole frame visible in Fit/Fill + relaunch persistence? or N-A reason |
| 9c. Service Health no-data (W13)          | Pass/Fail/N-A    | no-segments video id → SponsorBlock no-data (not failure/404)? no-branding video id → DeArrow healthy? |
| 9d. Stats Video Fit row (W13)             | Pass/Fail/N-A    | TOS/AVPlayer? row matched Fit/Fill before and after toggle? |
| 10a. Pinch-zoom TOS (W15)                 | Pass/Fail/N-A    | video id, 4× cap?, pan clamps?, double-tap reset?, reset on video change/rotation?, swipe-down safe while zoomed? |
| 10b. Pinch-zoom AVPlayer (W15)            | Pass/Fail/N-A    | how AVPlayer reached, 4× cap/pan?, mini/PiP scale 1?, double-tap arbitrage (zoomed reset vs unzoomed seek/aspect)? or N-A reason |
| 10c. Downloads queue (W15)                | Pass/Fail/N-A    | concurrency setting/label, FIFO?, pause kept progress?, resume = Range-continue or honest restart?, retry? `[download]` line |
| 10d. History search/filter/bulk-delete (W15) | Pass/Fail/N-A | title+channel found?, date filters nest?, filtered delete subset only?, clear-all persisted? |
| 10e. Search recents + Incognito (W15)     | Pass/Fail/N-A    | submit recorded/dedupe-to-front?, tap runs?, clear-all persisted?, Incognito recorded nothing? |
| 10f. Shorts double-tap like (W15)         | Pass/Fail/N-A    | toggle exists on this build? like/unlike?, single-tap play/pause intact? or N-A "no toggle on this build" |
| 11a. Chromecast cast (V3)                 | Pass/Fail/N-A    | cast button present on this build? device/network?, session start/stop clean? or N-A "no Chromecast on network"/"cast not present on this build" |
| 11b. Subscription import/export (V3)      | Pass/Fail/N-A    | files used (CSV/OPML/text), preview + net-new counts?, duplicates honest?, export files opened outside app? |
| 11c. SponsorBlock submit (V3)             | Pass/Fail/N-A    | TOS/AVPlayer?, video id + segment, in/out/category set?, cancel submitted nothing?, genuine submit answered? |
| 11d. Download metadata/thumbnail (V3)     | Pass/Fail/N-A    | video id, external player used, title/channel/artwork embedded?, thumbnail in Photos?, subtitles embedded or sidecar? |
| 11e. Player screenshot (V3)               | Pass/Fail/N-A    | TOS/AVPlayer?, frame in Photos recognisable?, playback uninterrupted? or N-A path reason |
| 11f. Trending shelf + page (V3)           | Pass/Fail/N-A    | shelf title/place, live cards open right videos?, full page browses?, honest empty/error if any |
| 11g. WS4 step 2 regression (V3, internal) | Pass/Fail/N-A    | TOS/AVPlayer quick play/seek/change?, swipe-down fallback as §2?, "no user-visible change observed"? |
| 11h. Comment pin / playlist privacy (V3)  | Pass/Fail/N-A    | actions present on this build? own-content pin/privacy persisted? or N-A "pin/privacy not in this build — documented blocker" + places looked |
| 12a. Download format picker (W17)         | Pass/Fail/N-A    | "Download…" found where, resolutions/audio-only/subtitles offered?, cancel started nothing?, picked format downloaded + plays?, direct Download still instant at preferred quality? |
| 12b. Transcript copy/export (W17)         | Pass/Fail/N-A    | video id, player path, caption language, copied text pasted outside app (timestamps/order match?), .srt opened outside app (valid cues/order/count)?, empty transcript offered no actions? |
| 12c. Save Queue as Playlist (W17)         | Pass/Fail/N-A    | queue ids in order, account state, name prompt?, cancel created nothing?, playlist order exact + persisted after relaunch?, empty queue disabled/absent? |
| 12d. Comment-translate (W17, conditional) | Pass/Fail/N-A    | present on this build? video/comment language, translation shown + original restored verbatim?, offline honest? or N-A "documented blocker" + places looked |
| 12e. Livechat replay (W17, conditional)   | Pass/Fail/N-A    | VOD ids tried, replay from beginning paged in order + clean end?, VOD playback unaffected?, live §2 unchanged? or N-A "documented boundary" |
| 12f. AVPlayer ambient Fill (W17)          | Pass/Fail/N-A    | how AVPlayer reached, Fill blurred backdrop seen edge-to-edge?, Fit black again live (no ghosting)?, Fill persisted after relaunch?, TOS §9a unchanged? or N-A reason |
| 12g. WS4 step 3 regression (W17, internal) | Pass/Fail/N-A    | playback starts via TOS/Shorts/AVPlayer (paths reached or N-A reasons)?, pause/seek/change-video?, swipe-down fallback as §2?, "no user-visible change observed"? |
| 13a. AltStore install/refresh/update (V4)   | Pass/Fail/N-A    | source URL used (copied from release page)?, source version vs installed version shown?, data datum kept over same-bundle-ID install?, cert expiry date before/after manual refresh?, app launches after refresh?, update over existing installed cleanly or N-A "no newer source version published" + both versions? |
| 13b. Chromecast cast real device (V4)       | Pass/Fail/N-A    | device/network?, AVPlayer cast start/stop clean?, TOS cast button present on this build? (if present: TOS cast cycle clean?; if absent: N-A "no TOS cast button on this build — documented boundary" + places looked) or N-A "no Chromecast on network" |
| 13c. Search filters (V4, conditional)       | Pass/Fail/N-A    | filter control present on this build? labels/options offered?, each filter narrowed same query + clearing restored?, no-match honest empty? or N-A "search filters not in this build — documented boundary" + places looked |
| 13d. Playlist transfer round-trip (V4)      | Pass/Fail/N-A    | surface (guest/account)?, export labels/places, M3U opened outside app (header/count/order)?, text list count/order?, re-import landed exact ids/order?, malformed file honest error?, file contents credential-free? or N-A "playlist transfer not in this build" + places looked |
| 13e. Download archive skip (V4)             | Pass/Fail/N-A    | playlist/queue source used, already-downloaded ids, bulk run added only new videos (no duplicate rows)?, skip wording/`[download]` line if any?, duplicates recorded as Fail evidence if skip absent? |
| 13f. Downloaded chapters (V4, conditional)  | Pass/Fail/N-A    | video id with chapters, format picked?, external player(s) used, chapters shown + seek lands right? or N-A "no embedded chapters observed in <players> — documented boundary" (single file opened standalone) |
| 13g. SponsorBlock submit + Service Health (V4 regression) | Pass/Fail/N-A | TOS/AVPlayer?, video id + genuine segment, cancel submitted nothing?, submit answered?, known segment still skips/toasts per settings?, Service Health SponsorBlock healthy/no-data wording (no false failure/404)? |
| 13h. WS4 step 4 regression (V4, internal)   | Pass/Fail/N-A    | playback starts via TOS/Shorts/AVPlayer (paths reached or N-A reasons)?, pause/seek/change-video?, swipe-down fallback as §2?, "no user-visible change observed"? |
| 14a. TOS cast, resolved URL (V5, conditional) | Pass/Fail/N-A    | cast button present on this build? (if present: resolved URL cast cycle + stop clean?; if absent: N-A "no TOS cast button — resolution did not qualify/documented boundary" + places looked) or N-A "no Chromecast on network"? device/network, video id? |
| 14b. SponsorBlock mute per category (V5)     | Pass/Fail/N-A    | Mute action present? label/place, category+video id, TOS/AVPlayer? audible silence during segment?, volume restored on natural end/seek out/seek back/pause-resume/video end? or N-A "mute action not in this build" + places looked |
| 14c. Format sizes + parallel playlist downloads (V5) | Pass/Fail/N-A    | video ids, size shown where? one sized format downloaded at roughly shown size?, concurrency setting/label, multiple progress rows advancing together?, queue/archive-skip intact? `[download]` line if any |
| 14d. Transcript language switch (V5)        | Pass/Fail/N-A    | video ids tried, player path, picker label/place + options offered?, switched language renders same timed lines + search/seek?, preference persisted/fallback honest? or N-A + places looked |
| 14e. Background download continuation (V5)  | Pass/Fail/N-A    | video id/format, progress before leaving, away duration/locked?, progress after return (advanced/completed in background or clean §10c resume/restart)? exact partial boundary if any, `[download]` line |
| 14f. New locales spot-check (V5)             | Pass/Fail/N-A    | locale(s) tried (uk/pl/sv/fi/cs/hu/ro/el), selection path used (device vs per-app vs in-app picker if any)?, main interface labels seen in that language?, original language restored? or exact selection/fallback failure per locale |
| 14g. Library polish trio (V5)               | Pass/Fail/N-A    | per leg: queue total wording/place + arithmetic under remove/reorder?, clone label/place + copy order/name + original unchanged (account state)?, shuffle-play label/place + first track/permutation? or per-leg N-A + places looked |
| 14h. Playback intelligence (V5)             | Pass/Fail/N-A    | per leg: codec picker label/values + stats readout follows preference (selection, not decode, on Simulator)?, cellular cap observed on real WWAN (Wi-Fi off state) or N-A "no cellular path"?, Low Power iOS/in-app toggle + reductions observed/restored? or per-leg N-A + places looked |
| 14i. Regression sanity (V5, internal)       | Pass/Fail/N-A    | cold start Home/Library/Settings?, playback starts via TOS/Shorts/AVPlayer (paths or N-A reasons)?, pause/seek/change-video?, swipe-down fallback as §2?, "no user-visible change observed"? |
| 15a. Release CI dry-run (W18)                | Pass/Fail/N-A    | N-A on device by design: “release CI — covered by the workflow run, not device smoke”; dry-run run URL/number + final status on this build's commit, TOS type-check green on the runner?, pinned lint version held? |
| 15b. Shorts SponsorBlock mute (W18)          | Pass/Fail/N-A    | category set to Mute?, Short id, audibly silent during the segment (not seek-skipped)?, volume restored on natural end / paging away / paging back / pause-resume / leaving the player?, §14b action restored? or N-A “mute action not in this build” + places looked |
| 15c. Watch-page comment translate (W18)      | Pass/Fail/N-A    | video id + comment language, Translate label/place (inline vs action menu)?, translation shown + author/time/like unchanged?, original restored verbatim?, offline honest?, overlay vs watch page stated separately? or N-A “documented boundary” + places looked |
| 15d. Downloads finishing (W18)               | Pass/Fail/N-A    | video ids, skipped count wording/place + matches archive-skipped videos (no duplicate rows)?, playlist job state before force-quit vs after relaunch + resume/finish?, picker totals = video+audio where known (absent, not invented, where unknown)?, `[download]` line(s) |
| 15e. Transcript language persistence (W18)   | Pass/Fail/N-A    | video id + track picked before quit, same track selected after force-quit + relaunch without re-picking?, honest fallback where unoffered?, search/tap-to-seek/copy-export intact? or N-A “transcript language picker not in this build” |
| 15f. Pin / playlist privacy+cover (W18, conditional) | Pass/Fail/N-A | per action (pin / privacy / cover): present on this build?, own content + account state, pinned badge/order and unpin?, privacy/cover state shown + persisted after relaunch? or N-A “pin/privacy not in this build — documented boundary (re-verified for W18, no proven shape shipped)” + places looked |
| 15g. Embedded chapters via muxer (W18, conditional) | Pass/Fail/N-A | video id with chapters, format picked, player(s) used, standalone file shows chapters + seek lands right?, tracks intact (full duration plays)? or N-A “no embedded chapters observed in <players> — documented boundary” + what the file carries instead |
| 15h. Decompositions regression (W18, internal) | Pass/Fail/N-A    | TOS/Shorts/AVPlayer quick play/seek/change (each path reached or N-A reason)?, fallback attempt (if it occurred) still reaches a playable state or the same honest error?, every Library segment loads/switches?, queue surfaces still open?, swipe-down fallback as §2?, "no user-visible change observed"? |

Free-text notes: <anything surprising, exact repro steps for failures, log excerpts>
