import TorraviaSearchCore
import Combine
import Foundation

enum SearchResultsSortOrder: String, CaseIterable, Identifiable {
    case seeders
    case sizeDescending
    case sizeAscending

    var id: String { rawValue }

    var label: String {
        switch self {
        case .seeders:
            return "Seeders: Most First"
        case .sizeDescending:
            return "Size: Largest First"
        case .sizeAscending:
            return "Size: Smallest First"
        }
    }

    var shortLabel: String {
        switch self {
        case .seeders:
            return "Seeders"
        case .sizeDescending:
            return "Largest"
        case .sizeAscending:
            return "Smallest"
        }
    }

    /// Use the same counts shown in each row, including a valid zero estimate.
    /// Apply the optional display limit after sorting the complete candidate pool.
    func sorted(_ items: [TorrentItem], peerStates: [String: SearchPeerCountState], limit: Int? = nil) -> [TorrentItem] {
        let ranked = items.map { item in
            let state = TrackerPeerScraper.infoHash(in: item.magnetLink)
                .flatMap { peerStates[$0] } ?? SearchPeerCountState()
            return (item: item, seeders: state.seeders ?? -1, leechers: state.leechers ?? -1)
        }
        let sorted = ranked.sorted { lhs, rhs in
            if self != .seeders {
                let descending = self == .sizeDescending
                let unknown = descending ? Int64.min : Int64.max
                let left = lhs.item.sizeBytes > 0 ? lhs.item.sizeBytes : unknown
                let right = rhs.item.sizeBytes > 0 ? rhs.item.sizeBytes : unknown
                if left != right { return descending ? left > right : left < right }
            }
            if lhs.seeders != rhs.seeders { return lhs.seeders > rhs.seeders }
            if lhs.leechers != rhs.leechers { return lhs.leechers > rhs.leechers }
            if self == .seeders, lhs.item.sizeBytes != rhs.item.sizeBytes {
                return lhs.item.sizeBytes > rhs.item.sizeBytes
            }
            let title = lhs.item.title.localizedCaseInsensitiveCompare(rhs.item.title)
            if title != .orderedSame { return title == .orderedAscending }
            return lhs.item.magnetLink < rhs.item.magnetLink
        }.map(\.item)
        return limit.map { Array(sorted.prefix(max(0, $0))) } ?? sorted
    }

}

final class SearchPreferencesStore: ObservableObject {
    static let shared = SearchPreferencesStore()

    @Published var enabledSites: Set<TorrentSearchSite> {
        didSet { persistEnabledSites() }
    }
    @Published var sortOrder: SearchResultsSortOrder {
        didSet { persistSortOrder() }
    }

    private let defaults: UserDefaults
    private static let currentSchemaVersion = 1
    private enum Keys {
        static let enabledSites = "public.search.preferences.enabledSites"
        static let sortOrder = "public.search.preferences.sortOrder"
        static let schemaVersion = "public.search.preferences.schemaVersion"
    }

    let pluginStore: SearchPluginStore
    @Published private(set) var providerRevision = 0
    private var pluginObservation: AnyCancellable?
    var availableSites: [TorrentSearchSite] { TorrentSearchSite.defaultOrder + pluginStore.sites }

    init(userDefaults: UserDefaults = .standard, pluginStore: SearchPluginStore? = nil) {
        self.defaults = userDefaults
        let pluginStore = pluginStore ?? .shared
        self.pluginStore = pluginStore
        let sites = TorrentSearchSite.defaultOrder + pluginStore.sites
        if let stored = defaults.stringArray(forKey: Keys.enabledSites) {
            let selected = Set(sites.filter { stored.contains($0.rawValue) && ($0.plugin?.isApproved ?? true) })
            self.enabledSites = selected.isEmpty ? TorrentSearchSite.defaultEnabled : selected
        } else { self.enabledSites = TorrentSearchSite.defaultEnabled }
        self.sortOrder = defaults.string(forKey: Keys.sortOrder).flatMap(SearchResultsSortOrder.init(rawValue:)) ?? .seeders
        persistEnabledSites()
        defaults.set(Self.currentSchemaVersion, forKey: Keys.schemaVersion)
        pluginObservation = pluginStore.changes.sink { [weak self] _ in
            self?.reconcileInstalledProviders()
        }
    }

    func isEnabled(_ site: TorrentSearchSite) -> Bool { enabledSites.contains(site) }

    func set(_ site: TorrentSearchSite, enabled: Bool) {
        var updated = enabledSites
        if enabled {
            guard let current = availableSites.first(where: { $0 == site }), current.plugin?.isApproved ?? true else { return }
            updated.update(with: current)
        }
        else if updated.count > 1 { updated.remove(site) }
        if updated != enabledSites { enabledSites = updated }
    }

    func enableAllSites() { enabledSites = Set(availableSites.filter { $0.plugin?.isApproved ?? true }) }

    func keepOnlyOneSiteEnabled() {
        let retained = availableSites.first(where: enabledSites.contains) ?? .academicTorrents
        enabledSites = [retained]
    }

    func resetToDefaults() { enabledSites = TorrentSearchSite.defaultEnabled }

    // Compatibility with older settings callers; no locale-selected providers ship.
    func selectFirstOnlineSpanishProvider(from statuses: [TorrentSearchSite: ProviderHealthState]) {}

    var areAllSitesEnabled: Bool { enabledSites.count == availableSites.count }
    var canReduceToSingleSite: Bool { enabledSites.count > 1 }

    /// Resolve fresh descriptors after replacements and prune removed providers.
    func reconcileInstalledProviders() {
        let identifiers = Set(enabledSites.map(\.rawValue))
        enabledSites = Set(availableSites.filter { identifiers.contains($0.rawValue) && ($0.plugin?.isApproved ?? true) })
        if enabledSites.isEmpty { enabledSites = TorrentSearchSite.defaultEnabled }
        providerRevision += 1
    }

    private func persistEnabledSites() {
        defaults.set(enabledSites.map(\.rawValue).sorted(), forKey: Keys.enabledSites)
    }

    private func persistSortOrder() { defaults.set(sortOrder.rawValue, forKey: Keys.sortOrder) }
}
