# Datadog Flags

## Evaluation telemetry control

Enable the evaluation telemetry control when creating a Flags client:

```swift
Flags.enable()
let client = FlagsClient.create(
    configuration: .init(enableEvaluationTelemetryOptOutParameter: true)
)

client.setEvaluationContext(
    FlagsEvaluationContext(
        targetingKey: "user-123",
        attributes: ["dd_evaluation_telemetry_opt_out": .bool(true)]
    )
)
```

The option defaults to `false`. When enabled and the context is known, only a typed boolean `true` suppresses new evaluation events, evaluation counts, and automatic RUM flag annotations. Missing, false, null, numeric, and string values do not suppress them.

Telemetry suppression does not change flag evaluation, exposure logging, or unrelated telemetry. It does not remove events or annotations recorded before the update.

The attribute remains available in assignment requests, stored context, and exposure attributes. Applications can use it in targeting rules. Changes use the normal assignment refresh and exposure deduplication behavior. A targeting rule can therefore change an assignment when this attribute changes.

The latest requested context controls telemetry suppression immediately, including while an assignment refresh is pending or fails. Before the first context update, cached context controls suppression. When the option is enabled, evaluation telemetry is suppressed while that initial cache read is pending because its policy is not yet known. Reporting resumes if the read finds no opt-out or an explicitly supplied context allows it. The client configuration still determines whether suppression is enabled.

Each client keeps its own configuration and current policy. If a client name already exists, `create` returns that client and keeps its original configuration.

This option controls evaluation telemetry only. Exposure events can still contain subject data. It does not replace the SDK tracking-consent API.


## Response signing (experimental)

Experimental. Response signing is in preview and works only on the Datadog staging endpoint. The API can change or be removed in a minor release, based on customer feedback. The configuration property is `Flags.Configuration.experimentalResponseSigning`.

Staging only; production is not supported yet. Production support comes in a later release.

The SDK does not send `X-stream`. The edge buffers the responses that it signs. Until the edge buffering build is on staging, `required` on staging fails closed and `observe` reports `missing-proof`.

The first public response-signing protocol is v1. The SDK advertises `response-signing-v1`, sends signature version `1`, and verifies the `datadog.feature-flags.precomputed-assignments.v1` transcript. A v1 response carries the leaf in `x-datadog-feature-flags-signing-certificate` and 1 to 3 intermediates in `x-datadog-feature-flags-signing-chain`. The chain header joins standard base64 DER entries with `,` and no spaces. Index 0 issued the leaf, and a pinned root issued the last entry. The SDK rejects a response that has only the earlier `x-datadog-feature-flags-signing-intermediate` header. After the response body, the transcript has `SHA256(leaf)`, one byte with the intermediate count, the SHA-256 digest of each intermediate in header order, and the signed response list (see [Signed header lists](#signed-header-lists)). Earlier POC v1/v2 and draft v3 labels are not supported public versions; public v1 does not accept their proofs. X.509 v3 certificate encoding is unchanged.

Response signing is disabled by default. It is available only for the staging assignment endpoint. `DatadogSite` has no staging case, so set `customFlagsEndpoint` to the staging endpoint. For every other endpoint, `observe` is a no-op: the SDK logs a warning, sends the ordinary request, and does not verify flags. For every other endpoint, `required` fails closed: the SDK logs an error once when Flags is enabled, sends no assignment request, puts the client in its error state, and returns `FlagsError.responseSigningFailed(reason: "unsupported-site")` on every fetch. To use Flags outside staging, remove `required` or use `observe`. Signing protects response integrity; subject authorization remains separate.

```swift
Flags.enable(with: .init(
    customFlagsEndpoint: URL(string: "https://preview.ff-cdn.datad0g.com/precompute-assignments"),
    experimentalResponseSigning: .init(mode: .required)
))
```

The SDK pins one built-in anchor: `CN=Datadog Customer Signing Root CA - staging` (SHA-256 `0e469f3cecc9cd51fd64373879636540512d56e99eecd70361c78b98c47ea934`, key ID `aa5e91e52cdb130d175eed1010a501c0ef45d60d`). It applies only to `https://preview.ff-cdn.datad0g.com` on port 443.
The application's `env` value does not select a root. There is no public API to add roots, and no roots are downloaded. Tests inject their own roots through an internal initializer.
Use required mode for the staging pilot; keep production signing off. Fresh sessions provide observations across rotations without adding polling.

`observe` attempts verification and records a bounded outcome, then accepts otherwise-valid responses when proof is absent, invalid or expired. Authentication, HTTP and JSON errors retain their ordinary failure behavior. Redirects fail the request in observe and required modes. Signing-off requests still follow redirects. If observe mode cannot prepare a signed request, it sends the ordinary request. Observation data uses a separate cache namespace hashed from the effective token, endpoint/query, environment, custom headers, mode and root pins; it never becomes a verified cache entry. The SDK waits for the current core scope before reading that namespace and never promotes client-name-only legacy data. A separately retained verified response remains available for same-context failure fallback until its original expiry.

`required` accepts only a complete, valid public v1 response with a certificate chain under the pinned staging root. It never retries an unsigned request. Verified fallback is memory-only and tied to this feature instance, the request scope and the exact context. At the signed deadline it stays usable as `stale` unless `expireVerifiedFlags` is `true`. No flag data is trusted or written to disk in this mode; evaluation returns defaults after a context change without a fresh response, or after a restart. Proof expiry depends on `expireVerifiedFlags` (see below). Core context messages invalidate the old scope before further reads; reset, scope changes and superseded requests cannot restore old assignments. Stopping the SDK releases a feature-owned lifetime guard, permanently invalidating signing on retained clients and fetchers. Pending responses and later context messages cannot reactivate that instance. Configure the mode when enabling Flags; replace the feature instance through the ordinary SDK lifecycle to change trust configuration.

The staging root remains fixed while responses carry the current leaf and intermediate certificates. The server rotates the leaf daily (previous, current and next leaves, each valid for 120 hours). The SDK never pins or caches a leaf or intermediate; any valid leaf under the root passes. An intermediate can rotate under the same parent without an SDK update. The SDK checks `notBefore <= now < notAfter` and validity nesting for every certificate, including the root. It adds no issuance freshness rule. Routine certificate rotation does not require an SDK update or a record of earlier rotations. Root validity still bounds support for unchanged SDKs. The restricted DER parser enforces the certificate profile and does not fetch issuer certificates, system roots, AIA or OCSP.

Certificate profile:

- The leaf extended key usage must contain the FFE assignment-signing OID and must not contain `anyExtendedKeyUsage`. Other OIDs are allowed.
- The intermediate at index `i` must be a CA with a decoded path length constraint of at least `i`. Its extended key usage is optional. When present, it must contain the FFE OID or `anyExtendedKeyUsage`.
- The root extended key usage is optional. When present, it must contain the FFE OID or `anyExtendedKeyUsage`. A root path length constraint must be at least the number of intermediates.
- The leaf validity, `notAfter - notBefore`, is at most 432300 s (120 hours and 5 minutes), as the edge and the issuance policy check. A longer leaf is `invalid-certificate`. Intermediates keep their own rules.
- The transcript authority is the lowercase host, with IPv6 in brackets. It contains the port only when the port is not the default port of the scheme.

The FFE OID `1.3.6.1.4.1.99999.1.1` is a placeholder. Datadog must assign the production OID before this draft is released.

Signing-enabled requests reject redirects, use a fresh 16-byte nonce and bind the exact emitted URL/query, request body, effective client token, the signed request and response header lists, response bytes and complete public chain. Verification runs before JSON decoding and cache admission, with expiry checked again at admission and evaluation. Response verification is bounded to 2 MiB and request signing to 1 MiB. Responses are buffered application bytes after HTTP decompression; this draft does not add a signed streaming or critical-flags protocol.

At signing cutover, the staging edge can serve unsigned 200 responses until the credential rotator republishes the credential. `observe` accepts such a response unverified and reports a `missing-proof` outcome. `required` rejects it with `FlagsError.responseSigningFailed(reason: "missing-proof")` and does not retry unsigned. Disabling edge signing cannot weaken `required` in an installed SDK. A required client keeps its verified flags in memory only. At the signed expiry, it keeps serving them as `stale`, or returns defaults when `expireVerifiedFlags` is `true`. Restore valid signed delivery to recover. Mobile rotation and application lifecycle validation remain required before rollout beyond staging.

## Response signing v2: RFC 9421 profile (prototype)

PROTOTYPE: v2 is a draft. Nothing in production uses v1 or v2. The profile is `response-signing/v2/PROFILE.md` in ffe-system-test-data.

v2 carries the v1 security properties in the standard format of RFC 9421 HTTP Message Signatures. The public `ResponseSigningConfiguration` initializer uses v2. An internal `protocolVersion` keeps v1 available, so the two protocols can be compared. The chain rules, the time rules, the Keychain high-water mark, the leaf floor, the modes and the reason codes do not change.

Request:

- The SDK sends `Accept-Signature` with label `ffe`, the required component list, a new 16-byte nonce from `SecRandomCopyBytes` (32 lowercase hex digits), `tag="datadog.feature-flags.precomputed-assignments.v2"` and `alg="ecdsa-p256-sha256"`.
- The SDK sends `Content-Digest: sha-256=:<base64>:` over the exact request body bytes. It does not compress the body.
- The profile fixes the required set (rule 1). The verifier rejects a request copy that asks for a different set (`accept-signature`), and it checks the covered list against the profile list.
- The SDK does not send the v1 headers (`x-datadog-feature-flags-signature-version`, `x-datadog-feature-flags-request-nonce`, `x-datadog-feature-flags-signed-headers`) or the `response-signing-v1` capability.

Response verification, in this order. Each step gives one rule code and one reason code:

| Step | Rule codes | Reason code |
| --- | --- | --- |
| 1. The SDK's own request copy | `request-shape`, `accept-signature`, `request-digest`, `request-header-not-ascii`, `combined-semantic-header` | `unsupported-request` |
| 2. Status 200 | `response-status` | `invalid-proof` |
| 3. `Signature-Input`, `Signature` and the proof headers | `signature-input-syntax`, `signature-syntax`, `duplicate-proof` | `invalid-proof` |
| 3. No `ffe` label, or no certificate, chain or digest header | `missing-proof` | `missing-proof` |
| 4. Covered components (rules 1 to 3) | `component-not-allowed`, `component-duplicate`, `required-component-missing`, `request-header-not-covered` | `invalid-proof` |
| 5. Parameters (rule 6) | `parameter-alg`, `parameter-tag`, `parameter-nonce`, `parameter-keyid`, `parameter-created`, `parameter-expires`, `parameter-unknown` | `invalid-proof` |
| 6. Certificate headers | `certificate-base64`, `certificate-size`, `chain-count`, `chain-encoding`, `parameter-keyid` | `invalid-proof` |
| 7. Component values (rule 5) | `covered-component-absent`, `multiple-field-lines`, `combined-response-header`, `header-value-not-ascii` | `invalid-proof` |
| 8. Time (rule 9) | `response-time` | `expired-proof` |
| 9. Chain (rule 8) | v1 chain rules | v1 reason code |
| 9. Chain (rule 8) | a root that issued the chain is outside its validity window (`certificate-time`) | `expired-proof` (v1: `invalid-certificate`) |
| 10. Body (rule 12) | `response-digest-syntax` | `invalid-proof` |
| 10. Body (rule 12) | `response-digest` | `invalid-signature` |
| 11. Signature (rule 11) | `signature-length`, `signature-encoding` | `invalid-proof` |
| 11. Signature (rule 11) | `signature-mismatch` | `invalid-signature` |
| Client state (rule 10) | the v1 leaf floor | `revoked-certificate` |

The rule codes are the `rejection_reason` codes of the shared v2 corpus. The user log adds `Rule: <code>.` to the v1 message. The `flags.response_signing` telemetry event adds a `rule` field, and the event id ends with `:<rule>`. The rule code never carries a header value. The reason codes stay the codes of the table in [Signing errors and reason codes](#signing-errors-and-reason-codes).

Implementation notes:

- `FlagsStructuredFields` is a strict RFC 8941 parser for dictionaries, inner lists, parameters, integers, decimals, strings, tokens, byte sequences and booleans. It rejects RFC 9651 dates and display strings, and non-canonical base64 in a byte sequence. It keeps duplicate keys, so the verifier can reject them.
- The verifier builds the signature base from the SDK's own request copy and from the response. It serializes the parsed `ffe` member of `Signature-Input` again (RFC 8941 section 4.1) for the `@signature-params` line. It never copies the received bytes. `;req=?1` is the same parsed value as `;req`.
- The verifier rejects a second `ffe` member (on the same or another field line), a repeated parameter key, a signature parameter that rule 6 does not name, a parameter on the `Signature` member, and a component parameter other than `req`.
- Each digest header has exactly one `sha-256` member: a 32-byte byte sequence with no parameters.
- `@authority` is the lowercase host, with IPv6 in brackets and without the default port. `@path` keeps the request escaping. `@query` is `?` and the raw query, or `?` alone.
- The signature is raw `r || s`: exactly 64 bytes, `r` and `s` in `[1, n - 1]`. CryptoKit verifies it (`P256.Signing.ECDSASignature(rawRepresentation:)`). A high-S signature is valid.
- `URLRequest` joins repeated request lines with `,`, and `HTTPURLResponse` joins repeated response lines with `, `. So the SDK reads a comma in a covered value as a repeated line, except in `x-dd-feature-flags-capabilities` and in the chain header. A repeated capabilities line is not detectable on iOS. For the corpus cases with repeated field lines (`rule_code_informative`), the SDK reports the same reason code, but it can report another rule code.
- The SDK acts on `dd-flag-selection-ignored` and `x-datadog-feature-flags-minimum-leaf-not-before` only when the signature covers them (rule 4).
- The SDK never logs the signature base. It contains the client token in clear text.

## Proof expiry (`expireVerifiedFlags`)

`ResponseSigningConfiguration.expireVerifiedFlags` (default `false`) controls what `required` mode does at the `expires-at` time of the last verified proof. It has no effect in `observe` or `off` mode.

- `false` (default): the client keeps serving the last verified flags, and its state changes to `stale`. The application decides whether to refetch. A network attacker can block refreshes and keep the flags at their last verified values. The attacker cannot forge values. The guarantee is "verified once", not "fresh".
- `true`: the client state changes to `error`, and evaluations return defaults. This is the strict guarantee.

A new verified response returns the state to `ready` in both settings. With `expireVerifiedFlags: true`, the state changes to `error` from `ready` and from `stale` (for example after a failed refresh). The state changes at the expiry time, and again when the application reads a flag. State listeners get each change.

## Signing errors and reason codes

When `required` rejects a response, or the SDK cannot sign a request, the context completion returns `FlagsError.responseSigningFailed(reason:)`. The reason is one of the codes below. The same codes appear in the user log, once for each code:

`Flag response signing failed (<code>): <what failed>. <fix hint>.`

`required` logs an error. `observe` accepts the response, logs a warning and adds "Flags are not verified."

| Code | What failed | Fix hint |
| --- | --- | --- |
| `unsupported-request` | The SDK cannot sign this request shape. | Use the default flags endpoint and request options. |
| `unavailable-crypto` | The platform crypto API is not available. | Use a supported OS version. |
| `missing-anchor` | No trusted root is configured for this site. | Response signing supports only the staging site in this release. |
| `missing-proof` | The response has no signature headers. | A proxy, CDN or custom endpoint removed the signature headers, or the organization is not enrolled. |
| `invalid-proof` | The signature headers are present but not valid. | A proxy or CDN changed the response headers. |
| `response-too-large` | The body is larger than the signed size limit. | Contact Datadog support. |
| `invalid-certificate` | The certificate chain does not chain to the pinned root, or a chain rule fails. | The response did not come from Datadog, or the network intercepts TLS. Contact Datadog support. |
| `invalid-signature` | The signature does not match the request and response. | The response changed in transit. |
| `expired-proof` | The proof is expired or not yet valid. | Check the device clock. |
| `unsupported-site` | Signing is not available on this Datadog site. | Response signing supports only the staging site in this release. Production is not supported yet. |
| `revoked-certificate` | Draft revocation rule. | See the draft section below. |

### Telemetry

The SDK sends a `flags.response_signing` event through the core telemetry for each signing result. The event id carries `(mode, result, reason)`. The events need RUM: the core telemetry goes through the RUM telemetry, which deduplicates events by id for each session and samples them (see `telemetrySampleRate`). So the counts are sampled, and the SDK sends no events when RUM is not enabled.

- `observe` sends `verified` and `unverified` results.
- `required` sends `unverified` results only.
- `off` sends nothing.

The event has only these fields: `mode` (`observe` or `required`), `result` (`verified` or `unverified`), `reason` (a code from the table, absent when verified), `sdk_version`, and `site` (for example `datad0g.com`, or `custom` for another host). It never carries flag keys or values, headers, tokens, nonces, certificate bytes, serials, URLs or the targeting context.

The verified-flags cache scope does not include the RUM application ID or the RUM session. A RUM start, a RUM stop or an application ID change does not invalidate verified flags or discard an in-flight response. Each response transcript still binds `dd-application-id`.

## Signed header lists

v1 binds two signed lists of header names, so a new bound header needs no transcript change. Only staging used the earlier v1 layout with fixed header slots, and the SDK rejects a proof of that layout.

- Each list is one header value: lowercase HTTP token names in ascending byte order, unique, joined by `,` with no spaces. A list has 1 to 32 names of at most 64 bytes.
- In the transcript, each list is `u8(count)`, then `lp(name) || u8(presence) || lp(value)` for each name. An absent header has presence `0` and an empty value.
- Request list: the SDK sends `x-datadog-feature-flags-signed-headers`. It lists each bound header that it set: `content-type`, `dd-application-id` (when RUM sets it), `x-dd-feature-flags-capabilities` and `x-rkyv`. `x-use-cache` is a staging header, not a bound header: the SDK does not list it, and it is not signed. The list must name `content-type` and `x-dd-feature-flags-capabilities`. It never names `dd-client-token`, `authorization` or a `x-datadog-feature-flags-` header: the token and `authorization` keep their hashed slots. The request list replaces the earlier fixed header slots.
- Headers that are not listed and not bound are not signed, for example `dd-assignment-token`, `dd-service`, `traceparent` and an unlisted `x-use-cache`.
- Response list: the required proof header `x-datadog-feature-flags-signed-response-headers` follows the chain in the transcript. It must name `content-type`, and `dd-flag-selection-ignored` when the request has a flag selection. It must not name a proof header.
- The SDK acts on a listed response header only after verification passes, and it uses the verified value. For a signed request, the SDK reads `DD-Flag-Selection-Ignored` only from the verified list. A response that fails verification in `observe` reports no ignored selection.
- `URLRequest` and `HTTPURLResponse` join repeated header lines with `,`. So the SDK rejects a comma in a listed request value other than the capabilities, and in the `content-type` or `dd-flag-selection-ignored` response value. A repeated line of another listed response header changes the bound value, and the signature fails.

## Minimum leaf not-before revocation (draft wire)

DRAFT: the edge and the shared fixtures do not send this header yet. The name and the transcript rule can change.

- A verified response can carry `x-datadog-feature-flags-minimum-leaf-not-before` (the leaf floor): unix seconds, a decimal integer with no sign and no leading zeros, from 0 to 2^53-1, in one header line.
- When the header is present, the transcript ends with `0x01` and the value as a big-endian `u64`, after the signed response list. When it is absent, the v1 transcript does not change. So a change, an addition or a removal of the header fails the signature.
- The floor applies to the leaf only. The SDK never compares it with an intermediate.
- The SDK accepts the value only from a fully verified response. It ignores a value that is greater than the `notBefore` of the leaf in the same response, because a response must never revoke its own leaf. It reports `minimum-not-before-ignored`. It also ignores a value that is lower than the stored value.
- The SDK stores the highest value for each trust anchor (key: SHA-256 of the root DER) in the Keychain, so it survives a restart, a reinstall and a cleanup of `Library/Caches`. See [Clock floor](#clock-floor) for the storage and the migration. This and the high-water mark are the only data that `required` mode persists. They hold no flag data.
- On each verification, the SDK rejects a leaf with a `notBefore` lower than the stored value, with the reason `revoked-certificate`. `required` fails closed. `observe` accepts the response and reports the reason. Both modes store new values.
- `required` waits for the first read of the stored value, so it never skips the floor. `observe` waits up to 0.5 s, and if the read is not done, that verification uses no stored value.
- A new leaf under older intermediates is accepted. The floor cannot revoke an intermediate.

## Clock floor

The device owner can set the device clock. So the verifier never uses a time before `effectiveNow` = `max(now, build floor, high-water mark)`:

- The build floor is a Unix time compiled into the SDK release (`FlagsResponseVerifier.buildFloor`, now `1795564800`, 2026-11-25T00:00:00Z). A leaf that expired before the release never verifies again. Each release sets it to the release date or shortly before it.
- The high-water mark is the highest `issued-at` of a fully verified response, for each trust anchor. The SDK updates it only after every check passes, including the leaf floor. One response moves it to at most `min(issued_at, now + 30)`, so a leaked key cannot move it far into the future. It never goes down.
- Every time check of the proof and the chain uses `effectiveNow`. A proof or a certificate that is expired at `effectiveNow` gives `expired-proof`, as before. The 30 s backward step allowance applies to the device clock only.
- At each verification, the SDK records the proof `issued-at` and a monotonic time (`CLOCK_MONOTONIC`, which also counts sleep). For the expiry of that proof and for `stale`, it uses `max(effectiveNow, issued_at + monotonic time since)`. So a clock change during the process does not extend a proof.

The leaf floor and the high-water mark are Keychain generic password items: service `com.datadoghq.flags.response-signing`, account `<kind>-<anchor>`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`. The kinds are `minimum-leaf-not-before` and `issued-at-high-water-mark`. Earlier versions kept the leaf floor in `Library/Caches`, which the OS can delete. On the first read of a key, the SDK copies a value from that file to the Keychain, then deletes the file. When a Keychain call fails, the SDK keeps the value in memory for the process and accepts the response.

Tests verify the shared fixtures at their own clock, which is before the build floor. The test-only configuration initializer turns the floor off unless a test sets it.

## Validation and shared fixtures

The v2 corpus is the `response-signing-v2` source (`response-signing/v2/`), fetched into `DatadogFlags/Fixtures/response-signing-v2`. `FlagsResponseSigningV2CorpusTests` checks the manifest checksum and counts, and verifies all 193 response cases. For each accepted case, it compares the exact signature base and the verified act-on headers. For each rejected case, it compares the reason code, and the rule code when the case does not mark it informative. For the cases with repeated field lines (`rule_code_informative`), the test compares the reason code only. For `repeated-capabilities-request-lines` (`platform_dependent`), it checks only that the SDK rejects the response.

`ci/feature-flags-precomputed-fixtures.json` pins two signing sources from ffe-system-test-data, in the same pipeline as the precomputed corpus. `make feature-flags-fixtures-pull` fetches them into git-ignored folders outside every SwiftPM target:

- `response-signing-v1` (`response-signing/v1/`) into `DatadogFlags/Fixtures/response-signing-v1`;
- `response-signing-chain` (`response-signing/chain/`) into `DatadogFlags/Fixtures/response-signing-chain`.

Each folder has a `SOURCE.json` with the commit and the file checksums.
The native test reads every suite in the upstream manifest, checks counts and checksums,
and verifies acceptance decisions and exact transcripts. The current snapshot has 164 response
vectors across wire, nested DER, subject DER, certificate-rule, extension-profile, and expiry suites.
For each accepted case, the test also asserts the verified values of the signed response list (`verified_response_headers`).
A case can supply its own `anchor_der_base64`, which replaces the file anchor for that case.
For each rejected case, the test asserts the shared `sdk_reason` code. `rejection_reason` is a fixture code, not a native error. The chain tests use `now` from `chain/manifest.json`.
Server-only signing cases are excluded.
The chain folder holds test-CA-issued chains, the OpenSSL root variants and `staging-us1-dc-intermediate.pem`.

The weekly `Feature flags precomputed fixtures` workflow proposes the latest upstream commit for each source. Refresh or verify all sources locally:

```shell
python3 ci/sync-feature-flags-precomputed-fixtures.py
python3 ci/sync-feature-flags-precomputed-fixtures.py --verify
python3 ci/sync-feature-flags-precomputed-fixtures.py --update --ref <full-upstream-sha>
```

The implementation profile is SHA-256 `a32c6919d1f730b076994f89317ef441fa4c4b4556c093edf0216632a882f783`, with applicability profile `response-signing-public-v1`.


## Subject authorization for assignment downloads

Subject authorization prevents the SDK from returning retained assignments for one subject while the app requests assignments for another subject. If your environment requires subject authorization, obtain a JWT for the subject from your backend and include it in the complete evaluation context update:

```swift
client.setEvaluationContext(
    FlagsEvaluationContext(
        targetingKey: "user-123",
        attributes: [
            "country": .string("US"),
            "dd_assignment_token": .string(jwtFromYourBackend)
        ]
    )
)
```

Your backend signs the token for the requested subject and environment. Keep the private key on your backend. Before the token expires, call `setEvaluationContext` again with the complete context and a new token. Changing only the token still triggers an assignment download. To remove the token, omit `dd_assignment_token` or set it to an empty string. The SDK does not restore an earlier token.

The SDK treats the JWT as opaque and sends it only in the `DD-Assignment-Token` request header. The assignment endpoint validates its signature, expiration, and other claims. The SDK removes `dd_assignment_token` from targeting attributes, disk snapshots, evaluation and exposure telemetry, RUM annotations, and SDK diagnostics. A custom flags header with the reserved name, in any letter case, is ignored so that the evaluation context remains the only credential source.

A usable token is a nonempty string containing only printable ASCII characters without whitespace (`0x21...0x7e`). Missing, `null`, empty, and unusable values send no header and do not establish a subject boundary by themselves. An unusable value produces a fixed warning that does not contain the supplied value. The assignment request still proceeds so that the endpoint can decide whether authorization is required.

A usable token creates a subject boundary as soon as the context update begins:

- Retained assignments for a different targeting key are unavailable while the download is in progress and after it fails. Evaluation returns the application default with `.general`.
- Retained assignments for the same targeting key remain eligible as a fallback. After a failed refresh, the client becomes stale and the assignments retain their original downloaded context for evaluation and telemetry.
- Experimentation opt-out modes continue to require their stricter full-context and policy match.

The same boundary is established when the endpoint returns HTTP 401 with a JSON:API `errors` entry whose `code` is exactly `ASSIGNMENT_AUTHORIZATION_FAILED`, even if no token was sent. Without eligible assignments, evaluations return the application default with `.general`. Removing the token or retrying does not restore another subject's retained assignments while this failure remains unresolved.

A successful download or eligible same-subject stale fallback recovers the client and ends this boundary, matching the browser provider. Without a usable token or an `ASSIGNMENT_AUTHORIZATION_FAILED` rejection, the SDK does not establish a boundary, and evaluation follows the ordinary iOS behavior. With experimentation opt-out disabled, previous assignments may remain available while a later download is pending; if the download fails, only an exact-context fallback is eligible. Applications using subject authorization should include the appropriate token in each complete context update that requires it. Overlapping requests still cannot install superseded authorization results after recovery.

Customer proxies must forward `DD-Assignment-Token`. Assignment requests follow HTTP redirects. Configure `customFlagsEndpoint` with its final HTTPS URL to avoid forwarding `DD-Assignment-Token` to a redirect destination. The SDK does not automatically refresh tokens, retry context updates, or verify signed assignment response payloads.

## Per-subject experimentation opt-out

Select an opt-out mode in `FlagsClient.Configuration` when creating the client. The default is disabled.
The application owns the subject's preference and timestamp.

```swift
import DatadogFlags

// Initialize Datadog and enable Flags before creating the client.
let client = FlagsClient.create(configuration: .init(experimentationOptOutMode: .immediate))

// Omit this attribute when the subject can participate in experimentation.
let context = FlagsEvaluationContext(
    targetingKey: "subject-123",
    attributes: [
        "dd_experimentation_opt_out_at": .string("2026-10-21T12:00:00Z")
    ]
)
client.setEvaluationContext(context) { result in
    switch result {
    case .success:
        let enabled = client.getBooleanValue(key: "new-route-planner", defaultValue: false)
        // Use the assigned ordinary feature value.
    case .failure:
        // Evaluations use the application's defaults when no valid assignments exist.
        break
    }
}
```

| Mode | Behavior when the subject has an opt-out timestamp |
| --- | --- |
| `.disabled` | Ignore the timestamp. |
| `.immediate` | Skip all experiment allocations, including experiments already in progress. |
| `.futureExperimentsOnly` | Skip experiment allocations activated at or after the timestamp, or with an unknown activation time. |

Both enabled modes use the same customer-owned timestamp, in the supported RFC3339 subset below.
In `.immediate` mode, any valid timestamp excludes the subject now, including a future timestamp.
In `.futureExperimentsOnly` mode, a future timestamp keeps allocations activated before that timestamp available.
Supply the actual opt-out time to exclude allocations activated from that time onward.
Use a full `YYYY-MM-DDTHH:mm:ss` date and time, followed by `Z` or a numeric `+HH:mm` or `-HH:mm` offset.
`T` and `Z` may be lowercase. An optional decimal fraction is preserved to nanosecond precision;
additional digits are truncated without rounding. Dates use the proleptic Gregorian calendar,
including year `0000`; both the written date and normalized UTC instant must have years `0000`–`9999`.
Whitespace, leap seconds, named timezones, and invalid calendar fields are rejected.
Acknowledgement timestamps follow the same format and compare the normalized instant.
The Precompute service continues through remaining allocations. If none match, evaluation returns the application's default value.
Future-experiments-only mode leaves older allocations available. It does not prove prior enrollment or preserve a previous assignment.

Malformed strings, nulls, and non-string values return `invalidContext` without making a request.
The SDK does not guess the subject's preference. Disabled mode ignores the attribute.

The Precompute service must acknowledge experimentation opt-out before the client accepts its assignments.
Future mode requires the same mode and cutoff instant, compared at nanosecond precision.
When no opt-out applies, the client rejects responses containing an opt-out mode or cutoff, or a true opt-out acknowledgement.
An unsupported service cannot silently return experimental assignments. The SDK uses only cached assignments
that match the current context and opt-out policy. Otherwise it returns application defaults.
A missing acknowledgement reports `invalidResponse` through the context completion and sets the client to `error` when no matching cache exists.
A later `setEvaluationContext` call can fetch assignments again.

With either enabled mode, context isolation also applies when the timestamp attribute is absent.
Before the first context update, evaluations return defaults with `providerNotReady`. During a valid context update or after a fetch failure,
evaluations without readable assignments return `general` when a subject-authorization boundary is active and `providerNotReady` otherwise.
A malformed timestamp returns `invalidContext`. Disabled mode keeps previous assignments available while a refresh is pending.
An invalid context does not overwrite or delete the last successful disk snapshot.
Snapshots with an opt-out policy use cache version 3, or version 4 when they also need original numeric tokens. Older SDKs that support only versions 1 or 2 cannot restore them.
The current SDK still reads unfiltered snapshots in versions 1 and 2. Filtered snapshots from earlier development builds using those versions are rejected.

Experimentation opt-out does not disable evaluation telemetry or RUM flag annotations.
With either enabled mode, pending, failed, and invalid contexts retain the requested subject identity in evaluation telemetry.
The independent [`enableEvaluationTelemetryOptOutParameter`](#evaluation-telemetry-control) option can suppress that telemetry without changing assignments or exposures. Excluded experiment allocations do not produce exposures.
Older allocations retained by future mode still produce their normal exposures. No withdrawal event is added.
Immediate withdrawal can change an enrolled subject's experience. Account for that change in experiment analysis.

Client configuration is fixed for each client name. Creating a client with an existing name returns the existing client, which keeps its original configuration.

## Shared precomputed response tests

The Flags module uses the JSON contract from [ffe-system-test-data](https://github.com/DataDog/ffe-system-test-data/tree/main/precomputed-assignments).
This keeps response behavior consistent across mobile SDKs. The snapshot is test data only.
It adds no runtime dependency and requires no Git submodule.

`ci/feature-flags-precomputed-fixtures.json` lists the fixture sources. Each source has its own upstream path prefix, destination folder, commit pin and file map, so later fixture sets reuse the same pipeline. The `precomputed-assignments` source pins an upstream commit. Tests read the snapshot from the git-ignored `DatadogFlags/Fixtures/precomputed` folder, outside every SwiftPM target, so fixtures never reach a customer checkout. `SOURCE.json` records the source commit, the source prefix and file map, and the file digests. If the prefix or file map changes, the next run imports the source again.
The runner discovers all nested JSON cases.
Adding a case requires an upstream fixture change and a pin update. It requires no runner or filename-list change.
Missing or empty fixtures fail the suite. Shared `_include` and `_skip` fields describe API applicability.
Do not add local exclusions to hide failures.

Diagnostic snapshots and native bridge exports omit numeric assignments with no representable Integer or Double value.
Native typed getters still report `TYPE_MISMATCH` for these assignments. Valid zero values remain present.
Caches that require original numeric metadata use version 4. Older readers ignore these caches and must refetch assignments;
getters use application defaults until assignments become available. Other caches keep their existing versions.

Numeric behavior follows the [shared numeric contract](https://github.com/DataDog/ffe-system-test-data/blob/main/precomputed-assignments/README.md#mobile-conformance-and-numeric-types).
The native context API requires a string targeting key. Fixtures with `targetingKey: null` must declare this platform in `_skip` upstream; the runner reports an actionable fixture error if an applicable case violates that requirement.

Upstream CI requires a generated obfuscated companion for each applicable plain fixture. It rejects missing, stale, or orphaned companions. Edit the plain case upstream and regenerate; do not maintain two sets of expectations. Dedicated malformed-encoding cases and fixed digest vectors remain separate.

Cases cover values, defaults, errors, reasons, variants, emission gates, duplicate evaluations, and numeric boundaries.
Obfuscation cases cover fixed digests, salts, Unicode, whitespace, malformed metadata, and plaintext event identity.
The suite tests network decoding, serialized state, and required signature verification of the same raw responses. It checks real exposure and evaluation records. UTF-8 flag identity remains distinct during deduplication.

Run from the repository root:

```sh
make feature-flags-fixtures-pull
xcodebuild -workspace Datadog.xcworkspace -scheme DatadogFlags -destination '<installed simulator>' -only-testing:DatadogFlagsTests/CanonicalPrecomputedTests test
```

`make feature-flags-fixtures-pull` fetches the pinned commit of each source and records file digests in its `SOURCE.json`. When a local snapshot already matches its pin, it only verifies, without networking. `make test` runs it first for the `DatadogFlags` and `UnitTests-*` schemes, whose test plans include `DatadogFlagsTests`. The fetch has a time limit and retries 3 times.

Move the pins to a reviewed upstream commit. A source keeps its pin when the new commit changes none of its files:

```sh
python3 ci/sync-feature-flags-precomputed-fixtures.py --update --ref <full-upstream-sha>
```

The importer copies committed bytes, regenerates the index, and removes deleted cases.
It preserves Unity asset GUIDs where applicable. Do not edit fetched JSON or its checksums.
Use `--update --source <local-checkout> --ref <commit>` to test an upstream fixture branch before publication.
`--verify` checks that the local snapshot matches the pin without networking.

The weekly `Feature flags precomputed fixtures` workflow opens a draft update PR that proposes the latest ffe-system-test-data `main` commit.
It uses a short-lived token restricted to the default branch and this workflow.
It waits when an update PR is already open. Normal SDK CI must pass before merge.
If PR creation fails, the workflow retains the signed update branch for inspection and recovery.
Merge the upstream fixture contract before merging its consumer PRs.
The update workflow never merges or publishes an SDK release.

## Evaluation telemetry privacy

Evaluation telemetry is protected by default. Each event sends the targeting key as `sha256_` followed by the lowercase hex SHA-256 of its UTF-8 bytes, and omits the evaluation context. An empty targeting key is sent as an empty string. Evaluations made before any context is set have no targeting key. A targeting key that is not valid UTF-16 is omitted, and the evaluation is still counted.

The raw targeting key and the evaluation context are sent only when the flags configuration for the evaluated context enables full evaluation data. The SDK keeps that setting with the configuration it applies to, including when the configuration is restored from disk. A refresh changes later evaluations only. Events that are waiting to be sent keep the setting that applied when the flag was evaluated.

Evaluation errors are reported only as `PROVIDER_NOT_READY`, `PROVIDER_FATAL`, `FLAG_NOT_FOUND`, `PARSE_ERROR`, `TYPE_MISMATCH`, `TARGETING_KEY_MISSING`, `INVALID_CONTEXT`, or `GENERAL`. Any other error is reported as `GENERAL`.

These rules apply to evaluation telemetry only. They do not change assignment requests, targeting, or exposure events. The [evaluation telemetry control](#evaluation-telemetry-control) still suppresses evaluation telemetry for opted-out subjects.

## Usage attribution

Flag requests send the SDK's `service` in the `dd-service` header, so Usage Attribution can split Feature Flags usage by `service`. It is the same service RUM reports: the one set in `Datadog.Configuration`, or else the bundle identifier (or `ios` without one).
