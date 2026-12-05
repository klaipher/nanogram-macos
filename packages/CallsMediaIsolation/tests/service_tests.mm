#include "CallsHelperService.hpp"
#import <Foundation/Foundation.h>
#include <cstdio>
#include <cstring>
#include <functional>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

using namespace calls::helper;

static void require(bool value, const char *message) {
    if (!value) throw std::runtime_error(message);
}

static NSString *temporaryApp() {
    NSString *name = [NSString stringWithFormat:@"calls-service-%@.app", [NSUUID UUID].UUIDString];
    return [NSTemporaryDirectory() stringByAppendingPathComponent:name];
}

static NSString *embed(NSString *app, NSString *bundle, NSDictionary *info) {
    NSString *contents = [[[app stringByAppendingPathComponent:@"Contents/XPCServices"] stringByAppendingPathComponent:bundle] stringByAppendingPathComponent:@"Contents"];
    require([[NSFileManager defaultManager] createDirectoryAtPath:contents withIntermediateDirectories:YES attributes:nil error:nil], "create the service bundle");
    if (info) require([info writeToFile:[contents stringByAppendingPathComponent:@"Info.plist"] atomically:YES], "write Info.plist");
    return app;
}

static std::string resolved(NSString *app) {
    auto name = serviceNameInApp(app.fileSystemRepresentation);
    [[NSFileManager defaultManager] removeItemAtPath:app error:nil];
    return name;
}

static void resolvesTheEmbeddedHelperIdentifier() {
    require(std::strcmp(bundleName, "CallsMediaHelper.xpc") == 0, "the client looks for the bundle the app target embeds");
    NSDictionary *info = @{@"CFBundleIdentifier": @"org.example.Nanogram.CallsMedia", @"CFBundlePackageType": @"XPC!"};
    require(resolved(embed(temporaryApp(), @(bundleName), info)) == "org.example.Nanogram.CallsMedia", "the id comes from the embedded helper's Info.plist");
    require(resolved(embed(temporaryApp(), @(bundleName), @{@"CFBundleIdentifier": @"org.example.Other.CallsMedia"})) == "org.example.Other.CallsMedia", "another edition's id is read the same way");
}

static void unresolvableHelperHasNoName() {
    require(resolved(temporaryApp()).empty(), "no app bundle");
    require(resolved(embed(temporaryApp(), @"OtherHelper.xpc", @{@"CFBundleIdentifier": @"org.example.Other"})).empty(), "a different service is not the calls helper");
    require(resolved(embed(temporaryApp(), @(bundleName), nil)).empty(), "a helper without Info.plist");
    require(resolved(embed(temporaryApp(), @(bundleName), @{@"CFBundlePackageType": @"XPC!"})).empty(), "a helper without CFBundleIdentifier");
    require(resolved(embed(temporaryApp(), @(bundleName), @{@"CFBundleIdentifier": @""})).empty(), "an empty CFBundleIdentifier");
    require(serviceNameInApp("").empty(), "an empty path");
}

static void bareExecutableFallsBackToInProcessDecoding() {
    require(serviceName() == nullptr, "a test executable embeds no helper");
    require(serviceName() == nullptr, "the cached answer stays the same");
    require(!enabled(videoSwitch) && !enabled(audioSwitch), "both switches are off when the helper cannot be found");
}

static void switchDefaults() {
    require(std::strcmp(videoSwitch.key, "CallsRemoteSoftwareVideo") == 0 && std::strcmp(audioSwitch.key, "CallsRemoteOpusAudio") == 0, "the user defaults keys the developer settings write");
    require(videoSwitch.whenUnset && !audioSwitch.whenUnset, "unset: video isolated, audio in process");
    const char *service = "org.example.Nanogram.CallsMedia";
    require(enabled(videoSwitch, std::nullopt, service), "video defaults on");
    require(!enabled(audioSwitch, std::nullopt, service), "audio defaults off");
    require(!enabled(videoSwitch, false, service) && enabled(audioSwitch, true, service), "a stored value wins over the default");
    require(enabled(videoSwitch, true, service) && !enabled(audioSwitch, false, service), "a stored value that matches the default");
    for (const char *missing : {static_cast<const char *>(nullptr), ""}) {
        for (auto stored : {std::optional<bool>(), std::optional<bool>(true), std::optional<bool>(false)}) {
            require(!enabled(videoSwitch, stored, missing) && !enabled(audioSwitch, stored, missing), "no helper: off whatever is stored");
        }
    }
}

static void storedValuesAreReadLikeTheDeveloperSettings() {
    NSString *prefix = [NSString stringWithFormat:@"CallsServiceTests.%@.", [NSUUID UUID].UUIDString];
    NSDictionary *values = @{@"on": @YES, @"off": @NO, @"one": @"1", @"zero": @"0", @"yes": @"YES", @"data": [NSData data], @"list": @[@YES]};
    NSMutableDictionary *registered = [NSMutableDictionary dictionary];
    for (NSString *key in values) registered[[prefix stringByAppendingString:key]] = values[key];
    [[NSUserDefaults standardUserDefaults] registerDefaults:registered];
    auto value = [prefix](NSString *key) { return storedValue([prefix stringByAppendingString:key].UTF8String); };
    require(value(@"unset") == std::nullopt, "an unset key has no stored value");
    require(value(@"on") == true && value(@"off") == false, "numbers");
    require(value(@"one") == true && value(@"zero") == false && value(@"yes") == true, "strings");
    require(value(@"data") == std::nullopt && value(@"list") == std::nullopt, "other types count as unset");
    require(storedValue(nullptr) == std::nullopt, "no key");
}

int main() {
    std::vector<std::pair<const char *, std::function<void()>>> tests = {
        {"the helper id is read from the embedded CallsMediaHelper.xpc", resolvesTheEmbeddedHelperIdentifier},
        {"no embedded helper, no service name", unresolvableHelperHasNoName},
        {"without the helper both switches are off", bareExecutableFallsBackToInProcessDecoding},
        {"video defaults on, audio defaults off", switchDefaults},
        {"stored switch values", storedValuesAreReadLikeTheDeveloperSettings},
    };
    int failed = 0;
    for (auto &test : tests) {
        try {
            @autoreleasepool { test.second(); }
            std::printf("PASS %s\n", test.first);
        } catch (const std::exception &error) {
            ++failed;
            std::printf("FAIL %s: %s\n", test.first, error.what());
        }
    }
    return failed ? 1 : 0;
}
