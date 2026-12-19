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
