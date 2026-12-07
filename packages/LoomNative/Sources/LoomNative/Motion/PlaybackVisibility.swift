import AppKit

public enum PlaybackVisibility {
    public static func addObserver(_ observer: Any, selector: Selector, window: NSWindow) {
        let center = NotificationCenter.default
        center.addObserver(observer, selector: selector, name: NSWindow.didChangeOcclusionStateNotification, object: window)
        center.addObserver(observer, selector: selector, name: NSApplication.didHideNotification, object: nil)
        center.addObserver(observer, selector: selector, name: NSApplication.didUnhideNotification, object: nil)
    }

    public static func isVisible(isKeyWindow: Bool, isWindowVisible: Bool, isAppHidden: Bool) -> Bool {
        return isKeyWindow && isWindowVisible && !isAppHidden
    }
}

public extension NSView {
    var isPlaybackVisible: Bool {
        return self.isPlaybackVisible(ignoringKeyWindow: false)
    }

    func isPlaybackVisible(ignoringKeyWindow: Bool) -> Bool {
        guard let window = self.window else {
            return false
        }
        return PlaybackVisibility.isVisible(isKeyWindow: window.isKeyWindow || ignoringKeyWindow, isWindowVisible: window.occlusionState.contains(.visible), isAppHidden: NSApp?.isHidden ?? false)
    }
}
