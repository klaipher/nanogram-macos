import re
import sys
from pathlib import Path

root = Path(sys.argv[1])
package = (root / "packages/CallsMediaIsolation/Package.swift").read_text()
declared = re.search(r"let webrtcDefines: KeyValuePairs<String, String> = \[\n(.*?)\n\]", package, re.S).group(1)
defines = ["%s=%s" % pair for pair in re.findall(r'"([A-Z0-9_]+)": "([^"]*)"', declared)]
problems = []
if not defines:
    problems.append("Package.swift declares no webrtcDefines")
build = root / "submodules/webrtc/cmake/libwebrtcbuild.cmake"
if build.exists():
    block = re.search(r"target_compile_definitions\(libwebrtcbuild\s+INTERFACE\n(.*?)\n\)", build.read_text(), re.S).group(1)
    expected = {"NDEBUG", "HAVE_SCTP", "ABSL_ALLOCATOR_NOTHROW=1", "HAVE_NETINET_IN_H", "WEBRTC_POSIX", "WEBRTC_MAC"}
    for line in block.splitlines():
        token = line.split("#")[0].strip()
        if token:
            expected.add(token)
    declared_values = dict(define.split("=", 1) for define in defines)
    for token in sorted(expected):
        name, _, value = token.partition("=")
        value = value or "1"
        if name not in declared_values:
            problems.append("Package.swift webrtcDefines is missing %s from the WebRTC build" % name)
        elif declared_values[name] != value:
            problems.append("Package.swift webrtcDefines has %s=%s, the WebRTC build has %s" % (name, declared_values[name], value))
project = (root / "Telegram.xcodeproj/project.pbxproj").read_text()
helper = re.findall(r'"GCC_PREPROCESSOR_DEFINITIONS" = \("\$\(inherited\)", "CALLS_REMOTE_VIDEO_SERVICE=1", (.*?), \);', project)
if len(helper) != 2:
    problems.append("expected the CallsMediaHelper Debug and Release definitions in the project")
for line in helper:
    if re.findall(r'"([^"]+)"', line) != defines:
        problems.append("a CallsMediaHelper configuration's definitions differ from Package.swift webrtcDefines")
if problems:
    sys.exit("\n".join(problems))
print(" ".join("-D" + define for define in defines))
