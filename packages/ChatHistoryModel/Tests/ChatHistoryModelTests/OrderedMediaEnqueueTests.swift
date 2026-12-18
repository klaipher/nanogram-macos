import XCTest
import SwiftSignalKit
@testable import ChatHistoryModel

final class OrderedMediaEnqueueTests: XCTestCase {
    func testSlowMovieIsSubmittedBeforeAnImmediatelyReadyFile() throws {
        var submitted: [Int] = []
        var ids: [Int] = []
        var release: (() -> Void)?
        let movie = Signal<[Int], NoError> { subscriber in
            release = {
                submitted.append(1)
                subscriber.putNext([101])
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
        let file = Signal<[Int], NoError> { subscriber in
            submitted.append(2)
            subscriber.putNext([102])
            subscriber.putCompletion()
            return EmptyDisposable
        }
        let request = orderedMediaEnqueue([movie, file]).start(next: { ids = $0 })
        defer { request.dispose() }
        XCTAssertTrue(submitted.isEmpty)
        let finish = try XCTUnwrap(release)
        finish()
        XCTAssertEqual(submitted, [1, 2])
        XCTAssertEqual(ids, [101, 102])
    }

    func testCancellationDoesNotStartAnotherUpload() {
        var stopped = false
        let stalled = Signal<[Int], NoError> { _ in
            ActionDisposable { stopped = true }
        }
        let later = Signal<[Int], NoError> { _ in
            XCTFail("Cancelled item was started")
            return EmptyDisposable
        }
        let request = orderedMediaEnqueue([stalled, later]).start()
        request.dispose()
        XCTAssertTrue(stopped)
    }
}
