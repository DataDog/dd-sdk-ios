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
- A context update completes with `FlagsError.flagsExpired` when its response is already over the limit (for example, with a limit of 0), or when it fails after the limit retired the flags of the same context. A failure for another context reports its own error. A `FlagsError.assignmentAuthorizationFailed` failure keeps its own error, so the app can renew its token. A `FlagsError.responseSigningFailed(reason:)` failure also keeps its own error, so the app can see why verification failed.
- A response over the limit is not stored. The previously stored flags stay on disk, and the client does not serve them until a new response arrives. This also applies to stored flags with a stored time after now, and to a startup cache read that finishes after the response.
- State listeners, and the OpenFeature provider events that they drive, can see `.error` more than once while the flags are over the limit. For example, each failed refresh moves the state from `.reconciling` back to `.error`. The `.error` provider event has no error code.

## Response signing (experimental)

Experimental. The API can change or be removed in a minor release, based on customer feedback.

Response signing makes the SDK verify that Datadog signed each flags response for the request that the SDK sent. The Datadog flags edge signs the response with an RFC 9421 HTTP message signature. The certificate chain must end at the Remote Config root R1, which the SDK pins. So a TLS-inspecting proxy or a mis-issued TLS certificate cannot change flag values without detection.

Response signing is off by default. To turn it on:

```swift
Flags.enable(with: .init(
    experimentalResponseSigning: .init(mode: .required)
))
```

| Mode | Behavior |
| --- | --- |
| `off` (default) | The SDK sends no signing headers and does not verify responses. |
| `observe` | The SDK verifies each response and reports the result. It uses the flags also when verification fails, so this mode does not protect the app. Use it to test signing before you use `required`. |
| `required` | The SDK uses only verified flags. When verification fails, the client keeps the last verified flags of the same context, or evaluations return defaults. The context completion returns `FlagsError.responseSigningFailed(reason:)`. |

### Endpoints

- Signing works on the Datadog flags endpoints `https://compute.ff-cdn.<site>` (the default endpoint) and `https://preview.ff-cdn.<site>`, on port 443.
- The sites are `datadoghq.com`, `us3.datadoghq.com`, `us5.datadoghq.com`, `datadoghq.eu`, `ap1.datadoghq.com`, `ap2.datadoghq.com`, `uk1.datadoghq.com` and `datad0g.com` (staging).
- For staging, set `customFlagsEndpoint` to `https://compute.ff-cdn.datad0g.com/precompute-assignments`. `DatadogSite` has no staging case.
- A custom or proxy `customFlagsEndpoint` has no built-in root. In `observe`, the SDK logs a warning and sends ordinary requests. In `required`, the SDK logs an error, sends no assignment request and returns the `unsupported-site` reason.
- `us1_fed` and `us2_fed` use the `datadoghq.com` flags endpoint, so signing verifies against that site.
- There is no API to add a root. Leaf and intermediate certificates rotate on the server and do not need an SDK update.
- The root R1 is valid until 2046. A new root needs an SDK update. Older SDKs then fail with `invalid-certificate`.

### Required mode

- Verified flags stay in memory only. After a restart, evaluations return defaults until a verified response arrives.
- A signature is valid for at most 5 minutes, and the SDK does not refresh on its own. When the signature expires, the client state changes to `error` and evaluations return defaults. Set the evaluation context again before that time.
- When a refresh of the same context fails before the signature expires, the client keeps the flags and its state changes to `stale`.
- The first verified response can take more time than an ordinary response. Set `initializationTimeout` higher than that time. If not, the first context update can complete with `.initializationTimedOut`.
- A redirect fails the request, also in `observe`.
- There is no server-side switch for `required`. If the edge stops signing, `required` returns defaults within 5 minutes, and only an app update changes the mode. Test with `observe` first.
- The SDK stores two signing floors in the Keychain: the minimum leaf not-before value and the highest verified `issued-at`. They contain no flag data.
  - The Keychain items stay after a reinstall and after `Datadog.clearAllData()`. Apps that share the default Keychain access group share the signing floors.
  - Without a Keychain entitlement, the SDK stores the signing floors in its own data directory.
  - When the stored signing floors cannot be read, for example before the first unlock, `required` rejects the response with `unavailable-client-state`.

### Signing errors and reason codes

`FlagsError.responseSigningFailed(reason:)` has a `Flags.ResponseSigningFailureReason`. Its `rawValue` is a code from the table below. All Datadog flags SDKs use the same codes. New codes can be added in a minor release, so a `switch` over the reason needs a `default` case.

The SDK also logs each code and rule once for each client: `Flag response signing failed (<code>): <what failed>. <fix hint>.` `required` logs an error. `observe` logs a warning and adds "Flags are not verified."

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
| `unsupported-site` | Signing is not available on this endpoint. | A custom or proxy endpoint has no built-in root. Use the Datadog flags endpoint of the site. |
| `revoked-certificate` | The leaf certificate is older than the minimum leaf not-before value. | The draft revocation rule rejected this certificate. |
| `unavailable-client-state` | The stored signing values cannot be read, for example before the first unlock. | The next fetch reads the Keychain again. |

### Telemetry

The SDK sends a `flags.response_signing` telemetry event for each signing result. The event goes through RUM telemetry, so it needs RUM and it is sampled. `observe` sends verified and unverified results. `required` sends unverified results only. `off` sends nothing.

The event attributes are only `mode`, `result`, `reason`, `rule`, `sdk_version`, `site`, `anchors`, `anchor` and, in `observe`, `signing_skipped`. RUM telemetry adds its standard fields, such as the application, session and view IDs, the device and the OS. The event never contains flag keys or values, tokens, nonces, certificates, URLs or the evaluation context.

### Protocol

- [`PROFILE.md`](https://github.com/DataDog/ffe-system-test-data/blob/4d8f2153aa83fe380380cbc393c0181692bda9e2/response-signing/v1/PROFILE.md) in ffe-system-test-data defines the v1 protocol: the request, the covered headers, the verifier rules and their rule codes, and the certificate rules.
- libdd-rc, the Remote Config verifier, decides each chain verdict. The SDK adds these rules: P-256 with SHA-256 only, a leaf lifetime of at most 120 days and 5 minutes, a response of at most 2 MiB and a request body of at most 1 MiB.
- The verifier never uses a time before a date that is compiled into the SDK, or before the highest verified `issued-at`. So a device clock set to the past cannot make an older expired certificate valid.

### Covered headers

The SDK acts on `dd-flag-selection-ignored` and `x-datadog-feature-flags-minimum-leaf-not-before` only when the signature covers them. `x-datadog-feature-flags-signing-skipped` is not signed. The SDK writes it only to the debug log and to `observe` telemetry.

### Shared tests

The response cases, the chain cases and the libdd-rc chain verdicts come from ffe-system-test-data. `ci/feature-flags-precomputed-fixtures.json` pins them, and `make feature-flags-fixtures-pull` fetches them into git-ignored folders under `DatadogFlags/Fixtures`. `DatadogFlags/Fixtures/datadog-chains` holds the public chains of the staging edge and the 7 production edges. Each chain verifies only for the endpoints of its own site.

To refresh or verify the pins:

```shell
python3 ci/sync-feature-flags-precomputed-fixtures.py
python3 ci/sync-feature-flags-precomputed-fixtures.py --verify
python3 ci/sync-feature-flags-precomputed-fixtures.py --update --ref <full-upstream-sha>
```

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
