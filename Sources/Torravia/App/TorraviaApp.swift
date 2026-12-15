//
//  TorraviaApp.swift
//  Torravia
//
//

import Combine
import SwiftUI
#if os(macOS)
import AppKit
#endif

@MainActor
final class AppNavigationState: ObservableObject {
    enum Tab: Hashable {
        case search
        case transfers
    }

    @Published var selectedTab: Tab = .search
}

#if os(macOS)
@MainActor
final class TorraviaAppDelegate: NSObject, NSApplicationDelegate {
    private var openHandler: (([URL]) -> Void)?
    private var pendingURLs: [URL] = []

    func connect(handler: @escaping ([URL]) -> Void) {
        openHandler = handler
        guard !pendingURLs.isEmpty else { return }
        let queued = pendingURLs
        pendingURLs.removeAll()
        handler(queued)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        if let openHandler {
            openHandler(urls)
        } else {
            pendingURLs.append(contentsOf: urls)
        }
    }
}
#endif

struct TorraviaApp: App {
#if os(macOS)
    @NSApplicationDelegateAdaptor(TorraviaAppDelegate.self) private var appDelegate
#endif
    @StateObject private var seedingPreferences: SeedingPreferencesStore
    @StateObject private var downloadsVM: DownloadsViewModel
    @StateObject private var searchPreferences: SearchPreferencesStore
    @StateObject private var downloadLocation: DownloadLocationStore
    @StateObject private var automation: DownloadAutomationStore
    @StateObject private var providerHealth: ProviderHealthStore
    @StateObject private var appUpdater: AppUpdater
    @StateObject private var navigation = AppNavigationState()

    init() {
        let preferences = SeedingPreferencesStore.shared
        let searchPrefs = SearchPreferencesStore.shared
        let location = DownloadLocationStore.shared
        let automationStore = DownloadAutomationStore.shared
        let healthStore = ProviderHealthStore.shared
        let downloads = DownloadsViewModel(preferences: preferences,
                                           downloadLocation: location)
        let updater = AppUpdater()
        updater.onPrepareForRelaunch = { [weak downloads] in
            await downloads?.shutdownServices()
        }
        _seedingPreferences = StateObject(wrappedValue: preferences)
        _downloadsVM = StateObject(wrappedValue: downloads)
        _searchPreferences = StateObject(wrappedValue: searchPrefs)
        _downloadLocation = StateObject(wrappedValue: location)
        _automation = StateObject(wrappedValue: automationStore)
        _providerHealth = StateObject(wrappedValue: healthStore)
        _appUpdater = StateObject(wrappedValue: updater)
    }

    private func handleIncomingURLs(_ urls: [URL]) {
        let validURLs = urls.filter { url in
            if url.isFileURL {
                return url.pathExtension.lowercased() == "torrent"
            }
            return url.scheme?.lowercased() == "magnet"
        }
        guard !validURLs.isEmpty else { return }

        navigation.selectedTab = .transfers
#if os(macOS)
        NSApp.activate(ignoringOtherApps: true)
#endif
        Task { @MainActor in
            for url in validURLs {
                if url.isFileURL {
                    _ = await downloadsVM.addTorrentFile(at: url)
                } else if url.scheme?.lowercased() == "magnet" {
                    _ = downloadsVM.addMagnetLink(url.absoluteString)
                }
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(downloadsVM)
                .environmentObject(seedingPreferences)
                .environmentObject(searchPreferences)
                .environmentObject(downloadLocation)
                .environmentObject(automation)
                .environmentObject(providerHealth)
                .environmentObject(appUpdater)
                .environmentObject(navigation)
                .onAppear {
#if os(macOS)
                    appDelegate.connect { urls in
                        handleIncomingURLs(urls)
                    }
#endif
                }
#if os(macOS)
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
#else
                .onOpenURL { url in
                    handleIncomingURLs([url])
                }
#endif
                .task {
                    providerHealth.checkAll()
                }
                // Make informational text selectable throughout the app,
                // including sheets and popovers presented from this window.
                .textSelection(.enabled)
        }
        .defaultSize(width: 800, height: 620)
        .commands {
            AppUpdateCommands(updater: appUpdater)
            TorrentCreationCommands()
        }

        Window("Create Torrent", id: "torrent-creator") {
            TorrentCreatorView().environmentObject(downloadsVM)
        }
            .windowResizability(.contentSize)

        Window("Add Torrent for Seeding", id: "torrent-seeder") {
            TorrentSeederView().environmentObject(downloadsVM)
        }
            .windowResizability(.contentSize)

        Window("Edit Torrent", id: "torrent-editor") {
            TorrentCreatorView(isEditing: true).environmentObject(downloadsVM)
        }
            .windowResizability(.contentSize)

#if os(macOS)
        Settings {
            NativeSettingsWindow()
                .environmentObject(downloadsVM)
                .environmentObject(seedingPreferences)
                .environmentObject(searchPreferences)
                .environmentObject(downloadLocation)
                .environmentObject(automation)
                .environmentObject(providerHealth)
                .environmentObject(appUpdater)
        }
        .windowResizability(.contentSize)
#endif
    }
}

#if os(macOS)
/// Applies the initial content size once, including a restored larger frame.
struct MainWindowSizeController: NSViewRepresentable {
    let contentSize: CGSize

    func makeNSView(context: Context) -> ControllerView { ControllerView(contentSize: contentSize) }
    func updateNSView(_ nsView: ControllerView, context: Context) {
        nsView.contentSize = contentSize
        nsView.applySizeIfNeeded()
    }

    final class ControllerView: NSView {
        var contentSize: CGSize
        private var didApplySize = false
        init(contentSize: CGSize) {
            self.contentSize = contentSize
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) {
            contentSize = .zero
            super.init(coder: coder)
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applySizeIfNeeded()
        }
        func applySizeIfNeeded() {
            guard !didApplySize, let window else { return }
            didApplySize = true
            let previousFrame = window.frame
            let targetFrame = window.frameRect(forContentRect: NSRect(origin: .zero, size: contentSize))
            var frame = previousFrame
            frame.size = targetFrame.size
            frame.origin.y = previousFrame.maxY - frame.height
            window.setFrame(frame, display: true, animate: false)
        }
    }
}
#endif
