import XCTest
import TelegramCore
@testable import PasscodeUI

final class PasscodeWalletGateTests: XCTestCase {
    func testLockWalletStaysHiddenUntilTheAppInstallsTheEditionGate() {
        var configuration = AppConfiguration.defaultValue
        configuration.data = .dictionary(["wallet_available": .bool(true)])
        XCTAssertFalse(PasscodeCredentialHooks().walletIsAvailable(configuration))
    }
}
