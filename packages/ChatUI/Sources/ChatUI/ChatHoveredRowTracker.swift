import Cocoa
import HostedRows
import TGUIKit

final class ChatHoveredRowTracker {
    private weak var source: ChatSelectTextSource?
    private weak var previous: HostedRowView?

    init(source: ChatSelectTextSource) {
        self.source = source
    }

    func update(windowLocation: NSPoint) {
        guard let source else {
            return
        }
        var current: HostedRowView?
        if let documentView = source.selectionDocumentView {
            let point = documentView.convert(windowLocation, from: nil)
            let row = source.selectionRow(at: point)
            if row >= 0 {
                current = source.selectionRowView(at: row)
            }
        }
        if let previous, previous !== current {
            previous.updateMouse(animated: true)
        }
        current?.updateMouse(animated: true)
        previous = current
    }
}
