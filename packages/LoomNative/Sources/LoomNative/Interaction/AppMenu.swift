import SwiftSignalKit
import AppKit
import ColorPalette
public final class AppMenu {
    public enum ItemMode {
        case normal
        case destruct
    }
    public enum AppearMode {
        case click
        case hover
        public var max: CGFloat {
            switch self {
            case .click:
                return 600
            case .hover:
                return 288
            }
        }
    }
    
    public struct Presentation {
        public let colors: ColorPalette
        public var textColor: NSColor {
            return colors.text
        }
        public var disabledTextColor: NSColor {
            return colors.grayText.withAlphaComponent(0.75)
        }
        public var highlightColor: NSColor {
            return colors.grayIcon.withAlphaComponent(0.15)
        }
        public var borderColor: NSColor {
            return colors.grayIcon.withAlphaComponent(0.14)
        }
        public var backgroundColor: NSColor {
            return colors.background.withAlphaComponent(0.7)
        }
        private var usesPlainGlass: Bool {
            return [systemPalette.name, whitePalette.name].contains(colors.name)
        }
        public var glassTintColor: NSColor? {
            if usesPlainGlass {
                return nil
            }
            return colors.background.withAlphaComponent(0.4)
        }
        public func backdropColor(nativeGlass: Bool, blur: Bool) -> NSColor {
            if nativeGlass && usesPlainGlass {
                return .clear
            }
            if nativeGlass || (blur && colors.isDark) {
                return colors.background.withAlphaComponent(0.35)
            }
            return blur ? .menuFallbackVeil(isDark: false) : colors.background
        }
        public var destructColor: NSColor {
            return colors.redUI
        }
        public var more: CGImage {
            let image = NSImage(named: "Icon_Menu_More")!
            return image.precomposed(colors.text, scale: System.backingScale)
        }
        public var selected: CGImage {
            let image = NSImage(named: "Icon_Menu_Selected")!
            return image.precomposed(colors.text, scale: System.backingScale)
        }
        public init(colors: ColorPalette) {
            self.colors = colors
        }
        public static func current(_ palette: ColorPalette) -> Presentation {
            return Presentation(colors: palette)
        }
        public func primaryColor(_ item: ContextMenuItem) -> NSColor {
            if item.isEnabled {
                switch item.itemMode {
                case .normal:
                    return self.textColor
                case .destruct:
                    return self.destructColor
                }
            } else {
                return self.disabledTextColor
            }
        }
        
        public func secondaryColor(_ item: ContextMenuItem) -> NSColor {
            return self.disabledTextColor
        }
    }
    
    private let menu: ContextMenu
    private let appearMode: AppearMode

    public init(menu: ContextMenu, appearMode: AppearMode = .click) {
        self.menu = menu
        self.appearMode = appearMode
    }

    public static var presenter: (
        activeMenu: () -> (window: NSWindow, name: String?)?,
        present: (ContextMenu, NSEvent, NSView, AppearMode) -> Void,
        closeAll: () -> Void,
        keepOpen: () -> Void
    )?

    public static var externalPresenter: ((ContextMenu, NSEvent, NSView) -> Bool)?

    public static func show(menu: ContextMenu, event: NSEvent, for view: NSView, appearMode: AppearMode = .click) {
        if !menu.isShown {
            if appearMode == .click, let externalPresenter, externalPresenter(menu, event, view) {
                return
            }
            let appMenu = AppMenu(menu: menu, appearMode: appearMode)
            appMenu.show(event: event, view: view)
        }
    }
    
    public var dismissOnPointerExit: Bool = false
    private var pointerWatcher: Foundation.Timer?
    private var scrollMonitor: Any?
    private var pointerAnchor: NSPoint?

    public func show(event: NSEvent, view: NSView) {
        NSCursor.arrow.set()
        Self.presenter?.present(menu, event, view, appearMode)
        if dismissOnPointerExit {
            startPointerWatch()
        }
    }

    public func closeIfPointerOutside() {
        guard menu.isShown, let window = Self.presenter?.activeMenu()?.window else {
            return
        }
        var zone = window.frame
        if let anchor = pointerAnchor {
            zone = zone.union(NSRect(x: anchor.x - 1, y: anchor.y - 1, width: 2, height: 2))
        }
        if !zone.insetBy(dx: -6, dy: -6).contains(NSEvent.mouseLocation) {
            Self.presenter?.closeAll()
        }
    }

    private func startPointerWatch() {
        stopPointerWatch()
        pointerAnchor = NSEvent.mouseLocation
        let startedAt = Date()
        var wasShown = false
        pointerWatcher = Foundation.Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [self] _ in
            if menu.isShown {
                wasShown = true
                closeIfPointerOutside()
            } else if wasShown || Date().timeIntervalSince(startedAt) > 3.5 {
                stopPointerWatch()
            }
        }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [self] event in
            if menu.isShown, event.window !== Self.presenter?.activeMenu()?.window {
                Self.presenter?.closeAll()
            }
            return event
        }
    }

    private func stopPointerWatch() {
        pointerWatcher?.invalidate()
        pointerWatcher = nil
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
        }
        scrollMonitor = nil
    }

    public static var external: (isShown: ([String]) -> Bool, closeAll: () -> Void)?
    public static var externalKeepOpen: (() -> Void)?

    public static func closeAll() {
        presenter?.closeAll()
        external?.closeAll()
    }

    public static func keepOpenOnNextMouseUp() {
        presenter?.keepOpen()
        externalKeepOpen?()
    }
}

public extension NSAppearance {
    static func themed(isDark: Bool) -> NSAppearance? {
        if #available(macOS 10.14, *) {
            return NSAppearance(named: isDark ? .darkAqua : .aqua)
        }
        return NSAppearance(named: isDark ? .vibrantDark : .aqua)
    }
}

public let AppMenuCursorAppearanceExtraHeight: CGFloat = 40

public protocol AppMenuCursorAppearance: AnyObject {
    var canAppearFromCursor: Bool { get }
    func appearFromCursor(_ point: NSPoint)
}

public extension NSColor {
    static func menuFallbackVeil(isDark: Bool) -> NSColor {
        return isDark ? .clear : NSColor.white.withAlphaComponent(0.45)
    }
}

public func contextMenuOnScreen(filterNames: [String] = []) -> Bool {
    if let active = AppMenu.presenter?.activeMenu() {
        return active.name.map { !filterNames.contains($0) } ?? true
    }
    return AppMenu.external?.isShown(filterNames) ?? false
}

public func contextOnScreen() -> NSWindow? {
    return AppMenu.presenter?.activeMenu()?.window
}
