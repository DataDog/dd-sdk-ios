# EXPERIMENTAL: the libdd-rc verify core for response signing

STE-style. This folder is a proof of concept in a draft PR. It is not ready for review.

`Flags.ResponseSigningConfiguration.verifierImplementation` selects the verifier of the certificate chain and the signatures:

- `.native` (default): the Swift verifier with CryptoKit.
- `.rust`: the libdd-rc no_std verify core, `ddrc-webpki` (option A), in `lib/rc-x509-thin` of [libdd-rc](https://github.com/DataDog/libdd-rc).

The option is `@_spi(Internal)`. It is not in the stable API surface.

## Source

- Repository: `DataDog/libdd-rc`, branch `leo.romanovsky/thin-webpki-option-a`.
- Commit: `851dcb12a57c67cc990f7627c8c6021a35901ff3` (`LIBDD_RC_COMMIT` in `build-xcframework.sh`).
- Crate: `lib/rc-x509-thin/size/webpki` (`size-webpki`), the C entry point `dd_verify` over `ddrc-webpki`.
- Toolchain: Rust 1.97.1, the libdd-rc pin. Profile `release-small`: `opt-level = "z"`, fat LTO, one codegen unit, `panic = "abort"`, symbols stripped.
- `Cargo.lock` in this folder pins the crate versions. The script builds with `--locked`.

A production C entry point will replace `size-webpki`. Then the pin moves.

## Build

```bash
DatadogFlags/RustVerifier/build-xcframework.sh
```

The script clones libdd-rc into `build/libdd-rc` at the pinned commit. It builds `aarch64-apple-ios`, `aarch64-apple-ios-sim` and `x86_64-apple-ios`. It writes:

- `DDRCVerify.xcframework`: the static libraries and `include/ddrc_verify.h`.
- `build/sim/libddrc_verify.dylib`: the simulator libraries as one dylib, for the tests.

Set `CARGO_NET_OFFLINE=true` to build from the local cargo cache only. The outputs are git-ignored.

## How DatadogFlags calls the core

DatadogFlags has no link dependency on the core. It finds `dd_verify` at run time with `dlsym`. If the symbol is not found, every `.rust` verification fails closed with `unavailable-crypto`.

An app that uses `.rust` links `DDRCVerify.xcframework` and keeps the symbol: `-Wl,-u,_dd_verify`.

The host crypto callback uses CryptoKit, ECDSA P-256 with SHA-256:

- A certificate signature is ASN.1 DER. The callback applies the strict DER rules of the Swift verifier.
- The leaf signature over the RFC 9421 signature base is raw `r || s`.

The core takes a `DetachedSignature` envelope. The SDK builds it from the leaf SKI (`cert_id`) and the raw signature.

## What Swift checks

Swift keeps the RFC 9421 header parsing, the endpoint table, the floors and the gate. The core replaces the chain and signature verification. These rules of the RC certificate profile are not in the core, so Swift checks them:

- Before the core:
  - The certificate profiles (`FlagsSigningCertificate`): the DER limits, the algorithms, the extensions, basicConstraints, keyUsage, EKU, SAN and nameConstraints shape.
  - The header limits: 1 to 3 intermediates, 4,096 bytes for each certificate.
  - The chain links in header order: the issuer name, the key identifiers, and the validity of each certificate inside its issuer.
  - The roots that the anchor rules reject (for example nameConstraints on the root) are not given to the core.
- After the core:
  - The root pathLen and the root validity window. webpki does not check them on a trust anchor.
  - The leaf lifetime (72 hours and 5 minutes).
  - The `created` and `expires` time rules for each certificate. The core checks only the current time.
  - The response digest, then the raw signature encoding (length, range, low-S). Then the result of the leaf signature check of the core.

The core checks the chain signatures, basicConstraints and pathLen of the intermediates, EKU, nameConstraints, the SAN host, the validity of the leaf and the intermediates at the current time, and the leaf signature.

## Corpus results

The tests run each corpus against both implementations. A case where the core does not give the corpus verdict, reason or rule code is a known Rust gap in `RustVerifyCore` (`DatadogFlags/Tests/Client/FFEV1ChainCasesTests.swift`). The test fails if the list changes. The corpus and its expected values do not change.

| Corpus | `.native` | `.rust` |
| --- | --- | --- |
| ffe-v1 chain cases, 1,041 | 0 differences | 37 known gaps (all are wrong rejects) |
| RFC 9421 response corpus, 248 | 0 differences | 98 known gaps: 57 wrong rejects, 41 rejects with another reason |

The causes of the gaps:

| Cause | ffe-v1 | RFC 9421 |
| --- | ---: | ---: |
| The root has no AKI. The core loads only certificates with an SKI and an AKI of 16 to 64 bytes (`SetupRootRejected`). | 18 | 82 |
| webpki requires codeSigning on each certificate that has an EKU. The profile also accepts the FFE OID and anyEKU (`RequiredEku`). | 3 | 13 |
| The leaf SKI, or another SKI or AKI, is missing or not 16 to 64 bytes (`MalformedEnvelope`, `MissingLeafCert`). | 8 | 1 |
| webpki rejects a pathLen above 255 (`CertMalformed`). | 8 | 0 |
| The leaf and an intermediate have the same SKI. The core selects the intermediate as the leaf (`SignerIsCa`). | 0 | 2 |

## Size

Measured on 2026-12-03 with a minimal app: Swift, `-O`, arm64, iOS 15 minimum, `-dead_strip`, `strip -x`, Xcode 27.0. The app links `libddrc_verify.a` with `-force_load` and `-u _dd_verify`. The IPA is `Payload/App.app` in a `zip -9` archive.

| | Without the core | With the core | Change |
| --- | ---: | ---: | ---: |
| IPA | 6,425 B | 30,019 B | +23,594 B (+23.0 KiB) |
| App binary | 87,104 B | 120,560 B | +33,456 B (16 KiB page alignment) |
| App binary after `gzip -9` | 4,998 B | 28,423 B | +23,425 B |

The core `__text` is about 40 KB. The Swift bridge is in DatadogFlags for both implementations, so it is not in this change.
