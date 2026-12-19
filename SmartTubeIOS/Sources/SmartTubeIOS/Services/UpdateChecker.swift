import Foundation
import Observation
import SmartTubeIOSCore
import os

private let updateCheckLog = Logger(subsystem: appSubsystem, category: "UpdateCheck")

// MARK: - UpdateCheckState

/// State of an explicit, user-triggered update check (W12 feature #7).
/// There is deliberately no background/launch state: the checker only runs
/// when `UpdateChecker.check()` is called from the About section.
public enum UpdateCheckState: Equatable, Sendable {
    case idle
    case checking
    case upToDate
    case updateAvailable(version: String, url: URL)
    case failed(message: String)
}

// MARK: - GitHubReleaseInfo

/// Defensive projection of the GitHub "latest release" payload. Fields other
/// than the tag are optional so a partial response still yields a usable
/// release; `draft`/`prerelease` are intentionally not modelled at all (see
/// `UpdateChecker.parseRelease`).
public struct GitHubReleaseInfo: Equatable, Sendable {
    public let tagName: String
    public let name: String?
    public let htmlURL: URL?
    public let publishedAt: String?

    public init(tagName: String, name: String?, htmlURL: URL?, publishedAt: String?) {
        self.tagName = tagName
        self.name = name
        self.htmlURL = htmlURL
        self.publishedAt = publishedAt
    }

    /// Version string derived from `tagName` (leading `v`/`V` stripped), or
    /// `nil` when the tag carries no numeric version.
    public var versionString: String? {
        UpdateChecker.normalizedVersionString(tagName)
    }
}

// MARK: - UpdateChecker

/// Checks GitHub Releases for a newer TufeinTube version and reports it via
/// `state`. Browser-open only: it never downloads or installs anything (the
/// app is sideloaded), and it performs no caching, no background checks and
/// no launch prompts — call `check()` from the About "Check for Updates"
/// button and the result lives only in that view's state.
///
/// Version comparison rules (exactly these, nothing more):
/// - An optional leading `v`/`V` is stripped (`v2.0.1` == `2.0.1`).
/// - The remainder splits on `.` into components; each component contributes
///   its leading run of ASCII digits (`3-beta` contributes `3` — a
///   non-numeric suffix is tolerated and ignored numerically), and a
///   component with no leading digits (including an empty one) counts as 0.
/// - Missing trailing components count as 0 (`2.0` == `2.0.0`).
/// - Components compare numerically, so `1.10` > `1.9`.
/// - A string whose first component has no leading digit (including `""`
///   and a bare `"v"`) is malformed: parsing returns `nil`, comparison
///   returns `nil`, and a check against it ends in `.failed`.
@MainActor
@Observable
public final class UpdateChecker {

    /// GitHub latest-release endpoint for this repository. `/releases/latest`
    /// by definition returns the latest *stable* (non-draft, non-prerelease)
    /// release, which is why draft/prerelease flags need no handling.
    nonisolated public static let latestReleaseURL = URL(
        string: "https://api.github.com/repos/Tufein/TufeinTube/releases/latest")!

    /// Installed short version (`CFBundleShortVersionString`), the baseline
    /// every candidate tag is compared against. Falls back to `0.0.0` so a
    /// missing Info.plist value can never crash the check.
    nonisolated public static var installedVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    public private(set) var state: UpdateCheckState = .idle
    /// Version the latest-release tag is compared against.
    public let currentVersion: String

    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let releaseURL: URL

    public init(
        session: URLSession = .shared,
        currentVersion: String = UpdateChecker.installedVersion,
        releaseURL: URL = UpdateChecker.latestReleaseURL
    ) {
        self.session = session
        self.currentVersion = currentVersion
        self.releaseURL = releaseURL
    }

    public var isChecking: Bool { state == .checking }

    // MARK: - Check

    /// Fetches the latest release and transitions `state` accordingly.
    /// No-op while a check is already running; callers disable their button
    /// during `.checking` as well.
    public func check() async {
        guard state != .checking else { return }
        state = .checking
        updateCheckLog.notice("update check started")

        do {
            var request = URLRequest(url: releaseURL)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.timeoutInterval = 15
            let (data, response) = try await session.data(for: request)

            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                updateCheckLog.error("update check failed with HTTP status \(code, privacy: .public)")
                state = .failed(
                    message: "Could not check for updates (HTTP \(code)). Please try again.")
                return
            }

            guard let release = Self.parseRelease(data),
                let latestVersion = release.versionString,
                Self.parseVersionComponents(currentVersion) != nil
            else {
                updateCheckLog.error("update check failed: unexpected release data")
                state = .failed(
                    message: "The latest release information was unexpected. Please try again.")
                return
            }

            if Self.isNewerVersion(latestVersion, than: currentVersion) {
                guard let url = release.htmlURL ?? Self.fallbackReleaseURL(tag: release.tagName) else {
                    updateCheckLog.error("update check failed: no release URL")
                    state = .failed(
                        message: "The latest release information was unexpected. Please try again.")
                    return
                }
                updateCheckLog.notice("update check finished: update available")
                state = .updateAvailable(version: latestVersion, url: url)
            } else {
                updateCheckLog.notice("update check finished: up to date")
                state = .upToDate
            }
        } catch is CancellationError {
            if state == .checking { state = .idle }
            updateCheckLog.notice("update check cancelled")
        } catch {
            updateCheckLog.error("update check failed")
            state = .failed(message: "Could not check for updates. Please try again.")
        }
    }

    // MARK: - Parsing (defensive)

    /// Parses a GitHub latest-release payload. Missing or wrongly-typed
    /// optional fields (`name`, `html_url`, `published_at`) degrade to `nil`
    /// instead of failing the whole parse; only a missing/empty `tag_name`
    /// (or a non-object payload) makes the release unusable and returns `nil`.
    /// `draft`/`prerelease` fields are ignored by design: the
    /// `/releases/latest` endpoint never returns drafts or prereleases, so
    /// reacting to them would only add a way to misread a stable release.
    nonisolated public static func parseRelease(_ data: Data) -> GitHubReleaseInfo? {
        guard let object = try? JSONSerialization.jsonObject(with: data),
            let json = object as? [String: Any]
        else { return nil }

        func cleanString(_ value: Any?) -> String? {
            guard let string = value as? String else { return nil }
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        guard let tagName = cleanString(json["tag_name"]) else { return nil }
        // Only absolute http(s) URLs with a host are usable release links;
        // anything else degrades to the tag-page fallback in `check()`.
        let htmlURL = cleanString(json["html_url"]).flatMap { string -> URL? in
            guard let url = URL(string: string),
                let scheme = url.scheme?.lowercased(),
                scheme == "http" || scheme == "https",
                url.host != nil
            else { return nil }
            return url
        }
        return GitHubReleaseInfo(
            tagName: tagName,
            name: cleanString(json["name"]),
            htmlURL: htmlURL,
            publishedAt: cleanString(json["published_at"])
        )
    }

    /// Release-page URL used when the payload carries no usable `html_url`.
    nonisolated static func fallbackReleaseURL(tag: String) -> URL? {
        guard let encoded = tag.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }
        return URL(string: "https://github.com/Tufein/TufeinTube/releases/tag/\(encoded)")
    }

    // MARK: - Version comparison

    /// Tag with surrounding whitespace and an optional leading `v`/`V`
    /// removed, or `nil` when the result carries no numeric version.
    nonisolated public static func normalizedVersionString(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") {
            text.removeFirst()
        }
        guard parseVersionComponents(text) != nil else { return nil }
        return text
    }

    /// Numeric components of a version string per the rules documented on
    /// `UpdateChecker`, or `nil` when malformed (no leading digit in the
    /// first component).
    nonisolated public static func parseVersionComponents(_ raw: String) -> [Int]? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") {
            text.removeFirst()
        }
        guard !text.isEmpty else { return nil }

        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard let first = parts.first, first.first.map(Self.isASCIIDigit) == true else {
            return nil
        }
        return parts.map { part in
            let digits = part.prefix { Self.isASCIIDigit($0) }
            guard !digits.isEmpty else { return 0 }
            // Non-numeric suffixes stop the digit run above; a digit run too
            // large for `Int` saturates instead of failing the whole version.
            return Int(String(digits)) ?? .max
        }
    }

    /// Three-way comparison per the documented rules (missing components
    /// count as 0), or `nil` when either side is malformed.
    nonisolated public static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult? {
        guard let left = parseVersionComponents(lhs),
            let right = parseVersionComponents(rhs)
        else { return nil }

        for index in 0..<max(left.count, right.count) {
            let leftValue = index < left.count ? left[index] : 0
            let rightValue = index < right.count ? right[index] : 0
            if leftValue != rightValue {
                return leftValue < rightValue ? .orderedAscending : .orderedDescending
            }
        }
        return .orderedSame
    }

    /// Whether `candidate` is strictly newer than `installed`. Malformed
    /// input on either side is never "newer".
    nonisolated public static func isNewerVersion(_ candidate: String, than installed: String) -> Bool {
        compareVersions(candidate, installed) == .orderedDescending
    }

    nonisolated private static func isASCIIDigit(_ character: Character) -> Bool {
        ("0"..."9").contains(character)
    }
}
