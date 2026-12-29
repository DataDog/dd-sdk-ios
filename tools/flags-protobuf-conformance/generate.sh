#!/bin/zsh

# Usage:
# $ ./tools/flags-protobuf-conformance/generate.sh --plugin-path <path to protoc-gen-swift>

set -e
source ./tools/utils/echo-color.sh
source ./tools/utils/argparse.sh

set_description "Generate the SwiftProtobuf types of the flags protobuf conformance tool from ufc.proto.

This script:
1. Takes DatadogFlags/Protos/ufc.proto as input
2. Uses protoc and the protoc-gen-swift plugin to generate ufc.pb.swift with internal types
3. Adds the license header

The protoc-gen-swift version must be the SwiftProtobuf version in tools/flags-protobuf-conformance/Package.swift."

define_arg "plugin-path" "protoc-gen-swift" "Path to the protoc-gen-swift plugin (default: from PATH)" "string" "false"

check_for_help "$@"
parse_args "$@"

EXPECTED_PLUGIN_VERSION="1.41.0"
PROTO_DIR="DatadogFlags/Protos"
OUTPUT_DIR="tools/flags-protobuf-conformance/Sources/FlagsProtobufConformance/Generated"

echo_title "Generating SwiftProtobuf types for ufc.proto"

if ! command -v protoc &> /dev/null; then
    echo_err "protoc is not installed or not in PATH"
    echo_info "Please install protocol buffer compiler:"
    echo_info "brew install protobuf"
    exit 1
fi

plugin=$(command -v "$plugin_path" || true)
if [[ -z "$plugin" ]]; then
    echo_err "protoc-gen-swift not found: $plugin_path"
    echo_info "Build it from SwiftProtobuf $EXPECTED_PLUGIN_VERSION:"
    echo_info "swift build -c release --product protoc-gen-swift"
    exit 1
fi

plugin_version=$("$plugin" --version | awk '{print $2}')
if [[ "$plugin_version" != "$EXPECTED_PLUGIN_VERSION" ]]; then
    echo_err "protoc-gen-swift $plugin_version found, but $EXPECTED_PLUGIN_VERSION is required"
    exit 1
fi

echo_succ "Found protoc: $(command -v protoc)"
echo_succ "Found protoc-gen-swift $plugin_version: $plugin"

protoc \
    --plugin=protoc-gen-swift="$plugin" \
    --proto_path="$PROTO_DIR" \
    --swift_out="$OUTPUT_DIR" \
    --swift_opt=Visibility=Internal \
    --swift_opt=FileNaming=DropPath \
    ufc.proto

output="$OUTPUT_DIR/ufc.pb.swift"
header="/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */
"
print -r -- "$header" | cat - "$output" > "$output.tmp" && mv "$output.tmp" "$output"

echo_succ "Complete! Generated file:"
echo_info "  - $output"
