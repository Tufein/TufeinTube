import SmartTubeIOSCore
import SwiftUI

// MARK: - ShortsCardView
//
// Portrait (9:16) card for a single YouTube Short.
// Shows the thumbnail cropped to portrait with a dark gradient overlay
// and the title text at the bottom.  Used inside ShortsRowSection.

struct ShortsCardView: View {
    let video: Video
    let onTap: () -> Void

    @Environment(AuthService.self) private var authService
    @Environment(SettingsStore.self) private var store
    @Environment(\.innerTubeAPI) private var api
    @State private var watchLaterAlert: DownloadAlertItem?
    #if !os(tvOS)
    #if ENABLE_DOWNLOADS
    @Environment(VideoDownloadService.self) private var downloadService
    #endif
    #endif

    /// Primary thumbnail URL: portrait oardefault.jpg when the API provided one
    /// (reelItemRenderer), landscape thumbnailURL otherwise.
    /// YouTube returns HTTP 200 with a blank black image for oardefault.jpg when
    /// no portrait thumbnail exists, so we skip it for non-reelItemRenderer Shorts.
    private var primaryURL: URL? {
        video.hasPortraitThumbnail ? video.portraitThumbnailURL : video.thumbnailURL
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ThumbnailFillView(primaryURL: primaryURL, fallbackURLs: video.thumbnailFallbackURLs)

            // Dark gradient + title overlay at the bottom. Per-cell view: the
            // Overlay/Surface token constants adapt to appearance without a
            // per-cell appTheme environment read.
            LinearGradient(
                colors: DesignTokens.Overlay.mediaGradientColors,
                startPoint: .center,
                endPoint: .bottom
            )
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(video.title)
                        .font(DesignTokens.Typography.captionSemibold)
                        .foregroundStyle(DesignTokens.Overlay.onMediaText)
                        .lineLimit(2)
                    let metadata = [video.formattedViewCount, video.relativeUploadLabel ?? ""]
                        .filter { !$0.isEmpty }
                        .joined(separator: " \u{00B7} ")
                    if !metadata.isEmpty {
                        Text(metadata)
                            .font(DesignTokens.Typography.caption2)
                            .foregroundStyle(
                                DesignTokens.Overlay.onMediaText(
                                    opacity: DesignTokens.Overlay.secondaryTextOpacity)
                            )
                            .lineLimit(1)
                    }
                }
                .padding(10)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
                .strokeBorder(DesignTokens.Surface.border(opacity: 0.13), lineWidth: 1)
        )
        .shadow(color: DesignTokens.Overlay.mediaShadow, radius: 8, y: 4)
        .overlay(alignment: .topTrailing) {
            let dur = video.formattedDuration
            if !dur.isEmpty {
                Text(dur)
                    .font(DesignTokens.Typography.durationBadge)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(.ultraThinMaterial, in: Capsule())
                    .background(
                        DesignTokens.Overlay.mediaScrim(
                            opacity: DesignTokens.Overlay.durationBadgeOpacity),
                        in: Capsule()
                    )
                    .foregroundStyle(DesignTokens.Overlay.onMediaText)
                    .padding(7)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .contextMenu {
            #if !os(tvOS)
            if let shareURL = video.shareURL {
                ShareLink(item: shareURL) {
                    Label("Share", systemImage: AppSymbol.share)
                }
            }
            #endif
            if let channelId = video.channelId, !channelId.isEmpty {
                Button {
                    NotificationCenter.default.post(
                        name: .openChannel,
                        object: nil,
                        userInfo: ["channelId": channelId, "channelTitle": video.channelTitle]
                    )
                } label: {
                    Label("Open Channel", systemImage: AppSymbol.personRectangle)
                }
            }
            if authService.isSignedIn {
                Button {
                    Task {
                        do {
                            let setVideoId = try await api.addToWatchLater(videoId: video.id)
                            WatchLaterMembershipStore.shared.markSaved(video, setVideoId: setVideoId)
                            watchLaterAlert = DownloadAlertItem(
                                title: String(localized: "Saved to Watch Later", bundle: .module),
                                message: String(
                                    localized: "\"\(video.title)\" was added to your Watch Later playlist.",
                                    bundle: .module)
                            )
                        } catch {
                            watchLaterAlert = DownloadAlertItem(
                                title: String(localized: "Could Not Save", bundle: .module),
                                message: error.localizedDescription
                            )
                        }
                    }
                } label: {
                    Label("Save to Watch Later", systemImage: AppSymbol.watchLater)
                }
            }
            Button {
                Task { await CurrentQueueStore.shared.append(video) }
            } label: {
                Label("Add to Queue", systemImage: "text.badge.plus")
            }
            Button {
                Task {
                    let count = await CurrentQueueStore.shared.videos.count
                    await CurrentQueueStore.shared.insertNext(video, afterIndex: count - 1)
                }
            } label: {
                Label("Play Next", systemImage: "text.insert")
            }
            if authService.isSignedIn {
                Button(role: .destructive) {
                    hideVideoFromFeed(video, token: video.notInterestedToken, iconType: "NOT_INTERESTED")
                } label: {
                    Label("Not Interested", systemImage: AppSymbol.handRaised)
                }
                Button(role: .destructive) {
                    hideVideoFromFeed(video, token: video.dontLikeToken, iconType: "DISLIKE")
                } label: {
                    Label("Don't Like This Video", systemImage: AppSymbol.thumbsDown)
                }
                if let channelId = video.channelId, !channelId.isEmpty {
                    Button(role: .destructive) {
                        hideChannelFromFeed(video, channelId: channelId)
                    } label: {
                        Label("Don't Recommend Channel", systemImage: AppSymbol.personSlash)
                    }
                }
            }
            #if !os(tvOS) && ENABLE_DOWNLOADS
            Button {
                downloadService.download(video: video)
            } label: {
                if downloadService.state.isActive {
                    Label("Downloading…", systemImage: AppSymbol.download)
                } else {
                    Label("Download to Gallery", systemImage: AppSymbol.download)
                }
            }
            .disabled(downloadService.state.isActive)
            #endif
        }
        .alert(item: $watchLaterAlert) { item in
            Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("OK")))
        }
    }

    /// Persists and hides immediately; feedback is sent best-effort afterwards so
    /// offline/failed requests don't delay the Short disappearing from the row.
    @MainActor
    private func hideVideoFromFeed(_ video: Video, token: String?, iconType: String) {
        HiddenVideoStore.shared.hide(video.id)
        NotificationCenter.default.post(
            name: .hideVideoFromFeed,
            object: nil,
            userInfo: ["videoId": video.id]
        )
        Task {
            if let token {
                try? await api.sendFeedback(token: token)
            } else {
                try? await api.sendFeedbackForVideo(videoId: video.id, iconType: iconType)
            }
        }
    }

    @MainActor
    private func hideChannelFromFeed(_ video: Video, channelId: String) {
        store.settings.blockedChannels[channelId] = video.channelTitle
        NotificationCenter.default.post(
            name: .hideChannelFromFeed,
            object: nil,
            userInfo: ["channelId": channelId]
        )
        Task {
            if let token = video.hideChannelToken {
                try? await api.sendFeedback(token: token)
            } else {
                try? await api.sendFeedbackForVideo(videoId: video.id, iconType: "BLOCK_CHANNEL")
            }
        }
    }
}
