---
last_updated: 2026-12-31
sdk_version: 3.24.0
verified_against_commit: 11d21a8c6
tracked_files:
  - DatadogRUM/Sources/RUM.swift
  - DatadogRUM/Sources/RUMConfiguration.swift
  - DatadogRUM/Sources/RUMConfiguration+RemoteConfiguration.swift
  - DatadogRUM/Sources/RUMMonitor.swift
  - DatadogRUM/Sources/RUMMonitorProtocol.swift
---

# RUM (Real User Monitoring) Feature

## Overview

RUM tracks user interactions, views, resources, errors, and performance metrics in applications on Apple platforms. It requires initialization via `Datadog.initialize()` before enabling.

**Platform**: iOS, tvOS, watchOS, visionOS, macOS (Swift Package Manager only) — with platform-specific limitations:
- **iOS / visionOS**: Full feature set.
- **tvOS**: UIKit and SwiftUI view tracking, press-based action tracking for both frameworks through `uiKitActionsPredicate`, app hangs, long tasks, vitals, slow frames, memory warnings, and watchdog terminations. `swiftUIActionsPredicate` is accepted in configuration but is not used by tvOS action instrumentation. Scroll and swipe tracking is not supported.
- **macOS**: automatic `NSViewController` views through `appKitViewsPredicate`, and left-click, menu, and toolbar actions through `macOSActionsPredicate`; menu actions include keyboard shortcuts. SwiftUI views are tracked with `.trackRUMView()` (`swiftUIViewsPredicate` is experimental). `swiftUIActionsPredicate`, `trackBackgroundEvents`, `trackWatchdogTerminations`, `trackMemoryWarnings`, and `trackSlowFrames` are not available. Once a view was tracked, events with no active view go to a "NoActiveView" view. Views stop when the Mac sleeps and restart on wake (for manually tracked views, unless `trackViewsAutomaticStopOnBackground` is `false`); only sleep counts as suspension. Views are tracked in one application-level stack, not per window.
- **watchOS**: No automatic view/action tracking predicates (UIKit and SwiftUI), no memory warnings. URLSession tracking, event mappers, manual RUM instrumentation, session callbacks, and CPU/memory vitals are available. Refresh-rate and slow-frame data are unavailable (no DisplayLink on watchOS).

## Quick Start Example

```swift
import DatadogCore
import DatadogRUM

// 1. Initialize Core SDK first
Datadog.initialize(
    with: Datadog.Configuration(
        clientToken: "<client_token>",
        env: "<environment>"
    ),
    trackingConsent: .granted
)

// 2. Configure and enable RUM
RUM.enable(
    with: RUM.Configuration(
        applicationID: "<rum_application_id>",
        
        // Session sampling: 100 = all sessions tracked, 0 = none tracked
        // Default: 100.0
        sessionSampleRate: 100.0,
        
        // UIKit automatic view tracking - provide predicate to enable
        // Default: nil (disabled)
        // Or use custom: MyCustomViewsPredicate()
        uiKitViewsPredicate: DefaultUIKitRUMViewsPredicate(),
        
        // UIKit automatic action tracking - provide predicate to enable
        // Default: nil (disabled)
        // Or use custom: MyCustomActionsPredicate()
        uiKitActionsPredicate: DefaultUIKitRUMActionsPredicate(),
        
        // SwiftUI automatic view tracking - provide predicate to enable
        // Default: nil (disabled)
        // Or use custom: MyCustomViewsPredicate()
        // Note: Also requires uiKitViewsPredicate for SwiftUI tracking to work correctly
        // Note: Experimental API - may change in future releases
        swiftUIViewsPredicate: DefaultSwiftUIRUMViewsPredicate(),
        
        // SwiftUI automatic action tracking - provide predicate to enable
        // Default: nil (disabled)
        // Or use custom: MyCustomActionsPredicate()
        // Note: Also requires uiKitActionsPredicate for SwiftUI tracking to work correctly
        // Note: Experimental API - behavior differs between iOS 17 and below vs iOS 18+
        swiftUIActionsPredicate: DefaultSwiftUIRUMActionsPredicate(isLegacyDetectionEnabled: true),
        
        // Automatic network resource tracking - provide config to enable
        // Default: nil (disabled)
        urlSessionTracking: RUM.Configuration.URLSessionTracking(
            // Optional: Enable distributed tracing for first-party hosts
            firstPartyHostsTracing: .trace(
                hosts: ["api.example.com", "example.com"],
                sampleRate: 100.0
            ),
            // Optional: Add custom attributes to resources.
            // Note: in registered-delegate mode (enableDurationBreakdown), `data` is:
            //   - nil for media types (image/*, video/*, audio/*, application/octet-stream)
            //   - nil for responses over 512 KB (all other types)
            // For async/await, `data` is provided for `data(for:)` / `data(from:)` but nil for async upload/download/bytes.
            resourceAttributesProvider: { request, response, data, error in
                return ["custom.attribute": "value"]
            },
            // Optional: Capture HTTP headers from requests and responses
            // Default: .disabled
            // Options:
            //   .disabled - No header capture
            //   .defaults - Capture predefined common headers (cache-control, content-type, etag, etc.)
            //   .custom([rules]) - Capture headers by custom rules
            trackResourceHeaders: .defaults,
            // Optional: Exclude specific URLs from RUM resource tracking.
            // Plain strings match exactly; `*` matches any characters (multiple allowed).
            disallowList: ["https://api.example.com/health", "https://*.internal.example.com/*"]
        ),
        
        // Track user frustrations (error taps following errors)
        // Default: true
        trackFrustrations: true,
        
        // Track events when no view is active (creates background view, unavailable on macOS)
        // Default: false
        // Warning: May increase session count and billing
        trackBackgroundEvents: false,
        
        // Stop the active manually tracked view when the app leaves the foreground
        // (on macOS, when the system sleeps) and restart it with the same identity on return
        // Default: true
        trackViewsAutomaticStopOnBackground: true,
        
        // Long task threshold: report tasks on main thread exceeding duration
        // Default: 0.1 (100ms)
        // Set to nil or 0 to disable
        longTaskThreshold: 0.1,
        
        // App hang threshold: report hangs exceeding duration
        // Default: nil (disabled)
        // Minimum: 0.1 seconds
        // Requires Crash Reporting for stack traces
        appHangThreshold: 2.0,
        
        // Track watchdog terminations as RUM errors (unavailable on macOS)
        // Default: false
        trackWatchdogTerminations: false,
        
        // Mobile vitals collection frequency
        // Default: .average
        // Options: .frequent (100ms), .average (500ms), .rare (1000ms), or nil (disabled)
        vitalsUpdateFrequency: .average,
        
        // Time-to-Network-Settled predicate: classify resources for TNS metric
        // Default: TimeBasedTNSResourcePredicate() (resources within 100ms of view start)
        networkSettledResourcePredicate: TimeBasedTNSResourcePredicate(threshold: 0.1),
        
        // Interaction-to-Next-View predicate: classify last interaction for INV metric
        // Default: TimeBasedINVActionPredicate() (actions within 3s of next view)
        // Set to nil to disable INV metric
        nextViewActionPredicate: TimeBasedINVActionPredicate(maxTimeToNextView: 3.0),
        
        // Event mappers: modify events before sending
        // viewEventMapper can modify but NOT drop views (non-optional return)
        viewEventMapper: { viewEvent in
            var modified = viewEvent
            // Modify view event
            return modified
        },
        
        // Other event mappers can drop events by returning nil
        resourceEventMapper: { resourceEvent in
            var modified = resourceEvent
            // Scrub sensitive data
            modified.resource.url = scrubURL(modified.resource.url)
            return modified // or return nil to drop
        },
        // Default: nil (no modification) for each of these mappers
        actionEventMapper: nil,
        errorEventMapper: nil,
        longTaskEventMapper: nil,
        
        // Session start callback
        // Note: this is a `@Sendable` closure (SessionListener) — it may be
        // invoked from a background queue, so only capture Sendable state.
        onSessionStart: { sessionId, isDiscarded in
            // `sessionId` matches the emitted RUM event `session.id`
            print("Session \(sessionId) started, sampled out: \(isDiscarded)")
        },
        
        // Custom RUM intake endpoint
        // Default: nil (uses Datadog intake)
        customEndpoint: nil,
        
        // Track anonymous user ID across sessions
        // Default: true
        trackAnonymousUser: true,
        
        // Track memory warnings as RUM errors (unavailable on watchOS and macOS)
        // Default: true
        trackMemoryWarnings: true,
        
        // Track slow frames / view hitches (unavailable on macOS)
        // Default: true
        trackSlowFrames: true,
        
        // SDK telemetry sampling rate (for Datadog internal monitoring)
        // Default: 20.0
        telemetrySampleRate: 20.0,
        
        // Collect accessibility settings in view events
        // Default: false
        collectAccessibility: false,
        
        // RUM feature flags
        // Default: .defaults ([.trackScrollAndSwipeActions: true, .viewUpdates: true])
        // Set [.trackScrollAndSwipeActions: false] to disable automatic
        // scroll/swipe action tracking and INV attribution for those gestures.
        // Set [.viewUpdates: false] to always resend the full view event
        // on every update, instead of incremental view_update deltas
        featureFlags: .defaults
    )
)

// 3. (Optional) Enable duration breakdown for detailed timing data
// This must be called AFTER RUM.enable()
URLSessionInstrumentation.enableDurationBreakdown(
    with: .init(delegateClass: CustomURLSessionDelegate.self)
)

// 4. Use RUM Monitor for manual tracking
let monitor = RUMMonitor.shared()

// Start a view
monitor.startView(key: "ProductList", name: "Product List Screen")

// Add custom error
monitor.addError(message: "Failed to load products", source: .network)

// Read the active sampled-in session ID, matching emitted RUM event `session.id`
monitor.currentSessionID { sessionId in
    print("Current RUM session: \(sessionId ?? "none")")
}

// Stop the view
monitor.stopView(key: "ProductList")
```

## Key Files

### Feature Entry Point
- **`DatadogRUM/Sources/RUM.swift`** - Main entry point. Call `RUM.enable(with:)` to activate the feature.

### Configuration
- **`DatadogRUM/Sources/RUMConfiguration.swift`** - All configuration options available to customers.
  - Defines what can be tracked (views, actions, resources, errors)
  - Sampling rates and performance options
  - Event mappers and callbacks
  - Check this file to understand what customers can configure
- **`DatadogRUM/Sources/RUMConfiguration+RemoteConfiguration.swift`** - Applies Datadog Remote Configuration on top of the in-code `RUM.Configuration`, once, at `RUM.enable(with:)` time (see [Remote Configuration](#remote-configuration))

### Public API
- **`DatadogRUM/Sources/RUMMonitor.swift`** - Access point for manual RUM tracking via `RUMMonitor.shared()`. Both `RUM.enable(with:in:)` and `RUMMonitor.shared(in:)` accept an optional Core instance and use the default instance when omitted.
- **`DatadogRUM/Sources/RUMMonitorProtocol.swift`** - Full API for manual RUM instrumentation
  - Views (inherited from `RUMMonitorViewProtocol`): `startView()`, `stopView()` by string key on all platforms, or by view controller except on watchOS; `addTiming(name:)`; experimental SPI `addViewLoadingTime(overwrite:)`
  - View attributes: `addViewAttribute(forKey:value:)`, `addViewAttributes(_:)`, `removeViewAttribute(forKey:)`, `removeViewAttributes(forKeys:)` affect the current view
  - Global attributes: `addAttribute(forKey:value:)`, `addAttributes(_:)`, `removeAttribute(forKey:)`, `removeAttributes(forKeys:)` affect subsequent RUM events
  - Errors: `addError()` accepts a message or an `Error`; `RUMErrorSource` cases are `.source`, `.network`, `.webview`, `.console`, `.logger`, and `.custom`. Use a string value for `RUM.Attributes.errorFingerprint` to supply a custom error fingerprint.
  - Resources: `startResource()` accepts a request, URL, or HTTP method and URL string; `addResourceMetrics()` adds URLSession timing; `stopResource()` accepts a response or status code and `RUMResourceType`; `stopResourceWithError()` accepts an `Error`, or a message with an optional type and stack trace
  - Actions: `addAction()`, `startAction()`, `stopAction()`; `RUMActionType` cases are `.tap`, `.click`, `.scroll`, `.swipe`, and `.custom`
  - Sessions: `currentSessionID(completion:)`; `stopSession()` ends the session, with the next `startView()` or `addAction()` starting a new one
  - App launch: `reportAppFullyDisplayed()` records time to full display (TTFD). RUM also reports time to initial display (TTID) automatically: the first rendered frame on iOS, tvOS and visionOS, and the first window shown on macOS, of any kind, including a menu bar item. TTFD is written after TTID and is dropped when there is no TTID, for example when a macOS app never shows a window. Neither is reported on watchOS.
  - Feature flag evaluations: `addFeatureFlagEvaluation(name:value:)` records the result on the current view
  - Operations (preview): `startOperation(name:operationKey:attributes:options:)`, `succeedOperation(name:operationKey:attributes:)`, `failOperation(name:operationKey:reason:attributes:)`. `RUMFeatureOperationFailureReason` cases are `.error`, `.abandoned`, and `.other`; `options` can supply profiling options (see `DatadogProfiling/PROFILING_FEATURE.md`).
  - **Deprecated** operation aliases: `startFeatureOperation()`, `succeedFeatureOperation()`, and `failFeatureOperation()` remain available; use the corresponding operation methods above
  - Debugging: `debug` (default: `false`) displays an outline identifying the active RUM view

### Implementation
- **`DatadogRUM/Sources/Feature/RUMFeature.swift`** - Internal feature implementation. Shows how configuration translates to behavior.
- **`DatadogRUM/Sources/RUMVitals/RenderLoop/RenderLoopObserver.swift`** - Internal display-link lifetime and frame delivery. A weak callback target lets the observer and its readers be released when their owning RUM graph is released.

## Configuration Categories

### Automatic Tracking
Requires configuration to be set, otherwise disabled by default:
- **View tracking**: `uiKitViewsPredicate`, `swiftUIViewsPredicate` *(SwiftUI: experimental)*
- **Action tracking**: `uiKitActionsPredicate`, `swiftUIActionsPredicate` *(SwiftUI: experimental, behavior differs on iOS 17 vs iOS 18+)*
- **Resource tracking**: `urlSessionTracking` (automatic), optionally call `URLSessionInstrumentation.enableDurationBreakdown(with: .init(delegateClass: YourSessionDelegate.self))` for detailed timing
- **Distributed tracing**: `urlSessionTracking.firstPartyHostsTracing` accepts `.trace(hosts:sampleRate:traceControlInjection:)` for Datadog and W3C headers, or `.traceWithHeaders(hostsWithHeaders:sampleRate:traceControlInjection:)` to select header types per host. Both default to a 100% trace sample rate and `.sampled` injection.
- **Header capture**: `urlSessionTracking.trackResourceHeaders` — `.disabled` (default), `.defaults` (common headers), or `.custom([rules])`. Each `HeaderCaptureRule` is `.defaults` or `.matchHeaders([String])` (exact, case-insensitive header names).
- **Resource disallow list**: `urlSessionTracking.disallowList` — URL patterns excluded from RUM resource tracking (`*` wildcards)

### Performance Monitoring
- **Long tasks**: `longTaskThreshold` (default: 0.1s)
- **App hangs**: `appHangThreshold` (default: nil/disabled) — stack traces require Crash Reporting, and can be opted out of with `CrashReporting.Configuration.appHangBacktraceEnabled`
- **Vitals**: `vitalsUpdateFrequency` (default: .average)
- **Accessibility**: `collectAccessibility` (default: false) — adds the device accessibility settings to view events. On macOS, only increase contrast, differentiate without color, reduce transparency, reduce motion, invert colors, VoiceOver, Switch Control and right-to-left layout are collected; the other settings are not collected on macOS and stay unknown. Unavailable on watchOS
- **Slow frames**: `trackSlowFrames` (default: true) — captures view hitches and attaches them to the corresponding RUM view. Unavailable on macOS, where rendering is not measured yet

### Sampling
- **Sessions**: `sessionSampleRate` (default: 100%)
- **Telemetry**: `telemetrySampleRate` (default: 20%)

### Event Modification
Event mappers allow modifying or dropping events before upload:
- `viewEventMapper` - Modify views only (cannot return `nil` - views cannot be dropped)
- `resourceEventMapper` - Modify or drop resource events (can return `nil`)
- `errorEventMapper` - Modify or drop error events (can return `nil`)
- `actionEventMapper` - Modify or drop action events (can return `nil`)
- `longTaskEventMapper` - Modify or drop long task events (can return `nil`)

**Note**: To filter views, use view predicates instead of the mapper.

`errorEventMapper` also applies to fatal App Hangs and watchdog terminations, which are sent on the next app launch. Dropping them is not supported: if `errorEventMapper` returns `nil`, the unmodified error is sent and a warning is logged. Their view update is built from the last view, which `viewEventMapper` already mapped, so the mapper isn't applied again.

Keep mappers fast and make no assumptions about the thread they run on. Do not dispatch to other queues from a mapper: dispatching synchronously to the main queue (e.g. `DispatchQueue.main.sync`) may cause a deadlock.

### Feature Flags
- `featureFlags` defaults to `.defaults`, currently `[.trackScrollAndSwipeActions: true, .viewUpdates: true]`.
- Flags omitted from a custom dictionary fall back to their entry in `.defaults`, or `false` if no default is declared. An empty dictionary therefore still enables scroll/swipe tracking and view updates; set a flag explicitly to `false` to disable it.
- `.trackScrollAndSwipeActions`: when set to `false`, disables automatic scroll and swipe action tracking done through `UIScrollView.delegate` swizzling. It has no effect unless `uiKitActionsPredicate` is configured. Disabling it also prevents scroll/swipe gestures from being considered for INV (Interaction-to-Next-View) attribution.
- `.viewUpdates`: defaults to `true`. When `true`, changes how view updates are reported: instead of resending the full view event on every update, the SDK sends one full event and then only the fields that changed since (as a `view_update` event). A full event is still sent every 10th update so the view state can be fully reconstructed even if some updates are lost in transit. Set to `false` to opt out and always send full view events.
- `.none`: no-op feature flag case kept in the public enum.

### Timeseries Collection (Experimental)
- `RUM.Configuration.timeseries` — gated behind `@_spi(Experimental)`; not an init parameter, must be set on the configuration instance before calling `RUM.enable(with:)`. Default: `nil` (disabled).
- Set it to `RUM.Configuration.Timeseries(collectTypes:)`, or to the built-in `.default`, to sample memory footprint and/or CPU usage roughly once per second during a RUM session, uploaded as timeseries events scoped to the session.
  ```swift
  @_spi(Experimental) import DatadogRUM

  var rumConfig = RUM.Configuration(applicationID: "<rum_application_id>")
  rumConfig.timeseries = .default // memory + cpu
  // or, to pick specific types explicitly:
  // rumConfig.timeseries = RUM.Configuration.Timeseries(collectTypes: [.memory])
  RUM.enable(with: rumConfig)
  ```
- `collectTypes` is a mandatory `Set<TimeseriesType>` — there is no implicit "collect everything" default and no nil state. Use `RUM.Configuration.Timeseries.default` (`[.memory, .cpu]`) to opt into the standard set explicitly; this constant is stable across SDK versions.
- `TimeseriesType`: `.memory` (memory footprint and the portion of it the system has compressed), `.cpu` (usage percentage). `.cpu` is unavailable on watchOS and is filtered out of `collectTypes` automatically there.
- Timeseries are not collected in app extensions (e.g. widgets): `RUMFeature` creates no collector when the bundle type is not `.iOSApp`, because extensions receive no app lifecycle notifications to pause collection and write buffered samples.
- Samples are buffered in memory and written in batches of 120, and when the session is paused, stopped, or the SDK is flushed. On macOS, buffered samples are also written when the app terminates, and sudden termination stays disabled while samples are buffered, which is most of the session.
- When enabled, `core.telemetry.usage(event: .timeseries)` is fired once from `RUM.enable(with:)` to report adoption.

## Remote Configuration

When `Datadog.Configuration.remoteConfiguration` is set, Core fetches and caches a configuration document from the Datadog CDN. If one is available (from cache or from the initial fetch) when `RUM.enable(with:)` runs, it is merged onto the in-code `RUM.Configuration` **once**, before the feature starts — not applied live afterward, so a later CDN refresh during the same session has no effect until the next process launch.

- **`rum` namespace** overrides: `telemetrySampleRate`, `trackAnonymousUser`, `trackFrustrations`, `longTaskThreshold`/`appHangThreshold` (an explicit `enabled: false` disables the feature regardless of threshold), `vitalsUpdateFrequency`, `trackBackgroundEvents`/`trackSlowFrames`/`trackWatchdogTerminations` (except on macOS), `trackUserInteractions` (except on watchOS), and `trackMemoryWarnings` (except on watchOS and macOS). `trackResources` and `trackUserInteractions` have no direct stored property — they toggle whether `urlSessionTracking` / the action predicates are present, installing a default implementation only if the developer left them unset.
- **`rum.disallowList`** replaces the in-code `urlSessionTracking.disallowList` (an empty list clears it). It is applied after the `trace` namespace, so it also covers instrumentation enabled by `trace`, but it never enables URLSession instrumentation on its own. The remote document is served from a public CDN, so patterns should not contain sensitive paths.
- **`trace` namespace** configures distributed tracing on RUM's own URLSession instrumentation (traced hosts, sample rate, header/propagator types, injection strategy), merged field by field onto any in-code `urlSessionTracking.firstPartyHostsTracing`. An explicit `rum.trackResources == false` disables that instrumentation and suppresses `trace` entirely, regardless of the hosts it declares.
- A parameter the remote configuration omits keeps its in-code value. Passing `nil` (no remote configuration fetched) leaves the configuration unchanged.
- See `RUMConfiguration+RemoteConfiguration.swift` for the full merge rules, and `DatadogTrace/TRACE_FEATURE.md#remote-configuration` for how Trace's own remote `trace.sampleRate` differs from this one (RUM owns propagation enablement; Trace only owns its default tracer's span sample rate).

## Common Troubleshooting Patterns

### "No RUM data appearing"
1. Check `Datadog.initialize()` and `RUM.enable()` were called
2. Verify session wasn't sampled out (check `sessionSampleRate`)
3. `currentSessionID(completion:)` returns `nil` when there is no active session or the active session is sampled out

### "Views or actions not tracked"
1. Check if predicates are configured in RUMConfiguration
2. For UIKit: `uiKitViewsPredicate` and `uiKitActionsPredicate` must be set
3. For SwiftUI: `swiftUIViewsPredicate` and `swiftUIActionsPredicate` must be set, as well as UIKit predicates
4. If scroll/swipe actions are missing while taps still appear, check `featureFlags[.trackScrollAndSwipeActions]`; setting it to `false` disables those automatic actions and their INV attribution

### "Network requests not tracked"
1. Verify `urlSessionTracking` is configured in RUMConfiguration (RUM.enable() handles URLSessionInstrumentation internally)
2. Network requests are automatically tracked without additional configuration
3. For detailed timing breakdown (DNS, SSL, TTFB), call `URLSessionInstrumentation.enableDurationBreakdown(with: .init(delegateClass: YourSessionDelegate.self))` after RUM has been enabled

### "Some events missing"
1. Check if event mappers are configured - `resourceEventMapper`, `errorEventMapper`, `actionEventMapper`, `longTaskEventMapper` can drop events by returning `nil`
2. Note: `viewEventMapper` cannot drop views - use predicates to filter views instead
3. New events need a tracked view, unless background-event tracking supplies one. An in-flight Resource can finish on its retained starting view after navigation or `stopSession()`, subject to existing expiration and mapper rules.

## Feature Interactions

- **Crash Reporting**: Enhances App Hang monitoring with stack traces. Set `CrashReporting.Configuration.appHangBacktraceEnabled` to `false` to keep crash reports but drop App Hang stack traces
- **Tracing**: Network resources can create distributed traces via `firstPartyHostsTracing`. When Trace owns automatic URLSession spans, captured RUM ownership remains tied to the request start. Avoid overlapping RUM and Trace URLSession tracking for the same requests.
- **Remote Configuration**: when configured, drives RUM's distributed-tracing enablement (`trace` namespace) instead of Trace's own remote configuration — see [Remote Configuration](#remote-configuration)
- **Session Replay**: RUM must be enabled for Session Replay to work
- **WebView Tracking**: Enables RUM tracking in web views. Requires:
  - `WebViewTracking.enable(webView:hosts:)` called on the native side
  - Web page instrumented with Datadog Browser SDK
  - See `DatadogWebViewTracking/Sources/WebViewTracking.swift`

WebView RUM events are linked to the most recent native view with Session Replay enabled that started before the event's timestamp. Active views stay available for this lookup. Once a view becomes inactive, the SDK keeps it for up to three minutes to handle delayed events, with at most 30 views cached.

## Additional Context

- RUM uses sampling decisions at session start - once a session is sampled out, no events from that session are sent
- Background event tracking (`trackBackgroundEvents`) creates "fake" background views and may increase session count. The option does not exist on macOS, where apps have no background state: once a view was tracked, events with no active view go to a "NoActiveView" view
- Manually tracked views are stopped when the app leaves the foreground (on macOS, when the system sleeps) and restarted with the same identity when it returns, like automatically tracked views. Restarting extends the session, as an explicit `startView()` does. Set `trackViewsAutomaticStopOnBackground: false` to keep them running
- View tracking involves method swizzling of UIViewController lifecycle methods
- All automatic tracking can be disabled by not setting predicates; manual tracking always available via `RUMMonitor.shared()`
- If an automatically tracked URLSession transfer fails after receiving HTTP headers, RUM reports one network Error with the received status and no completed Resource. Complete responses, including empty HEAD/204 and HTTP error-status responses without a transport error, keep the Resource path. Use `errorEventMapper` to modify or drop the failed-transfer Error.
- A tracked Resource completion updates action counters only in its owning view. Within that view, it still updates the current eligible action; it does not bind the completion to the action that was active when the request started.
- A manual Resource still pending when its session expires (timeout or max duration) is dropped: its later stop sends no event and doesn't update actions in the new session. After `stopSession()`, pending Resources still complete, unless the stopped session times out or reaches its maximum duration first: it is then dropped with its pending Resources in the same way, and no new session is started from it.
- After `stopSession()`, a watchdog termination is not reported until a view of a new session is tracked.
- A watchdog termination is reported only if the app was in the foreground when it was killed: active, or inactive in the foreground (e.g. a hang during launch, or under a system overlay). Apps killed in the background are not reported, including after a background launch or after moving to the background while RUM was starting. Detection is also skipped on simulators, with a debugger attached, and after an app or OS update, a reboot, a crash, or a normal termination.
- For completed Resources, URLSession metrics populate `delivery_type` and `transfer_size` when available.
