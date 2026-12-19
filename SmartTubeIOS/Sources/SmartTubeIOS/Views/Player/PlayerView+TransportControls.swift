import AVFoundation
import AVKit
import SmartTubeIOSCore
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

// MARK: - Transport controls (PlayerControlsOverlay)
//
// Extracted mechanically from PlayerView+ControlElements.swift: the centre
// rewind / play-pause / forward row, the bottom row (current chapter title,
// progress bar, prev/next video and chapter buttons, current/duration labels,
// landscape lock and audio-only toggles), and the play-pause / seek /
// progress-bar / chapter-marker / SponsorBlock-marker element views.
// No behaviour, layout or accessibility identifier changed;
// `body` in PlayerView+ControlElements.swift now references
// `centreTransportControls` / `bottomTransportControls` where those rows
// were inlined. The shared tvOS `tvOverlayControl` helper remains in
// PlayerView+ControlElements.swift alongside the shared `controlsLog`.
//
// W12: on iOS/macOS the bottom row renders the user-customized
// `PlayerButtonLayout` (`bottomRowItems`): visible bottom-area buttons in
// configured order, hidden buttons skipped, chapter buttons still guarded
// by chapter availability, and the current/duration time-label segment
// inserted before the first visible trailing button — today's position.
// The centre play/pause + seek row is core transport and always visible.
// tvOS keeps its existing bottom row untouched (fixed focus routes).

extension PlayerControlsOverlay {

    var centreTransportControls: some View {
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
    }

    var bottomTransportControls: some View {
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
                #if os(tvOS)
                // Previous video button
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

                // Previous chapter button — only present when the video has chapters
                if !vm.chapters.isEmpty {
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
                }

                Spacer()

                // Next chapter button — only present when the video has chapters
                if !vm.chapters.isEmpty {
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
                }

                // Next video button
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
                // W12: the iOS/macOS bottom row renders the configured
                // layout — visible bottom-area buttons in order, with the
                // time-label segment inserted per `bottomRowItems`. The
                // default layout is exactly today's row. tvOS above keeps
                // its existing controls untouched (fixed focus routes).
                ForEach(Array(playerButtonLayout.bottomRowItems.enumerated()), id: \.offset) { _, item in
                    bottomRowItem(item)
                }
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

    // MARK: - W12 customizable bottom-row buttons (iOS/macOS)

    /// One item of the layout-driven bottom row. Each button case is
    /// today's non-tvOS button verbatim — same glyph, modifiers, disabled
    /// state, accessibility label/value and identifier — so the default
    /// layout renders exactly as before. Chapter buttons keep their
    /// chapter-availability guard; with no chapters they render nothing
    /// and the time-label segment stays in today's position.
    @ViewBuilder
    func bottomRowItem(_ item: PlayerButtonLayoutBottomItem) -> some View {
        switch item {
        case .timeLabels:
            bottomTimeLabels
        case .button(let button):
            bottomButton(button)
        }
    }

    /// Current-time label, expanding spacer, duration label — today's
    /// structural segment between the bottom row's leading and trailing
    /// buttons, kept as one nested stack so it participates in the row's
    /// layout exactly like the inline segment did.
    var bottomTimeLabels: some View {
        HStack(spacing: 0) {
            Text(formatDuration(vm.currentTime))
                .padding(.leading, 6)
                .accessibilityIdentifier(AccessibilityID.Player.currentTimeLabel)
            Spacer()
            Text(formatDuration(vm.duration))
                .padding(.trailing, 6)
                .accessibilityIdentifier(AccessibilityID.Player.durationLabel)
        }
    }

    @ViewBuilder
    func bottomButton(_ button: PlayerControlButton) -> some View {
        switch button {
        case .previousVideo:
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
        case .previousChapter, .nextChapter:
            bottomChapterButton(button)
        case .landscapeLock, .audioOnly:
            bottomToggleButton(button)
        case .nextVideo:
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
        default:
            // Top-bar buttons never render in the bottom row.
            EmptyView()
        }
    }

    /// The two iOS-only bottom-row toggles (landscape lock, audio-only),
    /// split out of `bottomButton` for length. Bodies verbatim.
    @ViewBuilder
    func bottomToggleButton(_ button: PlayerControlButton) -> some View {
        switch button {
        case .landscapeLock:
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
            #else
            EmptyView()
            #endif
        case .audioOnly:
            #if os(iOS)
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
            #else
            EmptyView()
            #endif
        default:
            EmptyView()
        }
    }

    /// The bottom-row chapter buttons (each guarded by chapter
    /// availability), split out of `bottomButton` for length. Bodies verbatim.
    @ViewBuilder
    func bottomChapterButton(_ button: PlayerControlButton) -> some View {
        switch button {
        case .previousChapter:
            // Previous chapter button — only present when the video has chapters
            if !vm.chapters.isEmpty {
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
            }
        case .nextChapter:
            // Next chapter button — only present when the video has chapters
            if !vm.chapters.isEmpty {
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
            }
        default:
            EmptyView()
        }
    }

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
                let segmentWidth = trackW * CGFloat((seg.end - seg.start) / max(vm.duration, 1))
                Rectangle()
                    .fill(seg.category.color.opacity(0.8))
                    .frame(width: max(segmentWidth, 2), height: 4)
                    .position(x: x + segmentWidth / 2, y: geo.size.height / 2)
            }
        }
    }
}
