# PROTOTYPE: libdd-rc signed payload verification for DatadogFlags

STE-style. This folder is a prototype for a write-up. It is not a product change. Do not merge it.

It embeds [libdd-rc](https://github.com/DataDog/libdd-rc) (Rust, commit `15f78ce43f64ec0cd1e7582cdd3c29c0d8eaddfb`) to verify signed feature flag payloads. It uses `rc_x509_trust::TrustStore::verify` only. It does not use the `rc-x509-client` event loop.

The vectors are the shared set in `ffe-system-test-data` (see [Shared vectors](#shared-vectors)). The source of this code is the standalone spike `ios-libdd-rc/` in `libdd-rc-mobile-spike` (branch `leo.romanovsky/ios-libdd-rc-7c1272`, commit `119eed4`). The spike has the size measurement scripts and more variants.

## What is here

| Path | Content |
| --- | --- |
| `rust/` | Crate `ddrc-verify`: a verify-only C API over `rc-x509-trust`. Hand-written header `rust/include/ddrc_verify.h`. |
| `build-xcframework.sh` | Builds `aarch64-apple-ios`, `aarch64-apple-ios-sim` and `x86_64-apple-ios`, and makes `DDRCVerifyFFI.xcframework` in this folder. |
| `Sources/SignedPayloadVerifier.swift` | Module `DatadogFlagsLibddRC`: the Swift API over the C API. |
| `Tests/` | XCTest: the 20 shared vectors, and the vectors through the real `FlagAssignmentsFetcher`. |
| `Tests/Fixtures/rc-detached/` | Shared vectors from `DataDog/ffe-system-test-data`, folder `response-signing/rc-detached/`, pinned at commit `44876adc6b41a57a267443b8c91925ff6c828513`. `SOURCE.json` records the commit and the SHA-256 of each file. The `keys/` folder is not copied. |
| `sync-rc-detached-vectors.py` | Writes or verifies the snapshot. Change the vectors upstream, then move `COMMIT` in the script. |

The seam in `DatadogFlags` is in `DatadogFlags/Sources/Client/FlagAssignmentsFetcher.swift`:
- `FlagsSignedPayloadVerifying`: the protocol that a verifier implements.
- `FlagsSignedPayloadCheck`: the mode (`observe` or `required`) and the prototype response headers.
- `FlagAssignmentsFetcher(..., signedPayloadCheck:)`: an optional init parameter. The default is `nil`, so production code does not verify. `handleFetchResult` calls the check after the HTTP status check and before the JSON decoder. In `required` mode a failure gives `FlagsError.invalidResponse`. In `observe` mode a failure sends debug telemetry `flags:signed-payload:<kind>` and the response is used.

`DatadogFlags` does not depend on Rust. The libdd-rc module is a separate SPM target. The test `LibddRCFetcherIntegrationTests` connects the two with a small adapter.

## The XCFramework is not committed

The static libraries are about 39 MB (device) and 78 MB (simulator, two architectures). Build them locally:

```bash
DatadogFlags/LibddRC/build-xcframework.sh
```

Requirements: rustup, and Xcode 27. The script uses Rust 1.97.1 (the libdd-rc pin, in `rust/rust-toolchain.toml`) and installs the three iOS targets.

## Build and test

`Package.swift` adds the targets `DDRCVerifyFFI`, `DatadogFlagsLibddRC` and `DatadogFlagsLibddRCTests` only when `DD_FLAGS_LIBDD_RC` is set. Without the variable, the package is the same as `develop`. The new targets are not in `Datadog.xcworkspace`.

`xcodebuild` uses `Datadog.xcworkspace` when it is in the current folder. To test the package targets, run from a folder that has links to the repository files, but not to the workspace:

```bash
mkdir -p /tmp/sdkpkg && cd /tmp/sdkpkg && for f in ~/path/to/dd-sdk-ios/*; do [ "$(basename "$f")" = Datadog.xcworkspace ] || ln -sf "$f" .; done
```

The `Datadog-Package` scheme compiles every test target, and some other targets do not compile in package mode. Copy the small scheme `FlagsLibddRC.xcscheme` (only `DatadogFlagsTests` and `DatadogFlagsLibddRCTests`) into the link folder:

```bash
mkdir -p .swiftpm/xcode/xcshareddata/xcschemes && cp DatadogFlags/LibddRC/FlagsLibddRC.xcscheme .swiftpm/xcode/xcshareddata/xcschemes/
```

```bash
DD_SDK_COMPILED_FOR_TESTING=1 DD_FLAGS_LIBDD_RC=1 xcodebuild test -scheme FlagsLibddRC -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

`DD_SDK_COMPILED_FOR_TESTING` enables the test-only members that `TestUtilities` uses. Delete the derived data when you change an environment variable, because Xcode caches the manifest result.

The Rust host test runs the vectors through the C API on macOS:

```bash
cargo test --manifest-path DatadogFlags/LibddRC/rust/Cargo.toml
```

### Test results (2026-12-01, iPhone 17 Pro simulator, iOS 27.0, Xcode 27.0)

| Suite | Result |
| --- | --- |
| `DatadogFlagsLibddRCTests` | 7 tests, 0 failures. `VECTOR SUMMARY pass=20 fail=0 total=20` and `FETCHER VECTOR SUMMARY pass=20 total=20`. |
| `DatadogFlagsTests` | 496 tests, 1 failure. The failure is `CanonicalPrecomputedTests.testCanonicalResponses`: "Shared fixtures are missing. Run `make feature-flags-fixtures-pull`." These fixtures are git-ignored. This change does not touch that test. |
| `cargo test` (host) | `all_vectors_match` passes. |

`DatadogFlagsTests` includes 4 new seam tests in `FlagAssignmentsFetcherTests` (`testSignedPayload*`). They use a fake verifier and need no Rust.

`LibddRCFetcherIntegrationTests.testRequiredModeFollowsTheVectors` sends each vector through `FlagAssignmentsFetcher` in `required` mode:
- The 15 reject vectors give `FlagsError.invalidResponse`.
- 4 accept vectors decode.
- `valid_empty_payload` has a valid signature over an empty body. libdd-rc accepts it, then the JSON decoder rejects it, as expected.

## Shared vectors

The vectors come from `DataDog/ffe-system-test-data` (branch `leo.romanovsky/rc-detached-signing-vectors`, commit `44876ad`). This follows the response signing branches: a committed snapshot with a `SOURCE.json` provenance file. The `develop` sync script (`ci/sync-feature-flags-precomputed-fixtures.py`) cannot exclude `keys/`, so this prototype uses its own small script.

```bash
python3 DatadogFlags/LibddRC/sync-rc-detached-vectors.py --verify
```

To refresh from a local checkout:

```bash
python3 DatadogFlags/LibddRC/sync-rc-detached-vectors.py --source ~/path/to/ffe-system-test-data
```

## Prototype transport

The server signing API is not final. These response headers are a proposal for this prototype only:
- `x-datadog-feature-flags-detached-signature`: base64 of the serialized `rc.x509.signature.v1.DetachedSignature { bytes cert_id = 1; bytes signature = 2; }`.
- `x-datadog-feature-flags-certificate-chain`: comma-separated base64 DER certificates. The leaf is first, then the intermediates. No root.

The signature covers the raw response body bytes. The verifier checks them before any JSON decoding.

## Reused from earlier work

- `x-datadog-feature-flags-` header prefix: from `FlagsResponseVerifier` on `leo.romanovsky/signing-chain-local-harness` and `leo.romanovsky/response-signing-ios-20261027-pr3357`.
- `observe` and `required` modes: the same names as `Flags.ResponseSigningMode` on those branches. This prototype has no public `off` value, because a `nil` check is off.
- The seam location: those branches also verify in `FlagAssignmentsFetcher`, after the fetch and before the decoder.
- `[FFLSDK-267]` commit prefix.

Not reused: those branches use a CryptoKit and Security verifier with a request transcript and per-field headers. This prototype verifies only the body bytes with libdd-rc, because that is the libdd-rc `TrustStore::verify` contract.

## Size

Size of the arm64 app binary increase, measured in the spike with a minimal app (Release, stripped, iOS 15 target, Xcode 27). The RUM goal is single-digit KB.

| Variant | Delta (KiB) | Delta gzip (KiB) |
| --- | ---: | ---: |
| aws-lc FIPS, size profile (includes the 2.3 MB FIPS dylib) | 3,172.4 | 1,521.2 |
| aws-lc non-fips, `opt-level=3` | 2,618.7 | 1,261.9 |
| **aws-lc non-fips, size profile (this build script)** | **1,557.8** | 755.1 |
| ring (patched libdd-rc), size profile | 1,110.5 | 577.1 |
| ring + nightly `build-std`, `panic=immediate-abort` | 814.7 | 439.7 |

The size profile is `opt-level="z"`, fat LTO, `codegen-units=1`, `panic="abort"` and `strip`. For comparison, a native Swift verifier adds 63.3 KiB.

## Known limits

- iOS device and simulator only. The package also supports tvOS, macOS, watchOS and visionOS. On those platforms `DatadogFlagsLibddRC` is empty.
- libdd-rc uses the system clock. The verifier has no clock input.
- `LICENSE-3rdparty.csv` does not list the Rust dependencies. A real integration must add them.
- No CocoaPods or Carthage support.
