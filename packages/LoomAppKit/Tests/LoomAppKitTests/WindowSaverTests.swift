import XCTest
@testable import LoomAppKit

final class WindowSaverTests: XCTestCase {
    func testTheSavedFrameRoundTripsThroughASecureArchive() throws {
        let saver = WindowSaver(name: "main", rect: NSRect(x: 10, y: 20, width: 800, height: 600), isFullScreen: true)
        let restored = try XCTUnwrap(WindowSaver.decode(saver.archivedData()))
        XCTAssertEqual(restored.rect, saver.rect)
        XCTAssertEqual(restored.requiredName, "main")
        XCTAssertTrue(restored.isFullScreen)
    }

    func testTheArchiveIsSecure() throws {
        let saver = WindowSaver(name: "secure", rect: NSRect(x: 1, y: 2, width: 3, height: 4), isFullScreen: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: saver.archivedData())
        XCTAssertTrue(WindowSaver.supportsSecureCoding)
        XCTAssertTrue(unarchiver.requiresSecureCoding)
    }

    func testAFrameSavedByTheOldNonSecureArchiveStillLoads() throws {
        let saver = WindowSaver(name: "legacy", rect: NSRect(x: 1, y: 2, width: 3, height: 4), isFullScreen: false)
        let archiver = NSKeyedArchiver(requiringSecureCoding: false)
        archiver.setClassName("_TtC7TGUIKit11WindowSaver", for: WindowSaver.self)
        archiver.encode(saver, forKey: NSKeyedArchiveRootObjectKey)
        let restored = try XCTUnwrap(WindowSaver.decode(archiver.encodedData))
        XCTAssertEqual(restored.rect, saver.rect)
        XCTAssertEqual(restored.requiredName, "legacy")
    }

    func testAnArchiveWithoutANameIsRejectedInsteadOfCrashing() throws {
        let archiver = NSKeyedArchiver(requiringSecureCoding: false)
        archiver.setClassName("TGUIKit.WindowSaver", for: NSDictionary.self)
        archiver.encode(NSDictionary(), forKey: NSKeyedArchiveRootObjectKey)
        archiver.finishEncoding()
        XCTAssertNil(WindowSaver.decode(archiver.encodedData))
    }
}
