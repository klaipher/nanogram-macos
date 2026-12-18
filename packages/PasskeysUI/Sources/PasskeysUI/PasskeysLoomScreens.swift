import Foundation
import InputDataUI
import TelegramContext
import TelegramCore

public extension AppAction where Input == String, Output == Void {
    static var passkeysOpenAppealLink: Self { .init("passkeys.openAppealLink") }
}

public enum PasskeysLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("passkeys.frozenaccount", bundle: .module, makeLibraries: { context, _ in
            FrozenAccountLoomLibrary.make(context: context)
        })
        LoomScreenRegistry.register("passkeys.setup_email", bundle: .module, makeLibraries: { context, _ in
            SetupEmailLoomLibrary.make(context: context)
        })
        LoomScreenRegistry.register("passkeys.suspiciousrevoke", bundle: .module)
        if #available(macOS 12.0, *) {
            LoomScreenRegistry.register("settings.privacy.passkeys", bundle: .module, makeLibraries: { context, arguments in
                PasskeysLoomLibrary.make(context: context, passkeys: arguments.native("passkeys", as: [TelegramPasskey].self) ?? [])
            })
        }
    }
}
