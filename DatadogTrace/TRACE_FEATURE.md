---
last_updated: 2026-12-16
sdk_version: 3.24.0
verified_against_commit: 5fab4bfc7
tracked_files:
  - DatadogTrace/Sources/Trace.swift
  - DatadogTrace/Sources/TraceConfiguration.swift
  - DatadogTrace/Sources/TraceConfiguration+RemoteConfiguration.swift
  - DatadogTrace/Sources/InterceptedRequest.swift
  - DatadogTrace/Sources/Tracer.swift
  - DatadogTrace/Sources/OpenTracing/OTTracer.swift
  - DatadogTrace/Sources/OpenTracing/OTSpan.swift
  - DatadogTrace/Sources/OpenTracing/OTFormat.swift
  - DatadogTrace/Sources/OpenTracing/OTTagValue.swift
  - DatadogTrace/Sources/OpenTelemetry/OTelTracerProvider.swift
  - DatadogTrace/Sources/Objc/Tracing/Trace+objc.swift
  - DatadogTrace/Sources/Objc/OpenTracing/OTTracer+objc.swift
  - DatadogTrace/Sources/Objc/OpenTracing/OTSpan+objc.swift
  - DatadogTrace/Sources/Objc/OpenTracing/OTSpanContext+objc.swift
  - DatadogTrace/Sources/Objc/Tracing/DDSpan+objc.swift
  - DatadogTrace/Sources/Objc/Tracing/DDSpanContext+objc.swift
  - DatadogTrace/Sources/Objc/Tracing/Propagation/HTTPHeadersWriter+objc.swift
  - DatadogTrace/Sources/Objc/Tracing/Propagation/W3CHTTPHeadersWriter+objc.swift
  - DatadogTrace/Sources/Objc/Tracing/Propagation/B3HTTPHeadersWriter+objc.swift
  - DatadogTrace/Sources/Objc/Tracing/Propagation/TraceContextInjection+objc.swift
  - DatadogInternal/Sources/NetworkInstrumentation/TracingHeaderType+objc.swift
  - DatadogTrace/Sources/Feature/TraceFeature.swift
  - DatadogTrace/Sources/Integrations/TracingURLSessionHandler.swift
---

# Trace (APM) Feature

## Overview

Trace records spans that are sent to Datadog APM. It supports manual instrumentation via the OpenTracing API or the OpenTelemetry API after `Trace.enable()`. 

Trace can also connect to automatic `URLSession` network instrumentation; for that automatic URLSession path, configured first-party hosts gate distributed tracing header injection and Trace's local URLSession span creation. Avoid enabling Trace `urlSessionTracking` and RUM `urlSessionTracking` for the same requests; if RUM owns resource tracking, use RUM `firstPartyHostsTracing` for APM correlation.

Trace requires initialization via `Datadog.initialize()` before enabling.

**Platform**: iOS, tvOS, watchOS, visionOS, macOS (Swift Package Manager only)

## Quick Start Example

```swift
import Foundation
import DatadogCore
import DatadogTrace

// Replace this with the URLSession delegate class used by your app.
final class YourURLSessionDelegate: NSObject, URLSessionDataDelegate {}

// 1. Initialize Core SDK first
Datadog.initialize(
    with: Datadog.Configuration(
        clientToken: "<client_token>",
        env: "<environment>"
    ),
    trackingConsent: .granted
)

// 2. Configure and enable Trace
Trace.enable(
    with: Trace.Configuration(
        // Sampling rate for spans created with the default tracer
        // 100 = all spans kept, 0 = none kept
        // Default: 100.0
        sampleRate: 100.0,

        // Override the `service` value reported on spans
        // Default: nil (uses the SDK service value)
        service: "my-ios-app",

        // Global tags attached to every span created with the default tracer
        // Default: nil
        tags: [
            "team": "mobile",
            "build_flavor": "release"
        ],

        // Automatic URLSession network instrumentation with distributed tracing
        // Default: nil (disabled)
        urlSessionTracking: Trace.Configuration.URLSessionTracking(
            // Choose how distributed tracing headers are injected:
            //   .trace(hosts:sampleRate:traceControlInjection:)
            //     - Injects Datadog AND W3C `tracecontext` headers
            //   .traceWithHeaders(hostsWithHeaders:sampleRate:traceControlInjection:)
            //     - Injects only the header types you specify per host
            // sampleRate is the URLSession distributed tracing propagation rate (default: 100).
            // If a RUM session is active, propagated trace context and RUM resources
            // use the composed rate (e.g. 50% RUM and 80% trace => 40%). The session is
            // read synchronously, so requests made right after RUM.enable() are covered.
            // traceControlInjection: .sampled (only sampled first-party requests carry context)
            //                        or .all (every matching first-party request carries context).
            //                        Default: .sampled
            firstPartyHostsTracing: .trace(
                hosts: ["api.example.com", "example.com"],
                sampleRate: 100.0,
                traceControlInjection: .sampled
            ),

            // HTTP status codes whose `resource.name` span tag is replaced
            // with the status code string (e.g. "404"). An empty set disables
            // all redaction.
            // Default: [404]
            redactedStatusCodes: [404],

            // Callback to customize the span created for each intercepted network request,
            // e.g. tag GraphQL requests with the operation name from the request body.
            // Keep it fast and do not make any assumptions on the thread used to run it.
            // Default: nil
            spanCustomization: { request, span, response, error in
                if let body = request.httpBody,
                   let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                   let operationName = json["operationName"] as? String {
                    span.setTag(key: "graphql.operation.name", value: operationName)
                }
            }
        ),

        // Enrich spans with sampled-in RUM session, view and action IDs when available
        // Default: true
        bundleWithRumEnabled: true,

        // Enrich every span and span log with network connection info
        // (reachability, connection type, mobile carrier, etc.)
        // Default: false
        networkInfoEnabled: false,

        // Custom mapper for span events: modify spans before upload.
        // Cannot drop spans — return the (modified) event.
        // Keep the implementation fast; do not assume the calling thread.
        // Default: nil
        eventMapper: { spanEvent in
            var modified = spanEvent
            // Scrub sensitive data, override tags, etc.
            modified.tags["redacted"] = "true"
            return modified
        },

        // Custom intake endpoint for spans
        // Default: nil (uses Datadog intake)
        customEndpoint: nil,

        // Compute APM stats (request hits, errors, latency distributions) on-device
        // over eligible spans BEFORE sampling, then upload them to Datadog.
        // Gives accurate RED metrics independent of the trace sample rate. When
        // enabled, the SDK stamps `_dd.compute_stats=0` on spans so the backend does
        // not also compute stats for the same traffic (avoiding double-counting).
        // Default: false
        computeClientSideStats: true,

        // Custom intake endpoint for client-side stats.
        // Has no effect unless client-side stats are enabled.
        // Default: nil (uses Datadog intake)
        customStatsEndpoint: nil,

        // Feature flags to preview experimental features in Trace.
        // The only flag, `.clientSideStats`, is deprecated: use `computeClientSideStats` instead.
        // Default: .defaults (no flags set)
        featureFlags: .defaults
    )
)

// 3. (Optional) Enable duration breakdown to capture detailed network timing
// (DNS, SSL, TTFB, ...) on URLSession requests. Call AFTER Trace.enable().
URLSessionInstrumentation.enableDurationBreakdown(
    with: .init(delegateClass: YourURLSessionDelegate.self)
)

// 4a. Use the OpenTracing-compatible Tracer for manual instrumentation
let tracer = Tracer.shared()

let span = tracer.startSpan(operationName: "load-products")
span.setTag(key: SpanTags.resource, value: "/v2/products")
span.setTag(key: "items.count", value: 42)
// On error:
span.setError(kind: "NetworkError", message: "Request timed out")
span.finish()

// Active-span propagation: child spans inherit the active span as parent
let parent = tracer.startSpan(operationName: "checkout").setActive()
let child = tracer.startSpan(operationName: "validate-cart") // parent = `parent`
child.finish()
parent.finish()

// Force-keep / force-drop a trace regardless of sampling
let root = tracer.startRootSpan(operationName: "critical-flow")
root.keepTrace() // or: root.dropTrace()
root.finish()

// 4b. Or use the OpenTelemetry API
import OpenTelemetryApi

OpenTelemetry.registerTracerProvider(tracerProvider: OTelTracerProvider())
let otelTracer = OpenTelemetry.instance.tracerProvider.get(
    instrumentationName: "",
    instrumentationVersion: nil
)
let otelSpan = otelTracer.spanBuilder(spanName: "load-products").startSpan()
otelSpan.end()

// 5. (Optional) Manual distributed-tracing header injection
let requestSpan = tracer.startSpan(operationName: "network-request")
let writer = HTTPHeadersWriter(traceContextInjection: .sampled) // Datadog headers
// Or: W3CHTTPHeadersWriter()                                   // W3C `tracecontext`
// Or: B3HTTPHeadersWriter(injectEncoding: .single)             // B3 single or multi
tracer.inject(spanContext: requestSpan.context, writer: writer)
var request = URLRequest(url: URL(string: "https://api.example.com/v2/products")!)
writer.traceHeaderFields.forEach { request.setValue($1, forHTTPHeaderField: $0) }
// Perform the request, then finish when it completes.
requestSpan.finish()
```

## Key Files

### Feature Entry Point
- **`DatadogTrace/Sources/Trace.swift`** — Main entry point. Call `Trace.enable(with:in:)` to activate the feature.

### Configuration
- **`DatadogTrace/Sources/TraceConfiguration.swift`** — All configuration options available to customers.
  - Sampling rate, service override, global tags
  - Automatic `URLSession` instrumentation and distributed tracing (`urlSessionTracking`), including span customization (`spanCustomization`)
  - RUM and network-info enrichment
  - Span event mapper, custom endpoint
  - Client-side APM stats (`computeClientSideStats`, `customStatsEndpoint`)
  - Feature flags (`featureFlags`, `FeatureFlag`); the only case, `.clientSideStats`, is deprecated in favor of `computeClientSideStats`
- **`DatadogTrace/Sources/InterceptedRequest.swift`** — `Trace.Configuration.InterceptedRequest`, the immutable snapshot of a network request (`url`, `httpMethod`, `httpBody`) passed to `spanCustomization`.
- **`DatadogTrace/Sources/TraceConfiguration+RemoteConfiguration.swift`** — Applies Datadog Remote Configuration on top of the in-code `Trace.Configuration`, once, at `Trace.enable(with:)` time (see [Remote Configuration](#remote-configuration))

### Public API — Manual Instrumentation
- **`DatadogTrace/Sources/Tracer.swift`** — Access point: `Tracer.shared(in:)` returns an `OTTracer`. Also defines `SpanTags` (`resource`, `operation`, `service`, `manualKeep`, `manualDrop`).
- **`DatadogTrace/Sources/OpenTracing/OTTracer.swift`** — OpenTracing tracer protocol (`Sendable`): `startSpan`, `startRootSpan`, `inject`, `extract`, `activeSpan`. Tag parameters use `[String: OTTagValue]?`.
- **`DatadogTrace/Sources/OpenTracing/OTSpan.swift`** — OpenTracing span protocol (`Sendable`): `setTag(key:value:)` (value is `OTTagValue`; an extension overload accepts `[String: OTTagValue]` for dictionaries with mixed value types), `log(fields:)` (fields are `[String: Encodable & Sendable]`), `setBaggageItem`, `setActive`, `finish`, `setError`, `keepTrace`, `dropTrace`.
- **`DatadogTrace/Sources/OpenTracing/OTTagValue.swift`** — `public typealias OTTagValue = Encodable & Sendable`. Used for all span tag values; custom tag types must conform to both `Encodable` and `Sendable`. Dictionary tag values with `String` keys (in `setTag`, `startSpan(tags:)`, global `tags` and global tags of OpenTelemetry spans) are flattened by the internal `Dictionary.flattened` into one tag per leaf field, e.g. `["context": ["foo": "bar"]]` becomes `context.foo = "bar"`. Keys are sorted, so on collision a literal dotted key (`"context.foo"`) wins over a nested one, and leaves are applied in key order. Setting a dictionary is equivalent to setting each leaf tag separately: reserved keys keep their meaning (`manual.keep`, `resource.name`, ...), a later `setTag(key:value:)` only replaces tags with the exact same key (leaves of an earlier dictionary are not removed), and an empty dictionary sets no tags. Global tags are flattened once in `DatadogTracer.init` (`flattenedTags`). `startSpan(tags:)` flattens span tags separately and merges them over global ones, so span tags win on any shared leaf and also replace a global tag with the same top-level key. OpenTelemetry spans apply global tags first and then attributes, so an attribute only replaces a tag with the exact same key. Flattened keys follow the usual tag limits (`AttributesSanitizer`: 10 nesting levels, 1,900 tags per span). Structs and arrays are not flattened and are sent as a single JSON string. Mixed-type dictionaries (e.g. `["a": "1", "b": 2]`) are only supported through `setTag`, and only at the top level; initial and global tags accept single-type dictionaries. A dictionary wrapped in `AnyEncodable`, which is how the Objective-C bridge passes `NSDictionary` values, is flattened too (`tagDictionary(from:)`), including nested `AnyEncodable` dictionaries.
- **`DatadogTrace/Sources/OpenTracing/OTFormat.swift`** — Format/carrier protocols for `inject` / `extract`.

### Public API — OpenTelemetry
- **`DatadogTrace/Sources/OpenTelemetry/OTelTracerProvider.swift`** — `OTelTracerProvider` to register with `OpenTelemetry.registerTracerProvider(...)` and use the standard OpenTelemetry `Tracer` / `SpanBuilder` API.

### Public API — Objective-C Bridge
- **`DatadogTrace/Sources/Objc/Tracing/Trace+objc.swift`** — Objective-C Trace entry point and configuration bridge (`DDTrace`, `DDTraceConfiguration`, `DDTraceURLSessionTracking`, `DDTracer`).
  - `+[DDTrace enableWith:instanceName:]` — enables Trace in a named SDK instance (mirrors Swift `Trace.enable(with:in:)`).
  - `+[DDTracer sharedWithInstanceName:]` — retrieves the tracer from a named SDK instance (mirrors Swift `Tracer.shared(in:)`).
  - `-[DDTraceURLSessionTracking setSpanCustomization:]` — mirrors Swift `URLSessionTracking.spanCustomization`. The block receives a `DDTraceInterceptedRequest` (`url`, `httpMethod`, `httpBody`), the span as `OTSpan`, the response, and the error.
- **`DatadogTrace/Sources/Objc/OpenTracing/OTTracer+objc.swift`**, **`OTSpan+objc.swift`**, **`OTSpanContext+objc.swift`** — Objective-C OpenTracing protocols and constants. `OTSpan` tag setters: `setTag:value:` (`NSString`), `setTag:numberValue:`, `setTag:boolValue:` and `setTag:dictionaryValue:` (flattened like Swift dictionary tags, see `OTTagValue.swift` above).
  - Dictionary tags: Nested dictionaries coming from Objective-C (values in `startSpan:tags:` and `DDTraceConfiguration.tags`) reach Swift wrapped in `AnyEncodable`; `tagDictionary(from:)` unwraps them, and `castTagValueToSwift` keeps strings and URLs unwrapped so they are not JSON-encoded. `setTag:dictionaryValue:` takes an `NSDictionary` and, like `startSpan:tags:`, converts it with `castTagsToSwift`, which drops keys that are not `String`. In Objective-C, values can have different types at any nesting level; nested dictionaries with non-`String` keys are not flattened, and an `NSNull` value becomes a `"null"` tag, as it does for top-level tags. Reserved sampling tags inside an Objective-C dictionary (`@{@"manual": @{@"keep": @YES}}`) don't trigger sampling, as `NSNumber` is not a `Bool` (same as `setTag:numberValue:`); use `setTag:boolValue:`, `keepTrace` or `dropTrace` instead.
- **`DatadogTrace/Sources/Objc/Tracing/DDSpan+objc.swift`**, **`DDSpanContext+objc.swift`** — Objective-C wrappers around Datadog span and span context implementations.
- **`DatadogTrace/Sources/Objc/Tracing/Propagation/*+objc.swift`** — Objective-C wrappers for Datadog, W3C, B3 header writers and trace context injection.
- **`DatadogInternal/Sources/NetworkInstrumentation/TracingHeaderType+objc.swift`** — Objective-C tracing header type constants used by Trace URLSession configuration.

### Public API — Distributed Tracing Headers
Re-exported from `DatadogInternal` so they are available with `import DatadogTrace`:
- **`HTTPHeadersWriter`** — Datadog `x-datadog-*` headers
- **`W3CHTTPHeadersWriter`** — W3C `tracecontext` headers
- **`B3HTTPHeadersWriter`** — B3 single / multi headers
- **`TracingHeaderType`** — `.datadog`, `.b3`, `.b3multi`, `.tracecontext`
- **`TraceContextInjection`** — `.all`, `.sampled`

### Implementation
- **`DatadogTrace/Sources/Feature/TraceFeature.swift`** — Internal feature implementation. Shows how configuration translates to behavior.

## Configuration Categories

### Sampling
- **Spans (default tracer)**: `sampleRate` (default: 100%) — applies to spans created via `Tracer.shared()` / `OTelTracerProvider`. This rate is absolute and is **not** composed with the RUM session sample rate; when a RUM session is active it only seeds the decision, so every span in one session falls on the same side of it.
- **Per-root-span override**: `tracer.startRootSpan(operationName:..., customSampleRate:)` overrides `sampleRate` for a specific root span.
- **URLSession distributed tracing**: `urlSessionTracking.firstPartyHostsTracing` carries its own `sampleRate`, separate from `Trace.Configuration.sampleRate`. It controls first-party URLSession distributed tracing propagation and the sampling decision recorded in injected contexts. When a RUM session is active, propagated trace context and RUM resources use the RUM-composed sampler (`rum sessionSampleRate * firstPartyHostsTracing.sampleRate / 100`). When no RUM session is active, the configured first-party sample rate is used directly. The session is resolved synchronously rather than through the RUM context broadcast, so it applies from the moment `RUM.enable()` returns. This composed rate is not a blanket local `urlsession.request` span emission rate.
- **Force keep / drop**: `span.keepTrace()` and `span.dropTrace()` (or set `SpanTags.manualKeep` / `SpanTags.manualDrop` directly). Should be called on the root span immediately after creation.

### Automatic Network Instrumentation
Set `urlSessionTracking` to connect Trace to the shared automatic `URLSession` network instrumentation layer. The URLSession layer observes requests broadly; Trace uses the configured first-party hosts to decide where distributed tracing applies:
- **First-party hosts**: `.trace(hosts:sampleRate:traceControlInjection:)` injects Datadog AND W3C `tracecontext` headers. Use `.traceWithHeaders(hostsWithHeaders:...)` to pick header types per host (Datadog, B3, B3 multi, W3C).
- **Existing headers**: Trace does not overwrite trace propagation headers already set on the request. An existing `baggage` header is merged instead: its entries are kept, and the SDK's values (`session.id`, `user.id`, and `account.id`) win for matching keys. RUM `urlSessionTracking` merges `baggage` the same way.
- **Trace spans**: Trace records URLSession spans only for first-party requests when Trace owns automatic URLSession tracking. Avoid enabling Trace `urlSessionTracking` and RUM `urlSessionTracking` for the same requests; the overlap is a current limitation and can produce undefined or incorrect behavior. If RUM owns resource tracking, configure RUM `urlSessionTracking.firstPartyHostsTracing` so RUM resources carry trace context for APM correlation.
- **Sampling**: `firstPartyHostsTracing.sampleRate` is the URLSession distributed tracing propagation rate. If a RUM session is active, propagation and RUM resources use the composed RUM session and first-party tracing decision; for example, `sessionSampleRate: 50` and `firstPartyHostsTracing.sampleRate: 80` produce a 40% propagated trace context rate. The injected context also carries that session's ID, and both come from one snapshot unless an active parent span supplies the trace's decision.
- **RUM ownership**: automatic URLSession spans use the request-time RUM context when it is captured by network instrumentation. A captured absence of RUM context stays absent when the request finishes; it does not attach the request to a later view. If the captured RUM context belongs to a different session than the one injected in the request, which can briefly happen right after a session starts or stops, the span gets no RUM tags rather than a session that disagrees with its request. Manual spans retain their existing start-time behavior.
- **Injection strategy**: `traceControlInjection` — `.sampled` (default) only injects context on sampled first-party requests; `.all` injects context, including drop decisions, on every matching first-party request.
- **Status-code redaction**: `redactedStatusCodes` (default `[404]`) replaces the `resource.name` tag with the status code string for matching responses. Pass an empty set to disable.
- **Span customization**: `spanCustomization` (default: `nil`) is called for each URLSession span Trace creates, after the default tags are set and before the span is finished. Use the span's `setTag(key:value:)` or `setOperationName(_:)` to customize it based on the request, response, or error. The callback receives an `InterceptedRequest` (`url`, `httpMethod`, `httpBody`) captured when the request is intercepted, not the original `URLRequest`. It is not called for requests Trace does not create a span for, such as third-party requests or requests tracked by RUM (use RUM `resourceAttributesProvider` for those). `httpBody` is `nil` if the body is provided through `httpBodyStream` or if the task was created with `uploadTask(with:from:)` or `uploadTask(with:fromFile:)`. Keep the implementation fast and do not make any assumptions on the thread used to run it.
- **Duration breakdown**: For DNS / SSL / TTFB timing, also call `URLSessionInstrumentation.enableDurationBreakdown(with: .init(delegateClass: YourURLSessionDelegate.self))` after `Trace.enable()`.
- **Duration sanitation**: automatic URLSession spans clamp their finish time so it is never earlier than their start time before computing foreground/background tags or finishing the span.
- **Application-state timing**: `foreground_duration` measures time in states where the process cannot be suspended. On iOS, background intervals are excluded. On macOS, sleep intervals are excluded and `is_background` is `false`. Other platforms retain start/end background-state classification.

> Note: Automatic `URLSession` network instrumentation involves swizzling `URLSession` and `URLSessionTask` methods.

### Span Enrichment
- **Service**: `service` (default: SDK service value) — overrides the `service.name` tag.
- **Global tags**: `tags: [String: OTTagValue]?` — applied to every span from the default tracer. `OTTagValue` is `Encodable & Sendable`; any custom tag type must conform to both.
- **RUM bundling**: `bundleWithRumEnabled` (default: `true`) — adds `_dd.application.id`, `_dd.session.id`, `_dd.view.id`, `_dd.action.id` tags only when a RUM context exists and the RUM session is sampled in. Trace spans from sampled-out RUM sessions can still be sent according to Trace sampling, but they are not linked to RUM.
- **RUM view name**: under the same conditions as the `_dd.*` tags above (a RUM context exists and the RUM session is sampled in), the current RUM view name is added as the `view.name` tag, searchable in APM as `@view.name`. Because it follows the RUM sampling decision, `@view.name` only matches spans from sampled-in RUM sessions. A `view.name` already present in the span's own tags is never overwritten, so apps can set it themselves (see below) and keep that value if they later enable RUM.
- **User info**: user info set with `Datadog.setUserInfo` is added as `meta.usr.id`, `meta.usr.name`, `meta.usr.email` and `meta.usr.<extraInfo key>`. The anonymous user ID (the same value RUM and Logs send as `usr.anonymous_id`) is added as `meta.usr.anonymous_id` when set; clearing user info does not remove it.
- **Network info**: `networkInfoEnabled` (default: `false`) — adds reachability, connection type, mobile carrier, etc. to every span and span log. Mobile carrier info is only available on iOS versions below 16, since Apple deprecated the required Core Telephony APIs (`CTCarrier`) without a replacement.

### Tagging Spans With a View Name

When RUM is enabled in the same SDK core, `view.name` is added automatically (see **RUM view name** above). Apps that use Trace **without** RUM get no RUM context, so no view tags are added, including `_dd.view.id`. To make spans searchable by `@view.name` in that setup, set the tag on the span while the view is current:

```swift
let span = tracer.startSpan(operationName: "fetch-article")
span.setTag(key: "view.name", value: routeName)
```

`Configuration.tags` is not a substitute: it is applied once when the feature starts, so it cannot follow navigation.

Automatically instrumented `URLSession` spans have no call site to tag. Do **not** reach for `eventMapper` to fill the gap by reading a "current route" variable: the mapper runs when the span finishes, so a request that starts on one view and completes after navigation would be labelled with the view the user ended on. If you tag those spans from a mapper, resolve the route from `span.startTime` against a thread-safe route history rather than from the route that is current when the mapper runs.

`view.name` makes spans searchable and groupable by view. It does not add the `_dd.*` RUM correlation tags, which are only set from a RUM context.

### Event Modification
- **`eventMapper`** — `@Sendable (SpanEvent) -> SpanEvent`. Modify spans before upload (e.g. scrub sensitive data, override tags). Cannot drop spans — must return an event. Runs on a background thread; keep it fast and `Sendable`-safe. Do not dispatch to other queues from it: dispatching synchronously to the main queue (e.g. `DispatchQueue.main.sync`) may cause a deadlock.

### Client-Side Stats (APM)
- **`computeClientSideStats`** (default: `false`) — when enabled, the SDK aggregates APM stats (request hits, errors, and latency distributions) on-device from eligible finished spans, including sampled-out ones, and uploads them to the Datadog stats intake. Eligible spans are top-level and measured spans, and spans of kind `client`, `server`, `producer` or `consumer`. Uploaded spans are stamped with `_dd.compute_stats=0` so the backend does not compute stats for the same traffic again; when it is disabled, a `_dd.compute_stats` tag set by the app is uploaded unchanged. Enabling it does not change which spans are uploaded. Aggregation and upload respect tracking consent, and `Datadog.clearAllData()` also clears the stats still in memory. Stats are written to storage every 30 seconds, on a best-effort basis while the app may be suspended, and on macOS when the app terminates. Requests tracked by RUM `urlSessionTracking` produce no Trace span, so they are not aggregated. Also available on `DDTraceConfiguration` from Objective-C. The deprecated `featureFlags[.clientSideStats]` (`client_side_stats` in `DDTraceConfiguration.featureFlags`, a property that is itself deprecated) still enables it, even when `computeClientSideStats` is `false`.
- **Cardinality limit**: each time bucket retains at most 100 regular groups across deployments, plus one overflow group per deployment. Extra keys are aggregated under service `tracer_blocked_value`, preserving counts and latency statistics by deployment but excluding that traffic from queries filtered to the original service. Overflow is exported with its bucket, never early. A bucket holds at most 10 overflow groups; spans of further deployments are dropped and counted in telemetry. Only the version can change at runtime, so this needs spans from more than 10 versions ending in the same bucket. This bounds retained groups per bucket, not total SDK memory. A bucket larger than 500 KB, under half the 1 MB storage event limit and possible with wide latency ranges, is stored in pieces that are merged again at upload; pieces in different requests set `SplitPayload`. A group too large to store even alone, only possible with very long strings in the group or its bucket metadata, is dropped, logged and counted in telemetry.
- **Service entries**: root spans, children of explicitly remote contexts, and local children whose `service.name` differs from their parent's are top-level for stats. Service overrides are captured when the child finishes, before event mapping, including updates made after span creation. Automatic `URLSession` spans compare with the span that was active when the request was instrumented, when that span is their parent. This intentionally differs from Go's start-time classification; later parent changes do not reclassify finished children. The parent ID and uploaded span fields are unchanged. OpenTelemetry children compare with the parent span object (explicit or active), or, when only the parent's context is known (such as a bare local `SpanContext`), with the span of that context if it is an OpenTelemetry span started by the same SDK instance and has not ended yet: the tracer keeps the services of its unfinished OpenTelemetry spans by trace and span ID, without retaining the spans. A bare local `SpanContext` whose span has already ended, was released, or comes from another SDK instance has no service metadata and is not assumed to be remote, so its child is not a service entry; pass the parent span instead. `SpanEvent.serviceName` is read-only: adding a `service.name` tag in an event mapper does not override that field or create a service boundary. No child stats are buffered waiting for a parent to finish.
- **Callbacks run for sampled-out spans**: when client-side stats are enabled, the event mapper also runs for sampled-out spans, on the core context queue, and `spanCustomization` also runs for automatic `URLSession` spans that are built only for stats, on the thread that completes the request interception. This is intentional: stats are built from the mapped and sanitized event, so data the mapper scrubs or rewrites never reaches stats. These spans are still not uploaded. Keep both callbacks fast, since they run for every finished span rather than only for sampled-in ones.
- **`customStatsEndpoint`** (default: `nil`) — overrides the client-side stats intake URL. Independent of `customEndpoint` (spans) and has no effect unless client-side stats are enabled. Also available on `DDTraceConfiguration` from Objective-C.

### Manual Header Propagation
For non-`URLSession` HTTP clients, build headers yourself:
- `HTTPHeadersWriter(traceContextInjection:)` — Datadog headers
- `W3CHTTPHeadersWriter()` — W3C `tracecontext` (all params have defaults)
- `B3HTTPHeadersWriter(injectEncoding:)` — B3 single or multi
- Pass a writer to `tracer.inject(spanContext:writer:)`, then read `writer.traceHeaderFields` and copy them into your request.

## Remote Configuration

When `Datadog.Configuration.remoteConfiguration` is set, Core fetches and caches a configuration document from the Datadog CDN. If one is available (from cache or from the initial fetch) when `Trace.enable(with:)` runs, it is merged onto the in-code `Trace.Configuration` **once**, before the feature starts — not applied live afterward, so a later CDN refresh during the same session has no effect until the next process launch.

- Trace's remote configuration only overrides `sampleRate`, the default tracer's span sample rate. A parameter the remote configuration omits (or `nil`, when none was fetched) keeps its in-code value.
- Distributed-tracing enablement (first-party hosts, `firstPartyHostsTracing`, header/propagator types, injection strategy) is **not** owned by Trace's remote configuration — it is owned by RUM's, to avoid registering overlapping URLSession handlers when both modules are enabled. See `DatadogRUM/RUM_FEATURE.md#remote-configuration` and `RUMConfiguration+RemoteConfiguration.swift`.
- See `TraceConfiguration+RemoteConfiguration.swift` for the merge logic.

## Common Troubleshooting Patterns

### "No traces appearing"
1. Check `Datadog.initialize()` and `Trace.enable()` were called.
2. For manual spans, verify `Trace.Configuration.sampleRate` is > 0. For automatic URLSession network instrumentation, verify `firstPartyHostsTracing.sampleRate` is > 0; for propagated or RUM resource trace contexts, also verify any composed RUM session rate is > 0.
3. Verify spans are actually finished (`span.finish()`) — unfinished spans are not sent.
4. Check the `eventMapper` is not raising / corrupting the event.

### "Network requests not traced"
1. `urlSessionTracking` must be configured on `Trace.Configuration` — Trace is not connected to automatic URLSession instrumentation by default.
2. The request URL's host must match a host in `firstPartyHostsTracing` (no `http(s)://` prefix in the configured hosts).
3. Verify the URLSession distributed tracing sample rate (`firstPartyHostsTracing` `sampleRate`) is > 0. If debugging propagated headers or RUM resource trace context, also verify the composed RUM session and first-party tracing rate is > 0.
4. Avoid overlapping Trace `urlSessionTracking` and RUM `urlSessionTracking` for the same requests. If RUM owns resource tracking, configure RUM `urlSessionTracking.firstPartyHostsTracing` for APM correlation instead of also enabling Trace URLSession tracking for those requests.
5. `URLSessionInstrumentation.enableDurationBreakdown(...)` is only needed for DNS / SSL / TTFB timing, not for basic automatic URLSession tracing. For HTTP clients not covered by `URLSession` instrumentation, wrap the request in a manual span and, if the client exposes outbound header mutation, copy headers from `HTTPHeadersWriter` / `W3CHTTPHeadersWriter` / `B3HTTPHeadersWriter` into the client's request/header API.

### "Resource name shows just `404`"
This is the default `redactedStatusCodes: [404]` redaction. Pass an empty set on `URLSessionTracking(redactedStatusCodes:)` to disable, or pass a custom set to control which status codes get redacted.

### "Span not linked to RUM session"
1. Make sure `RUM.enable(...)` is called and a RUM session is active.
2. Verify the RUM session is sampled in (`RUM.Configuration.sessionSampleRate`); sampled-out RUM sessions do not add RUM linkage tags to spans.
3. Verify `bundleWithRumEnabled: true` (default).
4. Spans created before RUM is enabled or outside an active RUM view may miss some `_dd.*` tags.

### "Child span has no parent"
Child spans inherit the active span only when one is set. Either pass a parent context explicitly via `startSpan(operationName:childOf:)`, or call `parent.setActive()` before creating children in the same execution context.

### "Tracer.shared() returns no-op"
Returned when `Datadog.initialize()` was not called or `Trace.enable()` was not called. Errors are printed via `consolePrint` — check the console for `ProgrammerError` messages.

## Feature Interactions

- **RUM**: When `bundleWithRumEnabled` is `true` and the associated RUM session is sampled in, spans are enriched with RUM view / session / action IDs so traces and RUM events can be correlated. Manual spans capture this context when the span starts; automatic URLSession spans preserve available request-time RUM ownership instead of adopting the view active at completion. For URLSession distributed tracing, an active RUM session also makes propagated trace context and RUM resource trace decisions deterministic by composing `firstPartyHostsTracing.sampleRate` with the RUM session sample rate. That decision does not depend on the RUM context broadcast: it is read synchronously, so it is already in place for the first request after `RUM.enable()`.
- **Logs**: `OTSpan.log(...)` and `OTSpan.setError(...)` write through the Logs feature. If `DatadogLogs` is not enabled, logs attached to spans are dropped (with a warning); the span itself is still sent.
- **Crash Reporting**: Independent — crashes do not require Trace.
- **WebView Tracking**: Independent — see `DatadogWebViewTracking/Sources/WebViewTracking.swift`.
- **OpenTelemetry**: Use `OTelTracerProvider` to drive the standard OpenTelemetry API on top of Datadog Trace.
- **Remote Configuration**: only overrides the default tracer's `sampleRate`; distributed-tracing enablement via remote config is owned by RUM — see [Remote Configuration](#remote-configuration)

## Additional Context

- `Tracer.shared(in:)` returns the OpenTracing `OTTracer`; `OTelTracerProvider` returns the OpenTelemetry `Tracer`. Both are backed by the same internal tracer — choose whichever API fits your codebase.
- The default tracer's `sampleRate` decides which spans are kept; manual `keepTrace()` / `dropTrace()` overrides that decision for the whole trace, and should be called on the root span right after creation so that propagation carries the correct sampling priority.
- For the OpenTelemetry tracer provider, `instrumentationName`, `instrumentationVersion`, `schemaUrl` and `attributes` parameters are accepted for API compatibility but ignored — configure tags via `Trace.Configuration.tags`.
- Automatic `URLSession` network instrumentation relies on swizzling; if your app already swizzles `URLSession` itself, validate behavior in integration tests.
- Automatic URLSession spans sanitize inconsistent task timing by using `max(startTime, endTime)` for finish time, non-suspended-duration ranges, and background-state lookup.
