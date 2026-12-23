#!/bin/bash
# Builds libfk_engine.a for both Mac architectures. Called by Xcode; also runs on its own.
set -euo pipefail
export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
cd "$(dirname "$0")"
command -v cargo >/dev/null || { echo "error: Rust is needed to build the language engine: https://rustup.rs"; exit 1; }
# Xcode's build variables confuse cargo's own linker calls.
unset SDKROOT LIBRARY_PATH CPATH || true
export MACOSX_DEPLOYMENT_TARGET=15.0
libs=()
for target in ${ARCHS:-arm64 x86_64}; do
    case $target in arm64) triple=aarch64-apple-darwin ;; *) triple=x86_64-apple-darwin ;; esac
    cargo build --release --lib --target "$triple"
    libs+=("target/$triple/release/libfk_engine.a")
done
mkdir -p target/universal
lipo -create "${libs[@]}" -output target/universal/libfk_engine.a.tmp
# Only touch the library when it changed, so Xcode doesn't relink for nothing.
cmp -s target/universal/libfk_engine.a.tmp target/universal/libfk_engine.a \
    && rm target/universal/libfk_engine.a.tmp \
    || mv target/universal/libfk_engine.a.tmp target/universal/libfk_engine.a
