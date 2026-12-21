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

        case .mute:
            // V5 FLAGGED for integrator: `.mute` is not wired in the Shorts
            // embed yet (no volume state on this VM) — plays through like
            // `.nothing` instead of muting. Wire SponsorBlockMuteState here
            // mirroring TOSPlayerViewModel+SponsorBlock to finish it.
            currentToastSegment = nil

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

    /// Seeks back to the start of the most recently auto-skipped segment and
    /// dismisses the undo toast. `activeSkipEnd` is intentionally left untouched —
    /// see the section header above.
    func undoAutoSkip() {
        guard let segment = recentAutoSkip else { return }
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
