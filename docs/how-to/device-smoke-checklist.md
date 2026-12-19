> status: current (2026-12-19)

# On-device smoke checklist (W2 + W3 + W9 pop-up)

**When to use:** after installing a new build on Stefan's iPhone, run this one pass over
everything shipped in W2 and W3 — plus the W9 pop-up swipe-down with Home return
(building on W8) in §2 — before calling
the build good. It complements — never replaces — the unit/UI suites
(`just test-unit`, `just test-smoke`): PiP, AirPlay,
background tasks, live chat and real ad serving cannot be meaningfully checked in the
Simulator (no VP9/AV1 decode, no PiP), so anything marked *on device only* below needs
the physical phone. Background: [TUFEIN-FLUID-ROADMAP.md](../../TUFEIN-FLUID-ROADMAP.md)
(W3 scope and honest leftovers in §5).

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

Free-text notes: <anything surprising, exact repro steps for failures, log excerpts>
