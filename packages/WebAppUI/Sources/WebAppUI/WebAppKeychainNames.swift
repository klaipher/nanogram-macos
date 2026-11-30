import Foundation
import PasscodeCore

enum WebAppKeychainNames {
    static var secureStorageService: String {
        return self.scoped("TMASecureStorage")
    }

    static var biometryTokenService: String {
        return self.scoped("TelegramMiniApp")
    }

    static var secureStorageTransferJournalService: String {
        return self.scoped("TMASecureStorage.transfer.v1")
    }

    static var biometryTokenServiceV2: String {
        return self.scoped("TelegramMiniApp.v2")
    }

    static var biometryTokenMigrationService: String {
        return self.scoped("TelegramMiniApp.migration.v1")
    }

    private static func scoped(_ service: String) -> String {
        if #available(macOS 10.15, *) {
            return PasscodeKeychainScope.service(service)
        }
        return service
    }
}
