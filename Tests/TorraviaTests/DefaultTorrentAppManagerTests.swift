#if os(macOS)
import Foundation
import UniformTypeIdentifiers
import XCTest
@testable import Torravia

final class DefaultTorrentAppManagerTests: XCTestCase {
    func testSummaryTextReflectsBothHandlers() {
        let torraviaURL = URL(fileURLWithPath: "/Applications/Torravia.app")
        let qbURL = URL(fileURLWithPath: "/Applications/qbittorrent.app")

        let allDefault = DefaultTorrentAppStatus(
            magnetHandlerURL: torraviaURL,
            torrentFileHandlerURL: torraviaURL,
            currentAppURL: torraviaURL
        )
        XCTAssertTrue(allDefault.isDefaultForAll)
        XCTAssertEqual(
            allDefault.summaryText,
            "Torravia is your default app for magnet links and .torrent files."
        )

        let otherHandler = DefaultTorrentAppStatus(
            magnetHandlerURL: qbURL,
            torrentFileHandlerURL: torraviaURL,
            currentAppURL: torraviaURL
        )
        XCTAssertFalse(otherHandler.handlesMagnetLinks)
        XCTAssertTrue(otherHandler.handlesTorrentFiles)
        XCTAssertFalse(otherHandler.isDefaultForAll)
        XCTAssertEqual(
            otherHandler.summaryText,
            "Magnet links: qbittorrent · .torrent files: Torravia"
        )

        let unsetHandler = DefaultTorrentAppStatus(
            magnetHandlerURL: nil,
            torrentFileHandlerURL: nil,
            currentAppURL: torraviaURL
        )
        XCTAssertEqual(
            unsetHandler.summaryText,
            "Magnet links: Not set · .torrent files: Not set"
        )
    }

    func testSetAsDefaultRegistersMagnetAndTorrentTypes() async throws {
        let appURL = URL(fileURLWithPath: "/Applications/Torravia.app")
        final class Recorder: @unchecked Sendable {
            var schemes: [String] = []
            var types: [String] = []
        }
        let recorder = Recorder()

        let updated = try await DefaultTorrentAppManager.setAsDefault(
            appURL: appURL,
            registerScheme: { url, scheme in
                XCTAssertEqual(url, appURL)
                recorder.schemes.append(scheme)
            },
            registerContentType: { url, contentType in
                XCTAssertEqual(url, appURL)
                recorder.types.append(contentType.identifier)
            },
            statusProvider: { url in
                DefaultTorrentAppStatus(
                    magnetHandlerURL: url,
                    torrentFileHandlerURL: url,
                    currentAppURL: url
                )
            }
        )

        XCTAssertEqual(recorder.schemes, ["magnet"])
        XCTAssertFalse(recorder.types.isEmpty)
        XCTAssertTrue(updated.isDefaultForAll)
    }

    func testSetAsDefaultPropagatesMagnetRegistrationError() async {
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
            XCTFail("Expected magnet registration error to be thrown")
        } catch SampleError.denied {
            // Expected
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}
#endif
