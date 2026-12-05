#include "CallsHelperService.hpp"
#import <Foundation/Foundation.h>

namespace calls::helper {

std::string serviceNameInApp(const std::string &appBundlePath) {
    if (appBundlePath.empty()) return {};
    @autoreleasepool {
        NSString *app = [[NSFileManager defaultManager] stringWithFileSystemRepresentation:appBundlePath.c_str() length:appBundlePath.size()];
        if (!app) return {};
        NSURL *url = [[[NSURL fileURLWithPath:app isDirectory:YES] URLByAppendingPathComponent:@"Contents/XPCServices" isDirectory:YES] URLByAppendingPathComponent:@(bundleName) isDirectory:YES];
        NSString *identifier = [NSBundle bundleWithURL:url].bundleIdentifier;
        if (![identifier isKindOfClass:[NSString class]] || identifier.length == 0) return {};
        const char *utf8 = identifier.UTF8String;
        return utf8 ? std::string(utf8) : std::string();
    }
}

const char *serviceName() {
    static const std::string *name = [] {
        @autoreleasepool {
            const char *path = NSBundle.mainBundle.bundleURL.fileSystemRepresentation;
            return new std::string(path ? serviceNameInApp(path) : std::string());
        }
    }();
    return name->empty() ? nullptr : name->c_str();
}

std::optional<bool> storedValue(const char *key) {
    if (!key) return std::nullopt;
    @autoreleasepool {
        NSString *name = @(key);
        if (!name) return std::nullopt;
        id value = [[NSUserDefaults standardUserDefaults] objectForKey:name];
        if ([value isKindOfClass:[NSNumber class]]) return bool([(NSNumber *)value boolValue]);
        if ([value isKindOfClass:[NSString class]]) return bool([(NSString *)value boolValue]);
        return std::nullopt;
    }
}

bool enabled(const Switch &value, std::optional<bool> stored, const char *service) {
    if (!service || !*service) return false;
    return stored.value_or(value.whenUnset);
}

bool enabled(const Switch &value) {
    return enabled(value, storedValue(value.key), serviceName());
}

}
