import Foundation
import os

// MARK: - CaptionsManager

/// Owns caption state: `availableCaptions`, `selectedCaption`, `currentCaptionCue`,
/// `captionCues`, and `captionFetchTask`. Fully self-contained — no delegate needed.
@MainActor
@Observable
public final class CaptionsManager {

    // MARK: - State

    public var availableCaptions: [CaptionTrack] = []
    public var selectedCaption: CaptionTrack? = nil
    public var currentCaptionCue: CaptionCue? = nil

    // Not observed (task handle, not UI state)
    @ObservationIgnored public var captionCues: [CaptionCue] = []
    @ObservationIgnored public var captionFetchTask: Task<Void, Never>? = nil

    // MARK: - Init

    public init() {}

    // MARK: - Interface

    public func reset() {
        availableCaptions = []
        selectedCaption = nil
        currentCaptionCue = nil
        captionCues = []
        captionFetchTask?.cancel()
        captionFetchTask = nil
    }

    public func cancel() {
        captionFetchTask?.cancel()
        captionFetchTask = nil
    }

    /// Selects a caption track and fetches its VTT cues. Pass `nil` to disable captions.
    /// `currentTime` is captured at call-time to update the cue immediately after fetch.
    public func selectCaption(_ track: CaptionTrack?, currentTime: TimeInterval = 0) {
        selectedCaption = track
        currentCaptionCue = nil
        captionCues = []
        captionFetchTask?.cancel()
        captionFetchTask = nil
        guard let track else { return }
        let timeToApply = currentTime
        captionFetchTask = Task { [weak self] in
            guard let self else { return }
            do {
                let parser = WebVTTParser()
                let cues = try await parser.fetchCues(from: track.baseURL)
                guard !Task.isCancelled else { return }
                self.captionCues = cues
                self.updateCaptionCue(for: timeToApply)
            } catch {
                // Caption fetch failed — leave cues empty
            }
        }
    }

    /// Updates `currentCaptionCue` for the given playback position.
    public func updateCaptionCue(for time: TimeInterval) {
        guard !captionCues.isEmpty else {
            currentCaptionCue = nil
            return
        }
        currentCaptionCue = captionCues.last(where: { $0.startTime <= time && $0.endTime > time })
    }
}

private let captionsLog = Logger(subsystem: appSubsystem, category: "Captions")

// MARK: - Auto-translated caption variants (timedtext `tlang`)

extension CaptionTrack {

    /// Target language of an auto-translated variant, read back from the `tlang`
    /// query item appended to its timedtext URL. `nil` for native tracks — this is
    /// deliberately derived from `baseURL` (the only URL a parsed track retains)
    /// instead of a new stored field, so native tracks parsed by
    /// `InnerTubeAPI+Player` keep their existing shape untouched.
    public var translationLanguageCode: String? {
        URLComponents(url: baseURL, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "tlang" })?.value
    }

    /// Whether this track is a pseudo-track produced by `CaptionTranslation`
    /// (its URL carries a `tlang` parameter) rather than a server-listed track.
    public var isTranslated: Bool {
        translationLanguageCode != nil
    }
}

/// Builds auto-translated caption variants from native timedtext tracks.
///
/// Feasibility (verified against the parsed track shape): `InnerTubeAPI+Player`
/// stores each caption's `baseUrl` verbatim plus `fmt=vtt`. YouTube's timedtext
/// endpoint (`https://www.youtube.com/api/timedtext?...`, see
/// docs/research/yt-dlp.md §11) serves a translation of that same track when
/// `&tlang=<code>` is appended to the `baseUrl`. So a translated variant is a
/// pseudo-`CaptionTrack` whose `baseURL` is the base URL with any existing
/// `tlang` replaced by the target code; every other query item (video id,
/// expiry/signature params, `fmt`) is preserved verbatim.
///
/// Limitations:
/// - The player response's `translationLanguages[]` list is not parsed into
///   `CaptionTrack` (out of scope for this change), so offered targets come from
///   the curated list below, not the server's per-video list. A target the
///   endpoint doesn't actually serve yields no cues; `CaptionsManager` already
///   swallows that fetch failure and leaves captions empty — native tracks are
///   unaffected.
/// - Selection persistence reuses the existing path unchanged:
///   `PlaybackViewModel.selectCaption` stores `preferredCaptionLanguage =
///   track.languageCode`, and a translated variant's `languageCode` is its
///   target language, exactly like a native track in that language.
public enum CaptionTranslation {

    /// Curated fallback target languages, in offer order. Source list: the
    /// languages fixed for V2 caption translation — English plus the major
    /// European languages and Japanese. Device-preferred languages (see
    /// `targetLanguages(preferredLanguages:nativeLanguageCodes:)`) are offered
    /// ahead of these.
    public static let curatedTargetLanguages: [String] = ["en", "nl", "es", "fr", "de", "pt", "it", "ja"]

    /// How many leading `Locale.preferredLanguages` entries seed the target list.
    public static let preferredLanguageLimit = 3

    /// Whether `track`'s URL has the timedtext shape that accepts a `tlang`
    /// translation parameter: a `timedtext` path with a query string, and no
    /// `tlang` already present (an already-translated variant is not a base).
    /// Tracks that fail this check are simply never offered translations —
    /// the picker falls back to native tracks only.
    public static func supportsTranslation(_ track: CaptionTrack) -> Bool {
        guard track.translationLanguageCode == nil else { return false }
        guard track.baseURL.path.lowercased().contains("timedtext") else { return false }
        let items = URLComponents(url: track.baseURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return !items.isEmpty
    }

    /// Ordered, de-duplicated target language base codes (e.g. `nl-NL` → `nl`):
    /// the first `preferredLanguageLimit` entries of `preferredLanguages`
    /// (normally `Locale.preferredLanguages`), then `curatedTargetLanguages`,
    /// skipping any language already available as a native track.
    public static func targetLanguages(preferredLanguages: [String], nativeLanguageCodes: [String]) -> [String] {
        let nativeBases = Set(nativeLanguageCodes.map(baseLanguageCode).filter { !$0.isEmpty })
        var result: [String] = []
        var seen: Set<String> = []
        func appendIfEligible(_ code: String) {
            let base = baseLanguageCode(code)
            guard (2...3).contains(base.count),
                base.allSatisfy({ $0.isLetter }),
                !nativeBases.contains(base),
                seen.insert(base).inserted
            else { return }
            result.append(base)
        }
        for preferred in preferredLanguages.prefix(preferredLanguageLimit) {
            appendIfEligible(preferred)
        }
        for curated in curatedTargetLanguages {
            appendIfEligible(curated)
        }
        return result
    }

    /// Pseudo-track translating `base` into `targetLanguageCode` via `tlang`.
    /// Returns `nil` (logged, caller falls back to native tracks) when the base
    /// URL isn't a translatable timedtext URL, the URL can't be rebuilt, or the
    /// target is the base track's own language. Existing query items — including
    /// any `fmt` value — are preserved; `fmt=vtt` is added only when absent,
    /// mirroring the parser in `InnerTubeAPI+Player`. The display name follows
    /// the existing pattern in `HLSAudioLanguageParser` (language name resolved
    /// through `Locale`) with a "(translated)" suffix; pending central catalog
    /// localisation of that suffix.
    public static func translatedTrack(
        from base: CaptionTrack,
        to targetLanguageCode: String,
        locale: Locale = .current
    ) -> CaptionTrack? {
        let target = targetLanguageCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty, supportsTranslation(base) else { return nil }
        guard baseLanguageCode(target) != baseLanguageCode(base.languageCode) else { return nil }
        guard var components = URLComponents(url: base.baseURL, resolvingAgainstBaseURL: false) else {
            captionsLog.warning(
                "caption translation: unparseable base URL for track \(base.id, privacy: .public)")
            return nil
        }
        var items = components.queryItems ?? []
        items.removeAll { $0.name == "tlang" }
        if !items.contains(where: { $0.name == "fmt" }) {
            items.append(URLQueryItem(name: "fmt", value: "vtt"))
        }
        items.append(URLQueryItem(name: "tlang", value: target))
        components.queryItems = items
        guard let url = components.url else {
            captionsLog.warning(
                "caption translation: could not rebuild URL for track \(base.id, privacy: .public)")
            return nil
        }
        let languageName = locale.localizedString(forLanguageCode: target) ?? target
        return CaptionTrack(
            id: "\(base.id)+tlang.\(target)",
            baseURL: url,
            name: "\(languageName) (translated)",
            languageCode: target,
            isAutoGenerated: base.isAutoGenerated)
    }

    /// Native tracks plus the translated variants derived from them, for picker
    /// presentation. A single base track is used (first manually-authored
    /// translatable track, else first auto-generated one) so each target
    /// language appears at most once. Tracks that are already translated are
    /// kept in the translated group. Pure — no I/O.
    public static func pickerGroups(
        from tracks: [CaptionTrack],
        preferredLanguages: [String] = Locale.preferredLanguages,
        locale: Locale = .current
    ) -> CaptionPickerGroups {
        let native = tracks.filter { !$0.isTranslated }
        let base =
            native.first(where: { supportsTranslation($0) && !$0.isAutoGenerated })
            ?? native.first(where: { supportsTranslation($0) })
        guard let base else {
            if !tracks.isEmpty {
                captionsLog.notice("caption translation: no timedtext track supports tlang — native tracks only")
            }
            return CaptionPickerGroups(native: native, translated: preTranslatedTracks(from: tracks, excluding: []))
        }
        let targets = targetLanguages(
            preferredLanguages: preferredLanguages,
            nativeLanguageCodes: native.map(\.languageCode))
        let generated = targets.compactMap { translatedTrack(from: base, to: $0, locale: locale) }
        return CaptionPickerGroups(
            native: native,
            translated: preTranslatedTracks(from: tracks, excluding: generated))
    }

    /// Convenience for callers that only need the translated variants.
    public static func translatedVariants(
        from tracks: [CaptionTrack],
        preferredLanguages: [String] = Locale.preferredLanguages,
        locale: Locale = .current
    ) -> [CaptionTrack] {
        pickerGroups(from: tracks, preferredLanguages: preferredLanguages, locale: locale).translated
    }

    /// Already-translated tracks present in the input, de-duplicated by target
    /// language against `excluding`, appended after generated variants.
    private static func preTranslatedTracks(from tracks: [CaptionTrack], excluding: [CaptionTrack]) -> [CaptionTrack] {
        var result = excluding
        var seen = Set(excluding.map(\.languageCode))
        for track in tracks where track.isTranslated {
            if seen.insert(track.languageCode).inserted {
                result.append(track)
            }
        }
        return result
    }

    /// Leading BCP-47 subtag lowercased: `en-US` → `en`, `zh_Hans` → `zh`.
    static func baseLanguageCode(_ code: String) -> String {
        code.split(whereSeparator: { $0 == "-" || $0 == "_" })
            .first.map(String.init)?.lowercased() ?? ""
    }
}

// MARK: - Caption picker grouping

/// `CaptionTranslation.pickerGroups` output: native tracks first, then the
/// translated variants derived from them, for grouped picker presentation.
public struct CaptionPickerGroups: Sendable {
    public let native: [CaptionTrack]
    public let translated: [CaptionTrack]

    public init(native: [CaptionTrack], translated: [CaptionTrack]) {
        self.native = native
        self.translated = translated
    }
}
