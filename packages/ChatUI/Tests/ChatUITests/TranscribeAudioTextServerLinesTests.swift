import AppKit
import XCTest
import ChatHistoryModel
import TGUIKit
@testable import ChatUI

final class TranscribeAudioTextServerLinesTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func data(_ lines: [TranscribeServerLine], pending: Bool = false, perform: @escaping (TranscribeServerAction) -> Void) -> ChatMediaVoiceLayoutParameters.TranscribeData {
        ChatMediaVoiceLayoutParameters.TranscribeData(state: .state(.revealed(true)), text: nil, isPending: pending, fontColor: .black,
                                                      backgroundColor: .blue, serverLines: lines, performServerAction: perform)
    }

    func testNativeTranscriptionDrawsTheServerLineInTheReservedSpaceAndForwardsTheClick() throws {
        var actions: [TranscribeServerAction] = []
        let value = data([TranscribeServerLine(kind: .askServer(.unlimited), highlighted: false)]) { actions.append($0) }
        let size = NSSize(width: 200, height: 60)
        let view = TranscribeAudioTextView(frame: NSRect(origin: .zero, size: size))
        view.update(data: value, lineColor: .blue, animated: false)
        view.updateLayout(size: size, transition: .immediate)

        XCTAssertEqual(view.serverRows.count, 1)
        let row = try XCTUnwrap(view.serverRows.first)
        XCTAssertEqual(row.text, ChatTranscribeServerLines.title(TranscribeServerLine(kind: .askServer(.unlimited), highlighted: false)))
        XCTAssertFalse(row.text.isEmpty)
        XCTAssertEqual(row.frame.minY, size.height - value.serverLinesHeight + ChatMediaVoiceLayoutParameters.TranscribeData.serverLinesSpacing, accuracy: 0.5)
        XCTAssertEqual(row.frame.height, ChatMediaVoiceLayoutParameters.TranscribeData.serverLineHeight, accuracy: 0.5)
        XCTAssertLessThanOrEqual(row.frame.maxY, size.height + 0.5)
        XCTAssertGreaterThan(row.frame.width, 0)

        row.send(event: .Click)
        XCTAssertEqual(actions, [.askServer])
    }

    func testTheTrialCountIsASecondSmallerRowOfTheSameAction() throws {
        var actions: [TranscribeServerAction] = []
        let line = TranscribeServerLine(kind: .askServer(.trial(remaining: 2)), highlighted: true)
        let value = data([line, TranscribeServerLine(kind: .showDeviceText, highlighted: false)]) { actions.append($0) }
        let size = NSSize(width: 220, height: 90)
        let view = TranscribeAudioTextView(frame: NSRect(origin: .zero, size: size))
        view.update(data: value, lineColor: .blue, animated: false)
        view.updateLayout(size: size, transition: .immediate)

        let parts = ChatTranscribeServerLines.titleParts(line)
        let device = ChatTranscribeServerLines.title(TranscribeServerLine(kind: .showDeviceText, highlighted: false))
        XCTAssertEqual(view.serverRows.map(\.text), [parts.main] + (parts.sub.map { [$0] } ?? []) + [device])
        for (upper, lower) in zip(view.serverRows, view.serverRows.dropFirst()) {
            XCTAssertEqual(lower.frame.minY, upper.frame.maxY, accuracy: 0.5)
        }
        let last = try XCTUnwrap(view.serverRows.last)
        XCTAssertEqual(last.frame.maxY, size.height - value.serverLinesHeight + ChatMediaVoiceLayoutParameters.TranscribeData.serverLinesSpacing
                       + view.serverRows.reduce(CGFloat(0)) { $0 + $1.frame.height }, accuracy: 0.5)
        view.serverRows.forEach { $0.send(event: .Click) }
        XCTAssertEqual(actions, (parts.sub == nil ? [] : [.askServer]) + [.askServer, .showDeviceText])
        if parts.sub != nil {
            XCTAssertEqual(view.serverRows[1].frame.height, ChatMediaVoiceLayoutParameters.TranscribeData.serverSubLineHeight, accuracy: 0.5)
        }
    }

    func testRowsGoAwayWhileTheTranscriptionIsPendingOrHasNoLines() {
        let size = NSSize(width: 200, height: 60)
        let view = TranscribeAudioTextView(frame: NSRect(origin: .zero, size: size))
        view.update(data: data([TranscribeServerLine(kind: .askServer(.unlimited), highlighted: false)]) { _ in }, lineColor: .blue, animated: false)
        XCTAssertEqual(view.serverRows.count, 1)
        view.update(data: data([TranscribeServerLine(kind: .askServer(.unlimited), highlighted: false)], pending: true) { _ in }, lineColor: .blue, animated: false)
        XCTAssertTrue(view.serverRows.isEmpty)
        view.update(data: data([]) { _ in }, lineColor: .blue, animated: false)
        XCTAssertTrue(view.serverRows.isEmpty)
    }
}
