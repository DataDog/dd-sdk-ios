#!/bin/zsh

# Usage:
# $ ./tools/flags-protobuf-conformance/run.sh [--full]

set -eo pipefail
source ./tools/utils/echo-color.sh

PACKAGE="tools/flags-protobuf-conformance"
# The copy of the shared decoding vectors that `DatadogFlagsTests` also checks.
VECTORS="DatadogFlags/Tests/Rules/Resources/ffe-system-test-data/ufc-protobuf-decoding/decoding-vectors.json"
# The tool uses the internal decoder of `DatadogFlags`, so it builds it with testable imports, in release for speed.
FLAGS=(-c release -Xswiftc -enable-testing --package-path "$PACKAGE")

echo_subtitle "swift test ${FLAGS[*]}"
swift test "${FLAGS[@]}"

echo_subtitle "flags-protobuf-conformance check --vectors $VECTORS $*"
swift run "${FLAGS[@]}" flags-protobuf-conformance check --vectors "$VECTORS" "$@"
