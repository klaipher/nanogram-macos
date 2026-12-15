import AppKit

/// Shared between the Send Report work queue and the progress sheet: the sheet cancels, the work reads
/// `isCancelled` between files and between blocks, and reports progress back.
public final class NanogramReportControl: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private let onProgress: @Sendable (NanogramReportProgress) -> Void

    public init(onProgress: @escaping @Sendable (NanogramReportProgress) -> Void = { _ in }) {
        self.onProgress = onProgress
    }

    public var isCancelled: Bool {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.cancelled
    }

    public func cancel() {
        self.lock.lock()
        self.cancelled = true
        self.lock.unlock()
    }

    public func report(_ progress: NanogramReportProgress) {
        self.onProgress(progress)
    }
}

public typealias NanogramReportJob = @Sendable (_ archive: URL, _ control: NanogramReportControl) throws -> Void

/// What the flow needs from a progress display: a label and fraction while the report is built, and a way to remove it.
public struct NanogramLogExportProgressHandle: Sendable {
    public var update: @MainActor @Sendable (_ fraction: Double, _ text: String) -> Void
    public var hide: @MainActor @Sendable () -> Void

    public init(update: @escaping @MainActor @Sendable (_ fraction: Double, _ text: String) -> Void, hide: @escaping @MainActor @Sendable () -> Void) {
        self.update = update
        self.hide = hide
    }
}

func nanogramReportProgressText(_ progress: NanogramReportProgress) -> String {
    let percent = Int((progress.fraction * 100).rounded())
    return "Preparing report \(percent)% (\(progress.filesDone) of \(progress.filesTotal) files)" //TODOLANG
}

/// A sheet (or a floating panel without a window) with a bar and Cancel, shown while the report is written.
@MainActor
final class NanogramReportProgressSheet: NSObject {
    private let panel: NSPanel
    private let indicator = NSProgressIndicator()
    private let label = NSTextField(labelWithString: "")
    private let onCancel: @MainActor () -> Void
    private weak var parent: NSWindow?
    private var isShown = false

    init(onCancel: @escaping @MainActor () -> Void) {
        self.onCancel = onCancel
        self.panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 112), styleMask: [.titled], backing: .buffered, defer: true)
        super.init()
        self.panel.title = "Send Report" //TODOLANG
        self.panel.isReleasedWhenClosed = false
        let content = self.panel.contentView ?? NSView(frame: NSRect(x: 0, y: 0, width: 380, height: 112))
        self.label.frame = NSRect(x: 20, y: 68, width: 340, height: 20)
        self.label.lineBreakMode = .byTruncatingTail
        self.label.stringValue = "Preparing report…" //TODOLANG
        self.indicator.frame = NSRect(x: 20, y: 46, width: 340, height: 12)
        self.indicator.style = .bar
        self.indicator.isIndeterminate = false
        self.indicator.minValue = 0
        self.indicator.maxValue = 1
        self.indicator.doubleValue = 0
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelPressed(_:))) //TODOLANG
        cancel.frame = NSRect(x: 280, y: 10, width: 80, height: 28)
        cancel.keyEquivalent = "\u{1b}"
        content.addSubview(self.label)
        content.addSubview(self.indicator)
        content.addSubview(cancel)
        if self.panel.contentView == nil {
            self.panel.contentView = content
        }
    }

    func present(on window: NSWindow?) {
        guard !self.isShown else {
            return
        }
        self.isShown = true
        if let window = window, window.isVisible {
            self.parent = window
            window.beginSheet(self.panel, completionHandler: nil)
        } else {
            self.panel.center()
            self.panel.makeKeyAndOrderFront(nil)
        }
    }

    func update(fraction: Double, text: String) {
        self.indicator.doubleValue = min(1, max(0, fraction))
        self.label.stringValue = text
    }

    func hide() {
        guard self.isShown else {
            return
        }
        self.isShown = false
        if let parent = self.parent {
            parent.endSheet(self.panel)
        }
        self.panel.orderOut(nil)
        self.parent = nil
    }

    @objc private func cancelPressed(_ sender: Any?) {
        self.label.stringValue = "Cancelling…" //TODOLANG
        self.onCancel()
    }
}
