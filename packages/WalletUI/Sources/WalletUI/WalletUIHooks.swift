import TelegramContext
import TelegramCore
import WalletContext

@available(macOS 10.15, *)
public struct WalletUIHooks {
    let walletContext: (any AccountContextProtocol) -> WalletContext?
    let makeEnvironment: (any AccountContextProtocol) -> any WalletUIEnvironment

    let syncPasscodeCredential: (String, String) -> Void
    /// Nanogram: the edition-aware wallet gate (`editionOffersWallet` and the server's wallet configuration).
    let walletIsAvailable: (AppConfiguration) -> Bool

    public init(
        walletContext: @escaping (any AccountContextProtocol) -> WalletContext?,
        makeEnvironment: @escaping (any AccountContextProtocol) -> any WalletUIEnvironment,
        syncPasscodeCredential: @escaping (String, String) -> Void,
        walletIsAvailable: @escaping (AppConfiguration) -> Bool
    ) {
        self.walletContext = walletContext
        self.makeEnvironment = makeEnvironment
        self.syncPasscodeCredential = syncPasscodeCredential
        self.walletIsAvailable = walletIsAvailable
    }

    private(set) static var shared: WalletUIHooks?

    public static func install(_ hooks: WalletUIHooks) {
        shared = hooks
    }
}

/// Whether the wallet is offered for this configuration in this edition. Without installed hooks it is not.
@available(macOS 10.15, *)
func walletIsAvailable(appConfiguration: AppConfiguration) -> Bool {
    return WalletUIHooks.shared?.walletIsAvailable(appConfiguration) ?? false
}
