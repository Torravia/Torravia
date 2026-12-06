import TorraviaSearchCore
import Foundation

/// Community rows exist before code is downloaded, with stable catalog IDs.
nonisolated struct TorrentSearchSite: Hashable, Identifiable, Sendable {
    let rawValue: String
    let plugin: InstalledSearchPlugin?
    static let academicTorrents = TorrentSearchSite(rawValue: "academicTorrents", plugin: nil)
    static let stateDirectoryName = "TorraviaPublic"
    var id: String { rawValue }
    var displayName: String { plugin?.manifest.name ?? "Academic Torrents" }
    var description: String { plugin?.manifest.description ?? "Datasets shared by the research community." }
    var homepageURL: URL? { plugin?.manifest.homepage ?? URL(string: "https://academictorrents.com/") }
    static let allCases: [TorrentSearchSite] = [.academicTorrents]
    static let defaultOrder: [TorrentSearchSite] = [.academicTorrents]
    static let defaultEnabled: Set<TorrentSearchSite> = [.academicTorrents]
    static let spanishSites: [TorrentSearchSite] = []
    static let extraTrackerURLs: [String] = []

    @MainActor static var availableSites: [TorrentSearchSite] { defaultOrder + SearchPluginStore.shared.sites }

    @MainActor init?(rawValue: String) {
        guard let site = Self.availableSites.first(where: { $0.rawValue == rawValue }) else { return nil }
        self = site
    }

    init(plugin: InstalledSearchPlugin) {
        self.rawValue = "plugin:" + plugin.manifest.id
        self.plugin = plugin
    }

    private init(rawValue: String, plugin: InstalledSearchPlugin?) {
        self.rawValue = rawValue
        self.plugin = plugin
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.rawValue == rhs.rawValue }
    func hash(into hasher: inout Hasher) { hasher.combine(rawValue) }

    func isHealthSearchEndpoint(_ url: URL, method: String?) -> Bool {
        plugin == nil && url.path.lowercased() == "/database.xml"
    }

    @MainActor func namedProvider(session: URLSession, trackers: [String], context: (any ProviderRequestContext)? = nil,
                                 isAvailabilityCheck: Bool = false) -> SearchProvider.NamedProvider? {
        if let plugin {
            guard plugin.isApproved else { return nil }
            return SearchProvider.NamedProvider(name: displayName, provider: ScriptSearchProvider(plugin: plugin))
        }
        return SearchProvider.NamedProvider(name: displayName, provider: AcademicTorrentsSearchProvider(session: session, trackers: trackers))
    }
}
