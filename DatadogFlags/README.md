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

## Evaluating flags without tracking

Create a separate client with tracking turned off to read a flag without recording it, for example to choose notification content when the notification is sent. Record the exposure later by evaluating the flag through a client that tracks it:

```swift
// In an async throwing context.
Flags.enable()
let peekClient = FlagsClient.create(
    configuration: .init(trackExposures: false, trackEvaluations: false),
    name: "peek"
)
let client = FlagsClient.create()

// Give both clients the same context, and wait for each fetch before reading flags.
let context = FlagsEvaluationContext(targetingKey: "user-123")
try await peekClient.setEvaluationContext(context)
try await client.setEvaluationContext(context)

let variant = peekClient.getStringValue(key: "notification-copy", defaultValue: "control")

// Later, when the user opens the notification:
_ = client.getStringValue(key: "notification-copy", defaultValue: "control")
```

- `trackExposures: false`: the client's evaluations are not exposures. It sends no exposure events, gives the OpenFeature provider's `ExposureHook` no exposure, and records nothing in its exposure cache, so a later evaluation of the same flag and subject through another client still counts as a new exposure, if the allocation logs exposures.
- `trackEvaluations: false`: the client sends no evaluation events and adds no feature flag evaluations to RUM.

Both default to `true` and can only narrow the SDK-wide `Flags.Configuration` settings `trackExposures`, `trackEvaluations` and `rumIntegrationEnabled`; they never re-enable tracking turned off there. Flag values and assignments are unchanged. Each client fetches its own assignments, so give both clients the same evaluation context. The second client makes one more request, and its variant can differ if the flag changes between the two fetches. If a client name already exists, `create` returns that client and keeps its original configuration.

## Flag age limits

Two optional limits control how long a client serves flags without a fresh response. Both are in seconds (`TimeInterval`), and both count from the start of the request that fetched the flags:

- `staleAfter`: past this age, the client still serves the flags. Evaluations return the flag value and variant with reason `STALE`, and the state changes from `.ready` to `.stale`.
- `expireAfter`: past this age, the client stops serving the flags. Evaluations return the defaults. This protects against a freeze attack: an attacker who blocks or drops fresh flag responses cannot make the client use old flags without limit.

```swift
Flags.enable(with: Flags.Configuration(
    staleAfter: 60 * 60,         // 1 hour: serve with reason STALE
    expireAfter: 24 * 60 * 60    // 24 hours: serve defaults
))
```

`staleAfter` rules:

- The default is `nil`: no limit. `.infinity` is also no limit. A negative value or NaN is 0: every served value has reason `STALE`.
- `STALE` replaces the server reason and `CACHED`. The evaluation has no error. The SDK still records exposures and evaluations for these values.
- Only a `.ready` client changes to `.stale` because of the age. The OpenFeature provider then sends one stale event. A client that is already `.stale` after a failed refresh stays `.stale`, and its served values get reason `STALE`.
- While a context update is in progress, the state stays `.reconciling`. Evaluations of the served flags can still return reason `STALE`.
- If a response arrives when its request is already past `staleAfter` but not past `expireAfter`, the client serves and caches it. The state is `.stale`, and the context update succeeds.
- A new response that is younger than `staleAfter` returns the client to `.ready`.
- Cached flags past `staleAfter` load with reason `STALE`. Before the first `setEvaluationContext` call, the state stays `.notReady`.
- The SDK logs a debug message once each time the flags reach `staleAfter`.
- If `staleAfter` is not less than `expireAfter`, the SDK logs a warning at configuration, and the flags expire without a stale period.
- The same clock rules as for `expireAfter` apply: a timer on the monotonic clock, a check on each evaluation, and the stored request time for cached flags.

`expireAfter` rules:

- The unit is seconds (`TimeInterval`). The default is `nil`: no limit. `.infinity` is also no limit. A negative value or NaN is 0, and the client serves no flags.
- The client fetches flags only when the app calls `setEvaluationContext`. Past the limit, every flag returns its default until the app calls `setEvaluationContext` again and the fetch succeeds. Call it more often than the limit, for example when the app comes to the foreground.
- The age counts from the start of the request that fetched the flags.
- For flags fetched in this process, a timer on the monotonic clock retires them. A step back of the device clock cannot extend their age. When the device clock changes, the client sets the timer again from the monotonic clock.
- A step forward of the device clock can retire flags early, at the next evaluation.
- For flags loaded from the local cache, the age uses the stored request time on the device clock. The client keeps only the rest of the limit. A stored time after now (a device clock set back) counts as age 0. Cached flags with no stored time, or with a stored time that does not decode, do not load.
- A step back of the device clock before a restart can extend the age of cached flags by the size of the step. This occurs again at each launch until a fetch succeeds. The client accepts this risk.
- The limit applies to every fetch path: fresh flags, failed-refresh fallback, and flags loaded at startup. After a context change, the client never serves the cached flags of the new context when they are over the limit.
- When the age reaches the limit, the client state becomes `.error`, evaluations return the application defaults, and the SDK logs a warning. The `dd_evaluation_telemetry_opt_out` decision of the retired flags stays until the app requests a context. A failed refresh does not bring the old flags back. A new successful response returns the state to `.ready` and starts a new limit.
- Past the limit, each evaluation returns the default value with reason `ERROR` and `FlagEvaluationError.general`, also while a refresh is in flight. Before the first `setEvaluationContext` call, the error is `FlagEvaluationError.providerNotReady`. A cache that was already over the limit at launch was never served, so it reports `FlagEvaluationError.general` only for its own context.
- Before the first `setEvaluationContext` call, the state stays `.notReady`. The client serves no flags that are over the limit.
- A context update completes with `FlagsError.flagsExpired` when its response is already over the limit (for example, with a limit of 0), or when it fails after the limit retired the flags of the same context. A failure for another context reports its own error. A `FlagsError.assignmentAuthorizationFailed` failure keeps its own error, so the app can renew its token.
- A response over the limit is not stored. The previously stored flags stay on disk, and the client does not serve them until a new response arrives. This also applies to stored flags with a stored time after now, and to a startup cache read that finishes after the response.
- State listeners, and the OpenFeature provider events that they drive, can see `.error` more than once while the flags are over the limit. For example, each failed refresh moves the state from `.reconciling` back to `.error`. The `.error` provider event has no error code.

## Response signing (experimental)

Experimental. The API can change or be removed in a minor release, based on customer feedback. The configuration property is `Flags.Configuration.experimentalResponseSigning`.

The response-signing protocol is v1. It is the FFE profile of RFC 9421 HTTP Message Signatures. The profile is `PROFILE.md` in ffe-system-test-data. A response carries the leaf in `x-datadog-feature-flags-signing-certificate` and 1 to 6 intermediates in `x-datadog-feature-flags-signing-chain`. The chain header joins standard base64 DER entries with `,` and no spaces. The order of the entries does not matter (see the certificate profile below). X.509 v3 certificate encoding is unchanged.

Response signing is disabled by default. It works on the Datadog flags endpoints of each site: `https://compute.ff-cdn.<site>` and the legacy host `https://preview.ff-cdn.<site>`. The `compute` host is the default endpoint when `customFlagsEndpoint` is not set, so no endpoint setting is necessary:

```swift
Flags.enable(with: .init(
    experimentalResponseSigning: .init(mode: .required)
))
```

For staging, set `customFlagsEndpoint` to `https://compute.ff-cdn.datad0g.com/precompute-assignments`, because `DatadogSite` has no staging case.

A custom or proxy endpoint has no built-in root. For such an endpoint, `observe` is a no-op: the SDK logs a warning, sends the ordinary request, and does not verify flags. `required` fails closed: the SDK logs an error when Flags is enabled, and each fetcher logs the `unsupported-site` error the first time it reports that code. It sends no assignment request, puts the client in its error state, and returns `FlagsError.responseSigningFailed(reason: .unsupportedSite)` on every fetch. Signing protects response integrity; subject authorization remains separate.

The SDK pins one built-in anchor: `CN=Attestation Root R1, O=Datadog Inc., OU=Remote Config` (SHA-256 `dd6943ca4f8395eb7ea2cccae04cab3274db9b4b5808d66ad89665ea2a04c681`, key ID `45165290ae19fe0ccb95f015e2921362d1bc26e6`, valid until 2046-05-21). It applies to the `compute` and `preview` endpoints of these sites, on port 443 only, the same as the browser SDK: `datad0g.com` (staging), `datadoghq.com`, `us3.datadoghq.com`, `us5.datadoghq.com`, `datadoghq.eu`, `ap1.datadoghq.com`, `ap2.datadoghq.com` and `uk1.datadoghq.com`.
One table (`FlagsSigningChainVerifier.environments`) maps each signing endpoint to its built-in roots and its site. An environment can have more than one root, so a new root can be added before the old root is removed.
The application's `env` value does not select a root. There is no public API to add roots, and no roots are downloaded. Tests inject their own roots through an internal initializer.

`required` mode has no disk cache. With the default `initializationTimeout` (5 s), a slow first signed response can make the first context update time out, and its completion receives `.initializationTimedOut`. If that request is still current and no assignments are available, the client enters `.error`. The fetch continues, and evaluations return defaults until the SDK accepts a signed response. If you use `required` mode, raise `initializationTimeout` above the time that your first signed response can take.

`observe` attempts verification and records a bounded outcome, then accepts otherwise-valid responses when proof is absent, invalid or expired. Authentication, HTTP and JSON errors retain their ordinary failure behavior. Redirects fail the request in observe and required modes. Signing-off requests still follow redirects. If observe mode cannot prepare a signed request, it sends the ordinary request. Observation data uses a separate cache namespace hashed from the effective token, endpoint/query, environment, custom headers, mode and root pins; it never becomes a verified cache entry. The SDK waits for the current core scope before reading that namespace and never promotes client-name-only legacy data. A separately retained verified response remains available for same-context failure fallback until its original expiry.

`required` accepts only a complete, valid response with a certificate chain under the pinned root. It never retries an unsigned request. Verified fallback is memory-only and tied to this feature instance, the request scope and the exact context. At the signed deadline the client state changes to `error`, and evaluations return defaults (see [Proof expiry](#proof-expiry)). No flag data is trusted or written to disk in this mode; evaluation returns defaults after a context change without a fresh response, or after a restart. Core context messages invalidate the old scope before further reads; reset, scope changes and superseded requests cannot restore old assignments. Stopping the SDK releases a feature-owned lifetime guard, permanently invalidating signing on retained clients and fetchers. Pending responses and later context messages cannot reactivate that instance. Configure the mode when enabling Flags; replace the feature instance through the ordinary SDK lifecycle to change trust configuration.

The root remains fixed while responses carry the current leaf and intermediate certificates. The SDK never pins or caches a leaf or intermediate; any valid leaf under the root passes. An intermediate can rotate under the same parent without an SDK update. The SDK checks `notBefore <= now <= notAfter` for the leaf and each intermediate. As in libdd-rc, it does not check that the validity periods nest, and it does not read the validity of the root. It adds no issuance freshness rule. Routine certificate rotation does not require an SDK update or a record of earlier rotations. Root validity still bounds support for unchanged SDKs. The restricted DER parser enforces the certificate profile and does not fetch issuer certificates, system roots, AIA or OCSP.

The certificate profile is the RC certificate profile. libdd-rc decides every chain verdict, and the SDK follows it. The full text is in [`PROFILE.md`](https://github.com/DataDog/ffe-system-test-data/blob/4d8f2153aa83fe380380cbc393c0181692bda9e2/response-signing/v1/PROFILE.md), "Chain and certificate rules". The main points:
- The SDK builds the path as libdd-rc does. It keeps each sent certificate under its SKI (a later one replaces an earlier one with the same SKI). From the leaf, it follows each AKI to the certificate with that SKI, until an AKI is the SKI of the pinned root. So the order does not matter. The path has at most 6 intermediates. A byte-identical copy of the leaf is ignored.
- libdd-rc reads every sent certificate before it builds the path, and one read failure rejects the chain. So a certificate that is not on the path must also pass that read: strict DER of the structure, each extension at most once, a keyUsage BIT STRING, a GeneralizedTime notAfter of at most 9999-12-30T22:00:00Z and a serial of 1 to 20 octets. It must also have an SKI and an AKI keyIdentifier (`key-identifier`).
- The leaf EKU is optional. When present, it contains codeSigning (webpki `required_if_present(codeSigning)`). Other OIDs are allowed. The earlier FFE OID `1.3.6.1.4.1.99999.1.1` alone or `anyExtendedKeyUsage` alone is a reject. An intermediate EKU follows the same rule.
- libdd-rc does not check the keyUsage of the leaf or of an intermediate, or the basicConstraints and the EKU of the root.
- Every certificate, the root included, has an SKI and an AKI keyIdentifier of 16 to 64 bytes. The SDK reads only the `[0]` keyIdentifier at the start of the AKI, as libdd-rc does, and ignores what follows it. Each AKI equals the SKI of its issuer. No other certificate of the chain has the SKI of the leaf.
- An intermediate has basicConstraints with cA TRUE, critical or not. Its pathLenConstraint is optional. When present, it is 0 to 255, and at least the number of intermediates below it. The leaf basicConstraints is optional. When present, it has cA FALSE and a pathLenConstraint of at most 255. As in webpki, an encoded cA FALSE and an encoded critical FALSE are accepted.
- A dNSName has the webpki syntax: at most 253 ASCII bytes, labels of 1 to 63 letters, digits, hyphens and `_`, with no hyphen first or last. A leaf SAN entry can start with a `*` label. A nameConstraints subtree can be empty or start with a dot.
- The leaf has a SAN. Its other name types are allowed and not read. One dNSName entry equals `ff-cdn.` + the configured site, for example `ff-cdn.datad0g.com` (`leaf-site-host`). The SDK uses the site of the endpoint table, not the request host. libdd-rc does not read the SAN of an intermediate or of the root. The SDK skips a malformed leaf dNSName entry, except when an issuer has a dNSName subtree (`leaf-san`).
- The nameConstraints of each intermediate and of the root apply, critical or not, with permitted and excluded dNSName subtrees (`name-constraints-permitted`). Other subtree types do not constrain a DNS name. The nameConstraints of the leaf does not apply.
- A policyMappings, policyConstraints or inhibitAnyPolicy extension is a reject only when it is critical (`unsupported-constraint`). The SDK does not apply this rule or the critical-extension rule to the root.
- DER is strict for each certificate. Every UTCTime is `YYMMDDHHMMSSZ`, every GeneralizedTime is `YYYYMMDDHHMMSSZ`, and a time before 1970 is a reject. libdd-rc does not read the time form inside an extension value or in the root, so the SDK does not check it there. The SDK does not read the value of an extension that libdd-rc does not read, and it checks only the outer SEQUENCE of a cRLDistributionPoints. A SET OF can be in any order. Inside a SAN entry or a nameConstraints base, an INTEGER can have a redundant leading octet. A serial has 1 to 20 content octets. A serial of 0, a negative serial and a serial with a redundant leading octet are accepted, as in libdd-rc.
- The leaf lifetime is at most 10368300 s (120 days and 5 minutes). This rule, P-256 with SHA-256 only and the proof size limits are SDK rules that libdd-rc does not have.

These five rule codes have the reason `invalid-certificate`. The other chain rules report the reason only.

Signing-enabled requests reject redirects, use a fresh 16-byte nonce and cover the exact emitted URL/query, the request body digest, the effective client token, the covered request and response headers, the response body digest and the complete public chain. Verification runs before JSON decoding and cache admission, with expiry checked again at admission and evaluation. Response verification is bounded to 2 MiB and request signing to 1 MiB. Responses are buffered application bytes after HTTP decompression; this draft does not add a signed streaming or critical-flags protocol.

When the edge does not sign a response, `observe` accepts the unsigned response unverified and reports a `missing-proof` outcome. `required` rejects it with `FlagsError.responseSigningFailed(reason: .missingProof)` and does not retry unsigned. Disabling edge signing cannot weaken `required` in an installed SDK. A required client keeps its verified flags in memory only. At the signed expiry, it returns defaults. When the edge does not sign a response, it can send `x-datadog-feature-flags-signing-skipped: <reason>`. The SDK writes that value to the debug log and to `observe` telemetry only. The header is not signed, so the SDK never acts on it. Restore valid signed delivery to recover.

## The RFC 9421 profile

The SDK has one signing protocol, v1. [`PROFILE.md`](https://github.com/DataDog/ffe-system-test-data/blob/4d8f2153aa83fe380380cbc393c0181692bda9e2/response-signing/v1/PROFILE.md) in ffe-system-test-data defines the request, the verifier rules in their order, the rule codes, the covered headers and the signature base. The RFC 9421 rules are in `FlagsResponseSignature`, and the chain rules are in `FlagsSigningChainVerifier`. `FlagsResponseVerifier` connects them to the time floor and the client state. The rule codes are the `rejection_reason` codes of the shared corpus. The user log adds `Rule: <code>.` to the message. The `flags.response_signing` telemetry event adds a `rule` field, and the event id ends with `:<rule>`. The rule code never carries a header value. The reason codes are in [Signing errors and reason codes](#signing-errors-and-reason-codes).

iOS notes:

- The nonce is 16 bytes from `SecRandomCopyBytes`. The SDK does not compress the request body.
- `FlagsStructuredFields` is a strict RFC 8941 parser. It rejects RFC 9651 dates and display strings, and non-canonical base64 in a byte sequence. It keeps duplicate keys, so the verifier can reject them.
- The verifier builds the signature base from the SDK's own request copy and from the response. It serializes the parsed `feature-flags` member of `Signature-Input` again for the `@signature-params` line. It never copies the received bytes.
- CryptoKit verifies the raw `r || s` signature (`P256.Signing.ECDSASignature(rawRepresentation:)`). The verifier rejects a high-S signature (`signature-high-s`) before that check. The edge must emit low-S signatures before an SDK with this rule reaches staging users.
- `URLRequest` joins repeated request lines with `,`, and `HTTPURLResponse` joins repeated response lines with `, `. So the SDK reads a comma in a covered value as a repeated line, except in `x-dd-feature-flags-capabilities` and in the chain header. A repeated capabilities line is not detectable on iOS. For the corpus cases with repeated field lines (`rule_code_informative`), the SDK reports the same reason code, but it can report another rule code.
- The SDK never logs the signature base. It contains the client token in clear text.

## Proof expiry

A proof is valid for at most 5 minutes, and the SDK does not refresh on its own: set the evaluation context more often than that. In `required` mode, when the proof of the last verified response expires, the client state changes to `error`, and evaluations return defaults, as in the browser SDK. When a refresh of the same context fails while its verified flags are still current, the client keeps them and its state changes to `stale`. A new verified response returns the state to `ready`. Proof expiry has no effect in `observe` or `off` mode.

The SDK measures proof expiry on the monotonic clock (see [Clock floor](#clock-floor)), so a device clock change cannot extend it. The SDK schedules a timer at `expires-at`, and it checks again when the application reads a flag. State listeners get each change.

When the proof expires after the SDK accepted a response and before the context completion runs, the completion receives `responseSigningFailed(reason: .expiredProof)`. With an initialization timeout, that completion runs before the listeners get the state changes. The SDK logs a warning when proof expiry moves the client to `error`, and it reports `expired-proof` in telemetry.

## Signing errors and reason codes

When `required` rejects a response, or the SDK cannot sign a request, the context completion returns `FlagsError.responseSigningFailed(reason:)`. The reason is a `Flags.ResponseSigningFailureReason`: a constant for each code below (for example `.missingProof`), with the code as its `rawValue`. `unavailable-client-state` has no constant yet, so compare its `rawValue`. New codes can be added in a minor release, so a `switch` over the reason needs a `default` case. The same codes appear in the user log, once for each code:

`Flag response signing failed (<code>): <what failed>. <fix hint>.`

`required` logs an error. `observe` accepts the response, logs a warning and adds "Flags are not verified."

| Code | What failed | Fix hint |
| --- | --- | --- |
| `unsupported-request` | The SDK cannot sign this request shape. | Use the default flags endpoint and request options. |
| `unavailable-crypto` | The platform crypto API is not available. | Use a supported OS version. |
| `missing-anchor` | No trusted root is available to verify the response. | Contact Datadog support. |
| `missing-proof` | The response has no signature headers. | A proxy, CDN or custom endpoint removed the signature headers, or the organization is not enrolled. |
| `invalid-proof` | The signature headers are present but not valid. | A proxy or CDN changed the response headers. |
| `response-too-large` | The body is larger than the signed size limit. | Contact Datadog support. |
| `invalid-certificate` | The certificate chain does not chain to the pinned root, or a chain rule fails. | The response did not come from Datadog, or the network intercepts TLS. Contact Datadog support. |
| `invalid-signature` | The signature does not match the request and response. | The response changed in transit. |
| `expired-proof` | The proof is expired or not yet valid. | Check the device clock. |
| `unsupported-site` | Signing is not available on this endpoint. | Use the Datadog flags endpoint of the site. A custom or proxy endpoint has no built-in root. |
| `revoked-certificate` | Draft revocation rule. | See the draft section below. |
| `unavailable-client-state` | The stored signing floors cannot be read, for example before the first unlock. | The next fetch reads the Keychain again. |

### Telemetry

The SDK sends a `flags.response_signing` event through the core telemetry for each signing result. The event id carries `(mode, result, reason)` and the rule code. The events need RUM: the core telemetry goes through the RUM telemetry, which deduplicates events by id for each session and samples them (see `telemetrySampleRate`). So the counts are sampled, and the SDK sends no events when RUM is not enabled.

- `observe` sends `verified` and `unverified` results.
- `required` sends `unverified` results only.
- `off` sends nothing.

The event has only these fields: `mode` (`observe` or `required`), `result` (`verified` or `unverified`), `reason` (a code from the table, absent when verified), `rule` (the rule code, absent when verified), `sdk_version`, `site` (for example `datad0g.com`, or `custom` for another host), `anchors` (the `anchors` value of the `x-dd-feature-flags-signing` request header), and `anchor` (the anchor id of the pinned root that validated the chain, verified results only). In `observe`, the event also has `signing_skipped` when the response has `x-datadog-feature-flags-signing-skipped`, and the event id ends with `:skipped=<value>`. A value that is not one token of 1 to 64 characters from `a-z`, `0-9`, `_` and `-` is reported as `invalid`. An anchor id is the base64 SHA-256 of the root DER SubjectPublicKeyInfo. It is the same for every install of one build. It never carries flag keys or values, other headers, tokens, nonces, certificate bytes, serials, URLs or the targeting context.

The verified-flags cache scope does not include the RUM application ID or the RUM session. A RUM start, a RUM stop or an application ID change does not invalidate verified flags or discard an in-flight response. Each response signature still covers `dd-application-id` when the request has it.

## Covered headers

The covered set, the allowed request headers and the act-on response headers (`dd-flag-selection-ignored` and `x-datadog-feature-flags-minimum-leaf-not-before`) are in [`PROFILE.md`](https://github.com/DataDog/ffe-system-test-data/blob/4d8f2153aa83fe380380cbc393c0181692bda9e2/response-signing/v1/PROFILE.md). The SDK acts on an act-on response header only when the signature covers it. A response that fails verification in `observe` reports no ignored selection.

## Minimum leaf not-before revocation (draft wire)

DRAFT: the edge does not send this header yet. The name and the rule can change.

- A verified response can carry `x-datadog-feature-flags-minimum-leaf-not-before` (the leaf floor): unix seconds, a decimal integer with no sign and no leading zeros, from 0 to 2^53-1, in one header line.
- When the header is present, the signature covers it. A change fails the signature, and a removal is `covered-component-absent`. A header that the signature does not cover is ignored.
- The floor applies to the leaf only. The SDK never compares it with an intermediate.
- The SDK accepts the value only from a fully verified response. It ignores a value that is greater than the `notBefore` of the leaf in the same response, because a response must never revoke its own leaf. It logs `minimum-not-before-ignored` at debug level. This is not a reason code or a telemetry attribute. It also ignores a value that is lower than the stored value.
- The SDK stores the highest value for each trust anchor (key: SHA-256 of the root DER) in the Keychain. See [Clock floor](#clock-floor) for the storage and the fallback. This and the high-water mark are the only data that `required` mode persists. They hold no flag data.
- On each verification, the SDK rejects a leaf with a `notBefore` lower than the stored value, with the reason `revoked-certificate`. `required` fails closed. `observe` accepts the response and reports the reason. Both modes store new values.
- `required` waits for the first read of the stored value. If the Keychain read fails, `required` rejects the response with `unavailable-client-state`, and the next fetch reads the Keychain again. In `observe`, that verification uses only a value that is already in memory. Without a Keychain entitlement, `observe` waits up to 0.5 s for the data-store read. If that read is not done, the verification uses the in-memory value, if any, and a later lookup reads the file again.
- A new leaf under older intermediates is accepted. The floor cannot revoke an intermediate.

## Clock floor

The device owner can set the device clock. So the verifier never uses a time before `effectiveNow` = `max(now, build floor, high-water mark)`:

- The build floor is a Unix time compiled into the SDK release (`FlagsResponseVerifier.buildFloor`, now `1795564800`, 2026-11-25T00:00:00Z). A leaf that expired before the release never verifies again. Each release sets it to the release date or shortly before it.
- The high-water mark is the highest `issued-at` of a fully verified response, for each trust anchor. The SDK updates it only after every check passes, including the leaf floor. One response moves it to at most `min(issued_at, now + 30)`, so a leaked key cannot move it far into the future. It never goes down.
- Every time check of the proof and the chain uses `effectiveNow`. A proof or a certificate that is expired at `effectiveNow` gives `expired-proof`, as before. The 30 s backward step allowance applies to the device clock only.
- At each verification, the SDK records the later of `effectiveNow` and the proof `issued-at`, and a monotonic time (`CLOCK_MONOTONIC`, which also counts sleep). For the expiry of that proof and for `stale`, it uses `max(now, the build floor and high-water mark at the verification, that time + monotonic time since)`. So a clock change during the process does not extend a proof, and a proof that arrives late in its window keeps its original deadline.

The leaf floor and the high-water mark are Keychain generic password items: service `com.datadoghq.flags.response-signing`, account `<kind>-<anchor>`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`. The kinds are `minimum-leaf-not-before` and `issued-at-high-water-mark`. Without a Keychain entitlement (`errSecMissingEntitlement`), the SDK keeps the floors in the Flags data store, which the OS can delete. If the read of that file times out, a new value stays in memory and does not overwrite the unread file. When another Keychain call fails, the SDK keeps the value in memory for the process. A failed Keychain write does not reject a response. A failed Keychain read rejects the response only in `required` (`unavailable-client-state`).

Tests verify the shared fixtures at their own clock, which is before the build floor. The test-only configuration initializer turns the floor off unless a test sets it.

## Validation and shared fixtures

The corpus is the `response-signing-v1` source, fetched into `DatadogFlags/Fixtures/response-signing-v1`. `FlagsResponseSigningCorpusTests` checks the manifest checksum and counts, and verifies all 278 response cases (75 accepted, 203 rejected) through the full response check. `FFEV1ChainCasesTests` runs the 805 feature-flags-v1 chain cases (ffe-system-test-data `214118a5`), which carry the libdd-rc verdicts, with 0 differences. The signer cases are server-only, so the SDK skips them. For each accepted case, it compares the exact signature base and the verified act-on headers. For each rejected case, it compares the reason code, and the rule code when the case does not mark it informative. For the cases with repeated field lines (`rule_code_informative`), the test compares the reason code only. For `repeated-capabilities-request-lines` (`platform_dependent`), it checks only that the SDK rejects the response.

`ci/feature-flags-precomputed-fixtures.json` pins the signing sources from ffe-system-test-data, in the same pipeline as the precomputed corpus. `make feature-flags-fixtures-pull` fetches them into git-ignored folders outside every SwiftPM target:

- `response-signing-chain` (`response-signing/chain/`) into `DatadogFlags/Fixtures/response-signing-chain`.
- `feature-flags-v1-chain` (`response-signing/rc-detached/feature-flags-v1/`) into `DatadogFlags/Fixtures/feature-flags-v1-chain`.
- `response-signing-v1` into `DatadogFlags/Fixtures/response-signing-v1`.

Each folder has a `SOURCE.json` with the commit and the file checksums.
The chain tests use `now` from `chain/manifest.json`.
Server-only signing cases are excluded.
The chain folder holds test-CA-issued chains, the OpenSSL root variants and `staging-us1-dc-intermediate.pem`.
`DatadogFlags/Fixtures/datadog-chains` (tracked, public certificates only) holds the chains of the staging edge and the 7 production edges, copied from the browser SDK. Each one verifies only for the endpoints of its own site.

The weekly `Feature flags precomputed fixtures` workflow proposes the latest upstream commit for each source. Refresh or verify all sources locally:

```shell
python3 ci/sync-feature-flags-precomputed-fixtures.py
python3 ci/sync-feature-flags-precomputed-fixtures.py --verify
python3 ci/sync-feature-flags-precomputed-fixtures.py --update --ref <full-upstream-sha>
```

At the pinned commit, `PROFILE.md` has SHA-256 `58aeb7f3838954a20b4584fc5316188d62e2f378d23ae52e45df167d08befc1f`.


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

Customer proxies must forward `DD-Assignment-Token`. When the effective signing mode is off, assignment requests follow HTTP redirects. Signing-enabled requests do not follow redirects. Configure `customFlagsEndpoint` with its final HTTPS URL to avoid forwarding `DD-Assignment-Token` to a redirect destination. The SDK does not automatically refresh tokens or retry context updates. To verify responses, see [Response signing (experimental)](#response-signing-experimental).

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
evaluations without readable assignments return `general` when a subject-authorization boundary is active or the flags reached `expireAfter`, and `providerNotReady` otherwise.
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

## Shared rules decoding tests

`RulesConfigurationDecoderTests` also runs the shared UFC protobuf decoding vectors of [ffe-system-test-data](https://github.com/DataDog/ffe-system-test-data) (`ufc-protobuf-decoding/decoding-vectors.json`). Each vector gives protobuf bytes and whether the rules decoder must accept or reject them. The expected outcomes are those of SwiftProtobuf 1.41.0, and the Android SDK checks the same vectors.
The `ufc-protobuf-decoding` source in `ci/feature-flags-precomputed-fixtures.json` pins them. `make feature-flags-fixtures-pull` fetches them into the git-ignored `DatadogFlags/Fixtures/ufc-protobuf-decoding` folder, with the same checks as the precomputed fixtures.

## Evaluation telemetry privacy

Evaluation telemetry is protected by default. Each event sends the targeting key as `sha256_` followed by the lowercase hex SHA-256 of its UTF-8 bytes, and omits the evaluation context. An empty targeting key is sent as an empty string. With the default experimentation opt-out mode (`.disabled`), an evaluation made before a flags configuration is available sends its event with the targeting key omitted. With `.immediate` or `.futureExperimentsOnly`, an evaluation for a requested context whose configuration is still loading sends that context's targeting key in protected form. In both consent modes, the SDK omits a targeting key that fails strict UTF-8 encoding, such as one with an unpaired UTF-16 surrogate, and still counts the evaluation.

The raw targeting key and the evaluation context are sent only when the flags configuration for the evaluated context enables full evaluation data. The SDK keeps that setting with the configuration it applies to, including when the configuration is restored from disk. A refresh changes later evaluations only. Events that are waiting to be sent keep the setting that applied when the flag was evaluated.

Evaluation errors are reported only as `PROVIDER_NOT_READY`, `PROVIDER_FATAL`, `FLAG_NOT_FOUND`, `PARSE_ERROR`, `TYPE_MISMATCH`, `TARGETING_KEY_MISSING`, `INVALID_CONTEXT`, or `GENERAL`. Any other error is reported as `GENERAL`.

These rules apply to evaluation telemetry only. They do not change assignment requests, targeting, or exposure events. The [evaluation telemetry control](#evaluation-telemetry-control) still suppresses evaluation telemetry for opted-out subjects.

## Split features and exposures

The flags configuration can carry `features` for the split that serves a flag. Each feature has a key, a value (string, number or boolean) and destinations:

| Destination | Where the SDK puts the feature |
| --- | --- |
| `HOOK` | `FlagDetails.flagMetadata`, as `__dd_feature.<key>` (for example `__dd_feature.holdout.key`), and the exposure hook of the Datadog OpenFeature provider |
| `EXPOSURE` | A `features` object on the exposure event |
| `EVALUATION` | The evaluation-count bucket and its row |

- Values in `flagMetadata` are `.string`, `.double` or `.bool`. The `__dd_feature.` prefix is the stable contract. A failed evaluation has an empty dictionary.
- To record exposures in your own data store, use the `ExposureHook` of the Datadog OpenFeature provider ([dd-openfeature-provider-swift](https://github.com/DataDog/dd-openfeature-provider-swift)). It receives each evaluation with the exposure decision that the SDK uses for Datadog.
- The SDK makes one exposure decision for each evaluation. An exposure is a successful evaluation of an allocation that logs exposures. The provider's hook also requires a non-blank allocation key and variant.
- Each client deduplicates exposures in memory, for up to 5,000 subject and flag pairs. The cache keeps the latest assignment for each subject and flag. After an exposure of another assignment, an eviction, or an app restart, the next exposure is new. Clients keep deduplicating while tracking consent is denied. Once Flags observes consent changing from denied to pending or granted, each client starts with an empty cache.
- With `trackExposures` set to `false`, the SDK stops sending exposures to Datadog and keeps deduplicating them, so the provider's hook keeps correct decisions. `FlagsClient.Configuration.trackExposures` set to `false` goes further for one client: its evaluations are not exposures, for Datadog or for the hook. Evaluation counts keep their usual behaviour.
- The SDK records an exposure when the flag resolves in the native client. OpenFeature Swift hooks are non-throwing, so the result that the provider returns is final. Inside an OpenFeature `MultiProvider`, the SDK records exposures for every evaluation of the Datadog provider. A strategy that evaluates every provider and picks one, such as a comparison strategy, can make the SDK record an exposure for a result that the app discards.
- Evaluations through the internal bridge (React Native) record exposures in the same cache.
- Evaluations made directly through `FlagsClient` on the same client also record exposures in this cache and skip the provider's `ExposureHook`. When you use the hook, evaluate those flags through OpenFeature.

## Usage attribution

Flag requests send the SDK's `service` in the `dd-service` header, so Usage Attribution can split Feature Flags usage by `service`. It is the same service RUM reports: the one set in `Datadog.Configuration`, or else the bundle identifier (or `ios` without one).
