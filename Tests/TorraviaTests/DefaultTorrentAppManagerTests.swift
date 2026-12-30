#if os(macOS)
import Foundation
import UniformTypeIdentifiers
import Testing
@testable import Torravia

@MainActor
struct DefaultTorrentAppManagerTests {
    @Test func summaryTextReflectsBothHandlers() {
        let torraviaURL = URL(fileURLWithPath: "/Applications/Torravia.app")
        let qbURL = URL(fileURLWithPath: "/Applications/qbittorrent.app")

        let allDefault = DefaultTorrentAppStatus(
            magnetHandlerURL: torraviaURL,
            torrentFileHandlerURL: torraviaURL,
            currentAppURL: torraviaURL
        )
        #expect(allDefault.isDefaultForAll)
        #expect(
            allDefault.summaryText ==
            "Torravia is your default app for magnet links and .torrent files."
        )

        let otherHandler = DefaultTorrentAppStatus(
            magnetHandlerURL: qbURL,
            torrentFileHandlerURL: torraviaURL,
            currentAppURL: torraviaURL
        )
        #expect(!otherHandler.handlesMagnetLinks)
        #expect(otherHandler.handlesTorrentFiles)
        #expect(!otherHandler.isDefaultForAll)
        #expect(
            otherHandler.summaryText ==
            "Magnet links: qbittorrent · .torrent files: Torravia"
        )

        let unsetHandler = DefaultTorrentAppStatus(
            magnetHandlerURL: nil,
            torrentFileHandlerURL: nil,
            currentAppURL: torraviaURL
        )
        #expect(
            unsetHandler.summaryText ==
            "Magnet links: Not set · .torrent files: Not set"
        )
    }

    @Test func setAsDefaultRegistersMagnetAndTorrentTypes() async throws {
        let appURL = URL(fileURLWithPath: "/Applications/Torravia.app")
        actor Recorder {
            var schemes: [String] = []
            var types: [String] = []

            func recordScheme(_ scheme: String) { schemes.append(scheme) }
            func recordType(_ identifier: String) { types.append(identifier) }
        }
        let recorder = Recorder()

        let updated = try await DefaultTorrentAppManager.setAsDefault(
            appURL: appURL,
            registerScheme: { url, scheme in
                #expect(url == appURL)
                await recorder.recordScheme(scheme)
            },
            registerContentType: { url, contentType in
                #expect(url == appURL)
                await recorder.recordType(contentType.identifier)
            },
            statusProvider: { url in
                DefaultTorrentAppStatus(
                    magnetHandlerURL: url,
                    torrentFileHandlerURL: url,
                    currentAppURL: url
                )
            }
        )

        let schemes = await recorder.schemes
        let types = await recorder.types
        #expect(schemes == ["magnet"])
        #expect(!types.isEmpty)
        #expect(updated.isDefaultForAll)
    }

    @Test func setAsDefaultPropagatesMagnetRegistrationError() async {
        enum SampleError: Error { case denied }
        let appURL = URL(fileURLWithPath: "/Applications/Torravia.app")

        do {
            _ = try await DefaultTorrentAppManager.setAsDefault(
                appURL: appURL,
                registerScheme: { _, _ in throw SampleError.denied },
                registerContentType: { _, _ in },
                statusProvider: { url in
                    DefaultTorrentAppStatus(
                        magnetHandlerURL: nil,
                        torrentFileHandlerURL: nil,
                        currentAppURL: url
                    )
                }
            )
            Issue.record("Expected magnet registration error to be thrown")
        } catch SampleError.denied {
            // Expected
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }
}
#endif
