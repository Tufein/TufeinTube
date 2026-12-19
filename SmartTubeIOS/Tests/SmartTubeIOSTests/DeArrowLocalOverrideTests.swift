import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - DeArrowLocalOverrideTests (V2-dearrow-local)
//
// Covers the on-device per-video override store (persistence, dedupe, cap,
// editor save/clear semantics) and the pure resolution precedence in
// `DeArrowPresentation`: local override > community DeArrow (when enabled)
// > original. No network, no sleeps, isolated UserDefaults suites only.

private func makeDeArrowLocalDefaults() -> (suiteName: String, defaults: UserDefaults) {
    let suiteName = "dearrow-local-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName) ?? .standard
    return (suiteName, defaults)
}

private func deArrowLocalDate(_ seconds: TimeInterval) -> Date {
    Date(timeIntervalSince1970: seconds)
}

// MARK: - Store

@Suite("DeArrowLocalOverrideStore", .serialized)
@MainActor
struct DeArrowLocalOverrideStoreTests {

    @Test("set/get/remove persist across a reloaded store")
    func setGetRemovePersists() {
        let (suiteName, defaults) = makeDeArrowLocalDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DeArrowLocalOverrideStore(defaults: defaults)
        #expect(store.overrides.isEmpty)
        #expect(store.override(for: "vid1") == nil)

        let thumb = URL(string: "https://example.com/thumb.jpg")
        store.set(
            videoId: "vid1", title: "  My Title  ", thumbnailURL: thumb,
            now: deArrowLocalDate(100))
        let saved = store.override(for: "vid1")
        #expect(saved?.title == "My Title")
        #expect(saved?.thumbnailURL?.absoluteString == "https://example.com/thumb.jpg")
        #expect(saved?.updatedAt == deArrowLocalDate(100))
        #expect(store.contains("vid1"))
        #expect(store.count == 1)

        let reloaded = DeArrowLocalOverrideStore(defaults: defaults)
        #expect(reloaded.override(for: "vid1") == saved)
        #expect(reloaded.allOverrides.map(\.videoId) == ["vid1"])

        reloaded.remove(for: "vid1")
        #expect(reloaded.override(for: "vid1") == nil)
        #expect(DeArrowLocalOverrideStore(defaults: defaults).overrides.isEmpty)
    }

    @Test("suiteName convenience initializer reads and writes the isolated suite")
    func suiteNameInitializer() {
        let suiteName = "dearrow-local-suite-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName) }

        let store = DeArrowLocalOverrideStore(suiteName: suiteName)
        store.set(videoId: "v1", title: "Suite Title", thumbnailURL: nil, now: deArrowLocalDate(1))
        #expect(DeArrowLocalOverrideStore(suiteName: suiteName).override(for: "v1")?.title == "Suite Title")
    }

    @Test("empty video IDs are ignored and empty values clear the existing override")
    func emptyVideoIdIgnoredAndEmptySaveClears() {
        let (suiteName, defaults) = makeDeArrowLocalDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DeArrowLocalOverrideStore(defaults: defaults)
        #expect(store.set(videoId: "", title: "Nope", thumbnailURL: nil) == nil)
        #expect(store.set(videoId: "   ", title: "Nope", thumbnailURL: nil) == nil)
        #expect(store.overrides.isEmpty)

        store.set(videoId: "vid", title: "Title", thumbnailURL: nil, now: deArrowLocalDate(1))
        #expect(store.contains("vid"))

        // Editor save with both fields empty is the clear path.
        #expect(store.set(videoId: "vid", title: "  ", thumbnailURL: nil, now: deArrowLocalDate(2)) == nil)
        #expect(!store.contains("vid"))
        #expect(DeArrowLocalOverrideStore(defaults: defaults).overrides.isEmpty)

        // Surrounding whitespace in the ID is trimmed consistently everywhere.
        store.set(videoId: "  spaced  ", title: "Spaced", thumbnailURL: nil, now: deArrowLocalDate(3))
        #expect(store.override(for: "spaced")?.title == "Spaced")
        #expect(store.contains(" spaced "))
        store.remove(for: "  spaced ")
        #expect(store.overrides.isEmpty)
    }

    @Test("setTitle/setThumbnailURL merge with the other field and clear when the last field empties")
    func fieldSettersMergeAndClear() {
        let (suiteName, defaults) = makeDeArrowLocalDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DeArrowLocalOverrideStore(defaults: defaults)
        let thumb = URL(string: "https://example.com/a.jpg")

        store.setTitle("Only Title", for: "vid", now: deArrowLocalDate(1))
        store.setThumbnailURL(thumb, for: "vid", now: deArrowLocalDate(2))
        #expect(store.override(for: "vid")?.title == "Only Title")
        #expect(store.override(for: "vid")?.thumbnailURL?.absoluteString == "https://example.com/a.jpg")
        #expect(store.override(for: "vid")?.updatedAt == deArrowLocalDate(2))

        store.setTitle(nil, for: "vid", now: deArrowLocalDate(3))
        #expect(store.override(for: "vid")?.title == nil)
        #expect(store.override(for: "vid")?.thumbnailURL == thumb)

        store.setThumbnailURL(nil, for: "vid", now: deArrowLocalDate(4))
        #expect(store.override(for: "vid") == nil)
        #expect(store.overrides.isEmpty)
    }

    @Test("updating a video replaces its entry instead of duplicating it")
    func updateDedupesByVideoId() {
        let (suiteName, defaults) = makeDeArrowLocalDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DeArrowLocalOverrideStore(defaults: defaults)
        store.set(videoId: "vid", title: "First", thumbnailURL: nil, now: deArrowLocalDate(1))
        store.set(videoId: "vid", title: "Second", thumbnailURL: nil, now: deArrowLocalDate(2))
        #expect(store.count == 1)
        #expect(store.override(for: "vid")?.title == "Second")
        #expect(DeArrowLocalOverrideStore(defaults: defaults).count == 1)
    }

    @Test("cap evicts the oldest overrides and a refresh makes an entry newest again")
    func capEvictsOldest() {
        let (suiteName, defaults) = makeDeArrowLocalDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(DeArrowLocalOverrideStore.maxOverrides == 500)

        let store = DeArrowLocalOverrideStore(defaults: defaults, maxOverrides: 3)
        for index in 1...5 {
            store.set(
                videoId: "v\(index)", title: "T\(index)", thumbnailURL: nil,
                now: deArrowLocalDate(TimeInterval(index)))
        }
        #expect(store.count == 3)
        #expect(!store.contains("v1"))
        #expect(!store.contains("v2"))
        #expect(store.contains("v3"))
        #expect(store.contains("v4"))
        #expect(store.contains("v5"))
        #expect(store.allOverrides.map(\.videoId) == ["v5", "v4", "v3"])
        #expect(DeArrowLocalOverrideStore(defaults: defaults, maxOverrides: 3).count == 3)

        // Refreshing v3 makes it newest, so the next insert evicts v4 instead.
        store.setTitle("T3-new", for: "v3", now: deArrowLocalDate(100))
        store.set(videoId: "v6", title: "T6", thumbnailURL: nil, now: deArrowLocalDate(101))
        #expect(store.contains("v3"))
        #expect(!store.contains("v4"))
        #expect(store.contains("v5"))
        #expect(store.contains("v6"))
    }

    @Test("loading dedupes duplicate video IDs keeping the newest and drops empty entries")
    func loadDedupesAndDropsEmpty() throws {
        let (suiteName, defaults) = makeDeArrowLocalDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let entries = [
            DeArrowLocalOverride(
                videoId: "dup", title: "Old", thumbnailURL: nil, updatedAt: deArrowLocalDate(1)),
            DeArrowLocalOverride(
                videoId: "dup", title: "New", thumbnailURL: nil, updatedAt: deArrowLocalDate(9)),
            DeArrowLocalOverride(
                videoId: "dup", title: "Middle", thumbnailURL: nil, updatedAt: deArrowLocalDate(5)),
            DeArrowLocalOverride(
                videoId: "empty", title: "   ", thumbnailURL: nil, updatedAt: deArrowLocalDate(10)),
            DeArrowLocalOverride(
                videoId: "", title: "No ID", thumbnailURL: nil, updatedAt: deArrowLocalDate(11)),
        ]
        defaults.set(try JSONEncoder().encode(entries), forKey: DeArrowLocalOverrideStore.defaultsKey)

        let store = DeArrowLocalOverrideStore(defaults: defaults)
        #expect(store.count == 1)
        #expect(store.override(for: "dup")?.title == "New")
        #expect(store.override(for: "dup")?.updatedAt == deArrowLocalDate(9))
    }

    @Test("clear removes every override and the persisted entry")
    func clearRemovesAll() {
        let (suiteName, defaults) = makeDeArrowLocalDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = DeArrowLocalOverrideStore(defaults: defaults)
        store.set(videoId: "a", title: "A", thumbnailURL: nil, now: deArrowLocalDate(1))
        store.set(videoId: "b", title: "B", thumbnailURL: nil, now: deArrowLocalDate(2))
        store.clear()
        #expect(store.overrides.isEmpty)
        #expect(defaults.data(forKey: DeArrowLocalOverrideStore.defaultsKey) == nil)
        #expect(DeArrowLocalOverrideStore(defaults: defaults).overrides.isEmpty)
    }

    @Test("an override round-trips through Codable")
    func codableRoundTrip() throws {
        let override = DeArrowLocalOverride(
            videoId: "vid",
            title: "Round Trip",
            thumbnailURL: URL(string: "https://example.com/t.jpg"),
            updatedAt: deArrowLocalDate(42))
        let data = try JSONEncoder().encode(override)
        let decoded = try JSONDecoder().decode(DeArrowLocalOverride.self, from: data)
        #expect(decoded == override)
        #expect(decoded.id == "vid")
    }
}

// MARK: - Editor pure logic

@Suite("DeArrowLocalOverride editor logic")
struct DeArrowLocalOverrideEditorTests {

    @Test("make trims fields, accepts title-only / thumbnail-only, and nils a fully empty save")
    func makeNormalizesEditorText() {
        let thumbOnly = DeArrowLocalOverride.make(
            videoId: "vid", titleText: "  ",
            thumbnailURLText: " https://example.com/t.jpg ", now: deArrowLocalDate(7))
        #expect(thumbOnly?.title == nil)
        #expect(thumbOnly?.thumbnailURL?.absoluteString == "https://example.com/t.jpg")
        #expect(thumbOnly?.updatedAt == deArrowLocalDate(7))

        let titleOnly = DeArrowLocalOverride.make(
            videoId: "vid", titleText: "  Hello  ", thumbnailURLText: "", now: deArrowLocalDate(8))
        #expect(titleOnly?.title == "Hello")
        #expect(titleOnly?.thumbnailURL == nil)

        #expect(
            DeArrowLocalOverride.make(
                videoId: "vid", titleText: " ", thumbnailURLText: nil) == nil)
        #expect(
            DeArrowLocalOverride.make(
                videoId: "  ", titleText: "Hello", thumbnailURLText: nil) == nil)
    }

    @Test("make drops a thumbnail string that is not an absolute http/https URL")
    func makeDropsInvalidThumbnailURL() {
        let ftp = DeArrowLocalOverride.make(
            videoId: "vid", titleText: "Title", thumbnailURLText: "ftp://example.com/t.jpg")
        #expect(ftp?.title == "Title")
        #expect(ftp?.thumbnailURL == nil)

        let relative = DeArrowLocalOverride.make(
            videoId: "vid", titleText: nil, thumbnailURLText: "example.com/t.jpg")
        #expect(relative == nil)

        let noHost = DeArrowLocalOverride.make(
            videoId: "vid", titleText: nil, thumbnailURLText: "https:///t.jpg")
        #expect(noHost == nil)
    }

    @Test("normalization helpers trim titles and validate thumbnail URLs")
    func normalizationHelpers() {
        #expect(DeArrowLocalOverride.normalizedTitle(nil) == nil)
        #expect(DeArrowLocalOverride.normalizedTitle("  ") == nil)
        #expect(DeArrowLocalOverride.normalizedTitle("  abc\n") == "abc")

        let parsed = DeArrowLocalOverride.thumbnailURL(fromString: "https://example.com/a.jpg")
        #expect(parsed?.absoluteString == "https://example.com/a.jpg")
        #expect(DeArrowLocalOverride.thumbnailURL(fromString: "not a url") == nil)
        #expect(DeArrowLocalOverride.thumbnailURL(fromString: "") == nil)
        #expect(DeArrowLocalOverride.thumbnailURL(fromString: nil) == nil)
        #expect(
            DeArrowLocalOverride.normalizedThumbnailURL(URL(string: "ftp://example.com/a.jpg")) == nil)
    }
}

// MARK: - Resolution precedence

@Suite("DeArrowPresentation local-override precedence")
struct DeArrowLocalResolutionTests {

    private func localOverride(
        title: String?,
        thumbnailURL: URL? = nil
    ) -> DeArrowLocalOverride {
        DeArrowLocalOverride(
            videoId: "vid", title: title, thumbnailURL: thumbnailURL,
            updatedAt: deArrowLocalDate(1))
    }

    @Test("displayTitle precedence: override > community (when enabled) > original")
    func displayTitlePrecedence() {
        let local = localOverride(title: "Mine")
        let branding = DeArrowService.BrandingInfo(title: "Community", thumbnailTimestamp: 30)

        // Override present wins, enabled or not (explicit on-device choice).
        #expect(
            DeArrowPresentation.displayTitle(
                originalTitle: "Original", deArrowTitle: "Community",
                localOverride: local, enabled: true) == "Mine")
        #expect(
            DeArrowPresentation.displayTitle(
                originalTitle: "Original", deArrowTitle: "Community",
                localOverride: local, enabled: false) == "Mine")
        #expect(
            DeArrowPresentation.displayTitle(
                originalTitle: "Original", branding: branding, localOverride: local,
                enabled: true) == "Mine")

        // No override: community only when enabled.
        #expect(
            DeArrowPresentation.displayTitle(
                originalTitle: "Original", deArrowTitle: "Community",
                localOverride: nil, enabled: true) == "Community")
        #expect(
            DeArrowPresentation.displayTitle(
                originalTitle: "Original", deArrowTitle: "Community",
                localOverride: nil, enabled: false) == "Original")
        #expect(
            DeArrowPresentation.displayTitle(
                originalTitle: "Original", branding: branding, localOverride: nil,
                enabled: true) == "Community")
        #expect(
            DeArrowPresentation.displayTitle(
                originalTitle: "Original", branding: nil, localOverride: nil,
                enabled: true) == "Original")

        // Blank/empty values fall through to the next tier.
        #expect(
            DeArrowPresentation.displayTitle(
                originalTitle: "Original", deArrowTitle: "Community",
                localOverride: localOverride(title: "   "), enabled: true) == "Community")
        #expect(
            DeArrowPresentation.displayTitle(
                originalTitle: "Original", deArrowTitle: "",
                localOverride: localOverride(title: nil), enabled: true) == "Original")
        #expect(
            DeArrowPresentation.displayTitle(
                originalTitle: "Original", deArrowTitle: "Community",
                localOverride: localOverride(title: nil), enabled: false) == "Original")
    }

    @Test("thumbnailURL precedence: override > community timestamp (when enabled) > nil")
    func thumbnailURLPrecedence() {
        let local = localOverride(
            title: nil, thumbnailURL: URL(string: "https://example.com/custom.jpg"))
        let branding = DeArrowService.BrandingInfo(title: nil, thumbnailTimestamp: 42.9)

        let enabledOverride = DeArrowPresentation.thumbnailURL(
            videoId: "vid", timestamp: 42.9, enabled: true, localOverride: local)
        #expect(enabledOverride?.absoluteString == "https://example.com/custom.jpg")
        let disabledOverride = DeArrowPresentation.thumbnailURL(
            videoId: "vid", timestamp: 42.9, enabled: false, localOverride: local)
        #expect(disabledOverride?.absoluteString == "https://example.com/custom.jpg")
        let community = DeArrowPresentation.thumbnailURL(
            videoId: "vid", branding: branding, enabled: true, localOverride: nil)
        #expect(community?.absoluteString == "https://i.ytimg.com/vi/vid/42.jpg")
        #expect(
            DeArrowPresentation.thumbnailURL(
                videoId: "vid", branding: branding, enabled: false, localOverride: nil) == nil)
        #expect(
            DeArrowPresentation.thumbnailURL(
                videoId: "vid", timestamp: nil, enabled: true, localOverride: nil) == nil)

        // Title-only override does not block the community thumbnail.
        let titleOnlyOverride = DeArrowPresentation.thumbnailURL(
            videoId: "vid", timestamp: 3, enabled: true,
            localOverride: localOverride(title: "Mine"))
        #expect(titleOnlyOverride?.absoluteString == "https://i.ytimg.com/vi/vid/3.jpg")
    }

    @Test("invalid local thumbnail URLs fall back to the community thumbnail")
    func invalidLocalThumbnailFallsBack() {
        let ftp = DeArrowLocalOverride(
            videoId: "vid", title: nil, thumbnailURL: URL(string: "ftp://example.com/t.jpg"),
            updatedAt: deArrowLocalDate(1))
        #expect(DeArrowPresentation.thumbnailURL(override: ftp) == nil)
        let fallback = DeArrowPresentation.thumbnailURL(
            videoId: "vid", timestamp: 5, enabled: true, localOverride: ftp)
        #expect(fallback?.absoluteString == "https://i.ytimg.com/vi/vid/5.jpg")
        #expect(DeArrowPresentation.localTitle(from: nil) == nil)
        #expect(DeArrowPresentation.thumbnailURL(override: nil) == nil)
    }

    @Test("pre-existing signatures without a local override are unchanged")
    func legacySignaturesUnchanged() {
        #expect(
            DeArrowPresentation.displayTitle(
                originalTitle: "Original", deArrowTitle: "Community", enabled: true) == "Community")
        #expect(
            DeArrowPresentation.displayTitle(
                originalTitle: "Original", deArrowTitle: "Community", enabled: false) == "Original")
        let legacyCommunity = DeArrowPresentation.thumbnailURL(
            videoId: "vid", timestamp: 42.9, enabled: true)
        #expect(legacyCommunity?.absoluteString == "https://i.ytimg.com/vi/vid/42.jpg")
        #expect(
            DeArrowPresentation.thumbnailURL(videoId: "vid", timestamp: 42.9, enabled: false) == nil)
    }
}
