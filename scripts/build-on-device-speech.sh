#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
build="${1:?pass a build output directory}"
shift

toolchain_file="$root/submodules/telegram-ios/third-party/mtproto-engine/rust-toolchain.toml"
toolchain="$(sed -n 's/^channel *= *"\(.*\)"/\1/p' "$toolchain_file")"
test -n "$toolchain"

source_fingerprint() {
    (cd "$root/submodules/telegram-ios/third-party/$1/$1" && find Cargo.toml src include -type f 2>/dev/null | LC_ALL=C sort | xargs shasum -a 256)
}

targets=()
for arch in "$@"; do
    case "$arch" in
        arm64) targets+=(aarch64-apple-darwin) ;;
        x86_64) targets+=(x86_64-apple-darwin) ;;
        *) echo "Unsupported speech architecture: $arch" >&2; exit 1 ;;
    esac
done
test "${#targets[@]}" -gt 0

fingerprint="$( (cat "$root/third-party/speech-native/Cargo.toml" "$root/third-party/speech-native/src/lib.rs" "$0"; source_fingerprint tinyasr; source_fingerprint tinylid; echo "$toolchain ${targets[*]}") | shasum -a 256 | cut -d' ' -f1)"
if [[ -f "$build/libtelegram_speech.a" ]] && [[ "$(cat "$build/stamp" 2>/dev/null)" = "$fingerprint" ]]; then
    exit 0
fi

mkdir -p "$build/upstream"
build="$(cd "$build" && pwd)"
cp "$root/third-party/speech-native/Cargo.toml" "$build/"
mkdir -p "$build/src"
cp "$root/third-party/speech-native/src/lib.rs" "$build/src/"
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:/opt/homebrew/opt/rustup/bin:/usr/local/opt/rustup/bin:$HOME/.cargo/bin"

if command -v rustup >/dev/null 2>&1; then
    rustup run "$toolchain" rustc --version >/dev/null 2>&1 || rustup toolchain install "$toolchain" --profile minimal
fi
export RUSTUP_TOOLCHAIN="$toolchain"

link_source() {
    local name="$1" source="$root/submodules/telegram-ios/third-party/$1/$1"
    if [[ ! -f "$source/Cargo.toml" ]] || [[ ! -d "$source/src" ]]; then
        echo "error: $source is empty; run tools/dev/tg submodules" >&2
        exit 1
    fi
    rm -rf "$build/upstream/$name"
    ln -s "$source" "$build/upstream/$name"
}

link_source tinyasr
link_source tinylid

rm -f "$build/stamp"

if command -v rustup >/dev/null 2>&1; then
    rustup target add --toolchain "$toolchain" "${targets[@]}"
fi

libraries=()
for target in "${targets[@]}"; do
    cargo build --release --offline --manifest-path "$build/Cargo.toml" \
        --target-dir "$build/target" --target "$target"
    libraries+=("$build/target/$target/release/libtelegram_speech.a")
done
xcrun lipo -create "${libraries[@]}" -output "$build/libtelegram_speech.a.tmp"
mv "$build/libtelegram_speech.a.tmp" "$build/libtelegram_speech.a"
echo "$fingerprint" > "$build/stamp"
