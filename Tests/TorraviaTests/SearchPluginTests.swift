import AppKit
import Darwin
import Foundation
import Testing
@testable import Torravia
@testable import TorraviaSearchCore

nonisolated private final class CatalogFixtureProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var responses: [String: Data] = [:]
    nonisolated(unsafe) private static var hits: [String: Int] = [:]
    nonisolated(unsafe) private static var delays: [String: Double] = [:]
    nonisolated(unsafe) private static var failures: [String: URLError.Code] = [:]
    nonisolated(unsafe) private static var accepts: [String: String] = [:]
    static func fail(_ url: URL, code: URLError.Code) {
        lock.lock(); defer { lock.unlock() }
        failures[url.absoluteString] = code
    }
    static func acceptHeader(_ url: URL) -> String? {
        lock.lock(); defer { lock.unlock() }
        return accepts[url.absoluteString]
    }
    static func register(_ url: URL, _ data: Data, delay: Double = 0) {
        lock.lock(); defer { lock.unlock() }
        responses[url.absoluteString] = data
        delays[url.absoluteString] = delay
    }
    static func count(_ url: URL) -> Int {
        lock.lock(); defer { lock.unlock() }
        return hits[url.absoluteString] ?? 0
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        Self.lock.lock()
        Self.hits[url.absoluteString, default: 0] += 1
        Self.accepts[url.absoluteString] = request.value(forHTTPHeaderField: "Accept")
        let failure = Self.failures[url.absoluteString]
        let data = Self.responses[url.absoluteString]
        let delay = Self.delays[url.absoluteString] ?? 0
        Self.lock.unlock()
        if let failure {
            client?.urlProtocol(self, didFailWithError: URLError(failure))
            return
        }
        if delay > 0 {
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in send(data, url: url) }
        } else { send(data, url: url) }
    }
    private func send(_ data: Data?, url: URL) {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: data == nil ? 404 : 200,
                                                            httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        if let data { client?.urlProtocol(self, didLoad: data) }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor struct SearchPluginTests {
    @MainActor private struct Fixture {
        let endpoint: URL
        let scriptURL: URL
        let data: Data
        let entry: CommunityProviderEntry
        init(data: Data) {
            let host = UUID().uuidString.lowercased() + ".example.org"
            endpoint = URL(string: "https://" + host + "/catalog.json")!
            scriptURL = URL(string: "https://" + host + "/provider.py")!
            self.data = data
            entry = CommunityProviderEntry(manifest: try! SearchPluginManifest.read(from: data), scriptURL: scriptURL,
                                           sha256: SearchPluginStore.fingerprint(data))
            CatalogFixtureProtocol.register(endpoint, try! JSONEncoder().encode(CommunityProviderCatalog(schemaVersion: 1, providers: [entry])))
            CatalogFixtureProtocol.register(scriptURL, data)
        }
        func store(directory: URL) -> SearchPluginStore {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [CatalogFixtureProtocol.self]
            return SearchPluginStore(directory: directory, catalogURL: endpoint, configuration: config, scheduleRefresh: false)
        }
    }
    private func script(_ body: String = "", id: String = "org.example.fixture", name: String = "Fixture Research") -> Data {
        let metadata: [String: Any] = ["apiVersion": 1, "id": id, "name": name, "version": "1.0", "author": "Test Author",
                                       "description": "Generated test data", "homepage": "https://example.org/"]
        let json = String(data: try! JSONSerialization.data(withJSONObject: metadata, options: [.sortedKeys]), encoding: .utf8)!
        return Data((SearchPluginManifest.headerPrefix + json + "\n" + body).utf8)
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("TorraviaPluginTests-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func python() throws -> URL { try SearchPluginProcess.pythonExecutable() }


    @Test func timedOutCatalogUsesContentsFallbackAndClearsError() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = Fixture(data: script())
        let fallback = fixture.endpoint.appendingPathComponent("contents")
        CatalogFixtureProtocol.fail(fixture.endpoint, code: .timedOut)
        CatalogFixtureProtocol.register(fallback, try JSONEncoder().encode(CommunityProviderCatalog(schemaVersion: 1, providers: [fixture.entry])))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogFixtureProtocol.self]
        let store = SearchPluginStore(directory: directory, catalogURL: fixture.endpoint, fallbackCatalogURL: fallback,
                                      configuration: config, scheduleRefresh: false)
        await store.refresh()
        #expect(store.loadError == nil)
        #expect(store.sites.count == 1)
        #expect(store.sites.first?.plugin?.isApproved == false)
        #expect(CatalogFixtureProtocol.count(fixture.endpoint) == 1)
        #expect(CatalogFixtureProtocol.count(fallback) == 1)
        #expect(CatalogFixtureProtocol.acceptHeader(fallback) == "application/vnd.github.raw+json")
        #expect(CatalogFixtureProtocol.count(fixture.scriptURL) == 0)
    }

    @Test func fallbackFailureKeepsCacheAndCancellationDoesNotTriggerFallback() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = Fixture(data: script())
        let fallback = fixture.endpoint.appendingPathComponent("contents")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogFixtureProtocol.self]
        let store = SearchPluginStore(directory: directory, catalogURL: fixture.endpoint, fallbackCatalogURL: fallback,
                                      configuration: config, scheduleRefresh: false)
        await store.refresh()
        CatalogFixtureProtocol.fail(fixture.endpoint, code: .timedOut)
        await store.refresh(force: true)
        #expect(store.loadError != nil)
        #expect(store.sites.count == 1)
        CatalogFixtureProtocol.fail(fixture.endpoint, code: .cancelled)
        await store.refresh(force: true)
        #expect(CatalogFixtureProtocol.count(fallback) == 1)
        #expect(store.sites.count == 1)
    }

    @Test func invalidCatalogDoesNotFallBackToPotentiallyStaleData() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = Fixture(data: script())
        let fallback = fixture.endpoint.appendingPathComponent("contents")
        CatalogFixtureProtocol.register(fixture.endpoint, Data("not json".utf8))
        CatalogFixtureProtocol.register(fallback, try JSONEncoder().encode(CommunityProviderCatalog(schemaVersion: 1, providers: [fixture.entry])))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogFixtureProtocol.self]
        let store = SearchPluginStore(directory: directory, catalogURL: fixture.endpoint, fallbackCatalogURL: fallback,
                                      configuration: config, scheduleRefresh: false)
        await store.refresh()
        #expect(store.loadError != nil)
        #expect(CatalogFixtureProtocol.count(fallback) == 0)
        #expect(store.sites.isEmpty)
    }

    @Test func discoveryAddsDisabledRowsWithoutDownloadingOrExecutingCode() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("executed")
        let fixture = Fixture(data: script("open(\"\(marker.path)\", \"w\").write(\"ran\")"))
        let store = fixture.store(directory: directory)
        let suite = "CatalogDiscovery.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = SearchPreferencesStore(userDefaults: defaults, pluginStore: store)
        await store.refresh()
        let row = try #require(store.sites.first)
        #expect(prefs.availableSites == TorrentSearchSite.defaultOrder + [row])
        #expect(prefs.enabledSites == TorrentSearchSite.defaultEnabled)
        prefs.set(row, enabled: true) // Cannot bypass code approval through preferences.
        #expect(!prefs.isEnabled(row))
        #expect(row.plugin?.isApproved == false)
        #expect(CatalogFixtureProtocol.count(fixture.scriptURL) == 0)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        let status = await ProviderHealthStore.checkSite(row, session: URLSession(configuration: .ephemeral))
        #expect(status.0 == .unknown)
    }

    @Test func activationChecksPublishedHashDoesNotExecuteAndPersistsSelection() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("executed")
        let fixture = Fixture(data: script("open(\"\(marker.path)\", \"w\").write(\"ran\")"))
        let store = fixture.store(directory: directory)
        let suite = "CatalogActivation.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = SearchPreferencesStore(userDefaults: defaults, pluginStore: store)
        await store.refresh()
        let site = try await store.activate(try #require(store.sites.first))
        prefs.set(site, enabled: true)
        for builtIn in TorrentSearchSite.defaultEnabled { prefs.set(builtIn, enabled: false) }
        #expect(site.plugin?.isApproved == true)
        #expect(CatalogFixtureProtocol.count(fixture.scriptURL) == 1)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        let restarted = fixture.store(directory: directory)
        #expect(SearchPreferencesStore(userDefaults: defaults, pluginStore: restarted).enabledSites == [site])
        prefs.resetToDefaults()
        #expect(prefs.enabledSites == TorrentSearchSite.defaultEnabled)
        #expect(store.plugins.count == 1)
    }

    @Test func changedPublishedCodeAndRemovedEntriesRevokeSelection() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = Fixture(data: script())
        let store = fixture.store(directory: directory)
        let suite = "CatalogUpdate.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = SearchPreferencesStore(userDefaults: defaults, pluginStore: store)
        await store.refresh()
        let first = try await store.activate(try #require(store.sites.first))
        prefs.set(first, enabled: true)
        for builtIn in TorrentSearchSite.defaultEnabled { prefs.set(builtIn, enabled: false) }
        let second = Fixture(data: script("print('new version')"))
        try store.acceptCatalog(JSONEncoder().encode(CommunityProviderCatalog(schemaVersion: 1, providers: [second.entry])))
        #expect(store.sites.first == first)
        #expect(store.sites.first?.plugin?.isApproved == false)
        #expect(prefs.enabledSites == TorrentSearchSite.defaultEnabled)
        #expect(CatalogFixtureProtocol.count(second.scriptURL) == 0)
        let approved = try await store.activate(try #require(store.sites.first))
        prefs.set(approved, enabled: true)
        for builtIn in TorrentSearchSite.defaultEnabled { prefs.set(builtIn, enabled: false) }
        try store.acceptCatalog(JSONEncoder().encode(CommunityProviderCatalog(schemaVersion: 1, providers: [])))
        #expect(prefs.enabledSites == TorrentSearchSite.defaultEnabled)
        #expect(prefs.availableSites == TorrentSearchSite.defaultOrder)
    }

    @Test func offlineAndMalformedCatalogKeepLastValidCacheAndAvoidRepeatFetches() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = Fixture(data: script())
        let store = fixture.store(directory: directory)
        await store.refresh()
        await store.refresh()
        #expect(CatalogFixtureProtocol.count(fixture.endpoint) == 1)
        CatalogFixtureProtocol.register(fixture.endpoint, Data("<html>broken</html>".utf8))
        await store.refresh(force: true)
        #expect(store.plugins.count == 1)
        #expect(store.loadError != nil)
        let cached = fixture.store(directory: directory)
        #expect(cached.sites.count == 1)
        #expect(cached.sites.first?.plugin?.isApproved == false)
    }

    @Test func badHashOrMetadataCannotBeActivatedAndTamperedCacheIsDisabled() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = Fixture(data: script())
        let store = fixture.store(directory: directory)
        await store.refresh()
        CatalogFixtureProtocol.register(fixture.scriptURL, script("print('tampered')"))
        await #expect(throws: (any Error).self) { try await store.activate(try #require(store.sites.first)) }
        #expect(store.sites.first?.plugin?.isApproved == false)
        CatalogFixtureProtocol.register(fixture.scriptURL, fixture.data)
        let site = try await store.activate(try #require(store.sites.first))
        try script("print('changed on disk')").write(to: try #require(site.plugin?.scriptURL))
        #expect(fixture.store(directory: directory).sites.first?.plugin?.isApproved == false)
        await #expect(throws: (any Error).self) { try await ScriptSearchProvider(plugin: try #require(site.plugin)).search(query: "test") }
    }

    @Test func activationRejectsEntryRemovedDuringDownload() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = Fixture(data: script())
        let store = fixture.store(directory: directory)
        await store.refresh()
        let site = try #require(store.sites.first)
        CatalogFixtureProtocol.register(fixture.scriptURL, fixture.data, delay: 0.25)
        let activation = Task { try await store.activate(site) }
        try await Task.sleep(for: .milliseconds(75))
        try store.acceptCatalog(JSONEncoder().encode(CommunityProviderCatalog(schemaVersion: 1, providers: [])))
        await #expect(throws: (any Error).self) { try await activation.value }
        #expect(CatalogFixtureProtocol.count(fixture.scriptURL) == 1)
        #expect(store.sites.isEmpty)
    }

    @Test func remoteDownloadsRejectHTTPMissingAndOversizedResponses() async throws {
        let fixture = Fixture(data: script())
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogFixtureProtocol.self]
        let oversized = fixture.endpoint.appendingPathComponent("oversized")
        CatalogFixtureProtocol.register(oversized, Data(repeating: 32, count: 512 * 1024 + 1))
        for url in [URL(string: "http://example.org/provider.py")!, fixture.endpoint.appendingPathComponent("missing"), oversized] {
            await #expect(throws: (any Error).self) { try await SearchPluginStore.download(url, configuration: config) }
        }
    }

    @Test func catalogRejectsDuplicatesReservedNamesUnsafeURLsAndUnsupportedSchemas() throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = Fixture(data: script())
        let store = fixture.store(directory: directory)
        for catalog in [CommunityProviderCatalog(schemaVersion: 1, providers: [fixture.entry, fixture.entry]),
                        CommunityProviderCatalog(schemaVersion: 2, providers: []),
                        CommunityProviderCatalog(schemaVersion: 1, providers: [CommunityProviderEntry(manifest: fixture.entry.manifest, scriptURL: URL(string: "http://example.org/provider.py")!, sha256: fixture.entry.sha256)]),
                        CommunityProviderCatalog(schemaVersion: 1, providers: [Fixture(data: script(name: "Academic Torrents")).entry])] {
            #expect(throws: (any Error).self) { try store.acceptCatalog(JSONEncoder().encode(catalog)) }
        }
        #expect(throws: (any Error).self) { try SearchPluginManifest.read(from: script(id: "../escape")) }
        #expect(throws: (any Error).self) { try SearchPluginManifest.read(from: script(id: "academictorrents")) }
        #expect(throws: (any Error).self) { try store.acceptCatalog(Data(repeating: 32, count: 512 * 1024 + 1)) }
    }

    @Test func settingsRetainRowsAndSwitchesWithoutFileURLOrRemovalControls() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = Fixture(data: script())
        let store = fixture.store(directory: directory)
        let suite = "CatalogUI.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = SeedingPreferencesStore(userDefaults: defaults)
        let search = SearchPreferencesStore(userDefaults: defaults, pluginStore: store)
        let location = DownloadLocationStore(userDefaults: defaults)
        let automation = DownloadAutomationStore(userDefaults: defaults)
        let downloads = DownloadsViewModel(preferences: preferences, downloadLocation: location, automation: automation, startServices: false)
        let view = UnifiedSettingsDocumentView(category: .search, preferences: preferences, searchPreferences: search,
                                              downloadLocation: location, downloadsVM: downloads, automation: automation,
                                              providerHealth: ProviderHealthStore())
        view.frame = NSRect(x: 0, y: 0, width: 548, height: 650)
        view.layoutSubtreeIfNeeded()
        #expect(!view.textView.string.contains("Fixture Research"))
        await store.refresh()
        #expect(store.sites.count == 1)
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        while !view.textView.string.contains("Fixture Research"), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        view.layoutSubtreeIfNeeded()
        let buttons = view.documentView.subviews.compactMap { $0 as? NSButton }
        #expect(!buttons.contains { $0.title.contains("Install") || $0.title.contains("Remove Provider") })
        let menu = try #require(view.documentView.subviews.compactMap { $0 as? NSPopUpButton }.first?.menu)
        #expect(!menu.items.contains { $0.title.contains("Install") })
        #expect(view.textView.string.contains("Academic Torrents"))
        #expect(view.textView.string.contains("Fixture Research"))
        #expect(view.textView.string.contains("https://example.org/"))
        let switches = view.documentView.subviews.compactMap { $0 as? NSSwitch }
        #expect(switches.count == TorrentSearchSite.defaultOrder.count + 1)
        #expect(switches.filter { $0.state == .on }.count == TorrentSearchSite.defaultEnabled.count)
        #expect(buttons.allSatisfy { $0.frame.minX >= 0 && $0.frame.maxX <= 548 && $0.frame.width > 0 })
    }

    @Test func resultsRejectInvalidMagnetsAndExecutableSourceURLs() throws {
        let good = Data("{\"title\":\"Ocean fixture\",\"magnetLink\":\"magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567\"}\n".utf8)
        let result = try #require(SearchPluginResults.decode(good, providerName: "Fixture").first)
        #expect(result.source == "Fixture")
        #expect(result.seeders == -1)
        #expect(throws: (any Error).self) { try SearchPluginResults.decode(Data("{\"title\":\"bad\",\"magnetLink\":\"https://example.org/file\"}".utf8), providerName: "Fixture") }
        #expect(throws: (any Error).self) { try SearchPluginResults.decode(Data("{\"title\":\"bad\",\"magnetLink\":\"magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567\",\"sourceURL\":\"file:///tmp/private\"}".utf8), providerName: "Fixture") }
        #expect(try SearchPluginResults.decode(Data(), providerName: "Fixture").isEmpty)
    }

    @Test func processPassesQueryLiterallyAndResultsReachSharedAggregator() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let body = """
        import argparse, json
        p = argparse.ArgumentParser()
        p.add_argument('--query', required=True)
        q = p.parse_args().query
        print(json.dumps({'title': q, 'magnetLink': 'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567', 'seeders': 3}))
        """
        let data = script(body)
        let fixture = Fixture(data: data)
        let store = fixture.store(directory: directory)
        await store.refresh()
        let site = try await store.activate(try #require(store.sites.first))
        let query = "ocean 'quoted' ; $(echo unsafe)"
        let provider = ScriptSearchProvider(plugin: try #require(site.plugin))
        let results = try await SearchProvider(providers: [("Fixture Research", provider)]).search(query: query)
        #expect(results.count == 1)
        #expect(results.first?.title == query)
    }

    @Test func timeoutKillsProviderEvenWhenTerminationIsIgnored() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("timeout.py")
        let fixture = """
        import os, signal, time
        from pathlib import Path
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        Path("provider.pid").write_text(str(os.getpid()))
        time.sleep(20)
        """
        try Data(fixture.utf8).write(to: file)
        let executable = try python()
        do {
            _ = try await SearchPluginProcess.run(script: file, query: "fixture", timeout: 2, executable: executable)
            Issue.record("Expected the provider to time out")
        } catch SearchPluginError.timedOut {
            let pidFile = directory.appendingPathComponent("provider.pid")
            let pidText = try String(contentsOf: pidFile, encoding: .utf8)
            let pid = try #require(Int32(pidText))
            try #require(pid > 0)
            let deadline = ContinuousClock.now.advanced(by: .seconds(8))
            while kill(pid, 0) == 0, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(25))
            }
            #expect(kill(pid, 0) == -1 && errno == ESRCH)
        }
    }

    @Test func cancellationStopsRunningProviderPromptly() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("cancel.py")
        try Data("import time\ntime.sleep(20)\n".utf8).write(to: file)
        let task = Task { try await SearchPluginProcess.run(script: file, query: "fixture", executable: python()) }
        try await Task.sleep(for: .milliseconds(150))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func excessiveStdoutFailsAndNonzeroExitReportsDiagnostics() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("noisy.py")
        try Data("print('x' * (5 * 1024 * 1024))\n".utf8).write(to: file)
        await #expect(throws: (any Error).self) { try await SearchPluginProcess.run(script: file, query: "fixture", executable: python()) }
        try Data("import sys\nprint('fixture failure', file=sys.stderr)\nsys.exit(2)\n".utf8).write(to: file)
        do {
            _ = try await SearchPluginProcess.run(script: file, query: "fixture", executable: python())
            Issue.record("Expected process failure")
        } catch { #expect(error.localizedDescription.contains("fixture failure")) }
    }
}
