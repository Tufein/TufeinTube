import Foundation
import Testing

@testable import SmartTubeIOSCore

// MARK: - ContentFilterPolicyTests (VX-02)

@Suite("ContentFilterPolicy")
struct ContentFilterPolicyTests {

    private func video(
        id: String = "v",
        title: String = "Title",
        channel: String = "Channel",
        channelId: String? = "UC1",
        description: String? = nil,
        isLive: Bool = false
    ) -> Video {
        Video(
            id: id, title: title, channelTitle: channel, channelId: channelId,
            description: description, isLive: isLive)
    }

    @Test("normalize folds case, diacritics, width and collapses whitespace")
    func normalizeFolding() {
        #expect(ContentFilterPolicy.normalize("  Café   CRÈME\tBrulee ") == "cafe creme brulee")
        #expect(ContentFilterPolicy.normalize("ＦＵＬＬ") == "full")
    }

    @Test("keyword match is case- and diacritic-insensitive across title")
    func keywordTitle() {
        let policy = ContentFilterPolicy(
            contentFiltersEnabled: true, blockedKeywords: ["cafe creme"], blockedChannels: [:], safeModeEnabled: false)
        #expect(policy.shouldHide(video(title: "How to make CAFÉ CRÈME at home")))
        #expect(!policy.shouldHide(video(title: "How to make tea")))
    }

    @Test("keyword matches channel title and description too")
    func keywordChannelAndDescription() {
        let policy = ContentFilterPolicy(
            contentFiltersEnabled: true, blockedKeywords: ["spoiler", "clickbait"], blockedChannels: [:],
            safeModeEnabled: false)
        #expect(policy.shouldHide(video(channel: "Morning SPOILER cast")))
        #expect(policy.shouldHide(video(description: "Contains clickbait thumbnail advice")))
        #expect(!policy.shouldHide(video(title: "Clean", channel: "Clean", description: "Nothing")))
    }

    @Test("blank keywords are ignored")
    func blankKeywordsIgnored() {
        let policy = ContentFilterPolicy(
            contentFiltersEnabled: true, blockedKeywords: ["", "   ", "\n"], blockedChannels: [:],
            safeModeEnabled: false)
        #expect(!policy.hasActiveRules)
        #expect(!policy.shouldHide(video(title: "Anything")))
    }

    @Test("keywords are disabled when contentFiltersEnabled is off")
    func keywordFiltersDisabled() {
        var settings = AppSettings()
        settings.contentFiltersEnabled = false
        settings.blockedKeywords = ["spoiler"]
        let policy = ContentFilterPolicy(settings: settings)
        #expect(!policy.shouldHide(video(title: "Big SPOILER")))
        #expect(!policy.matchesKeyword(in: video(title: "Big SPOILER")))
    }

    @Test("blocked channel id is hidden even when keyword filters are off")
    func blockedChannelById() {
        var settings = AppSettings()
        settings.contentFiltersEnabled = false
        settings.blockedChannels = ["UC_BAD": "Bad Channel"]
        let policy = ContentFilterPolicy(settings: settings)
        #expect(policy.shouldHide(video(channelId: "UC_BAD")))
        #expect(!policy.shouldHide(video(channelId: "UC_GOOD")))
    }

    @Test("blocked channel title is hidden as fallback when channelId is missing")
    func blockedChannelByTitle() {
        var settings = AppSettings()
        settings.blockedChannels = ["UC_BAD": "Café Channel"]
        let policy = ContentFilterPolicy(settings: settings)
        #expect(policy.shouldHide(video(channel: "cafe channel", channelId: nil)))
        #expect(!policy.shouldHide(video(channel: "Other Channel", channelId: nil)))
    }

    @Test("safe mode hides live videos regardless of the keyword filter switch")
    func safeModeHidesLive() {
        var settings = AppSettings()
        settings.safeModeEnabled = true
        settings.contentFiltersEnabled = false
        let policy = ContentFilterPolicy(settings: settings)
        #expect(policy.shouldHide(video(isLive: true)))
        #expect(!policy.shouldHide(video(isLive: false)))
    }

    @Test("filter preserves order and removes matches")
    func filterArray() {
        var settings = AppSettings()
        settings.contentFiltersEnabled = true
        settings.blockedKeywords = ["sponsor"]
        settings.blockedChannels = ["UC_BLOCKED": "Blocked"]
        let policy = ContentFilterPolicy(settings: settings)
        let videos = [
            video(id: "1", title: "Good one"),
            video(id: "2", title: "Sponsored thing"),
            video(id: "3", title: "Good two", channelId: "UC_BLOCKED"),
            video(id: "4", title: "Good three", channelId: "UC_OK"),
        ]
        #expect(policy.filter(videos).map(\.id) == ["1", "4"])
    }

    @Test("inactive policy returns input unchanged")
    func inactivePolicyIsIdentity() {
        let videos = [video(id: "1"), video(id: "2", isLive: true)]
        #expect(ContentFilterPolicy.inactive.filter(videos) == videos)
        #expect(!ContentFilterPolicy.inactive.hasActiveRules)
    }
}
