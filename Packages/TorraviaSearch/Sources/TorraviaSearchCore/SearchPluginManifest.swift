import Foundation

/// Metadata is read as a comment, never by importing or executing the script.
nonisolated public struct SearchPluginManifest: Codable, Equatable, Sendable {
    public let apiVersion: Int
    public let id: String
    public let name: String
    public let version: String
    public let author: String
    public let description: String
    public let homepage: URL

    public static let maximumScriptBytes = 512 * 1024
    public static let headerPrefix = "# torravia-provider: "

    public static func read(from data: Data) throws -> Self {
        guard data.count <= maximumScriptBytes,
              let text = String(data: data, encoding: .utf8),
              let header = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(32)
                .first(where: { $0.hasPrefix(headerPrefix) }) else {
            throw SearchPluginError.invalidManifest
        }
        let manifest: Self
        do {
            manifest = try JSONDecoder().decode(Self.self, from: Data(header.dropFirst(headerPrefix.count).utf8))
        } catch { throw SearchPluginError.invalidManifest }
        try manifest.validate()
        return manifest
    }

    public func validate() throws {
        let manifest = self
        guard manifest.apiVersion == 1 else { throw SearchPluginError.unsupportedVersion }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-")
        guard (3...80).contains(manifest.id.count),
              manifest.id.unicodeScalars.allSatisfy(allowed.contains),
              manifest.id.first?.isLetter == true,
              !manifest.id.contains(".."),
              manifest.id != "academictorrents",
              [manifest.name, manifest.version, manifest.author, manifest.description].allSatisfy({
                  !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 240
                      && $0.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
              }),
              manifest.homepage.scheme == "https", manifest.homepage.host != nil,
              manifest.homepage.user == nil, manifest.homepage.password == nil else {
            throw SearchPluginError.invalidManifest
        }
    }
}

nonisolated public enum SearchPluginError: LocalizedError {
    case invalidManifest, unsupportedVersion, pythonMissing, invalidOutput, outputLimit, timedOut
    case processFailed(String)
    case changedScript

    public var errorDescription: String? {
        switch self {
        case .invalidManifest: "This file needs valid Torravia provider metadata in its first 32 lines (maximum 512 KB)."
        case .unsupportedVersion: "This provider requires a plugin interface version Torravia does not support."
        case .pythonMissing: "Install Python 3 to use community providers (brew install python)."
        case .invalidOutput: "The provider returned an invalid search result."
        case .outputLimit: "The provider exceeded the search output limit."
        case .timedOut: "The provider did not finish before its timeout."
        case .processFailed(let detail): "The provider could not complete its search. \(detail)"
        case .changedScript: "This provider needs approval for its current version. Enable it again in Settings → Search."
        }
    }
}

/// JSON Lines on stdout; diagnostics belong on stderr. A clean exit with no
/// result lines is a successful search with no matches.
public enum SearchPluginResults {
    private struct Result: Decodable {
        let title: String
        let magnetLink: String
        let sizeBytes: Int64?
        let seeders: Int?
        let leechers: Int?
        let sourceURL: URL?
    }

    public static func decode(_ data: Data, providerName: String) throws -> [TorrentItem] {
        guard data.count <= 4 * 1024 * 1024, let text = String(data: data, encoding: .utf8) else {
            throw SearchPluginError.outputLimit
        }
        let lines = text.split(whereSeparator: \.isNewline).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard lines.count <= 500 else { throw SearchPluginError.outputLimit }
        return try lines.map { line in
            let result: Result
            do { result = try JSONDecoder().decode(Result.self, from: Data(line.utf8)) }
            catch { throw SearchPluginError.invalidOutput }
            guard !result.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  result.title.count <= 2048, result.magnetLink.count <= 32768,
                  TorrentMetadata.canonicalMagnetIdentity(result.magnetLink) != nil,
                  (result.sizeBytes ?? 0) >= 0, (result.seeders ?? -1) >= -1, (result.leechers ?? -1) >= -1,
                  result.sourceURL.map({ ["http", "https"].contains($0.scheme ?? "") && $0.host != nil }) ?? true else {
                throw SearchPluginError.invalidOutput
            }
            return TorrentItem(title: result.title, seeders: result.seeders ?? -1, leechers: result.leechers ?? -1,
                               sizeBytes: result.sizeBytes ?? 0, magnetLink: result.magnetLink,
                               sourceURL: result.sourceURL, source: providerName)
        }
    }
}
