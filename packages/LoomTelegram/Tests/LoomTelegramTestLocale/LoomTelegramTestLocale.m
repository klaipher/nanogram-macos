#import <Foundation/Foundation.h>
#import "LoomTelegramTestLocale.h"

__attribute__((constructor)) static void pinTestLocale(void) {
    NSMutableDictionary *arguments = [[[NSUserDefaults standardUserDefaults] volatileDomainForName:NSArgumentDomain] mutableCopy] ?: [NSMutableDictionary dictionary];
    arguments[@"AppleLocale"] = @"en_US";
    [[NSUserDefaults standardUserDefaults] setVolatileDomain:arguments forName:NSArgumentDomain];
}

void LoomTelegramTestLocalePinned(void) {}
