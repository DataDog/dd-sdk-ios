# EXPERIMENTAL: the libdd-rc verify core for response signing

STE-style. This folder is a proof of concept in a draft PR. It is not ready for review.

`Flags.ResponseSigningConfiguration.verifierImplementation` selects the verifier of the certificate chain and the signatures:

- `.native` (default): the Swift verifier with CryptoKit.
- `.rust`: the libdd-rc no_std verify core, `ddrc-webpki` (option A), in `lib/rc-x509-thin` of [libdd-rc](https://github.com/DataDog/libdd-rc).

The option is `@_spi(Internal)`. It is not in the stable API surface.

## Source

- Repository: `DataDog/libdd-rc`, branch `leo.romanovsky/thin-webpki-option-a`.
- Commit: `fb5bacc51d587dc7fb0438d4c9383103679e3684` (`LIBDD_RC_COMMIT` in `build-xcframework.sh`).
- Crate: `lib/rc-x509-thin/webpki-ffi/capi` (`ddrc-webpki-capi`). Static library `libddrc_webpki_ffi.a`, header `ddrc_webpki.h`, C entry point `ddrc_webpki_verify`. The result codes are in `lib/rc-x509-thin/README.md` ("Result codes").
- Toolchain: Rust 1.97.1, the libdd-rc pin. Profile `release-small` of the `webpki-ffi` workspace: `opt-level = "z"`, fat LTO, one codegen unit, symbols stripped, `panic = "unwind"` for the panic boundary.
- `Cargo.lock` in this folder pins the crate versions. The script builds with `--locked`.

## Build

```bash
DatadogFlags/RustVerifier/build-xcframework.sh
```

The script clones libdd-rc into `build/libdd-rc` at the pinned commit. It builds device arm64 (`aarch64-apple-ios`) and simulator arm64 (`aarch64-apple-ios-sim`). It writes:

- `DDRCWebpki.xcframework`: the static libraries, `ddrc_webpki.h` and a module map (module `DDRCWebpki`).
- `build/sim/libddrc_webpki.dylib`: the simulator library as a dylib, for the tests.

Set `CARGO_NET_OFFLINE=true` to build from the local cargo cache only. The outputs are git-ignored. No binary is committed.

## Packaging

The `DatadogFlags` product links no Rust. DatadogFlags finds `ddrc_webpki_verify` at run time with `dlsym`. If the symbol is not found, every `.rust` verification fails closed with `unavailable-crypto`. The SDK never falls back to `.native`.

The optional SwiftPM target `DatadogFlagsRustVerifier` links the core. It exists only when `DD_FLAGS_RUST_VERIFIER` is set, as in the other development targets of `Package.swift`:

- `DDRCWebpki`: a binary target, `DDRCWebpki.xcframework`.
- `DatadogFlagsRustVerifier` (`Sources/`): `DatadogFlagsRustVerifier.link()`. Call it once before the first `.rust` verification. It keeps the entry point in the app binary and returns `true` when DatadogFlags can find it.

Without the variable, `Package.swift` is the same as before. The Xcode project does not change.

## How DatadogFlags calls the core

The host crypto callback uses CryptoKit, ECDSA P-256 with SHA-256:

- Every signature is ASN.1 DER, as the C entry point requires. The callback applies the strict DER rules of the Swift verifier.
- The SDK converts the raw `r || s` signature of RFC 9421 to DER before it builds the envelope.

The inputs:

- `roots`: the pinned roots of the endpoint that the Swift anchor rules accept.
- `certs`: the leaf and the intermediates from the response headers.
- `host`: `ff-cdn.` + the site of the endpoint table.
- `envelope`: `DetachedSignature { cert_id = leaf SKI, signature = the DER form of the RFC 9421 signature }`.

## What Swift checks

Option A verifies the RC `DetachedSignature` protocol, not the FFE profile. So every rule of `checkChain` runs in Swift before the Rust call, in the same order as `.native`, without the certificate signatures:

- The header limits: 1 to 3 intermediates, 4,096 bytes for each certificate.
- The certificate profiles (`FlagsSigningCertificate`): the DER limits, the algorithms, the critical extensions, basicConstraints, keyUsage, the strict EKU, the SAN and nameConstraints form.
- The chain order and links: the issuer name, the key identifiers, and the validity of each certificate inside its issuer.
- The root selection: the root pathLen and validity window. Roots that the anchor rules reject are not given to the core.
- nameConstraints permitted subtrees, the leaf site host, the leaf lifetime (72 hours and 5 minutes), and the `created` and `expires` time rules.

Then the core checks the chain path, the chain signatures, the time, nameConstraints, the SAN host and the leaf signature. After the core, Swift checks the response digest and the raw signature encoding (length, range, low-S), then uses the leaf signature result of the core.

Every result other than `ACCEPTED` rejects. The map is the same in iOS and Android:

| Result | Reason | Rule |
| --- | --- | --- |
| 0 | accept | |
| 17 `SIGNATURE` | `invalid-signature`, after the digest check | `signature-mismatch` |
| 8, 9 | `expired-proof` | |
| 10 `LEAF_NAME_MISMATCH` | `invalid-certificate` | `leaf-site-host` |
| 11 `CHAIN_NAME_CONSTRAINT` | `invalid-certificate` | `name-constraints-permitted` |
| 18, 21, 22, or the core is not linked | `unavailable-crypto` | `crypto-provider` |
| Every other result | `invalid-certificate` | `chain` |

## Corpus results

The tests run each corpus (ffe-system-test-data `69afe5b`) against both implementations. A case where the core does not give the corpus verdict, reason or rule code is a known Rust gap in `RustVerifyCore` (`DatadogFlags/Tests/Client/FFEV1ChainCasesTests.swift`). The test fails if the list changes. The corpus and its expected values do not change.

| Corpus | `.native` | `.rust` |
| --- | --- | --- |
| ffe-v1 chain cases, 1,041 | 0 differences | 22 known gaps, all wrong rejects. All 851 rejects agree. |
| RFC 9421 response corpus, 248 | 0 differences | 40 of 57 accepts. 18 known gaps: 17 wrong rejects, 1 reject with another reason. |

Because Swift runs every profile rule first, the core can only add rejects. The causes:

| Cause (result code) | ffe-v1 | RFC 9421 |
| --- | ---: | ---: |
| webpki requires codeSigning on each certificate that has an EKU. The profile also accepts the FFE OID and anyEKU (13). | 6 | 13 |
| webpki rejects a pathLen above 255 (4). | 8 | 0 |
| The leaf SKI is missing or not 16 to 64 bytes (1). | 4 | 1 |
| An SKI or AKI is missing or not 16 to 64 bytes (2). | 4 | 0 |
| The leaf and an intermediate have the same SKI. The core selects the intermediate as the leaf (6). | 0 | 2 |
| The root has no extensions, so the core cannot find it by SKI (19). | 0 | 2 |

## Size

Measured on 2026-12-03 with a minimal app: Swift, `-O`, arm64, iOS 15 minimum, `-dead_strip`, `strip -x`, Xcode 27.0. The app links `libddrc_webpki_ffi.a` and calls `DatadogFlagsRustVerifier.link()`. The IPA is `Payload/App.app` in a `zip -9` archive.

| | Without the core | With the core | Change |
| --- | ---: | ---: | ---: |
| IPA | 6,053 B | 186,747 B | +180,694 B (+176.5 KiB) |
| App binary | 86,640 B | 470,720 B | +384,080 B |
| App binary after `gzip -9` | 4,631 B | 185,832 B | +181,201 B |

The core `__text` is about 242 KB. Most of it is the standard library, which the `catch_unwind` panic boundary of `webpki-ffi` links. The earlier `no_std` build with `panic = "abort"` (`size-webpki`, libdd-rc `851dcb1`) added +23,594 B to the same IPA. The Swift bridge is in DatadogFlags for both implementations, so it is not in this change.
