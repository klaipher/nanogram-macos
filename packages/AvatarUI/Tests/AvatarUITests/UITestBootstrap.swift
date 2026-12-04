import AppKit
import TGUIKit
import ColorPalette
import ThemeSettings
import TelegramTheme

enum UITestBootstrap {
    private static let installed: Void = {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        System.updateScaleFactor(2)
        System.liquidGlass = false
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in
                NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
                    NSColor.black.setFill()
                    rect.fill()
                    return true
                }
            },
            icons: { generateIcons(from: $0, bubbled: $1) },
            sendingFrame: { generateSendingFrame($0) },
            clockMinImage: { generateClockMinImage($0) },
            chatGroupToggleSelected: { generateChatGroupToggleSelected(foregroundColor: $0, backgroundColor: $1) },
            chatGroupToggleUnselected: { generateChatGroupToggleUnselected(foregroundColor: $0, backgroundColor: $1) },
            setDefaultTheme: { _ in },
            liteMode: { .standart },
            darkAppearance: { theme },
            liveStreamBadgeColor: { .systemRed }))
        let telegramTheme = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        telegramUpdateTheme(telegramTheme, window: nil, animated: false)
    }()

    static func install() {
        _ = installed
    }
}
