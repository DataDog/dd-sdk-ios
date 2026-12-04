# Remote Config detached-signature fixtures

These fixtures test verifiers of the Remote Config (RC) detached-signature
contract. This is the contract of
[libdd-rc](https://github.com/DataDog/libdd-rc) `rc-x509-trust`
(`TrustStore::verify`). It is different from the header-based v1 protocol in
`../v1/`. These files are test data only. Never trust these keys or
certificates outside tests.

The private keys in `keys/` are public synthetic test keys. Signers use them to
make test signatures.

## Layout

| Path | Content |
| --- | --- |
| `certs/` | Test PKI in DER and PEM. `root.der` is the only trusted root. |
| `keys/` | Test private keys (PKCS #8 PEM). |
| `payloads/` | Signed payloads. `ffe_precomputed.json` is an FFE precomputed-assignments response with lower-case `variationType` values. `ffe_precomputed_tampered.json` changes one value and is still valid JSON. |
| `vectors.json` | 20 cases with the expected result and the libdd-rc error kind. |

`ci/rc-detached-vectors/` holds the generator (`pki-gen`) and the checker
(`vector-check`). The checker runs every case through the real libdd-rc
verifier at commit `15f78ce43f64ec0cd1e7582cdd3c29c0d8eaddfb`.

```bash
cargo run --manifest-path ci/rc-detached-vectors/Cargo.toml --bin vector-check -- response-signing/rc-detached
```

`pki-gen` reuses the keys in `keys/`, so the SKIs and `cert_id` values stay the same.
The certificates and signatures change on each run, so consumers update their pin.
Consumers pin an exact commit of this repository.

## Verification contract

Inputs:
- The trusted roots (`trusted_roots`).
- A set of untrusted certificates (`certs`).
- The endpoint hostname (`endpoint_hostname`), for example `config.datadoghq.com`.
- The payload bytes.
- A detached signature envelope:
  `rc.x509.signature.v1.DetachedSignature { bytes cert_id = 1; bytes signature = 2; }`.

Rules:
1. Find the leaf certificate whose Subject Key Identifier is equal to `cert_id`.
   If there is none, reject (`MissingLeafCert`).
2. Build the chain from the leaf to a trusted root. Follow AKI to SKI. If a link
   is missing, reject (`ChainBuild`).
3. Verify the chain with the RFC 5280 rules: signatures, name chaining,
   `CA:TRUE` on issuers, no `CA:TRUE` on the leaf, `pathLenConstraint`,
   validity windows at the verification time, and name constraints.
4. If the leaf has an EKU extension, it must include `codeSigning`
   (`1.3.6.1.5.5.7.3.3`). A leaf with no EKU extension is accepted.
5. The leaf must have a DNS SAN equal to `endpoint_hostname`. This is the DC pin.
6. Verify the signature over the payload bytes with the leaf key. The algorithm
   is ECDSA P-256 with SHA-256. The signature is ASN.1 DER.

Revocation: libdd-rc passes no CRL. A certificate is revoked when the client
certificate cache removes it. The vectors do not test CRLs.

Clock: verifiers must take the clock as an input. Use `verification_time_unix`
(2026-12-01T00:00:00Z) for the vectors.

## Vector format

Paths in `vectors.json` are relative to this folder. Each case has:
- `certs`: untrusted DER files.
- `envelope`: `cert_id_hex`, `signature_b64` and `detached_signature_proto_b64`.
- `expected`: `accept` or `reject`.
- `libdd_rc_error`: the libdd-rc error kind. Other verifiers can use their own
  error names, but each test must map its error to `libdd_rc_error`.
