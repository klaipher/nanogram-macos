import XCTest
import LiveCaptions
@testable import LiveCaptionsServer

final class LanguageIdentificationXPCTests: XCTestCase {
    func testDecodeAcceptsUpToTheMaximumAndClampsValues() {
        let maximum = LiveCaptionsXPCInterface.maximumLanguageSamples
        let full = LiveCaptionsXPCInterface.encode([Float](repeating: 0.25, count: maximum))
        XCTAssertEqual(LiveCaptionsXPCInterface.decodeLanguageSamples(full)?.count, maximum)
        let clamped = LiveCaptionsXPCInterface.encode([2, -3, .nan, .infinity, 0.5])
        XCTAssertEqual(LiveCaptionsXPCInterface.decodeLanguageSamples(clamped) ?? [], [1, -1, 0, 0, 0.5])
    }

    func testDecodeRefusesOversizedAndMisalignedPayloads() {
        let oversized = LiveCaptionsXPCInterface.encode([Float](repeating: 0, count: LiveCaptionsXPCInterface.maximumLanguageSamples + 1))
        XCTAssertNil(LiveCaptionsXPCInterface.decodeLanguageSamples(oversized))
        XCTAssertNil(LiveCaptionsXPCInterface.decodeLanguageSamples(Data([1, 2, 3])))
    }

    func testTheClientGetsNoVerdictFromAServiceWithoutALanguageModel() throws {
        let service = LiveCaptionsService()
        service.requiresSandbox = false
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { listener.invalidate() }
        let endpoint = listener.endpoint
        let client = LiveCaptionsLanguageClient(makeConnection: { NSXPCConnection(listenerEndpoint: endpoint) })
        defer { client.invalidate() }
        let model = FileManager.default.temporaryDirectory.appendingPathComponent("lid-\(UUID().uuidString)")
        try Data([1, 2, 3]).write(to: model)
        defer { try? FileManager.default.removeItem(at: model) }
        let done = expectation(description: "identify")
        client.identify(model: model, samples: [Float](repeating: 0.1, count: 16_000)) { verdict in
            XCTAssertNil(verdict)
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }
}
