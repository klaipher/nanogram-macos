#pragma once

#include <optional>
#include <string>

namespace calls::helper {

constexpr const char *bundleName = "CallsMediaHelper.xpc";

struct Switch {
    const char *key;
    bool whenUnset;
};

constexpr Switch videoSwitch{"CallsRemoteSoftwareVideo", true};
constexpr Switch audioSwitch{"CallsRemoteOpusAudio", false};

std::string serviceNameInApp(const std::string &appBundlePath);
const char *serviceName();
std::optional<bool> storedValue(const char *key);
bool enabled(const Switch &value, std::optional<bool> stored, const char *service);
bool enabled(const Switch &value);

}
