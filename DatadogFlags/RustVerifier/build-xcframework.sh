#!/bin/zsh
#
# Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
# This product includes software developed at Datadog (https://www.datadoghq.com/).
# Copyright 2019-Present Datadog, Inc.
#
# EXPERIMENTAL. Builds the libdd-rc no_std verify core (`ddrc-webpki`, option A) at the pinned commit:
# - `DDRCVerify.xcframework`: static libraries for aarch64-apple-ios, aarch64-apple-ios-sim and x86_64-apple-ios.
# - `build/sim/libddrc_verify.dylib`: the simulator library as a dylib. The DatadogFlags tests load it to run
#   the corpus against `verifierImplementation = .rust`.
#
# The script uses the Rust toolchain that libdd-rc pins and the Cargo.lock in this folder, with `--locked`.
# Set CARGO_NET_OFFLINE=true to build from the local cargo cache only.
#
# Usage: DatadogFlags/RustVerifier/build-xcframework.sh

set -euo pipefail

LIBDD_RC_REPOSITORY="https://github.com/DataDog/libdd-rc.git"
LIBDD_RC_COMMIT="851dcb12a57c67cc990f7627c8c6021a35901ff3"
RUST_TOOLCHAIN="1.97.1"
CRATE="size-webpki"
PROFILE="release-small"
TARGETS=(aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios)
MIN_IOS="12.0"

HERE="${0:A:h}"
BUILD="$HERE/build"
SOURCE="$BUILD/libdd-rc"
WORKSPACE="$SOURCE/lib/rc-x509-thin/size"

mkdir -p "$BUILD"
if [ ! -d "$SOURCE/.git" ]; then
    git clone --quiet "$LIBDD_RC_REPOSITORY" "$SOURCE"
fi
if [ "$(git -C "$SOURCE" rev-parse HEAD)" != "$LIBDD_RC_COMMIT" ]; then
    git -C "$SOURCE" fetch --quiet origin "$LIBDD_RC_COMMIT"
    git -C "$SOURCE" checkout --quiet --detach "$LIBDD_RC_COMMIT"
fi
cp "$HERE/Cargo.lock" "$WORKSPACE/Cargo.lock"

for target in "${TARGETS[@]}"; do
    rustup toolchain list | grep -q "^$RUST_TOOLCHAIN" || rustup toolchain install "$RUST_TOOLCHAIN" --profile minimal
    rustup target list --toolchain "$RUST_TOOLCHAIN" --installed | grep -qx "$target" \
        || rustup target add --toolchain "$RUST_TOOLCHAIN" "$target"
    IPHONEOS_DEPLOYMENT_TARGET="$MIN_IOS" \
    RUSTFLAGS="-Cforce-unwind-tables=no --remap-path-prefix=$SOURCE=libdd-rc" \
        cargo "+$RUST_TOOLCHAIN" rustc --locked --manifest-path "$WORKSPACE/Cargo.toml" -p "$CRATE" \
        --profile "$PROFILE" --target "$target" --crate-type staticlib
done

LIB="libsize_webpki.a"
OUT="$WORKSPACE/target"
mkdir -p "$BUILD/device" "$BUILD/sim"
cp "$OUT/aarch64-apple-ios/$PROFILE/$LIB" "$BUILD/device/libddrc_verify.a"
lipo -create "$OUT/aarch64-apple-ios-sim/$PROFILE/$LIB" "$OUT/x86_64-apple-ios/$PROFILE/$LIB" \
    -output "$BUILD/sim/libddrc_verify.a"

rm -rf "$HERE/DDRCVerify.xcframework"
xcodebuild -create-xcframework \
    -library "$BUILD/device/libddrc_verify.a" -headers "$HERE/include" \
    -library "$BUILD/sim/libddrc_verify.a" -headers "$HERE/include" \
    -output "$HERE/DDRCVerify.xcframework" >/dev/null

# The test dylib: only `dd_verify` is exported.
xcrun --sdk iphonesimulator clang -dynamiclib -arch arm64 -arch x86_64 -mios-simulator-version-min="$MIN_IOS" \
    -Wl,-force_load,"$BUILD/sim/libddrc_verify.a" -Wl,-exported_symbol,_dd_verify -Wl,-dead_strip \
    -install_name @rpath/libddrc_verify.dylib -o "$BUILD/sim/libddrc_verify.dylib"

echo "libdd-rc $LIBDD_RC_COMMIT, Rust $RUST_TOOLCHAIN, profile $PROFILE"
shasum -a 256 "$BUILD/device/libddrc_verify.a" "$BUILD/sim/libddrc_verify.a"
