# Unreleased

# 3.24.0 / 16-12-2026

- [FEATURE] Add macOS support for native AppKit and SwiftUI apps on macOS 12.0 and later, through Swift Package Manager. RUM, Logs, Trace, Crash Reporting, WebView Tracking, and Feature Flags are available. Session Replay and Profiling are not available on macOS, and Mac Catalyst apps are not supported. Available since 3.23.0. See [#3440][]
- [FEATURE] Flags: Add `FlagDetails.flagMetadata`. It holds split features as `__dd_feature.<key>` entries. See [#3468][]
- [FEATURE] Remote configuration can override `RUM.Configuration.URLSessionTracking.disallowList`. See [#3501][]
- [FEATURE] Flags: Add `trackExposures` and `trackEvaluations` to `FlagsClient.Configuration`, so a client can evaluate flags without logging exposures or reporting evaluations to the evaluations intake and RUM, while other clients keep both. These settings only narrow the matching `Flags.Configuration` settings. See [#3510][]
- [FEATURE] Flags: Add `Flags.Configuration.staleAfter` and `Flags.Configuration.expireAfter` to limit the age of served flags from the start of their request, until `setEvaluationContext` fetches new flags. Past `staleAfter`, the client still serves the flags with reason `STALE`, and the state becomes `.stale`. Past `expireAfter`, the client state becomes `.error` and evaluations return defaults until a new response arrives. Both are off by default. Adds `FlagsError.flagsExpired`; exhaustive switches need the new case. See [#3544][]
- [IMPROVEMENT] Flatten dictionary values in span tags set through Swift APIs into one tag per leaf field (e.g. `context.foo`) instead of a single JSON string tag. See [#3067][]
- [IMPROVEMENT] Flatten dictionary values in span tags set through Objective-C APIs, and add `setTag:dictionaryValue:` to `OTSpan`. See [#3392][]
- [IMPROVEMENT] Flags: With `trackExposures` set to `false`, the SDK keeps deduplicating exposures. See [#3468][]
- [IMPROVEMENT] Flags: `FlagDetails` equality compares the public fields. See [#3468][]
- [IMPROVEMENT] Add `Trace.Configuration.computeClientSideStats` and `DDTraceConfiguration.computeClientSideStats` to enable client-side APM stats. `featureFlags[.clientSideStats]` and the Objective-C `client_side_stats` flag are deprecated and still work. See [#3518][]
- [IMPROVEMENT] Session Replay: Allow cross-platform SDKs to mark their own text and image views for privacy masking in the composition tree recording pipeline. See [#3563][]
- [IMPROVEMENT] Flags: Fetch precomputed flag assignments from the `compute.ff-cdn.<site>` host instead of `preview.ff-cdn.<site>`. See [#3582][]
- [FIX] Flags: Return the default value from `Int` reads of numeric values with a fractional part, for example `4503599627370497.5`; details getters report `.typeMismatch`. Before, these reads could return a rounded value. See [#3397][]
- [FIX] Flags: Return the default value from reads of numeric values that overflow `Double`, or of nonzero values that round to zero, for example `1e400` and `1e-400`. Before, one such value made the whole response invalid. See [#3397][]
- [FIX] Flags: Return the default value from numeric reads of whole values that neither `Int` nor `Double` represents exactly, for example `100000000000000000001`. Before, reading `100000000000000000001` as `Double` returned `1e20`. `snapshot()` omits these assignments. See [#3397][]
- [FIX] Flags: Keep flag keys that differ only in Unicode normalization separate in reads, exposures, and evaluations. See [#3397][]
- [FIX] Provide response data to `resourceAttributesProvider` for `URLSession.data(for:)` and `data(from:)` async/await requests. See [#1680](https://github.com/DataDog/dd-sdk-ios/issues/1680) and [#3481][]
- [FIX] Fix lost global RUM attribute updates when `addAttribute`, `addAttributes` or `removeAttribute` are called concurrently from multiple threads. See [#3488][]
- [FIX] Fix outdated global RUM attributes in crash and fatal app hang reports when attributes are updated concurrently from multiple threads. See [#3490][]
- [FIX] Fix malformed hex strings for session replay colors outside the sRGB gamut, such as Display P3 colors. Their channels are now clamped to sRGB. See [#3504][]
- [FIX] Record matching flag exposures again after tracking consent is denied and later granted. See [#3538][]
- [FIX] Fix `Datadog.clearAllData()` blocking the calling thread, and event writes stalling, while client-side APM stats are exported. See [#3539][]
- [FIX] Stop native CPU sampling during profiling teardown. See [#3540][]
- [FIX] Preserve global RUM attributes in the final view update when starting another view with the same key. See [#3552][]
- [FIX] Fix composition tree recording in Session Replay dropping visible content inside SwiftUI views with effects such as shadows when the top of the view scrolls offscreen. See [#3576][]
- [FIX] Fix SDK initialization failing on tvOS devices when `remoteConfiguration` is set. See [#3578][]
- [FIX] Fix fatal App Hangs not marking their RUM view as crashed when the view was updated during the hang. See [#3581][]
- [FIX] Apply `errorEventMapper` to fatal App Hangs and Watchdog Terminations. See [#3581][]
- [FIX] Stop reporting Watchdog Terminations for apps killed while in the background after a background launch, or after moving to the background while RUM was starting. See [#3586][]
- [FIX] Report Watchdog Terminations for apps killed while inactive in the foreground, such as a hang during launch. See [#3586][]
- [FIX] RUM: Stop recording events under two sessions when a session stopped with `stopSession()` still has a pending resource when it times out or reaches its maximum duration. See [#3594][]
- [FIX] Fix text masking in Session Replay composition tree recording leaving the first letter of some text visible when the text starts at the edge of its layer. See [#3596][]
- [FIX] Fix a Session Replay crash when computing the font size of text with a non-finite frame. See [#3599][]
- [FIX] Fix Session Replay recording a single gray shape instead of the screen when a `UISplitViewController` is collapsed on iOS 27. See [#3601][]

# 3.23.0 / 24-11-2026

- [FEATURE] Add the anonymous user ID to Trace spans as `meta.usr.anonymous_id`. See [#3480][]
- [FEATURE] Flags: Add subject authorization for protected flag environments. When authorization fails, prevent a subject from using flag assignments retained for another subject. Adds `FlagsError.assignmentAuthorizationFailed` and `FlagEvaluationError.general`; exhaustive switches need the new cases. See [#3445][]
- [IMPROVEMENT] Add stack trace support to RUM monitor `stopResourceWithError` API. See [#3422][]
- [IMPROVEMENT] Add `stopResourceWithErrorWithResourceKey:message:type:stack:response:attributes:` to `DDRUMMonitor` to report a resource error's type and stack trace from Objective-C. See [#3457][]
- [IMPROVEMENT] Flags: Protect evaluation telemetry by default. Targeting keys are hashed and the evaluation context is omitted unless the flags configuration enables full evaluation data. Only stable error codes are reported. See [#3340][]
- [IMPROVEMENT] Add `DDProfiling` and `DDProfilingConfiguration` to configure and enable native profiling from Objective-C integrations. See [#3465][]
- [IMPROVEMENT] Add `addErrorWithMessage:type:stack:source:attributes:` to `DDRUMMonitor` to report an error type from Objective-C. See [#3458][]
- [IMPROVEMENT] RUM: Allow cross-platform SDKs to report the first frame used for Time to Initial Display (TTID). See [#3462][]
- [IMPROVEMENT] Flags: Send the SDK's `service` in the `dd-service` header on flag requests, the same service RUM reports, so Usage Attribution can split Feature Flags usage by service. See [#3469][]
- [IMPROVEMENT] Send full RUM view events less often when view updates are enabled: every 10th view update instead of every 6th. This reduces view payload size. See [#3491][]
- [FIX] Flags: `getIntegerValue`, `getDoubleValue` and their details variants now return the flag value when it converts between `Int` and `Double` without loss. Before, some of these reads returned the default value with `.typeMismatch`. See [#3399][]
- [FIX] Fix rounded corners in Session Replay composition tree recordings. See [#3464][]
- [FIX] Preserve rounded borders on transparent layers in composition tree recordings. See [#3466][]
- [FIX] Fix a crash when the app launch vitals (TTID/TTFD) were written after the RUM session that received them was deallocated. See [#3479][]
- [FIX] Fix Liquid Glass slider and switch thumb rendering during interactions in Session Replay. See [#3482][]
- [FIX] Fix an `unrecognized selector` crash for `typeDescription` when tapping SwiftUI views with RUM action tracking, in Debug builds that link `DatadogRUM` statically. See [#3489][]
- [FIX] Fix Liquid Glass tab bar rendering in Session Replay, including tab selections, tab accessory backgrounds, and missing tab icons. See [#3492][]
- [FIX] Fix possible crashes and lost updates when user info, account info or tracking consent APIs are called concurrently from multiple threads. See [#3463][]

# 3.22.0 / 12-11-2026

- [FEATURE] Flags: Add `Flags.Configuration.flagSelection` to load only the flags that match the given tags or key patterns. See [#3344][]
- [FEATURE] Flags: Add per-subject experimentation opt-out through `FlagsClient.Configuration.experimentationOptOutMode`. The `dd_experimentation_opt_out_at` context attribute supports `.immediate` and `.futureExperimentsOnly` modes. Adds `FlagsError.invalidContext` and `FlagEvaluationError.invalidContext`; exhaustive switches need the new case. Timestamps use proleptic Gregorian dates with UTC year bounds. Filtered responses are rejected when no subject opt-out applies. See [#3338][]
- [IMPROVEMENT] Send only new or grown slow frames in RUM view updates, and merge consecutive slow frames into one. See [#3290][]
- [FIX] Fix profiler crashes during process-exit cleanup and when memory allocation fails during sample aggregation. See [#3419][]
- [FIX] Flags: Send `Flags.Configuration.customFlagsHeaders` only to `customFlagsEndpoint`, not to the default Datadog endpoint. See [#3442][]
- [FIX] Apply Session Replay `textAndInputPrivacy` overrides when masking `UISwitch`, `UISlider`, `UIStepper`, the selected segment of `UISegmentedControl`, and inline `UIDatePicker`. These controls previously used only the global privacy level. See [#3407][]
- [FIX] Merge SDK baggage into existing first-party request headers during Trace URLSession tracking. See [#3410][]
- [FIX] RUM operation step events now report the active view's name. See [#3406][]
- [FIX] Avoid a Session Replay crash when Core Image cannot allocate an intermediate buffer. See [#3384][]
- [FIX] Flags: Return the served value from Double reads, such as `getDoubleValue` and `getDoubleDetails`, of numeric flags with a whole-number value, for example `1`. Before, these reads returned the default value with a `.typeMismatch` error and logged no exposure. See [#3388][]
- [FIX] Stop reporting watchdog terminations into a RUM session stopped with `stopSession()`. Before, a watchdog termination after the stop was reported in the stopped session's last view. See [#3352][]
- [FIX] Flags: Stop reporting assignment fetch failures as SDK defects and log them as warnings. See [#3307][]

# 3.21.0 / 29-10-2026

- [IMPROVEMENT] Track RUM events and crashes on macOS when no view is active, for example after the last window closes or in a menu bar app. See [#3351][]
- [FIX] Stop attributing crashes to a RUM session stopped with `stopSession()`. Before, with background events tracking enabled, a crash in the background after the stop was reported into the stopped session. See [#3321][]
- [IMPROVEMENT] Add support for `unreal` source for cross-platform RUM events from Unreal Engine applications. See [#3353][]
- [FEATURE] Flags: Add retained first-flags client events with per-registration cancellation. See [#3269][]
- [FIX] Stop reporting slow frames and slow rendering for RUM views on macOS and watchOS, where rendering is not measured yet. See [#3319][]
- [FIX] Prevent crashes when recording certain SwiftUI views with Session Replay's `compositionTreeRecording` feature on iOS 17 and earlier. See [#3330][]
- [FEATURE] Add experimental client-side APM stats, enabled with `Trace.Configuration.featureFlags[.clientSideStats]`, or with `client_side_stats` in `DDTraceConfiguration.featureFlags` from Objective-C. The SDK aggregates request counts, error counts and latency distributions on-device from eligible finished spans, independently of trace upload sampling. Disabled by default. See [#3301][]
- [FIX] Start the `DatadogFlags` assignments request without waiting for the initial cache read, and report successful assignments before cache persistence. See [#3078][]
- [FIX] NSPrivacyAccessedAPICategoryFileTimestamp added to DatadogCore's privacy manifest as required. See [#3339][]
- [IMPROVEMENT] Overlapping `FlagsClient.setEvaluationContext` calls no longer let an earlier result replace assignments for a newer context. Earlier calls still complete, and listeners skip state notifications superseded before delivery. Fetch-result completions run on a global utility queue. See [#3078][]
- [IMPROVEMENT] Keep capturing HTTP headers that fit after one exceeds the 2 KB limit. See [#3332][]
- [IMPROVEMENT] Reduce image resource sizes with WebP encoding and speed up image hashing in Session Replay's experimental composition tree recorder. See [#3336][]
- [FIX] Attribute a TTFD vital reported before the TTID is written to the view and connectivity active when `reportAppFullyDisplayed()` was called, instead of the TTID's view. See [#3317][]. (Thanks [@thedavidharris][])
- [FIX] Fix profile sample timestamps after device sleep and stop attaching app hangs and long tasks that the profile did not sample. See [#3342][]

# 3.20.0 / 19-10-2026

- [FEATURE] Support obfuscated keys in precomputed Flags assignments without changing evaluation calls or telemetry keys. The preview snapshot API returns `nil` for obfuscated assignments.
- [FIX] Prevent incorrect RUM session expiration caused by device clock changes or cross-platform timestamp differences. See [#3288][]
- [IMPROVEMENT] Flags: Report `CACHED` for disk-restored assignments and use that effective reason for evaluation telemetry.
- [FEATURE] Add `spanCustomization` to `Trace.Configuration.URLSessionTracking` to customize spans created for intercepted network requests, for example to add request-based tags. See [#2741][]
- [IMPROVEMENT] Include the application build number (`CFBundleVersion`) in trace spans as `build_version`. See [#3286][]
- [FIX] Keep automatic URLSession spans linked to the RUM view and session captured when each request starts. See [#3220][]
- [FIX] Reduce the risk of SwiftUI crashes during Session Replay recording by avoiding copies of unrelated view cache data. See [#3245][]
- [FIX] Ensure repeated or concurrent URLSession task resumes apply request customization and start tracking only once per SDK instance. See [#3215][]
- [IMPROVEMENT] Stop resolving `dd-sdk-swift-testing` when integrating the SDK through Swift Package Manager. See [#3282][]
- [IMPROVEMENT] Stop uploading RUM view update events that a newer full view event in the same batch already covers. This reduces view update payload size. See [#3285][]
- [FIX] Report failed URLSession body transfers as network errors with their received HTTP status, and keep late Resource completions from changing another view's action counters. See [#3218][]

# 3.19.0 / 30-09-2026

- [IMPROVEMENT] Enable RUM view update (delta) events by default. Views that update often now send a smaller payload. See [#3233][]
- [FIX] Release the RUM display-link observer and its frame readers when their owner is released. See [#3216][]
- [FIX] Pin KSCrash to exact version 2.5.1 via SPM to prevent silently resolving newer, unvetted releases. See [#3232][]
- [FIX] Keep attributes isolated when returning to a previously tracked RUM view while its earlier resources are still pending. See [#3217][]
- [IMPROVEMENT] Increase the maximum number of custom attributes per event from 256 to 1900 in RUM, Logs, and Traces. In RUM, the limit applies to `context`, `usr`, and `account` independently; in Logs and Traces, those attributes are encoded into a single JSON object, so they share one limit. Log `usr` and `account` extra attributes are now limited as well. See [#3198][]
- [IMPROVEMENT] Require Swift tools version 6.2 (Xcode 26) to resolve the package with Swift Package Manager. See [#3231][]
- [FIX] Report slow frame and freeze rates for RUM views when navigation starts a new view without calling `stopView()` on the previous one. See [#3237][]
- [FIX] Traced requests created immediately after SDK initialization now use the RUM session's sampling decision and inject that session's ID. Automatic URLSession spans no longer receive an independently sampled decision while waiting for RUM context. See [#3221][]

# 3.18.0 / 21-09-2026

- [FIX] Preserve delayed WebView correlation for long-lived active native RUM views.
- [FEATURE] Add CPU-time samples alongside wall-time samples by default for application launch and Continuous Profiling. See [#3195][]
- [IMPROVEMENT] Migrate `DatadogProfiling` to Swift 6. See [#3186][]
- [FIX] Fix truncated profiler stacks on arm64e-capable devices by handling pointer authentication when unwinding stack frames. See [#3200][]
- [FIX] Resolve the RUM session sampling decision synchronously in `RUM.enable()`, so WebViews instrumented immediately after initialization get a decision consistent with the session. See [#3183][]
- [IMPROVEMENT] Populate RUM Resource `delivery_type` and `transfer_size` from network cache signals, replacing the mobile-only `local_cache_hit` field. See [#3187][]
- [IMPROVEMENT] Add the `view.name` tag to spans enriched with a sampled-in RUM context, so APM spans can be searched and grouped by RUM view. A `view.name` already set on the span is preserved. See [#3208][]

# 3.17.0 / 09-09-2026

- [FEATURE] Add a configurable initialization timeout for the first Datadog Flags evaluation context. See [#3167][]
- [FEATURE] Add `remoteConfiguration` to `Datadog.Configuration`, set with `RemoteConfiguration(id:)`, to fetch and cache the remote configuration document from the Datadog CDN at SDK startup. See [#2919][]
- [IMPROVEMENT] Bump minimum deployment targets to iOS 15.0, tvOS 15.0, and watchOS 9.0. See [#3155][]
- [FEATURE] Add `CrashReporting.Configuration.appHangBacktraceEnabled` to opt out of stack trace collection in App Hang errors while keeping Crash Reporting enabled. See [#3136][]
- [IMPROVEMENT] Report cross-platform-specific instrumentation types (Flutter, React Native, Unity, Kotlin Multiplatform) for RUM views in SDK telemetry. See [#3165][]
- [IMPROVEMENT] Return `nil` carrier info on iOS 16+ since `CTCarrier` is deprecated with no replacement. See [#3164][]

# 3.16.0 / 19-08-2026

- [FEATURE] Add an experimental Core Animation recording pipeline for Session Replay, available through the `compositionTreeRecording` feature flag. See [#3127][]
- [FEATURE] Add `disallowList` to `RUM.Configuration.URLSessionTracking` to exclude URLs from automatic RUM resource tracking, with `*` wildcard support. [#3097][]
- [IMPROVEMENT] Forward `local_cache_hit` signal on RUM resources [#3074][]
- [FIX] Fix `EXC_BREAKPOINT` crash when a log or RUM attribute's `encode(to:)` throws after partially encoding a value. [#3134][]

# 3.15.0 / 05-08-2026

- [FEATURE] Add support for UK1 Datadog Site. See [#3087][]
- [FEATURE] Improve Session Replay capture fidelity for visual effects, embedded content, and gradients. See [#3057][] [#3061][] [#3066][] [#3089][] [#3092][] [#3098][] [#3109][]
- [FIX] onSessionStart is now called only after sampling information used by WebView Tracking is in place, avoiding missing traces in early requests. See [#3104][]
- [FIX] Fix crash when defining `onSessionStart` in RUM configuration in Swift 6 projects. See [#3106][]
- [FIX] Merge WebView RUM `ddtags` by key to avoid duplicate keys. See [#3073][]
- [IMPROVEMENT] Bump KSCrash to 2.5.1. See [#3102][]

# 3.14.0 / 15-07-2026

- [FEATURE] Add Continuous Profiling with RUM correlation for app hangs, long tasks, operations, and app start vitals (TTID/TTFD). See [#3051][]
- [FEATURE] Add a preview snapshot API to `DatadogFlags` for reading cached precomputed feature flag assignments without recording evaluations. See [#2937][]

# 3.13.0 / 30-06-2026

- [FEATURE] Expose `allocationKey` as a top-level property on `FlagDetails` for callers using `getDetails(key:defaultValue:)`. See [#2989][]
- [FEATURE] Add wildcard host pattern support to WebView tracking via `WebViewTracking.enable(webView:hostPatterns:)`. See [#2963][]
- [FIX] Fix `DatadogFlags` exposure deduplication so assignment changes for the same subject and flag emit new exposure events. See [#2987][]
- [IMPROVEMENT] DatadogTrace now leverages Swift 6 compile time checking against data races. Types like `DDSpan` and `OTSpan` are now marked as Sendable and can be used safely across isolation barriers. External dependency `opentelemetry-swift-core` version was updated to 2.5.0. See [#2876][]
- [FIX] Fix watchOS uploads blocked by NWPathMonitor always reporting no reachability. See [#2975][]
- [FIX] Fix several instances where misaligned memory could be loaded without proper checking. See [#2995][]
- [FIX] Prevent OOM in `URLSessionInstrumentation.enableDurationBreakdown`: media response bodies are no longer buffered; all other bodies are capped at 512 KB. The `data` parameter of `resourceAttributesProvider` reflects these constraints. See [#3019][]
- [FEATURE] Add wildcard host pattern matching to first-party hosts tracing. See [#2981][]

# 3.12.0 / 05-06-2026

- [FEATURE] Instrumented Web Views now have their tracing decision consistent with the native SDK. See [#2859][]
- [IMPROVEMENT] Align public RUM session IDs with event formatting. See [#2956][]
- [IMPROVEMENT] Add `logger` case to `RUMErrorSource` (Swift) and `DDRUMErrorSource` (Obj-C) for cross-platform parity. See [#2952][]
- [FIX] Prevent a crash from `VitalCPUReader` when the CPU tick counter rolls over. See [#2968][]
- [FIX] Prevent crash misattribution when an inactive RUM view emits a terminal event after `stopResource()`. See [#2948][]
- [FIX] Fix wrong types in the `objc_LogEventDevice` properties definition. See [#2966][]
- [FIX] Expose RUM operation options to Objective-C from `DatadogRUM`. See [#2969][]
- [IMPROVEMENT] Add Objective-C API support for custom SDK instance names across all modules. See [#2955][]

# 3.11.1 / 28-05-2026

- [FIX] Prevent crash in `TracingURLSessionHandler` when wall-clock adjustments produce an inverted start/end timestamp pair during a tracked URL request. See [#2941][]
- [FIX] Fix `NSInvalidArgumentException` ("unrecognized selector") crash in automatic scroll action tracking when UIKit dispatches a cached delegate method after the original `UIScrollViewDelegate` has been deallocated. See [#2942][].
- [IMPROVEMENT] Add `trackScrollAndSwipeActions` feature flag in RUM configuration to opt out of automatic scroll and swipe action tracking. See [#2944][].

# 3.11.0 / 12-05-2026

- [IMPROVEMENT] Add support for `maui` source for cross-platform RUM events from .NET MAUI applications. See [#2891][]
- [FEATURE] Add client state management to `DatadogFlags` module. See [#2719][]
- [IMPROVEMENT] Skip malformed RUM attributes individually instead of dropping the entire event, and log clear error messages. See [#2844][]
- [FIX] Propagate native `anonymous_id` to WebView RUM and Log events. See [#2847][]
- [IMPROVEMENT] Add device properties `isLowRam`, `logicalCpuCount`, `totalRam` to the `LogEvent` Objective-C API. See [#2854][]
- [IMPROVEMENT] Add `collectAccessibility` property to the Objective-C API of RUM configuration. See [#2855][]
- [IMPROVEMENT] Add Objective-C APIs for `networkSettledResourcePredicate` and `nextViewActionPredicate` of RUM configuration. See [#2856][]
- [FIX] Fix `us2_fed` intake hostname. See [#2866][]
- [FEATURE] Add `redactedStatusCodes` to `Trace.Configuration.URLSessionTracking` to configure which HTTP status codes have their resource URL replaced with the status code string in spans. Defaults to `[404]` for backward compatibility. See [#2845][]

# 3.10.0 / 16-04-2026

- [FEATURE] Add Mobile Heatmaps support. See [#2829][]
- [FEATURE] Add watchOS and visionOS support. See [#2817][]
- [FEATURE] Add support for the FedRAMP-compatible `fed2.ddog-gov.com` site. See [#2827][]
- [IMPROVEMENT] Rename RUM Operations APIs. See [#2802][]

# 3.9.1 / 16-04-2026

- [FIX] Prevent Session Replay capture from running on the swizzled `CALayer` layout call stack, avoiding AttributeGraph cycles and other errors. See [#2840][]

# 3.9.0 / 02-04-2026

- [IMPROVEMENT] Add `NWPath.linkQuality` to network info attached to Logs and Traces on supported platforms. See [#2751][]
- [IMPROVEMENT] RUM sessions, distributed traces, and Session Replay now use Knuth deterministic sampling seeded from the session UUID, maximizing the probability that a sampled session retains its traces and replay for full observability correlation. See [#2714][]
- [IMPROVEMENT] Trace now uses deterministic sampling for custom spans, based on the RUM session ID when available. See [#2794][]
- [FIX] Fix stack overflow crash when RUM scroll tracking is used alongside third-party delegate proxy libraries (e.g. RxSwift). See [#2791][]
- [FIX] When there is an active span, RUM session tracking uses it as the basis for the resource parent span and sampling decision. Starting in this release, if the active span is not sampled, session tracking falls back to making its own sampling decision based on the RUM session tracking sampling rate. See [#2807][]
- [FIX] Replace `DatadogMachProfiler` unsafe build flags with the package-level `cxxLanguageStandard` parameter. See [#2773][]

# 3.8.3 / 26-03-2026

- [FIX] Fix TOC/TOU race in RUM scroll tracking. See [#2776][]

# 3.8.2 / 17-03-2026

- [FIX] Fix crash and incorrect delegate getter return value when using RUM scroll tracking. See [#2761][]
- [FIX] Fix freeze in Session Replay when screen changes are triggered by the recording pipeline. See [#2759][]

# 3.8.1 / 13-03-2026

- [FIX] Fix crash when network instrumentation intercepts `AVAssetDownloadTask` or `AVAggregateAssetDownloadTask`. See [#2750][]

# 3.8.0 / 12-03-2026

- [FEATURE] Add OOB scroll and swipe action tracking. See [#2717][]
- [FEATURE] Add `trackResourceHeaders` configuration to capture HTTP request and response headers in RUM Resource events. See [#2721][]
- [FEATURE] RUM Resources will now be augmented with the currently active span information, specifically the parent span and trace IDs, and sampling priority and decision maker. See [#2726][]
- [IMPROVEMENT] Rename `DDRUMErrorEventErrorMeta` to `DDRUMErrorEventErrorMetaInfo`, add support of custom Objective-C runtime names for generated RUM models. See [#2705][]
- [IMPROVEMENT] Add encoded and decoded body sizes to RUM resource events. See [#2697][] and [#2699][]
- [IMPROVEMENT] Align the tags of WebView log events with the native Logs. See [#2710][]
- [FIX] Fix crash context C-string conversion in KSCrash injection. See [#2740][]

# 3.7.0 / 18-02-2026

- [FEATURE] Add evaluation logging to `DatadogFlags` module. See [#2646][]
- [FEATURE] Automatic network instrumentation now tracks `URLSession` requests without requiring delegate registration. See [#2620][]
- [FEATURE] Deprecate `URLSessionInstrumentation.enable(with:in:)` API in favor of `URLSessionInstrumentation.enableDurationBreakdown(with:in:)`. See [#2634][]
- [FEATURE] Session Replay now captures only when the screen changes, reducing work while the app is idle. See [#2674][]
- [IMPROVEMENT] Skip malformed Logs attributes individually instead of dropping the entire event, and log clear error messages. See [#2665][]
- [IMPROVEMENT] Improve span attribute encoding error messages to include attribute name and context. See [#2676][]
- [IMPROVEMENT] Expose public entities from `DatadogInternal` to prevent `DatadogInternal` imports in customer code. See [#2666][]
- [FIX] Propagate feature flags to RUM error and view events for crashes, fatal app hangs, and watchdog terminations. See [#2688][]

# 3.6.1 / 02-02-2026

- [FIX] Prevent crashes related to swapping the `__cxa_throw` function. See [#2661][]

# 3.6.0 / 28-01-2026

- [FEATURE] Add `DatadogProfiling` module to profile app launches. See [#2654][]
- [IMPROVEMENT] Add `DDLogEventUserInfo.anonymousId` property in ObjC API. See [#2640][]
- [FEATURE] Support manually keeping or dropping a trace. See [#2639][]

# 3.5.1 / 23-01-2026

- [FIX] Fix crash in App Hangs backtrace generation. See [#2647][]

# 3.5.0 / 12-01-2026

- [FEATURE] Report time to initial display (TTID). See [#2517][] [#2464][] 
- [FEATURE] Add public API to report time to full display (TTFD). See [#2522][]
- [IMPROVEMENT] Remove `application_start` action from `ApplicationLaunch`. See [#2533][]
- [FEATURE] Track Slow Frames (view hitches) by default. See [#2631][]
- [IMPROVEMENT] Upgrade `DatadogTrace` to OpenTelemetryApi 2.3.0. See [#2614][]
- [IMPROVEMENT] RUM auto-instrumentation now supports Alerts, Confirmation Dialogs and Action Sheets. See [#2612][]
- [IMPROVEMENT] Replace `PLCrashReporter` by `KSCrash` as `DatadogCrashReporting plugin. See [#2633][]

# 3.4.0 / 10-12-2025

- [FEATURE] Add support for configuring a custom version parameter in `DatadogConfiguration`. See [#2585][] (Thanks [@blimmer][])
- [FEATURE] Add support for SwiftUI vector image assets in Session Replay. See [#2599][]
- [IMPROVEMENT] Provide XCFramework without arm64e slice for Xcode 26+ compatibility. See [#2576][]
- [IMPROVEMENT] Refactor public extensions on common types in `DatadogInternal` to use the `.dd` namespace pattern, preventing namespace collisions with customer code. See [#2587][]
- [FIX] Add service and `sdk_version` tags to log requests. See [#2598][]

# 3.3.0 / 17-11-2025

- [FIX] Fix tracing header injection for sampled out requests. See [#2473][]
- [FIX] Remove GraphQL headers from request after processing it. See [#2566][]
- [FEATURE] Support errors for GraphQL requests. See [#2552][]

# 3.2.0 / 30-10-2025

- [FIX] Fix Logger race condition. See [#2514][]
- [FEATURE] Add `DatadogFlags` module for feature flag evaluation and management. See [#2532][]
- [FEATURE] Send data for GraphQL requests in Resource Events. See [#2501][]
- [FIX] Fix OTel parent spans with multiple sequential child spans. See [#2530][] (Thanks [@jbluntz][])
- [FIX] Fix typos in internal accessibility implementation. See [#2538][] (Thanks [@tdr-alays][])

# 3.1.0 / 18-09-2025

- [FEATURE] Add Start and End Feature Operations APIs. See [#2469][]
- [FEATURE] Send Accessibility attributes in View Updates. See [#2410][]
- [IMPROVEMENT] Add missing `versionMajor` property to the `DDLogEventOperatingSystem` definition in Objective-C. See [#2463][]
- [IMPROVEMENT] Add `ddtags` to RUM events. See [#2436][]
- [FIX] Fix `LogEvent` device types. See [#2474][]

# 3.0.0 / 02-09-2025

Release `3.0` introduces breaking changes. Follow the [Migration Guide](MIGRATION.md) to upgrade from `2.x` versions.

- [FIX] Fix `DDLogEvent.accountInfo` property initialization in case of missing account info. See [#2442][]
- [IMPROVEMENT] Update Session Replay batch maximum age to 5hrs. See [#2455][]
- [IMPROVEMENT] Update the default tracing sampling rate to 100%. See [#2253][] 
- [IMPROVEMENT] Update the default TraceContextInjection to `.sampled`. See [#2253][]
- [IMPROVEMENT] Enforce head-based sampling on Trace by default. See [#2288][]
- [IMPROVEMENT] Sample traces according to `session.id`. See [#2364][]
- [IMPROVEMENT] Migrate all Obj-c interfaces to corresponding modules. See [#2286][] [#2295][] 
- [IMPROVEMENT] Remove `DatadogObjc` module. See [#2298][]
- [IMPROVEMENT] Remove Alamofire extension. See [#2309][]
- [IMPROVEMENT] Improve Memory vital collected using `phys_footprint`. See [#2310][] 
- [IMPROVEMENT] Align attribute propagation mechanism. See [#2291][] [#2305][]
- [IMPROVEMENT] Stop reporting App hangs and Watchdog terminations for iOS widgets. See [#2326][]   
- [IMPROVEMENT] Align `os` and `device` attributes across all product features. See [#2322][]
- [IMPROVEMENT] Remove fatal errors from Logs. See [#2359][]
- [IMPROVEMENT] Introduce new category for network errors. See [#2341][]
- [IMPROVEMENT] Add opt-out API to disable tracking memory warnings as RUM Errors. See [#2355][]
- [IMPROVEMENT] Improve SwiftUI system image and SF symbol capture in Session Replay through shape SVG recording, image maskColor support, and drawing rasterization. See [#2432][] [#2428][] [#2391][]

# 2.30.0 / 28-07-2025
- [FEATURE] Add SwiftUI support for Session Replay privacy overrides. See [#2333][]
- [FEATURE] Add Clear User Info API. See [#2369][]
- [FEATURE] Collect battery and locale attributes. See [#2351][] [#2327][]
- [IMPROVEMENT] Add `accountInfo` property to `DDLogEvent`. See [#2360][]
- [IMPROVEMENT] Improve Time To Network Settled calculation when `URLSessionTaskMetrics` is available. See [#2405][]
- [IMPROVEMENT] Expand Action Tracking to other UI components [#2348][]
- [IMPROVEMENT] Improve backtrace collection and error messages [#2395][]
- [IMPROVEMENT] Fix SwiftUI Auto-tracking ObjC APIs [#2344][]
- [IMPROVEMENT] Improve support of Session Replay on iOS 26 for apps built with Xcode 26 [#2354][] [#2370][] [#2355][]

# 2.29.0 / 18-06-2025

- [FEATURE] Add SwiftUI auto-tracking for views and actions. See [#2237][] [#2315][]
- [FEATURE] Add support for AP2 Datacenter. You can configure it setting `DatadogSite.ap2` on `Datadog.Configuration.site`. See [#2343][]
- [FEATURE] Add account information configuration. The account information propagates to Logs, RUM, Traces, Crash and Error Reporting. See [#2225][]

# 2.28.1 / 29-05-2025

- [FIX] Fix `RUMMethod` export from RUM. See [#2316][]

# 2.28.0 / 26-05-2025

- [IMPROVEMENT] Increase RUM batch maximum age to 24hrs. See [#2302][]
- [IMPROVEMENT] Improve feature-to-feature communication performances. See [#2304][]

# 2.27.0 / 06-05-2025

- [FEATURE] Propagate RUM session ID in request headers. See [#2201][]
- [FIX] Fix access level for `DatadogPrivate` imports. See [#2268][]

# 2.26.0 / 10-04-2025

- [FIX] Fix Fatal App Hang Duplicates. See [#2260][]

# 2.25.0 / 03-04-2025

- [FEATURE] Calculate Hang rate and Hitch rate in RUM. See [#2234][]
- [FIX] Fixed Swift 6.0.2 compatibility issue with `DatadogCrashReporting` framework. See [#2251][]
- [IMPROVEMENT] Refine errors printed from `clearAllData()`. See [#2240][]
- [IMPROVEMENT] Simplify host sanitizer logic. See [#2223][]
- [FIX] Fix view drop in SwiftUI modal navigation. See [#2236][]

# 2.24.1 / 31-03-2025

- [FIX] Do not enforce dynamic linking for OpenTelemetryApi in `DatadogTrace`. See [#2244][]

# 2.24.0 / 06-03-2025

- [FEATURE] Adds anonymous identifier configuration for RUM Sessions linking. See [#2172][]
- [FEATURE] Update `DatadogTrace` to OpenTelemetryApi 1.13.0. See [#2217][]
- [FIX] Session Replay: Fix captured displayed image frame computation when `UIImageView.contentMode` is `scaleAspectFill`. See [#2200][]
- [IMPROVEMENT] Updates `setUserInfo` to require `id` parameter. See [#2195][]

# 2.23.0 / 05-02-2025

- [FEATURE] Add Time To Network Settled metric in RUM. See [#2125][]
- [FEATURE] Add Interaction To Next View metric in RUM. See [#2153][]
- [FIX] Fix SwiftUI staling views. See [#2169][]
- [FIX] Fix SwiftUI placeholder in Session Replay when Feature Flag is disabled. See [#2170][]
- [IMPROVEMENT] Add `addAttributes` and `removeAttributes` APIs. See [#2177][]

# 2.22.1 / 30-01-2025

- [FIX] Fix memory leak in Session Replay where privacy overrides retained UIViews. See [#2182][]

# 2.22.0 / 02-01-2025

- [IMPROVEMENT] Add Datadog Configuration `backgroundTasksEnabled` ObjC API. See [#2148][]
- [FIX] Prevent Session Replay to create two full snapshots in a row. See [#2154][]

# 2.21.0 / 11-12-2024

- [FIX] Fix sporadic file overwrite during consent change, ensuring event data integrity. See [#2113][]
- [FIX] Fix trace inconsistency when using `URLSessionInterceptor` or Alamofire extension. See [#2114][]
- [IMPROVEMENT] Add Session Replay `startRecordingImmediately` ObjC API. See [#2120][]
- [IMPROVEMENT] Expose Crash Reporter Plugin Publicly. See [#2116][] (Thanks [@naftaly][]) [#2126][]

# 2.20.0 / 14-11-2024

- [FIX] Fix race condition during consent change, preventing loss of events recorded on the current thread. See [#2063][]
- [IMPROVEMENT] Support mutation of events' attributes. See [#2099][]
- [IMPROVEMENT] Add 'os' and 'device' info to Span events. See [#2104][]
- [FIX] Fix bug in SR that was enforcing full snapshot more often than needed. See [#2092][]

# 2.19.0 / 28-10-2024

- [FEATURE] Add Privacy Overrides in Session Replay. See [#2088][]
- [IMPROVEMENT] Add ObjC API for the internal logging/telemetry. See [#2073][]
- [IMPROVEMENT] Support `clipsToBounds` in Session Replay. See [#2083][]

# 2.18.0 / 25-09-2024
- [IMPROVEMENT] Add overwrite required (breaking) param to addViewLoadingTime & usage telemetry. See [#2040][]
- [FEATURE] Prevent "show password" features from revealing sensitive texts in Session Replay. See [#2050][]
- [FEATURE] Add Fine-Grained Masking configuration options to Session Replay. See [#2043][]

# 2.17.0 / 11-09-2024

- [FEATURE] Add support for view loading experimental API (addViewLoadingTime). See [#2026][]
- [IMPROVEMENT] Drop support for deprecated cocoapod specs. See [#1998][]
- [FIX] Propagate global Tracer tags to OpenTelemetry span attributes. See [#2000][]
- [FEATURE] Add Logs event mapper to ObjC API. See [#2008][]
- [IMPROVEMENT] Send retry information with network requests (eg. retry_count, last_failure_status and idempotency key). See [#1991][]
- [IMPROVEMENT] Enable app launch time on mac, macCatalyst and visionOS. See [#1888][] (Thanks [@Hengyu][])
- [FIX] Ignore network reachability on watchOS . See [#2005][] (Thanks [@jfiser-paylocity][])
- [FEATURE] Add Start / Stop API to Session Replay (start/stopRecording). See [#1986][]

# 2.16.0 / 20-08-2024

- [IMPROVEMENT] Deprecate Alamofire extension pod. See [#1966][]
- [FIX] Refresh rate vital for variable refresh rate displays when over performing. See [#1973][]
- [FIX] Alamofire extension types are deprecated now. See [#1988][]

# 2.14.2 / 26-07-2024

- [FIX] Fix CPU spikes when Watchdog Terminations tracking is enabled. See #1968
- [FIX] Fix CPU spike when recording UITabBar using SessionReplay. See #1967

# 2.15.0 / 25-07-2024

- [FEATURE] Enable DatadogCore, DatadogLogs and DatadogTrace to compile on watchOS platform. See [#1918][] (Thanks [@jfiser-paylocity][]) [#1946][]
- [IMPROVEMENT] Ability to clear feature data storage using `clearAllData` API. See [#1940][]
- [IMPROVEMENT] Send memory warning as RUM error. See [#1955][]
- [IMPROVEMENT] Decorate network span kind as `client`. See [#1963][]
- [FIX] Fix CPU spikes when Watchdog Terminations tracking is enabled. See [#1968][]
- [FIX] Fix CPU spike when recording UITabBar using SessionReplay. See [#1967][]

# 2.14.1 / 09-07-2024

- [FIX] Objc attributes interop for KMP. See [#1947][]
- [FIX] Inject backtrace reporter into Logs feature. See [#1948][]

# 2.14.0 / 04-07-2024

- [IMPROVEMENT] Use `#fileID` over `#filePath` as the default argument in errors. See [#1938][]
- [FEATURE] Add support for Watchdog Terminations tracking in RUM. See [#1917][] [#1911][] [#1912][] [#1889][]
- [IMPROVEMENT] Tabbar Icon Default Tint Color in Session Replay. See [#1906][]
- [IMPROVEMENT] Improve Nav Bar Support in Session Replay. See [#1916][]
- [IMPROVEMENT] Record Activity Indicator in Session Replay. See [#1934][]
- [IMPROVEMENT] Allow disabling app hang monitoring in ObjC API. See [#1908][]
- [IMPROVEMENT] Update RUM and Telemetry models with KMP source. See [#1925][]
- [IMPROVEMENT] Use otel-swift fork that only has APIs. See [#1930][]

# 2.11.1 / 01-07-2024

- [FIX] Fix compilation issues on Xcode 16 beta. See [#1898][]

# 2.13.0 / 13-06-2024

- [IMPROVEMENT] Bump `IPHONEOS_DEPLOYMENT_TARGET` and `TVOS_DEPLOYMENT_TARGET` from 11 to 12. See [#1891][]
- [IMPROVEMENT] Add `.connect`, `.trace`, `.options` values to `DDRUMMethod` type. See [#1886][]
- [FIX] Fix compilation issues on Xcode 16 beta. See [#1898][]

# 2.12.0 / 03-06-2024

- [IMPROVEMENT] Crash errors now include up-to-date global RUM attributes. See [#1834][]
- [FEATURE] `DatadogTrace` now supports OpenTelemetry. See [#1828][]
- [FIX] Fix crash on accessing request.allHTTPHeaderFields. See [#1843][]
- [FEATURE] Support for trace context injection configuration to allow selective injection. See [#1835][]
- [FEATURE] `DatadogWebViewTracking` is now available for Obj-C. See [#1854][]
- [FEATURE] RUM "stop session", "get session ID" and "evaluate feature flag" APIs are now available for Obj-C. See [#1853][]

# 2.11.0 / 08-05-2024

- [FEATURE] `DatadogTrace` now supports head-based sampling. See [#1794][]
- [FEATURE] Support WebView recording in Session Replay. See [#1776][]
- [IMPROVEMENT] Add `isInitialized` and `stopInstance` methods to ObjC API. See [#1800][]
- [IMPROVEMENT] Add `addUserExtraInfo` method to ObjC API. See [#1799][]
- [FIX] Add background upload capability to extensions. See [#1803][]
- [IMPROVEMENT] Start sending data immediately after SDK is initialized. See [#1798][]
- [IMPROVEMENT] Make the SDK compile on macOS 12+. See [#1711][]

# 2.10.1 / 02-05-2024

- [FIX] Use trace and span id as decimal. See [#1807][]

# 2.10.0 / 23-04-2024

- [IMPROVEMENT] Add image duplicate detection between sessions. See [#1747][]
- [FEATURE] Add support for 128 bit trace IDs. See [#1721][]
- [FEATURE] Fatal App Hangs are tracked in RUM. See [#1763][]
- [FIX] Avoid name collision with Required Reason APIs. See [#1774][]

# 2.9.0 / 11-04-2024

- [FEATURE] Call RUM's `errorEventMapper` for crashes. See [#1742][]
- [FEATURE] Support calling log event mapper for crashes. See [#1741][]
- [FIX] Fix crash in `NetworkInstrumentationFeature`. See [#1767][]
- [FIX] Remove modulemap. See [#1746][]
- [FIX] Expose objc interfaces in Session Replay module. See [#1697][]

# 2.8.1 / 20-03-2024

- [FEATURE] App Hangs are tracked as RUM errors. See [#1685][]
- [FIX] Propagate parent span in distributing tracing. See [#1627][]
- [IMPROVEMENT] Add Device's Brand, Name, and Model in LogEvent. See [#1672][] (Thanks [@aldoKelvianto][])
- [FEATURE] Improved image recording in Session Replay. See [#1592][]
- [FEATURE] Allow custom error fingerprinting on logs with a special attribute. See [#1722][]
- [FEATURE] Add global log attributes. See [#1707][]
- [FEATURE] Privacy Manifest data usage description. See [#1724][]
- [FIX] Pass through data when network request completes. See [#1696][]

# 2.7.1 / 12-02-2024

- [FIX] Privacy Report missing properties. See [#1656][]
- [FIX] Privacy manifest collision in static framework. See [#1666][]

# 2.7.0 / 25-01-2024

- [FIX] RUM session not being linked to spans. See [#1615][]
- [FIX] `URLSessionTask.resume()` swizzling in iOS 13 and 12. See [#1637][]
- [FEATURE] Allow stopping a core instance. See [#1541][]
- [FEATURE] Link crashes sent as Log events to RUM session. See [#1645][]
- [IMPROVEMENT] Add extra HTTP codes to the list of retryable status codes. See [#1639][]
- [FEATURE] Add privacy manifest to `DatadogCore`. See [#1644][]

# 2.6.0 / 09-01-2024
- [FEATURE] Add `currentSessionID(completion:)` accessor to access the current session ID.
- [FEATURE] Add `BatchProcessingLevel` configuration allowing to process more batches within single read/upload cycle. See [#1531][]
- [FIX] Use `currentRequest` instead `originalRequest` for URLSession request interception. See [#1609][]
- [FIX] Remove weak `UIViewController` references. See [#1597][]

# 2.5.1 / 20-12-2023

- [BUGFIX] Fix `view.time_spent` in RUM view events. See [#1596][]

- [FEATURE] Start RUM session on RUM init. See [#1594][]

# 2.5.0 / 08-11-2023

- [BUGFIX] Optimize Session Replay diffing algorithm. See [#1524][]
- [FEATURE] Add network instrumentation for async/await URLSession APIs. See [#1394][]
- [FEATURE] Change default tracing headers for first party hosts to use both Datadog headers and W3C `tracecontext` headers. See [#1529][]
- [FEATURE] Add tracestate headers when using W3C tracecontext. See [#1536][]
- [BUGFIX] Fix RUM ViewController leaks. See [#1533][]

# 2.4.0 / 18-10-2023

- [FEATURE] WebView Log events can be now sampled. See [#1515][]
- [BUGFIX] WebView RUM events are now dropped if mobile RUM session is not sampled. See [#1502][]
- [BUGFIX] Fix `os.name` in Log events. See [#1493][]

# 2.3.0 / 02-10-2023

- [IMPROVEMENT] Add UIBackgroundTask for uploading jobs. See [#1412][]
- [IMPROVEMENT] Report Build Number in Logs and RUM. See [#1465][]
- [BUGFIX] Fix wrong `view.name` reported in RUM crashes. See [#1488][]
- [BUGFIX] Fix RUM sessions state propagation in Crash Reporting. See [#1498][]

# 2.2.1 / 13-09-2023

- [BUGFIX] Add default RUM views and actions predicates to DatadogObjc . See [#1464][].

# 2.2.0 / 12-09-2023

- [IMPROVEMENT] Enable cross-platform SDKs to change app `version`. See [#1447][]
- [IMPROVEMENT] Enable cross-platform SDKs to edit more of telemetry configuration. See [#1456][]

# 2.1.2 / 29-08-2023

- [BUGFIX] Do not embed DatadogInternal while building Trace and RUM xcframeworks. See [#1444][].

# 2.1.1 / 22-08-2023

- [BUGFIX] `DatadogObjc` not fully available in `2.1.0`. See [#1428][].

# 2.1.0 / 18-08-2023

- [BUGFIX] Manual trace injection APIs are not available in DatadogTrace. See [#1415][].
- [BUGFIX] Fix session replay uploads to AP1 site. See [#1418][].
- [BUGFIX] Allow instantiating custom instance of the SDK after default one. See [#1413][].
- [BUGFIX] Do not propagate attributes from Errors and LongTasks to Views.
- [IMPROVEMENT] Upgrade to PLCrashReporter 1.11.1.
- [FEATURE] Report session sample rate to the backend with RUM events. See [#1410][]
- [IMPROVEMENT] Expose Session Replay to Objective-C. see [#1419][]

# 2.0.0 / 31-07-2023

Release `2.0` introduces breaking changes. Follow the [Migration Guide](MIGRATION.md) to upgrade from `1.x` versions.

- [FEATURE] Session Replay.
- [FEATURE] Support multiple SDK instances.
- [IMPROVEMENT] All relevant products (RUM, Trace, Logs, etc.) are now extracted into different modules.
- [BUGFIX] Module stability: fix name collision.

# 1.22.0 / 21-07-2023
- [BUGFIX] Fix APM local spans not correlating with RUM views. See [#1355][]
- [IMPROVEMENT] Reduce number of view updates by filtering events from payload. See [#1328][]

# 1.21.0 / 27-06-2023
- [BUGFIX] Fix TracingUUID string format. See [#1311][] (Thanks [@changm4n][])
- [BUGFIX] Rename _Datadog_Private to DatadogPrivate. See [#1331] (Thanks [@alexfanatics][])
- [IMPROVEMENT] Add context to crash when there's an active view. See [#1315][]


# 1.20.0 / 01-06-2023
- [BUGFIX] Use targetTimestamp as reference to calculate FPS for variable refresh rate displays. See [#1272][]

# 1.19.0 / 26-04-2023
- [BUGFIX] Fix view attributes override by action attributes. See [#1250][]
- [IMPROVEMENT] Add Tracer sampling rate. See [#1259][]
- [BUGFIX] Fix RUM context not being attached to log when no user action exists. See [#1264][]

# 1.18.0 / 19-04-2023
- [IMPROVEMENT] Add start reason to the session. See [#1247][]
- [IMPROVEMENT] Add ability to stop the session. See [#1219][]

# 1.17.0 / 23-03-2023
- [BUGFIX] Fix crash in `VitalInfoSampler`. See [#1216][] (Thanks [@cltnschlosser][])
- [IMPROVEMENT] Fix Xcode analysis warning. See [#1220][]
- [BUGFIX] Send crashes to both RUM and Logs. See [#1209][]

# 1.16.0 / 02-03-2023
- [IMPROVEMENT] Always create an ApplicationLaunch view on session initialization. See [#1160][]
- [BUGFIX] Remove the data race caused by sampling on the RUM thread. See [#1177][] (Thanks [@cltnschlosser][])
- [BUGFIX] Add ability to adjust configuration telemetry sampling rate. See [#1188][]

# 1.15.0 / 23-01-2023

- [BUGFIX] Fix 'Could not allocate memory' after corrupted TLV. See [#1089][] (Thanks [@cltnschlosser][])
- [BUGFIX] Fix error count on the view update event following a crash. See [#1145][]

# 1.14.0 / 20-12-2022

- [IMPROVEMENT] Add a method for sending error attributes on logs as strings. See [#1051][].
- [IMPROVEMENT] Add manual Open Telemetry b3 headers injection. See [#1057][]
- [IMPROVEMENT] Add automatic Open Telemetry b3 headers injection. See [#1061][]
- [IMPROVEMENT] Add manual and automatic W3C traceparent header injection. See [#1071][]

# 1.13.0 / 08-11-2022

- [IMPROVEMENT] Improve console logs when using `DDNoopRUMMonitor`. See [#1007][] (Thanks [@dfed][])
- [IMPROVEMENT] Add public API to control tracking of frustrations signals. See [#1013][]
- [IMPROVEMENT] Send trace sample rate (`dd.rulePsr`) for APM's traffic ingestion control page. See [#1029][]
- [IMPROVEMENT] Add a method to add user info properties. See [#1031][]
- [BUGFIX] Fix vitals default presets. See [#1043][]
- [IMPROVEMENT] Add logging sampling. See [#1045][]


# 1.12.1 / 18-10-2022

- [IMPROVEMENT] Upgrade to PLCrashReporter 1.11.0 to fix Xcode 14 support.

# 1.12.0 / 16-09-2022

- [BUGFIX] Fix manual User Action dropped if a new view start. See [#997][]
- [IMPROVEMENT] Enable cross-platform SDKs to change app `version`. See [#973][]
- [IMPROVEMENT] Add internal APIs for cross-platform SDKs. See [#964][]
- [IMPROVEMENT] Add mobile vitals frequency configuration. See [#876][]
- [IMPROVEMENT] Include the exact model information in RUM `device.model`. See [#888][]
- [FEATURE] Allow filtering outgoing logs with a status threshold. See [#867][]
- [BUGFIX] Fix compilation issue in SwiftUI Previews. See [#949][]
- [IMPROVEMENT] Expose server date provider for custom clock synchronization. See [#950][]

# 1.11.1 / 20-06-2022

### Changes

- [BUGFIX] Fix Mac Catalyst builds compatibility. See [#894][]

# 1.11.0 / 13-06-2022

### Changes

- [BUGFIX] Fix rare problem with bringing up the "Local Network Permission" alert. See [#830][]
- [BUGFIX] Fix RUM event `source`. See [#832][]
- [BUGFIX] Stop reporting pre-warmed application launch time. See [#789][]
- [BUGFIX] Allow log event dropping. See [#795][]
- [FEATURE] Integration with CI Visibility Tests. See[#761][]
- [FEATURE] Add tvOS Support. See [#793][]
- [FEATURE] Add data encryption interface on-disk data storage. See [#797][]
- [IMPROVEMENT] Allow manually tracked resources in RUM Sessions to detect first party hosts. See [#837][]
- [IMPROVEMENT] Add tracing sampling rate. See [#851][]
- [IMPROVEMENT] Crash Reporting: Filter out unrecognized trailing `???` stack frame in `error.stack`. See [#794][]
- [IMPROVEMENT] Reduce the number of intermediate view events sent in RUM payloads. See [#815][]
- [IMPROVEMENT] Allow manually tracked resources in RUM Sessions to detect first party hosts. See [#837][]
- [IMPROVEMENT] Add tracing sampling rate. See [#851][]
- [BUGFIX] Fix rare problem with bringing up the "Local Network Permission" alert. See [#830][]
- [BUGFIX] Fix RUM event `source`. See [#832][]
- [FEATURE] Integration with CI Visibility Tests. See[#761][]
- [FEATURE] Add tvOS Support. See [#793][]
- [FEATURE] Add data encryption interface on-disk data storage. See [#797][]
- [BUGFIX] Stop reporting pre-warmed application launch time. See [#789][]
- [BUGFIX] Allow log event dropping. See [#795][]
- [IMPROVEMENT] Crash Reporting: Filter out unrecognized trailing `???` stack frame in `error.stack`. See [#794][]
- [IMPROVEMENT] Reduce the number of intermediate view events sent in RUM payloads. See [#815][]

# 1.10.0 / 04-12-2022

### Changes

- [FEATURE] Web-view tracking. See [#729][]
- [BUGFIX] Strip query parameters from span resource. See [#728][]

# 1.9.0 / 01-26-2022

### Changes

- [BUGFIX] Report binary image with no UUID. See [#724][]
- [FEATURE] Add Application Launch events tracking. See [#699][]
- [FEATURE] Set `PLCrashReporter` custom path. See [#692][]
- [FEATURE] `SwiftUI` Instrumentation. See [#676][]
- [IMPROVEMENT] Embed Kronos. See [#708][]
- [IMPROVEMENT] Add `@service` attribute to all RUM events. See [#725][]
- [IMPROVEMENT] Adds support for flutter error source. See [#715][]
- [IMPROVEMENT] Add crash reporting console logs. See [#712][]
- [IMPROVEMENT] Keep view active until all resources are consumed. See [#702][]
- [IMPROVEMENT] Allow passing in a type for errors sent with a message. See [#680][] (Thanks [@AvdLee][])
- [IMPROVEMENT] Add config overrides for debug launch arguments. See [#679][]

# 1.8.0 / 11-23-2021

### Changes

- [BUGFIX] Fix rare crash in `CarrierInfoProvider`. See [#627][] [#623][], [#619][] (Thanks [@safa-ads][], [@matcartmill][])
- [BUGFIX] Crash Reporting: Fix issue with some truncated stack traces not being displayed. See [#641][]
- [BUGFIX] Fix reading SDK attributes in Objective-C. See [#654][]
- [FEATURE] RUM: Track slow UI renders with RUM Long Tasks. See [#567][]
- [FEATURE] RUM: Add API to notify RUM session start: `.onRUMSessionStart(_: (String, Bool) -> Void)`. See [#590][]
- [FEATURE] Logs: Add logs scrubbing API: `.setLogEventMapper(_: (LogEvent) -> LogEvent)`. See [#640][]
- [FEATURE] Add `Datadog.isInitialized` API. See [#566][]
- [FEATURE] Add API for clearing out all SDK data: `Datadog.clearAllData()`. See [#644][]
- [FEATURE] Add support for `us5` site. See [#576][]
- [FEATURE] Support `URLSession` proxy configuration with `.connectionProxyDictionary`. See [#582][]
- [IMPROVEMENT] Compress HTTP body in SDK uploads. See [#626][]
- [IMPROVEMENT] Change type of `.xhr` RUM Resources to `.native`. See [#605][]
- [IMPROVEMENT] Link logs and traces to RUM Actions. See [#615][]
- [IMPROVEMENT] Crash Reporting: Fix symbolication issue for iOS Simulator crashes. See [#563][]
- [IMPROVEMENT] Fix various typos in docs. See [#569][] (Thanks [@michalsrutek][])
- [IMPROVEMENT] Use Intake API V2 for SDK data uploads. See [#562][]

# 1.7.2 / 11-8-2021

### Changes

- [BUGFIX] Fix iOS 15 crash related to `ProcessInfo.isLowPowerModeEnabled`. See [#609][] [#655][] (Thanks [@pingd][])

# 1.7.1 / 10-4-2021

### Changes

- [BUGFIX] Fix iOS 15 crash in `MobileDevice.swift`. See [#609][] [#613][] (Thanks [@arnauddorgans][], [@earltedly][])
- [BUGFIX] RUM: Fix bug with "Refresh Rate" Mobile Vital reporting very low values. [#608][]

# 1.7.0 / 09-27-2021

### Changes

- [BUGFIX] RUM: Fix `DDRUMView` API visibility for Objective-C. See [#583][]
- [FEATURE] Crash Reporting: Add `DatadogCrashReporting`
- [FEATURE] RUM: Add Mobile Vitals. See [#493][] [#514][] [#522][] [#495][]
- [FEATURE] RUM: Add option for renaming instrumented actions. See [#539][]
- [FEATURE] RUM: Add option for tracking events when app is in background. See [#504][] [#537][]
- [FEATURE] Add support for `us3` site. See [#523][]
- [IMPROVEMENT] RUM: Improve RUM <> APM integration. See [#524][] [#575][] [#531][] (Thanks [@jracollins][], [@marcusway][])
- [IMPROVEMENT] RUM: Improve naming for views started with `key:`. See [#534][]
- [IMPROVEMENT] RUM: Improve actions instrumentation. See [#509][] [#545][] [#547][]
- [IMPROVEMENT] RUM: Sanitize custom timings for views. See [#525][]
- [IMPROVEMENT] Do not retry uploading events if Client Token is invalid. See [#535][]

# 1.6.0 / 06-09-2021

### Changes

- [BUGFIX] Trace: Fix `[configuration trackUIKitRUMViews]` not working properly in Obj-c. See [#419][]
- [BUGFIX] Trace: Make `tracePropagationHTTPHeaders` available in Obj-c. See [#421][] (Thanks [@ben-yolabs][])
- [BUGFIX] RUM: Fix RUM Views auto-instrumentation issue on iOS 11. See [#474][]
- [FEATURE] RUM: Support adding custom attributes for auto-instrumented RUM Resources. See [#473][]
- [FEATURE] Trace: Add scrubbing APIs for redacting auto-instrumented spans. See [#481][]
- [IMPROVEMENT] RUM: Add "VIEW NAME" attribute to RUM Views. See [#318][]
- [IMPROVEMENT] RUM: Views cannot be now dropped using view event mapper. See [#415][]
- [IMPROVEMENT] RUM: Improve presentation of errors sent with `Logger`. See [#423][]
- [IMPROVEMENT] Trace: Improve presentation of errors sent with `span.log()`. See [#431][]
- [IMPROVEMENT] Add support for extra user attributes in Obj-c. See [#444][]
- [IMPROVEMENT] Trace: Add `foreground_duration` and `is_background` information to network spans. See [#436][]
- [IMPROVEMENT] RUM: Views will now automatically stop when the app leaves foreground. See [#479][]
- [IMPROVEMENT] `DDURLSessionDelegate` can now be initialized before starting SDK. See [#483][]

# 1.5.2 / 04-13-2021

### Changes

- [BUGFIX] Add missing RUM Resource APIs to RUM for Objc. See [#447][] (Thanks [@sdejesusF][])
- [BUGFIX] Fix eventual `swiftlint` error during `carthage` builds. See [#450][]
- [IMPROVEMENT] Improve cocoapods installation by not requiring `!use_frameworks`. See [#451][]

# 1.5.1 / 03-11-2021

### Changes

- [BUGFIX] Carthage XCFrameworks support. See [#439][]

# 1.5.0 / 03-04-2021

### Changes

- [BUGFIX] Fix baggage items propagation issue for `Span`. See [#365][] (Thanks [@philtre][])
- [FEATURE] Add set of scrubbing APIs for redacting and dropping particular RUM Events. See [#367][]
- [FEATURE] Add support for GDPR compliance with new `Datadog.set(trackingConsent:)` API. See [#335][]
- [FEATURE] Add `Global.rum.addTiming(name:)` API for marking custom tming events in RUM Views. See [#323][]
- [FEATURE] Add support for Alamofire networking with `DatadogAlamofireExtension`. See [#340][]
- [FEATURE] Add configuration of data upload frequency and paylaod size with `.set(batchSize:)` and `.set(uploadFrequency:)` APIs. See [#358][]
- [FEATURE] Add convenient `.setError(_:)` API for setting `Error` on `Span`. See [#390][]
- [IMPROVEMENT] Improve `DATE` accurracy (with NTP time sync) for all data send from the SDK. See [#327][]
- [IMPROVEMENT] Improve App Launch Time metric accurracy. See [#381][]

# 1.4.1 / 01-18-2021

### Changes

- [BUGFIX] Fix app extension compilation issue for `UIApplication.shared` symbol. See [#370][] (Thanks [@SimpleApp][])

# 1.4.0 / 12-14-2020

### Changes

- [BUGFIX] Fix crash when `serviceName` contains space characters. See [#317][] (Thanks [@philtre][])
- [BUGFIX] Fix issue with data uploads when battery status is `.unknown`. See [#320][]
- [BUGFIX] Fix compilation issue for Mac Catalyst. See [#277][] (Thanks [@Hengyu][])
- [FEATURE] RUM: Add RUM monitoring feature (manual and auto instrumentation)
- [FEATURE] Add single `.set(endpoint:)` API to configure all Datadog endpoints. See [#322][]
- [FEATURE] Add support for GovCloud endpoints. See [#235][]
- [FEATURE] Add support for extra user attributes. See [#315][]
- [FEATURE] Logs: Add `error: Error` attribute to logging APIs. See [#303][] (Thanks [@sdejesusF][])
- [FEATURE] Trace: Add `span.setActive()` API for indirect referencing Spans. See [#187][]
- [FEATURE] Trace: Add `Global.sharedTracer.startRootSpan(...)` API. See [#236][]
- [IMPROVEMENT] Trace: Add auto instrumentation for `URLSessionTasks` created with no completion handler. See [#262][]
- [IMPROVEMENT] Extend allowed characters set for the `environment` value. See [#246][] (Thanks [@sdejesusF][])
- [IMPROVEMENT] Improve data upload performance. See [#249][]

# 1.3.1 / 08-14-2020

### Changes

- [BUGFIX] Fix SPM compilation issue for DatadogObjC. See [#220][] (Thanks [@TsvetelinVladimirov][])
- [BUGFIX] Fix compilation issue in Xcode 11.3.1. See [#217][] (Thanks [@provTheodoreNewell][])

# 1.3.0 / 08-03-2020

### Changes

- [FEATURE] Trace: Add tracing feature following the Open Tracing spec

# 1.2.4 / 07-17-2020

### Changes

- [BUGFIX] Logs: Fix out-of-memory crash on intensive logging. See [#185][] (Thanks [@hyling][])

# 1.2.3 / 07-15-2020

### Changes

- [BUGFIX] Logs: Fix memory leaks in logs upload. See [#180][] (Thanks [@hyling][])
- [BUGFIX] Fix App Store Connect validation issue for `DatadogObjC`. See [#182][] (Thanks [@hyling][])

# 1.2.2 / 06-12-2020

### Changes

- [BUGFIX] Logs: Fix occasional logs malformation. See [#133][]

# 1.2.1 / 06-09-2020

### Changes

- [BUGFIX] Fix `ISO8601DateFormatter` crash on iOS 11.0 and 11.1. See [#129][] (Thanks [@lgaches][], [@Britton-Earnin][])

# 1.2.0 / 05-22-2020

### Changes

- [BUGFIX] Logs: Fixed family of `NWPathMonitor` crashes. See [#110][] (Thanks [@LeffelMania][], [@00FA9A][], [@jegnux][])
- [FEATURE] Logs: Change default `serviceName` to app bundle identifier. See [#102][]
- [IMPROVEMENT] Logs: Add milliseconds precision. See [#96][] (Thanks [@flobories][])
- [IMPROVEMENT] Logs: Deliver logs faster in app extensions. See [#84][] (Thanks [@lmramirez][])
- [OTHER] Logs: Change default `source` to `"ios"`. See [#111][]
- [OTHER] Link SDK as dynamic framework in SPM. See [#82][]

# 1.1.0 / 04-21-2020

### Changes

- [BUGFIX] Fix "Missing required module 'Datadog_Private'" Carthage error. See [#80][]
- [IMPROVEMENT] Logs: Sync logs time with server. See [#65][]

# 1.0.2 / 04-08-2020

### Changes

- [BUGFIX] Fix "'module.modulemap' should be inside the 'include' directory" Carthage error. See [#73][] (Thanks [@joeydong][])

# 1.0.1 / 04-07-2020

### Changes

- [BUGFIX] Fix "out of memory" crash. See [#64][] (Thanks [@lmramirez][])

# 1.0.0 / 03-31-2020

### Changes

- [FEATURE] Logs: Add logging feature

<!--- The following link definition list is generated by PimpMyChangelog --->

[#64]: https://github.com/DataDog/dd-sdk-ios/pull/64
[#65]: https://github.com/DataDog/dd-sdk-ios/pull/65
[#73]: https://github.com/DataDog/dd-sdk-ios/pull/73
[#80]: https://github.com/DataDog/dd-sdk-ios/pull/80
[#82]: https://github.com/DataDog/dd-sdk-ios/pull/82
[#84]: https://github.com/DataDog/dd-sdk-ios/pull/84
[#96]: https://github.com/DataDog/dd-sdk-ios/pull/96
[#102]: https://github.com/DataDog/dd-sdk-ios/pull/102
[#110]: https://github.com/DataDog/dd-sdk-ios/pull/110
[#111]: https://github.com/DataDog/dd-sdk-ios/pull/111
[#129]: https://github.com/DataDog/dd-sdk-ios/pull/129
[#133]: https://github.com/DataDog/dd-sdk-ios/pull/133
[#180]: https://github.com/DataDog/dd-sdk-ios/pull/180
[#182]: https://github.com/DataDog/dd-sdk-ios/pull/182
[#185]: https://github.com/DataDog/dd-sdk-ios/pull/185
[#187]: https://github.com/DataDog/dd-sdk-ios/pull/187
[#217]: https://github.com/DataDog/dd-sdk-ios/pull/217
[#220]: https://github.com/DataDog/dd-sdk-ios/pull/220
[#235]: https://github.com/DataDog/dd-sdk-ios/pull/235
[#236]: https://github.com/DataDog/dd-sdk-ios/pull/236
[#246]: https://github.com/DataDog/dd-sdk-ios/pull/246
[#249]: https://github.com/DataDog/dd-sdk-ios/pull/249
[#262]: https://github.com/DataDog/dd-sdk-ios/pull/262
[#277]: https://github.com/DataDog/dd-sdk-ios/pull/277
[#303]: https://github.com/DataDog/dd-sdk-ios/pull/303
[#315]: https://github.com/DataDog/dd-sdk-ios/pull/315
[#317]: https://github.com/DataDog/dd-sdk-ios/pull/317
[#318]: https://github.com/DataDog/dd-sdk-ios/pull/318
[#320]: https://github.com/DataDog/dd-sdk-ios/pull/320
[#322]: https://github.com/DataDog/dd-sdk-ios/pull/322
[#323]: https://github.com/DataDog/dd-sdk-ios/pull/323
[#327]: https://github.com/DataDog/dd-sdk-ios/pull/327
[#335]: https://github.com/DataDog/dd-sdk-ios/pull/335
[#340]: https://github.com/DataDog/dd-sdk-ios/pull/340
[#358]: https://github.com/DataDog/dd-sdk-ios/pull/358
[#365]: https://github.com/DataDog/dd-sdk-ios/pull/365
[#367]: https://github.com/DataDog/dd-sdk-ios/pull/367
[#370]: https://github.com/DataDog/dd-sdk-ios/pull/370
[#381]: https://github.com/DataDog/dd-sdk-ios/pull/381
[#390]: https://github.com/DataDog/dd-sdk-ios/pull/390
[#415]: https://github.com/DataDog/dd-sdk-ios/pull/415
[#419]: https://github.com/DataDog/dd-sdk-ios/pull/419
[#421]: https://github.com/DataDog/dd-sdk-ios/pull/421
[#423]: https://github.com/DataDog/dd-sdk-ios/pull/423
[#431]: https://github.com/DataDog/dd-sdk-ios/pull/431
[#436]: https://github.com/DataDog/dd-sdk-ios/pull/436
[#439]: https://github.com/DataDog/dd-sdk-ios/pull/439
[#444]: https://github.com/DataDog/dd-sdk-ios/pull/444
[#447]: https://github.com/DataDog/dd-sdk-ios/pull/447
[#450]: https://github.com/DataDog/dd-sdk-ios/pull/450
[#451]: https://github.com/DataDog/dd-sdk-ios/pull/451
[#473]: https://github.com/DataDog/dd-sdk-ios/pull/473
[#474]: https://github.com/DataDog/dd-sdk-ios/pull/474
[#479]: https://github.com/DataDog/dd-sdk-ios/pull/479
[#481]: https://github.com/DataDog/dd-sdk-ios/pull/481
[#483]: https://github.com/DataDog/dd-sdk-ios/pull/483
[#493]: https://github.com/DataDog/dd-sdk-ios/pull/493
[#495]: https://github.com/DataDog/dd-sdk-ios/pull/495
[#504]: https://github.com/DataDog/dd-sdk-ios/pull/504
[#509]: https://github.com/DataDog/dd-sdk-ios/pull/509
[#514]: https://github.com/DataDog/dd-sdk-ios/pull/514
[#522]: https://github.com/DataDog/dd-sdk-ios/pull/522
[#523]: https://github.com/DataDog/dd-sdk-ios/pull/523
[#524]: https://github.com/DataDog/dd-sdk-ios/pull/524
[#525]: https://github.com/DataDog/dd-sdk-ios/pull/525
[#531]: https://github.com/DataDog/dd-sdk-ios/pull/531
[#534]: https://github.com/DataDog/dd-sdk-ios/pull/534
[#535]: https://github.com/DataDog/dd-sdk-ios/pull/535
[#537]: https://github.com/DataDog/dd-sdk-ios/pull/537
[#539]: https://github.com/DataDog/dd-sdk-ios/pull/539
[#545]: https://github.com/DataDog/dd-sdk-ios/pull/545
[#547]: https://github.com/DataDog/dd-sdk-ios/pull/547
[#562]: https://github.com/DataDog/dd-sdk-ios/pull/562
[#563]: https://github.com/DataDog/dd-sdk-ios/pull/563
[#566]: https://github.com/DataDog/dd-sdk-ios/pull/566
[#567]: https://github.com/DataDog/dd-sdk-ios/pull/567
[#569]: https://github.com/DataDog/dd-sdk-ios/pull/569
[#575]: https://github.com/DataDog/dd-sdk-ios/pull/575
[#576]: https://github.com/DataDog/dd-sdk-ios/pull/576
[#582]: https://github.com/DataDog/dd-sdk-ios/pull/582
[#583]: https://github.com/DataDog/dd-sdk-ios/pull/583
[#590]: https://github.com/DataDog/dd-sdk-ios/pull/590
[#605]: https://github.com/DataDog/dd-sdk-ios/pull/605
[#608]: https://github.com/DataDog/dd-sdk-ios/pull/608
[#609]: https://github.com/DataDog/dd-sdk-ios/pull/609
[#613]: https://github.com/DataDog/dd-sdk-ios/pull/613
[#615]: https://github.com/DataDog/dd-sdk-ios/pull/615
[#619]: https://github.com/DataDog/dd-sdk-ios/pull/619
[#623]: https://github.com/DataDog/dd-sdk-ios/pull/623
[#626]: https://github.com/DataDog/dd-sdk-ios/pull/626
[#627]: https://github.com/DataDog/dd-sdk-ios/pull/627
[#640]: https://github.com/DataDog/dd-sdk-ios/pull/640
[#641]: https://github.com/DataDog/dd-sdk-ios/pull/641
[#644]: https://github.com/DataDog/dd-sdk-ios/pull/644
[#654]: https://github.com/DataDog/dd-sdk-ios/pull/654
[#655]: https://github.com/DataDog/dd-sdk-ios/pull/655
[#676]: https://github.com/DataDog/dd-sdk-ios/pull/676
[#679]: https://github.com/DataDog/dd-sdk-ios/pull/679
[#680]: https://github.com/DataDog/dd-sdk-ios/pull/680
[#692]: https://github.com/DataDog/dd-sdk-ios/pull/692
[#699]: https://github.com/DataDog/dd-sdk-ios/pull/699
[#702]: https://github.com/DataDog/dd-sdk-ios/pull/702
[#708]: https://github.com/DataDog/dd-sdk-ios/pull/708
[#712]: https://github.com/DataDog/dd-sdk-ios/pull/712
[#715]: https://github.com/DataDog/dd-sdk-ios/pull/715
[#724]: https://github.com/DataDog/dd-sdk-ios/pull/724
[#725]: https://github.com/DataDog/dd-sdk-ios/pull/725
[#728]: https://github.com/DataDog/dd-sdk-ios/pull/728
[#729]: https://github.com/DataDog/dd-sdk-ios/pull/729
[#761]: https://github.com/DataDog/dd-sdk-ios/pull/761
[#789]: https://github.com/DataDog/dd-sdk-ios/pull/789
[#793]: https://github.com/DataDog/dd-sdk-ios/pull/793
[#794]: https://github.com/DataDog/dd-sdk-ios/pull/794
[#795]: https://github.com/DataDog/dd-sdk-ios/pull/795
[#797]: https://github.com/DataDog/dd-sdk-ios/pull/797
[#815]: https://github.com/DataDog/dd-sdk-ios/pull/815
[#830]: https://github.com/DataDog/dd-sdk-ios/pull/830
[#832]: https://github.com/DataDog/dd-sdk-ios/pull/832
[#837]: https://github.com/DataDog/dd-sdk-ios/pull/837
[#851]: https://github.com/DataDog/dd-sdk-ios/pull/851
[#867]: https://github.com/DataDog/dd-sdk-ios/pull/867
[#876]: https://github.com/DataDog/dd-sdk-ios/pull/876
[#888]: https://github.com/DataDog/dd-sdk-ios/pull/888
[#894]: https://github.com/DataDog/dd-sdk-ios/pull/894
[#949]: https://github.com/DataDog/dd-sdk-ios/pull/949
[#950]: https://github.com/DataDog/dd-sdk-ios/pull/950
[#964]: https://github.com/DataDog/dd-sdk-ios/pull/964
[#973]: https://github.com/DataDog/dd-sdk-ios/pull/973
[#997]: https://github.com/DataDog/dd-sdk-ios/pull/997
[#1007]: https://github.com/DataDog/dd-sdk-ios/pull/1007
[#1013]: https://github.com/DataDog/dd-sdk-ios/pull/1013
[#1029]: https://github.com/DataDog/dd-sdk-ios/pull/1029
[#1031]: https://github.com/DataDog/dd-sdk-ios/pull/1031
[#1043]: https://github.com/DataDog/dd-sdk-ios/pull/1043
[#1045]: https://github.com/DataDog/dd-sdk-ios/pull/1045
[#1051]: https://github.com/DataDog/dd-sdk-ios/pull/1051
[#1057]: https://github.com/DataDog/dd-sdk-ios/pull/1057
[#1061]: https://github.com/DataDog/dd-sdk-ios/pull/1061
[#1071]: https://github.com/DataDog/dd-sdk-ios/pull/1071
[#1089]: https://github.com/DataDog/dd-sdk-ios/pull/1089
[#1145]: https://github.com/DataDog/dd-sdk-ios/pull/1145
[#1160]: https://github.com/DataDog/dd-sdk-ios/pull/1160
[#1177]: https://github.com/DataDog/dd-sdk-ios/pull/1177
[#1188]: https://github.com/DataDog/dd-sdk-ios/pull/1188
[#1209]: https://github.com/DataDog/dd-sdk-ios/pull/1209
[#1216]: https://github.com/DataDog/dd-sdk-ios/pull/1216
[#1219]: https://github.com/DataDog/dd-sdk-ios/pull/1219
[#1220]: https://github.com/DataDog/dd-sdk-ios/pull/1220
[#1247]: https://github.com/DataDog/dd-sdk-ios/pull/1247
[#1250]: https://github.com/DataDog/dd-sdk-ios/pull/1250
[#1259]: https://github.com/DataDog/dd-sdk-ios/pull/1259
[#1264]: https://github.com/DataDog/dd-sdk-ios/pull/1264
[#1272]: https://github.com/DataDog/dd-sdk-ios/pull/1272
[#1311]: https://github.com/DataDog/dd-sdk-ios/pull/1311
[#1315]: https://github.com/DataDog/dd-sdk-ios/pull/1315
[#1328]: https://github.com/DataDog/dd-sdk-ios/pull/1328
[#1331]: https://github.com/DataDog/dd-sdk-ios/pull/1331
[#1355]: https://github.com/DataDog/dd-sdk-ios/pull/1355
[#1394]: https://github.com/DataDog/dd-sdk-ios/pull/1394
[#1410]: https://github.com/DataDog/dd-sdk-ios/pull/1410
[#1412]: https://github.com/DataDog/dd-sdk-ios/pull/1412
[#1413]: https://github.com/DataDog/dd-sdk-ios/pull/1413
[#1415]: https://github.com/DataDog/dd-sdk-ios/pull/1415
[#1418]: https://github.com/DataDog/dd-sdk-ios/pull/1418
[#1419]: https://github.com/DataDog/dd-sdk-ios/pull/1419
[#1428]: https://github.com/DataDog/dd-sdk-ios/pull/1428
[#1444]: https://github.com/DataDog/dd-sdk-ios/pull/1444
[#1464]: https://github.com/DataDog/dd-sdk-ios/pull/1464
[#1465]: https://github.com/DataDog/dd-sdk-ios/pull/1465
[#1488]: https://github.com/DataDog/dd-sdk-ios/pull/1488
[#1493]: https://github.com/DataDog/dd-sdk-ios/pull/1493
[#1498]: https://github.com/DataDog/dd-sdk-ios/pull/1498
[#1502]: https://github.com/DataDog/dd-sdk-ios/pull/1502
[#1515]: https://github.com/DataDog/dd-sdk-ios/pull/1515
[#1524]: https://github.com/DataDog/dd-sdk-ios/pull/1524
[#1529]: https://github.com/DataDog/dd-sdk-ios/pull/1529
[#1531]: https://github.com/DataDog/dd-sdk-ios/pull/1531
[#1533]: https://github.com/DataDog/dd-sdk-ios/pull/1533
[#1536]: https://github.com/DataDog/dd-sdk-ios/pull/1536
[#1541]: https://github.com/DataDog/dd-sdk-ios/pull/1541
[#1592]: https://github.com/DataDog/dd-sdk-ios/pull/1592
[#1594]: https://github.com/DataDog/dd-sdk-ios/pull/1594
[#1596]: https://github.com/DataDog/dd-sdk-ios/pull/1596
[#1597]: https://github.com/DataDog/dd-sdk-ios/pull/1597
[#1609]: https://github.com/DataDog/dd-sdk-ios/pull/1609
[#1615]: https://github.com/DataDog/dd-sdk-ios/pull/1615
[#1637]: https://github.com/DataDog/dd-sdk-ios/pull/1637
[#1639]: https://github.com/DataDog/dd-sdk-ios/pull/1639
[#1645]: https://github.com/DataDog/dd-sdk-ios/pull/1645
[#1627]: https://github.com/DataDog/dd-sdk-ios/pull/1627
[#1644]: https://github.com/DataDog/dd-sdk-ios/pull/1644
[#1656]: https://github.com/DataDog/dd-sdk-ios/pull/1656
[#1666]: https://github.com/DataDog/dd-sdk-ios/pull/1666
[#1672]: https://github.com/DataDog/dd-sdk-ios/pull/1672
[#1685]: https://github.com/DataDog/dd-sdk-ios/pull/1685
[#1696]: https://github.com/DataDog/dd-sdk-ios/pull/1696
[#1697]: https://github.com/DataDog/dd-sdk-ios/pull/1697
[#1707]: https://github.com/DataDog/dd-sdk-ios/pull/1707
[#1711]: https://github.com/DataDog/dd-sdk-ios/pull/1711
[#1721]: https://github.com/DataDog/dd-sdk-ios/pull/1721
[#1722]: https://github.com/DataDog/dd-sdk-ios/pull/1722
[#1724]: https://github.com/DataDog/dd-sdk-ios/pull/1724
[#1741]: https://github.com/DataDog/dd-sdk-ios/pull/1741
[#1742]: https://github.com/DataDog/dd-sdk-ios/pull/1742
[#1746]: https://github.com/DataDog/dd-sdk-ios/pull/1746
[#1747]: https://github.com/DataDog/dd-sdk-ios/pull/1747
[#1763]: https://github.com/DataDog/dd-sdk-ios/pull/1763
[#1767]: https://github.com/DataDog/dd-sdk-ios/pull/1767
[#1774]: https://github.com/DataDog/dd-sdk-ios/pull/1774
[#1776]: https://github.com/DataDog/dd-sdk-ios/pull/1776
[#1794]: https://github.com/DataDog/dd-sdk-ios/pull/1794
[#1798]: https://github.com/DataDog/dd-sdk-ios/pull/1798
[#1803]: https://github.com/DataDog/dd-sdk-ios/pull/1803
[#1807]: https://github.com/DataDog/dd-sdk-ios/pull/1807
[#1828]: https://github.com/DataDog/dd-sdk-ios/pull/1828
[#1834]: https://github.com/DataDog/dd-sdk-ios/pull/1834
[#1835]: https://github.com/DataDog/dd-sdk-ios/pull/1835
[#1843]: https://github.com/DataDog/dd-sdk-ios/pull/1843
[#1853]: https://github.com/DataDog/dd-sdk-ios/pull/1853
[#1854]: https://github.com/DataDog/dd-sdk-ios/pull/1854
[#1886]: https://github.com/DataDog/dd-sdk-ios/pull/1886
[#1888]: https://github.com/DataDog/dd-sdk-ios/pull/1888
[#1889]: https://github.com/DataDog/dd-sdk-ios/pull/1889
[#1891]: https://github.com/DataDog/dd-sdk-ios/pull/1891
[#1898]: https://github.com/DataDog/dd-sdk-ios/pull/1898
[#1906]: https://github.com/DataDog/dd-sdk-ios/pull/1906
[#1908]: https://github.com/DataDog/dd-sdk-ios/pull/1908
[#1911]: https://github.com/DataDog/dd-sdk-ios/pull/1911
[#1912]: https://github.com/DataDog/dd-sdk-ios/pull/1912
[#1916]: https://github.com/DataDog/dd-sdk-ios/pull/1916
[#1917]: https://github.com/DataDog/dd-sdk-ios/pull/1917
[#1918]: https://github.com/DataDog/dd-sdk-ios/pull/1918
[#1925]: https://github.com/DataDog/dd-sdk-ios/pull/1925
[#1930]: https://github.com/DataDog/dd-sdk-ios/pull/1930
[#1934]: https://github.com/DataDog/dd-sdk-ios/pull/1934
[#1938]: https://github.com/DataDog/dd-sdk-ios/pull/1938
[#1940]: https://github.com/DataDog/dd-sdk-ios/pull/1940
[#1946]: https://github.com/DataDog/dd-sdk-ios/pull/1946
[#1947]: https://github.com/DataDog/dd-sdk-ios/pull/1947
[#1948]: https://github.com/DataDog/dd-sdk-ios/pull/1948
[#1955]: https://github.com/DataDog/dd-sdk-ios/pull/1955
[#1963]: https://github.com/DataDog/dd-sdk-ios/pull/1963
[#1966]: https://github.com/DataDog/dd-sdk-ios/pull/1966
[#1967]: https://github.com/DataDog/dd-sdk-ios/pull/1967
[#1968]: https://github.com/DataDog/dd-sdk-ios/pull/1968
[#1973]: https://github.com/DataDog/dd-sdk-ios/pull/1973
[#1986]: https://github.com/DataDog/dd-sdk-ios/pull/1986
[#1988]: https://github.com/DataDog/dd-sdk-ios/pull/1988
[#1991]: https://github.com/DataDog/dd-sdk-ios/pull/1991
[#1998]: https://github.com/DataDog/dd-sdk-ios/pull/1998
[#2000]: https://github.com/DataDog/dd-sdk-ios/pull/2000
[#2005]: https://github.com/DataDog/dd-sdk-ios/pull/2005
[#2008]: https://github.com/DataDog/dd-sdk-ios/pull/2008
[#2026]: https://github.com/DataDog/dd-sdk-ios/pull/2026
[#2040]: https://github.com/DataDog/dd-sdk-ios/pull/2040
[#2043]: https://github.com/DataDog/dd-sdk-ios/pull/2043
[#2050]: https://github.com/DataDog/dd-sdk-ios/pull/2050
[#2063]: https://github.com/DataDog/dd-sdk-ios/pull/2063
[#2073]: https://github.com/DataDog/dd-sdk-ios/pull/2073
[#2083]: https://github.com/DataDog/dd-sdk-ios/pull/2083
[#2088]: https://github.com/DataDog/dd-sdk-ios/pull/2088
[#2092]: https://github.com/DataDog/dd-sdk-ios/pull/2092
[#2099]: https://github.com/DataDog/dd-sdk-ios/pull/2099
[#2104]: https://github.com/DataDog/dd-sdk-ios/pull/2104
[#2113]: https://github.com/DataDog/dd-sdk-ios/pull/2113
[#2114]: https://github.com/DataDog/dd-sdk-ios/pull/2114
[#2116]: https://github.com/DataDog/dd-sdk-ios/pull/2116
[#2120]: https://github.com/DataDog/dd-sdk-ios/pull/2120
[#2125]: https://github.com/DataDog/dd-sdk-ios/pull/2125
[#2126]: https://github.com/DataDog/dd-sdk-ios/pull/2126
[#2148]: https://github.com/DataDog/dd-sdk-ios/pull/2148
[#2153]: https://github.com/DataDog/dd-sdk-ios/pull/2153
[#2154]: https://github.com/DataDog/dd-sdk-ios/pull/2154
[#2169]: https://github.com/DataDog/dd-sdk-ios/pull/2169
[#2170]: https://github.com/DataDog/dd-sdk-ios/pull/2170
[#2172]: https://github.com/DataDog/dd-sdk-ios/pull/2172
[#2177]: https://github.com/DataDog/dd-sdk-ios/pull/2177
[#2182]: https://github.com/DataDog/dd-sdk-ios/pull/2182
[#2195]: https://github.com/DataDog/dd-sdk-ios/pull/2195
[#2217]: https://github.com/DataDog/dd-sdk-ios/pull/2217
[#2200]: https://github.com/DataDog/dd-sdk-ios/pull/2200
[#2201]: https://github.com/DataDog/dd-sdk-ios/pull/2201
[#2223]: https://github.com/DataDog/dd-sdk-ios/pull/2223
[#2225]: https://github.com/DataDog/dd-sdk-ios/pull/2225
[#2234]: https://github.com/DataDog/dd-sdk-ios/pull/2234
[#2236]: https://github.com/DataDog/dd-sdk-ios/pull/2236
[#2237]: https://github.com/DataDog/dd-sdk-ios/pull/2237
[#2240]: https://github.com/DataDog/dd-sdk-ios/pull/2240
[#2244]: https://github.com/DataDog/dd-sdk-ios/pull/2244
[#2251]: https://github.com/DataDog/dd-sdk-ios/pull/2251
[#2260]: https://github.com/DataDog/dd-sdk-ios/pull/2260
[#2268]: https://github.com/DataDog/dd-sdk-ios/pull/2268
[#2286]: https://github.com/DataDog/dd-sdk-ios/pull/2286
[#2288]: https://github.com/DataDog/dd-sdk-ios/pull/2288
[#2291]: https://github.com/DataDog/dd-sdk-ios/pull/2291
[#2295]: https://github.com/DataDog/dd-sdk-ios/pull/2295
[#2298]: https://github.com/DataDog/dd-sdk-ios/pull/2298
[#2302]: https://github.com/DataDog/dd-sdk-ios/pull/2302
[#2304]: https://github.com/DataDog/dd-sdk-ios/pull/2304
[#2305]: https://github.com/DataDog/dd-sdk-ios/pull/2305
[#2309]: https://github.com/DataDog/dd-sdk-ios/pull/2309
[#2310]: https://github.com/DataDog/dd-sdk-ios/pull/2310
[#2315]: https://github.com/DataDog/dd-sdk-ios/pull/2315
[#2316]: https://github.com/DataDog/dd-sdk-ios/pull/2316
[#2322]: https://github.com/DataDog/dd-sdk-ios/pull/2322
[#2326]: https://github.com/DataDog/dd-sdk-ios/pull/2326
[#2327]: https://github.com/DataDog/dd-sdk-ios/pull/2327
[#2333]: https://github.com/DataDog/dd-sdk-ios/pull/2333
[#2341]: https://github.com/DataDog/dd-sdk-ios/pull/2341
[#2343]: https://github.com/DataDog/dd-sdk-ios/pull/2343
[#2344]: https://github.com/DataDog/dd-sdk-ios/pull/2344
[#2348]: https://github.com/DataDog/dd-sdk-ios/pull/2348
[#2351]: https://github.com/DataDog/dd-sdk-ios/pull/2351
[#2354]: https://github.com/DataDog/dd-sdk-ios/pull/2354
[#2355]: https://github.com/DataDog/dd-sdk-ios/pull/2355
[#2359]: https://github.com/DataDog/dd-sdk-ios/pull/2359
[#2360]: https://github.com/DataDog/dd-sdk-ios/pull/2360
[#2364]: https://github.com/DataDog/dd-sdk-ios/pull/2364
[#2369]: https://github.com/DataDog/dd-sdk-ios/pull/2369
[#2370]: https://github.com/DataDog/dd-sdk-ios/pull/2370
[#2395]: https://github.com/DataDog/dd-sdk-ios/pull/2395
[#2405]: https://github.com/DataDog/dd-sdk-ios/pull/2405
[#2410]: https://github.com/DataDog/dd-sdk-ios/pull/2410
[#2442]: https://github.com/DataDog/dd-sdk-ios/pull/2442
[#2455]: https://github.com/DataDog/dd-sdk-ios/pull/2455
[#2463]: https://github.com/DataDog/dd-sdk-ios/pull/2463
[#2410]: https://github.com/DataDog/dd-sdk-ios/pull/2410
[#2436]: https://github.com/DataDog/dd-sdk-ios/pull/2436
[#2464]: https://github.com/DataDog/dd-sdk-ios/pull/2464
[#2469]: https://github.com/DataDog/dd-sdk-ios/pull/2469
[#2473]: https://github.com/DataDog/dd-sdk-ios/pull/2473
[#2474]: https://github.com/DataDog/dd-sdk-ios/pull/2474
[#2501]: https://github.com/DataDog/dd-sdk-ios/pull/2501
[#2514]: https://github.com/DataDog/dd-sdk-ios/pull/2514
[#2517]: https://github.com/DataDog/dd-sdk-ios/pull/2517
[#2522]: https://github.com/DataDog/dd-sdk-ios/pull/2522
[#2530]: https://github.com/DataDog/dd-sdk-ios/pull/2530
[#2532]: https://github.com/DataDog/dd-sdk-ios/pull/2532
[#2533]: https://github.com/DataDog/dd-sdk-ios/pull/2533
[#2538]: https://github.com/DataDog/dd-sdk-ios/pull/2538
[#2552]: https://github.com/DataDog/dd-sdk-ios/pull/2552
[#2566]: https://github.com/DataDog/dd-sdk-ios/pull/2566
[#2576]: https://github.com/DataDog/dd-sdk-ios/pull/2576
[#2585]: https://github.com/DataDog/dd-sdk-ios/pull/2585
[#2587]: https://github.com/DataDog/dd-sdk-ios/pull/2587
[#2598]: https://github.com/DataDog/dd-sdk-ios/pull/2598
[#2599]: https://github.com/DataDog/dd-sdk-ios/pull/2599
[#2612]: https://github.com/DataDog/dd-sdk-ios/pull/2612
[#2614]: https://github.com/DataDog/dd-sdk-ios/pull/2614
[#2620]: https://github.com/DataDog/dd-sdk-ios/pull/2620
[#2631]: https://github.com/DataDog/dd-sdk-ios/pull/2631
[#2633]: https://github.com/DataDog/dd-sdk-ios/pull/2633
[#2634]: https://github.com/DataDog/dd-sdk-ios/pull/2634
[#2639]: https://github.com/DataDog/dd-sdk-ios/pull/2639
[#2640]: https://github.com/DataDog/dd-sdk-ios/pull/2640
[#2646]: https://github.com/DataDog/dd-sdk-ios/pull/2646
[#2647]: https://github.com/DataDog/dd-sdk-ios/pull/2647
[#2654]: https://github.com/DataDog/dd-sdk-ios/pull/2654
[#2661]: https://github.com/DataDog/dd-sdk-ios/pull/2661
[#2665]: https://github.com/DataDog/dd-sdk-ios/pull/2665
[#2665]: https://github.com/DataDog/dd-sdk-ios/pull/2666
[#2674]: https://github.com/DataDog/dd-sdk-ios/pull/2674
[#2676]: https://github.com/DataDog/dd-sdk-ios/pull/2676
[#2688]: https://github.com/DataDog/dd-sdk-ios/pull/2688
[#2697]: https://github.com/DataDog/dd-sdk-ios/pull/2697
[#2699]: https://github.com/DataDog/dd-sdk-ios/pull/2699
[#2705]: https://github.com/DataDog/dd-sdk-ios/pull/2705
[#2710]: https://github.com/DataDog/dd-sdk-ios/pull/2710
[#2717]: https://github.com/DataDog/dd-sdk-ios/pull/2717
[#2721]: https://github.com/DataDog/dd-sdk-ios/pull/2721
[#2726]: https://github.com/DataDog/dd-sdk-ios/pull/2726
[#2759]: https://github.com/DataDog/dd-sdk-ios/pull/2759
[#2761]: https://github.com/DataDog/dd-sdk-ios/pull/2761
[#2740]: https://github.com/DataDog/dd-sdk-ios/pull/2740
[#2741]: https://github.com/DataDog/dd-sdk-ios/pull/2741
[#2750]: https://github.com/DataDog/dd-sdk-ios/pull/2750
[#2714]: https://github.com/DataDog/dd-sdk-ios/pull/2714
[#2751]: https://github.com/DataDog/dd-sdk-ios/pull/2751
[#2773]: https://github.com/DataDog/dd-sdk-ios/pull/2773
[#2776]: https://github.com/DataDog/dd-sdk-ios/pull/2776
[#2791]: https://github.com/DataDog/dd-sdk-ios/pull/2791
[#2719]: https://github.com/DataDog/dd-sdk-ios/pull/2719
[#2794]: https://github.com/DataDog/dd-sdk-ios/pull/2794
[#2802]: https://github.com/DataDog/dd-sdk-ios/pull/2802
[#2807]: https://github.com/DataDog/dd-sdk-ios/pull/2807
[#2840]: https://github.com/DataDog/dd-sdk-ios/pull/2840
[#2817]: https://github.com/DataDog/dd-sdk-ios/pull/2817
[#2827]: https://github.com/DataDog/dd-sdk-ios/pull/2827
[#2829]: https://github.com/DataDog/dd-sdk-ios/pull/2829
[#2844]: https://github.com/DataDog/dd-sdk-ios/pull/2844
[#2847]: https://github.com/DataDog/dd-sdk-ios/pull/2847
[#2854]: https://github.com/DataDog/dd-sdk-ios/pull/2854
[#2845]: https://github.com/DataDog/dd-sdk-ios/pull/2845
[#2855]: https://github.com/DataDog/dd-sdk-ios/pull/2855
[#2856]: https://github.com/DataDog/dd-sdk-ios/pull/2856
[#2866]: https://github.com/DataDog/dd-sdk-ios/pull/2866
[#2876]: https://github.com/DataDog/dd-sdk-ios/pull/2876
[#2891]: https://github.com/DataDog/dd-sdk-ios/pull/2891
[#2919]: https://github.com/DataDog/dd-sdk-ios/pull/2919
[#2937]: https://github.com/DataDog/dd-sdk-ios/pull/2937
[#2941]: https://github.com/DataDog/dd-sdk-ios/pull/2941
[#2942]: https://github.com/DataDog/dd-sdk-ios/pull/2942
[#2944]: https://github.com/DataDog/dd-sdk-ios/pull/2944
[#2948]: https://github.com/DataDog/dd-sdk-ios/pull/2948
[#2952]: https://github.com/DataDog/dd-sdk-ios/pull/2952
[#2955]: https://github.com/DataDog/dd-sdk-ios/pull/2955
[#2956]: https://github.com/DataDog/dd-sdk-ios/pull/2956
[#2859]: https://github.com/DataDog/dd-sdk-ios/pull/2859
[#2963]: https://github.com/DataDog/dd-sdk-ios/pull/2963
[#2966]: https://github.com/DataDog/dd-sdk-ios/pull/2966
[#2968]: https://github.com/DataDog/dd-sdk-ios/pull/2968
[#2969]: https://github.com/DataDog/dd-sdk-ios/pull/2969
[#2975]: https://github.com/DataDog/dd-sdk-ios/pull/2975
[#2981]: https://github.com/DataDog/dd-sdk-ios/pull/2981
[#2987]: https://github.com/DataDog/dd-sdk-ios/pull/2987
[#2995]: https://github.com/DataDog/dd-sdk-ios/pull/2995
[#3019]: https://github.com/DataDog/dd-sdk-ios/pull/3019
[#3051]: https://github.com/DataDog/dd-sdk-ios/pull/3051
[#3057]: https://github.com/DataDog/dd-sdk-ios/pull/3057
[#3061]: https://github.com/DataDog/dd-sdk-ios/pull/3061
[#3066]: https://github.com/DataDog/dd-sdk-ios/pull/3066
[#3073]: https://github.com/DataDog/dd-sdk-ios/pull/3073
[#3078]: https://github.com/DataDog/dd-sdk-ios/pull/3078
[#3087]: https://github.com/DataDog/dd-sdk-ios/pull/3087
[#3089]: https://github.com/DataDog/dd-sdk-ios/pull/3089
[#3092]: https://github.com/DataDog/dd-sdk-ios/pull/3092
[#3098]: https://github.com/DataDog/dd-sdk-ios/pull/3098
[#3102]: https://github.com/DataDog/dd-sdk-ios/pull/3102
[#3104]: https://github.com/DataDog/dd-sdk-ios/pull/3104
[#3106]: https://github.com/DataDog/dd-sdk-ios/pull/3106
[#3109]: https://github.com/DataDog/dd-sdk-ios/pull/3109
[#3074]: https://github.com/DataDog/dd-sdk-ios/pull/3074
[#3127]: https://github.com/DataDog/dd-sdk-ios/pull/3127
[#3097]: https://github.com/DataDog/dd-sdk-ios/pull/3097
[#3134]: https://github.com/DataDog/dd-sdk-ios/pull/3134
[#3155]: https://github.com/DataDog/dd-sdk-ios/pull/3155
[#3136]: https://github.com/DataDog/dd-sdk-ios/pull/3136
[#3165]: https://github.com/DataDog/dd-sdk-ios/pull/3165
[#3164]: https://github.com/DataDog/dd-sdk-ios/pull/3164
[#3167]: https://github.com/DataDog/dd-sdk-ios/pull/3167
[#3183]: https://github.com/DataDog/dd-sdk-ios/pull/3183
[#3198]: https://github.com/DataDog/dd-sdk-ios/pull/3198
[#3220]: https://github.com/DataDog/dd-sdk-ios/pull/3220
[#3221]: https://github.com/DataDog/dd-sdk-ios/pull/3221
[#3186]: https://github.com/DataDog/dd-sdk-ios/pull/3186
[#3195]: https://github.com/DataDog/dd-sdk-ios/pull/3195
[#3200]: https://github.com/DataDog/dd-sdk-ios/pull/3200
[#3187]: https://github.com/DataDog/dd-sdk-ios/pull/3187
[#3208]: https://github.com/DataDog/dd-sdk-ios/pull/3208
[#3231]: https://github.com/DataDog/dd-sdk-ios/pull/3231
[#3233]: https://github.com/DataDog/dd-sdk-ios/pull/3233
[#3216]: https://github.com/DataDog/dd-sdk-ios/pull/3216
[#3217]: https://github.com/DataDog/dd-sdk-ios/pull/3217
[#3232]: https://github.com/DataDog/dd-sdk-ios/pull/3232
[#3237]: https://github.com/DataDog/dd-sdk-ios/pull/3237
[#3245]: https://github.com/DataDog/dd-sdk-ios/pull/3245
[#3215]: https://github.com/DataDog/dd-sdk-ios/pull/3215
[#3286]: https://github.com/DataDog/dd-sdk-ios/pull/3286
[#3288]: https://github.com/DataDog/dd-sdk-ios/pull/3288
[#3282]: https://github.com/DataDog/dd-sdk-ios/pull/3282
[#3285]: https://github.com/DataDog/dd-sdk-ios/pull/3285
[#3301]: https://github.com/DataDog/dd-sdk-ios/pull/3301
[#3218]: https://github.com/DataDog/dd-sdk-ios/pull/3218
[#3330]: https://github.com/DataDog/dd-sdk-ios/pull/3330
[#3340]: https://github.com/DataDog/dd-sdk-ios/pull/3340
[#3332]: https://github.com/DataDog/dd-sdk-ios/pull/3332
[#3336]: https://github.com/DataDog/dd-sdk-ios/pull/3336
[#3321]: https://github.com/DataDog/dd-sdk-ios/pull/3321
[#3319]: https://github.com/DataDog/dd-sdk-ios/pull/3319
[#3344]: https://github.com/DataDog/dd-sdk-ios/pull/3344
[#3351]: https://github.com/DataDog/dd-sdk-ios/pull/3351
[#3339]: https://github.com/DataDog/dd-sdk-ios/pull/3339
[#3353]: https://github.com/DataDog/dd-sdk-ios/pull/3353
[#3338]: https://github.com/DataDog/dd-sdk-ios/pull/3338
[#3317]: https://github.com/DataDog/dd-sdk-ios/pull/3317
[#3269]: https://github.com/DataDog/dd-sdk-ios/pull/3269
[#3342]: https://github.com/DataDog/dd-sdk-ios/pull/3342
[#3407]: https://github.com/DataDog/dd-sdk-ios/pull/3407
[#3410]: https://github.com/DataDog/dd-sdk-ios/pull/3410
[#3406]: https://github.com/DataDog/dd-sdk-ios/pull/3406
[#3384]: https://github.com/DataDog/dd-sdk-ios/pull/3384
[#3388]: https://github.com/DataDog/dd-sdk-ios/pull/3388
[#3352]: https://github.com/DataDog/dd-sdk-ios/pull/3352
[#3307]: https://github.com/DataDog/dd-sdk-ios/pull/3307
[#3290]: https://github.com/DataDog/dd-sdk-ios/pull/3290
[#3419]: https://github.com/DataDog/dd-sdk-ios/pull/3419
[#3442]: https://github.com/DataDog/dd-sdk-ios/pull/3442
[#3480]: https://github.com/DataDog/dd-sdk-ios/pull/3480
[#3445]: https://github.com/DataDog/dd-sdk-ios/pull/3445
[#3422]: https://github.com/DataDog/dd-sdk-ios/pull/3422
[#3457]: https://github.com/DataDog/dd-sdk-ios/pull/3457
[#3465]: https://github.com/DataDog/dd-sdk-ios/pull/3465
[#3458]: https://github.com/DataDog/dd-sdk-ios/pull/3458
[#3462]: https://github.com/DataDog/dd-sdk-ios/pull/3462
[#3469]: https://github.com/DataDog/dd-sdk-ios/pull/3469
[#3491]: https://github.com/DataDog/dd-sdk-ios/pull/3491
[#3399]: https://github.com/DataDog/dd-sdk-ios/pull/3399
[#3464]: https://github.com/DataDog/dd-sdk-ios/pull/3464
[#3466]: https://github.com/DataDog/dd-sdk-ios/pull/3466
[#3479]: https://github.com/DataDog/dd-sdk-ios/pull/3479
[#3482]: https://github.com/DataDog/dd-sdk-ios/pull/3482
[#3489]: https://github.com/DataDog/dd-sdk-ios/pull/3489
[#3492]: https://github.com/DataDog/dd-sdk-ios/pull/3492
[#3463]: https://github.com/DataDog/dd-sdk-ios/pull/3463
[#3544]: https://github.com/DataDog/dd-sdk-ios/pull/3544
[#3440]: https://github.com/DataDog/dd-sdk-ios/pull/3440
[#3468]: https://github.com/DataDog/dd-sdk-ios/pull/3468
[#3501]: https://github.com/DataDog/dd-sdk-ios/pull/3501
[#3510]: https://github.com/DataDog/dd-sdk-ios/pull/3510
[#3067]: https://github.com/DataDog/dd-sdk-ios/pull/3067
[#3392]: https://github.com/DataDog/dd-sdk-ios/pull/3392
[#3518]: https://github.com/DataDog/dd-sdk-ios/pull/3518
[#3563]: https://github.com/DataDog/dd-sdk-ios/pull/3563
[#3582]: https://github.com/DataDog/dd-sdk-ios/pull/3582
[#3397]: https://github.com/DataDog/dd-sdk-ios/pull/3397
[#3481]: https://github.com/DataDog/dd-sdk-ios/pull/3481
[#3488]: https://github.com/DataDog/dd-sdk-ios/pull/3488
[#3490]: https://github.com/DataDog/dd-sdk-ios/pull/3490
[#3504]: https://github.com/DataDog/dd-sdk-ios/pull/3504
[#3538]: https://github.com/DataDog/dd-sdk-ios/pull/3538
[#3539]: https://github.com/DataDog/dd-sdk-ios/pull/3539
[#3540]: https://github.com/DataDog/dd-sdk-ios/pull/3540
[#3552]: https://github.com/DataDog/dd-sdk-ios/pull/3552
[#3576]: https://github.com/DataDog/dd-sdk-ios/pull/3576
[#3578]: https://github.com/DataDog/dd-sdk-ios/pull/3578
[#3581]: https://github.com/DataDog/dd-sdk-ios/pull/3581
[#3586]: https://github.com/DataDog/dd-sdk-ios/pull/3586
[#3594]: https://github.com/DataDog/dd-sdk-ios/pull/3594
[#3596]: https://github.com/DataDog/dd-sdk-ios/pull/3596
[#3599]: https://github.com/DataDog/dd-sdk-ios/pull/3599
[#3601]: https://github.com/DataDog/dd-sdk-ios/pull/3601

[@00fa9a]: https://github.com/00FA9A
[@britton-earnin]: https://github.com/Britton-Earnin
[@hengyu]: https://github.com/Hengyu
[@leffelmania]: https://github.com/LeffelMania
[@simpleapp]: https://github.com/SimpleApp
[@tsvetelinvladimirov]: https://github.com/TsvetelinVladimirov
[@arnauddorgans]: https://github.com/arnauddorgans
[@ben-yolabs]: https://github.com/ben-yolabs
[@earltedly]: https://github.com/earltedly
[@flobories]: https://github.com/flobories
[@hyling]: https://github.com/hyling
[@jegnux]: https://github.com/jegnux
[@joeydong]: https://github.com/joeydong
[@jracollins]: https://github.com/jracollins
[@lgaches]: https://github.com/lgaches
[@lmramirez]: https://github.com/lmramirez
[@marcusway]: https://github.com/marcusway
[@aldoKelvianto]: https://github.com/aldoKelvianto
[@matcartmill]: https://github.com/matcartmill
[@michalsrutek]: https://github.com/michalsrutek
[@philtre]: https://github.com/philtre
[@pingd]: https://github.com/pingd
[@provtheodorenewell]: https://github.com/provTheodoreNewell
[@safa-ads]: https://github.com/safa-ads
[@sdejesusf]: https://github.com/sdejesusF
[@avdlee]: https://github.com/AvdLee
[@dfed]: https://github.com/dfed
[@cltnschlosser]: https://github.com/cltnschlosser
[@alexfanatics]: https://github.com/alexfanatics
[@changm4n]: https://github.com/changm4n
[@jfiser-paylocity]: https://github.com/jfiser-paylocity
[@Hengyu]: https://github.com/Hengyu
[@naftaly]: https://github.com/naftaly
[@jbluntz]: https://github.com/jbluntz
[@tdr-alays]: https://github.com/tdr-alays
[@blimmer]: https://github.com/blimmer
[@thedavidharris]: https://github.com/thedavidharris
[@noremac]: https://github.com/noremac
[@saladdays831]: https://github.com/saladdays831
