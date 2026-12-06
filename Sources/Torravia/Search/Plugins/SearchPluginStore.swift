import Combine
import CryptoKit
import Foundation
import TorraviaSearchCore

/// A catalog descriptor exists even when its code has never been retrieved.
nonisolated struct InstalledSearchPlugin: Sendable {
    let manifest: SearchPluginManifest
    let scriptURL: URL
    let fingerprint: String
    let isApproved: Bool
}

nonisolated struct CommunityProviderEntry: Codable, Equatable, Sendable {
    let manifest: SearchPluginManifest
    let scriptURL: URL
    let sha256: String
}

nonisolated struct CommunityProviderCatalog: Codable, Sendable {
    let schemaVersion: Int
    let providers: [CommunityProviderEntry]

    func validate() throws {
        guard schemaVersion == 1, providers.count <= 200 else { throw CommunityProviderError.invalidCatalog }
        var ids = Set<String>()
        var names = Set<String>()
        for entry in providers {
            try entry.manifest.validate()
            let name = entry.manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard ids.insert(entry.manifest.id).inserted, names.insert(name).inserted,
                  name != "academic torrents", SearchPluginStore.isHTTPS(entry.scriptURL),
                  entry.sha256.count == 64,
                  entry.sha256.allSatisfy({ "0123456789abcdef".contains($0) }) else {
                throw CommunityProviderError.invalidCatalog
            }
        }
    }
}

@MainActor
final class SearchPluginStore: ObservableObject {
    nonisolated static let catalogURL = URL(string: "https://raw.githubusercontent.com/Torravia/Torravia-Providers/main/catalog.json")!
    nonisolated static let fallbackCatalogURL = URL(string: "https://api.github.com/repos/Torravia/Torravia-Providers/contents/catalog.json?ref=main")!
    static let shared = SearchPluginStore()
    @Published private(set) var plugins: [InstalledSearchPlugin] = []
    @Published private(set) var loadError: String?
    @Published private(set) var isRefreshing = false
    /// Delivered after descriptors change, so preferences synchronously revoke outdated approvals.
    let changes = PassthroughSubject<Void, Never>()
    let directory: URL
    private let endpoint: URL
    private let fallbackEndpoint: URL?
    private let configuration: URLSessionConfiguration?
    private var catalog: CommunityProviderCatalog = .init(schemaVersion: 1, providers: [])
    private var approvals: [String: String] = [:]
    private var lastRefresh: Date?
    private var timer: Timer?
    private var activating = Set<String>()

    init(directory: URL? = nil, catalogURL: URL = SearchPluginStore.catalogURL,
         fallbackCatalogURL: URL? = nil, configuration: URLSessionConfiguration? = nil, scheduleRefresh: Bool = true) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TorraviaPublic/SearchProviders", isDirectory: true)
        self.endpoint = catalogURL
        self.fallbackEndpoint = fallbackCatalogURL ?? (catalogURL == Self.catalogURL ? Self.fallbackCatalogURL : nil)
        self.configuration = configuration
        loadCachedCatalog()
        if scheduleRefresh {
            timer = Timer.scheduledTimer(withTimeInterval: 6 * 60 * 60, repeats: true) { [weak self] _ in
                Task { @MainActor in await self?.refresh() }
            }
        }
    }

    var sites: [TorrentSearchSite] { plugins.map(TorrentSearchSite.init(plugin:)) }

    func refresh(force: Bool = false) async {
        guard !isRefreshing, force || lastRefresh.map({ Date().timeIntervalSince($0) >= 6 * 60 * 60 }) ?? true else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let data = try await Self.downloadCatalog(endpoint, fallbackURL: fallbackEndpoint, configuration: configuration)
            try Task.checkCancellation()
            try acceptCatalog(data)
            lastRefresh = Date()
            loadError = nil
        } catch {
            if !Task.isCancelled { loadError = "Community catalog: \(error.localizedDescription)" }
        }
    }

    /// Metadata only. A bad response must not replace the last valid catalog.
    func acceptCatalog(_ data: Data) throws {
        guard data.count <= SearchPluginManifest.maximumScriptBytes else { throw CommunityProviderError.invalidCatalog }
        let next = try JSONDecoder().decode(CommunityProviderCatalog.self, from: data)
        try next.validate()
        try prepareDirectory()
        try data.write(to: directory.appendingPathComponent("catalog.json"), options: .atomic)
        catalog = next
        rebuildDescriptors()
    }

    /// The caller obtains consent through the existing switch before retrieving code.
    @discardableResult
    func activate(_ site: TorrentSearchSite) async throws -> TorrentSearchSite {
        guard let requested = site.plugin,
              let entry = catalog.providers.first(where: { $0.manifest == requested.manifest && $0.sha256 == requested.fingerprint }) else {
            throw CommunityProviderError.catalogChanged
        }
        guard activating.insert(entry.manifest.id).inserted else { throw CommunityProviderError.alreadyActivating }
        defer { activating.remove(entry.manifest.id) }
        _ = try SearchPluginProcess.pythonExecutable()
        let data = try await Self.download(entry.scriptURL, configuration: configuration)
        try Task.checkCancellation()
        guard Self.fingerprint(data) == entry.sha256,
              try SearchPluginManifest.read(from: data) == entry.manifest else { throw SearchPluginError.changedScript }
        // A refresh can replace or remove this entry while its code is downloading.
        guard catalog.providers.contains(entry) else { throw CommunityProviderError.catalogChanged }
        try prepareDirectory()
        let file = scriptFile(for: entry)
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        var updated = approvals
        updated[entry.manifest.id] = entry.sha256
        try JSONEncoder().encode(updated).write(to: directory.appendingPathComponent("approved.json"), options: .atomic)
        approvals = updated
        rebuildDescriptors()
        return sites.first(where: { $0.rawValue == site.rawValue })!
    }

    private func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    private func loadCachedCatalog() {
        do {
            let cache = directory.appendingPathComponent("catalog.json")
            if FileManager.default.fileExists(atPath: cache.path) {
                let data = try Self.readFile(cache)
                let cached = try JSONDecoder().decode(CommunityProviderCatalog.self, from: data)
                try cached.validate()
                catalog = cached
            }
            let approved = directory.appendingPathComponent("approved.json")
            if FileManager.default.fileExists(atPath: approved.path) {
                approvals = try JSONDecoder().decode([String: String].self, from: Self.readFile(approved))
            }
        } catch { loadError = "Community catalog cache: \(error.localizedDescription)" }
        rebuildDescriptors()
    }

    private func scriptFile(for entry: CommunityProviderEntry) -> URL {
        directory.appendingPathComponent(entry.manifest.id + "-" + entry.sha256 + ".py")
    }

    private func rebuildDescriptors() {
        plugins = catalog.providers.map { entry in
            let file = scriptFile(for: entry)
            let approved = approvals[entry.manifest.id] == entry.sha256 &&
                (try? Self.readFile(file)).map {
                    Self.fingerprint($0) == entry.sha256 && (try? SearchPluginManifest.read(from: $0)) == entry.manifest
                } == true
            return InstalledSearchPlugin(manifest: entry.manifest, scriptURL: file, fingerprint: entry.sha256, isApproved: approved)
        }.sorted { $0.manifest.name.localizedCaseInsensitiveCompare($1.manifest.name) == .orderedAscending }
        changes.send()
    }

    nonisolated static func readFile(_ file: URL) throws -> Data {
        guard try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw SearchPluginError.changedScript }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: SearchPluginManifest.maximumScriptBytes + 1) ?? Data()
        guard data.count <= SearchPluginManifest.maximumScriptBytes else { throw SearchPluginError.invalidManifest }
        return data
    }

    nonisolated static func isHTTPS(_ url: URL) -> Bool {
        url.scheme == "https" && url.host != nil && url.user == nil && url.password == nil && url.fragment == nil
    }

    /// GitHub's raw CDN and contents API provide the same published file.
    /// Retry only transport/server failures; invalid catalog data is still rejected.
    @concurrent nonisolated static func downloadCatalog(_ url: URL, fallbackURL: URL?,
                                                        configuration: URLSessionConfiguration? = nil) async throws -> Data {
        do { return try await download(url, configuration: configuration) }
        catch {
            try Task.checkCancellation()
            let transient: Bool
            if let network = error as? URLError {
                transient = [.timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost,
                             .dnsLookupFailed, .notConnectedToInternet].contains(network.code)
            } else if case CommunityProviderError.downloadFailed = error {
                transient = true
            } else { transient = false }
            guard transient, let fallbackURL else { throw error }
            return try await download(fallbackURL, configuration: configuration, accept: "application/vnd.github.raw+json")
        }
    }

    @concurrent nonisolated static func download(_ url: URL, configuration: URLSessionConfiguration? = nil,
                                               accept: String? = nil) async throws -> Data {
        guard isHTTPS(url) else { throw CommunityProviderError.httpsRequired }
        let config = (configuration?.copy() as? URLSessionConfiguration) ?? .ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config, delegate: HTTPSProviderDownloadDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        let agent = "Torravia-Provider-Catalog/1"
        request.setValue(agent, forHTTPHeaderField: "User-Agent")
        if let accept { request.setValue(accept, forHTTPHeaderField: "Accept") }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              http.url.map(isHTTPS) == true else { throw CommunityProviderError.downloadFailed }
        guard response.expectedContentLength <= SearchPluginManifest.maximumScriptBytes else { throw CommunityProviderError.invalidCatalog }
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            data.append(byte)
            guard data.count <= SearchPluginManifest.maximumScriptBytes else { throw CommunityProviderError.invalidCatalog }
        }
        return data
    }

    nonisolated static func fingerprint(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

nonisolated enum CommunityProviderError: LocalizedError {
    case httpsRequired, downloadFailed, invalidCatalog, catalogChanged, alreadyActivating
    var errorDescription: String? {
        switch self {
        case .httpsRequired: "Community provider downloads require HTTPS."
        case .downloadFailed: "The community repository could not be reached. Try Refresh again later."
        case .invalidCatalog: "The community catalog contains invalid or unsupported entries."
        case .catalogChanged: "This provider changed in the catalog. Refresh Settings and enable its current version."
        case .alreadyActivating: "This provider is already being enabled."
        }
    }
}

nonisolated private final class HTTPSProviderDownloadDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map(SearchPluginStore.isHTTPS) == true ? request : nil)
    }
}
