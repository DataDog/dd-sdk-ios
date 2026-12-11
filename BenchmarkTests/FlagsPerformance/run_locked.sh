#!/bin/bash
# Runs run_bench.py under the shared Mac benchmark lock on a freshly erased iPhone 17 Pro, iOS 26.5 simulator.
# Usage: run_locked.sh <inputs.json> <raw-out-dir> [run_bench.py arguments...]
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LOCK=/tmp/ffe-perf-mac.lock
DEVICE_NAME="ffe-perf-ios"
INPUTS="$1"; OUT="$2"; shift 2

until mkdir "$LOCK" 2>/dev/null; do
  echo "$(date +%T) lock held by another session, retry in 60 s"
  sleep 60
done
echo "ios $(date +%FT%T) pid $$" > "$LOCK/owner"
cleanup() {
  [ -n "${UDID:-}" ] && xcrun simctl shutdown "$UDID" >/dev/null 2>&1
  rm -rf "$LOCK"
  echo "$(date +%T) lock released"
}
trap cleanup EXIT INT TERM

echo "$(date +%T) lock acquired"
pmset -g batt | head -1
# Only one simulator may be booted during timed runs.
xcrun simctl list devices booted | grep Booted && xcrun simctl shutdown all
UDID=$(xcrun simctl list devices | grep "$DEVICE_NAME (" | head -1 | grep -oE '[0-9A-F-]{36}')
if [ -z "$UDID" ]; then
  UDID=$(xcrun simctl create "$DEVICE_NAME" com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro com.apple.CoreSimulator.SimRuntime.iOS-26-5)
fi
xcrun simctl erase "$UDID"
xcrun simctl boot "$UDID"
xcrun simctl bootstatus "$UDID" -b >/dev/null
echo "$(date +%T) simulator $UDID booted"
# Let boot-time work settle before the first stage.
sleep 60

set -a; . "$HOME/.config/ffe-bench/client-tokens.env"; set +a
python3 "$HERE/run_bench.py" --udid "$UDID" --inputs "$INPUTS" --out "$OUT" "$@"
echo "$(date +%T) run_bench exit $?"
