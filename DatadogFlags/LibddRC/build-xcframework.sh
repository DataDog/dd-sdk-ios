#!/usr/bin/env bash
# PROTOTYPE. Build the libdd-rc verify-only static libraries for iOS and
# package them as DatadogFlags/LibddRC/DDRCVerifyFFI.xcframework.
# The XCFramework is not committed (about 120 MB of static libraries).
#
# Usage: DatadogFlags/LibddRC/build-xcframework.sh [FEATURE] [PROFILE]
#   FEATURE: non-fips (default) | fips (needs CMake and Go, and an extra dylib)
#   PROFILE: release-small (default) | release
set -euo pipefail

FEATURE="${1:-non-fips}"
PROFILE="${2:-release-small}"
HERE="$(cd "$(dirname "$0")" && pwd)"
RUST="$HERE/rust"
OUT="$HERE/build"
export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-15.0}"
TARGET_DIR="$RUST/target/$FEATURE"

# rustup reads rust-toolchain.toml (Rust 1.97.1) from the current directory.
cd "$RUST"
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios >/dev/null
for t in aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios; do
  cargo build --target-dir "$TARGET_DIR" --lib --target "$t" --profile "$PROFILE" \
    --no-default-features --features "$FEATURE"
done

lib() { echo "$TARGET_DIR/$1/$PROFILE/libddrc_verify.a"; }

rm -rf "$OUT" "$HERE/DDRCVerifyFFI.xcframework" && mkdir -p "$OUT/sim" "$OUT/headers"
cp "$RUST/include/ddrc_verify.h" "$RUST/include/module.modulemap" "$OUT/headers/"
lipo -create "$(lib aarch64-apple-ios-sim)" "$(lib x86_64-apple-ios)" -output "$OUT/sim/libddrc_verify.a"

xcodebuild -create-xcframework \
  -library "$(lib aarch64-apple-ios)" -headers "$OUT/headers" \
  -library "$OUT/sim/libddrc_verify.a" -headers "$OUT/headers" \
  -output "$HERE/DDRCVerifyFFI.xcframework"
echo "Built $HERE/DDRCVerifyFFI.xcframework"
