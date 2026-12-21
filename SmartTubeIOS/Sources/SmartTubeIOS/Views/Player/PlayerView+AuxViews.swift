import AVFoundation
import SmartTubeIOSCore
import SwiftUI

// MARK: - Self-contained auxiliary views used by PlayerView
//
// Extracted from PlayerView.swift to keep that file under 1 000 lines.

// MARK: - StatsForNerdsOverlay

struct StatsForNerdsOverlay: View {
    let snapshot: StatsForNerdsSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            row("Video ID", snapshot.videoId)
            row(
                "Resolution",
                snapshot.fps > 0
                    ? "\(snapshot.displayResolution) @ \(snapshot.fps) fps"
                    : snapshot.displayResolution)
            if !snapshot.pendingQualityLabel.isEmpty {
                identifiedRow(
                    "Selected", snapshot.pendingQualityLabel,
                    valueId: AccessibilityID.Player.statsSelectedQuality)
            }
            row("Codec", snapshot.codec)
            row("Nominal Bitrate", snapshot.nominalBitrate)
            row("Connection Speed", snapshot.observedBitrate)
            row("Dropped Frames", "\(snapshot.droppedFrames)")
            row("Stalls", "\(snapshot.stalls)")
            Divider().background(DesignTokens.Overlay.onMediaText(opacity: 0.2)).padding(.vertical, 2)
            row("TTP (low-q)", snapshot.timeToPlayMs > 0 ? "\(snapshot.timeToPlayMs) ms" : "—")
            row("TTP (hi-q)", snapshot.timeToHighQualityMs > 0 ? "\(snapshot.timeToHighQualityMs) ms" : "—")
            row("Stream Type", snapshot.streamType.isEmpty ? "—" : snapshot.streamType)
            row("Cache", snapshot.cacheStatus.isEmpty ? "—" : snapshot.cacheStatus)
            smallRow("Stream URL", snapshot.streamURL.isEmpty ? "—" : snapshot.streamURL)
            Divider().background(DesignTokens.Overlay.onMediaText(opacity: 0.2)).padding(.vertical, 2)
            row("Report ID", snapshot.reportID)
            Text("Two-finger tap to dismiss  ·  Quote Report ID when sending diagnostics")
                .foregroundStyle(DesignTokens.Overlay.onMediaText(opacity: 0.4))
                .font(DesignTokens.Typography.caption2).fontDesign(.monospaced)
                .padding(.top, 4)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(DesignTokens.Overlay.mediaScrim(opacity: 0.72))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 20)
        .padding(.top, 30)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }

    private func row(_ key: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(key)
                .foregroundStyle(DesignTokens.Overlay.onMediaText(opacity: 0.55))
                .frame(minWidth: 130, alignment: .leading)
            Text(value.isEmpty ? "—" : value)
                .foregroundStyle(DesignTokens.Overlay.onMediaText)
        }
        .font(DesignTokens.Typography.caption).fontDesign(.monospaced)
    }

    private func smallRow(_ key: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(key)
                .foregroundStyle(DesignTokens.Overlay.onMediaText(opacity: 0.55))
                .frame(minWidth: 130, alignment: .leading)
            Text(value.isEmpty ? "—" : value)
                .foregroundStyle(DesignTokens.Overlay.onMediaText(opacity: 0.8))
        }
        .font(DesignTokens.Typography.caption2).fontDesign(.monospaced)
    }

    /// Like `row` but applies an accessibility identifier to the value text,
    /// allowing XCUITest to locate it directly by identifier.
    private func identifiedRow(_ key: String, _ value: String, valueId: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(key)
                .foregroundStyle(DesignTokens.Overlay.onMediaText(opacity: 0.55))
                .frame(minWidth: 130, alignment: .leading)
            Text(value.isEmpty ? "—" : value)
                .foregroundStyle(DesignTokens.Overlay.onMediaText)
                .accessibilityIdentifier(valueId)
        }
        .font(DesignTokens.Typography.caption).fontDesign(.monospaced)
    }
}

// MARK: - RelatedVideosView

struct RelatedVideosView: View {
    let videos: [Video]
    let onSelect: (Video) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(videos) { video in
                    VideoCardView(video: video, compact: true)
                        .padding(.horizontal)
                        .onTapGesture { onSelect(video) }
                }
            }
        }
    }
}

// MARK: - CommentRowView

struct CommentRowView: View {
    let comment: Comment
    var onToggleLike: (() -> Void)? = nil
    var onToggleDislike: (() -> Void)? = nil
    var isLikeUpdating: Bool = false
    // swiftlint:disable implicit_optional_initialization
    /// YT-06 action callbacks, wired by call sites to
    /// `CommentsController`'s guarded edit/delete/pin methods. The action
    /// menu itself is shown only when the server supplied the matching
    /// token (above `Comment.canEdit`/`canDelete`/`canPin`); with no token
    /// the row renders exactly as before.
    var onEditComment: (() -> Void)? = nil
    var onDeleteComment: (() -> Void)? = nil
    var onPinComment: (() -> Void)? = nil
    /// W18: when a call site passes its comments controller + video id, the
    /// row shows the same inline Translate / Show original controls the
    /// comments overlay renders (W17), driven by the controller's
    /// per-comment translation state. Nil (the default, and what the
    /// overlay passes — it renders its own controls below the row) hides
    /// the controls entirely, so existing surfaces render exactly as before.
    var commentsController: CommentsController?
    var videoId: String?
    // swiftlint:enable implicit_optional_initialization

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            AsyncImage(url: comment.authorAvatarURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Circle().fill(Color.secondary.opacity(0.3))
            }
            .frame(width: 36, height: 36)
            .clipShape(Circle())

            VStack(alignment: .leading, spacing: 4) {
                if comment.isPinned {
                    HStack(spacing: 4) {
                        Image(systemName: AppSymbol.pin)
                            .font(DesignTokens.Typography.caption2)
                        Text("Pinned")
                            .font(DesignTokens.Typography.caption2Semibold)
                    }
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text("Pinned comment"))
                    .accessibilityIdentifier(AccessibilityID.Comments.pinnedBadge(comment.id))
                }
                HStack(spacing: 6) {
                    Text(comment.author)
                        .font(DesignTokens.Typography.caption)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                    if comment.isCreator {
                        Text("Creator")
                            .font(DesignTokens.Typography.caption2Semibold)
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                            .accessibilityLabel(Text("Creator"))
                            .accessibilityIdentifier(AccessibilityID.Comments.creatorBadge(comment.id))
                    }
                    if comment.isHearted {
                        HStack(spacing: 3) {
                            Image(systemName: AppSymbol.heart)
                                .font(DesignTokens.Typography.caption2)
                            Text("Hearted")
                                .font(DesignTokens.Typography.caption2Semibold)
                        }
                        .foregroundStyle(Color.pink)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(Text("Hearted by creator"))
                        .accessibilityIdentifier(AccessibilityID.Comments.heartedBadge(comment.id))
                    }
                    Text(comment.publishedTime)
                        .font(DesignTokens.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if showsActionMenu {
                        Spacer()
                        actionMenu
                    }
                }
                Text(timestampLinkedAttributedString(comment.text))
                    .font(DesignTokens.Typography.callout)
                likeRow
                translationRow
            }
        }
    }

    /// YT-06: the ellipsis menu exists only when the server handed us a real
    /// action token — Edit/Delete additionally require an own comment.
    private var showsActionMenu: Bool {
        comment.canEdit || comment.canDelete || comment.canPin
    }

    @ViewBuilder private var actionMenu: some View {
        Menu {
            if comment.canEdit {
                Button {
                    onEditComment?()
                } label: {
                    Text("Edit")
                }
                .disabled(onEditComment == nil)
                .accessibilityIdentifier(AccessibilityID.Comments.editButton(comment.id))
                .accessibilityLabel(Text("Edit comment"))
            }
            if comment.canDelete {
                Button(role: .destructive) {
                    onDeleteComment?()
                } label: {
                    Text("Delete")
                }
                .disabled(onDeleteComment == nil)
                .accessibilityIdentifier(AccessibilityID.Comments.deleteButton(comment.id))
                .accessibilityLabel(Text("Delete comment"))
            }
            if comment.canPin {
                // Pin/unpin has no verified endpoint shape (W10): call sites
                // never pass `onPinComment`, so this stays disabled.
                Button {
                    onPinComment?()
                } label: {
                    Text(comment.isPinned ? "Unpin" : "Pin")
                }
                .disabled(onPinComment == nil)
                .accessibilityIdentifier(AccessibilityID.Comments.pinButton(comment.id))
                .accessibilityLabel(Text(comment.isPinned ? "Unpin comment" : "Pin comment"))
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(DesignTokens.Typography.callout)
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Comment actions"))
        .accessibilityIdentifier(AccessibilityID.Comments.actionMenuButton(comment.id))
    }

    @ViewBuilder private var likeRow: some View {
        HStack(spacing: 14) {
            likeControl
            dislikeControl
        }
    }

    @ViewBuilder private var likeControl: some View {
        if let onToggleLike {
            Button {
                onToggleLike()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: comment.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                        .font(DesignTokens.Typography.caption2)
                    if !comment.likeCount.isEmpty {
                        Text(comment.likeCount)
                            .font(DesignTokens.Typography.caption2)
                    }
                }
                .foregroundStyle(comment.isLiked ? Color.accentColor : Color.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isLikeUpdating)
            .accessibilityIdentifier(AccessibilityID.Comments.likeButton(comment.id))
            .accessibilityLabel(comment.isLiked ? Text("Unlike") : Text("Like"))
            .accessibilityValue(Text(comment.likeCount))
        } else if !comment.likeCount.isEmpty || comment.isLiked {
            HStack(spacing: 4) {
                Image(systemName: comment.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                    .font(DesignTokens.Typography.caption2)
                if !comment.likeCount.isEmpty {
                    Text(comment.likeCount)
                        .font(DesignTokens.Typography.caption2)
                }
            }
            .foregroundStyle(comment.isLiked ? Color.accentColor : Color.secondary)
        }
    }

    @ViewBuilder private var dislikeControl: some View {
        if let onToggleDislike {
            Button {
                onToggleDislike()
            } label: {
                Image(systemName: comment.isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                    .font(DesignTokens.Typography.caption2)
                    .foregroundStyle(comment.isDisliked ? Color.accentColor : Color.secondary)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isLikeUpdating)
            .accessibilityIdentifier(AccessibilityID.Comments.dislikeButton(comment.id))
            .accessibilityLabel(comment.isDisliked ? Text("Undislike") : Text("Dislike"))
        } else if comment.isDisliked {
            Image(systemName: "hand.thumbsdown.fill")
                .font(DesignTokens.Typography.caption2)
                .foregroundStyle(Color.accentColor)
        }
    }

    // MARK: Comment translation (W18)
    //
    // Same affordance the comments overlay renders below each row (W17):
    // the row's own text column already sits after the avatar, so no extra
    // leading padding is needed here (the overlay pads by 46pt because it
    // renders outside the row). Gated by the controller: a translate
    // transport must exist and the comment must have text — there is no
    // server token to gate on (youtubei.js builds type 22 locally).

    /// Which translate affordance a row shows for one comment.
    enum TranslationRowMode: Equatable {
        case hidden
        case translating
        case showOriginal
        case translate(failed: Bool)
    }

    /// Mirrors the overlay's branching exactly: the controls exist only
    /// when the comment can be translated or a translation is showing;
    /// in-flight wins over showing, showing wins over a fresh translate.
    static func translationRowMode(
        canTranslate: Bool,
        isTranslating: Bool,
        isShowingTranslation: Bool,
        hasFailed: Bool
    ) -> TranslationRowMode {
        guard canTranslate || isShowingTranslation else { return .hidden }
        if isTranslating { return .translating }
        if isShowingTranslation { return .showOriginal }
        return .translate(failed: hasFailed)
    }

    /// `en`/`nl`/… from the device locale, for the type-22 action.
    private var translateTargetLanguage: String {
        Locale.current.language.languageCode?.identifier ?? "en"
    }

    @ViewBuilder private var translationRow: some View {
        if let commentsController, let videoId {
            switch Self.translationRowMode(
                canTranslate: commentsController.canTranslate(comment),
                isTranslating: commentsController.isTranslatingComment(comment.id),
                isShowingTranslation: commentsController.isShowingTranslation(comment.id),
                hasFailed: commentsController.hasTranslateFailed(comment.id)
            ) {
            case .hidden:
                EmptyView()
            case .translating:
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(Text("Translating comment"))
                    Text("Translating…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            case .showOriginal:
                Button("Show original") {
                    commentsController.toggleTranslationDisplay(for: comment)
                }
                .font(.caption)
                .buttonStyle(.plain)
                .accessibilityIdentifier(AccessibilityID.Comments.showOriginalButton(comment.id))
            case .translate(let failed):
                HStack(spacing: 8) {
                    Button("Translate") {
                        translateComment(commentsController, videoId: videoId)
                    }
                    .font(.caption)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(AccessibilityID.Comments.translateButton(comment.id))
                    if failed {
                        Text("Couldn't translate")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    /// Sends the type-22 translate through the controller; the row
    /// re-renders from controller state (translated swap on success,
    /// original + failure label on failure — no alert needed).
    private func translateComment(_ controller: CommentsController, videoId: String) {
        Task {
            _ = await controller.translateComment(
                for: comment, videoId: videoId, targetLanguage: translateTargetLanguage)
        }
    }

    private func timestampLinkedAttributedString(_ text: String) -> AttributedString {
        var attributed = AttributedString(text)
        for (range, seconds) in findTimestamps(in: text) {
            guard let attrRange = Range(range, in: attributed) else { continue }
            attributed[attrRange].link = URL(string: "smarttube://seek/\(Int(seconds))")
        }
        return attributed
    }
}

// MARK: - EndCardOverlay

/// Positions YouTube end-screen cards absolutely within the player bounds.
/// Cards are shown only during their `startMs…endMs` window and dismissed when
/// the controls overlay is visible (consistent with official YouTube behaviour).
#if !os(tvOS)
struct EndCardOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let cards: [EndCard]
    let currentTime: TimeInterval
    let onSelect: (EndCard) -> Void

    private var visibleCards: [EndCard] {
        let ms = Int(currentTime * 1000)
        return cards.filter { $0.style == .video && $0.videoId != nil && ms >= $0.startMs && ms <= $0.endMs }
    }

    var body: some View {
        // Self-sizing via an internal GeometryReader avoids passing geo.size from the
        // outer player GeometryReader. Passing geo.size directly and then setting an
        // explicit .frame(width: geo.size.width, height: geo.size.height) here created
        // an AnimatableFrameAttribute that fed back into the outer GR during animations,
        // causing SIGSEGV/SIGBUS crashes at AttributeGraph recursion level 10.
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                ForEach(visibleCards) { card in
                    let cardWidth = card.width / 100 * proxy.size.width
                    let cardHeight = cardWidth / max(card.aspectRatio, 0.1)
                    let x = card.left / 100 * proxy.size.width
                    let y = card.top / 100 * proxy.size.height
                    EndCardButton(card: card, width: cardWidth, height: cardHeight, onSelect: onSelect)
                        .offset(x: x, y: y)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                        .animation(
                            DesignTokens.Motion.animation(reduceMotion: reduceMotion, .easeOut(duration: 0.2)),
                            value: visibleCards.count)
                }
            }
            .allowsHitTesting(!visibleCards.isEmpty)
        }
    }
}

struct EndCardButton: View {
    let card: EndCard
    let width: CGFloat
    let height: CGFloat
    let onSelect: (EndCard) -> Void

    var body: some View {
        Button {
            onSelect(card)
        } label: {
            ZStack(alignment: .bottom) {
                AsyncImage(url: card.thumbnailURL) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    default:
                        Color.gray.opacity(0.4)
                    }
                }
                .frame(width: width, height: height)
                .clipped()

                if !card.title.isEmpty {
                    Text(card.title)
                        .font(DesignTokens.Typography.caption2)
                        .fontWeight(.semibold)
                        .lineLimit(2)
                        .foregroundStyle(DesignTokens.Overlay.onMediaText)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DesignTokens.Overlay.mediaScrim(opacity: 0.65))
                }
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(DesignTokens.Overlay.onMediaText(opacity: 0.4), lineWidth: 1)
            )
            .shadow(color: DesignTokens.Overlay.mediaScrim(opacity: 0.5), radius: 4, x: 0, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("End card: \(card.title)")
    }
}
#endif

// MARK: - AppSettings.VideoGravityMode → AVLayerVideoGravity mapping

extension AppSettings.VideoGravityMode {
    /// W14: both Fit and Fill always show the entire video frame. AVPlayer
    /// uses aspect-fit (letterbox) in both modes; the TOS embed's Fill mode
    /// fills the letterbox area with the ambient backdrop instead of cropping.
    var avGravity: AVLayerVideoGravity {
        .resizeAspect
    }
}

// MARK: - AirPlayRoutePickerView

#if canImport(UIKit)
import UIKit
import AVKit

/// Wraps `AVRoutePickerView` (the iOS AirPlay button) in a SwiftUI-compatible view.
struct AirPlayRoutePickerView: UIViewRepresentable {
    /// Caller-supplied accessibility identifier set directly on the underlying
    /// `AVRoutePickerView` (SwiftUI's modifier would land on the wrapper instead).
    var accessibilityIdentifier: String = AccessibilityID.Player.airPlayButton

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        // UIKit tint for the route picker glyph (on-media) — no SwiftUI token applies.
        picker.tintColor = .white
        picker.activeTintColor = UIColor.systemBlue
        picker.accessibilityIdentifier = accessibilityIdentifier
        picker.isAccessibilityElement = true
        picker.accessibilityTraits = [.button]
        return picker
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        if uiView.accessibilityIdentifier != accessibilityIdentifier {
            uiView.accessibilityIdentifier = accessibilityIdentifier
        }
    }
}
#endif
