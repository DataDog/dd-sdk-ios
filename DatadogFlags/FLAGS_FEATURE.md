---
last_updated: 2026-12-21
sdk_version: 3.24.0
verified_against_commit: 16482c69e
tracked_files:
  - DatadogFlags/Sources/Flags.swift
  - DatadogFlags/Sources/Client/FlagsClient.swift
  - DatadogFlags/Sources/Client/FlagsClientProtocol.swift
  - DatadogFlags/Sources/Client/FlagsClientState.swift
  - DatadogFlags/Sources/Client/FlagsStateManager.swift
  - DatadogFlags/Sources/Models/FlagsEvaluationContext.swift
  - DatadogFlags/Sources/Models/FlagDetails.swift
  - DatadogFlags/Sources/Models/FlagsError.swift
  - DatadogFlags/Sources/Models/FlagsClientEvent.swift
  - DatadogFlags/Sources/Models/FlagValue.swift
  - DatadogFlags/Sources/Models/AnyValue.swift
  - DatadogFlags/Sources/Client/FlagsClientInternal.swift
  - DatadogFlags/Sources/Models/FlagAssignment.swift
  - DatadogFlags/Sources/Client/FlagsResponseSignature.swift
  - DatadogFlags/Sources/Client/FlagsStructuredFields.swift
---

# Flags Feature

## Overview

Flags evaluates Datadog feature flags in the app. A `FlagsClient` sends the evaluation context (targeting key and attributes) to the Datadog flags service, which returns **precomputed assignments** for every flag. All evaluations are then local and synchronous. The client caches assignments on disk per client name, logs exposures for experiments, aggregates evaluation counts, and annotates the active RUM view with the variant served.

Call `Datadog.initialize()` before `Flags.enable()`, and `Flags.enable()` before `FlagsClient.create()`. RUM is optional: without it, the RUM integration is a no-op.

**Platform**: iOS, tvOS, watchOS, visionOS, macOS (Swift Package Manager only). Flags has no Objective-C API.

## Quick Start Example

```swift
import Foundation
import DatadogCore
import DatadogFlags

Datadog.initialize(
    with: Datadog.Configuration(clientToken: "<client_token>", env: "<environment>"),
    trackingConsent: .granted
)

// Enable the feature once, before creating any client.
Flags.enable(
    with: Flags.Configuration(
        // `true` (default): API misuse logs a console warning in Debug builds; `false` crashes with `fatalError` in Debug builds.
        // Release builds always log the issue via the SDK logger.
        gracefulModeEnabled: true,
        // Custom URL for fetching assignments, e.g. a proxy. Default: nil (Datadog endpoint for the configured site).
        customFlagsEndpoint: URL(string: "https://flags-proxy.example.com/precompute-assignments"),
        // Extra headers for requests to `customFlagsEndpoint`; ignored on the Datadog endpoint. Default: nil.
        customFlagsHeaders: ["Authorization": "Bearer <token>"],
        // Max seconds the first `setEvaluationContext` waits before failing with `.initializationTimedOut`. Default: 5.
        // nil, zero, negative or non-finite disables it.
        initializationTimeout: 5,
        // Custom URL for exposure events. Default: nil (`<site intake>/api/v2/exposures`).
        customExposureEndpoint: nil,
        // Log exposures for allocations that request it. Default: true.
        trackExposures: true,
        // Custom URL for aggregated evaluation events. Default: nil (`<site intake>/api/v2/flagevaluation`).
        customEvaluationEndpoint: nil,
        // Aggregate and send flag evaluation counts. Default: true.
        trackEvaluations: true,
        // Seconds between evaluation flushes, clamped to 1...60. Default: 10.
        evaluationFlushInterval: 10.0,
        // Add evaluated flags to the active RUM view. Default: true.
        rumIntegrationEnabled: true,
        // Load only flags matching these tags or whole-key patterns (`*` wildcard). Default: nil (all flags).
        flagSelection: Flags.FlagSelection(tags: ["checkout"], keyPatterns: ["checkout-*"]),
        // Age (seconds from the start of their request) after which flags are served with reason `STALE`
        // and a `.ready` client becomes `.stale`. Default: nil (no limit).
        staleAfter: 3_600,
        // Max age (seconds from the start of their request) of served flags; past it the client is `.error`
        // and evaluations return defaults until a new response arrives. Default: nil (no limit).
        expireAfter: 86_400,
        // Experimental. Verify signed assignment responses on the Datadog flags endpoints. Default: off.
        // With a custom or proxy customFlagsEndpoint (as above), observe is ignored and required fails closed.
        experimentalResponseSigning: .init(mode: .off)
    )
)

// Create a client. Clients are retained by name; no need to keep a reference.
let client = FlagsClient.create(
    configuration: FlagsClient.Configuration(
        // Honor the `dd_evaluation_telemetry_opt_out` context attribute. Default: false.
        enableEvaluationTelemetryOptOutParameter: false,
        // How to apply the `dd_experimentation_opt_out_at` context attribute. Default: .disabled.
        experimentationOptOutMode: .disabled,
        // Log exposures for this client. Can only narrow `Flags.Configuration.trackExposures`. Default: true.
        trackExposures: true,
        // Report evaluations and RUM flag evaluations for this client. Can only narrow
        // `Flags.Configuration.trackEvaluations` and `rumIntegrationEnabled`. Default: true.
        trackEvaluations: true
    ),
    name: FlagsClient.defaultName // "default"
)

// Set the context. Assignments are fetched for this subject.
client.setEvaluationContext(
    FlagsEvaluationContext(
        targetingKey: "user-123",
        attributes: ["plan": .string("premium"), "beta_tester": .bool(true)]
    )
) { result in
    // .success once assignments are ready; .failure(FlagsError) otherwise.
}

// Evaluate anywhere, synchronously. A failed evaluation returns `defaultValue`.
let enabled = FlagsClient.shared().getBooleanValue(key: "new-checkout", defaultValue: false)
let details = client.getStringDetails(key: "button-text", defaultValue: "Buy")
// details.value, details.variant, details.reason, details.allocationKey, details.error, details.flagMetadata
```

### Evaluation API

All methods are on `FlagsClientProtocol`:

| Method | Returns |
|---|---|
| `getBooleanValue` / `getStringValue` / `getIntegerValue` / `getDoubleValue` / `getObjectValue` | The value, or `defaultValue` on any error |
| `getBooleanDetails` / `getStringDetails` / `getIntegerDetails` / `getDoubleDetails` / `getObjectDetails` | `FlagDetails<T>` with value, variant, reason, allocation key, error, and `flagMetadata` (split features as `__dd_feature.<key>`) |
| `getValue(key:defaultValue:)` / `getDetails(key:defaultValue:)` | Generic over `FlagValue` (`Bool`, `String`, `Int`, `Double`, `AnyValue`) |
| `setEvaluationContext(_:)` / `setEvaluationContext(_:completion:)` / `try await setEvaluationContext(_:)` | Fire-and-forget, callback, or async throwing |
| `state` | `FlagsStateObservable`: `currentState`, `addListener(_:)`, `removeListener(_:)` |
| `onFirstFlags(_:)` | One-shot listener for the first accepted configuration; returns a `FlagsSubscription` to `cancel()` |
| `snapshot()` | **Preview API**: `FlagsSnapshot` of cached assignments; records no exposure, evaluation or RUM annotation. It applies `staleAfter` and `expireAfter`, so it can change the client state and write a log message; stale assignments have reason `STALE`. Returns `nil` when no assignments are readable (no context or cache, `.error` state, fallback client) or when assignments use obfuscated flag keys. Numeric assignments with no valid `Int` or `Double` value are left out, so a readable snapshot can have no assignments; it is still not `nil`. |

Object flags use `AnyValue` (`.string`, `.bool`, `.int`, `.double`, `.dictionary`, `.array`, `.null`). Context attributes use the same type.

Numeric getters validate the original JSON number. `Int` reads require a whole value within `Int` range. `Double` reads round fractional values to the nearest finite value and require whole values to remain exact. A whole value such as `5` can be read as either type; a fractional value such as `1.2` only as `Double`. Overflow and nonzero underflow (for example `1e400`, `1e-400`) fail both. A failed read returns the default with `.typeMismatch`.

## Architecture Overview

```mermaid
flowchart LR
    App -->|setEvaluationContext| Repo[FlagsRepository]
    Repo -->|POST precompute-assignments| Svc[Datadog flags service]
    Svc -->|assignments| Repo
    Repo <-->|per-client cache| Disk[(Feature data store)]
    App -->|getDetails| Client[FlagsClient]
    Client -->|snapshot| Repo
    Client --> Exp[ExposureLogger] -->|api/v2/exposures| Intake
    Client --> Eval[EvaluationAggregator] -->|api/v2/flagevaluation| Intake
    Client --> RUMRep[RUMFlagEvaluationReporter] -->|message bus| RUM[Active RUM view feature_flags]
```

- `Flags.enable()` registers `FlagsFeature` and, when `trackEvaluations` is `true`, a separate `FlagsEvaluationFeature` for evaluation uploads. Both run on the main thread synchronously.
- `setEvaluationContext` sends one request with the targeting key, attributes, `env`, SDK version, the optional flag selection, and the opt-out policy. When RUM is enabled, the RUM application ID is sent as the `dd-application-id` header. The service is sent as the `dd-service` header: the same value RUM reports, which is `Datadog.Configuration.service` or else the bundle identifier (or `ios`).
- The reserved `dd_assignment_token` attribute is removed before the context enters targeting, storage, or telemetry. A usable token is sent only in the `DD-Assignment-Token` request header.
- `getDetails` reads the in-memory assignment for the key. Until the initial disk cache read finishes, each call waits up to 100 ms for it.

## Key Files

### Feature Entry Point
- `DatadogFlags/Sources/Flags.swift` — `Flags.enable()`, `Flags.Configuration`, `Flags.FlagSelection`.

### Public API
- `DatadogFlags/Sources/Client/FlagsClient.swift` — `create`, `shared`, `FlagsClient.Configuration`, `ExperimentationOptOutMode`, `getDetails` (evaluation, exposure, telemetry and RUM reporting).
- `DatadogFlags/Sources/Client/FlagsClientProtocol.swift` — Protocol plus typed convenience getters, async `setEvaluationContext`, `snapshot()`.
- `DatadogFlags/Sources/Client/FlagsClientState.swift` — `FlagsClientState`.
- `DatadogFlags/Sources/Client/FlagsStateManager.swift` — `FlagsStateObservable`, `FlagsStateListener`.
- `DatadogFlags/Sources/Models/FlagsEvaluationContext.swift` — Context type, assignment token extraction, and opt-out timestamp parsing.
- `DatadogFlags/Sources/Models/FlagDetails.swift` — `FlagDetails`, `FlagEvaluationError`, `FlagsSnapshot`, `FlagSnapshot`.
- `DatadogFlags/Sources/Models/FlagsError.swift` — Errors returned by `setEvaluationContext`.
- `DatadogFlags/Sources/Models/FlagsClientEvent.swift` — `onFirstFlags` event, listener and subscription types.
- `DatadogFlags/Sources/Models/FlagValue.swift`, `DatadogFlags/Sources/Models/AnyValue.swift` — Supported value types.
- `DatadogFlags/Sources/Client/FlagsClientInternal.swift` — `@_spi(Internal)` methods for cross-platform bridges.
- `DatadogFlags/Sources/Models/FlagAssignment.swift` — `FlagAssignment`, the assignment type exposed by the bridge methods, and the lenient parser for split `features`.

### Implementation
- `DatadogFlags/Sources/Client/FlagsRepository.swift` — Context requests, subject isolation, cache restore, state transitions, initialization timeout.
- `DatadogFlags/Sources/Client/FlagAssignmentsFetcher.swift` — Endpoint per site, authorization rejection detection, response handling, flag selection fallbacks.
- `DatadogFlags/Sources/Client/FlagAssignmentsRequest.swift` — Request headers and body.
- `DatadogFlags/Sources/Client/FlagsDataStore.swift` — Per-client disk cache and its versions.
- `DatadogFlags/Sources/Client/FallbackFlagsClient.swift` — No-op client returned on misuse.
- `DatadogFlags/Sources/Client/ExposureLogger.swift`, `DatadogFlags/Sources/Client/ExposureTracker.swift` — Exposure events and deduplication.
- `DatadogFlags/Sources/Client/EvaluationAggregator.swift` — Evaluation counts and flush timer.
- `DatadogFlags/Sources/Client/RUMFlagEvaluationReporter.swift` — Message to RUM.
- `DatadogFlags/Sources/Feature/FlagsFeature.swift` — Feature wiring and flush interval clamping.
- `DatadogFlags/Sources/Feature/IssueReporter.swift` — Graceful mode behavior.
- `DatadogRUM/Sources/Integrations/FlagEvaluationReceiver.swift` — RUM side of the integration.
- `DatadogFlags/README.md` — Detailed rules for subject authorization, the evaluation telemetry opt-out, experimentation opt-out, evaluation telemetry privacy, and split features and exposures.

## Configuration Categories

### Endpoints
- Assignments are fetched from `https://compute.ff-cdn.<site domain>/precompute-assignments` (for example `compute.ff-cdn.datadoghq.eu` for EU1). Government sites (`us1_fed`, `us2_fed`) are not supported: the SDK logs a warning and uses the US1 endpoint.
- `customFlagsEndpoint` replaces the full assignments URL.
- `customFlagsHeaders` are sent only with requests to `customFlagsEndpoint`. They are ignored when using the default Datadog endpoint, so proxy credentials never reach the Datadog CDN.
- A custom `DD-Assignment-Token` header is ignored, in any letter case. Only `dd_assignment_token` supplies this credential, for both default and custom assignment endpoints. A custom proxy must forward the header.
- `customExposureEndpoint` and `customEvaluationEndpoint` replace the intake URLs for exposures and evaluations.

### Startup and Caching
- With `experimentalResponseSigning` in `observe` mode, the disk cache uses a separate hashed key and never becomes a verified entry. In `required` mode, the SDK writes no flag data to disk; it persists only the signing floors (the draft leaf floor and the `issued-at` high-water mark). At proof expiry, `required` changes the state to `error` and evaluations return defaults. See `DatadogFlags/README.md`.
- Assignments are saved per client name after each successful fetch. On the next launch, the cached assignments load at client creation and can be evaluated **before** `setEvaluationContext` is called. Their `reason` is `"CACHED"`. With an experimentation opt-out mode enabled, cached assignments are served only after `setEvaluationContext` with the same context.
- Startup cache selection and failed-refresh fallback normally require an identical context (same targeting key and attributes). An active subject-authorization boundary permits eligible assignments for the same targeting key when other attributes differ. Experimentation opt-out modes still require the full context and policy to match.
- When a later context replaces a context that already has fresh assignments, the previous assignments stay readable while the new fetch is in flight (state `.reconciling`). An experimentation opt-out mode or an active subject-authorization boundary can make them ineligible.
- `initializationTimeout` applies only to the first `setEvaluationContext` call. On timeout, the completion receives `.initializationTimedOut`. If that request is still current, the state becomes `.stale` (eligible retained assignments) or `.error`. The request continues and can still move the client to `.ready`.
- `Flags.Configuration.expireAfter` (seconds, default `nil` = no limit) limits the age of served assignments from the start of their request. Fetches happen only on `setEvaluationContext`, so apps must call it more often than the limit. In-process flags are retired by a monotonic-clock timer; reads use only the wall clock. Cached flags count from their stored request time (a future time counts as 0; a missing or undecodable time loads nothing). Past the limit, the state becomes `.error` (before the first context update it stays `.notReady`) and evaluations return defaults until a new response arrives. A context update completes with `FlagsError.flagsExpired` when its response is already over the limit, or when it fails after the limit retired the flags of the same context; a failure for another context, `.assignmentAuthorizationFailed` and `.responseSigningFailed(reason:)` keep their own error. `nil` or `.infinity` is no limit; negative values and NaN become 0.
- `Flags.Configuration.staleAfter` (seconds, default `nil` = no limit) is the soft limit, with the same clock rules. Past it, the client still serves the assignments with reason `STALE` and no error, and a `.ready` client changes to `.stale` (one event per episode). The state stays `.reconciling` during a context update. Cached flags already past the limit load with reason `STALE` while the client stays `.notReady`. A response in the `staleAfter` window installs, caches and succeeds with state `.stale`. A newer response younger than the limit returns to `.ready`. A `staleAfter` that is not less than `expireAfter` logs a warning and is ignored. `nil` or `.infinity` is no limit; a negative value or NaN is 0, so every served value has reason `STALE`.

### Client State

| State | Meaning |
|---|---|
| `.notReady` | No context set yet |
| `.reconciling` | Fetch in progress; previous assignments may still be served |
| `.ready` | Assignments for the latest context are loaded |
| `.stale` | A fetch failed or initialization timed out, or the served assignments reached `staleAfter` (including a response that arrives past it); eligible retained assignments are served |
| `.error` | Evaluations return defaults: `.invalidContext` for invalid context, `.general` when an active subject-authorization boundary has no readable assignments or the flags reached `expireAfter`, or `.providerNotReady` for other failures without eligible assignments |

Listeners are held weakly and called with the current state when added. A state can be skipped if a newer one supersedes it.

A failed download still completes with `.failure`, even when eligible assignments remain available in `.stale`. The async context method throws the same error.

### Subject Authorization

Obtain a JWT from your backend. Include it in each complete context update that requires authorization:

```swift
client.setEvaluationContext(
    FlagsEvaluationContext(
        targetingKey: "user-123",
        attributes: [
            "plan": .string("premium"),
            "dd_assignment_token": .string("<assignment_token_from_backend>")
        ]
    )
)
```

- A usable token is a nonempty string of printable ASCII characters without whitespace (`0x21...0x7e`). Missing, null, and empty values send no header. Other values send no header and produce a fixed warning without the value. An unusable replacement does not reuse an earlier token.
- The SDK treats the token as opaque. The endpoint validates JWT claims. The SDK does not parse JWTs, use the device clock to check expiration, or refresh tokens. The reserved attribute is excluded from request bodies, persistence, exposure events, evaluation telemetry, RUM annotations, errors, and SDK diagnostics.
- A usable token activates a subject boundary immediately. HTTP 401 also activates it if a JSON:API `errors` entry has the exact code `ASSIGNMENT_AUTHORIZATION_FAILED`. This rejection returns `FlagsError.assignmentAuthorizationFailed`. Untyped or malformed 401 responses remain ordinary download failures.
- While the boundary is active, another subject's assignments are withheld. Subjects match only when their `targetingKey` UTF-8 bytes are identical. Without eligible assignments, evaluations return the application default with `FlagEvaluationError.general` and telemetry code `GENERAL`. Eligible same-subject assignments retain their original downloaded context for evaluation and telemetry. With these assignments, a failed refresh sets `.stale`. Experimentation opt-out modes keep their stricter context and policy checks.
- Removing the token does not end an unresolved boundary. A successful download or eligible same-subject stale fallback ends it, as in the browser provider. Later updates without a usable token follow ordinary iOS behavior. After authorization is observed, only the latest request can install assignments, including after recovery.

See [the README](README.md#subject-authorization-for-assignment-downloads) for the full contract and proxy requirements.

### Flag Selection
- `Flags.FlagSelection` applies to every client and is fixed at `Flags.enable()`.
- A flag is loaded if it has any listed tag (exact, case-sensitive) or its whole key matches any pattern (`*` matches any run of characters).
- Values are trimmed and deduplicated. Each list accepts at most 31 values, each value at most 200 UTF-8 bytes. Over a limit, the selection is not sent: the SDK logs an error and loads every flag.
- If the server ignores the selection, it loads every flag. For a request without an assignment token, the SDK logs a known reason from the `DD-Flag-Selection-Ignored` header or reports another nonempty value as `unknown`. For a token-bearing request, it reports every nonempty value as `redacted`. A proxy behind `customFlagsEndpoint` must forward that header. With response signing, the SDK uses only the verified value that the signature covers (see [Covered headers](README.md#covered-headers)).
- A cache saved under a different selection is not loaded.

### Exposures and Evaluation Telemetry
- **Exposures** are written only for allocations whose assignment has `doLog` set (experiments). They are deduplicated in memory per client by targeting key and flag key, and logged again when the allocation, variant or serial ID changes. They include the targeting key and context attributes after removal of `dd_assignment_token`.
- **Evaluations** are aggregated and flushed every `evaluationFlushInterval` seconds, or when 1,000 aggregations accumulate. Failed evaluations are also counted, with an error code.
- Evaluation telemetry is protected by default: the targeting key is sent as `sha256_` plus its lowercase SHA-256 digest, and context attributes are omitted. An empty targeting key remains empty; an evaluation made without a context omits the key. A key that fails strict UTF-8 encoding is omitted in both modes.
- A flags response can enable full evaluation data for its configuration. Only then does telemetry send the raw targeting key and evaluation context. The SDK captures this consent with the assignments, including disk-restored assignments and bridge snapshots, so a later refresh does not change telemetry that was already recorded. The consent splits evaluation buckets.
- Evaluation errors are limited to stable OpenFeature codes. Any other string becomes `GENERAL`, so customer data from an error cannot enter telemetry.
- Both are written through the SDK's storage, so they follow tracking consent like other events.
- **Split features:** each assignment can carry `features` with `HOOK`, `EXPOSURE` or `EVALUATION` destinations. `HOOK` features appear in `FlagDetails.flagMetadata` and reach the OpenFeature provider's exposure hook, `EXPOSURE` features in a `features` object on exposure events, and `EVALUATION` features in the evaluation bucket key and rows.
- **Exposure decisions:** the SDK makes one decision per evaluation and gives it to the Datadog OpenFeature provider through `@_spi(Internal)` `getDetailsWithExposure(key:defaultValue:)`. The provider's `ExposureHook` passes it to customer code. With `trackExposures` set to `false`, the SDK stops sending exposures and keeps deduplicating them. The per-client `FlagsClient.Configuration.trackExposures` differs; see below.
- With `enableEvaluationTelemetryOptOutParameter`, a context attribute `dd_evaluation_telemetry_opt_out: .bool(true)` suppresses evaluation events and RUM annotations for that subject, but not exposures. See `DatadogFlags/README.md`.
- `FlagsClient.Configuration.trackExposures` and `trackEvaluations` turn tracking off for one client, for example to read a flag without recording it and record the exposure later through another client. They only narrow the SDK-wide `Flags.Configuration` settings. A client with `trackExposures: false` treats its evaluations as not exposures: it sends none, gives the OpenFeature provider's `ExposureHook` none, and records nothing in its exposure cache. Unlike the SDK-wide setting, it does not keep exposures for the hook. Another client still logs its exposure for the same subject and flag. A client with `trackEvaluations: false` sends no evaluation events and no RUM flag evaluations. Flag values are unchanged.

### Experimentation Opt-Out
- `experimentationOptOutMode` reads the context attribute `dd_experimentation_opt_out_at`, an RFC3339 timestamp string. `.immediate` excludes the subject from all experiment allocations; `.futureExperimentsOnly` excludes experiments activated at or after the timestamp.
- A malformed value fails `setEvaluationContext` with `.invalidContext` without a request, and evaluations return `.invalidContext`.
- The service must acknowledge the policy, or the response is rejected with `.invalidResponse`. Full rules in `DatadogFlags/README.md`.

### Graceful Mode
`gracefulModeEnabled` controls what happens on API misuse: creating a client before `Flags.enable()`, creating an existing client name, or calling `shared(named:)` for a name never created. Misuse returns the existing client or a no-op `FallbackFlagsClient`.
- Debug build of the SDK, `true`: console message `🔥 Datadog SDK usage error: ...`.
- Debug build of the SDK, `false`: `fatalError`. Misuse before `Flags.enable()` always behaves as `true`, because the configuration isn't known yet.
- Release build of the SDK: `DD.logger.error`, visible only with `Datadog.verbosityLevel` set.

"Debug build" refers to how the SDK module itself was compiled (`DEBUG` flag), not the app.

## Common Troubleshooting Patterns

### "Every flag returns its default value"
**Causes:** Check `details.error` and `client.state.currentState` to find which of these applies. Every error result has `details.reason` set to `"ERROR"`:
- `.providerNotReady`: no context set yet and no cache, or no subject-authorization boundary is active and either the fetch is still running without readable assignments or an ordinary fetch failure has no eligible fallback.
- `.general`: an active subject-authorization boundary has no readable assignments for the requested subject, or the flags reached `expireAfter` after a context request, also while a refresh is in flight.
- `.flagNotFound`: the key is not in the assignments. The flag is missing in this environment, not targeted at this subject, excluded by `flagSelection`, or the key is misspelled.
- `.typeMismatch`: the getter type differs from the flag's type, or the numeric value has no valid read for the getter. `getIntegerValue` needs a whole value within `Int` range. `getDoubleValue` needs a fractional value or a whole value that `Double` represents exactly. Values that overflow `Double`, and nonzero values that round to zero, fail both. The served `integer`, `number`, or `float` label does not change the result.
- Known limitation: with older `JSONDecoder` implementations (seen with Swift 5.4 corelibs Foundation; expected on iOS and tvOS 15–16 and macOS 12–13, not verified there), a number outside `Double` range such as `1e400` can make the whole response invalid instead of only that flag. Newer OS versions return `.typeMismatch` for that flag only.
- `.invalidContext`: `dd_experimentation_opt_out_at` is malformed while an opt-out mode is enabled.
- `.parseError`: the response served the key, but the SDK cannot parse its assignment, for example because its variation type is not supported. Other flags in the response stay usable. The error survives the cache.
- The client came from `FlagsClient.shared(named:)` before it was created, or `create` ran before `Flags.enable()`: this returns a no-op client that always returns defaults with `.providerNotReady`. Look for the SDK usage error message.

**Solutions:** Call `Flags.enable()`, then `FlagsClient.create()`, then `setEvaluationContext` and wait for its completion (or `.ready` state) before relying on values.

### "Flags are fetched but the evaluation is for the wrong environment or site"
**Causes:** Assignments depend on `env` from `Datadog.Configuration` and the site's endpoint. A wrong `env` or `site` returns another environment's assignments or none.

**Solutions:** Check `env` and `site` in `Datadog.Configuration` match the environment where the flag is configured.

### "New client configuration is ignored"
**Causes:** A client with that name already exists. `create` returns the existing client, keeps its original configuration, and reports a usage error. The error names the first difference it finds: the experimentation opt-out mode, or else the `trackExposures` and `trackEvaluations` settings. `Flags.Configuration` is also fixed after `Flags.enable()`.

**Solutions:** Use a new client name, or set the configuration on the first `create` call.

### "Values from the previous user are served after switching users"
**Causes:** While the new context's fetch is running (`.reconciling`), previous assignments can remain readable. This occurs when no experimentation opt-out mode or active subject-authorization boundary makes them ineligible. A successful download or eligible stale fallback ends the boundary; later updates without a usable token use ordinary behavior.

**Solutions:** Wait for the `setEvaluationContext` completion (or `.ready`) before evaluating flags that must match the new user.

### "Assignment downloads fail after adding a token"

**Causes:** The endpoint can reject authorization, or a custom proxy can omit the assignment-token header.

**Solutions:** Configure the proxy to forward `DD-Assignment-Token`. For `.assignmentAuthorizationFailed`, obtain a current token for the requested subject and environment from your backend.

### "RUM shows the variant key, not the flag value"
**Expected.** The RUM integration records the **variant key** under the view's `feature_flags.<flag key>`, not the evaluated value. It is attached only to the view active at evaluation time; evaluations without an active RUM view are dropped from RUM. RUM errors on that view carry the same feature flags.

### "No exposures in Datadog"
**Causes:**
- `trackExposures` is `false` in `Flags.Configuration` or in the client's `FlagsClient.Configuration`.
- The allocation is not an experiment (no `doLog`). Plain rollouts log no exposures.
- The same subject already saw that variant in this process (deduplication).
- Tracking consent is not `.granted`.

**Solutions:** Confirm `trackExposures`, that the flag runs an experiment allocation, and the tracking consent value. The OpenFeature provider's `ExposureHook` shows the decision for each evaluation: `isExposure` and `isCacheHit`.

### "No RUM annotations or evaluation data for some users"
**Causes:**
- `enableEvaluationTelemetryOptOutParameter` is `true` and the context has `dd_evaluation_telemetry_opt_out: .bool(true)`. Until the cached policy loads at startup, evaluation telemetry is also suppressed.
- The evaluations go through a client created with `FlagsClient.Configuration(trackEvaluations: false)`.

**Solutions:** Check the context attributes for those users and which client evaluates the flag. This is expected behavior when the opt-out is set or the client turns off evaluation tracking.

### "`setEvaluationContext` fails with `.initializationTimedOut`"
**Causes:** The first fetch took longer than `initializationTimeout` (default 5 s), often on a slow network. The fetch keeps running and the client may become `.ready` later.

**Solutions:** Treat it as "not ready yet": observe `state` or `onFirstFlags`. Raise the timeout, or pass `nil` to disable it.

## Feature Interactions

- **RUM**: optional. With `rumIntegrationEnabled`, each successful evaluation adds `feature_flags.<key> = <variant key>` to the active view, except through a client with `FlagsClient.Configuration.trackEvaluations` set to `false`. RUM must be enabled for this; without it, messages are ignored. When RUM is enabled before the fetch, the request also carries the RUM application ID.
- **Tracking consent**: exposures and evaluation events follow the SDK's storage and upload consent. Clients with exposure tracking enabled deduplicate in memory under every consent state. When Flags observes a change from denied to pending or granted, it clears each client's exposure cache so the next evaluation can record the exposure again. A direct change from pending to granted preserves the cache. Assignment fetching does not depend on consent.
- **Cross-platform SDKs**: React Native and other bridges use `@_spi(Internal)` methods (`getFlagAssignments`, `getFlagAssignmentsWithConsent`, `sendFlagEvaluation`, `sendFlagExposure`, `sendFlagEvaluationEvent`, `sendFlagRUMEvaluation`). Bridges that replay evaluations use the consent-aware snapshot and evaluation overload so each event keeps the privacy policy captured with its assignments. `FlagAssignment.snapshotFeatures` and the matching initializer carry split features across the bridge with the same normalization as a decoded response. Obfuscated flag keys are supported only when the SDK source is `ios`. `getFlagAssignments` and `getFlagAssignmentsWithConsent` omit numeric assignments with no valid `Int` or `Double` value. Like `snapshot()`, they apply `staleAfter` and `expireAfter`: stale assignments have reason `STALE`, and past `expireAfter` they return `nil`.
- **OpenFeature**: `dd-openfeature-provider-swift` wraps `FlagsClient` and reads `state` to map provider status. Exposures are recorded when the native client resolves the flag, so an OpenFeature `MultiProvider` records exposures for every evaluation of the Datadog provider. The provider's `ExposureHook` reads the decision through `getDetailsWithExposure(key:defaultValue:)`.

## Additional Context

- `FlagsClient.Configuration` keeps `init(enableEvaluationTelemetryOptOutParameter:)` and `init(enableEvaluationTelemetryOptOutParameter:experimentationOptOutMode:)` for binary compatibility. `Flags.Configuration` also keeps initializers without `staleAfter`/`expireAfter` and without `flagSelection`.
- `FlagDetails` equality compares the public fields: key, value, variant, reason, error, allocation key and `flagMetadata`.
- `FlagsSnapshot`, `FlagSnapshot` and `snapshot()` are marked as preview and may change.
- `FlagsClientState` documentation mentions `reset()`, but reset is internal and not available to apps.
- `onFirstFlags` listeners run on a background queue, or on the calling thread if the first configuration was already published. `flagsChanged` lists configuration keys, which may be obfuscated rather than plaintext names. The no-op fallback client calls the listener immediately with an empty list.
- Exposure deduplication is in memory, per client, for up to 5,000 subject and flag pairs, so a new process logs exposures again.
- Disk caches that need original numeric tokens use cache version 4. Otherwise, caches filtered by flag selection or an opt-out policy use cache version 3. SDK versions skip cache versions they do not support.
