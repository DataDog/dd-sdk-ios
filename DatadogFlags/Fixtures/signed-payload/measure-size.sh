#!/bin/bash
# SPIKE: measures the arm64 Release size of the DatadogFlags framework on this
# branch against a baseline checkout (for example `origin/develop`).
#
#   DatadogFlags/Fixtures/signed-payload/measure-size.sh <baseline-checkout> [output-dir]
#
# Each checkout builds the `DatadogFlags` scheme for `generic/platform=iOS`
# in the Release configuration. The script takes the arm64 slice of each
# framework binary, strips it (`strip -x`), and compares the sizes.
set -euo pipefail

BASELINE=${1:?path to a baseline checkout, for example a worktree at origin/develop}
HERE="$(cd "$(dirname "$0")" && pwd)"
BRANCH="$(cd "$HERE/../../.." && pwd)"
OUT=${2:-"$BRANCH/.build/flags-size"}
mkdir -p "$OUT"

measure() {
  local name=$1 repo=$2
  xcodebuild build -quiet -workspace "$repo/Datadog.xcworkspace" -scheme DatadogFlags -configuration Release \
    -destination generic/platform=iOS -derivedDataPath "$OUT/$name" CODE_SIGNING_ALLOWED=NO >"$OUT/$name.log" 2>&1
  local bin
  bin=$(find "$OUT/$name/Build/Products/Release-iphoneos" -path '*DatadogFlags.framework/DatadogFlags' | head -1)
  # The framework is universal (arm64 and arm64e). Measure only the arm64 slice.
  if xcrun lipo -archs "$bin" | grep -qw arm64e; then
    xcrun lipo -thin arm64 "$bin" -output "$OUT/$name.bin"
  else
    cp "$bin" "$OUT/$name.bin"
  fi
  xcrun strip -x "$OUT/$name.bin"
  local bytes text gz
  bytes=$(wc -c <"$OUT/$name.bin" | tr -d ' ')
  text=$(xcrun size -m -l "$OUT/$name.bin" | awk '/Section __text:/ {print $3; exit}')
  gz=$(gzip -9 -c "$OUT/$name.bin" | wc -c | tr -d ' ')
  echo "$bytes $text $gz"
}

read -r base_bytes base_text base_gz < <(measure baseline "$BASELINE")
read -r new_bytes new_text new_gz < <(measure branch "$BRANCH")

printf '%-9s %12s %12s %12s\n' build binary __text gzip-9
printf '%-9s %12s %12s %12s\n' baseline "$base_bytes" "$base_text" "$base_gz"
printf '%-9s %12s %12s %12s\n' branch "$new_bytes" "$new_text" "$new_gz"
d=$((new_bytes - base_bytes)); t=$((new_text - base_text)); g=$((new_gz - base_gz))
printf 'increase: binary %d bytes (%.1f KiB), __text %d bytes, gzip %d bytes (%.1f KiB)\n' \
  "$d" "$(echo "$d / 1024" | bc -l)" "$t" "$g" "$(echo "$g / 1024" | bc -l)"
echo "Toolchain: $(xcrun swiftc --version 2>&1 | head -1)"
