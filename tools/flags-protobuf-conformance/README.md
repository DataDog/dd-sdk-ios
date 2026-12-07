# flags-protobuf-conformance

A test-only tool that compares the `DatadogFlags` rules decoder (`DatadogFlags/Sources/Rules`) with SwiftProtobuf 1.41.0.

The SDK does not depend on it. SwiftProtobuf is a dependency of this package only. The root `Package.swift`, the podspecs and the Xcode project do not change.

## Why

`DatadogFlags` decodes the rules-based configuration (`DatadogFlags/Protos/ufc.proto`) with a hand-written decoder, so that apps do not need a protobuf library. The decoder follows the rules of SwiftProtobuf 1.41.0: both accept and reject the same bytes, and decode the same values. This tool checks that it still does after a change to the decoder or to `ufc.proto`.

## Run

```sh
make flags-protobuf-conformance          # unit tests, then about 40,000 inputs (about 30 s after the build)
make flags-protobuf-conformance FULL=1   # about 580,000 inputs (about 6 min on an Apple M5 Pro)
```

CI runs the first command when `DatadogFlags/Sources/Rules`, `DatadogFlags/Protos` or this folder changes.

To decode one input with both decoders:

```sh
swift run -c release -Xswiftc -enable-testing --package-path tools/flags-protobuf-conformance \
  flags-protobuf-conformance replay <hex or .bin file>
```

The tool uses the internal types of `DatadogFlags`, so it builds the SDK with testable imports (`-enable-testing`).

## What it compares

For each input, the tool decodes the bytes with `RulesConfigurationDecoder` and with SwiftProtobuf, with its default options:

1. Both decoders must accept the input, or both must reject it.
2. If both accept it, the tool maps the `DatadogFlags` values to the SwiftProtobuf types and compares every field, without unknown fields. A difference shows the first line of the text format that differs.

The inputs are the same on every run:

- **Seeds:** the browser SDK fixture, the all-fields fixture (`DatadogFlags/Protos/fixtures/all-fields.txtpb`), and two configurations with 20 and 100 flags that use every message, oneof case and enum.
- **Changes to each seed:** a cut at every length; each field header with every other wire type; 5-, 6- and 10-byte headers, headers above 32 bits, and changed lengths; unknown fields, unknown groups and invalid headers at the start and the end of each message; each message field twice, which proto3 merges; unknown groups nested around the depth limit.
- **Merges:** every pair of seeds, one after the other.
- **Random changes** to the seeds (random bytes, cuts, insertions, deletions, copied slices and bit flips), from a generator with a fixed seed.
- **The shared decoding vectors** (see below).

The standard run changes at most 600 places (lengths, fields or messages) of each kind in each seed, 200 in the two larger seeds, and adds 20,000 random inputs. `FULL=1` changes every place, and adds 400,000 random inputs.

A difference prints the name of the input, which says how the tool made it, and its bytes in hex. `check --counterexamples <directory>` also writes each one to a `.bin` file for `replay`.

## Shared decoding vectors

The tool also checks the shared UFC protobuf decoding vectors of [DataDog/ffe-system-test-data](https://github.com/DataDog/ffe-system-test-data) (`ufc-protobuf-decoding/decoding-vectors.json`). The vectors list bytes that every SDK decoder must accept or reject. `DatadogFlagsTests` and the Android SDK check them too; this tool also checks them with SwiftProtobuf, and compares their decoded values.

`ci/feature-flags-precomputed-fixtures.json` pins them, and `run.sh` fetches them first into the git-ignored `DatadogFlags/Fixtures/ufc-protobuf-decoding` folder, as `make feature-flags-fixtures-pull` does. To check a change to the vectors before it merges in ffe-system-test-data, run `flags-protobuf-conformance check-vectors <path to decoding-vectors.json>`.

## After a schema or SwiftProtobuf change

- **`ufc.proto` changes:** run `./tools/flags-protobuf-conformance/generate.sh --plugin-path <protoc-gen-swift>`, then update the mapping in `Reference.swift` and the synthetic seeds in `Seeds.swift`.
- **Another SwiftProtobuf version:** change `Package.swift`, build its plugin (`swift build -c release --product protoc-gen-swift` in the SwiftProtobuf checkout), and run `generate.sh`. If an outcome changes, the decoder must follow the new rules, and the shared vectors must change in ffe-system-test-data first.
