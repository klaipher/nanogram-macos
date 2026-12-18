import XCTest
import Foundation
@testable import TelegramCallsCore

final class DeviceChangeObservationTests: XCTestCase {
    func testOnlyRegisteredNamesTriggerAndEveryObserverIsRemoved() {
        let center = NotificationCenter()
        let names = [Notification.Name("input"), Notification.Name("output")]
        let updates = expectation(description: "one update per device event")
        updates.expectedFulfillmentCount = names.count
        updates.assertForOverFulfill = true
        autoreleasepool {
            let observation = DeviceChangeObservation(center: center, names: names) { _ in updates.fulfill() }
            withExtendedLifetime(observation) {
                center.post(name: Notification.Name("irrelevant"), object: nil)
                names.forEach { center.post(name: $0, object: nil) }
            }
        }
        names.forEach { center.post(name: $0, object: nil) }
        wait(for: [updates], timeout: 1)
    }
}
