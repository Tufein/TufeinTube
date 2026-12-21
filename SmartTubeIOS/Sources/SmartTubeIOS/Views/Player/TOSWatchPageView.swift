#if os(iOS)
import Foundation
import SmartTubeIOSCore
import SwiftUI
import UIKit

// MARK: - TOSWatchPageView
//
// YouTube-style watch page shown below the player in iOS portrait, and in
// regular-width (iPad / wide split / regular-width landscape) contexts in a
// two-column layout:
//   title · live/upcoming badge · views/date · SponsorBlock badge · channel row ·
//   action pills · description (with tappable timestamps) · chapters ·
//   read-only live chat (live streams only) · comments · "Up next" related videos.
// iPhone landscape keeps the immersive full-screen player (see
// TOSPlayerView.watchPageLayout).
//
// Row builders and pure helpers live in the `private extension` below so the
// type body stays within the lint thresholds.

/// Formats seconds as `m:ss` or `h:mm:ss`.
fileprivate func tosFormatTime(_ seconds: Double) -> String {
    let total = max(0, Int(seconds))
    let hours = total / 3600
    let minutes = (total % 3600) / 60
    let secs = total % 60
    if hours > 0 {
        return String(format: "%d:%02d:%02d", hours, minutes, secs)
    }
    return String(format: "%d:%02d", minutes, secs)
}

struct TOSWatchPageView: View {
    let video: Video

    @Environment(TOSPlayerStateStore.self) private var tosState
    @Environment(AuthService.self) private var authService
    @Environment(SettingsStore.self) private var store
    @Environment(\.innerTubeAPI) private var api
    @Environment(\.openURL) private var openURL
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.appTheme) private var appTheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showFullDescription = false
    @State private var didSaveToWatchLater = false
    @State private var playlistPickerMode: PlaylistPickerSheet.Mode?
    @State private var showAllComments = false
    @State private var commentDraft = ""
    @State private var replyingToCommentId: String?
    @State private var replyDraft = ""
    /// W11: comment being edited in `CommentEditSheet`, set from a row's
    /// action menu; cleared when the sheet dismisses.
    @State private var editingComment: Comment?
    /// W11: surfaced when an edit/delete send fails (optimistic state was
    /// already rolled back by the controller for delete).
    @State private var commentWriteAlert: DownloadAlertItem?
    /// V2: presents `TranscriptView`; tracks are only known after its fetch
    /// (the TOS player does not retain `captionTracks`), so the button is
    /// always shown and the sheet's empty state covers track-less videos.
    @State private var showTranscript = false
    @State private var liveChat = LiveChatController()
    @State private var notificationsMuted = false
    /// Related-video IDs already queued via a row's Play Next button (S1),
    /// so the button can show its queued state without re-reading the store.
    @State private var playNextQueuedIds: Set<String> = []

    private var vm: TOSPlayerViewModel? { tosState.vm }
    /// Tracks the current video across swipes: `video` is the initially presented
    /// search result, while `tosState.currentVideo` changes when the vm is replaced.
    private var currentVideo: Video { tosState.currentVideo ?? video }

    // MARK: Live state

    private var liveStreamInfo: LiveStreamInfo? { vm?.liveStreamInfo }

    private var isLiveVideo: Bool {
        if let info = liveStreamInfo { return info.isLive }
        return currentVideo.isLive || vm?.isLive == true
    }

    private var isUpcomingVideo: Bool {
        guard !isLiveVideo else { return false }
        return liveStreamInfo?.isUpcoming ?? currentVideo.isUpcoming
    }

    private var scheduledStartDate: Date? {
        liveStreamInfo?.startTimestamp ?? currentVideo.publishedAt
    }

    private var liveChatContinuation: String? {
        guard let token = vm?.liveChatContinuation?.trimmingCharacters(in: .whitespacesAndNewlines),
            !token.isEmpty
        else { return nil }
        return token
    }

    private var showsLiveChat: Bool { isLiveVideo && liveChatContinuation != nil }

    /// W17: live vs recorded-chat replay vs hidden, from the verified
    /// `isReplay` flag on the continuation's renderer.
    private var liveChatSectionMode: LiveChatSectionMode {
        LiveChatSectionMode.resolve(
            isLive: isLiveVideo,
            isReplay: vm?.liveChatIsReplay ?? false,
            continuation: liveChatContinuation)
    }

    private var showsChatSection: Bool { liveChatSectionMode != .unavailable }

    private var liveChatTaskID: String {
        "\(vm?.videoId ?? currentVideo.id)|\(liveChatContinuation ?? "")|\(isLiveVideo)|\(liveChatSectionMode)"
    }

    private var metaViewCount: String? {
        WatchPageLiveText.viewerCountText(
            count: vm?.viewCount,
            // Authoritative text from the WEB /next response (e.g. "1.8B views",
            // or "1,234 watching" for a live stream).
            resolvedText: vm?.resolvedViewCountText,
            fallbackText: currentVideo.formattedViewCount,
            isLive: isLiveVideo
        )
    }

    private var metaDateText: String? {
        let publishedText =
            vm?.publishedTimeText
            ?? vm?.resolvedPublishedTimeText
            ?? currentVideo.publishedTimeText
        // Prefer the locale-aware computed label (e.g. NL "5 maanden geleden");
        // fall back to the raw API text when no date could be derived.
        if let label = Video.relativeUploadLabel(
            publishedAt: scheduledStartDate ?? vm?.publishedAt ?? currentVideo.publishedAt,
            publishedTimeText: publishedText,
            isLive: isLiveVideo,
            isUpcoming: isUpcomingVideo
        ), !label.isEmpty {
            return label
        }
        if let publishedText, !publishedText.isEmpty { return publishedText }
        return nil
    }

    private var metaDescription: String {
        vm?.videoDescription ?? vm?.resolvedDescription ?? currentVideo.description ?? ""
    }

    private var channelSubtitleText: String {
        if let raw = vm?.resolvedOwnerSubscriberCountText {
            let subs = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !subs.isEmpty { return subs }
        }
        return "Channel"
    }

    /// Return YouTube Dislike vote, only exposed when the feature toggle is on.
    private var rydVote: ReturnYouTubeDislikeVote? {
        guard store.settings.returnYouTubeDislikeEnabled else { return nil }
        return vm?.rydVote
    }

    /// Like count: YouTube's own compact like count from `/next` (e.g. "19M") first,
    /// falling back to Return YouTube Dislike's estimate if `/next` had no count.
    /// When the user asked for exact RYD counts, prefer RYD's exact number over the
    /// compact `/next` text.
    private var likeCountText: String? {
        let exact = store.settings.rydShowExactCounts
        if exact, let vote = rydVote, vote.likeCount > 0 {
            return vote.likeCountText(exact: true)
        }
        if let resolved = vm?.resolvedLikeCountText, !resolved.isEmpty { return resolved }
        if let vote = rydVote, vote.likeCount > 0 { return vote.likeCountText(exact: false) }
        return nil
    }

    /// Dislike count (community estimate) — only available when RYD is enabled.
    private var dislikeCountText: String? {
        guard let vote = rydVote, vote.dislikeCount > 0 else { return nil }
        return vote.dislikeCountText(exact: store.settings.rydShowExactCounts)
    }

    private var showsIncognitoBadge: Bool {
        InterfaceClutterPolicy.showsIncognitoBadge(
            settings: store.settings, perVideoIncognito: vm?.isIncognito == true)
    }

    // Formerly `Color(red: 0.024, green: 0.031, blue: 0.051)` / mint literals —
    // exactly `AppTheme.dark.backgroundHex` (0x06080D) and
    // `DesignTokens.Brand.accentOnMediaHex` (0x5EEBD4). Every mint use here
    // sits on an app surface (watch-page background / material capsules), so
    // resolve the theme-aware `AppTheme.brandAccent`: identical mint in
    // dark/OLED (dark appearance unchanged), darker AA teal in light.
    private var mint: Color { appTheme.brandAccent }

    var body: some View {
        ScrollView {
            Group {
                if horizontalSizeClass == .regular {
                    regularWidthLayout
                } else {
                    compactWidthLayout
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 110)
        }
        .scrollIndicators(.hidden)
        .background(appTheme.background)
        .refreshable {
            await vm?.fetchRelatedVideos()
            await vm?.fetchPlaylistUpNext(force: true)
        }
        .task(id: vm?.videoId) {
            guard store.settings.watchPageShowComments else { return }
            vm?.loadComments()
        }
        .task(id: notificationChannelId) {
            if let channelId = notificationChannelId {
                notificationsMuted = ChannelNotificationSeenStore.isMuted(channelId)
            } else {
                notificationsMuted = false
            }
        }
        .task(id: "\(vm?.videoId ?? "")|\(store.settings.returnYouTubeDislikeEnabled)") {
            guard store.settings.returnYouTubeDislikeEnabled else { return }
            vm?.loadReturnYouTubeDislike()
        }
        .task(id: liveChatTaskID) {
            // YT-07: the controller owns the polling loop (initial page +
            // continuation polling with backoff); this task only (re)starts
            // it per video/continuation and stops it when chat goes away.
            guard isLiveVideo, let continuation = liveChatContinuation else {
                liveChat.stopPolling()
                return
            }
            let videoId = vm?.videoId ?? currentVideo.id
            liveChat.startPolling(videoId: videoId, continuation: continuation, api: api)
        }
        .onDisappear {
            liveChat.stopPolling()
        }
        .sheet(item: $playlistPickerMode) { mode in
            PlaylistPickerSheet(
                mode: mode, video: currentVideo, sourcePlaylistId: currentVideo.playlistId, api: api,
                onFinished: { _ in }
            )
        }
        .sheet(isPresented: $showTranscript) {
            let seekTarget = vm
            TranscriptView(
                videoId: vm?.videoId ?? currentVideo.id,
                api: api,
                preferredLanguage: store.settings.preferredCaptionLanguage,
                initialPosition: vm?.currentTime ?? 0,
                onSeek: { seekTarget?.seekTo($0) }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $editingComment) { comment in
            CommentEditSheet(comment: comment) { text in
                await saveCommentEdit(comment, text: text)
            }
        }
        .alert(item: $commentWriteAlert) { item in
            Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("OK")))
        }
    }

    // MARK: - Layout

    private var compactWidthLayout: some View {
        VStack(alignment: .leading, spacing: 18) {
            primaryContent
            playlistUpNextSection
            if showsChatSection { liveChatPanel }
            if store.settings.watchPageShowComments { commentsSection }
            if store.settings.watchPageShowRelated { relatedSection }
        }
    }

    /// Regular-width (iPad / wide split / landscape) two-column layout: title,
    /// actions, description, chapters and comments in the main column; live chat
    /// and Up next in the side column. On iPhone width this branch is never used
    /// (horizontalSizeClass == .compact), so the single-column order is unchanged.
    private var regularWidthLayout: some View {
        HStack(alignment: .top, spacing: 22) {
            VStack(alignment: .leading, spacing: 18) {
                primaryContent
                if store.settings.watchPageShowComments { commentsSection }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 18) {
                playlistUpNextSection
                if showsChatSection { liveChatPanel }
                if store.settings.watchPageShowRelated { relatedSection }
            }
            .frame(minWidth: 280, idealWidth: 330, maxWidth: 380, alignment: .topLeading)
        }
    }

    private var primaryContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            titleBlock
            channelRow
            if store.settings.watchPageShowActions {
                actionRow
                if let vote = rydVote, vote.totalVotes > 0 {
                    rydSummary(vote)
                }
            }
            if store.settings.watchPageShowDescription { descriptionBlock }
            transcriptButton
            sponsorTimelineSection
            if store.settings.watchPageShowChapters { chaptersSection }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var liveChatPanel: some View {
        TOSLiveChatSection(
            controller: liveChat,
            mint: mint,
            onRefresh: { refreshLiveChat() },
            api: api,
            mode: liveChatSectionMode == .replay ? .replay : .live,
            replayVideoId: vm?.videoId ?? currentVideo.id,
            onAppear: { startLiveChatPolling() },
            onDisappear: { liveChat.stopPolling() }
        )
    }

    /// (Re)starts continuation polling for the current live video; idempotent
    /// per video in the controller, so the watch-page `.task` and the chat
    /// section's appearance can both call it safely.
    private func startLiveChatPolling() {
        guard isLiveVideo, let continuation = liveChatContinuation else {
            liveChat.stopPolling()
            return
        }
        liveChat.startPolling(
            videoId: vm?.videoId ?? currentVideo.id, continuation: continuation, api: api)
    }

    private func refreshLiveChat() {
        let videoId = vm?.videoId ?? currentVideo.id
        Task { await liveChat.refresh(videoId: videoId, api: api) }
    }

    // MARK: - Title

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 5) {
            if isLiveVideo {
                liveBadge
            } else if isUpcomingVideo {
                upcomingBadge
            }
            Text(vm?.displayTitle ?? currentVideo.title)
                .font(DesignTokens.Typography.headline)
                .foregroundStyle(.primary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 5) {
                if let views = metaViewCount { Text(views) }
                if let date = metaDateText {
                    Text("\u{00B7}")
                    Text(date)
                }
                Spacer(minLength: 0)
            }
            .font(DesignTokens.Typography.caption)
            .foregroundStyle(.secondary)

            if showsIncognitoBadge {
                incognitoBadge
            }
        }
    }

    /// Prominent live indicator shown with the title/meta block instead of a
    /// small duration badge. Uses "watching" wording via `metaViewCount`.
    private var liveBadge: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(DesignTokens.Overlay.onMediaText)
                .frame(width: 6, height: 6)
            Text(WatchPageLiveText.liveBadgeText)
                .font(DesignTokens.Typography.caption.weight(.heavy))
                .tracking(0.6)
        }
        .foregroundStyle(DesignTokens.Overlay.onMediaText)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(DesignTokens.Brand.liveBadge, in: Capsule())
        .overlay(Capsule().strokeBorder(DesignTokens.Overlay.onMediaText(opacity: 0.25), lineWidth: 0.8))
        .shadow(color: DesignTokens.Brand.liveBadge.opacity(0.35), radius: 5, y: 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live now")
        .accessibilityIdentifier(AccessibilityID.WatchPage.liveBadge)
    }

    /// Scheduled/upcoming state with the title block; the meta date line shows
    /// the localized "Scheduled: …" label when YouTube provided a start time.
    private var upcomingBadge: some View {
        HStack(spacing: 5) {
            Image(systemName: AppSymbol.calendar)
                .font(DesignTokens.Typography.caption2Semibold)
            Text(WatchPageLiveText.upcomingBadgeText)
                .font(DesignTokens.Typography.caption2.weight(.heavy))
                .tracking(0.5)
        }
        // App-surface badge, so the theme-aware warning token (dark gold in
        // dark/OLED, AA brown in light) instead of raw system yellow.
        .foregroundStyle(appTheme.warning)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(appTheme.warning.opacity(0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(appTheme.warning.opacity(0.35), lineWidth: 0.8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Upcoming")
        .accessibilityIdentifier(AccessibilityID.WatchPage.upcomingBadge)
    }

    /// Small indicator so global/per-video incognito state is visible while watching.
    private var incognitoBadge: some View {
        HStack(spacing: 5) {
            Image(systemName: "eyeglasses")
                .font(DesignTokens.Typography.caption2Semibold)
            Text("Incognito \u{00B7} history paused")
                .font(DesignTokens.Typography.caption2Semibold)
        }
        .foregroundStyle(mint)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(mint.opacity(0.12), in: Capsule())
        .overlay(Capsule().strokeBorder(mint.opacity(0.35), lineWidth: 0.8))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AccessibilityID.WatchPage.incognitoBadge)
    }

    // MARK: - Channel

    private var channelRow: some View {
        HStack(spacing: 10) {
            Button {
                openChannel()
            } label: {
                channelAvatar(size: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(vm?.channelTitle ?? currentVideo.channelTitle))

            VStack(alignment: .leading, spacing: 1) {
                Text(vm?.channelTitle ?? currentVideo.channelTitle)
                    .font(DesignTokens.Typography.subheadlineSemibold)
                    .lineLimit(1)
                Text(channelSubtitleText)
                    .font(DesignTokens.Typography.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .accessibilityIdentifier(AccessibilityID.WatchPage.channelSubtitle)
            }

            Spacer(minLength: 0)

            if let channelId = notificationChannelId {
                notificationBellMenu(channelId: channelId)
            }

            if authService.isSignedIn, let channelId = vm?.channelId, !channelId.isEmpty {
                Button {
                    vm?.toggleChannelSubscription()
                    haptic()
                } label: {
                    Text(
                        vm?.channelSubscribed == true
                            ? LocalizedStringKey("Subscribed") : LocalizedStringKey("Subscribe")
                    )
                    .font(DesignTokens.Typography.captionSemibold)
                    .foregroundStyle(vm?.channelSubscribed == true ? Color.secondary : mint)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(
                        Capsule().strokeBorder(
                            (vm?.channelSubscribed == true ? Color.primary : mint).opacity(0.3),
                            lineWidth: 0.8
                        )
                    )
                }
                .buttonStyle(.plain)
                .disabled(vm?.isUpdatingChannelSubscription == true)
                .accessibilityIdentifier(AccessibilityID.WatchPage.subscribeButton)
            } else {
                Button {
                    openChannel()
                } label: {
                    Text("Channel")
                        .font(DesignTokens.Typography.captionSemibold)
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(DesignTokens.Surface.border(opacity: 0.16), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Actions

    /// Action bar in the user's configured order (YT-04): iterates
    /// `watchPageActionRenderItems` (normalized order minus hidden actions;
    /// an adjacent like→dislike pair collapses to the combined pill group).
    /// The RYD summary stays below this row in `primaryContent`.
    private var actionRow: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(
                    Array(store.settings.watchPageActionRenderItems.enumerated()), id: \.offset
                ) { _, item in
                    actionView(for: item)
                }
            }
            .padding(.vertical, 1)
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private func actionView(for item: AppSettings.WatchPageActionRenderItem) -> some View {
        switch item {
        case .likeDislikeGroup:
            likeDislikeGroup
        case .action(.like):
            likeButton(standalone: true)
        case .action(.dislike):
            dislikeButton(standalone: true)
        case .action(.share):
            TOSShareMenu(video: currentVideo, vm: vm)
        case .action(.save):
            saveButton
        case .action(.queue):
            queueMenu
        case .action(.playlist):
            playlistButton
        case .action(.watchOnYouTube):
            openInYouTubeButton
        }
    }

    // MARK: - Description

    /// Non-empty description lines, trimmed.
    private var descriptionLines: [String] {
        let raw = metaDescription
        return raw.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private var visibleDescriptionLines: [String] {
        showFullDescription ? descriptionLines : Array(descriptionLines.prefix(3))
    }

    private var descriptionBlock: some View {
        VStack(alignment: .leading, spacing: 5) {
            if descriptionLines.isEmpty {
                Text("No description")
                    .font(DesignTokens.Typography.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(visibleDescriptionLines.enumerated()), id: \.offset) { item in
                    descriptionLine(item.element)
                }
                if descriptionLines.count > 3 {
                    Button {
                        DesignTokens.Motion.perform(reduceMotion: reduceMotion, animation: .easeInOut(duration: 0.2)) {
                            showFullDescription.toggle()
                        }
                    } label: {
                        Text(showFullDescription ? "less" : "more")
                            .font(DesignTokens.Typography.captionSemibold)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(DesignTokens.Surface.border(opacity: 0.1), lineWidth: 0.8)
        )
    }

    // MARK: - SponsorBlock timeline

    /// SponsorBlock timeline above the chapters. Gating lives here (settings flag,
    /// non-empty segments, known duration); the playhead itself is only read inside
    /// `TOSSponsorTimeline`, so playback ticks do not re-render the whole page.
    @ViewBuilder private var sponsorTimelineSection: some View {
        if store.settings.watchPageShowSponsorInfo,
            let vm, !vm.sponsorSegments.isEmpty, vm.duration > 0
        {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(DesignTokens.Typography.caption2Semibold)
                        .foregroundStyle(mint)
                    Text("SponsorBlock")
                        .font(DesignTokens.Typography.captionSemibold)
                        .foregroundStyle(.secondary)
                    Text("\u{00B7} \(vm.sponsorSegments.count) segments")
                        .font(DesignTokens.Typography.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                TOSSponsorTimeline(vm: vm)
            }
        }
    }

    // MARK: - Chapters

    @ViewBuilder private var chaptersSection: some View {
        if let vm, !vm.chapters.isEmpty {
            TOSChaptersSection(vm: vm, mint: mint)
        }
    }

    // MARK: - Transcript (V2)

    /// Opens the searchable transcript sheet. Always shown: caption-track
    /// availability is only known after the sheet's fetch, and its empty
    /// state ("No transcript available") covers videos without captions.
    private var transcriptButton: some View {
        Button {
            showTranscript = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: TranscriptView.transcriptSymbol)
                    .font(DesignTokens.Typography.subheadlineSemibold)
                Text("Transcript")
                    .font(DesignTokens.Typography.subheadlineSemibold)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule().strokeBorder(DesignTokens.Surface.border(opacity: 0.12), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Transcript"))
        .accessibilityHint(Text("Search the transcript and tap a line to seek"))
        .accessibilityIdentifier(AccessibilityID.Transcript.button)
    }

    // MARK: - Comments

    private var commentsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("Comments")
                    .font(DesignTokens.Typography.headline)
                if let loaded = vm?.comments.comments, !loaded.isEmpty {
                    Text("\(loaded.count)")
                        .font(DesignTokens.Typography.subheadline)
                        .foregroundStyle(.secondary)
                }
                if vm?.comments.isLoading == true || vm?.comments.isLoadingMore == true {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                if let vm, vm.comments.availableSorts.count > 1 {
                    Menu {
                        ForEach(vm.comments.availableSorts) { option in
                            Button {
                                vm.setCommentSort(option)
                            } label: {
                                if option == vm.comments.sort {
                                    Label(commentSortTitle(option), systemImage: "checkmark")
                                } else {
                                    Text(commentSortTitle(option))
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.arrow.down")
                            Text(commentSortTitle(vm.comments.sort))
                        }
                        .font(DesignTokens.Typography.captionSemibold)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(DesignTokens.Surface.border(opacity: 0.12), lineWidth: 0.8))
                    }
                    .disabled(vm.comments.isLoading)
                    .accessibilityIdentifier(AccessibilityID.WatchPage.commentSortMenu)
                }
            }

            if let vm {
                if authService.isSignedIn {
                    commentComposerRow(
                        text: $commentDraft,
                        placeholder: "Add a comment…",
                        isPosting: vm.comments.isPosting,
                        errorMessage: vm.comments.postErrorMessage,
                        onPost: {
                            Task {
                                if await vm.postComment(text: commentDraft) { commentDraft = "" }
                            }
                        },
                        fieldID: AccessibilityID.WatchPage.commentComposerField,
                        postButtonID: AccessibilityID.WatchPage.commentComposerPostButton,
                        errorID: AccessibilityID.WatchPage.commentComposerError
                    )
                }
                if vm.comments.comments.isEmpty {
                    if vm.comments.isLoading {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if vm.comments.loadFailed {
                        VStack(spacing: 8) {
                            Text("Couldn't load comments. Check your connection and try again.")
                                .font(DesignTokens.Typography.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Button {
                                vm.retryComments()
                            } label: {
                                Text("Retry")
                                    .font(DesignTokens.Typography.subheadlineSemibold)
                                    .foregroundStyle(mint)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier(AccessibilityID.Comments.watchPageRetryButton)
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        Button {
                            vm.loadComments()
                        } label: {
                            Label("Load comments", systemImage: "bubble.left.and.bubble.right")
                                .font(DesignTokens.Typography.subheadline.weight(.medium))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(mint)
                    }
                } else {
                    let loadedComments = vm.comments.comments
                    ForEach(showAllComments ? loadedComments : Array(loadedComments.prefix(4))) { comment in
                        commentThread(comment, vm: vm)
                            .transition(.opacity)
                    }
                    if loadedComments.count > 4 {
                        Button {
                            DesignTokens.Motion.perform(
                                reduceMotion: reduceMotion, animation: .easeInOut(duration: 0.2)
                            ) { showAllComments.toggle() }
                        } label: {
                            Text(showAllComments ? "Show less" : "Show all \(loadedComments.count) comments")
                                .font(DesignTokens.Typography.subheadlineSemibold)
                                .foregroundStyle(mint)
                        }
                        .buttonStyle(.plain)
                    }
                    if vm.comments.loadMoreFailed {
                        HStack(spacing: 8) {
                            Text("Couldn't load more comments.")
                                .font(DesignTokens.Typography.caption)
                                .foregroundStyle(appTheme.error)
                                .accessibilityIdentifier(AccessibilityID.Comments.watchPageLoadMoreError)
                            Button {
                                vm.loadMoreComments()
                            } label: {
                                Text("Retry")
                                    .font(DesignTokens.Typography.captionSemibold)
                                    .foregroundStyle(mint)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier(AccessibilityID.Comments.watchPageLoadMoreRetryButton)
                        }
                    }
                    if vm.comments.nextPageToken != nil {
                        Button {
                            DesignTokens.Motion.perform(
                                reduceMotion: reduceMotion, animation: .easeInOut(duration: 0.2)
                            ) { showAllComments = true }
                            vm.loadMoreComments()
                        } label: {
                            HStack(spacing: 6) {
                                if vm.comments.isLoadingMore {
                                    ProgressView().controlSize(.small)
                                }
                                Text(
                                    vm.comments.isLoadingMore
                                        ? LocalizedStringKey("Loading more comments…")
                                        : LocalizedStringKey("Load more comments")
                                )
                                .font(DesignTokens.Typography.subheadlineSemibold)
                            }
                            .foregroundStyle(mint)
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.comments.isLoadingMore)
                        .accessibilityIdentifier(AccessibilityID.WatchPage.loadMoreComments)
                    }
                }
            }

            Rectangle()
                .fill(DesignTokens.Surface.fill(opacity: 0.07))
                .frame(height: 0.75)
        }
        .animation(
            DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeInOut(duration: 0.25)),
            value: showAllComments)
    }

    // MARK: - Up next

    private var relatedSection: some View {
        let visibleRelated = filteredRelatedVideos
        let radio = RadioQueueBuilder.radioQueue(seed: currentVideo, related: visibleRelated)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Up next")
                    .font(DesignTokens.Typography.headline)
                Spacer()
                // S1 Smart Queue: builds the radio queue from the same
                // content-filtered related videos shown below and advances
                // to its first item. Disabled (with the hint below) when no
                // related video is eligible for a radio.
                Button {
                    startRadio()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "radio")
                            .font(DesignTokens.Typography.caption2Semibold)
                        Text("Start Radio")
                            .font(DesignTokens.Typography.captionSemibold)
                    }
                    .foregroundStyle(mint)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(mint.opacity(0.12), in: Capsule())
                    .overlay(Capsule().strokeBorder(mint.opacity(0.35), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .disabled(radio.isEmpty)
                .accessibilityLabel("Start radio from \(currentVideo.title)")
                .accessibilityIdentifier(AccessibilityID.WatchPage.startRadioButton)
            }

            if let vm {
                ForEach(visibleRelated.prefix(8)) { related in
                    HStack(alignment: .top, spacing: 8) {
                        Button {
                            vm.onPlayNext?(related)
                        } label: {
                            relatedRow(related)
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel("Play \(related.title)")
                        .accessibilityIdentifier(AccessibilityID.WatchPage.relatedRow(related.id))
                        playNextButton(related)
                    }
                }
                if visibleRelated.isEmpty {
                    Text("No related videos yet")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                } else if radio.isEmpty {
                    Text("No radio videos available for this video yet")
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier(AccessibilityID.WatchPage.radioEmptyMessage)
                }
            }
        }
        .animation(
            DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeInOut(duration: 0.25)),
            value: visibleRelated.count)
    }
}

// MARK: - Row builders & helpers

private extension TOSWatchPageView {
    // MARK: Channel helpers

    /// Channel ID used by the notification bell menu (watch page + channel view
    /// both persist via `ChannelNotificationSeenStore`).
    var notificationChannelId: String? {
        let id = vm?.channelId ?? currentVideo.channelId ?? ""
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Per-channel notification bell menu, matching ChannelView's all/none
    /// options and shared persisted muted state.
    func notificationBellMenu(channelId: String) -> some View {
        Menu {
            Button {
                setNotificationsMuted(false, channelId: channelId)
            } label: {
                if !notificationsMuted {
                    Label("All", systemImage: AppSymbol.checkmark)
                } else {
                    Text("All")
                }
            }
            Button {
                setNotificationsMuted(true, channelId: channelId)
            } label: {
                if notificationsMuted {
                    Label("None", systemImage: AppSymbol.checkmark)
                } else {
                    Text("None")
                }
            }
        } label: {
            Image(systemName: notificationsMuted ? AppSymbol.bellSlash : AppSymbol.bell)
                .font(DesignTokens.Typography.subheadlineSemibold)
                .foregroundStyle(notificationsMuted ? Color.secondary : Color.primary)
                .frame(width: 32, height: 32)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(DesignTokens.Surface.border(opacity: 0.16), lineWidth: 0.8))
        }
        .accessibilityLabel(Text(notificationsMuted ? "Notifications off" : "Notifications on"))
        .accessibilityIdentifier(AccessibilityID.WatchPage.channelNotificationMenu)
    }

    func setNotificationsMuted(_ muted: Bool, channelId: String) {
        notificationsMuted = muted
        ChannelNotificationSeenStore.setMuted(muted, channelId: channelId)
        haptic()
    }

    /// Real channel avatar when the API supplied one, monogram fallback otherwise.
    func channelAvatar(size: CGFloat) -> some View {
        let name = vm?.channelTitle ?? currentVideo.channelTitle
        let avatarURL = currentVideo.channelAvatarURL ?? vm?.resolvedOwnerAvatarURL
        return AsyncImage(url: avatarURL) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFill()
            default:
                ChannelMonogramView(name: name, size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    func openChannel() {
        guard let channelId = vm?.channelId ?? currentVideo.channelId, !channelId.isEmpty else { return }
        tosState.minimize()
        NotificationCenter.default.post(
            name: .openChannel,
            object: nil,
            userInfo: [
                "channelId": channelId, "channelTitle": vm?.channelTitle ?? currentVideo.channelTitle,
            ]
        )
    }

    // MARK: Comment threads

    func commentComposerRow(
        text: Binding<String>,
        placeholder: LocalizedStringKey,
        isPosting: Bool,
        errorMessage: String? = nil,
        onPost: @escaping () -> Void,
        onCancel: (() -> Void)? = nil,
        fieldID: String,
        postButtonID: String,
        errorID: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                TextField(placeholder, text: text)
                    .disabled(isPosting)
                    .accessibilityLabel(Text(placeholder))
                    .accessibilityIdentifier(fieldID)
                if isPosting {
                    ProgressView().controlSize(.small)
                }
                Button("Post") { onPost() }
                    .font(DesignTokens.Typography.subheadlineSemibold)
                    .foregroundStyle(mint)
                    .disabled(isPosting || text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier(postButtonID)
                if let onCancel {
                    Button("Cancel", role: .cancel) { onCancel() }
                        .font(DesignTokens.Typography.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            if let errorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(appTheme.error)
                    .accessibilityIdentifier(errorID)
            }
        }
        .padding(10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(DesignTokens.Surface.border(opacity: 0.12), lineWidth: 0.8)
        )
    }

    /// W11: saves a row-menu edit through the controller's W10 write path.
    /// Returns nil on success (the row re-renders from controller state) or
    /// the failure message the edit sheet surfaces in its alert.
    func saveCommentEdit(_ comment: Comment, text: String) async -> String? {
        guard let vm else { return "Couldn't save changes. Try again." }
        if await vm.comments.editComment(for: comment, videoId: vm.videoId, newText: text) {
            return nil
        }
        return vm.comments.writeErrorMessage ?? "Couldn't save changes. Try again."
    }

    /// W11: deletes via the controller's optimistic delete; on failure the
    /// controller has already rolled the row back, so just surface the error.
    func deleteComment(_ comment: Comment, vm: TOSPlayerViewModel) {
        Task {
            if await vm.comments.deleteComment(for: comment, videoId: vm.videoId) == false {
                commentWriteAlert = DownloadAlertItem(
                    title: "Couldn't delete comment",
                    message: vm.comments.writeErrorMessage ?? "Try again.")
            }
        }
    }

    @ViewBuilder
    func commentThread(_ comment: Comment, vm: TOSPlayerViewModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // W11: Edit opens `CommentEditSheet` and Delete sends through the
            // controller (both gated on sign-in + the server token, matching
            // `Comment.canEdit`/`canDelete`). Pin stays unwired: no verified
            // endpoint shape (W10), so its menu item remains disabled.
            // W18: Translate/Show original rides the same controller inside
            // the row, gated exactly like the player overlays (translate
            // transport + per-comment state), not on sign-in.
            CommentRowView(
                comment: comment,
                onToggleLike: authService.isSignedIn
                    ? { vm.toggleCommentLike(for: comment.id) } : nil,
                onToggleDislike: authService.isSignedIn
                    ? { vm.toggleCommentDislike(for: comment.id) } : nil,
                isLikeUpdating: vm.comments.isLiking(comment.id),
                onEditComment: authService.isSignedIn && comment.canEdit
                    ? { editingComment = comment }
                    : nil,
                onDeleteComment: authService.isSignedIn && comment.canDelete
                    ? { deleteComment(comment, vm: vm) }
                    : nil,
                commentsController: vm.comments,
                videoId: vm.videoId
            )
            if authService.isSignedIn {
                Button {
                    replyingToCommentId = comment.id
                    replyDraft = ""
                } label: {
                    Text("Reply")
                        .font(DesignTokens.Typography.captionSemibold)
                        .foregroundStyle(mint)
                }
                .buttonStyle(.plain)
                .padding(.leading, 46)
                .accessibilityIdentifier(AccessibilityID.WatchPage.replyButton(comment.id))
                if replyingToCommentId == comment.id {
                    commentComposerRow(
                        text: $replyDraft,
                        placeholder: "Add a reply…",
                        isPosting: vm.comments.isPosting,
                        errorMessage: vm.comments.postErrorMessage,
                        onPost: {
                            let target = comment
                            Task {
                                if await vm.postReply(text: replyDraft, root: comment, repliedTo: target) {
                                    replyingToCommentId = nil
                                    replyDraft = ""
                                }
                            }
                        },
                        onCancel: {
                            replyingToCommentId = nil
                            replyDraft = ""
                        },
                        fieldID: AccessibilityID.WatchPage.replyComposerField,
                        postButtonID: AccessibilityID.WatchPage.replyComposerPostButton,
                        errorID: AccessibilityID.WatchPage.replyComposerError
                    )
                    .padding(.leading, 46)
                }
            }
            if comment.replyLevel == 0, comment.replyToken != nil {
                replySection(for: comment, vm: vm)
            }
        }
    }

    func commentSortTitle(_ sort: CommentSort) -> LocalizedStringKey {
        switch sort {
        case .top: return "Top"
        case .newest: return "Newest"
        }
    }

    @ViewBuilder
    func replySection(for comment: Comment, vm: TOSPlayerViewModel) -> some View {
        let expanded = vm.comments.isRepliesExpanded(for: comment.id)
        let replies = vm.comments.replies(for: comment.id)
        let loading = vm.comments.isLoadingReplies(for: comment.id)
        let failed = vm.comments.replyLoadFailed(for: comment.id)
        VStack(alignment: .leading, spacing: 8) {
            if expanded {
                if loading && replies.isEmpty {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Loading replies…")
                            .font(DesignTokens.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.leading, 46)
                } else if failed && replies.isEmpty {
                    Button {
                        vm.retryCommentReplies(for: comment.id)
                    } label: {
                        Text("Retry")
                            .font(DesignTokens.Typography.captionSemibold)
                            .foregroundStyle(mint)
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 46)
                } else {
                    ForEach(replies) { reply in
                        VStack(alignment: .leading, spacing: 6) {
                            CommentRowView(
                                comment: reply,
                                onToggleLike: authService.isSignedIn
                                    ? { vm.toggleCommentLike(for: reply.id) } : nil,
                                onToggleDislike: authService.isSignedIn
                                    ? { vm.toggleCommentDislike(for: reply.id) } : nil,
                                isLikeUpdating: vm.comments.isLiking(reply.id),
                                onEditComment: authService.isSignedIn && reply.canEdit
                                    ? { editingComment = reply }
                                    : nil,
                                onDeleteComment: authService.isSignedIn && reply.canDelete
                                    ? { deleteComment(reply, vm: vm) }
                                    : nil,
                                commentsController: vm.comments,
                                videoId: vm.videoId
                            )
                            if authService.isSignedIn {
                                Button {
                                    replyingToCommentId = reply.id
                                    replyDraft = ""
                                } label: {
                                    Text("Reply")
                                        .font(DesignTokens.Typography.captionSemibold)
                                        .foregroundStyle(mint)
                                }
                                .buttonStyle(.plain)
                                .padding(.leading, 46)
                                .accessibilityIdentifier(AccessibilityID.WatchPage.replyButton(reply.id))
                                if replyingToCommentId == reply.id {
                                    commentComposerRow(
                                        text: $replyDraft,
                                        placeholder: "Add a reply…",
                                        isPosting: vm.comments.isPosting,
                                        errorMessage: vm.comments.postErrorMessage,
                                        onPost: {
                                            let target = reply
                                            Task {
                                                if await vm.postReply(
                                                    text: replyDraft, root: comment, repliedTo: target)
                                                {
                                                    replyingToCommentId = nil
                                                    replyDraft = ""
                                                }
                                            }
                                        },
                                        onCancel: {
                                            replyingToCommentId = nil
                                            replyDraft = ""
                                        },
                                        fieldID: AccessibilityID.WatchPage.replyComposerField,
                                        postButtonID: AccessibilityID.WatchPage.replyComposerPostButton,
                                        errorID: AccessibilityID.WatchPage.replyComposerError
                                    )
                                    .padding(.leading, 46)
                                }
                            }
                        }
                        .padding(.leading, 44)
                    }
                    if vm.comments.hasMoreReplies(for: comment.id) && !loading {
                        Button {
                            vm.loadMoreCommentReplies(for: comment.id)
                        } label: {
                            Text("Show more replies")
                                .font(DesignTokens.Typography.captionSemibold)
                                .foregroundStyle(mint)
                        }
                        .buttonStyle(.plain)
                        .padding(.leading, 46)
                        .accessibilityIdentifier(AccessibilityID.WatchPage.loadMoreReplies(comment.id))
                    }
                    if loading {
                        ProgressView().controlSize(.small).padding(.leading, 46)
                    }
                }
            }
            Button {
                vm.toggleCommentReplies(for: comment)
            } label: {
                Text(replyToggleTitle(for: comment, expanded: expanded))
                    .font(DesignTokens.Typography.captionSemibold)
                    .foregroundStyle(mint)
            }
            .buttonStyle(.plain)
            .padding(.leading, 46)
            .accessibilityIdentifier(AccessibilityID.WatchPage.repliesToggle(comment.id))
        }
    }

    func replyToggleTitle(for comment: Comment, expanded: Bool) -> LocalizedStringKey {
        if expanded { return "Hide replies" }
        if let count = comment.replyCount {
            if count == 1 { return "View 1 reply" }
            if count > 1 { return LocalizedStringKey("View \(count) replies") }
        }
        return "View replies"
    }

    // MARK: Action pills

    var likeDislikeGroup: some View {
        HStack(spacing: 0) {
            likeButton(standalone: false)

            Rectangle()
                .fill(DesignTokens.Surface.fill(opacity: 0.16))
                .frame(width: 0.8, height: 18)

            dislikeButton(standalone: false)
        }
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(DesignTokens.Surface.border(opacity: 0.16), lineWidth: 0.8))
    }

    /// Like pill. Inside `likeDislikeGroup` it shares the group's capsule;
    /// standalone (reordered apart from dislike, or dislike hidden) it gets
    /// its own capsule like the other action pills.
    @ViewBuilder
    func likeButton(standalone: Bool) -> some View {
        let button = Button {
            vm?.like()
            haptic()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: vm?.likeStatus == .like ? "hand.thumbsup.fill" : "hand.thumbsup")
                if let count = likeCountText {
                    Text(count)
                        .font(DesignTokens.Typography.footnote.weight(.semibold))
                        .monospacedDigit()
                }
            }
            .font(DesignTokens.Typography.subheadlineSemibold)
            .foregroundStyle(vm?.likeStatus == .like ? mint : Color.primary)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(vm?.likeStatus == .like ? Text("Liked", bundle: .module) : Text("Like", bundle: .module))
        .accessibilityValue(
            likeCountText.map { Text($0) }
                ?? Text(vm?.likeStatus == .like ? "Liked" : "Not liked")
        )
        .accessibilityIdentifier(AccessibilityID.WatchPage.likeButton)
        if standalone {
            button.standalonePillBackground()
        } else {
            button
        }
    }

    /// Dislike pill; see `likeButton(standalone:)`.
    @ViewBuilder
    func dislikeButton(standalone: Bool) -> some View {
        let button = Button {
            vm?.dislike()
            haptic()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: vm?.likeStatus == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                if let count = dislikeCountText {
                    Text(count)
                        .font(DesignTokens.Typography.footnote.weight(.semibold))
                        .monospacedDigit()
                }
            }
            .font(DesignTokens.Typography.subheadlineSemibold)
            .foregroundStyle(vm?.likeStatus == .dislike ? mint : Color.primary)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            vm?.likeStatus == .dislike ? Text("Disliked", bundle: .module) : Text("Dislike", bundle: .module)
        )
        .accessibilityValue(
            dislikeCountText.map { Text($0) }
                ?? Text(vm?.likeStatus == .dislike ? "Disliked" : "Not disliked")
        )
        .accessibilityIdentifier(AccessibilityID.WatchPage.dislikeButton)
        if standalone {
            button.standalonePillBackground()
        } else {
            button
        }
    }

    /// RYD summary under the action pills, honouring the user's ratio style
    /// (.bar / .pill / .hidden) and percentage toggle. Exact/compact counts are
    /// applied on the like/dislike buttons themselves.
    @ViewBuilder
    func rydSummary(_ vote: ReturnYouTubeDislikeVote) -> some View {
        let style = store.settings.rydRatioStyle
        let showPercentage = store.settings.rydShowPercentage
        if style != .hidden || showPercentage {
            VStack(alignment: .leading, spacing: 5) {
                switch style {
                case .bar:
                    dislikeRatioBar(vote)
                case .pill:
                    rydRatioPill(vote)
                case .hidden:
                    EmptyView()
                }
                if showPercentage {
                    Text("\(vote.likePercentageText) likes \u{00B7} \(vote.dislikePercentageText) dislikes")
                        .font(DesignTokens.Typography.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier(AccessibilityID.WatchPage.rydPercentage)
                }
            }
        }
    }

    /// Compact percentage pill used when `rydRatioStyle == .pill`.
    func rydRatioPill(_ vote: ReturnYouTubeDislikeVote) -> some View {
        HStack(spacing: 6) {
            Circle().fill(mint).frame(width: 7, height: 7)
            Text(vote.percentageSummaryText)
                .font(DesignTokens.Typography.captionSemibold)
                .monospacedDigit()
                .foregroundStyle(.primary)
            Circle().fill(DesignTokens.Brand.dislikeAccent).frame(width: 7, height: 7)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(DesignTokens.Surface.border(opacity: 0.14), lineWidth: 0.8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(vote.likePercentageText) likes, \(vote.dislikePercentageText) dislikes")
        .accessibilityIdentifier(AccessibilityID.WatchPage.rydRatioPill)
    }

    /// Like/dislike ratio bar shown under the action pills when Return YouTube
    /// Dislike data is available (mint = likes, red = dislikes).
    func dislikeRatioBar(_ vote: ReturnYouTubeDislikeVote) -> some View {
        let likeFraction = max(0.0, min(1.0, vote.likeFraction))
        return GeometryReader { geo in
            HStack(spacing: 0) {
                Rectangle()
                    .fill(mint)
                    .frame(width: geo.size.width * CGFloat(likeFraction))
                Rectangle()
                    .fill(DesignTokens.Brand.dislikeAccent)
            }
        }
        .frame(height: 3)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(DesignTokens.Surface.border(opacity: 0.08), lineWidth: 0.5))
        .accessibilityElement()
        .accessibilityLabel(
            "\(vote.likeCountText(exact: store.settings.rydShowExactCounts)) likes, \(vote.dislikeCountText(exact: store.settings.rydShowExactCounts)) dislikes, ratio \(vote.likeToDislikeRatioText)"
        )
        .accessibilityIdentifier(AccessibilityID.WatchPage.dislikeRatioBar)
    }

    var saveButton: some View {
        Button {
            guard authService.isSignedIn else { return }
            let videoToSave = currentVideo
            Task {
                do {
                    let setVideoId = try await api.addToWatchLater(videoId: videoToSave.id)
                    WatchLaterMembershipStore.shared.markSaved(videoToSave, setVideoId: setVideoId)
                    didSaveToWatchLater = true
                    try? await Task.sleep(for: .seconds(1.5))
                    didSaveToWatchLater = false
                } catch {
                    didSaveToWatchLater = false
                }
            }
        } label: {
            if didSaveToWatchLater {
                actionPill(icon: "checkmark", label: "Saved")
            } else {
                actionPill(icon: "bookmark", label: "Save")
            }
        }
        .buttonStyle(.plain)
    }

    /// Related videos after the user's content filters (blocked channels,
    /// keywords, safe mode) — the same list the "Up next" section renders.
    /// Radio builds from this filtered list, never the raw fetch.
    var filteredRelatedVideos: [Video] {
        ContentFilterPolicy(settings: store.settings).filter(vm?.relatedVideos ?? [])
    }

    /// The radio items eligible from the current video right now (S1);
    /// empty while related videos are still loading or none are eligible.
    var radioVideos: [Video] {
        RadioQueueBuilder.radioQueue(seed: currentVideo, related: filteredRelatedVideos)
    }

    /// Starts the radio mix from the current video (see
    /// `TOSPlayerViewModel.startRadio`): replaces the queue with
    /// [current video + radio items] and advances to the first radio item.
    /// Routing through the vm keeps the injected queue store (tests) and
    /// `onPlayNext` handoff identical to queue navigation.
    func startRadio() {
        guard let vm else { return }
        let seed = currentVideo
        let related = filteredRelatedVideos
        haptic()
        Task { await vm.startRadio(seed: seed, related: related) }
    }

    /// Queues `related` immediately after the current video in the play
    /// queue (S1 Play Next), via the vm's injected queue store.
    func playNextInQueue(_ related: Video) {
        playNextQueuedIds.insert(related.id)
        haptic()
        Task {
            if let vm {
                await vm.insertNextInQueue(related, afterVideoId: currentVideo.id)
            } else {
                await CurrentQueueStore.shared.insertNext(related, afterIndex: -1)
            }
        }
    }

    /// Per-row "Play Next" affordance (S1): queues the related video after
    /// the current one without interrupting playback of the row itself.
    func playNextButton(_ related: Video) -> some View {
        let queued = playNextQueuedIds.contains(related.id)
        return Button {
            playNextInQueue(related)
        } label: {
            Image(systemName: queued ? "checkmark" : "text.insert")
                .font(DesignTokens.Typography.captionSemibold)
                .foregroundStyle(queued ? mint : Color.secondary)
                .frame(width: 32, height: 32)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(DesignTokens.Surface.border(opacity: 0.16), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .disabled(queued)
        .accessibilityLabel(
            Text(queued ? "\(related.title) queued next" : "Play \(related.title) next")
        )
        .accessibilityIdentifier(AccessibilityID.WatchPage.playNextButton(related.id))
    }

    var queueMenu: some View {
        Menu {
            Button {
                startRadio()
            } label: {
                Label("Start Radio", systemImage: "radio")
            }
            .disabled(radioVideos.isEmpty)
            Button {
                Task { await CurrentQueueStore.shared.append(currentVideo) }
            } label: {
                Label("Add to Queue", systemImage: "text.badge.plus")
            }
            Button {
                Task {
                    let count = await CurrentQueueStore.shared.videos.count
                    await CurrentQueueStore.shared.insertNext(currentVideo, afterIndex: count - 1)
                }
            } label: {
                Label("Play Next", systemImage: "text.insert")
            }
            Divider()
            Button(role: .destructive) {
                Task { await CurrentQueueStore.shared.clear() }
            } label: {
                Label("Clear Queue", systemImage: "trash")
            }
        } label: {
            actionPill(icon: "list.bullet", label: "Queue")
        }
    }

    var playlistButton: some View {
        Button {
            playlistPickerMode = .copy
        } label: {
            actionPill(icon: "rectangle.stack.badge.plus", label: "Playlist")
        }
        .buttonStyle(.plain)
    }

    var openInYouTubeButton: some View {
        Button {
            if let url = currentVideo.shareURL {
                openURL(url)
            }
        } label: {
            actionPill(icon: "play.rectangle", label: "YouTube")
        }
        .buttonStyle(.plain)
    }

    func actionPill(icon: String, label: String?) -> some View {
        tosActionPill(icon: icon, label: label)
    }

    func haptic() {
        guard store.settings.hapticsEnabled else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    // MARK: Description helpers

    /// A line that starts with a timestamp token becomes a seek button; the rest is plain text.
    @ViewBuilder
    func descriptionLine(_ line: String) -> some View {
        if let seconds = timestampSeconds(in: line) {
            Button {
                vm?.seekTo(seconds)
            } label: {
                Text(line)
                    .font(DesignTokens.Typography.footnote)
                    .foregroundStyle(mint)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
        } else {
            Text(line)
                .font(DesignTokens.Typography.footnote)
                .foregroundStyle(.primary.opacity(0.9))
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Parses a leading `m:ss` / `h:mm:ss` token (no regex) into seconds; `nil` when the
    /// line doesn't start with one.
    func timestampSeconds(in line: String) -> Double? {
        guard let token = line.split(separator: " ").first else { return nil }
        if token.lowercased().hasPrefix("http") { return nil }
        let parts = token.split(separator: ":")
        guard parts.count >= 2, parts.count <= 3 else { return nil }
        var total = 0
        for part in parts {
            guard let value = Int(part) else { return nil }
            total = total * 60 + value
        }
        return Double(total)
    }

    // MARK: Playlist / queue panel (YT-04)

    @ViewBuilder
    var playlistUpNextSection: some View {
        if let vm, let playlistId = vm.playlistId, !playlistId.isEmpty,
            vm.isLoadingPlaylistVideos || !vm.playlistVideos.isEmpty
        {
            let panel = WatchPagePlaylistSelection.panel(
                videos: vm.playlistVideos,
                currentVideoId: vm.videoId,
                currentIndex: vm.playlistIndex,
                upcomingLimit: 4)
            if !panel.isEmpty || vm.isLoadingPlaylistVideos {
                let isQueue = WatchPagePlaylistSelection.isQueueContext(playlistId)
                VStack(alignment: .leading, spacing: 8) {
                    playlistSectionHeader(isQueue: isQueue, totalCount: panel.totalCount)
                    if let current = panel.current {
                        playlistCurrentRow(current)
                    }
                    if vm.isLoadingPlaylistVideos && panel.upcoming.isEmpty {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Loading playlist…")
                                .font(DesignTokens.Typography.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                    ForEach(panel.upcoming) { entry in
                        Button {
                            vm.playPlaylistItem(at: entry.index)
                        } label: {
                            playlistUpcomingRow(entry.video)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Play \(entry.video.title)")
                        .accessibilityIdentifier(AccessibilityID.WatchPage.playlistRow(entry.index))
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(DesignTokens.Surface.border(opacity: 0.1), lineWidth: 0.8)
                )
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(AccessibilityID.WatchPage.playlistPanel)
            }
        }
    }

    func playlistSectionHeader(isQueue: Bool, totalCount: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: isQueue ? AppSymbol.lineHorizontal3 : AppSymbol.stackLayers)
                .font(DesignTokens.Typography.captionSemibold)
                .foregroundStyle(mint)
            Text(isQueue ? "Up next in queue" : "Up next in playlist")
                .font(DesignTokens.Typography.subheadlineSemibold)
            Spacer(minLength: 0)
            if totalCount > 0 {
                Text("\(totalCount) videos")
                    .font(DesignTokens.Typography.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    func playlistCurrentRow(_ entry: WatchPagePlaylistEntry) -> some View {
        HStack(spacing: 8) {
            Image(systemName: AppSymbol.playCircleFill)
                .font(DesignTokens.Typography.subheadlineSemibold)
                .foregroundStyle(mint)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.video.title)
                    .font(DesignTokens.Typography.captionSemibold)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text("Now playing")
                    .font(DesignTokens.Typography.caption2Semibold)
                    .foregroundStyle(mint)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Now playing, \(entry.video.title)")
        .accessibilityIdentifier(AccessibilityID.WatchPage.playlistCurrentRow)
    }

    func playlistUpcomingRow(_ video: Video) -> some View {
        let duration = video.formattedDuration
        return HStack(alignment: .center, spacing: 8) {
            ThumbnailFillView(
                primaryURL: video.thumbnailURL ?? video.highQualityThumbnailURL,
                fallbackURLs: video.thumbnailFallbackURLs
            )
            .frame(width: 64, height: 36)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .background(Rectangle().fill(DesignTokens.Surface.fill(opacity: 0.06)))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(DesignTokens.Surface.border(opacity: 0.09), lineWidth: 0.8)
            )
            VStack(alignment: .leading, spacing: 1) {
                Text(video.title)
                    .font(DesignTokens.Typography.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(video.channelTitle)
                    .font(DesignTokens.Typography.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if !duration.isEmpty {
                Text(duration)
                    .font(DesignTokens.Typography.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }

    // MARK: Related row

    func relatedRow(_ related: Video) -> some View {
        let deArrowEnabled = store.settings.deArrowEnabled
        let displayTitle = DeArrowPresentation.displayTitle(
            originalTitle: related.title, deArrowTitle: related.deArrowTitle, enabled: deArrowEnabled)
        let displayThumbnail =
            DeArrowPresentation.thumbnailURL(
                videoId: related.id, timestamp: related.deArrowThumbnailTimestamp, enabled: deArrowEnabled)
            ?? related.thumbnailURL
        return HStack(alignment: .top, spacing: 10) {
            ThumbnailFillView(
                primaryURL: displayThumbnail ?? related.highQualityThumbnailURL,
                fallbackURLs: related.thumbnailFallbackURLs
            )
            .frame(width: 148, height: 83)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .background(Rectangle().fill(DesignTokens.Surface.fill(opacity: 0.06)))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(DesignTokens.Surface.border(opacity: 0.09), lineWidth: 0.8)
            )
            .overlay(alignment: .bottomTrailing) {
                let dur = related.formattedDuration
                if !dur.isEmpty {
                    Text(dur)
                        .font(DesignTokens.Typography.durationBadge)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(DesignTokens.Overlay.mediaScrim(opacity: 0.7), in: Capsule())
                        .foregroundStyle(DesignTokens.Overlay.onMediaText)
                        .padding(5)
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(displayTitle)
                    .font(DesignTokens.Typography.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(related.channelTitle)
                    .font(DesignTokens.Typography.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                let metadata = [related.formattedViewCount, related.relativeUploadLabel ?? ""]
                    .filter { !$0.isEmpty }
                    .joined(separator: " \u{00B7} ")
                if !metadata.isEmpty {
                    Text(metadata)
                        .font(DesignTokens.Typography.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Isolated time-dependent subviews

private extension View {
    /// Capsule material + border matching `tosActionPill`, for the standalone
    /// like/dislike pills (YT-04) rendered outside the combined group.
    func standalonePillBackground() -> some View {
        background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(DesignTokens.Surface.border(opacity: 0.16), lineWidth: 0.8))
    }
}

fileprivate func tosActionPill(icon: String, label: String?) -> some View {
    HStack(spacing: 5) {
        Image(systemName: icon)
            .font(DesignTokens.Typography.subheadlineSemibold)
        if let label {
            Text(label).font(DesignTokens.Typography.captionSemibold)
        }
    }
    .foregroundStyle(.primary)
    .padding(.horizontal, label == nil ? 12 : 13)
    .padding(.vertical, 9)
    .background(.ultraThinMaterial, in: Capsule())
    .overlay(Capsule().strokeBorder(DesignTokens.Surface.border(opacity: 0.16), lineWidth: 0.8))
}

/// Chapters list; isolated so only this view observes `vm.currentTime` for
/// chapter highlighting, keeping playback ticks off the whole page.
private struct TOSChaptersSection: View {
    let vm: TOSPlayerViewModel
    let mint: Color

    private var chapters: [Chapter] { vm.chapters }

    /// The chapter playing right now: the last one that already started.
    private var currentChapterId: UUID? {
        let time = vm.currentTime
        return chapters.last(where: { $0.startTime <= time })?.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Chapters")
                .font(DesignTokens.Typography.headline)
            ForEach(chapters) { chapter in
                Button {
                    vm.seekTo(chapter.startTime)
                } label: {
                    chapterRow(chapter)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func chapterRow(_ chapter: Chapter) -> some View {
        let isCurrent = chapter.id == currentChapterId
        return HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(isCurrent ? mint : DesignTokens.Surface.fill(opacity: 0.18))
                .frame(width: 3, height: 26)
            Text(tosFormatTime(chapter.startTime))
                .font(DesignTokens.Typography.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(isCurrent ? mint : Color.secondary)
            Text(chapter.title)
                .font(DesignTokens.Typography.subheadline)
                .foregroundStyle(isCurrent ? mint : Color.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

/// SponsorBlock timeline bar; the only timeline view that observes
/// `vm.currentTime`, so playback ticks re-render just this bar. A tap seeks to
/// the tapped position, or to the start of the tapped segment.
private struct TOSSponsorTimeline: View {
    let vm: TOSPlayerViewModel

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let duration = vm.duration
            let safeDuration = duration > 0 ? duration : 1
            let progress = duration > 0 ? min(max(vm.currentTime / duration, 0), 1) : 0
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(DesignTokens.Surface.fill(opacity: 0.10))
                    .frame(width: width, height: 6)
                ForEach(vm.sponsorSegments) { segment in
                    Capsule()
                        .fill(segment.category.color)
                        .frame(
                            width: max(2, (segment.end - segment.start) / safeDuration * width),
                            height: 6
                        )
                        .offset(x: segment.start / safeDuration * width)
                }
                Rectangle()
                    .fill(Color.primary)
                    .frame(width: 2, height: 12)
                    .offset(x: max(0, min(width - 2, progress * width)))
            }
            .frame(width: width, height: 12)
            .contentShape(Rectangle())
            .onTapGesture { location in
                guard duration > 0, width > 0 else { return }
                let tappedTime = location.x / width * duration
                let segment = vm.sponsorSegments.first {
                    tappedTime >= $0.start && tappedTime <= $0.end
                }
                if let segment {
                    vm.seekTo(segment.start)
                } else {
                    vm.seekTo(tappedTime)
                }
            }
        }
        .frame(height: 12)
        // Tap-to-seek bar: expose one VoiceOver element describing the segments.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("SponsorBlock timeline, \(vm.sponsorSegments.count) segments")
        .accessibilityHint("Tap to seek")
    }
}

/// Share pill; isolated so the "Share at mm:ss" label only re-renders itself.
private struct TOSShareMenu: View {
    let video: Video
    let vm: TOSPlayerViewModel?

    var body: some View {
        Menu {
            if let shareURL = video.shareURL {
                ShareLink(item: shareURL) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            }
            if let timedURL = URL(string: "https://youtu.be/\(video.id)?t=\(Int(vm?.currentTime ?? 0))") {
                ShareLink(item: timedURL) {
                    Label("Share at \(tosFormatTime(vm?.currentTime ?? 0))", systemImage: "clock")
                }
            }
        } label: {
            tosActionPill(icon: "square.and.arrow.up", label: "Share")
        }
    }
}
#endif
