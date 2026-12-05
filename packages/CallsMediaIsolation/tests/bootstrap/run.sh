#!/bin/bash
set -euo pipefail
scratch="${1:?Provide a writable scratch directory}"
directory="$(cd "$(dirname "$0")" && pwd)"
package="$(cd "$directory/../.." && pwd)"
root="$(cd "$package/../.." && pwd)"
identity="${BOOTSTRAP_LAB_SIGN_IDENTITY:--}"
label="org.telegram.lab.bootstrapprobe.calls.$(date +%s).$RANDOM"
mkdir -p "$scratch/objects"
scratch="$(cd "$scratch" && pwd)"
webrtc="$root/core-xprojects/webrtc/build/webrtc/libmac_framework_objc_static.a"
opus="$root/core-xprojects/libopus/build/libopus/lib/libopus.a"
vpx="$root/core-xprojects/libvpx/build/libvpx/lib/libvpx.a"
dav1d="$root/core-xprojects/dav1d/build/dav1d/lib/libdav1d.a"
for library in "$webrtc" "$opus" "$vpx" "$dav1d"; do
    [[ -f "$library" ]] || { echo "SKIP: build $library in core-xprojects first"; exit 0; }
done
owt="$root/core-xprojects/webrtc/build/src"
headers=(-I"$package/include" -I"$package/shims" -I"$package/audio" -I"$owt" -I"$owt/third_party/abseil-cpp" -I"$root/core-xprojects/libopus/build/libopus/include/opus" -I"$root/core-xprojects/libvpx/build/libvpx/include")
defines=(-DWEBRTC_POSIX=1 -DWEBRTC_MAC=1 -DNDEBUG=1 -DRTC_ENABLE_VP9=1 -DDEBUG=1)
frameworks=(-framework Foundation -framework CoreVideo -framework IOSurface -framework Security -framework CoreMedia -framework VideoToolbox)
flags=(-std=c++20 -O2 -fobjc-arc -w -mmacosx-version-min=10.13)
xcrun clang++ "${flags[@]}" "${defines[@]}" -DCALLS_REMOTE_VIDEO_SERVICE=1 "${headers[@]}" \
    "$package/service/MediaHelper.mm" "$package/remote/Service.mm" "$package/remote/SoftwareDecoder.cpp" "$package/src/CallsMediaTransport.mm" \
    "$webrtc" "$vpx" "$dav1d" "$opus" -lc++ "${frameworks[@]}" -Wl,-dead_strip -o "$scratch/CallsBootstrapLab"
xcrun clang++ -std=c++20 -O2 -w "${defines[@]}" -DHAVE_SCTP -DABSL_ALLOCATOR_NOTHROW=1 -DWEBRTC_APM_DEBUG_DUMP=0 -DWEBRTC_LIBRARY_IMPL -DWEBRTC_NON_STATIC_TRACE_EVENT_HANDLERS=1 \
    -I"$owt" -I"$owt/third_party/abseil-cpp" -c "$owt/modules/audio_coding/neteq/neteq_impl.cc" -o "$scratch/objects/neteq_impl.o"
xcrun clang++ "${flags[@]}" "${defines[@]}" "${headers[@]}" \
    "$directory/host.mm" "$package/audio/Proxy.mm" "$package/audio/XpcTransport.mm" "$package/audio/Playout.mm" "$package/audio/Mixer.mm" \
    "$package/remote/Proxy.mm" "$package/remote/XpcTransport.mm" "$package/src/CallsMediaTransport.mm" "$package/src/CallsHelperService.mm" \
    "$scratch/objects/neteq_impl.o" "$webrtc" "$vpx" "$opus" \
    -framework Foundation -framework AppKit -framework AudioToolbox -framework CoreAudio -framework CoreMedia -framework CoreVideo -framework VideoToolbox \
    -framework AVFoundation -framework Metal -framework MetalKit -framework QuartzCore -framework IOSurface -framework Security -framework SystemConfiguration \
    -framework CoreGraphics -framework ApplicationServices -framework IOKit -Wl,-dead_strip -o "$scratch/CallsBootstrapHost"
app="$scratch/CallsBootstrapLab.app"
service="$app/Contents/XPCServices/CallsMediaHelper.xpc"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$service/Contents/MacOS"
cp "$scratch/CallsBootstrapHost" "$app/Contents/MacOS/CallsBootstrapHost"
cp "$scratch/CallsBootstrapLab" "$service/Contents/MacOS/CallsBootstrapLab"
python3 -I - "$app" "$service" "$package/service/RemoteVideo-Info.plist" "$label" <<'PY'
import plistlib
import sys
from pathlib import Path
app, service, template = map(Path, sys.argv[1:4])
label = sys.argv[4]
(app / "Contents/Info.plist").write_bytes(plistlib.dumps(dict(CFBundleIdentifier=label + ".host", CFBundleName="CallsBootstrapLab Host", CFBundleExecutable="CallsBootstrapHost", CFBundlePackageType="APPL", CFBundleVersion="1", LSMinimumSystemVersion="10.13")))
info = plistlib.loads(template.read_bytes())
info.update(CFBundleExecutable="CallsBootstrapLab", CFBundleIdentifier=label, CFBundleName="CallsBootstrapLab Probe")
(service / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
PY
codesign --force --timestamp=none --options runtime --sign "$identity" --entitlements "$root/Telegram-Mac/CallsMediaHelper/CallsMediaHelper.entitlements" "$service"
codesign --force --timestamp=none --options runtime --sign "$identity" "$app"
started="$(date '+%Y-%m-%d %H:%M:%S')"
status=0
"$app/Contents/MacOS/CallsBootstrapHost" > "$scratch/host.txt" 2>&1 || status=$?
cat "$scratch/host.txt"
if ! /usr/bin/grep -qx "service $label" "$scratch/host.txt"; then
    printf 'FAIL the client did not resolve the embedded CallsMediaHelper.xpc to %s\n' "$label"
    status=1
fi
if [[ "$(/usr/bin/grep -c "bootstrap dropped 1" "$scratch/host.txt" || true)" -lt 2 ]]; then
    printf 'FAIL the DEBUG client did not log the bootstrap_dropped reply field\n'
    status=1
fi
if /usr/bin/grep -q "is not running realtime" "$scratch/host.txt"; then
    printf 'FAIL the helper audio worker was not realtime under audio_hold\n'
    status=1
fi
for required in "PASS parity frames mono 20 ms complexity:5" "PASS parity frames stereo 60 ms complexity:5" "PASS parity neteq mono 20 ms complexity:5"; do
    if ! /usr/bin/grep -q "^$required" "$scratch/host.txt"; then
        printf 'FAIL the sandboxed helper did not show "%s"\n' "$required"
        status=1
    fi
done
if /usr/bin/grep -q "^FAIL parity" "$scratch/host.txt"; then
    printf 'FAIL the sandboxed helper is not bit-exact with in-process decoding (see the FAIL parity lines)\n'
    status=1
fi
/usr/bin/log show --info --start "$started" --predicate 'process == "CallsBootstrapLab" AND eventMessage CONTAINS "bootstrap"' --style compact 2>/dev/null | tee "$scratch/log.txt" || true
if ! /usr/bin/grep -q "CallsMediaHelper: bootstrap dropped=1" "$scratch/log.txt"; then
    printf 'FAIL the helper did not log "bootstrap dropped=1"\n'
    status=1
fi
exit "$status"
