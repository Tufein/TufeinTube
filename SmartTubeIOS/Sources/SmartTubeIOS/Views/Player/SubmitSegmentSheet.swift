import SmartTubeIOSCore
import SwiftUI

// MARK: - SubmitSegmentSheet (V3-sb-submit)
//
// Bottom-panel sheet for submitting a NEW SponsorBlock segment, opened
// from both players' more menus (TOSPlayerView, PlayerView+Lifecycle).
// Rendered as an in-ZStack overlay panel — like TOSSpeedEditorOverlay and
// the comments/description overlays — rather than a UIKit `.sheet`, so
// presenting it never fires the player's onDisappear and tears down
// playback. The player stays visible behind the panel: it can be paused
// and scrubbed while the sheet is open, and "Set Start"/"Set End" (and
// the live "Now" readout) read the player's currentTime through the
// providers at tap/render time.
//
// Accountless by design, mirroring the official client: no sign-in is
// required or offered — SponsorBlock attributes the submission to the
// device's persisted anonymous userID (see SponsorBlockService).
//
// Accessibility identifiers below are literals pending centralization in
// AccessibilityID.swift by the integrator (V3-sb-submit).

struct SubmitSegmentSheet: View {
    let videoID: String
    /// Live player duration (`0` = unknown/live: bounds checks are skipped
    /// and `0` is sent, letting the server fall back to its API duration).
    let durationProvider: () -> TimeInterval
    /// Live player position, read at tap/render time.
    let currentTimeProvider: () -> TimeInterval
    /// `AppSettings.sponsorBlockMinSegmentDuration` from the presenter.
    let minSegmentDuration: TimeInterval
    let onDismiss: () -> Void
    var service = SponsorBlockService()

    @State private var startTime: TimeInterval?
    @State private var endTime: TimeInterval?
    @State private var category: SponsorSegment.Category = .sponsor
    @State private var isSubmitting = false
    @State private var alertItem: DownloadAlertItem?
    /// Success dismisses the sheet when its alert is acknowledged;
    /// failure keeps the sheet open for a retry.
    @State private var dismissOnAlertOK = false

    private var validationError: SponsorBlockSubmissionValidator.ValidationError? {
        guard let startTime, let endTime else { return nil }
        return SponsorBlockSubmissionValidator.validate(
            start: startTime,
            end: endTime,
            category: category,
            duration: durationProvider(),
            minSegmentDuration: minSegmentDuration)
    }

    private var canSubmit: Bool {
        startTime != nil && endTime != nil && validationError == nil && !isSubmitting
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.5)
                .ignoresSafeArea()
                .onTapGesture { dismissIfIdle() }

            VStack(spacing: 0) {
                header
                Divider()
                content
            }
            .frame(maxWidth: 420)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .accessibilityIdentifier(AccessibilityID.SubmitSegment.sheet)
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
        }
        .ignoresSafeArea()
        .alert(item: $alertItem) { item in
            Alert(
                title: Text(item.title),
                message: Text(item.message),
                dismissButton: .default(Text("OK")) {
                    if dismissOnAlertOK { onDismiss() }
                })
        }
    }

    private var header: some View {
        HStack {
            Button(String(localized: "Cancel", bundle: .module)) { dismissIfIdle() }
                .disabled(isSubmitting)
                .accessibilityIdentifier(AccessibilityID.SubmitSegment.cancelButton)
            Spacer()
            Text(String(localized: "Submit Segment", bundle: .module))
                .fontWeight(.semibold)
            Spacer()
            Color.clear.frame(width: 70, height: 44)
        }
        .padding(.horizontal, 4)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            nowRow
            markButtons
            categoryPicker
            feedbackLine
            submitButton
            footnote
        }
        .padding(16)
    }

    /// Live playhead readout. TimelineView re-renders it a few times a
    /// second; the value itself always comes from the player provider.
    private var nowRow: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            HStack(alignment: .firstTextBaseline) {
                Text(String(localized: "Now", bundle: .module))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(timestampText(currentTimeProvider()))
                    .monospacedDigit()
                    .fontWeight(.semibold)
                if durationProvider() > 0 {
                    Text("/ \(timestampText(durationProvider()))")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .font(.body)
        }
    }

    private var markButtons: some View {
        HStack(spacing: 12) {
            markButton(value: startTime, isStart: true)
            markButton(value: endTime, isStart: false)
        }
    }

    private func markButton(value: TimeInterval?, isStart: Bool) -> some View {
        Button {
            setMark(isStart: isStart)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(
                    isStart
                        ? String(localized: "Set Start", bundle: .module)
                        : String(localized: "Set End", bundle: .module)
                )
                .fontWeight(.medium)
                Text(value.map(timestampText) ?? String(localized: "Not set", bundle: .module))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isSubmitting)
        .accessibilityIdentifier(
            isStart ? "submitSegment.setStartButton" : "submitSegment.setEndButton"
        )
        .accessibilityValue(
            Text(value.map(timestampText) ?? String(localized: "Not set", bundle: .module)))
    }

    private var categoryPicker: some View {
        Picker(String(localized: "Category", bundle: .module), selection: $category) {
            ForEach(SponsorSegment.Category.allCases, id: \.self) { cat in
                Text(cat.displayName).tag(cat)
            }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier(AccessibilityID.SubmitSegment.categoryPicker)
        .onChange(of: category) { _, newValue in
            // A highlight is a single moment: collapse End onto Start so
            // the pair stays valid when switching into/out of it.
            if newValue == .poiHighlight, let startTime {
                endTime = startTime
            }
        }
    }

    @ViewBuilder
    private var feedbackLine: some View {
        if let validationError {
            Text(message(for: validationError))
                .font(.caption)
                .foregroundStyle(.red)
                .accessibilityIdentifier(AccessibilityID.SubmitSegment.validationMessage)
        } else if let startTime, let endTime {
            Text(feedbackText(start: startTime, end: endTime))
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier(AccessibilityID.SubmitSegment.validationMessage)
        }
    }

    private var submitButton: some View {
        Button {
            submit()
        } label: {
            HStack(spacing: 8) {
                if isSubmitting {
                    ProgressView()
                }
                Text(
                    isSubmitting
                        ? String(localized: "Submitting…", bundle: .module)
                        : String(localized: "Submit Segment", bundle: .module)
                )
                .fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
        .buttonStyle(.borderedProminent)
        .disabled(!canSubmit)
        .accessibilityIdentifier(AccessibilityID.SubmitSegment.submitButton)
    }

    private var footnote: some View {
        Group {
            if category == .poiHighlight {
                Text(
                    String(
                        localized: "A highlight marks a single moment in the video.",
                        bundle: .module))
            } else {
                Text(
                    String(
                        localized:
                            "SponsorBlock is accountless — segments are attributed to this device.",
                        bundle: .module))
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }

    // MARK: - Actions

    private func setMark(isStart: Bool) {
        let now = max(0, currentTimeProvider())
        if isStart {
            startTime = now
            if category == .poiHighlight { endTime = now }
        } else {
            endTime = now
            if category == .poiHighlight { startTime = now }
        }
    }

    private func dismissIfIdle() {
        guard !isSubmitting else { return }
        onDismiss()
    }

    private func submit() {
        guard let startTime, let endTime, validationError == nil, !isSubmitting else { return }
        isSubmitting = true
        dismissOnAlertOK = false
        Task {
            do {
                _ = try await service.submitSegment(
                    videoID: videoID,
                    start: startTime,
                    end: endTime,
                    category: category,
                    duration: durationProvider(),
                    minSegmentDuration: minSegmentDuration)
                isSubmitting = false
                dismissOnAlertOK = true
                alertItem = DownloadAlertItem(
                    title: String(localized: "Segment Submitted", bundle: .module),
                    message: String(
                        localized: "Thanks — this segment has been submitted to SponsorBlock.",
                        bundle: .module))
            } catch {
                isSubmitting = false
                alertItem = DownloadAlertItem(
                    title: String(localized: "Could Not Submit", bundle: .module),
                    message: failureMessage(for: error))
            }
        }
    }

    // MARK: - Copy

    private func feedbackText(start: TimeInterval, end: TimeInterval) -> String {
        if category == .poiHighlight {
            return String(
                localized: "Highlight at \(timestampText(start))", bundle: .module)
        }
        return String(
            localized:
                "Start \(timestampText(start)) · End \(timestampText(end)) · Length \(timestampText(end - start))",
            bundle: .module)
    }

    private func message(for error: SponsorBlockSubmissionValidator.ValidationError) -> String {
        switch error {
        case .invalidTimes:
            return String(localized: "Invalid timestamps.", bundle: .module)
        case .endNotAfterStart:
            return String(localized: "End must be after start.", bundle: .module)
        case .segmentTooShort(let minimum):
            return String(
                localized: "Segment is too short (minimum \(timestampText(minimum))).",
                bundle: .module)
        case .exceedsDuration:
            return String(localized: "Segment ends after the video ends.", bundle: .module)
        case .highlightNotPoint:
            return String(
                localized: "A highlight marks a single moment.", bundle: .module)
        case .highlightTooEarly(let minimumStart):
            return String(
                localized: "Highlights can't start before \(timestampText(minimumStart)).",
                bundle: .module)
        }
    }

    private func failureMessage(for error: Error) -> String {
        if let validationError = error as? SponsorBlockSubmissionValidator.ValidationError {
            return message(for: validationError)
        }
        if let fetchError = error as? ServiceFetchError,
            case .httpStatus(let code) = fetchError
        {
            switch code {
            case 400:
                return String(
                    localized: "SponsorBlock rejected this segment as invalid.",
                    bundle: .module)
            case 403:
                return String(
                    localized:
                        "SponsorBlock rejected this submission — this category may already be complete for this video.",
                    bundle: .module)
            case 409:
                return String(
                    localized: "This exact segment has already been submitted.",
                    bundle: .module)
            case 429:
                return String(
                    localized: "Too many submissions — please try again later.",
                    bundle: .module)
            default:
                break
            }
        }
        return String(
            localized: "The submission couldn't be sent. Please try again later.",
            bundle: .module)
    }

    private func timestampText(_ seconds: TimeInterval) -> String {
        // Core `formatTimestamp` (tvOS-safe); `TOSPlaybackStats` is
        // `!os(tvOS)`-gated and must not be referenced from this shared sheet.
        formatTimestamp(seconds)
    }
}
