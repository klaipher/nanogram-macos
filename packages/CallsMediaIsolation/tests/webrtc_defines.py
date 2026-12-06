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
