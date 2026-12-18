import XCTest
import SwiftSignalKit
@testable import PreviewSenderUI

final class PreviewPreparationTests: XCTestCase {
    private final class Job {
        private var send: ((Int) -> Void)?
        private(set) var started = 0
        private(set) var cancelled = 0

        var signal: Signal<Int, NoError> {
            return Signal { subscriber in
                self.started += 1
                self.send = subscriber.putNext
                return ActionDisposable { self.cancelled += 1 }
            }
        }

        func finish(_ value: Int) {
            self.send?(value)
        }
    }

    func testQueuesAreBoundedAndOrderingFollowsSelection() {
        let jobs = (0 ..< 4).map { _ in Job() }
        var results: [[Int]] = []
        let disposable = previewPreparationBatch(jobs.map { $0.signal }, limit: 2).start(next: { results.append($0) })
        defer { disposable.dispose() }
        XCTAssertEqual(jobs.map { $0.started }, [1, 1, 0, 0])
        jobs[1].finish(20)
        XCTAssertEqual(jobs.map { $0.started }, [1, 1, 0, 1])
        jobs[3].finish(40)
        jobs[0].finish(10)
        XCTAssertTrue(results.isEmpty)
        jobs[2].finish(30)
        XCTAssertEqual(results, [[10, 20, 30, 40]])
    }

    func testChangingSelectionCancelsActiveWorkAndDropsLateResults() {
        let selection = ValuePromise<Int?>(ignoreRepeated: true)
        let jobs = [Job(), Job(), Job()]
        var committed: [[Int]] = []
        let pipeline = prepareLatestPreview(selection.get()) { value -> Signal<[Int], NoError> in
            return previewPreparationBatch([jobs[value].signal, jobs[value + 1].signal], limit: 1)
        }
        let disposable = pipeline.start(next: { committed.append($0) })
        defer { disposable.dispose() }
        selection.set(0)
        selection.set(nil)
        XCTAssertEqual(jobs[0].cancelled, 1)
        XCTAssertEqual(jobs[1].started, 0)
        selection.set(1)
        jobs[0].finish(10)
        jobs[1].finish(20)
        jobs[2].finish(30)
        XCTAssertEqual(committed, [[20, 30]])
    }

    func testPendingSelectionDoesNotReplaceTheLastCommittedBaseline() {
        let selection = ValuePromise<Int?>(ignoreRepeated: true)
        let jobs = [Job(), Job(), Job()]
        var visible = 0
        var baselines: [Int] = []
        let pipeline = prepareLatestPreview(selection.get()) { index -> Signal<Int, NoError> in
            baselines.append(visible)
            return jobs[index].signal
        }
        let disposable = pipeline.start(next: { visible = $0 })
        defer { disposable.dispose() }
        selection.set(0)
        jobs[0].finish(10)
        selection.set(1)
        selection.set(2)
        jobs[1].finish(20)
        XCTAssertEqual(visible, 10)
        jobs[2].finish(30)
        XCTAssertEqual(visible, 30)
        XCTAssertEqual(baselines, [0, 10, 10])
    }

    func testClosingDisposesAllRunningRequestsWithoutStartingPendingOnes() {
        let jobs = [Job(), Job(), Job()]
        let disposable = previewPreparationBatch(jobs.map { $0.signal }, limit: 2).start(next: { _ in XCTFail("closed batch delivered") })
        disposable.dispose()
        jobs[1].finish(20)
        jobs[0].finish(10)
        XCTAssertEqual(jobs.map { $0.cancelled }, [1, 1, 0])
        XCTAssertEqual(jobs[2].started, 0)
    }

    func testPlaceholderOnlyAndSynchronousBatchesCommitOnce() {
        for values in [[], [1], [1, 2, 3, 4, 5]] {
            let signals = values.map { Signal<Int, NoError>.single($0) }
            var results: [[Int]] = []
            var completions = 0
            let disposable = previewPreparationBatch(signals, limit: 2).start(next: { results.append($0) }, completed: { completions += 1 })
            disposable.dispose()
            XCTAssertEqual(results, [values])
            XCTAssertEqual(completions, 1)
        }
    }
}
