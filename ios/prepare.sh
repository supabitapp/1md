#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
toolchain=$(rustc --version | awk '{print $2}')
rustup target add --toolchain "$toolchain" aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/target}"
export IPHONEOS_DEPLOYMENT_TARGET=18.0
cargo build --locked -p onemd-mobile --lib --release --target aarch64-apple-ios --target aarch64-apple-ios-sim --target x86_64-apple-ios
output="$PWD/ios/Generated"
mkdir -p "$output"
sim_lib="$CARGO_TARGET_DIR/aarch64-apple-ios-sim/release/libonemd_mobile.a"
lipo -create "$sim_lib" "$CARGO_TARGET_DIR/x86_64-apple-ios/release/libonemd_mobile.a" -output "$output/libonemd_mobile.a"
./ios/bridge/generate-swift.sh "$sim_lib" "$output"
rm -rf "$output/Notebook.xcframework"
xcodebuild -create-xcframework \
  -library "$CARGO_TARGET_DIR/aarch64-apple-ios/release/libonemd_mobile.a" -headers "$output/Headers" \
  -library "$output/libonemd_mobile.a" -headers "$output/Headers" -output "$output/Notebook.xcframework"
