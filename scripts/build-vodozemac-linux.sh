#!/usr/bin/env bash
# Compiles libvodozemac_bindings_dart.so for Linux CI interop tests so live
# Matrix Synapse E2EE (Olm + Megolm) roundtrips execute with real Rust crypto.
set -euo pipefail

PUB_CACHE_DIR="${PUB_CACHE:-$HOME/.pub-cache}"
TARGET_DIR="${VODOZEMAC_TARGET_DIR:-$PWD/.vodozemac-target}"

VOD_DIR="$(find "$PUB_CACHE_DIR/hosted/pub.dev" -maxdepth 1 -type d -name 'flutter_vodozemac-*' | sort -V | tail -n 1)"
if [[ -z "$VOD_DIR" || ! -f "$VOD_DIR/rust/Cargo.toml" ]]; then
  echo "error: flutter_vodozemac rust crate not found in $PUB_CACHE_DIR/hosted/pub.dev" >&2
  exit 1
fi

echo "Building vodozemac native library from $VOD_DIR/rust -> $TARGET_DIR..."
cargo build --release \
  --manifest-path "$VOD_DIR/rust/Cargo.toml" \
  --target-dir "$TARGET_DIR"

LIB_FILE="$TARGET_DIR/release/libvodozemac_bindings_dart.so"
if [[ ! -f "$LIB_FILE" ]]; then
  echo "error: expected $LIB_FILE after cargo build" >&2
  exit 1
fi

echo "Built $LIB_FILE ($(du -h "$LIB_FILE" | cut -f1))"
