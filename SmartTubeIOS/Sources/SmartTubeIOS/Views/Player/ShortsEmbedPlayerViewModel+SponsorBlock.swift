#if !os(tvOS)
import Foundation
import CoreFoundation
import os
import SmartTubeIOSCore

private let shortsLog = Logger(subsystem: appSubsystem, category: "ShortsPlayer")

// MARK: - SponsorBlock
//
// Cache-first segment loading + tick-driven skip/toast logic for the Shorts embed
// player. Direct port of TOSPlayerViewModel+SponsorBlock.swift (see
// docs/tos-sponsorskip.md), reusing the same `PendingSkipLog` struct (declared in
// that file — internal, so visible here within the SmartTubeIOS module) and the
// same `SponsorBlockDecisionEngine.decide(...)` pure function.

extension ShortsEmbedPlayerViewModel {

    /// Cache-first load — see TOSPlayerViewModel+SponsorBlock.swift's
    /// `fetchSponsorSegments()` for the full cache-hit/stale/miss rationale. Called
    /// from the "ready" case in ShortsEmbedPlayerViewModel+WebBridge.swift (Step 5
    /// below) for every loaded Short.
    func fetchSponsorSegments() async {
        // Called on every Short's "ready" — the paging/video-change hook
        // (mirrors TOSPlayerViewModel+SponsorBlock.swift). If the previous
        // Short ended inside a `.mute` segment (ticks stop at the end
        // screen) or was swiped away mid-segment and `loadShort`'s restore
        // somehow did not run, restore its pre-mute volume against the NEW
        // page here instead of leaking 0 into it. Runs before the
        // enabled/active-categories guard so disabling SponsorBlock in
        // settings still un-leaks a held mute. No-op when not muting.
        restoreSponsorMuteVolumeIfNeeded()
        guard settings.sponsorBlockEnabled,
            !settings.activeSponsorCategories.isEmpty
        else { return }

        // UI-testing deterministic injection — same seam as
        // TOSPlayerViewModel+SponsorBlock.swift's `parseUITestSponsorSegmentInjection()`.
        if let injected = parseUITestSponsorSegmentInjection() {
            guard !injected.isEmpty else { return }
            sponsorSegments = injected
            shortsLog.notice(
                "[SponsorBlock] UI-TEST INJECT — bypassing cache/network, applied \(injected.count) synthetic segment(s): \(sponsorSegmentInjectionSummary(injected))"
            )
            return
        }

        let channelIsExcluded =
            channelId.map {
                settings.sponsorBlockExcludedChannels.keys.contains($0)
            } ?? false
        guard !channelIsExcluded else {
            shortsLog.notice("[SponsorBlock] channel excluded — skipping for \(self.videoId)")
            return
        }

        let videoId = videoId
        let categories = settings.activeSponsorCategories
        let minDuration = settings.sponsorBlockMinSegmentDuration
        func filtered(_ segments: [SponsorSegment]) -> [SponsorSegment] {
            minDuration > 0 ? segments.filter { ($0.end - $0.start) >= minDuration } : segments
        }

        let cached = await VideoPreloadCache.shared.consume(videoId: videoId)
        if let cachedSegments = cached.sponsorSegments {
            let isStale = cached.staleFields.contains(.sponsorSegments)
            sponsorSegments = filtered(cachedSegments)
            shortsLog.notice(
                "[SponsorBlock] cache \(isStale ? "STALE" : "HIT") — applied \(self.sponsorSegments.count) segment(s) for \(videoId)"
            )
            guard isStale else { return }
            // Revalidate silently — re-apply when it lands. Failures are NOT cached.
            Task(priority: .background) { [weak self] in
                guard let self else { return }
                do {
                    let fresh = try await self.sponsorService.fetchSegments(
                        videoId: videoId, categories: categories)
                    await VideoPreloadCache.shared.store(sponsorSegments: fresh, for: videoId)
                    await MainActor.run {
                        self.sponsorSegments = filtered(fresh)
                        shortsLog.notice(
                            "[SponsorBlock] revalidated — \(self.sponsorSegments.count) segment(s) for \(videoId)")
                    }
                } catch {
                    shortsLog.error(
                        "[SponsorBlock] stale revalidation failed for \(videoId) — not cached: \(error.localizedDescription)"
                    )
                }
            }
            return
        }

        // Full miss — fetch live, store for reuse, then apply. Failures are NOT cached.
        do {
            let segments = try await sponsorService.fetchSegments(videoId: videoId, categories: categories)
            await VideoPreloadCache.shared.store(sponsorSegments: segments, for: videoId)
            sponsorSegments = filtered(segments)
            shortsLog.notice(
                "[SponsorBlock] cache MISS — fetched & applied \(self.sponsorSegments.count) of \(segments.count) loaded segment(s) for \(videoId)"
            )
        } catch {
            sponsorSegments = []
            shortsLog.error(
                "[SponsorBlock] fetch failed for \(videoId) — not cached: \(error.localizedDescription)"
            )
        }
    }

    /// Evaluates the current playback time against loaded segments and either
    /// auto-skips, shows a toast, or clears any active toast — driven by every
    /// "tick" message (see Step 6's edit to the "tick" case below).
    func checkSponsorSkip(at time: Double) {
        if let end = activeSkipEnd, time >= end { activeSkipEnd = nil }

        let decision = SponsorBlockDecisionEngine.decide(
            at: time,
            segments: sponsorSegments,
            settings: settings,
            isSkipInProgress: activeSkipEnd != nil,
            duration: duration
        )

        // Any decision other than `.mute` ends an in-flight mute (segment
        // end, seek out of the segment, action flipped in settings,
        // SponsorBlock disabled) — restore BEFORE acting on it.
        if case .mute = decision {} else { restoreSponsorMuteVolumeIfNeeded() }

        switch decision {
        case .clearToast:
            currentToastSegment = nil

        case .skip(let target, let seg):
            activeSkipEnd = seg.end
            currentToastSegment = nil
            showUndoAutoSkipToast(for: seg)

            // Full payload up front, "before" time included — this is the line to grep
            // for to correlate a skip with the segment that caused it. The "AFTER"/landing
            // line (logged from logSkipLanding once the seek is confirmed) carries the
            // matching beforeTime so the pair can be joined without timestamps.
            shortsLog.notice(
                "[SponsorBlock] skip TRIGGER category=\(seg.category.rawValue) action=skip segment=[\(seg.start, format: .fixed(precision: 1))s–\(seg.end, format: .fixed(precision: 1))s] (duration=\(seg.end - seg.start, format: .fixed(precision: 1))s) before=\(time, format: .fixed(precision: 2))s target=\(target, format: .fixed(precision: 2))s"
            )
            pendingSkipLog = PendingSkipLog(
                category: seg.category,
                segmentStart: seg.start,
                segmentEnd: seg.end,
                beforeTime: time,
                targetTime: target
            )
            seekTo(target)
            // Cross-process signal for XCTest — lets a UI test wait(for:) the skip
            // deterministically instead of guessing a sleep duration.
            CFNotificationCenterPostNotification(
                CFNotificationCenterGetDarwinNotifyCenter(),
                CFNotificationName("com.void.smarttube.shortsplayer.sponsorskip" as CFString),
                nil, nil, true
            )

        case .skipToPlaybackEnd(let seg):
            // Shorts route end-of-video through ShortsEndOfVideoDecision (Task 3),
            // triggered by the "stateChange" → .ended case wired up in
            // ShortsPlayerView (Task 9) — not by seeking past the end here. Let
            // playback continue through this last ~2s to its natural "ended".
            currentToastSegment = nil
            if lastLoggedNearEndSegment?.start != seg.start || lastLoggedNearEndSegment?.category != seg.category {
                lastLoggedNearEndSegment = seg
                shortsLog.notice(
                    "[SponsorBlock] near-end segment — letting playback continue to natural end category=\(seg.category.rawValue) segment=[\(seg.start, format: .fixed(precision: 1))s–\(seg.end, format: .fixed(precision: 1))s]"
                )
            }

        case .showToast(let seg):
            // Log only on the transition into a new segment — checkSponsorSkip runs on
            // every ~250ms tick while inside the segment, and logging here unconditionally
            // would spam ~4 identical lines/second for the toast's entire visible window.
            if lastLoggedToastSegment?.start != seg.start || lastLoggedToastSegment?.category != seg.category {
                lastLoggedToastSegment = seg
                shortsLog.notice(
                    "[SponsorBlock] toast SHOW category=\(seg.category.rawValue) action=showToast segment=[\(seg.start, format: .fixed(precision: 1))s–\(seg.end, format: .fixed(precision: 1))s] at t=\(time, format: .fixed(precision: 2))s"
                )
            }
            currentToastSegment = seg

        case .mute(let seg):
            currentToastSegment = nil
            // `enter` returns non-nil only on the transition in (later ticks
            // keep the original pre-mute volume), so log + apply 0 once.
            // The volume sink is the embed `<video>` element via
            // `setVideoVolume(_:)` — the JS bridge has no volume getter, so
            // `lastSetVideoVolume` stands in for `AVPlayer.volume` (same
            // trade-off as TOSPlayerViewModel+SponsorBlock.swift).
            if sponsorMuteState.enter(currentVolume: lastSetVideoVolume) != nil {
                setVideoVolume(0)
                shortsLog.notice(
                    "[SponsorBlock] mute BEGIN category=\(seg.category.rawValue) action=mute segment=[\(seg.start, format: .fixed(precision: 1))s–\(seg.end, format: .fixed(precision: 1))s] at t=\(time, format: .fixed(precision: 2))s"
                )
            }

        case .none:
            break
        }
    }

    /// Manually skips the segment currently showing a `showToast` prompt and clears
    /// the toast. Mirrors `SponsorBlockSkipManager.skipToastSegment()`'s intent for
    /// the embed player (no AVPlayer handle; Shorts end-of-video still flows through
    /// `ShortsEndOfVideoDecision` when the seek lands at the end).
    func skipToastSegment() {
        guard let segment = currentToastSegment else { return }
        // A seek is an exit trigger: never carry a held mute across it (mirrors
        // SponsorBlockSkipManager.skipToastSegment()).
        restoreSponsorMuteVolumeIfNeeded()
        currentToastSegment = nil
        shortsLog.notice(
            "[SponsorBlock] skip TOAST category=\(segment.category.rawValue) action=skip segment=[\(segment.start, format: .fixed(precision: 1))s–\(segment.end, format: .fixed(precision: 1))s]"
        )
        seekTo(segment.end)
    }

    // MARK: - Undo auto-skip / report incorrect (PL-07)
    //
    // Mirrors TOSPlayerViewModel+SponsorBlock.swift and SponsorBlockSkipManager:
    // optimistic `recentAutoSkip` state set the instant `.skip` fires (before the
    // seek lands), a 4-second auto-dismiss task, and undo/report actions. The
    // `.skip` branch already sets `activeSkipEnd = seg.end`, which the decision
    // engine's `isSkipInProgress` guard reads, so undoing back to `segment.start`
    // does not immediately re-trigger a skip.

    private func showUndoAutoSkipToast(for segment: SponsorSegment) {
        recentAutoSkip = segment
        let duration = undoAutoSkipToastDuration
        undoAutoSkipDismissTask?.cancel()
        undoAutoSkipDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            guard let self, self.recentAutoSkip == segment else { return }
            self.recentAutoSkip = nil
            self.undoAutoSkipDismissTask = nil
        }
    }

    /// Restores the pre-mute volume iff SponsorBlock muted and the last-set
    /// volume is still 0 (changed mid-segment via `setVideoVolume` → that
    /// volume wins, flag clears). No-op when not muting. Called on every
    /// non-mute decision (segment end, seek out, settings flip, SponsorBlock
    /// disabled), on undo/skip-toast seeks, and at the start of
    /// `fetchSponsorSegments()`/`loadShort(video:)` (page change).
    func restoreSponsorMuteVolumeIfNeeded() {
        guard let restore = sponsorMuteState.exit(currentVolume: lastSetVideoVolume) else { return }
        setVideoVolume(restore)
        shortsLog.notice(
            "[SponsorBlock] mute END — restored volume \(restore, format: .fixed(precision: 3))"
        )
    }

    /// Seeks back to the start of the most recently auto-skipped segment and
    /// dismisses the undo toast. `activeSkipEnd` is intentionally left untouched —
    /// see the section header above.
    func undoAutoSkip() {
        guard let segment = recentAutoSkip else { return }
        restoreSponsorMuteVolumeIfNeeded()
        shortsLog.notice(
            "[SponsorBlock] undo AUTO-SKIP category=\(segment.category.rawValue) — seeking back to \(segment.start, format: .fixed(precision: 2))s"
        )
        undoAutoSkipDismissTask?.cancel()
        undoAutoSkipDismissTask = nil
        recentAutoSkip = nil
        seekTo(segment.start)
    }

    /// Reports a segment as incorrect to SponsorBlock. Returns `false` without a
    /// network call for synthetic segments with no/empty `apiUUID` (e.g. UI-test
    /// injected segments), mirroring TOSPlayerViewModel and Core's manager.
    func reportIncorrectSegment(_ segment: SponsorSegment) async -> Bool {
        guard let uuid = segment.apiUUID, !uuid.isEmpty else {
            shortsLog.notice(
                "[SponsorBlock] report-incorrect skipped — no apiUUID for category=\(segment.category.rawValue) segment=[\(segment.start, format: .fixed(precision: 1))s–\(segment.end, format: .fixed(precision: 1))s]"
            )
            return false
        }
        let ok = await sponsorService.reportIncorrect(uuid: uuid)
        shortsLog.notice(
            "[SponsorBlock] report-incorrect \(ok ? "SUCCEEDED" : "FAILED") category=\(segment.category.rawValue) uuid=\(uuid, privacy: .private)"
        )
        return ok
    }

    /// Watches for the landing of an in-flight auto-skip seek and logs the "after" side
    /// of the before/after pair once confirmed (or a timeout if it never lands). See
    /// `PendingSkipLog` (TOSPlayerViewModel+SponsorBlock.swift) for why this async
    /// confirmation is necessary — called from every "tick" (Step 6 below).
    func logSkipLanding(at time: Double) {
        guard var pending = pendingSkipLog else { return }

        if time >= pending.targetTime - 0.5 {
            let skippedSeconds = time - pending.beforeTime
            shortsLog.notice(
                "[SponsorBlock] skip LANDED category=\(pending.category.rawValue) before=\(pending.beforeTime, format: .fixed(precision: 2))s after=\(time, format: .fixed(precision: 2))s skipped≈\(skippedSeconds, format: .fixed(precision: 2))s (target was \(pending.targetTime, format: .fixed(precision: 2))s, Δtarget=\(time - pending.targetTime, format: .fixed(precision: 2))s) ticksWaited=\(pending.ticksWaited)"
            )
            pendingSkipLog = nil
            return
        }

        pending.ticksWaited += 1
        if pending.ticksWaited > 16 {
            shortsLog.notice(
                "[SponsorBlock] skip TIMEOUT category=\(pending.category.rawValue) before=\(pending.beforeTime, format: .fixed(precision: 2))s target=\(pending.targetTime, format: .fixed(precision: 2))s — still at \(time, format: .fixed(precision: 2))s after \(pending.ticksWaited) ticks; seek may not have taken effect"
            )
            pendingSkipLog = nil
        } else {
            pendingSkipLog = pending
        }
    }
}
#endif  // !os(tvOS)
