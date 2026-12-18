// swiftlint:disable file_length
import AVFoundation
import AVKit
import SmartTubeIOSCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

private let controlsLog = CrashlyticsLogger(category: "Player")

// MARK: - PlayerControlsOverlay
//
// Dedicated view for the interactive transport controls overlaid on the player.
// Extracted from PlayerView.body to reduce the compiled function size and
// the Swift generic type tree depth in __swift5_typeref.

struct PlayerControlsOverlay: View {  // swiftlint:disable:this type_body_length
    let size: CGSize
    let safeAreaInsets: EdgeInsets
    let video: Video
    let controlScale: CGFloat
    @Binding var showMoreMenu: Bool
    @Binding var channelDestination: ChannelDestination?

    #if os(iOS)
    @Binding var pipController: AVPictureInPictureController?
    @Binding var isPiPActive: Bool
    @Binding var isLandscapeLocked: Bool
    @Environment(PlayerStateStore.self) private var playerState
    var vm: PlaybackViewModel { playerState.vm }
    #else
    let vm: PlaybackViewModel
    #endif
    #if !os(tvOS)
    @Binding var showQualityPicker: Bool
    @Binding var showSpeedPicker: Bool
    @Binding var showAudioTrackPicker: Bool
    @Binding var showSleepTimerPicker: Bool
    #endif
    #if os(tvOS)
    @Binding var highlightedControl: PlayerView.TVPlayerControl?
    #endif
    @Environment(SettingsStore.self) var store
    @Environment(\.dismiss) var dismiss
    /// Dynamic Type-adaptive glyph size for the small top/bottom bar icons.
    /// Equals 18pt at the default (Large) content size, so the default layout
    /// is unchanged; the centre play/seek glyphs keep fixed sizes because
    /// scaling them could overflow the immersive overlay at AX sizes.
    @ScaledMetric(relativeTo: .body) private var barIconGlyphSize: CGFloat = 18
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack {
            // Top bar: back + title
            HStack {
                #if os(tvOS)
                tvOverlayControl(
                    highlighted: highlightedControl == .back,
                    scale: 1.5,
                    shadowRadius: 12,
                    identifier: AccessibilityID.Player.backButton,
                    width: 64,
                    height: 64
                ) {
                    Image(systemName: AppSymbol.chevronLeft)
                        .font(.title2)
                        .foregroundStyle(DesignTokens.Overlay.onMediaText)
                }
                .accessibilityLabel("Back")
                #else
                Button {
                    #if os(iOS)
                    if store.settings.miniPlayerEnabled { playerState.minimize() } else { playerState.stop() }
                    #else
                    vm.stop()
                    withAnimation(.none) { dismiss() }
                    #endif
                } label: {
                    Image(systemName: AppSymbol.chevronLeft)
                        .font(.title2)
                        .foregroundStyle(DesignTokens.Overlay.onMediaText)
                        .padding(12)
                        .background(DesignTokens.Overlay.mediaScrim(opacity: 0.4))
                        .clipShape(Circle())
                        .frame(
                            minWidth: DesignTokens.Layout.minTapTarget,
                            minHeight: DesignTokens.Layout.minTapTarget
                        )
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Back")
                .accessibilityIdentifier(AccessibilityID.Player.backButton)
                #endif
                VStack(alignment: .leading, spacing: 2) {
                    Text(vm.playerInfo?.video.title ?? video.title)
                        .font(DesignTokens.Typography.headline)
                        .foregroundStyle(DesignTokens.Overlay.onMediaText)
                        .lineLimit(1)
                        .accessibilityIdentifier(AccessibilityID.Player.titleLabel)
                    let channelId = vm.playerInfo?.video.channelId ?? video.channelId
                    let channelTitle = vm.playerInfo?.video.channelTitle ?? video.channelTitle
                    #if os(tvOS)
                    tvOverlayControl(
                        highlighted: highlightedControl == .channel,
                        scale: 1.5,
                        shadowRadius: 12,
                        identifier: AccessibilityID.Player.channelName,
                        enabled: channelId?.isEmpty == false
                    ) {
                        Text(channelTitle)
                            .font(DesignTokens.Typography.subheadline)
                            .foregroundStyle(DesignTokens.Overlay.onMediaText(opacity: 0.8))
                            .lineLimit(1)
                    }
                    .accessibilityLabel(channelTitle)
                    #else
                    Button {
                        guard let cid = channelId, !cid.isEmpty else { return }
                        #if os(iOS)
                        // PlayerView is presented via fullScreenCover — there is no
                        // NavigationStack, so setting channelDestination is a no-op.
                        // Post the shared notification instead (same path as VideoCardView),
                        // then dismiss the player so the parent can push ChannelView.
                        NotificationCenter.default.post(
                            name: .openChannel,
                            object: nil,
                            userInfo: ["channelId": cid]
                        )
                        dismiss()
                        #else
                        channelDestination = ChannelDestination(channelId: cid)
                        #endif
                    } label: {
                        Text(channelTitle)
                            .font(DesignTokens.Typography.subheadline)
                            .foregroundStyle(DesignTokens.Overlay.onMediaText(opacity: 0.8))
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(channelTitle)
                    .accessibilityHint("Open channel")
                    .accessibilityIdentifier(AccessibilityID.Player.channelName)
                    .disabled(channelId == nil || channelId?.isEmpty == true)
                    #endif
                }
                Spacer()
                #if os(iOS)
                // Picture-in-Picture button — shown when PiP is enabled in settings and supported on this device
                if store.settings.pipEnabled, let pip = pipController {
                    Button {
                        if isPiPActive {
                            pip.stopPictureInPicture()
                        } else {
                            pip.startPictureInPicture()
                        }
                    } label: {
                        Image(systemName: isPiPActive ? "pip.exit" : "pip.enter")
                            .font(.system(size: barIconGlyphSize * controlScale))
                            .foregroundStyle(DesignTokens.Overlay.onMediaText)
                            .padding(8)
                            .background(DesignTokens.Overlay.mediaScrim(opacity: 0.4))
                            .clipShape(Circle())
                            .frame(
                                minWidth: DesignTokens.Layout.minTapTarget,
                                minHeight: DesignTokens.Layout.minTapTarget
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        isPiPActive
                            ? Text("Exit Picture in Picture") : Text("Enter Picture in Picture")
                    )
                    .accessibilityValue(isPiPActive ? Text("Active") : Text("Inactive"))
                    .accessibilityIdentifier(AccessibilityID.Player.pipButton)
                }
                // AirPlay route picker — 44 pt hit target so it is reliable on Lock Screen
                // return / one-handed use and stays visible alongside PiP/more controls.
                AirPlayRoutePickerView()
                    .frame(
                        width: DesignTokens.Layout.minTapTarget,
                        height: DesignTokens.Layout.minTapTarget
                    )
                    .accessibilityIdentifier(AccessibilityID.Player.airPlayButton)
                    .accessibilityLabel("AirPlay")
                #endif
                // Share / Download menu
                #if os(tvOS)
                tvOverlayControl(
                    highlighted: highlightedControl == .more,
                    scale: 1.5,
                    shadowRadius: 12,
                    identifier: AccessibilityID.Player.moreButton,
                    width: 64,
                    height: 64
                ) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: barIconGlyphSize * controlScale))
                        .foregroundStyle(DesignTokens.Overlay.onMediaText)
                }
                .accessibilityLabel("More")
                #else
                Button {
                    controlsLog.notice(
                        "[menu] ... button tapped — controlsVisible=\(vm.controlsVisible) showMoreMenu=\(showMoreMenu)")
                    showMoreMenu = true
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: barIconGlyphSize * controlScale))
                        .foregroundStyle(DesignTokens.Overlay.onMediaText)
                        .padding(8)
                        .background(DesignTokens.Overlay.mediaScrim(opacity: 0.4))
                        .clipShape(Circle())
                        .frame(
                            minWidth: DesignTokens.Layout.minTapTarget,
                            minHeight: DesignTokens.Layout.minTapTarget
                        )
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More")
                .accessibilityIdentifier(AccessibilityID.Player.moreButton)
                .buttonStyle(.plain)
                #endif
            }
            .padding(.horizontal, 20)
            #if os(tvOS)
            .padding(.top, 0)
            #else
            .padding(.top, max(safeAreaInsets.top, 20))
            #endif

            Spacer()

            // Centre: rewind / play-pause / forward
            HStack(spacing: 40) {
                #if os(tvOS)
                seekButton(
                    symbol: "gobackward.\(store.settings.seekBackSeconds)",
                    seconds: -Double(store.settings.seekBackSeconds),
                    tvHighlighted: highlightedControl == .seekBack)
                #else
                seekButton(
                    symbol: "gobackward.\(store.settings.seekBackSeconds)",
                    seconds: -Double(store.settings.seekBackSeconds))
                #endif
                playPauseButton
                #if os(tvOS)
                seekButton(
                    symbol: "goforward.\(store.settings.seekForwardSeconds)",
                    seconds: Double(store.settings.seekForwardSeconds),
                    tvHighlighted: highlightedControl == .seekForward)
                #else
                seekButton(
                    symbol: "goforward.\(store.settings.seekForwardSeconds)",
                    seconds: Double(store.settings.seekForwardSeconds))
                #endif
            }
            .disabled(vm.isLoading)
            .opacity(vm.isLoading ? 0.3 : 1)

            Spacer()

            // Bottom: progress bar + prev/next
            VStack(spacing: 8) {
                // Current chapter title — shown whenever chapters are available
                if let chapter = vm.currentChapter {
                    Text(chapter.title)
                        .font(DesignTokens.Typography.caption.weight(.medium))
                        .foregroundStyle(DesignTokens.Overlay.onMediaText(opacity: 0.9))
                        .padding(.horizontal, 20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(.opacity)
                        .animation(
                            DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeInOut(duration: 0.2)),
                            value: chapter.title)
                }
                progressBar
                #if !os(tvOS)
                quickAccessButtonRow
                #endif
                HStack {
                    // Previous video button
                    #if os(tvOS)
                    tvOverlayControl(
                        highlighted: highlightedControl == .prevVideo,
                        scale: 1.55,
                        shadowRadius: 14,
                        identifier: AccessibilityID.Player.prevButton,
                        enabled: vm.hasPrevious && !vm.isLoading,
                        width: 64,
                        height: 64
                    ) {
                        Image(systemName: AppSymbol.previousTrack)
                            .font(.system(size: barIconGlyphSize * controlScale))
                            .foregroundStyle(
                                vm.hasPrevious && !vm.isLoading
                                    ? DesignTokens.Overlay.onMediaText : DesignTokens.Overlay.onMediaText(opacity: 0.3))
                    }
                    .accessibilityLabel("Previous video")
                    #else
                    Button {
                        vm.playPrevious()
                    } label: {
                        Image(systemName: AppSymbol.previousTrack)
                            .font(.system(size: barIconGlyphSize * controlScale))
                            .foregroundStyle(
                                vm.hasPrevious && !vm.isLoading
                                    ? DesignTokens.Overlay.onMediaText : DesignTokens.Overlay.onMediaText(opacity: 0.3)
                            )
                            #if os(iOS)
                        .padding(8)
                        .background(DesignTokens.Overlay.mediaScrim(opacity: 0.4))
                        .clipShape(Circle())
                        .frame(
                            minWidth: DesignTokens.Layout.minTapTarget,
                            minHeight: DesignTokens.Layout.minTapTarget
                        )
                        .contentShape(Rectangle())
                            #endif
                    }
                    .buttonStyle(.plain)
                    .disabled(!vm.hasPrevious || vm.isLoading)
                    .accessibilityLabel("Previous video")
                    .accessibilityIdentifier(AccessibilityID.Player.prevButton)
                    #endif

                    // Previous chapter button — only present when the video has chapters
                    if !vm.chapters.isEmpty {
                        #if os(tvOS)
                        tvOverlayControl(
                            highlighted: highlightedControl == .prevChapter,
                            scale: 1.55,
                            shadowRadius: 14,
                            identifier: AccessibilityID.Player.prevChapterButton,
                            enabled: vm.hasPreviousChapter && !vm.isLoading,
                            width: 64,
                            height: 64
                        ) {
                            Image(systemName: AppSymbol.previousChapter)
                                .font(.system(size: barIconGlyphSize * controlScale))
                                .foregroundStyle(
                                    vm.hasPreviousChapter && !vm.isLoading
                                        ? DesignTokens.Overlay.onMediaText
                                        : DesignTokens.Overlay.onMediaText(opacity: 0.3))
                        }
                        .accessibilityLabel("Previous chapter")
                        .accessibilityValue(
                            Text(
                                vm.chapters
                                    .last(where: {
                                        $0.startTime < (vm.currentChapter?.startTime ?? vm.currentTime)
                                    })?.title ?? ""))
                        #else
                        Button {
                            vm.skipToPreviousChapter()
                        } label: {
                            Image(systemName: AppSymbol.previousChapter)
                                .font(.system(size: barIconGlyphSize * controlScale))
                                .foregroundStyle(
                                    vm.hasPreviousChapter && !vm.isLoading
                                        ? DesignTokens.Overlay.onMediaText
                                        : DesignTokens.Overlay.onMediaText(opacity: 0.3)
                                )
                                .frame(
                                    minWidth: DesignTokens.Layout.minTapTarget,
                                    minHeight: DesignTokens.Layout.minTapTarget
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!vm.hasPreviousChapter || vm.isLoading)
                        .accessibilityLabel("Previous chapter")
                        .accessibilityValue(
                            Text(
                                vm.chapters
                                    .last(where: {
                                        $0.startTime < (vm.currentChapter?.startTime ?? vm.currentTime)
                                    })?.title ?? "")
                        )
                        .accessibilityIdentifier(AccessibilityID.Player.prevChapterButton)
                        #endif
                    }

                    #if !os(tvOS)
                    Text(formatDuration(vm.currentTime))
                        .padding(.leading, 6)
                        .accessibilityIdentifier(AccessibilityID.Player.currentTimeLabel)
                    Spacer()
                    Text(formatDuration(vm.duration))
                        .padding(.trailing, 6)
                        .accessibilityIdentifier(AccessibilityID.Player.durationLabel)
                    #else
                    Spacer()
                    #endif

                    // Next chapter button — only present when the video has chapters
                    if !vm.chapters.isEmpty {
                        #if os(tvOS)
                        tvOverlayControl(
                            highlighted: highlightedControl == .nextChapter,
                            scale: 1.55,
                            shadowRadius: 14,
                            identifier: AccessibilityID.Player.nextChapterButton,
                            enabled: vm.hasNextChapter && !vm.isLoading,
                            width: 64,
                            height: 64
                        ) {
                            Image(systemName: AppSymbol.nextChapter)
                                .font(.system(size: barIconGlyphSize * controlScale))
                                .foregroundStyle(
                                    vm.hasNextChapter && !vm.isLoading
                                        ? DesignTokens.Overlay.onMediaText
                                        : DesignTokens.Overlay.onMediaText(opacity: 0.3))
                        }
                        .accessibilityLabel("Next chapter")
                        .accessibilityValue(
                            Text(
                                vm.chapters
                                    .first(where: {
                                        $0.startTime > (vm.currentChapter?.startTime ?? vm.currentTime)
                                    })?.title ?? ""))
                        #else
                        Button {
                            vm.skipToNextChapter()
                        } label: {
                            Image(systemName: AppSymbol.nextChapter)
                                .font(.system(size: barIconGlyphSize * controlScale))
                                .foregroundStyle(
                                    vm.hasNextChapter && !vm.isLoading
                                        ? DesignTokens.Overlay.onMediaText
                                        : DesignTokens.Overlay.onMediaText(opacity: 0.3)
                                )
                                .frame(
                                    minWidth: DesignTokens.Layout.minTapTarget,
                                    minHeight: DesignTokens.Layout.minTapTarget
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!vm.hasNextChapter || vm.isLoading)
                        .accessibilityLabel("Next chapter")
                        .accessibilityValue(
                            Text(
                                vm.chapters
                                    .first(where: {
                                        $0.startTime > (vm.currentChapter?.startTime ?? vm.currentTime)
                                    })?.title ?? "")
                        )
                        .accessibilityIdentifier(AccessibilityID.Player.nextChapterButton)
                        #endif
                    }

                    #if os(iOS)
                    // Landscape lock button
                    Button {
                        isLandscapeLocked.toggle()
                    } label: {
                        Image(systemName: isLandscapeLocked ? "lock.rotation" : "lock.rotation.open")
                            .font(.system(size: barIconGlyphSize * controlScale))
                            .foregroundStyle(DesignTokens.Overlay.onMediaText)
                            .padding(8)
                            .background(DesignTokens.Overlay.mediaScrim(opacity: 0.4))
                            .clipShape(Circle())
                            .frame(
                                minWidth: DesignTokens.Layout.minTapTarget,
                                minHeight: DesignTokens.Layout.minTapTarget
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        isLandscapeLocked
                            ? Text("Unlock landscape") : Text("Lock landscape")
                    )
                    .accessibilityValue(
                        isLandscapeLocked ? Text("Locked") : Text("Unlocked")
                    )
                    .accessibilityIdentifier(AccessibilityID.Player.landscapeLockButton)

                    // Audio-only button
                    Button {
                        vm.toggleAudioOnlyLive()
                        store.settings.audioOnlyMode = vm.isAudioOnlyMode
                    } label: {
                        Image(systemName: store.settings.audioOnlyMode ? "video" : AppSymbol.audioOnly)
                            .font(.system(size: barIconGlyphSize * controlScale))
                            .foregroundStyle(
                                store.settings.audioOnlyMode ? Color.accentColor : DesignTokens.Overlay.onMediaText
                            )
                            .padding(8)
                            .background(DesignTokens.Overlay.mediaScrim(opacity: 0.4))
                            .clipShape(Circle())
                            .frame(
                                minWidth: DesignTokens.Layout.minTapTarget,
                                minHeight: DesignTokens.Layout.minTapTarget
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Audio only")
                    .accessibilityValue(
                        store.settings.audioOnlyMode ? Text("On") : Text("Off")
                    )
                    .accessibilityIdentifier(AccessibilityID.Player.audioOnlyButton)
                    #endif

                    // Next video button
                    #if os(tvOS)
                    tvOverlayControl(
                        highlighted: highlightedControl == .nextVideo,
                        scale: 1.55,
                        shadowRadius: 14,
                        identifier: AccessibilityID.Player.nextButton,
                        enabled: vm.hasNext,
                        width: 64,
                        height: 64
                    ) {
                        Image(systemName: AppSymbol.nextTrack)
                            .font(.system(size: barIconGlyphSize * controlScale))
                            .foregroundStyle(
                                vm.hasNext
                                    ? DesignTokens.Overlay.onMediaText : DesignTokens.Overlay.onMediaText(opacity: 0.3))
                    }
                    .accessibilityLabel("Next video")
                    #else
                    Button {
                        vm.playNext()
                    } label: {
                        Image(systemName: AppSymbol.nextTrack)
                            .font(.system(size: barIconGlyphSize * controlScale))
                            .foregroundStyle(
                                vm.hasNext
                                    ? DesignTokens.Overlay.onMediaText : DesignTokens.Overlay.onMediaText(opacity: 0.3)
                            )
                            #if os(iOS)
                        .padding(8)
                        .background(DesignTokens.Overlay.mediaScrim(opacity: 0.4))
                        .clipShape(Circle())
                        .frame(
                            minWidth: DesignTokens.Layout.minTapTarget,
                            minHeight: DesignTokens.Layout.minTapTarget
                        )
                        .contentShape(Rectangle())
                            #endif
                    }
                    .buttonStyle(.plain)
                    .disabled(!vm.hasNext)
                    .accessibilityLabel("Next video")
                    .accessibilityIdentifier(AccessibilityID.Player.nextButton)
                    #endif
                }
                .font(DesignTokens.Typography.caption)
                .foregroundStyle(DesignTokens.Overlay.onMediaText(opacity: 0.8))
                #if os(tvOS)
                .padding(.horizontal, 40)
                #else
                .padding(.horizontal, 20)
                #endif
            }
            .padding(.bottom, 20)
        }
        .background(
            LinearGradient(
                colors: [
                    DesignTokens.Overlay.mediaScrim(opacity: 0.6), .clear, .clear,
                    DesignTokens.Overlay.mediaScrim(opacity: 0.6),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .contentShape(Rectangle())
            .onTapGesture {
                controlsLog.notice("[menu] gradient background tap — controlsVisible=\(vm.controlsVisible)")
                vm.toggleControls()
            }
        )
        #if os(tvOS)
        // Controls overlay is not a focus section — the outer view handles all input.
        .onTapGesture { vm.toggleControls() }
        #endif
    }
}

// MARK: - Control element views

extension PlayerControlsOverlay {

    #if os(tvOS)
    /// The outer player routes remote input; labels avoid tvOS 26's forced Liquid Glass button chrome.
    func tvOverlayControl<Content: View>(
        highlighted: Bool,
        scale: CGFloat,
        shadowOpacity: Double = 0.85,
        shadowRadius: CGFloat,
        identifier: String,
        enabled: Bool = true,
        width: CGFloat? = nil,
        height: CGFloat? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .frame(width: width, height: height)
            .scaleEffect(highlighted ? scale : 1)
            .shadow(
                color: highlighted ? DesignTokens.Overlay.onMediaText(opacity: shadowOpacity) : .clear,
                radius: shadowRadius
            )
            .animation(
                DesignTokens.Motion.animation(reduceMotion: reduceMotion, DesignTokens.Motion.focus), value: highlighted
            )
            .disabled(!enabled)
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(identifier)
    }
    #endif

    // MARK: - Play / Pause

    @ViewBuilder
    var playPauseButton: some View {
        #if os(tvOS)
        tvOverlayControl(
            highlighted: highlightedControl == .playPause,
            scale: 1.6,
            shadowOpacity: 0.65,
            shadowRadius: 8,
            identifier: AccessibilityID.Player.playPauseButton,
            width: 88,
            height: 88
        ) {
            playPauseIcon
        }
        .accessibilityLabel(
            vm.videoEnded
                ? Text("Replay") : vm.isPlaying ? Text("Pause") : Text("Play")
        )
        .accessibilityValue(
            vm.videoEnded
                ? Text("Ended") : vm.isPlaying ? Text("Playing") : Text("Paused"))
        #else
        Button {
            vm.togglePlayPause()
        } label: {
            playPauseIcon
                .padding(12)
                .frame(
                    minWidth: DesignTokens.Layout.minTapTarget,
                    minHeight: DesignTokens.Layout.minTapTarget
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .accessibilityLabel(
            vm.videoEnded
                ? Text("Replay") : vm.isPlaying ? Text("Pause") : Text("Play")
        )
        .accessibilityValue(
            vm.videoEnded
                ? Text("Ended") : vm.isPlaying ? Text("Playing") : Text("Paused")
        )
        .accessibilityIdentifier(AccessibilityID.Player.playPauseButton)
        #endif
    }

    var playPauseIcon: some View {
        Image(systemName: vm.videoEnded ? "arrow.counterclockwise" : (vm.isPlaying ? "pause.fill" : "play.fill"))
            .renderingMode(.original)
            .font(.system(size: 42 * controlScale))
            .foregroundStyle(DesignTokens.Overlay.onMediaText)
    }

    // MARK: - Seek buttons

    @ViewBuilder
    func seekButton(symbol: String, seconds: TimeInterval, tvHighlighted: Bool = false) -> some View {
        #if os(tvOS)
        tvOverlayControl(
            highlighted: tvHighlighted,
            scale: 1.55,
            shadowOpacity: 0.6,
            shadowRadius: 7,
            identifier: seconds < 0
                ? AccessibilityID.Player.seekBackButton : AccessibilityID.Player.seekForwardButton,
            width: 72,
            height: 72
        ) {
            seekIcon(symbol: symbol)
        }
        .accessibilityLabel(
            seconds < 0
                ? Text("Seek back \(Int(abs(seconds))) seconds")
                : Text("Seek forward \(Int(abs(seconds))) seconds"))
        #else
        Button {
            vm.seekRelative(seconds: seconds)
        } label: {
            seekIcon(symbol: symbol)
                .padding(12)
                .frame(
                    minWidth: DesignTokens.Layout.minTapTarget,
                    minHeight: DesignTokens.Layout.minTapTarget
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .accessibilityLabel(
            seconds < 0
                ? Text("Seek back \(Int(abs(seconds))) seconds")
                : Text("Seek forward \(Int(abs(seconds))) seconds")
        )
        .accessibilityIdentifier(
            seconds < 0
                ? AccessibilityID.Player.seekBackButton
                : AccessibilityID.Player.seekForwardButton)
        #endif
    }

    func seekIcon(symbol: String) -> some View {
        Image(systemName: symbol)
            .renderingMode(.original)
            .font(.system(size: 28 * controlScale))
            .foregroundStyle(DesignTokens.Overlay.onMediaText)
    }

    // MARK: - Progress bar

    var progressBar: some View {
        #if os(tvOS)
        tvProgressBar
        #else
        iosProgressBar
        #endif
    }

    var iosProgressBar: some View {
        // Wrap in an outer GeometryReader so the highPriorityGesture below can
        // reference the bar's width.  The gesture is placed on the full-height
        // VStack (tooltip row + track row = 60 pt) so any touch in that area —
        // including the 28 pt invisible tooltip strip above the visible bar — will
        // activate the scrub drag.  Previously the gesture was only on the inner
        // 28 pt track ZStack, which meant touches on the empty tooltip row were
        // silently swallowed without triggering the seek.
        GeometryReader { outerGeo in
            let hPad: CGFloat = 20
            let trackW = outerGeo.size.width - hPad * 2

            VStack(spacing: 4) {
                // Tooltip row — always occupies space so layout doesn't jump
                GeometryReader { geo in
                    if vm.isScrubbing && vm.duration > 0 {
                        let fraction = CGFloat(vm.scrubTime / vm.duration)
                        let thumbX = hPad + trackW * fraction
                        let chapterAtScrub = vm.chapters.last(where: { $0.startTime <= vm.scrubTime })
                        let labelW: CGFloat = chapterAtScrub != nil ? min(outerGeo.size.width * 0.5, 180) : 64
                        let clampedX = min(max(thumbX, hPad + labelW / 2), outerGeo.size.width - hPad - labelW / 2)

                        VStack(spacing: 2) {
                            if let chapter = chapterAtScrub {
                                Text(chapter.title)
                                    .font(DesignTokens.Typography.caption2.weight(.medium))
                                    .foregroundStyle(DesignTokens.Overlay.onMediaText(opacity: 0.85))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            Text(formatDuration(vm.scrubTime))
                                .font(DesignTokens.Typography.caption.monospacedDigit())
                                .fontWeight(.semibold)
                                .foregroundStyle(DesignTokens.Overlay.onMediaText)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            DesignTokens.Overlay.mediaScrim(opacity: 0.7), in: RoundedRectangle(cornerRadius: 6)
                        )
                        .frame(width: labelW)
                        .position(x: clampedX, y: geo.size.height / 2)
                    }
                }
                .frame(height: 28)

                // Track + slider row (custom — fully transparent thumb and track)
                GeometryReader { geo in
                    let time = vm.isScrubbing ? vm.scrubTime : vm.currentTime
                    let progress = vm.duration > 0 ? CGFloat(time / vm.duration) : 0
                    let thumbX = hPad + trackW * progress

                    ZStack {
                        // Background track
                        Capsule()
                            .fill(DesignTokens.Overlay.onMediaText(opacity: 0.2))
                            .frame(height: 4)
                            .padding(.horizontal, hPad)

                        // Progress fill
                        HStack(spacing: 0) {
                            Capsule()
                                .fill(Color.red.opacity(0.5))
                                .frame(width: max(thumbX - hPad, 0), height: 4)
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, hPad)

                        // Thumb
                        Circle()
                            .fill(DesignTokens.Overlay.onMediaText(opacity: 0.5))
                            .frame(width: 16, height: 16)
                            .position(x: thumbX, y: geo.size.height / 2)
                    }
                    .overlay(sponsorBlockMarkers)
                    .overlay(chapterMarkers)
                }
                .frame(height: 28)
            }
            .contentShape(Rectangle())
            #if !os(tvOS)
            // highPriorityGesture on the full VStack (tooltip + track, 60 pt total)
            // ensures the seek-bar drag beats any child-view tap gestures (e.g.
            // chapter-marker hit areas) and activates even when the touch lands on
            // the invisible tooltip strip above the visible progress bar.
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let fraction = min(max((value.location.x - hPad) / trackW, 0), 1)
                        if !vm.isScrubbing { vm.beginScrubbing() }
                        vm.updateScrub(to: Double(fraction) * vm.duration)
                    }
                    .onEnded { _ in vm.commitScrub() }
            )
            #endif
        }
        .frame(height: 60)
        .accessibilityLabel("Seek bar")
        .accessibilityValue(
            "\(formatDuration(vm.isScrubbing ? vm.scrubTime : vm.currentTime)) of \(formatDuration(vm.duration))"
        )
        .accessibilityIdentifier(AccessibilityID.Player.progressBar)
    }

    // Chapter tick marks on the progress bar — small white notches at each chapter boundary.
    // Each tick has a 24×44 pt transparent tap area so the user can tap to jump to it.
    var chapterMarkers: some View {
        GeometryReader { geo in
            let hPad: CGFloat = 20
            let trackW = geo.size.width - hPad * 2
            ForEach(vm.chapters) { chapter in
                let x = hPad + trackW * CGFloat(chapter.startTime / max(vm.duration, 1))
                ZStack {
                    // Invisible enlarged hit area
                    Color.clear
                        .frame(width: 24, height: 44)
                    // Visible tick
                    Rectangle()
                        .fill(DesignTokens.Overlay.onMediaText(opacity: 0.85))
                        .frame(width: 2, height: 12)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !vm.isScrubbing else { return }
                    vm.seek(to: chapter.startTime)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(chapter.title)
                .accessibilityValue(Text(formatDuration(chapter.startTime)))
                .accessibilityAddTraits(.isButton)
                .position(x: x, y: geo.size.height / 2)
            }
        }
    }

    // SponsorBlock segment markers on the progress bar
    var sponsorBlockMarkers: some View {
        GeometryReader { geo in
            let hPad: CGFloat = 20
            let trackW = geo.size.width - hPad * 2
            ForEach(vm.sponsorSegments) { seg in
                let x = hPad + trackW * CGFloat(seg.start / max(vm.duration, 1))
                let w = trackW * CGFloat((seg.end - seg.start) / max(vm.duration, 1))
                Rectangle()
                    .fill(seg.category.color.opacity(0.8))
                    .frame(width: max(w, 2), height: 4)
                    .position(x: x + w / 2, y: geo.size.height / 2)
            }
        }
    }
}

// MARK: - Slide transition + toast/error (PlayerView extension)

extension PlayerView {

    // MARK: - Slide transition

    /// Animates the current content off-screen in `direction` (-1 = left, +1 = right),
    /// runs `action` to load the next/previous video, then slides the new content in
    /// from the opposite side.
    func performHorizontalTransition(direction: CGFloat, screenWidth: CGFloat, action: @escaping () -> Void) {
        // Set the re-entry guard synchronously so any concurrent gesture event
        // arriving before the Task runs still sees isTransitioning == true.
        isTransitioning = true
        // Defer ALL SwiftUI state mutations (incl. the initial slide-out animation)
        // into the async Task so none of them execute synchronously inside UIKit's
        // touch-event delivery pass. On iOS 26 the UpdateCycle framework throws when
        // @Observable/@State mutations happen synchronously during event dispatch.
        Task { @MainActor in
            withAnimation(.easeIn(duration: 0.2)) {
                slideOffset = direction * screenWidth
            }
            try? await Task.sleep(for: .milliseconds(220))
            action()  // load new video, clears AVPlayer
            slideOffset = -direction * screenWidth  // snap to opposite side (off-screen)
            withAnimation(.easeOut(duration: 0.25)) {
                slideOffset = 0  // slide new content in
            }
            try? await Task.sleep(for: .milliseconds(270))
            isTransitioning = false
        }
    }

    // MARK: - Toast / error

    var sponsorSkipToast: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                if InterfaceClutterPolicy.showsSponsorToasts(settings: store.settings) {
                    VStack(alignment: .trailing, spacing: 8) {
                        if let seg = vm.recentAutoSkip {
                            undoAutoSkipToast(seg)
                        }
                        if let seg = vm.currentToastSegment {
                            skipToast(seg)
                        }
                    }
                    .padding()
                    .transition(.move(edge: .trailing))
                }
            }
        }
        .animation(.easeInOut, value: vm.currentToastSegment?.id)
        .animation(.easeInOut, value: vm.recentAutoSkip?.id)
    }

    private func skipToast(_ seg: SponsorSegment) -> some View {
        HStack(spacing: 8) {
            reportSegmentButton(seg)
            Button("Skip \(seg.category.displayName)") {
                vm.skipToastSegment()
            }
            .buttonStyle(.borderedProminent)
            .tint(seg.category.color)
            .frame(minHeight: DesignTokens.Layout.minTapTarget)
            .accessibilityLabel("Skip \(seg.category.displayName)")
            #if os(tvOS)
            // When the skip-toast button is focused, D-pad left/right must still
            // seek. Without this modifier the move event is consumed by the button
            // and the ConditionalMoveCommand on the player body never fires
            // (it is intentionally disabled while the toast is active so that the
            // focus engine can see the button). Adding onMoveCommand here gives
            // the button a way to pass the direction through to seeking.
            .onMoveCommand { direction in
                switch direction {
                case .left:
                    vm.seekRelative(seconds: -Double(store.settings.seekBackSeconds))
                case .right:
                    vm.seekRelative(seconds: Double(store.settings.seekForwardSeconds))
                default:
                    break
                }
            }
            .focused($skipToastButtonFocused)
            #endif
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.Player.skipToast)
    }

    private func undoAutoSkipToast(_ seg: SponsorSegment) -> some View {
        HStack(spacing: 8) {
            reportSegmentButton(seg)
            Button("Skipped \(seg.category.displayName) — Undo") {
                vm.undoAutoSkip()
            }
            .buttonStyle(.borderedProminent)
            .tint(seg.category.color)
            .frame(minHeight: DesignTokens.Layout.minTapTarget)
            .accessibilityLabel("Skipped \(seg.category.displayName) — Undo")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.Player.undoAutoSkipToast)
    }

    private func reportSegmentButton(_ seg: SponsorSegment) -> some View {
        Button {
            reportSegment(seg)
        } label: {
            Image(systemName: AppSymbol.flag)
        }
        .buttonStyle(.bordered)
        .frame(
            minWidth: DesignTokens.Layout.minTapTarget,
            minHeight: DesignTokens.Layout.minTapTarget
        )
        .accessibilityLabel("Report Incorrect Segment")
        .accessibilityIdentifier(AccessibilityID.Player.reportSegmentButton)
    }

    private func reportSegment(_ seg: SponsorSegment) {
        Task { @MainActor in
            let ok = await vm.reportIncorrectSegment(seg)
            sponsorReportAlertItem = DownloadAlertItem(
                title: ok ? "Reported" : "Could Not Report",
                message: ok
                    ? "Thanks for the feedback — this segment has been reported to SponsorBlock."
                    : "The report couldn't be sent. Please try again later."
            )
        }
    }

    // Returns true when the error is an IP/VPN block (APIError.ipBlocked).
    // Extracted to a separate function so the Swift type-checker does not have to
    // resolve a closure-in-body pattern while simultaneously inferring `some View`.
    private func isIPBlockError(_ err: Error) -> Bool {
        if let apiError = err as? APIError, case .ipBlocked = apiError { return true }
        return false
    }

    // Returns true when the error requires the user to sign in (APIError.signInRequired).
    // Retrying is futile — show a "Sign In" button instead of "Try Again".
    private func isSignInRequiredError(_ err: Error) -> Bool {
        if let apiError = err as? APIError, case .signInRequired = apiError { return true }
        return false
    }

    @ViewBuilder
    func errorBanner(_ err: Error) -> some View {
        // IP-block errors show a specific message and no retry button — retrying
        // with the same IP will also fail and may extend the YouTube block duration.
        let isIPBlock = isIPBlockError(err)
        let isSignInRequired = isSignInRequiredError(err)
        VStack(spacing: 12) {
            HStack {
                Image(systemName: AppSymbol.warning)
                    .foregroundStyle(.yellow)
                Text(err.localizedDescription)
                    .font(DesignTokens.Typography.callout)
                    .foregroundStyle(DesignTokens.Overlay.onMediaText)
            }
            if !isIPBlock && !isSignInRequired {
                Button {
                    vm.retryLoad()
                } label: {
                    Text("Try Again")
                        .font(DesignTokens.Typography.callout.weight(.semibold))
                        .foregroundStyle(DesignTokens.Overlay.mediaScrim(opacity: 1))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        .background(DesignTokens.Overlay.onMediaText)
                        .clipShape(Capsule())
                }
                .frame(minHeight: DesignTokens.Layout.minTapTarget)
                .accessibilityLabel("Try Again")
                .accessibilityIdentifier(AccessibilityID.Player.retryButton)
            }
            if isSignInRequired {
                SignInButtonView()
            }
        }
        .padding()
        .background(DesignTokens.Overlay.mediaScrim(opacity: 0.75))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding()
        .accessibilityIdentifier(
            isIPBlock ? AccessibilityID.Player.ipBlockBanner : AccessibilityID.Player.errorBanner)
    }
}

#if !os(tvOS)
// MARK: - Quick-access row (iOS and macOS)
//
// Compact pill buttons giving one-tap access to speed, quality, audio track,
// and sleep-timer pickers without opening the 3-dot more menu.
// Surfaced directly below the progress bar as requested in GitHub issue #52.
extension PlayerControlsOverlay {

    @ViewBuilder var quickAccessButtonRow: some View {
        HStack(spacing: 8) {
            quickAccessButton(
                systemImage: "speedometer",
                label: speedLabel,
                accessibilityLabel: "Playback speed, \(speedLabel)",
                accessibilityId: AccessibilityID.Player.quickAccessSpeed
            ) { showSpeedPicker = true }

            if !vm.isAudioOnlyMode {
                quickAccessButton(
                    systemImage: "film.stack",
                    label: qualityLabel,
                    accessibilityLabel: "Video quality, \(qualityLabel)",
                    accessibilityId: AccessibilityID.Player.quickAccessQuality
                ) { showQualityPicker = true }
                .disabled(vm.availableFormats.isEmpty)
                .opacity(vm.availableFormats.isEmpty ? 0.4 : 1)
            }

            if vm.availableAudioTracks.count > 1 {
                quickAccessButton(
                    systemImage: "waveform",
                    label: audioTrackLabel,
                    accessibilityLabel: "Audio track, \(audioTrackLabel)",
                    accessibilityId: AccessibilityID.Player.quickAccessAudioTrack
                ) { showAudioTrackPicker = true }
            }

            quickAccessButton(
                systemImage: "moon.zzz",
                label: sleepTimerLabel,
                accessibilityLabel: "Sleep timer, \(sleepTimerLabel)",
                accessibilityId: AccessibilityID.Player.quickAccessSleepTimer
            ) { showSleepTimerPicker = true }
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.Player.quickAccessRow)
    }

    // MARK: - Quick-access label helpers

    private var speedLabel: String {
        PlaybackSpeedFormatter.shortLabel(for: vm.settings.playbackSpeed)
    }

    private var qualityLabel: String {
        vm.selectedFormat?.qualityLabel
            ?? (vm.pendingQualityLabel.isEmpty ? "Auto" : vm.pendingQualityLabel)
    }

    private var audioTrackLabel: String {
        vm.selectedAudioTrack.map { $0.languageCode } ?? "Auto"
    }

    private var sleepTimerLabel: String {
        vm.sleepTimerCountdownLabel ?? "Off"
    }

    // MARK: - Single pill button

    @ViewBuilder
    private func quickAccessButton(
        systemImage: String,
        label: String,
        accessibilityLabel: String,
        accessibilityId: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(label, systemImage: systemImage)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .font(DesignTokens.Typography.caption.weight(.medium))
                .foregroundStyle(DesignTokens.Overlay.onMediaText)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(DesignTokens.Overlay.onMediaText(opacity: 0.18))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        // Transparent hit-area expansion to 44pt; the visible pill is unchanged.
        .frame(minHeight: DesignTokens.Layout.minTapTarget)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(accessibilityId)
    }
}
#endif

// MARK: - Sign-in button (age-restricted / login-required errors)
//
// Isolated into its own view so the @State sheet-presentation flag lives in a
// dedicated scope.  PlayerControlsOverlay cannot hold its own mutable @State in
// the extension methods where this is used, so we delegate to this tiny helper.
private struct SignInButtonView: View {
    @State private var showSignIn = false

    var body: some View {
        Button {
            showSignIn = true
        } label: {
            Text("Sign In")
                .font(DesignTokens.Typography.callout.weight(.semibold))
                .foregroundStyle(DesignTokens.Overlay.mediaScrim(opacity: 1))
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(DesignTokens.Overlay.onMediaText)
                .clipShape(Capsule())
        }
        .frame(minHeight: DesignTokens.Layout.minTapTarget)
        .accessibilityLabel("Sign In")
        .accessibilityIdentifier(AccessibilityID.Player.signInButton)
        .sheet(isPresented: $showSignIn) { SignInView() }
    }
}
