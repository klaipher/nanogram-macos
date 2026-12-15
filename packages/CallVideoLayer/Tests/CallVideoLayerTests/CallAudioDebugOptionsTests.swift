import XCTest
import NanogramDebug
@testable import CallVideoLayer

final class CallAudioDebugOptionsTests: XCTestCase {
    private func makeSettings() -> NanogramDebugSettings {
        let suite = "CallAudioDebugOptionsTests.\(UUID().uuidString)"
        return NanogramDebugSettings(defaults: UserDefaults(suiteName: suite)!)
    }

    func testIdsAreUniqueAndDoNotClashWithVideo() {
        let ids = (CallAudioDebugOptions.all + CallVideoDebugOptions.all).map { $0.id }
        XCTAssertEqual(Set(ids).count, ids.count)
        for option in CallAudioDebugOptions.all {
            XCTAssertTrue(option.id.hasPrefix("calls."), option.id)
            XCTAssertEqual(option.section, CallVideoDebugOptions.section)
        }
    }

    func testGroupNoiseAndThermalLimitsAreDebugOnlyNotNanogramFeatures() {
        XCTAssertFalse(CallAudioDebugOptions.groupNoiseMode.isUserFacing)
        XCTAssertFalse(CallSystemDebugOptions.thermalVideoLadder.isUserFacing)
        XCTAssertEqual(CallSystemDebugOptions.thermalVideoLadder.kind, .toggle(defaultValue: true))
        XCTAssertEqual(CallSystemDebugOptions.thermalVideoLadder.id, "calls.thermalVideoLadder")
    }

    func testGroupNoiseDefaultsToRNNoiseOnly() {
        let settings = self.makeSettings()
        _ = CallVideoDebugOptions.install(in: settings)
        XCTAssertEqual(settings.choice("calls.groupNoiseMode"), "rnnoise")
    }

    func testExperimentsTheOwnerRemovedAreGoneWithTheirStoredValues() {
        let settings = self.makeSettings()
        settings.set("calls.audioWorkgroup", bool: true)
        settings.set("calls.threadQoS", bool: true)
        _ = CallVideoDebugOptions.install(in: settings)
        defer {
            CallPowerGovernor.shared.stop()
        }
        let ids = (CallVideoDebugOptions.all + CallAudioDebugOptions.all + CallSystemDebugOptions.all).map { $0.id }
        XCTAssertFalse(ids.contains("calls.audioWorkgroup"))
        XCTAssertFalse(ids.contains("calls.threadQoS"))
        XCTAssertFalse(settings.isOverridden("calls.audioWorkgroup"))
        XCTAssertFalse(settings.isOverridden("calls.threadQoS"))
    }

    func testChoiceMapping() {
        XCTAssertEqual(CallAudioDebugOptions.groupNoiseModeValue("both"), 0)
        XCTAssertEqual(CallAudioDebugOptions.groupNoiseModeValue("apm"), 1)
        XCTAssertEqual(CallAudioDebugOptions.groupNoiseModeValue("rnnoise"), 2)
        XCTAssertEqual(CallAudioDebugOptions.groupNoiseModeValue("garbage"), 0)
        XCTAssertEqual(CallAudioDebugOptions.groupNoiseModeValue(nil), 0)
    }

    func testChoicesAreOfferedAndDefaultsExist() {
        for option in CallAudioDebugOptions.all {
            if case let .choice(options, defaultValue) = option.kind {
                XCTAssertTrue(options.contains(where: { $0.id == defaultValue }), option.id)
            }
        }
    }

    func testOverrideReachesSettings() {
        let settings = self.makeSettings()
        let observations = CallVideoDebugOptions.install(in: settings)
        settings.set("calls.groupNoiseMode", choice: "both")
        XCTAssertEqual(settings.choice("calls.groupNoiseMode"), "both")
        withExtendedLifetime(observations) {}
    }
}
