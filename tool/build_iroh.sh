#!/usr/bin/env bash
# Use BaoCode's prebuilt hook so tests, AOT builds and subsequent jobs reuse
# the same native code. The cache is scoped to the runner and Rust sources.
set -euo pipefail
cd "$(dirname "$0")/../.build/bao/packages/bao_iroh"
host=$(rustc -vV | awk '/^host:/ {print $2}' | tr -d '\r')
case "$PLATFORM" in
  macos)
    targets=(aarch64-apple-darwin x86_64-apple-darwin)
    lib=libbao_iroh.dylib
    ;;
  linux) targets=("$host"); lib=libbao_iroh.so ;;
  windows) targets=("$host"); lib=bao_iroh.dll ;;
  *) exit 2 ;;
esac
for target in "${targets[@]}"; do
  dest="build/prebuilt/$target/$lib"
  if [[ -s "$dest" ]]; then
    echo "Using cached $dest"
    continue
  fi
  rustup target add "$target" --toolchain "$RUSTUP_TOOLCHAIN"
  echo "Building $lib for $target"
  cargo build --release --locked --manifest-path rust/Cargo.toml \
    --package bao_iroh --target "$target" --target-dir build/cargo
  mkdir -p "$(dirname "$dest")"
  cp "build/cargo/$target/release/$lib" "$dest"
done
