#if os(macOS)
import AppKit
import Foundation
import UniformTypeIdentifiers

struct DefaultTorrentAppStatus: Equatable, Sendable {
    let magnetHandlerURL: URL?
    let torrentFileHandlerURL: URL?
    let currentAppURL: URL

    var handlesMagnetLinks: Bool {
        Self.matchesApp(magnetHandlerURL, currentAppURL: currentAppURL)
    }

    var handlesTorrentFiles: Bool {
        Self.matchesApp(torrentFileHandlerURL, currentAppURL: currentAppURL)
    }

    var isDefaultForAll: Bool {
        handlesMagnetLinks && handlesTorrentFiles
    }

    var summaryText: String {
        if isDefaultForAll {
            return "Torravia is your default app for magnet links and .torrent files."
        }
        return "Magnet links: \(Self.displayName(for: magnetHandlerURL)) · .torrent files: \(Self.displayName(for: torrentFileHandlerURL))"
    }

    static func matchesApp(_ handlerURL: URL?, currentAppURL: URL) -> Bool {
        guard let handlerURL else { return false }
        let normalizedHandler = handlerURL.standardizedFileURL.resolvingSymlinksInPath()
        let normalizedCurrent = currentAppURL.standardizedFileURL.resolvingSymlinksInPath()
        return normalizedHandler == normalizedCurrent
    }

    static func displayName(for appURL: URL?) -> String {
        guard let appURL else { return "Not set" }
        let name = appURL.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? appURL.lastPathComponent : name
    }
}

enum DefaultTorrentAppManager {
    private static let magnetProbeURL = URL(string: "magnet:?xt=urn:btih:0")!

    static var torrentContentTypes: [UTType] {
        var types: [UTType] = []
        var seenIdentifiers: Set<String> = []
        let candidates: [UTType?] = [
            UTType("org.bittorrent.torrent"),
            UTType(filenameExtension: "torrent"),
            UTType("com.bittorrent.torrent")
        ]
        for candidate in candidates.compactMap({ $0 }) where seenIdentifiers.insert(candidate.identifier).inserted {
            types.append(candidate)
        }
        return types
    }

    static var primaryTorrentContentType: UTType? {
        UTType(filenameExtension: "torrent") ?? UTType("org.bittorrent.torrent")
    }

    static func currentStatus(
        currentAppURL: URL = Bundle.main.bundleURL,
        magnetHandlerLookup: (URL) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) },
        torrentHandlerLookup: (UTType) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    ) -> DefaultTorrentAppStatus {
        let magnetHandler = magnetHandlerLookup(magnetProbeURL)
        let torrentHandler = primaryTorrentContentType.flatMap(torrentHandlerLookup)
        return DefaultTorrentAppStatus(
            magnetHandlerURL: magnetHandler,
            torrentFileHandlerURL: torrentHandler,
            currentAppURL: currentAppURL
        )
    }

    static func setAsDefault(
        appURL: URL = Bundle.main.bundleURL,
        registerScheme: @escaping @Sendable (URL, String) async throws -> Void = { url, scheme in
            try await NSWorkspace.shared.setDefaultApplication(at: url, toOpenURLsWithScheme: scheme)
        },
        registerContentType: @escaping @Sendable (URL, UTType) async throws -> Void = { url, contentType in
            try await NSWorkspace.shared.setDefaultApplication(at: url, toOpen: contentType)
        },
        statusProvider: @escaping @Sendable (URL) -> DefaultTorrentAppStatus = { url in
            currentStatus(currentAppURL: url)
        }
    ) async throws -> DefaultTorrentAppStatus {
        try await registerScheme(appURL, "magnet")
        var firstContentTypeError: Error?
        var registeredAnyContentType = false
        for contentType in torrentContentTypes {
            do {
                try await registerContentType(appURL, contentType)
                registeredAnyContentType = true
            } catch {
                if firstContentTypeError == nil {
                    firstContentTypeError = error
                }
            }
        }
        if !registeredAnyContentType, let firstContentTypeError {
            throw firstContentTypeError
        }
        return statusProvider(appURL)
    }
}

#endif
