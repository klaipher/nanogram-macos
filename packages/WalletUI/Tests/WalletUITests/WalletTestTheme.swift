import AppKit
import ColorPalette
import TGUIKit
import TelegramTheme
import ThemeSettings

enum WalletTestTheme {
    private static let image = NSImage(size: NSSize(width: 24, height: 24), flipped: false) { rect in
        NSColor.black.setFill()
        rect.insetBy(dx: 2, dy: 2).fill()
        return true
    }

    private static let installed: Void = {
        _ = NSApplication.shared
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in WalletTestTheme.image },
            icons: { generateIcons(from: $0, bubbled: $1) },
            chatGroupToggleSelected: { generateChatGroupToggleSelected(foregroundColor: $0, backgroundColor: $1) },
            chatGroupToggleUnselected: { generateChatGroupToggleUnselected(foregroundColor: $0, backgroundColor: $1) },
            setDefaultTheme: { _ in },
            liteMode: { .standart },
            darkAppearance: { theme },
            liveStreamBadgeColor: { .systemRed }
        ))
        telegramUpdateTheme(generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false), window: nil, animated: false)
    }()

    static func install() {
        _ = installed
    }
}
