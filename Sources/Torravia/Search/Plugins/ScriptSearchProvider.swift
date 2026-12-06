import Foundation
import TorraviaSearchCore

struct ScriptSearchProvider: TorrentSearchProviding {
    let plugin: InstalledSearchPlugin

    func search(query: String) async throws -> [TorrentItem] {
        guard plugin.isApproved,
              SearchPluginStore.fingerprint(try SearchPluginStore.readFile(plugin.scriptURL)) == plugin.fingerprint else {
            throw SearchPluginError.changedScript
        }
        let data = try await SearchPluginProcess.run(script: plugin.scriptURL, query: query)
        try Task.checkCancellation()
        return try SearchPluginResults.decode(data, providerName: plugin.manifest.name)
    }
}
