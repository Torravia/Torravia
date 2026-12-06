#if os(macOS)
import AppKit
import TorraviaSearchCore

/// Only entries from the fixed community catalog can be activated.
@MainActor
enum CommunityProviderActivationPanel {
    static func set(_ site: TorrentSearchSite, enabled: Bool, preferences: SearchPreferencesStore,
                    parent: NSWindow?, completion: @escaping () -> Void = {}) {
        guard enabled, site.plugin?.isApproved == false else {
            preferences.set(site, enabled: enabled)
            completion()
            return
        }
        enable([site], preferences: preferences, parent: parent, completion: completion)
    }

    static func enableAll(preferences: SearchPreferencesStore, parent: NSWindow?, completion: @escaping () -> Void = {}) {
        let pending = preferences.availableSites.filter { $0.plugin?.isApproved == false }
        if pending.isEmpty { preferences.enableAllSites(); completion(); return }
        enable(pending, preferences: preferences, parent: parent, selectAll: true, completion: completion)
    }

    private static func enable(_ sites: [TorrentSearchSite], preferences: SearchPreferencesStore,
                               parent: NSWindow?, selectAll: Bool = false, completion: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = sites.count == 1 ? "Enable \(sites[0].displayName)?" : "Enable \(sites.count) Community Providers?"
        let details = sites.compactMap { $0.plugin }.map { "\($0.manifest.name) · \($0.manifest.version) · \($0.manifest.author)" }.joined(separator: "\n")
        alert.informativeText = "\(details)\n\nThe implementation will be downloaded from the community catalog. These providers run Python code on your Mac and can access files and the network within the app’s permissions. Enable authors you trust."
        alert.addButton(withTitle: "Enable")
        alert.addButton(withTitle: "Cancel")
        present(alert, parent: parent) { response in
            guard response == .alertFirstButtonReturn else { completion(); return }
            download(sites, preferences: preferences, parent: parent, selectAll: selectAll, completion: completion)
        }
    }

    private static func download(_ sites: [TorrentSearchSite], preferences: SearchPreferencesStore,
                                 parent: NSWindow?, selectAll: Bool, completion: @escaping () -> Void) {
        let progress = NSAlert()
        progress.messageText = "Enabling Community Providers…"
        progress.informativeText = sites.map(\.displayName).joined(separator: "\n")
        progress.addButton(withTitle: "Cancel")
        let indicator = NSProgressIndicator(frame: NSRect(x: 0, y: 0, width: 320, height: 16))
        indicator.style = .bar
        indicator.isIndeterminate = true
        indicator.startAnimation(nil)
        progress.accessoryView = indicator
        var task: Task<Void, Never>?
        if let parent {
            progress.beginSheetModal(for: parent) { response in
                if response == .alertFirstButtonReturn { task?.cancel() }
            }
        }
        task = Task {
            var failure: Error?
            do {
                var activated: [TorrentSearchSite] = []
                for site in sites {
                    activated.append(try await preferences.pluginStore.activate(site))
                }
                try Task.checkCancellation()
                for site in activated { preferences.set(site, enabled: true) }
                if selectAll { preferences.enableAllSites() }
            } catch { failure = error }
            if let parent, progress.window.sheetParent != nil { parent.endSheet(progress.window, returnCode: .stop) }
            completion()
            if let failure, !(failure is CancellationError), (failure as? URLError)?.code != .cancelled {
                let error = NSAlert()
                error.messageText = "Could Not Enable Provider"
                error.informativeText = failure.localizedDescription
                error.addButton(withTitle: "OK")
                present(error, parent: parent) { _ in }
            }
        }
    }

    private static func present(_ alert: NSAlert, parent: NSWindow?, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        if let parent { alert.beginSheetModal(for: parent, completionHandler: completion) }
        else { completion(alert.runModal()) }
    }
}
#endif
