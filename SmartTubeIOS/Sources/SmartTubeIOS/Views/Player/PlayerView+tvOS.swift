import SmartTubeIOSCore
import SwiftUI

// MARK: - PlayerView tvOS extensions
//
// All tvOS-specific logic for PlayerView: the control navigation model,
// the Siri Remote key handlers (tvNextControl / tvActivateControl),
// and the custom tvOS progress bar layout.
// Body modifiers (.focusable, .onMoveCommand, etc.) and stored properties
// (@FocusState, @State highlightedControl) remain in PlayerView.swift because
// Swift does not allow stored properties in extensions.

// MARK: - TVPlayerControl (pure navigation model)
//
// The control enum and its routing table are deliberately outside the
// `#if os(tvOS)` below so the mapping is unit-testable on the macOS host
// (package tests never compile tvOS-only code). The tvOS-only
// `tvNextControl` in the guarded extension delegates here.

extension PlayerView {

    /// Represents each control button in the tvOS overlay.
    /// Navigation between controls is handled in software via
    /// `TVPlayerControlNavigator` rather than SwiftUI's native focus
    /// engine, giving full control over the d-pad routing logic.
    enum TVPlayerControl: Hashable {
        case back, channel, more  // top row
        case seekBack, playPause, seekForward  // centre row
        case prevVideo, prevChapter, nextChapter, nextVideo  // bottom row

        var isTopRow: Bool {
            switch self {
            case .back, .channel, .more: true
            default: false
            }
        }
        var isCenterRow: Bool {
            switch self {
            case .seekBack, .playPause, .seekForward: true
            default: false
            }
        }
    }
}

/// Column-preserving d-pad routing for `PlayerView.TVPlayerControl` (W6 tvOS focus audit).
///
/// Rows are top `[back, channel, more]`, centre `[seekBack, playPause, seekForward]`
/// and bottom `[prevVideo, prevChapter, nextChapter, nextVideo]` (the chapter pair is
/// only rendered when the video has chapters). Vertical moves preserve the column:
/// top↔centre is 1:1, centre→bottom maps by index (`seekBack→prevVideo`,
/// `playPause→prevChapter`/`nextVideo`, `seekForward→nextChapter`/`nextVideo`), and
/// bottom→centre maps `prevVideo→seekBack`, `prevChapter→playPause`,
/// `nextChapter`/`nextVideo→seekForward`.
///
/// `next(...)` additionally skips controls whose activation is a guaranteed no-op
/// (`isEnabled` mirrors the `tvActivateControl` guards; the overlay renders those
/// controls disabled). If every step in the pressed direction is disabled, the
/// current control is returned (highlight stays put) rather than landing on a dead control.
/// Platform-neutral d-pad direction (SwiftUI's `MoveCommandDirection` is
/// unavailable on iOS, so the pure navigator speaks this type instead; the
/// tvOS-only bridge below maps from `MoveCommandDirection`).
enum TVNavigationDirection {
    case left, right, up, down
}

enum TVPlayerControlNavigator {

    typealias Control = PlayerView.TVPlayerControl

    static func next(
        from current: Control,
        direction: TVNavigationDirection,
        hasChapters: Bool,
        isEnabled: (Control) -> Bool
    ) -> Control {
        var candidate = rawNext(from: current, direction: direction, hasChapters: hasChapters)
        var visited: [Control] = [current]
        while candidate != current, !isEnabled(candidate), !visited.contains(candidate) {
            visited.append(candidate)
            candidate = rawNext(from: candidate, direction: direction, hasChapters: hasChapters)
        }
        return candidate == current || isEnabled(candidate) ? candidate : current
    }

    static func rawNext(
        from current: Control,
        direction: TVNavigationDirection,
        hasChapters: Bool
    ) -> Control {
        switch direction {
        case .left:
            switch current {
            case .more: return .channel
            case .channel: return .back
            case .playPause: return .seekBack
            case .seekForward: return .playPause
            case .prevChapter: return .prevVideo
            case .nextChapter: return .prevChapter
            case .nextVideo: return hasChapters ? .nextChapter : .prevVideo
            default: return current
            }
        case .right:
            switch current {
            case .back: return .channel
            case .channel: return .more
            case .seekBack: return .playPause
            case .playPause: return .seekForward
            case .prevVideo: return hasChapters ? .prevChapter : .nextVideo
            case .prevChapter: return .nextChapter
            case .nextChapter: return .nextVideo
            default: return current
            }
        case .up:
            switch current {
            case .seekBack: return .back
            case .playPause: return .channel
            case .seekForward: return .more
            case .prevVideo: return .seekBack
            case .prevChapter: return .playPause
            case .nextChapter, .nextVideo: return .seekForward
            default: return current
            }
        case .down:
            switch current {
            case .back: return .seekBack
            case .channel: return .playPause
            case .more: return .seekForward
            case .seekBack: return .prevVideo
            case .playPause: return hasChapters ? .prevChapter : .nextVideo
            case .seekForward: return hasChapters ? .nextChapter : .nextVideo
            default: return current
            }
        @unknown default: return current
        }
    }
}

#if os(tvOS)

extension TVNavigationDirection {
    /// Maps SwiftUI's tvOS-only `MoveCommandDirection` onto the
    /// platform-neutral direction the pure navigator uses.
    init(_ direction: MoveCommandDirection) {
        switch direction {
        case .left: self = .left
        case .right: self = .right
        case .up: self = .up
        case .down: self = .down
        @unknown default: self = .right
        }
    }
}

// MARK: - ConditionalMoveCommand

/// Conditionally applies `.onMoveCommand`. When `enabled = false` the modifier is
/// completely absent from the view tree (not just a no-op closure), which allows
/// D-pad events to fall through to SwiftUI's native focus engine so it can move
/// focus between buttons inside an overlay's VStack.
///
/// `.onMoveCommand(perform: nil)` is NOT equivalent — it still registers a
/// modifier node in the responder chain and can prevent the focus engine from
/// receiving the event.
struct ConditionalMoveCommand: ViewModifier {
    let enabled: Bool
    let action: (MoveCommandDirection) -> Void

    func body(content: Content) -> some View {
        if enabled {
            content.onMoveCommand(perform: action)
        } else {
            content  // modifier completely absent — D-pad reaches native focus engine
        }
    }
}

extension PlayerView {

    // MARK: - MoreMenuRow

    /// Identifies each focusable row in the more menu overlay.
    /// Navigation is native SwiftUI focus via the `.focused($moreMenuFocusedRow, equals:)`
    /// binding on each row; initial focus is set to `.speed` when the menu opens
    /// (PlayerView+Lifecycle). The case value drives the row's focus highlight.
    enum MoreMenuRow: Hashable {
        case speed, quality, like, dislike, sleepTimer, audioOnly, queueShuffle, captions,
            audioTrack, description, comments, statsForNerds, cancel
    }

    // TVPlayerControl + TVPlayerControlNavigator live above the tvOS guard
    // (pure, host-testable); only the PlayerView glue below is tvOS-only.

    // MARK: - Overlay state

    /// True when any picker or menu overlay is open.
    /// When true, the player yields focus to the overlay so its buttons
    /// are reachable by the Siri Remote.
    var isAnyOverlayVisible: Bool {
        showMoreMenu || showQualityPicker || showSpeedPicker || showSleepTimerPicker || showCaptionPicker
            || showAudioTrackPicker
            || showDescriptionSheet || showCommentsSheet
    }

    /// True while a SponsorBlock skip toast is visible.
    /// Kept separate from `isAnyOverlayVisible` so the `onChange(of: isAnyOverlayVisible)`
    /// handler's `vm.cancelControlsHide()` call is not triggered by the transient toast.
    var isSkipToastActive: Bool {
        vm.currentToastSegment != nil
    }

    // MARK: - Controls navigation

    /// Bridge from SwiftUI's tvOS-only `MoveCommandDirection` to the
    /// platform-neutral `TVNavigationDirection` the pure navigator uses.
    // (declared here, inside the tvOS guard, because the source type only
    // exists on tvOS)

    /// Returns the next control to highlight when the user presses a d-pad direction.
    /// Routing and disabled-control skipping live in the pure
    /// `TVPlayerControlNavigator` (unit-tested on the macOS host); the
    /// `isEnabled` closure mirrors the `tvActivateControl` no-op guards
    /// and the overlay's disabled state (no channel id, no previous/next
    /// video or chapter), so the highlight never rests on a dead control.
    // MARK: - Direction bridge (tvOS only type)

    // (see TVNavigationDirection above; the mapping init lives in the
    // tvOS-only extension below because MoveCommandDirection is tvOS-only)

    func tvNextControl(from current: TVPlayerControl, direction: MoveCommandDirection) -> TVPlayerControl {
        TVPlayerControlNavigator.next(
            from: current,
            direction: TVNavigationDirection(direction),
            hasChapters: !vm.chapters.isEmpty
        ) { control in
            switch control {
            case .channel:
                let channelId = vm.playerInfo?.video.channelId ?? video.channelId
                return channelId?.isEmpty == false
            case .prevVideo: return vm.hasPrevious
            case .prevChapter: return vm.hasPreviousChapter
            case .nextChapter: return vm.hasNextChapter
            case .nextVideo: return vm.hasNext
            case .back, .more, .seekBack, .playPause, .seekForward: return true
            }
        }
    }

    /// Executes the action for the currently highlighted control.
    func tvActivateControl(_ control: TVPlayerControl) {
        let playerLog = CrashlyticsLogger(category: "Player")
        playerLog.notice("[tv] tvActivateControl(\(String(describing: control)))")
        switch control {
        case .back:
            vm.stop()
            withAnimation(.none) { dismiss() }
        case .channel:
            let channelId = vm.playerInfo?.video.channelId ?? video.channelId
            if let cid = channelId, !cid.isEmpty { channelDestination = ChannelDestination(channelId: cid) }
        case .more:
            playerLog.notice("[tv] .more activated — setting showMoreMenu=true")
            showMoreMenu = true
            highlightedControl = nil
        case .seekBack: vm.seekRelative(seconds: -Double(store.settings.seekBackSeconds))
        case .playPause: vm.togglePlayPause()
        case .seekForward: vm.seekRelative(seconds: Double(store.settings.seekForwardSeconds))
        case .prevVideo: if vm.hasPrevious { vm.playPrevious() }
        case .prevChapter: if vm.hasPreviousChapter { vm.skipToPreviousChapter() }
        case .nextChapter: if vm.hasNextChapter { vm.skipToNextChapter() }
        case .nextVideo: if vm.hasNext { vm.playNext() }
        }
    }

}

extension PlayerControlsOverlay {

    // MARK: - tvOS progress bar

    /// Custom progress bar for tvOS: larger thumb, wider padding, bigger time labels.
    /// The iOS variant (`iosProgressBar`) lives in PlayerView+ControlElements.swift.
    var tvProgressBar: some View {
        VStack(spacing: 6) {
            // Scrub time tooltip
            GeometryReader { geo in
                if vm.isScrubbing && vm.duration > 0 {
                    let hPad: CGFloat = 40
                    let trackW = geo.size.width - hPad * 2
                    let fraction = CGFloat(vm.scrubTime / vm.duration)
                    let thumbX = hPad + trackW * fraction
                    let chapterAtScrub = vm.chapters.last(where: { $0.startTime <= vm.scrubTime })
                    let labelW: CGFloat = chapterAtScrub != nil ? min(geo.size.width * 0.45, 220) : 90
                    let clampedX = min(max(thumbX, hPad + labelW / 2), geo.size.width - hPad - labelW / 2)

                    VStack(spacing: 2) {
                        if let chapter = chapterAtScrub {
                            Text(chapter.title)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        Text(formatDuration(vm.scrubTime))
                            .font(.body.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
                    .frame(width: labelW)
                    .position(x: clampedX, y: geo.size.height / 2)
                }
            }
            .frame(height: 36)

            // Track row
            GeometryReader { geo in
                let hPad: CGFloat = 40
                let trackW = geo.size.width - hPad * 2
                let time = vm.isScrubbing ? vm.scrubTime : vm.currentTime
                let progress = vm.duration > 0 ? CGFloat(time / vm.duration) : 0
                let thumbX = hPad + trackW * progress

                ZStack {
                    // Background track
                    Capsule()
                        .fill(Color.white.opacity(0.25))
                        .frame(height: 6)
                        .padding(.horizontal, hPad)

                    // Progress fill
                    HStack(spacing: 0) {
                        Capsule()
                            .fill(Color.red.opacity(0.85))
                            .frame(width: max(thumbX - hPad, 0), height: 6)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, hPad)

                    // Thumb
                    Circle()
                        .fill(Color.white)
                        .frame(width: 22, height: 22)
                        .shadow(color: .black.opacity(0.4), radius: 4)
                        .position(x: thumbX, y: geo.size.height / 2)
                }
                .overlay(sponsorBlockMarkers)
                .overlay(chapterMarkers)
            }
            .frame(height: 36)

            // Time labels
            HStack {
                Text(formatDuration(vm.currentTime))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.leading, 40)
                Spacer()
                Text(formatDuration(vm.duration))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.trailing, 40)
            }
        }
    }
}
#endif
