#!/bin/sh

set -e

SOURCE_DIR="$1"
BUILD_DIR="$2"

if [ -z "$SOURCE_DIR" ] || [ -z "$BUILD_DIR" ]; then
    echo "Usage: $0 SOURCE_DIR BUILD_DIR"
    echo "Example: $0 /path/to/dav1d/source /path/to/build/directory"
    exit 1
fi

# The iOS core builds dav1d with Meson 1.12.1 (Python >= 3.10); Homebrew's meson brings its own Python. Fail early on an
# older one instead of building with a different generator.
MESON_MIN="1.12.1"
MESON_HAVE=$(meson --version 2>/dev/null) || { echo "dav1d: meson not found (brew install meson)" >&2; exit 1; }
if [ "$(printf '%s\n%s\n' "$MESON_MIN" "$MESON_HAVE" | sort -V | head -n 1)" != "$MESON_MIN" ]; then
    echo "dav1d: meson $MESON_HAVE is older than $MESON_MIN (brew upgrade meson)" >&2
    exit 1
fi

MESON_OPTIONS="--buildtype=release --default-library=static -Denable_tools=false -Denable_tests=false"

# Ensure build directory exists
mkdir -p "$BUILD_DIR"

# Build for ARM64
echo "Building for arm64..."
mkdir -p "$BUILD_DIR/arm64"
pushd "$BUILD_DIR/arm64"

# Cross file from the active toolchain and SDK (xcode-select / DEVELOPER_DIR), not a fixed Xcode path.
# Resolved first: a failing xcrun inside the heredoc would not trip set -e.
DAV1D_CC=$(xcrun -f clang)
DAV1D_AR=$(xcrun -f ar)
DAV1D_STRIP=$(xcrun -f strip)
DAV1D_SDK=$(xcrun --sdk macosx --show-sdk-path)
for v in "$DAV1D_CC" "$DAV1D_AR" "$DAV1D_STRIP" "$DAV1D_SDK"; do
    case "$v" in
        ""|*"'"*) echo "dav1d: unusable toolchain path '$v' (empty or contains a quote)" >&2; exit 1 ;;
    esac
done
CROSS_FILE="$PWD/cross-arm64.meson"
cat > "$CROSS_FILE" <<CROSS
[binaries]
c = ['$DAV1D_CC', '-arch', 'arm64', '-isysroot', '$DAV1D_SDK']
ar = '$DAV1D_AR'
strip = '$DAV1D_STRIP'

[properties]
needs_exe_wrapper = false

[host_machine]
system = 'darwin'
cpu_family = 'aarch64'
cpu = 'aarch64'
endian = 'little'
CROSS

meson setup "$SOURCE_DIR" --cross-file="$CROSS_FILE" $MESON_OPTIONS \
    -Dc_args="-mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET" -Dc_link_args="-mmacosx-version-min=$MACOSX_DEPLOYMENT_TARGET"
ninja
popd

mkdir -p "$BUILD_DIR/dav1d/lib"
cp "$BUILD_DIR/arm64/src/libdav1d.a" "$BUILD_DIR/dav1d/lib/libdav1d.a"

# Copy include files from the source directory
echo "Copying include files from source directory..."
mkdir -p "$BUILD_DIR/dav1d/include"
cp -R "$SOURCE_DIR/include/dav1d" "$BUILD_DIR/dav1d/include/"

echo "Universal library created at $BUILD_DIR/dav1d/lib/libdav1d.a"
echo "Headers copied to $BUILD_DIR/dav1d/include/"
