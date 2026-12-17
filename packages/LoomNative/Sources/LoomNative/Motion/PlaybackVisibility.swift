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

public struct RenderingWindowState: Equatable {
    public let isOnScreen: Bool
    public let isMiniaturized: Bool
    public let isOcclusionVisible: Bool
    public let levelRawValue: Int
    public let hasContentArea: Bool

    public init(isOnScreen: Bool, isMiniaturized: Bool, isOcclusionVisible: Bool, levelRawValue: Int, hasContentArea: Bool) {
        self.isOnScreen = isOnScreen
        self.isMiniaturized = isMiniaturized
        self.isOcclusionVisible = isOcclusionVisible
        self.levelRawValue = levelRawValue
        self.hasContentArea = hasContentArea
    }

    public init(_ window: NSWindow) {
        self.init(isOnScreen: window.isVisible, isMiniaturized: window.isMiniaturized, isOcclusionVisible: window.occlusionState.contains(.visible), levelRawValue: window.level.rawValue, hasContentArea: window.frame.width > 1 && window.frame.height > 1)
    }

    public var canShowAnimatedContent: Bool {
        return self.isOnScreen && !self.isMiniaturized && self.isOcclusionVisible && self.hasContentArea && self.levelRawValue < NSWindow.Level.statusBar.rawValue
    }
}

public enum RenderingVisibility {
    public static func isVisible(isAppHidden: Bool, isAppOcclusionVisible: Bool, windows: [RenderingWindowState]) -> Bool {
        guard !isAppHidden, isAppOcclusionVisible else {
            return false
        }
        return windows.contains(where: { $0.canShowAnimatedContent })
    }

    public static func isApplicationVisible() -> Bool {
        guard let app = NSApp else {
            return false
        }
        return isVisible(isAppHidden: app.isHidden, isAppOcclusionVisible: app.occlusionState.contains(.visible), windows: app.windows.map { RenderingWindowState($0) })
    }
}

public final class RenderingVisibilityMonitor {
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
    private var observers: [NSObjectProtocol] = []

    public init(center: NotificationCenter = .default, onChange: @escaping () -> Void) {
        self.center = center
        self.onChange = onChange
        for name in RenderingVisibilityMonitor.notificationNames {
            self.observers.append(center.addObserver(forName: name, object: nil, queue: nil, using: { [weak self] _ in
                if Thread.isMainThread {
                    self?.onChange()
                } else {
                    DispatchQueue.main.async {
                        self?.onChange()
                    }
                }
            }))
        }
        self.observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: nil, using: { [weak self] _ in
            DispatchQueue.main.async {
                self?.onChange()
            }
        }))
    }

    deinit {
        for observer in self.observers {
            self.center.removeObserver(observer)
        }
    }
}
