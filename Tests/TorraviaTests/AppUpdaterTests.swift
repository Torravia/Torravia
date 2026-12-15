import AppKit
import Foundation
import Testing
@testable import Torravia

@MainActor
struct AppUpdaterTests {
    @Test func publicBuildHasSparkleConfigurationAndSupport() {
        let updater = AppUpdater(startUpdater: false)
#if TORRAVIA_PRIVATE
        #expect(!updater.isSupported)
#else
        #expect(updater.isSupported)
        #expect(AppUpdater.hasValidConfiguration(in: .main))
        let feedURL = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String
        #expect(feedURL == "https://github.com/Torravia/Torravia/releases/latest/download/appcast.xml")
        let publicKey = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String
        #expect(publicKey?.isEmpty == false)
        #expect(Bundle.main.object(forInfoDictionaryKey: "SUEnableInstallerLauncherService") as? Bool == true)
#endif
        #expect(updater.currentVersionDescription.hasPrefix("Version "))
    }

    @Test func generalSettingsShowsUpdatesSectionOnlyWhenSupported() throws {
        let suite = "AppUpdaterTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = SeedingPreferencesStore(userDefaults: defaults)
        let search = SearchPreferencesStore(userDefaults: defaults)
        let location = DownloadLocationStore(userDefaults: defaults)
        let automation = DownloadAutomationStore(userDefaults: defaults)
        let downloads = DownloadsViewModel(preferences: preferences, downloadLocation: location, automation: automation, startServices: false)
        let health = ProviderHealthStore()
        let updater = AppUpdater(startUpdater: false)

        let view = UnifiedSettingsDocumentView(
            category: .general,
            preferences: preferences,
            searchPreferences: search,
            downloadLocation: location,
            downloadsVM: downloads,
            automation: automation,
            providerHealth: health,
            appUpdater: updater
        )
        let text = view.textView.string
#if TORRAVIA_PRIVATE
        #expect(!text.contains("Automatically check for updates"))
#else
        #expect(text.contains("Updates"))
        #expect(text.contains("Automatically check for updates"))
        #expect(text.contains(updater.currentVersionDescription))
#endif
    }
}
