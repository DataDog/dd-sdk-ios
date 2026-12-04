# SPIKE: Swift-only verifier for signed FFE payloads in DatadogFlags

**Do not merge.** This branch is a reference for a write-up. It is not a PR.

This branch puts a Swift-only verifier for signed feature flag (FFE) payloads into `DatadogFlags`. The verifier follows the libdd-rc `TrustStore::verify` contract. It is option B of the RUM mobile spike: a verifier in each platform language (Swift-only and Kotlin-only), instead of the libdd-rc Rust library. It has **0 verdict differences** from real libdd-rc on the hardened corpus and on 60,000 fuzz inputs; see `ios-native/PARITY.md` in the spike repository. The full spike (contract, vectors, the standalone package and its README) is in the `libdd-rc-mobile-spike` repository, `ios-native/`, branch `leo.romanovsky/ios-native-verifier-015807`.

## What is on this branch

| Path | Content |
| --- | --- |
| `DatadogFlags/Sources/Signing/` | The verifier (7 files). All types are `internal`. There is no public API change. It uses Foundation and CryptoKit. |
| `DatadogFlags/Sources/Client/FlagAssignmentsFetcher.swift` | The hook. An optional `signedPayloadVerifier` (default `nil`) verifies the response body before it is decoded. |
| `DatadogFlags/Tests/Signing/` | 83 tests: the 77 tests of the standalone package and 6 tests for the fetcher hook. |
| `ci/feature-flags-precomputed-fixtures.json` | A pin for the shared vectors: `DataDog/ffe-system-test-data`, folder `response-signing/rc-detached/`, commit `44876adc6b41a57a267443b8c91925ff6c828513`, with `keys/` excluded. |
| `ci/sync-feature-flags-precomputed-fixtures.py` | A new `exclude` option for `files` sources, so that the private test keys never enter this public repository. |
| `DatadogFlags/Fixtures/rc-detached/` | The fetched vectors (git-ignored): `certs/`, `payloads/`, `vectors.json`, `README.md`. |
| `DatadogFlags/Fixtures/signed-payload/measure-size.sh` | The size measurement against a baseline checkout. |

The vectors are TEST ONLY. Never trust their root in production. All SDK sessions of the spike use the same vectors from `ffe-system-test-data`. The commit is on branch `leo.romanovsky/rc-detached-signing-vectors`, not on the default branch yet.

## The hook

`FlagAssignmentsFetcher` gets the response from the precompute endpoint. With a verifier, it does these steps after the HTTP status check and before JSON decoding:

1. Read the `DD-FFE-Detached-Signature` response header. It holds a base64 `rc.x509.signature.v1.DetachedSignature`. The header name is a placeholder: the server-side FFE signing API is not final.
2. Call `SignedPayloadVerifier.verify(payload:detachedSignature:)` on the exact body bytes.
3. If the header is missing or not valid, or the verifier rejects, drop the response with `FlagsError.invalidResponse`. Log a warning and send a telemetry debug event with the reject reason.

Without a verifier (the default), nothing changes. Nothing in the SDK creates a verifier yet. These items are not done:

- A configuration option to turn verification on.
- The production trusted root, embedded in the SDK.
- Certificate delivery. `addCertificates(_:)` needs the leaf and the intermediates. libdd-rc gets them over Remote Config. The precompute endpoint must send them (for example in a header), or the SDK must get them in another way.
- A decision about what to do on a reject (keep the cached flags, retry, or fall back).

## Tests

```bash
make feature-flags-fixtures-pull
```

This fetches the pinned vectors into `DatadogFlags/Fixtures/rc-detached/`.

```bash
xcodebuild test -workspace Datadog.xcworkspace -scheme DatadogFlags -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:DatadogFlagsTests
```

Result on 2026-12-01, iPhone 17 Pro simulator, iOS 27.0, Xcode 27.0: **575 tests, 0 failures** in `DatadogFlagsTests`. The signing suites:

| Suite | Tests | Failures |
| --- | --- | --- |
| `VectorTests` (all 20 vectors, two ways: 20 passed, 0 failed each) | 5 | 0 |
| `SecTrustProbeTests` | 3 | 0 |
| `SyntheticChainTests` | 41 | 0 |
| `MalformedInputTests` | 20 | 0 |
| `FuzzTests` | 8 | 0 |
| `FlagAssignmentsFetcherSigningTests` | 6 | 0 |

The parity with libdd-rc is checked in the spike repository, with the full corpus of `ffe-system-test-data` and its differential harness (`ios-native/PARITY.md`).

`CanonicalPrecomputedTests` needs `make feature-flags-fixtures-pull` first. Without it, it fails on `develop` too.

The accepted payload decodes with no `failedFlags`. An earlier vector commit used upper-case `variationType` values, which this SDK does not read; commit `44876adc` fixed this.

`swift test` for the whole package does not build on `develop`: `DatadogWebViewTrackingTests` uses internal members that the SwiftPM build does not expose. This is not related to this branch.

## Size

```bash
DatadogFlags/Fixtures/signed-payload/measure-size.sh <path-to-a-develop-checkout>
```

The script builds the `DatadogFlags` scheme for `generic/platform=iOS` in the Release configuration (Xcode defaults, `-O`), on this branch and on `origin/develop` (`7c0c77b76`). It takes the arm64 slice of the `DatadogFlags.framework` binary, strips it with `strip -x`, and compares the sizes.

Toolchain: Xcode 27.0 (27A266a), Swift 6.4, iphoneos SDK 27.0.

| Build | arm64 binary | `__text` | gzip -9 |
| --- | --- | --- | --- |
| `origin/develop` | 902,552 B | 469,252 B | 351,213 B |
| this branch (parity and size work) | 969,672 B | 499,264 B | 383,066 B |
| **Increase** | **+67,120 B (65.5 KiB)** | +30,012 B | **+31,853 B (31.1 KiB)** |

The first version of this branch (`9078bd190`) was +85,840 B (83.8 KiB), gzip +37,421 B. A dynamic framework exports its symbols and has its own load commands, so this delta is larger than in an app. In the minimal host app of the size study (static linking, `-dead_strip`, arm64), the verifier is **+24.7 KiB IPA and +39.1 KiB install** (before: +42.0 KiB and +77.5 KiB). The verifier is reachable from the fetcher, so the linker keeps it even when the verifier is `nil`.

## Prior work

Two local branches have response signing for flags:

- `leo.romanovsky/response-signing-ios-20261027-pr3357` (`FlagsResponseSigning.swift`, `FlagsSigningCertificate.swift`).
- `leo.romanovsky/signing-chain-local-harness` (the same design with a certificate chain, plus a local harness).

They implement a **different contract**. I did not reuse their code. The differences:

| Item | Prior branches | libdd-rc contract (this branch) |
| --- | --- | --- |
| What is signed | A transcript of the request and the response (method, URL, bound headers, body digest, times). | Only the payload bytes. |
| Signature envelope | Response headers (signature, chain, times). | `DetachedSignature { cert_id, signature }` protobuf. |
| Certificate delivery | The chain comes in the response headers. | Certificates come separately (Remote Config). The leaf is found by SKI = `cert_id`. |
| Chain building | A fixed, restricted certificate profile, checked link by link. | AKI to SKI walk over a cache, at most 6 intermediates, then RFC 5280 rules as in webpki. |
| Trust anchor | A pinned root for each Datadog site (staging only). | The trusted roots given to the verifier. |
| Host binding | The request URL in the transcript. | The DC pin: a DNS SAN equal to the endpoint hostname. |
| Freshness | Issued-at, expiry, a clock floor and a high-water mark in the keychain. A leaf lifetime limit of 120 h 5 min. A leaf not-before floor as draft revocation. | Only the certificate validity windows. No replay protection. Revocation is out of band (the cache removes a certificate). |
| Crypto | CryptoKit `P256.Signing`. | CryptoKit `P256.Signing` (ECDSA P-256 with SHA-256 only). No `SecTrust`. |

The prior branches have parts that this branch does not have: replay and rollback protection, and clock-floor storage. A production design must decide which contract the precompute endpoint uses. If it uses the libdd-rc contract, these protections are still missing.

The two DER parsers have similar strict rules (minimal lengths, no high tag numbers, BOOLEAN and INTEGER rules). The prior parser also checks the DER order of SET elements and limits depth and node count. These limits are good ideas to add here.

## Revocation

`SecTrust` cannot check a CRL that the SDK supplies. The iOS 27.0 SDK headers (`SecTrust.h`, `SecPolicy.h`) have no function to attach CRL data:

- `SecPolicyCreateRevocation(kSecRevocationCRLMethod)` makes `SecTrust` fetch CRLs from the network. It cannot use CRL bytes that we give it.
- `SecTrustSetOCSPResponse` attaches DER OCSP responses (RFC 2560). This is the only way to supply revocation data. It needs an OCSP responder in the RC PKI. I did not test it.

Options: check a supplied CRL in Swift (parse it, verify its signature with CryptoKit, and look up the serial), use OCSP responses, or do as libdd-rc does and remove revoked certificates out of band (for example a short leaf lifetime, or a deny list in the signed configuration).
