import XCTest
import MapKit
import TelegramMediaResources

final class MapSnapshotStyleTests: XCTestCase {
    @available(macOS 14.0, *)
    func testStandardSnapshotKeepsTheCropAndExcludesPointsOfInterest() throws {
        let options = MKMapSnapshotter.Options()
        options.size = CGSize(width: 48, height: 48)
        configurePlainMapSnapshot(options)
        let configuration = try XCTUnwrap(options.preferredConfiguration as? MKStandardMapConfiguration)
        let filter = try XCTUnwrap(configuration.pointOfInterestFilter)
        XCTAssertTrue(filter.excludes(.cafe))
        XCTAssertTrue(filter.excludes(.airport))
        XCTAssertEqual(options.size, CGSize(width: 48, height: 48))
    }
}
