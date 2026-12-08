import XCTest
import NanogramDebug
@testable import NanogramRuntime

final class TranscribeOnServerButtonTests: XCTestCase {
    private func makeSettings() throws -> NanogramDebugSettings {
        let suite = "TranscribeOnServerButtonTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let settings = NanogramDebugSettings(defaults: defaults)
        settings.register(TranscribeOnServerButton.debugOption)
        return settings
    }

    func testOnByDefault() throws {
        XCTAssertTrue(TranscribeOnServerButton.isEnabled(in: try makeSettings()))
    }

    func testIsListedInNanogramFeatures() throws {
        let titles = try makeSettings().sections(userFacing: true).flatMap { $0.options.map { $0.title } }
        XCTAssertTrue(titles.contains("Show “Transcribe on Server” Button"))
        XCTAssertNotNil(TranscribeOnServerButton.debugOption.userFootnote)
    }

    func testSwitchOffAndReset() throws {
        let settings = try makeSettings()
        settings.set(TranscribeOnServerButton.optionId, bool: false)
        XCTAssertFalse(TranscribeOnServerButton.isEnabled(in: settings))
        settings.resetUserFacing()
        XCTAssertTrue(TranscribeOnServerButton.isEnabled(in: settings))
    }
}
