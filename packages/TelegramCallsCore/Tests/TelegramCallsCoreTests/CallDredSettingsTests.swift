import XCTest
@testable import TelegramCallsCore

final class CallDredSettingsTests: XCTestCase {
    func testServerValueIsAJSONBooleanOnly() {
        XCTAssertNil(CallDredSettings.serverValue(customParameters: nil))
        XCTAssertNil(CallDredSettings.serverValue(customParameters: ""))
        XCTAssertNil(CallDredSettings.serverValue(customParameters: "{}"))
        XCTAssertNil(CallDredSettings.serverValue(customParameters: "not json"))
        XCTAssertNil(CallDredSettings.serverValue(customParameters: "[false]"))
        XCTAssertNil(CallDredSettings.serverValue(customParameters: #"{"audio_dred":1}"#))
        XCTAssertNil(CallDredSettings.serverValue(customParameters: #"{"audio_dred":0}"#))
        XCTAssertNil(CallDredSettings.serverValue(customParameters: #"{"audio_dred":"false"}"#))
        XCTAssertEqual(CallDredSettings.serverValue(customParameters: #"{"audio_dred":true}"#), true)
        XCTAssertEqual(CallDredSettings.serverValue(customParameters: #"{"audio_dred":false,"other":1}"#), false)
    }

    func testTheMacBridgeSupportsDred() {
        XCTAssertTrue(OngoingCallContext.supportsOpusDred)
    }

    func testLogLine() {
        XCTAssertEqual(
            CallDredSettings.logLine(customParameters: nil, bridgeSupportsDred: true),
            "Opus DRED (1:1): server audio_dred absent, weights built in"
        )
        XCTAssertEqual(
            CallDredSettings.logLine(customParameters: #"{"audio_dred":false}"#, bridgeSupportsDred: true),
            "Opus DRED (1:1): server audio_dred false, weights built in"
        )
        XCTAssertEqual(
            CallDredSettings.logLine(customParameters: #"{"audio_dred":true}"#, bridgeSupportsDred: false),
            "Opus DRED (1:1): server audio_dred true, weights built in, not in this build"
        )
    }
}
