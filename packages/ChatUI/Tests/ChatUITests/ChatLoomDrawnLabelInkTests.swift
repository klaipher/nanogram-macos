import XCTest
import CoreText
@testable import ChatUI

final class ChatLoomDrawnLabelInkTests: XCTestCase {
    private func line(_ text: String, size: CGFloat = 14) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size)]))
    }

    /// The per-label flipped 1x1 context the code used before r1215; the nil-context result must stay identical to it.
    private func flippedContextBounds(_ line: CTLine) throws -> CGRect {
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.textMatrix = CGAffineTransform(scaleX: 1.0, y: -1.0)
        context.textPosition = .zero
        return CTLineGetImageBounds(line, context)
    }

    func testMatchesTheFlippedContextForVariedLabels() throws {
        for text in ["Open", "Join group", "Ёжик ÅgjQ", "👍 Like", "مرحبا", "日本語", "x"] {
            for size in [10, 13, 17, 30] as [CGFloat] {
                let l = line(text, size: size)
                XCTAssertEqual(ChatLoomDrawnRichTextContent.labelInkBounds(of: l), try flippedContextBounds(l), "\(text) \(size)")
            }
        }
    }

    func testConcurrentCallsAgree() {
        let expected = ChatLoomDrawnRichTextContent.labelInkBounds(of: line("Join"))
        XCTAssertGreaterThan(expected.height, 0)
        let group = DispatchGroup()
        let lock = NSLock()
        var results: [CGRect] = []
        for _ in 0..<32 {
            DispatchQueue.global().async(group: group) {
                let ink = ChatLoomDrawnRichTextContent.labelInkBounds(of: self.line("Join"))
                lock.lock(); results.append(ink); lock.unlock()
            }
        }
        group.wait()
        XCTAssertEqual(results.count, 32)
        XCTAssertTrue(results.allSatisfy { $0 == expected })
    }
}
