import Combine
import Foundation
import SwiftUI
#if os(macOS) && canImport(Sparkle) && !TORRAVIA_PRIVATE
import Sparkle
#endif

@MainActor
final class AppUpdater: NSObject, ObservableObject {
    @Published private(set) var canCheckForUpdates: Bool
    @Published var automaticallyChecksForUpdates: Bool {
        didSet {
            guard automaticallyChecksForUpdates != oldValue else { return }
            syncAutomaticChecksToEngine(automaticallyChecksForUpdates)
        }
    }
    @Published private(set) var lastCheckedAt: Date?

    /// Invoked right before Sparkle terminates and relaunches the app so active
    /// transfers can flush resume state cleanly.
    var onPrepareForRelaunch: (@MainActor () async -> Void)?

    let isSupported: Bool

    private let bundle: Bundle

#if os(macOS) && canImport(Sparkle) && !TORRAVIA_PRIVATE
    private var updaterController: SPUStandardUpdaterController?
    private var cancellables: Set<AnyCancellable> = []
    private var isSyncingFromEngine = false
#endif

    init(startUpdater: Bool = true, bundle: Bundle = .main) {
        self.bundle = bundle
#if os(macOS) && canImport(Sparkle) && !TORRAVIA_PRIVATE
        self.isSupported = true
        self.canCheckForUpdates = false
        self.automaticallyChecksForUpdates = true
        self.lastCheckedAt = nil
        super.init()

        let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        let shouldStart = startUpdater && !isRunningTests && Self.hasValidConfiguration(in: bundle)
        let controller = SPUStandardUpdaterController(
            startingUpdater: shouldStart,
            updaterDelegate: self,
            userDriverDelegate: nil
        )
        self.updaterController = controller
        self.canCheckForUpdates = controller.updater.canCheckForUpdates
        self.lastCheckedAt = controller.updater.lastUpdateCheckDate
        setAutomaticChecksFromEngine(controller.updater.automaticallyChecksForUpdates)

        controller.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: RunLoop.main)
            .sink { [weak self] canCheck in
                self?.canCheckForUpdates = canCheck
            }
            .store(in: &cancellables)

        controller.updater.publisher(for: \.automaticallyChecksForUpdates)
            .receive(on: RunLoop.main)
            .sink { [weak self] enabled in
                self?.setAutomaticChecksFromEngine(enabled)
            }
            .store(in: &cancellables)
#else
        self.isSupported = false
        self.canCheckForUpdates = false
        self.automaticallyChecksForUpdates = false
        self.lastCheckedAt = nil
        super.init()
#endif
    }

    var currentVersionDescription: String {
        let shortVersion = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let buildNumber = (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        switch (shortVersion, buildNumber) {
        case let (version?, build?) where !version.isEmpty && !build.isEmpty:
            return "Version \(version) (\(build))"
        case let (version?, _) where !version.isEmpty:
            return "Version \(version)"
        case let (_, build?) where !build.isEmpty:
            return "Build \(build)"
        default:
            return "Version unknown"
        }
    }

    var statusDescription: String {
        guard let lastCheckedAt else { return currentVersionDescription }
        let formatted = lastCheckedAt.formatted(date: .abbreviated, time: .shortened)
        return "\(currentVersionDescription) · Last checked \(formatted)"
    }

    func checkForUpdates() {
#if os(macOS) && canImport(Sparkle) && !TORRAVIA_PRIVATE
        updaterController?.checkForUpdates(nil)
#endif
    }

    static func hasValidConfiguration(in bundle: Bundle = .main) -> Bool {
        guard let feed = bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String,
              let url = URL(string: feed.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty else {
            return false
        }
        guard let publicKey = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              !publicKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        return true
    }

    private func syncAutomaticChecksToEngine(_ enabled: Bool) {
#if os(macOS) && canImport(Sparkle) && !TORRAVIA_PRIVATE
        guard !isSyncingFromEngine, let updater = updaterController?.updater else { return }
        if updater.automaticallyChecksForUpdates != enabled {
            updater.automaticallyChecksForUpdates = enabled
        }
#endif
    }

#if os(macOS) && canImport(Sparkle) && !TORRAVIA_PRIVATE
    private func setAutomaticChecksFromEngine(_ enabled: Bool) {
        isSyncingFromEngine = true
        automaticallyChecksForUpdates = enabled
        isSyncingFromEngine = false
    }
#endif
}

#if os(macOS) && canImport(Sparkle) && !TORRAVIA_PRIVATE
extension AppUpdater: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater,
                 shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard let prepare = onPrepareForRelaunch else { return false }
        Task { @MainActor in
            await prepare()
            installHandler()
        }
        return true
    }

    func updater(_ updater: SPUUpdater,
                 didFinishUpdateCycleFor updateCheck: SPUUpdateCheck,
                 error: (any Error)?) {
        lastCheckedAt = updater.lastUpdateCheckDate
    }
}
#endif

struct AppUpdateCommands: Commands {
    @ObservedObject var updater: AppUpdater

    var body: some Commands {
        if updater.isSupported {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    updater.checkForUpdates()
                }
                .disabled(!updater.canCheckForUpdates)
            }
        }
    }
}
