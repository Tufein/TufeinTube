> status: current (2026-12-17)

# How to measure ads in the TOS embed (PL-11)

**When to use:** establishing, on a physical device, whether and how often YouTube's own
embedded player (the default iOS player, see
[ADR-0006](../adr/0006-tos-player-default-on-ios.md)) serves ads to this app — so the
[README](../../README.md) wording about ads is honest and date-bounded.

**Scope and non-goals.** This protocol *measures*; it does not change the player. The outcome
feeds README wording only. It does not reopen ADR-0006 (TOS embed stays the iOS default
regardless of the result), does not test ad-blocking tricks, and does not measure the
AVPlayer fallback pipeline, Shorts, macOS, or tvOS — a run that ends up on a fallback player
is recorded as such and excluded from the TOS verdict.

## Prerequisites

- A physical iPhone or iPad. Simulator results never count toward the verdict (ad serving
  and decoding differ there).
- Record for every session: device model, iOS version, app version/build, and source commit
  (`git rev-parse --short HEAD` in the checkout the build came from).
- Note the account state without recording any credentials or account identifiers:
  signed-out, signed-in free, or signed-in Premium. **Premium runs are recorded separately
  and can never prove behaviour for free accounts** (YouTube suppresses ads for Premium).
- Note network path (Wi-Fi / cellular), VPN on/off, and region. Verdict runs use VPN off;
  a VPN or filtering proxy can change what YouTube serves.
- Screen recording on the test device/account is acceptable. Keep raw recordings and full
  logs local; only share excerpts needed to substantiate a claim, with account details
  removed.

## Log capture

Start capture **before** the cold start and stop it after each run, using the physical-device
method in [device-logs.md](device-logs.md) (`idevicesyslog`). The bridge markers below prove
the playback timeline so visual ad breaks in the recording can be correlated with content
playhead time; ads themselves are observed visually (the embed's ad DOM is not exposed to
the app).

| Marker (grep term) | Meaning |
|---|---|
| `[TOSPlayerStateStore] play` | Session created for the tap |
| `[loadEmbed] loading` | Embed document load started |
| `[ytCallback] ready` | Embed `<video>` found, duration known |
| `[ytCallback] first tick` / `time advanced` | Content playhead actually moving |
| `[ytCallback] stateChange` | Play/pause/buffer state changes |
| `[ytCallback] ❌ player error` (+ `reconnectKind=`) | Embed error and its reconnect classification |
| `[reconnect] reloading embed` | Connectivity-return reload fired (PL-01) |
| `[nav] navigation committed` | WebView main-frame navigation committed |
| `[TOSPlayerStateStore] stop` | Session torn down |

TOS logs are under subsystem category `TOSPlayer` / `TOSPlayerStateStore`. A run whose log
does not span from tap to well past first content playback is invalid (see criteria below).

## Runs

Use at least two different long-form videos (duration ≥ 10 minutes, known to carry mid-rolls
for the test account/region) — ad serving is per-video, per-account, and per-region, so a
single video proves nothing about the others. Live streams, if tested, are recorded in their
own rows and never pooled with VOD results.

### R1 — Cold start, first-play ads

1. Force-quit the app. Start log capture and screen recording.
2. Launch the app, open test video #1 from Home (normal tap path, no deep link shortcuts).
3. Record continuously for at least the first 60 seconds of playback.
4. Observe and note: any pre-roll before content (duration, skippable after 5s or not),
   any overlay/banner during the first minute, and the wall-clock times of the `[loadEmbed]`,
   `ready`, and `first tick` markers relative to the tap.

### R2 — Mid-roll ads

1. Continue R1, or start video #2 cold the same way, and watch until the first mid-roll
   break plus 60 seconds past it (or to the end for shorter test videos — note if no mid-roll
   occurred before the end).
2. Note each break: content position (seek bar), wall-clock time, break duration, skippable
   or not, and whether the content playhead (tick logs) froze during the break.

### R3 — Banner / overlay ads

During R1/R2 playback, watch specifically for non-pre-roll formats: bottom banner, bumper,
or tappable overlay ads. Capture the frame in the screen recording, note whether it covers
player controls, and whether it dismisses on its own or only via its close control.

### R4 — Network loss and return (PL-01 cross-check)

1. During active playback, enable airplane mode for 15–30 seconds, then disable it.
2. Record: buffering/error behaviour, whether playback resumes unaided, and whether the log
   shows `[reconnect] reloading embed`. Note honestly if the embed self-recovered without a
   reload (mid-playback stalls without a fatal embed error are the embed's own recovery
   path, not a reconnect-reload case).
3. Repeat once on the other network path (Wi-Fi ↔ cellular) if available.

### R5 — Repeatability

Repeat R1–R3 in a second cold start (force-quit again), ideally in the other account state
(signed-out vs signed-in free). Every matrix cell in the recording form below needs at least
one valid run before any classification is claimed.

## Recording form (one per run)

Copy this table per run into the results entry at the bottom of this document:

| Field | Value |
|---|---|
| Run ID / date-time | |
| Device / iOS / app build / commit | |
| Account state (signed-out / free / Premium) | |
| Network (Wi-Fi / cellular, VPN on/off, region) | |
| Video (id, title, duration) | |
| Cold-start markers (tap → loadEmbed → ready → first tick, seconds) | |
| Pre-roll observed (none / duration / skippable) | |
| Mid-roll breaks (content positions, durations, skippable) | |
| Banner/overlay observed (description, self-dismissing?) | |
| Network-loss behaviour (R4 only) | |
| Crash, audio overlap, or fallback to another player? | |
| Recording + log excerpt reference (local paths) | |

## Valid run vs invalid run

A run is **valid** only if all of these hold:

- Physical device, force-quit cold start, log capture spanning tap → past first content
  playback, continuous screen recording, account/network/video fields completed.
- Content playback is corroborated by tick/`time advanced` markers outside any ad break.

A run is **invalid** (record why, do not count it toward any classification) if any hold:

- Simulator used, recording or log capture has a gap at the start, or the account is Premium
  but the row is being used to claim free-account behaviour.
- The embed fell back to the AVPlayer pipeline (e.g. log shows a fatal embed error followed
  by fallback routing) — that measures the fallback, not the TOS embed.
- VPN/filtering was on, or the wrong video played (wrong-video log marker).

## Classification (outcome of the whole matrix, not of one run)

Ad serving varies by video, account, region, and time, so **one no-ad run proves nothing**.
Classify only after every row of the matrix (both videos, each available account state,
cold-start repeat) has a valid run:

- **A — No ads observed:** no pre-roll, mid-roll, banner, or overlay in any valid run.
- **B — Ads observed:** at least one format observed; list each format and in which runs.
- **C — Conditionally observed:** ads appear only under specific conditions (e.g. only
  signed-out, or only on video #2); state the conditions precisely.

## Updating the README claim (without reopening ADR-0006)

1. The maintainer reviews the completed recording forms and classification first; the README
   edit follows that review, in its own change. Never edit the claim from a single run.
2. Suggested wording by classification (keep the existing "No first-party ads or tracking
   SDKs" sentence — it is about *this app's* SDKs, which is separate from YouTube's ads):
   - **A:** "No YouTube ads were served in the TOS embed during on-device testing on
     <date> (<device>, <account states>, <n> videos); YouTube may serve ads in other
     conditions." Re-verify periodically — serving changes over time.
   - **B:** "The TOS embed can show YouTube's own ads (observed <formats> during testing on
     <date>); TufeinTube adds no first-party ads of its own."
   - **C:** Name the exact conditions, e.g. "…under <conditions> the embed showed <formats>;
     under <other conditions> none were observed (testing on <date>)."
3. Never write "ad-free", "blocks ads", or "no ads" without the date/device/account bounds
   above. The date bound is part of the claim, not decoration.
4. This changes wording only. ADR-0006's decision (TOS embed as the iOS default) stands
   either way; proposing a different default player on ad grounds would require a new ADR
   superseding 0006 — that is explicitly out of scope for PL-11.

## Results log

Append dated entries here (newest last), each with the classification and one recording-form
table per run. Raw recordings and full logs stay local; reference them by path only.

### <YYYY-MM-DD> — <device>, <account states> — classification <A|B|C|not yet classified>

<forms and summary>
