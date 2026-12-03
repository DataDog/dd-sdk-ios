#!/bin/zsh
#
# Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
# This product includes software developed at Datadog (https://www.datadoghq.com/).
# Copyright 2019-Present Datadog, Inc.
#
# EXPERIMENTAL. Builds the C entry point of the libdd-rc no_std verify core (`ddrc-webpki`, option A) at the pinned
# commit: `lib/rc-x509-thin/webpki-ffi/capi`, static library `libddrc_webpki_ffi.a`, header `ddrc_webpki.h`.
# - `DDRCWebpki.xcframework`: device arm64 (aarch64-apple-ios) and simulator arm64 (aarch64-apple-ios-sim).
# - `build/sim/libddrc_webpki.dylib`: the simulator library as a dylib. The DatadogFlags tests load it to run
#   the corpus against `verifierImplementation = .rust`.
#
# The script uses the Rust toolchain that libdd-rc pins and the Cargo.lock in this folder, with `--locked`.
# Set CARGO_NET_OFFLINE=true to build from the local cargo cache only.
#
# Usage: DatadogFlags/RustVerifier/build-xcframework.sh

set -euo pipefail

LIBDD_RC_REPOSITORY="https://github.com/DataDog/libdd-rc.git"
LIBDD_RC_COMMIT="fb5bacc51d587dc7fb0438d4c9383103679e3684"
RUST_TOOLCHAIN="1.97.1"
PACKAGE="ddrc-webpki-capi"
PROFILE="release-small"
TARGETS=(aarch64-apple-ios aarch64-apple-ios-sim)
MIN_IOS="12.0"

HERE="${0:A:h}"
BUILD="$HERE/build"
SOURCE="$BUILD/libdd-rc"
WORKSPACE="$SOURCE/lib/rc-x509-thin/webpki-ffi"
LIB="libddrc_webpki_ffi.a"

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
    RUSTFLAGS="--remap-path-prefix=$SOURCE=libdd-rc" \
        cargo "+$RUST_TOOLCHAIN" build --locked --manifest-path "$WORKSPACE/Cargo.toml" -p "$PACKAGE" \
        --profile "$PROFILE" --target "$target"
done

OUT="$WORKSPACE/target"
rm -rf "$BUILD/device" "$BUILD/sim" "$BUILD/include"
mkdir -p "$BUILD/device" "$BUILD/sim" "$BUILD/include"
cp "$WORKSPACE/capi/include/ddrc_webpki.h" "$BUILD/include/"
printf 'module DDRCWebpki {\n    header "ddrc_webpki.h"\n    export *\n}\n' > "$BUILD/include/module.modulemap"
cp "$OUT/aarch64-apple-ios/$PROFILE/$LIB" "$BUILD/device/$LIB"
cp "$OUT/aarch64-apple-ios-sim/$PROFILE/$LIB" "$BUILD/sim/$LIB"

rm -rf "$HERE/DDRCWebpki.xcframework"
xcodebuild -create-xcframework \
    -library "$BUILD/device/$LIB" -headers "$BUILD/include" \
    -library "$BUILD/sim/$LIB" -headers "$BUILD/include" \
    -output "$HERE/DDRCWebpki.xcframework" >/dev/null

# The test dylib: only `ddrc_webpki_verify` is exported.
xcrun --sdk iphonesimulator clang -dynamiclib -arch arm64 -mios-simulator-version-min="$MIN_IOS" \
    -Wl,-force_load,"$BUILD/sim/$LIB" -Wl,-exported_symbol,_ddrc_webpki_verify -Wl,-dead_strip \
    -install_name @rpath/libddrc_webpki.dylib -o "$BUILD/sim/libddrc_webpki.dylib"

echo "libdd-rc $LIBDD_RC_COMMIT, Rust $RUST_TOOLCHAIN, profile $PROFILE"
shasum -a 256 "$BUILD/device/$LIB" "$BUILD/sim/$LIB"
