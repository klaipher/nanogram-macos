import XCTest
import NanogramDebug
@testable import CallVideoLayer

final class CallSandboxedAudioOptionTests: XCTestCase {
    private let optionId = "calls.sandboxedAudio"
    private let callClientKey = "CallsRemoteOpusAudio"
    private var suiteNames: [String] = []

    override func tearDown() {
        for suiteName in self.suiteNames {
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
        }
        self.suiteNames = []
        super.tearDown()
    }

    private func makeDefaults() throws -> UserDefaults {
        let suiteName = "CallSandboxedAudioOptionTests.\(UUID().uuidString)"
        self.suiteNames.append(suiteName)
        return try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    private func makeSettings(_ defaults: UserDefaults) -> NanogramDebugSettings {
        let settings = NanogramDebugSettings(defaults: defaults)
        for option in CallVideoDebugOptions.all + CallAudioDebugOptions.all + CallSystemDebugOptions.all {
            settings.register(option)
        }
        return settings
    }

    func testIsAUserFacingCallSwitchStoredInTheKeyTheCallClientReads() {
        let option = CallSystemDebugOptions.sandboxedAudio
        XCTAssertEqual(option.id, self.optionId)
        XCTAssertEqual(option.title, "Sandboxed call audio")
        XCTAssertEqual(option.section, CallSystemDebugOptions.userFacingSection)
        XCTAssertTrue(option.isUserFacing)
        XCTAssertEqual(option.kind, .toggle(defaultValue: true))
        XCTAssertEqual(option.defaultsKey, self.callClientKey)
        XCTAssertEqual(CallSystemDebugOptions.sandboxedAudioDefaultsKey, self.callClientKey)
        XCTAssertTrue(CallSystemDebugOptions.all.contains(option))
        XCTAssertNotEqual(option.defaultsKey, CallSystemDebugOptions.sandboxedVideo.defaultsKey)
        XCTAssertTrue(option.userFootnote?.contains("separate, protected process") ?? false)
        XCTAssertTrue(option.userFootnote?.contains("Applies to the next call.") ?? false)
    }

    func testIsListedOnTheFeaturesScreenUnderCalls() throws {
        let defaults = try self.makeDefaults()
        let settings = self.makeSettings(defaults)
        let section = settings.sections(userFacing: true).first(where: { $0.title == CallSystemDebugOptions.userFacingSection })
        XCTAssertTrue(section?.options.contains(where: { $0.id == self.optionId }) ?? false)
        XCTAssertFalse(settings.sections(userFacing: false).contains(where: { $0.options.contains(where: { $0.id == self.optionId }) }))
    }

    func testUnsetKeyReadsOn() throws {
        let defaults = try self.makeDefaults()
        let settings = self.makeSettings(defaults)
        XCTAssertNil(defaults.object(forKey: self.callClientKey))
        XCTAssertTrue(settings.bool(self.optionId))
        XCTAssertFalse(settings.isOverridden(self.optionId))
    }

    func testSwitchingOffWritesFalseToTheCallClientKeyOnly() throws {
        let defaults = try self.makeDefaults()
        let settings = self.makeSettings(defaults)
        settings.set(self.optionId, bool: false)
        XCTAssertEqual(defaults.object(forKey: self.callClientKey) as? Bool, false)
        XCTAssertNil(defaults.object(forKey: "nanogram.debug." + self.optionId))
        XCTAssertNil(defaults.object(forKey: CallSystemDebugOptions.sandboxedVideoDefaultsKey))
        settings.set(self.optionId, bool: true)
        XCTAssertEqual(defaults.object(forKey: self.callClientKey) as? Bool, true)
    }

    func testValueStoredByTheDeveloperRowShows() throws {
        let defaults = try self.makeDefaults()
        let settings = self.makeSettings(defaults)
        defaults.set(false, forKey: self.callClientKey)
        XCTAssertFalse(settings.bool(self.optionId))
    }

    func testResetToDefaultsClearsTheKey() throws {
        let defaults = try self.makeDefaults()
        let settings = self.makeSettings(defaults)
        settings.set(self.optionId, bool: false)
        settings.resetUserFacing()
        XCTAssertNil(defaults.object(forKey: self.callClientKey))
        XCTAssertTrue(settings.bool(self.optionId))
    }

    func testDeveloperResetLeavesTheSwitchAlone() throws {
        let defaults = try self.makeDefaults()
        let settings = self.makeSettings(defaults)
        settings.set(self.optionId, bool: false)
        settings.resetAll()
        XCTAssertEqual(defaults.object(forKey: self.callClientKey) as? Bool, false)
    }
}
