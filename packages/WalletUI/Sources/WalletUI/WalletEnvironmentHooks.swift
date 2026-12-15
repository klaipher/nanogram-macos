import Cocoa
import Postbox
import SwiftSignalKit
import TelegramCore
import TGUIKit

public struct WalletEnvironmentHooks {
    let restrictsCollectibleTrading: () -> Bool
    let walletIsAvailable: (AppConfiguration) -> Bool
    let openChat: (PeerId) -> Void
    let rarityBadgeColor: (StarGift.UniqueGift.Attribute.Rarity) -> NSColor?
    let openGiftStore: (StarGift.Gift) -> Void
    let openGift: (StarGift.UniqueGift) -> Void
    let openGiftListing: (StarGift.UniqueGift) -> Void
    let openExternalURL: (String) -> Void
    let prepareOnrampNavigation: (String) -> (() -> Void)?
    let makeCollectibleRibbon: () -> (any WalletCollectibleRibbonHost)?
    let webFilePhoto: (Account, TelegramMediaWebFile, CGFloat, Bool) -> Signal<ImageDataTransformation, NoError>

    public init(
        restrictsCollectibleTrading: @escaping () -> Bool,
        walletIsAvailable: @escaping (AppConfiguration) -> Bool,
        openChat: @escaping (PeerId) -> Void,
        rarityBadgeColor: @escaping (StarGift.UniqueGift.Attribute.Rarity) -> NSColor?,
        openGiftStore: @escaping (StarGift.Gift) -> Void,
        openGift: @escaping (StarGift.UniqueGift) -> Void,
        openGiftListing: @escaping (StarGift.UniqueGift) -> Void,
        openExternalURL: @escaping (String) -> Void,
        prepareOnrampNavigation: @escaping (String) -> (() -> Void)?,
        makeCollectibleRibbon: @escaping () -> (any WalletCollectibleRibbonHost)?,
        webFilePhoto: @escaping (Account, TelegramMediaWebFile, CGFloat, Bool) -> Signal<ImageDataTransformation, NoError> = { _, _, _, _ in .complete() }
    ) {
        self.restrictsCollectibleTrading = restrictsCollectibleTrading
        self.walletIsAvailable = walletIsAvailable
        self.openChat = openChat
        self.rarityBadgeColor = rarityBadgeColor
        self.openGiftStore = openGiftStore
        self.openGift = openGift
        self.openGiftListing = openGiftListing
        self.openExternalURL = openExternalURL
        self.prepareOnrampNavigation = prepareOnrampNavigation
        self.makeCollectibleRibbon = makeCollectibleRibbon
        self.webFilePhoto = webFilePhoto
    }
}
