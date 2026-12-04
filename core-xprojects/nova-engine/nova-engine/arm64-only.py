"""Writes arm64-only copies of nova's build-xcframework.sh and check-personality.sh.

Nanogram for macOS ships arm64 only. nova's scripts also build an x86_64 slice and run an x86_64 probe binary
through Rosetta, which once hung for good (a freshly linked probe stuck in uninterruptible wait, 2026-12-04).
The copies build, prelink, check and package the aarch64-apple-darwin slice only; every other step is nova's own.
Each edit must apply exactly once, so a change in nova's scripts stops the build instead of being missed.

    arm64-only.py NOVA_ROOT OUT_DIR
"""
import sys
from pathlib import Path

nova, out = Path(sys.argv[1]), Path(sys.argv[2])
out.mkdir(parents=True, exist_ok=True)


def patch(text, edits, name):
    for old, new in edits:
        if text.count(old) != 1:
            sys.exit(f"arm64-only.py: {name}: expected one {old!r}, found {text.count(old)}; nova's script changed")
        text = text.replace(old, new)
    return text


check = (nova / "safe/embed/check-personality.sh").read_text()
check = patch(check, [
    ('ROOT="$(cd "$(dirname "$0")/../.." && pwd)"', 'ROOT="$NOVA_ROOT"'),
    ('for pair in "arm64 aarch64-apple-darwin 11.0" "x86_64 x86_64-apple-darwin 10.13"; do',
     'for pair in "arm64 aarch64-apple-darwin 11.0"; do'),
], "check-personality.sh")
(out / "check-personality.sh").write_text(check)

build = (nova / "safe/embed/build-xcframework.sh").read_text()
build = patch(build, [
    ('ROOT="$(cd "$(dirname "$0")/../.." && pwd)"', 'ROOT="$NOVA_ROOT"'),
    ('build x86_64-apple-darwin 10.13 x86_64\n', ''),
    ('lipo -create \\\n    "$BUILD_DIR/libnova_embed_ffi-aarch64-apple-darwin.a" \\\n'
     '    "$BUILD_DIR/libnova_embed_ffi-x86_64-apple-darwin.a" \\\n    -output "$BUILD_DIR/libnova_embed_ffi.a"',
     'cp "$BUILD_DIR/libnova_embed_ffi-aarch64-apple-darwin.a" "$BUILD_DIR/libnova_embed_ffi.a"'),
    ('safe/embed/check-personality.sh "$BUILD_DIR/libnova_embed_ffi.a"',
     f'sh "{out / "check-personality.sh"}" "$BUILD_DIR/libnova_embed_ffi.a"'),
    ('for target in aarch64-apple-darwin x86_64-apple-darwin; do', 'for target in aarch64-apple-darwin; do'),
], "build-xcframework.sh")
(out / "build-xcframework.sh").write_text(build)
print(f"arm64-only nova scripts in {out}")
