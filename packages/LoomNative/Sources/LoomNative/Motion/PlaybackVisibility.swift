import AppKit
import SwiftSignalKit
import ObjectiveC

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

/// What decides whether a window can show animated content. The window level does not matter: call windows
/// (.statusBar), a pinned group call (.popUpMenu) and full-screen video (.screenSaver) are real, visible windows.
/// Only the menu-bar status item window (NSStatusBarWindow) is skipped, since it is on screen while the app has nothing to animate.
public struct RenderingWindowState: Equatable {
    public let isOnScreen: Bool
    public let isMiniaturized: Bool
    public let isOcclusionVisible: Bool
    public let isStatusItem: Bool
    public let hasContentArea: Bool

    public init(isOnScreen: Bool, isMiniaturized: Bool, isOcclusionVisible: Bool, isStatusItem: Bool = false, hasContentArea: Bool) {
        self.isOnScreen = isOnScreen
        self.isMiniaturized = isMiniaturized
        self.isOcclusionVisible = isOcclusionVisible
        self.isStatusItem = isStatusItem
        self.hasContentArea = hasContentArea
    }

    @MainActor public init(_ window: NSWindow) {
        self.init(isOnScreen: window.isVisible, isMiniaturized: window.isMiniaturized, isOcclusionVisible: window.occlusionState.contains(.visible), isStatusItem: RenderingWindowState.isStatusItemWindow(window), hasContentArea: window.frame.width > 1 && window.frame.height > 1)
    }

    public static func isStatusItemWindow(_ window: NSWindow) -> Bool {
        var current: AnyClass? = type(of: window)
        while let candidate = current, candidate != NSWindow.self {
            if String(describing: candidate).hasPrefix("NSStatusBarWindow") {
                return true
            }
            current = class_getSuperclass(candidate)
        }
        return false
    }

    public var canShowAnimatedContent: Bool {
        return self.isOnScreen && !self.isMiniaturized && self.isOcclusionVisible && self.hasContentArea && !self.isStatusItem
    }
}

public enum RenderingVisibility {
    public static func isVisible(isAppHidden: Bool, isAppOcclusionVisible: Bool, windows: [RenderingWindowState]) -> Bool {
        guard !isAppHidden, isAppOcclusionVisible else {
            return false
        }
        return windows.contains(where: { $0.canShowAnimatedContent })
    }

    @MainActor public static func isApplicationVisible() -> Bool {
        guard let app = NSApp else {
            return false
        }
        return isVisible(isAppHidden: app.isHidden, isAppOcclusionVisible: app.occlusionState.contains(.visible), windows: app.windows.map { RenderingWindowState($0) })
    }
}

public final class RenderingVisibilityMonitor: NSObject {
    public static let notificationNames: [Notification.Name] = [
        NSWindow.didChangeOcclusionStateNotification,
        NSWindow.didMiniaturizeNotification,
        NSWindow.didDeminiaturizeNotification,
        NSWindow.didBecomeKeyNotification,
        NSWindow.didChangeScreenNotification,
        NSApplication.didHideNotification,
        NSApplication.didUnhideNotification,
        NSApplication.didChangeOcclusionStateNotification,
    ]

    private let center: NotificationCenter
    private let onChange: () -> Void

    public init(center: NotificationCenter = .default, onChange: @escaping () -> Void) {
        self.center = center
        self.onChange = onChange
        super.init()
        for name in RenderingVisibilityMonitor.notificationNames + [NSWindow.willCloseNotification] {
            center.addObserver(self, selector: #selector(self.visibilityChanged(_:)), name: name, object: nil)
        }
    }

    @objc private func visibilityChanged(_ notification: Notification) {
        if notification.name == NSWindow.willCloseNotification || !Thread.isMainThread {
            Queue.mainQueue().justDispatch { [weak self] in self?.onChange() }
        } else {
            self.onChange()
        }
    }

    deinit {
        self.center.removeObserver(self)
    }
}
