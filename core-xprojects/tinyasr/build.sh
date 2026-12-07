#!/bin/sh

set -e
set -x

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
SOURCE_DIR="$ROOT_DIR/submodules/telegram-ios/third-party/tinyasr/tinyasr"
LID_SOURCE_DIR="$ROOT_DIR/submodules/telegram-ios/third-party/tinylid/tinylid"
WRAPPER_DIR="$ROOT_DIR/third-party/speech-native"
ENGINE_TOOLCHAIN_FILE="$ROOT_DIR/core-xprojects/rust-toolchain.toml"
BUILD_DIR="$SCRIPT_DIR/build"
DEPLOYMENT_TARGET="10.13"

if [ ! -f "$SOURCE_DIR/Cargo.toml" ]; then
    echo "tinyasr sources are missing at $SOURCE_DIR"
    echo "tinyasr is pinned by the shared core; run tools/dev/tg submodules"
    exit 1
fi

if [ ! -f "$LID_SOURCE_DIR/Cargo.toml" ]; then
    echo "tinylid sources are missing at $LID_SOURCE_DIR"
    echo "tinylid is pinned by the shared core; run tools/dev/tg submodules"
    exit 1
fi

if [ ! -f "$ENGINE_TOOLCHAIN_FILE" ]; then
    echo "$ENGINE_TOOLCHAIN_FILE is missing."
    echo "tinyasr is built with the same Rust toolchain as mtproto-engine, wallet-engine and nanogram-rust."
    exit 1
fi

TOOLCHAIN="$(sed -n 's/^channel *= *"\(.*\)"/\1/p' "$ENGINE_TOOLCHAIN_FILE")"

if [ -n "${CARGO:-}" ]; then
    CARGO_BIN="$CARGO"
elif command -v cargo >/dev/null 2>&1; then
    CARGO_BIN="$(command -v cargo)"
elif [ -x "$HOME/.cargo/bin/cargo" ]; then
    CARGO_BIN="$HOME/.cargo/bin/cargo"
else
    echo "cargo was not found. tinyasr is a Rust library; install the toolchain with:"
    echo "  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --no-modify-path --profile minimal"
    exit 1
fi

RUSTUP_BIN="$(dirname "$CARGO_BIN")/rustup"

if [ -x "$RUSTUP_BIN" ] && ! "$RUSTUP_BIN" run "$TOOLCHAIN" rustc --version >/dev/null 2>&1; then
    "$RUSTUP_BIN" toolchain install "$TOOLCHAIN" --profile minimal >/dev/null 2>&1
fi

mkdir -p "$BUILD_DIR/source/upstream" "$BUILD_DIR/source/src"
cmp -s "$WRAPPER_DIR/Cargo.toml" "$BUILD_DIR/source/Cargo.toml" || cp "$WRAPPER_DIR/Cargo.toml" "$BUILD_DIR/source/Cargo.toml"
cmp -s "$WRAPPER_DIR/src/lib.rs" "$BUILD_DIR/source/src/lib.rs" || cp "$WRAPPER_DIR/src/lib.rs" "$BUILD_DIR/source/src/lib.rs"
rm -rf "$BUILD_DIR/source/upstream/tinyasr" "$BUILD_DIR/source/upstream/tinylid"
ln -s "$SOURCE_DIR" "$BUILD_DIR/source/upstream/tinyasr"
ln -s "$LID_SOURCE_DIR" "$BUILD_DIR/source/upstream/tinylid"

INSTALLED_TARGETS=""
if [ -x "$RUSTUP_BIN" ]; then
    INSTALLED_TARGETS="$("$RUSTUP_BIN" target list --installed --toolchain "$TOOLCHAIN")"
fi

for RUST_TARGET in aarch64-apple-darwin; do
    if [ -x "$RUSTUP_BIN" ] && ! printf '%s\n' "$INSTALLED_TARGETS" | grep -qx "$RUST_TARGET"; then
        "$RUSTUP_BIN" target add --toolchain "$TOOLCHAIN" "$RUST_TARGET" >/dev/null 2>&1
    fi
    RUSTUP_TOOLCHAIN="$TOOLCHAIN" MACOSX_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET" CARGO_TARGET_DIR="$BUILD_DIR/lib" "$CARGO_BIN" build \
        --manifest-path "$BUILD_DIR/source/Cargo.toml" \
        --release \
        --offline \
        --target "$RUST_TARGET"
done

MERGED_LIBRARY="$(mktemp "$BUILD_DIR/libtinyasr.XXXXXX")"
trap 'rm -f "$MERGED_LIBRARY"' EXIT
lipo -create \
    "$BUILD_DIR/lib/aarch64-apple-darwin/release/libtelegram_speech.a" \
    -output "$MERGED_LIBRARY"

if ! cmp -s "$MERGED_LIBRARY" "$BUILD_DIR/libtinyasr.a"; then
    mv "$MERGED_LIBRARY" "$BUILD_DIR/libtinyasr.a"
fi

lipo -info "$BUILD_DIR/libtinyasr.a"

nm -gU "$BUILD_DIR/libtinyasr.a" 2>/dev/null | grep -q "_tinylid_predict" || { echo "libtinyasr.a does not define tinylid_predict"; exit 1; }
