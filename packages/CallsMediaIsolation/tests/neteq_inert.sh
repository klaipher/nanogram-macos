#!/bin/bash
set -euo pipefail
directory=$(cd "$(dirname "$0")" && pwd)
package=$(cd "$directory/.." && pwd)
root=$(cd "$package/../.." && pwd)
base_git="$root/submodules/webrtc"
base=""
scratch=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --base-git) base_git="$2"; shift 2 ;;
        --base) base="$2"; shift 2 ;;
        --scratch) scratch="$2"; shift 2 ;;
        *) echo "usage: tests/neteq_inert.sh [--base-git DIR] [--base REV] [--scratch DIR]" >&2; exit 2 ;;
    esac
done
webrtc="$root/core-xprojects/webrtc/build/webrtc/libmac_framework_objc_static.a"
opus="$root/core-xprojects/libopus/build/libopus/lib/libopus.a"
new="$root/core-xprojects/webrtc/build/src"
for required in "$webrtc" "$opus" "$new/modules/audio_coding/neteq/neteq_impl.cc"; do
    [[ -e "$required" ]] || { echo "SKIP neteq inert: build WebRTC and libopus in core-xprojects first ($required)"; exit 0; }
done
if ! /usr/bin/grep -q kPayloadPending "$new/api/audio_codecs/audio_decoder.h"; then
    echo "FAIL neteq inert: the staged WebRTC tree ($new) has no async-decoder NetEq patch; move submodules/webrtc and rebuild first" >&2
    exit 1
fi
if [[ -z "$base" ]]; then
    added=$(git -C "$base_git" log -S kPayloadPending --format=%H -- api/audio_codecs/audio_decoder.h 2>/dev/null | tail -1 || true)
    if [[ -n "$added" ]]; then base=$(git -C "$base_git" rev-parse --verify --quiet "$added^" || true); fi
fi
if [[ -z "$base" ]] || ! git -C "$base_git" cat-file -e "$base^{commit}" 2>/dev/null; then
    echo "FAIL neteq inert: no pre-patch revision in $base_git (the Mac submodule is shallow); pass --base-git <full klaipher/webrtc clone> --base <revision before the patch>" >&2
    exit 1
fi
if git -C "$base_git" show "$base:api/audio_codecs/audio_decoder.h" | /usr/bin/grep -q kPayloadPending; then
    echo "FAIL neteq inert: $base already has the patch; pass the revision before it" >&2
    exit 1
fi
if [[ -z "$scratch" ]]; then
    scratch=$(mktemp -d "${TMPDIR:-/tmp}/neteq-inert.XXXXXX")
    trap 'rm -rf "$scratch"' EXIT
fi
mkdir -p "$scratch"
scratch=$(cd "$scratch" && pwd)
rm -rf "$scratch/old" "$scratch/objects"
mkdir -p "$scratch/old" "$scratch/objects/old" "$scratch/objects/new"
is_source() {
    [[ "$1" =~ ^(modules/audio_coding/neteq|api/neteq)/[^/]+\.cc$ ]] && ! [[ "$1" =~ (_unittest|_test|test_|_perftest|fuzz) ]]
}
overlaid=0
old_sources=()
while IFS= read -r path; do
    [[ "$path" =~ \.(cc|h)$ ]] || continue
    [[ "$path" =~ ^modules/audio_coding/neteq/(tools|test)/ ]] && continue
    git -C "$base_git" show "$base:$path" > "$scratch/old.tmp"
    if [[ ! -f "$new/$path" ]] || ! cmp -s "$scratch/old.tmp" "$new/$path"; then
        mkdir -p "$scratch/old/$(dirname "$path")"
        mv "$scratch/old.tmp" "$scratch/old/$path"
        overlaid=$((overlaid + 1))
    fi
    if is_source "$path"; then
        if [[ -f "$scratch/old/$path" ]]; then old_sources+=("$scratch/old/$path"); else old_sources+=("$new/$path"); fi
    fi
done < <(git -C "$base_git" ls-tree -r --name-only "$base" -- modules/audio_coding/neteq api/neteq api/audio_codecs/audio_decoder.h)
rm -f "$scratch/old.tmp"
if [[ "$overlaid" == 0 ]]; then
    echo "FAIL neteq inert: $base and the staged tree have the same NetEq sources; nothing to compare" >&2
    exit 1
fi
new_sources=()
for source in "$new"/modules/audio_coding/neteq/*.cc "$new"/api/neteq/*.cc; do
    relative=${source#"$new/"}
    if is_source "$relative"; then new_sources+=("$source"); fi
done
flags=(-std=c++20 -O2 -w -DWEBRTC_POSIX=1 -DWEBRTC_MAC=1 -DNDEBUG=1 -DHAVE_SCTP -DABSL_ALLOCATOR_NOTHROW=1 -DWEBRTC_APM_DEBUG_DUMP=0 -DWEBRTC_LIBRARY_IMPL -DWEBRTC_NON_STATIC_TRACE_EVENT_HANDLERS=1)
headers=(-I"$new" -I"$new/third_party/abseil-cpp" -I"$package/shims" -I"$root/core-xprojects/libopus/build/libopus/include/opus")
pids=()
compile() {
    local output="$1"
    shift
    xcrun clang++ "${flags[@]}" "$@" -o "$output" &
    pids+=($!)
    if (( ${#pids[@]} >= 8 )); then
        wait "${pids[0]}"
        pids=("${pids[@]:1}")
    fi
}
for source in "${old_sources[@]}"; do
    name=${source#"$scratch/old/"}
    name=${name#"$new/"}
    compile "$scratch/objects/old/${name//\//_}.o" -I"$scratch/old" "${headers[@]}" -c "$source"
done
for source in "${new_sources[@]}"; do
    name=${source#"$new/"}
    compile "$scratch/objects/new/${name//\//_}.o" "${headers[@]}" -c "$source"
done
compile "$scratch/objects/neteq_inert.o" "${headers[@]}" -c "$directory/neteq_inert.mm"
for pid in "${pids[@]}"; do wait "$pid"; done
frameworks=(-framework Foundation -framework AppKit -framework AudioToolbox -framework CoreAudio -framework CoreMedia -framework CoreVideo -framework VideoToolbox
    -framework AVFoundation -framework Metal -framework MetalKit -framework QuartzCore -framework IOSurface -framework Security -framework SystemConfiguration
    -framework CoreGraphics -framework ApplicationServices -framework IOKit)
for kind in old new; do
    xcrun clang++ "$scratch/objects/neteq_inert.o" "$scratch/objects/$kind"/*.o "$webrtc" "$opus" "${frameworks[@]}" -Wl,-dead_strip -o "$scratch/neteq-$kind"
done
"$scratch/neteq-old" > "$scratch/old.txt"
"$scratch/neteq-new" > "$scratch/new.txt"
scenarios=$(/usr/bin/grep -c '^scenario ' "$scratch/new.txt" || true)
new_revision=$(git -C "$root/submodules/webrtc" rev-parse --short HEAD 2>/dev/null || echo unknown)
cat "$scratch/new.txt"
if diff -u "$scratch/old.txt" "$scratch/new.txt"; then
    echo "PASS neteq inert: $scenarios scenarios identical (old $(git -C "$base_git" rev-parse --short "$base"), new submodules/webrtc $new_revision, $overlaid pre-patch files)"
else
    echo "FAIL neteq inert: the patched NetEq changed in-process decoding (diff above)"
    exit 1
fi
