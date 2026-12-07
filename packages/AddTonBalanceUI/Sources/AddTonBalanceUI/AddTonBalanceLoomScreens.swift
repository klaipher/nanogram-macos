import InputDataUI
import TelegramContext

public enum AddTonBalanceLoomScreens {
    public static func register() {
        if StorePurchasePolicy.blocks(.tonTopUp) {
            LoomScreenRegistry.registerUnavailable("ton.add_funds")
            return
        }
        LoomScreenRegistry.register("ton.add_funds", bundle: .module)
    }
}
