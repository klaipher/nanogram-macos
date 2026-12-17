import AppKit
import LoomNative

/// Which display a shared sticker animation ticks on when layers on several displays show it. The layers that are in a
/// window report their display; the animation takes the display with the most layers, then the key window's, then the
/// lowest id (a fixed answer, so equal layouts never flip between displays).
enum InlineStickerDisplayChoice {
    static func choose(_ displays: [CGDirectDisplayID], keyWindowDisplay: CGDirectDisplayID?) -> CGDirectDisplayID? {
        guard !displays.isEmpty else {
            return nil
        }
        var counts: [CGDirectDisplayID: Int] = [:]
        for display in displays {
            counts[display, default: 0] += 1
        }
        let best = counts.values.max() ?? 0
        let leaders = counts.filter { $0.value == best }.map { $0.key }
        if let keyWindowDisplay = keyWindowDisplay, leaders.contains(keyWindowDisplay) {
            return keyWindowDisplay
        }
        return leaders.min()
    }
}

/// Follows the window that shows a layer: resolves the display the layer is on and calls `changed` when that window
/// moves to another screen. Re-run `refresh()` whenever the layer may have got another window (playback starts, the
/// view moved), because a layer has no notification of its own for entering a window.
final class LayerScreenFollower: NSObject {
    private weak var layer: CALayer?
    private let view: () -> NSView?
    private let changed: () -> Void
    private weak var observedWindow: NSWindow?

    init(layer: CALayer, view: @escaping () -> NSView?, changed: @escaping () -> Void) {
        self.layer = layer
        self.view = view
        self.changed = changed
        super.init()
    }

    @objc private func moved(_ notification: Notification) {
        self.changed()
    }

    var window: NSWindow? {
        guard Thread.isMainThread, #available(macOS 10.15, *) else { return nil }
        let view = self.view()
        if let window = MainActor.assumeIsolated({ view?.window }) { return window }
        let host = DisplayLinkTarget.hostingView(self.layer)
        return MainActor.assumeIsolated { host?.window }
    }

    /// The display of the window that shows the layer, nil while the layer is outside any window.
    var display: CGDirectDisplayID? {
        return (DisplayLinkTarget.hosting(self.view()) ?? DisplayLinkTarget.hosting(self.layer))?.id
    }

    func refresh() {
        let window = self.window
        guard window !== self.observedWindow else {
            return
        }
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeScreenNotification, object: nil)
        self.observedWindow = window
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(self.moved(_:)), name: NSWindow.didChangeScreenNotification, object: window)
        }
    }
}
