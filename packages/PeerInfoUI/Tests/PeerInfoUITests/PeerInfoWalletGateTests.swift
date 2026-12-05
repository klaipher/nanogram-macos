import XCTest
import TelegramCore
@testable import PeerInfoUI

final class PeerInfoWalletGateTests: XCTestCase {
    func testSendMoneyStaysHiddenUntilTheAppInstallsTheEditionGate() {
        var configuration = AppConfiguration.defaultValue
        configuration.data = .dictionary(["wallet_available": .bool(true)])
        XCTAssertFalse(PeerInfoUIHooks.placeholder.walletIsAvailable(configuration))
    }
}
