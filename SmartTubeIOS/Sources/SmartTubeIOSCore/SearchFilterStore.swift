import Foundation

// MARK: - SearchFilterStore

/// Persists the user's selected search filter across launches in an isolated
/// `UserDefaults` key, independent of AppSettings.
public struct SearchFilterStore: @unchecked Sendable {

    public static let shared = SearchFilterStore()

    static let defaultsKey = "st_search_filter"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Isolated store for unit tests.
    public init(suiteName: String) {
        self.defaults = UserDefaults(suiteName: suiteName) ?? .standard
    }

    /// Loads the persisted filter, falling back to `.default` when none is stored
    /// or decoding fails (e.g. after an incompatible schema change).
    public func load() -> SearchFilter {
        guard let data = defaults.data(forKey: Self.defaultsKey),
            let filter = try? JSONDecoder().decode(SearchFilter.self, from: data)
        else { return .default }
        return filter
    }

    /// Saves `filter`. The default filter clears the stored value so it stays compact.
    public func save(_ filter: SearchFilter) {
        guard !filter.isDefault else {
            defaults.removeObject(forKey: Self.defaultsKey)
            return
        }
        guard let data = try? JSONEncoder().encode(filter) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}
