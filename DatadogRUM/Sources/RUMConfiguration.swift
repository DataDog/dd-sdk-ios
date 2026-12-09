/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-2020 Datadog, Inc.
 */

import Foundation
import DatadogInternal
#if !os(watchOS)
import QuartzCore
#endif

// swiftlint:disable duplicate_imports
@_exported import enum DatadogInternal.URLSessionInstrumentation
@_exported import enum DatadogInternal.TracingHeaderType
@_exported import enum DatadogInternal.TraceContextInjection
@_exported import struct DatadogInternal.RUMViewEvent
@_exported import struct DatadogInternal.RUMResourceEvent
@_exported import struct DatadogInternal.RUMErrorEvent
@_exported import struct DatadogInternal.RUMActionEvent
@_exported import struct DatadogInternal.RUMLongTaskEvent
@_exported import struct DatadogInternal.ProfilingOptions
@_exported import protocol DatadogInternal.CACurrentMediaTimeProvider
@_exported import struct DatadogInternal.MediaTimeProvider
// swiftlint:enable duplicate_imports

extension RUM {
    /// RUM view event mapper.
    /// - See: `RUM.Configuration.viewEventMapper`.
    public typealias ViewEventMapper = (RUMViewEvent) -> RUMViewEvent

    /// RUM resource event mapper.
    /// - See: `RUM.Configuration.resourceEventMapper`.
    public typealias ResourceEventMapper = (RUMResourceEvent) -> RUMResourceEvent?

    /// RUM error event mapper.
    /// - See: `RUM.Configuration.errorEventMapper`.
    public typealias ErrorEventMapper = (RUMErrorEvent) -> RUMErrorEvent?

    /// RUM action event mapper.
    /// - See: `RUM.Configuration.actionEventMapper`.
    public typealias ActionEventMapper = (RUMActionEvent) -> RUMActionEvent?

    /// RUM long task event mapper.
    /// - See: `RUM.Configuration.longTaskEventMapper`.
    public typealias LongTaskEventMapper = (RUMLongTaskEvent) -> RUMLongTaskEvent?

    /// RUM session listener.
    /// - See: `RUM.Configuration.sessionListener`.
    public typealias SessionListener = @Sendable (String, Bool) -> Void

    /// RUM resource attributes provider.
    /// - See: `RUM.Configuration.URLSessionTracking.resourceAttributesProvider`.
    public typealias ResourceAttributesProvider = (URLRequest, URLResponse?, Data?, Error?) -> [AttributeKey: AttributeValue]?

    /// RUM feature configuration.
    public struct Configuration {
        /// An unique identifier of the RUM application in Datadog.
        public let applicationID: String

        /// The sampling rate for RUM sessions.
        ///
        /// It must be a number between 0.0 and 100.0, where 0 means no sessions will be sent
        /// and 100 means all will be uploaded.
        ///
        /// Default: `100.0`.
        public var sessionSampleRate: Float

        #if os(macOS)
        /// The predicate for automatically tracking `NSViewControllers` as RUM views.
        ///
        /// RUM will query this predicate for each `NSViewController` presented in the app. The predicate implementation
        /// should return RUM view parameters if the given controller should start a view, or `nil` to ignore it.
        ///
        /// You can use `DefaultAppKitRUMViewsPredicate` or create your own predicate by implementing `AppKitRUMViewsPredicate`.
        ///
        /// Note: Automatic RUM views tracking involves swizzling the `NSViewController` lifecycle methods.
        ///
        /// Default: `nil` - which means automatic RUM view tracking for AppKit is not enabled by default.
        public var appKitViewsPredicate: AppKitRUMViewsPredicate?

        /// The predicate for automatically tracking `NSEvents` as RUM actions.
        ///
        /// RUM will query this predicate for `NSView`s, `AccessibilityElement`s and `NSMenuItem` that the user interacts with.
        /// The predicate implementation should return RUM action parameters if the given interaction should be accepted, or `nil` to ignore it.
        /// Touch events on the keyboard are ignored for privacy reasons.
        ///
        /// Read the documentation of ``MacOSRUMActionsPredicate`` for more details.
        ///
        /// You can use `DefaultMacOSRUMActionsPredicate` or create your own predicate by implementing `MacOSRUMActionsPredicate`.
        ///
        /// Default: `nil` - which means automatic RUM action tracking is not enabled by default.
        public var macOSActionsPredicate: MacOSRUMActionsPredicate?
        #elseif !os(watchOS)
        /// The predicate for automatically tracking `UIViewControllers` as RUM views.
        ///
        /// RUM will query this predicate for each `UIViewController` presented in the app. The predicate implementation
        /// should return RUM view parameters if the given controller should start a view, or `nil` to ignore it.
        ///
        /// You can use `DefaultUIKitRUMViewsPredicate` or create your own predicate by implementing `UIKitRUMViewsPredicate`.
        ///
        /// Note: Automatic RUM views tracking involves swizzling the `UIViewController` lifecycle methods.
        ///
        /// Default: `nil` - which means automatic RUM view tracking for UIKit is not enabled by default.
        ///
        /// - Important: This feature is unavailable on watchOS. Use manual view tracking with `startView(key:name:attributes:)` instead.
        public var uiKitViewsPredicate: UIKitRUMViewsPredicate?

        /// The predicate for automatically tracking `UITouch` events as RUM actions.
        ///
        /// RUM will query this predicate for each `UIView` that the user interacts with. The predicate implementation
        /// should return RUM action parameters if the given interaction should be accepted, or `nil` to ignore it.
        /// Touch events on the keyboard are ignored for privacy reasons.
        ///
        /// You can use `DefaultUIKitRUMActionsPredicate` or create your own predicate by
        /// implementing `UIKitRUMActionsPredicate`.
        ///
        /// Note: Automatic RUM action tracking involves swizzling the `UIApplication.sendEvent(_:)` method.
        ///
        /// Default: `nil` - which means automatic RUM action tracking for UIKit is not enabled by default.
        ///
        /// - Important: This feature is unavailable on watchOS. Use manual action tracking with `addAction(type:name:attributes:)` instead.
        public var uiKitActionsPredicate: UIKitRUMActionsPredicate?
        #endif

        #if !os(watchOS)
        internal var ddKitActionsPredicate: DDKitRUMActionsPredicate? {
            #if os(macOS)
            return macOSActionsPredicate
            #else
            return uiKitActionsPredicate
            #endif
        }

        internal var ddKitViewsPredicate: DDKitRUMViewsPredicate? {
            #if os(macOS)
            return appKitViewsPredicate
            #else
            return uiKitViewsPredicate
            #endif
        }
        #endif

        #if !os(watchOS)
        /// The predicate for automatically tracking SwiftUI views as RUM views.
        ///
        /// RUM will query this predicate for each SwiftUI view detected through hosting controllers. The SDK extracts
        /// view names from the SwiftUI view hierarchy within those controllers, then passes those names to this predicate to determine which
        /// views should be tracked. The predicate implementation should return RUM view parameters if the given view
        /// should be tracked, or `nil` to ignore it.
        ///
        /// You can use `DefaultSwiftUIRUMViewsPredicate` or create your own predicate by implementing `SwiftUIRUMViewsPredicate`.
        ///
        /// Note: Automatic SwiftUI view tracking involves swizzling the `UIViewController` lifecycle methods of hosting controllers.
        ///
        /// Default: `nil` - which means automatic RUM view tracking for SwiftUI is not enabled by default.
        ///
        /// - Important: This feature is unavailable on watchOS. Use manual view tracking with `startView(key:name:attributes:)` instead.
        @available(*, message: "This API is experimental and may change in future releases")
        public var swiftUIViewsPredicate: SwiftUIRUMViewsPredicate?
        #endif

        #if !os(watchOS) && !os(macOS)
        /// The predicate for automatically tracking `UITouch` events as RUM actions.
        ///
        /// RUM will query this predicate for each view that the user interacts with. The predicate implementation
        /// should return RUM action parameters if the given interaction should be accepted, or `nil` to ignore it.
        /// Touch events on the keyboard are ignored for privacy reasons.
        ///
        /// You can use `DefaultSwiftUIRUMActionsPredicate` or create your own predicate by
        /// implementing `SwiftUIRUMActionsPredicate`.
        ///
        /// Note: Automatic RUM action tracking involves swizzling the `UIApplication.sendEvent(_:)` method.
        ///
        /// Default: `nil` - which means automatic RUM action tracking for SwiftUI is not enabled by default.
        ///
        /// - Important: This feature is unavailable on watchOS. Use manual action tracking with `addAction(type:name:attributes:)` instead.
        @available(*, message: "This API is experimental and may change in future releases")
        @available(*, message: "This API has different behavior on iOS 18 vs iOS 17 and below - component detection is more precise on iOS 18+")
        public var swiftUIActionsPredicate: SwiftUIRUMActionsPredicate?
        #endif

        /// The configuration for automatic RUM resources tracking.
        ///
        /// For capturing additional detailed timing breakdowns (DNS, SSL, TTFB, etc.), see
        /// `URLSessionInstrumentation.enableDurationBreakdown(with:in:)`.
        ///
        /// - Note: Automatic RUM resources tracking involves swizzling `URLSession` and `URLSessionTask` methods.
        ///
        /// Default: `nil` - which means automatic RUM resource tracking is not enabled by default.
        public var urlSessionTracking: URLSessionTracking?

        /// Determines whether automatic tracking of user frustrations should be enabled.
        ///
        /// RUM detects "error taps"  when an error follows a RUM tap action.
        ///
        /// Default: `true`.
        public var trackFrustrations: Bool

        #if !os(macOS)
        /// Determines whether RUM events should be tracked when no view is active (including when the app is in the background).
        ///
        /// If enabled, RUM will attach events to an automatically created "background" view.
        ///
        /// Note: Enabling this option may increase the number of sessions tracked and result in higher billing.
        ///
        /// Default: `false`.
        public var trackBackgroundEvents: Bool
        #endif

        #if !os(macOS)
        /// Determines whether the SDK should track application termination by the watchdog.
        ///
        /// Read more about watchdog terminations at https://developer.apple.com/documentation/xcode/addressing-watchdog-terminations
        ///
        /// Default: `false`.
        public var trackWatchdogTerminations: Bool
        #endif

        /// Enables RUM long tasks tracking with the given threshold (in seconds).
        ///
        /// Any operation on the main thread that exceeds this threshold will be reported as a RUM long task.
        /// To disable RUM long tasks tracking, set `nil` or `0`.
        ///
        /// Default: `0.1`.
        public var longTaskThreshold: TimeInterval?

        /// Enables App Hangs monitoring with the given threshold (in seconds).
        ///
        /// Only App Hangs that last more than this threshold will be reported. The minimal allowed value for this option is `0.1` seconds.
        /// To disable hangs monitoring, set this parameter to `nil`.
        ///
        /// - Note: Be cautious when setting the threshold to very small values, as it may lead to excessive reporting of hangs.
        ///         The SDK implements a secondary thread for monitoring App Hangs. To reduce CPU utilization, it tracks hangs with a tolerance of 2.5%, meaning that
        ///         some hangs lasting very close to this threshold may not be reported.
        ///
        /// - Note: App Hangs monitoring requires Datadog Crash Reporting to be enabled. Otherwise stack trace will be not reported in App Hang errors.
        ///         Stack traces can also be opted out of while keeping Crash Reporting enabled, with `CrashReporting.Configuration.appHangBacktraceEnabled`.
        ///
        /// - Default: `nil` (hangs monitoring disabled).
        public var appHangThreshold: TimeInterval?

        /// Sets the preferred frequency for collecting RUM vitals.
        ///
        /// To disable RUM vitals monitoring, set `nil`.
        ///
        /// Default: `.average`.
        public var vitalsUpdateFrequency: VitalsFrequency?

        /// The predicate used to classify resources for the Time-to-Network-Settled (TNS) view metric calculation.
        ///
        /// **Time-to-Network-Settled (TNS)** is a metric that measures the time from when a view becomes visible until all resources considered part of the view loading process
        /// are fully loaded. This metric helps to understand how long it takes for a view to be fully ready with all required resources loaded.
        ///
        /// The `NetworkSettledResourcePredicate` defines which resources are included in the TNS calculation based on their properties (e.g., start time, resource URL, etc.).
        ///
        /// Default: The default predicate, `TimeBasedTNSResourcePredicate`, calculates TNS using all resources that start within **100ms** of the view start.
        /// This time threshold can be customized by providing a custom predicate or adjusting the threshold in the default predicate.
        public var networkSettledResourcePredicate: NetworkSettledResourcePredicate

        /// The predicate used to classify the "last interaction" for the Interaction-to-Next-View (INV) metric.
        ///
        /// **Interaction-to-Next-View (INV)** is a metric that measures how long it takes from the last user interaction in a previous view
        /// until the next view starts. It provides insight into how quickly a new view is displayed after a user’s action.
        ///
        /// The `NextViewActionPredicate` determines which action in the previous view should be considered the "last interaction" for INV,
        /// based on properties such as action type, name, or timing relative to the next view’s start.
        ///
        /// Setting this property to `nil` will disable measuring Interaction to Next View.
        ///
        /// Default: The default predicate, `TimeBasedINVActionPredicate`, classifies actions as the last interaction if they occur within a
        /// 3-second threshold before the next view starts. You can customize this time threshold or provide your own predicate.
        public var nextViewActionPredicate: NextViewActionPredicate?

        /// Custom mapper for RUM view events.
        ///
        /// It can be used to modify view events before they are sent. The implementation of the mapper should
        /// obtain a mutable copy of `RUMViewEvent`, modify it, and return it. Keep the implementation fast
        /// and do not make any assumptions on the thread used to run it.
        /// Do not dispatch to other queues in it: dispatching synchronously to the main queue, for example with
        /// `DispatchQueue.main.sync`, may cause a deadlock.
        ///
        /// Note: This mapper ensures that all views are sent by preventing the return of `nil`. To drop certain automatically
        /// collected RUM views, adjust the implementations of the view predicates (see the `uiKitViewsPredicate` and `swiftUIViewsPredicate` options).
        ///
        /// Default: `nil`.
        public var viewEventMapper: RUM.ViewEventMapper?

        /// Custom mapper for RUM resource events.
        ///
        /// It can be used to modify resource events before they are sent. The implementation of the mapper should
        /// obtain a mutable copy of `RUMResourceEvent`, modify it, and return it. Returning `nil` will drop the event.
        /// Keep the implementation fast and do not make any assumptions on the thread used to run it.
        /// Do not dispatch to other queues in it: dispatching synchronously to the main queue, for example with
        /// `DispatchQueue.main.sync`, may cause a deadlock.
        ///
        /// Default: `nil`.
        public var resourceEventMapper: RUM.ResourceEventMapper?

        /// Custom mapper for RUM action events.
        ///
        /// It can be used to modify action events before they are sent. The implementation of the mapper should
        /// obtain a mutable copy of `RUMActionEvent`, modify it, and return it. Returning `nil` will drop the event.
        /// Keep the implementation fast and do not make any assumptions on the thread used to run it.
        /// Do not dispatch to other queues in it: dispatching synchronously to the main queue, for example with
        /// `DispatchQueue.main.sync`, may cause a deadlock.
        ///
        /// Default: `nil`.
        public var actionEventMapper: RUM.ActionEventMapper?

        /// Custom mapper for RUM error events.
        ///
        /// It can be used to modify error events before they are sent. The implementation of the mapper should
        /// obtain a mutable copy of `RUMErrorEvent`, modify it, and return it. Returning `nil` will drop the event.
        /// Keep the implementation fast and do not make any assumptions on the thread used to run it.
        /// Do not dispatch to other queues in it: dispatching synchronously to the main queue, for example with
        /// `DispatchQueue.main.sync`, may cause a deadlock.
        ///
        /// Default: `nil`.
        public var errorEventMapper: RUM.ErrorEventMapper?

        /// Custom mapper for RUM long task events.
        ///
        /// It can be used to modify long task events before they are sent. The implementation of the mapper should
        /// obtain a mutable copy of `RUMLongTaskEvent`, modify it, and return it. Returning `nil` will drop the event.
        /// Keep the implementation fast and do not make any assumptions on the thread used to run it.
        /// Do not dispatch to other queues in it: dispatching synchronously to the main queue, for example with
        /// `DispatchQueue.main.sync`, may cause a deadlock.
        ///
        /// Default: `nil`.
        public var longTaskEventMapper: RUM.LongTaskEventMapper?

        /// RUM session start callback.
        ///
        /// It takes 2 arguments:
        /// - Newly started session ID, matching the `session.id` field in emitted RUM events.
        /// - Flag indicating whether or not the session was discarded due to the sampling rate.
        /// Keep the implementation fast and do not make any assumptions on the thread that runs this callback.
        ///
        /// Default: `nil`.
        public var sessionListener: RUM.SessionListener?

        /// RUM session start callback.
        ///
        /// Default: `nil`.
        // TODO: RUM-20325 Remove in v4.
        @available(*, deprecated, renamed: "sessionListener", message: "Use sessionListener instead.")
        public var onSessionStart: RUM.SessionListener? {
            get { sessionListener }
            set { sessionListener = newValue }
        }

        /// Custom server url for sending RUM data.
        ///
        /// Default: `nil`.
        public var customEndpoint: URL?

        /// Enables collection of anonymous user id across sessions.
        ///
        /// When enabled, the SDK generates a unique, non-personal anonymous user ID that is persisted across
        /// app launches. This ID will be attached to each RUM Session, allowing you to link sessions
        /// originating from the same user/device without collecting personal data.
        ///
        /// Default: `true`.
        public var trackAnonymousUser: Bool

        #if !os(watchOS) && !os(macOS)
        /// Enables the collection of memory warnings.
        ///
        /// When enabled, all the memory warnings are reported as RUM Errors.
        ///
        /// Default: `true`.
        public var trackMemoryWarnings: Bool
        #endif

        #if !os(macOS)
        /// Enables the collection of slow frames (view hitches).
        ///
        /// When enabled, captured view hitches are attached to the corresponding RUM view.
        ///
        /// Default: `true`.
        public var trackSlowFrames: Bool
        #endif

        /// The sampling rate for SDK internal telemetry utilized by Datadog.
        /// This telemetry is used to monitor the internal workings of the entire Datadog iOS SDK.
        ///
        /// It must be a number between 0.0 and 100.0, where 0 means no telemetry will be sent,
        /// and 100 means all telemetry will be uploaded. The default value is 20.0.
        public var telemetrySampleRate: SampleRate

        /// Determines whether accessibility data should be collected and included in RUM view events.
        ///
        /// When enabled, the SDK will collect accessibility settings and include them in view events.
        ///
        /// Default: `false`.
        public var collectAccessibility: Bool

        /// Enables collection of memory and CPU timeseries events.
        ///
        /// When set, memory footprint and CPU usage are sampled every second and uploaded as
        /// timeseries events scoped to the RUM session. Timeseries are not collected in app extensions (e.g. widgets).
        ///
        /// Default: `nil` - which means timeseries collection is not enabled by default.
        @_spi(Experimental)
        public var timeseries: Timeseries?

        /// Feature flags to preview features in RUM.
        public var featureFlags: FeatureFlags

        // MARK: - Nested Types

        /// Configuration of automatic RUM resources tracking.
        public struct URLSessionTracking {
            /// Determines distributed tracing configuration for particular first-party hosts.
            ///
            /// Each request is classified as first-party or third-party based on the first-party hosts configured, i.e.:
            /// * If "example.com" is defined as a first-party host:
            ///     - First-party URL examples: https://example.com/ and https://api.example.com/v2/users
            ///     - Third-party URL example: https://foo.com/
            /// * If "api.example.com" is defined as a first-party host:
            ///     - First-party URL examples: https://api.example.com/ and https://api.example.com/v2/users
            ///     - Third-party URL examples: https://example.com/ and https://foo.com/
            ///
            /// RUM will create a trace for each first-party resource by injecting HTTP trace headers and creating an APM span.
            /// If your backend is also instrumented with Datadog, you will see the full trace (app → backend).
            ///
            /// Default: `nil` - which means distributed tracing is not enabled by default.
            public var firstPartyHostsTracing: FirstPartyHostsTracing?

            /// Custom attributes provider for intercepted RUM resources.
            ///
            /// This closure gets called for each network request intercepted by RUM. Use it to return additional
            /// attributes for RUM resource based on the provided request, response, data, and error.
            /// Keep the implementation fast and do not make any assumptions on the thread used to run it.
            ///
            /// For async/await APIs, `data` is provided for `URLSession.data(for:delegate:)` and `data(from:delegate:)`.
            /// It is `nil` for async `upload`, `download` and `bytes` APIs.
            ///
            /// **Constraints on the `data` parameter in registered-delegate mode**
            /// (`URLSessionInstrumentation.enableDurationBreakdown(with:)`):
            /// - Media responses (`image/*`, `video/*`, `audio/*`, `application/octet-stream`) always pass `nil`.
            /// - All other responses are capped at 512 KB; `data` is `nil` for larger responses.
            ///
            /// Default: `nil`.
            public var resourceAttributesProvider: RUM.ResourceAttributesProvider?

            /// Configuration for capturing HTTP headers from network requests and responses.
            ///
            /// When enabled, the SDK captures configured HTTP headers from intercepted URLSession requests and responses
            /// and includes them in RUM Resource events. Sensitive headers are filtered out for security reasons
            /// (e.g., `Authorization` and `Cookie` headers are never captured) and size limits are enforced.
            ///
            /// - `.disabled`: No header capture.
            /// - `.defaults`: Capture a predefined set of common request and response headers.
            /// - `.custom([rules])`: Capture headers based on custom rules.
            ///
            /// Default: `.disabled`.
            public var trackResourceHeaders: TrackResourceHeaders = .disabled

            /// URL patterns disallowed from automatic RUM resource tracking.
            ///
            /// Matching requests produce no RUM Resource, and no APM span reconstructed from a RUM Resource.
            /// The disallow list takes priority over RUM first-party hosts tracing.
            ///
            /// A pattern matches the full URL: plain strings match exactly, `*` matches any characters (multiple
            /// allowed). Patterns with no literal (e.g. `"*"`) are ignored.
            ///
            /// Default: `[]`.
            public var disallowList: [String] = []

            /// Private init to avoid `invalid redeclaration of synthesized memberwise init(...:)` in extension.
            private init() {}
        }

        /// Frequency for collecting RUM vitals.
        public enum VitalsFrequency: String {
            /// Every `100ms`.
            case frequent
            /// Every `500ms`.
            case average
            /// Every `1000ms`.
            case rare
        }

        /// Configuration for collecting memory and CPU timeseries during a RUM session.
        @_spi(Experimental)
        public struct Timeseries {
            /// The specific timeseries types to collect.
            public var collectTypes: Set<TimeseriesType>

            /// Creates a timeseries configuration.
            /// - Parameters:
            ///   - collectTypes: The specific timeseries types to collect.
            public init(
                collectTypes: Set<TimeseriesType>
            ) {
                self.collectTypes = collectTypes
            }

            /// The default timeseries configuration: memory and CPU.
            public static let `default` = Timeseries(collectTypes: [.memory, .cpu])
        }

        /// A timeseries type that can be collected.
        @_spi(Experimental)
        public enum TimeseriesType: CaseIterable {
            /// Memory footprint and percentage of total device RAM.
            case memory
            /// CPU usage as a percentage.
            case cpu
        }

        // MARK: - Internal

        /// An extra sampling rate for configuration telemetry events. It is applied on top of the value configured in public `telemetrySampleRate`.
        internal var configurationTelemetrySampleRate: SampleRate = 20.0
        /// Sample rate for "view ended" metric in telemetry.
        internal var viewEndedSampleRate = ViewEndedController.defaultSampleRate
        /// Sample rate for "session ended" metric in telemetry.
        internal var sessionEndedSampleRate = SessionEndedMetricController.defaultSampleRate
        /// Allows cross-platform SDKs to disable first frame automatic detection for the TTID metric.
        /// This can then be manually reported with `RUMMonitor._internal.reportAppDisplayInitialized(at:)`
        internal var reportsAppDisplayInitializedManually = false

        internal var uuidGenerator: RUMUUIDGenerator = DefaultRUMUUIDGenerator()

        internal var traceIDGenerator: TraceIDGenerator = DefaultTraceIDGenerator()
        internal var spanIDGenerator: SpanIDGenerator = DefaultSpanIDGenerator()

        /// The provider of the current date.
        internal var dateProvider: DateProvider = SystemDateProvider()
        /// The monotonic clock measuring session inactivity and maximum duration, including device sleep.
        internal var monotonicClock: MonotonicClock = SystemMonotonicClock()
        /// The media uptime matching Core Animation frame timestamps; pauses during device sleep.
        internal var mediaTimeProvider: CACurrentMediaTimeProvider = MediaTimeProvider()
        /// The main queue, subject to App Hangs monitoring.
        internal var mainQueue: DispatchQueue = .main
        /// Identifier of the current process, used to check if fatal App Hang originated in a previous process instance.
        internal var processID: UUID = currentProcessID
        /// The default notification center used for subscribing to app lifecycle events and system notifications.
        internal var notificationCenterProvider: NotificationCenterProvider = .default
        #if canImport(UIKit) && !os(watchOS)
        /// The factory to create the frame info provider. Defaults to the `CADisplayLink`.
        internal var frameInfoProviderFactory: (Any, Selector) -> FrameInfoProvider = { CADisplayLink(target: $0, selector: $1) }
        #endif
        /// The bundle object that contains the current executable.
        internal var bundle: Bundle = .main

        internal var debugSDK: Bool = ProcessInfo.processInfo.arguments.contains(LaunchArguments.Debug)
        internal var debugViews: Bool = ProcessInfo.processInfo.arguments.contains("DD_DEBUG_RUM")
        internal var ciTestExecutionID: String? = ProcessInfo.processInfo.environment["CI_VISIBILITY_TEST_EXECUTION_ID"]
        internal var syntheticsTestId: String? = ProcessInfo.processInfo.environment["_dd.synthetics.test_id"]
        internal var syntheticsResultId: String? = ProcessInfo.processInfo.environment["_dd.synthetics.result_id"]
        internal var syntheticsEnvironment: Bool { syntheticsTestId != nil || syntheticsResultId != nil }
        internal var sessionTypeOverride: String? = ProcessInfo.processInfo.environment["DD_SESSION_TYPE"]
    }

    // MARK: - Internal

    /// Used by `RUMApplicationScope` to notify when a session changes.
    ///
    /// In normal conditions the implementation should call the configuration's `sessionListener`
    /// if session scope is not `nil`, and do any additional work required. Check `RUMFeature.init`
    /// where a `SessionUpdater` is created.
    internal typealias SessionUpdater = (RUMSessionScope?) -> Void
}

extension RUM.Configuration.URLSessionTracking {
    /// Defines configuration for first-party hosts in distributed tracing.
    public enum FirstPartyHostsTracing {
        /// Trace the specified hosts using Datadog and W3C `tracecontext` tracing headers.
        ///
        /// Wildcard patterns using `*` are supported (e.g. `"*.example.com"`).
        ///
        /// - Parameters:
        ///   - hosts: The set of hosts to inject tracing headers. Note: Hosts must not include the "http(s)://" prefix.
        ///   - sampleRate: The sampling rate for tracing. This is ignored if Trace is enabled and there is an active span. Must be a value between `0.0` and `100.0`. Default: `100`.
        ///   - contextInjection: The strategy for injecting trace context into requests. Default: `.sampled`.
        case trace(
            hosts: Set<String>,
            sampleRate: Float = .maxSampleRate,
            contextInjection: TraceContextInjection = .sampled
        )

        /// Trace given hosts with using custom tracing headers.
        ///
        /// Wildcard patterns using `*` are supported (e.g. `"*.example.com"`).
        ///
        /// - `hostsWithHeaders` - Dictionary of hosts and tracing header types to use. Note: Hosts must not include "http(s)://" prefix.
        /// - `sampleRate` - The sampling rate for tracing. This is ignored if Trace is enabled and there is an active span. Must be a value between `0.0` and `100.0`. Default: `100`.
        /// - `contextInjection` - The strategy for injecting trace context into requests. Default: `.sampled`.
        case traceWithHeaders(
            hostsWithHeaders: [String: Set<TracingHeaderType>],
            sampleRate: Float = .maxSampleRate,
            contextInjection: TraceContextInjection = .sampled
        )

        // swiftlint:disable function_default_parameter_at_end
        /// Trace the specified hosts using Datadog and W3C `tracecontext` tracing headers.
        ///
        /// - Parameters:
        ///   - hosts: The set of hosts to inject tracing headers. Note: Hosts must not include the "http(s)://" prefix.
        ///   - sampleRate: The sampling rate for tracing. This is ignored if Trace is enabled and there is an active span. Must be a value between `0.0` and `100.0`. Default: `100`.
        ///   - traceControlInjection: The strategy for injecting trace context into requests.
        // TODO: RUM-20325 Remove in v4.
        @available(*, deprecated, renamed: "trace(hosts:sampleRate:contextInjection:)", message: "Use trace(hosts:sampleRate:contextInjection:) instead.")
        public static func trace(
            hosts: Set<String>,
            sampleRate: Float = .maxSampleRate,
            traceControlInjection: TraceContextInjection
        ) -> Self {
            .trace(hosts: hosts, sampleRate: sampleRate, contextInjection: traceControlInjection)
        }

        /// Trace given hosts with using custom tracing headers.
        ///
        /// - `hostsWithHeaders` - Dictionary of hosts and tracing header types to use. Note: Hosts must not include "http(s)://" prefix.
        /// - `sampleRate` - The sampling rate for tracing. This is ignored if Trace is enabled and there is an active span. Must be a value between `0.0` and `100.0`. Default: `100`.
        /// - `traceControlInjection` - The strategy for injecting trace context into requests.
        // TODO: RUM-20325 Remove in v4.
        @available(*, deprecated, renamed: "traceWithHeaders(hostsWithHeaders:sampleRate:contextInjection:)", message: "Use traceWithHeaders(hostsWithHeaders:sampleRate:contextInjection:) instead.")
        public static func traceWithHeaders(
            hostsWithHeaders: [String: Set<TracingHeaderType>],
            sampleRate: Float = .maxSampleRate,
            traceControlInjection: TraceContextInjection
        ) -> Self {
            .traceWithHeaders(hostsWithHeaders: hostsWithHeaders, sampleRate: sampleRate, contextInjection: traceControlInjection)
        }
        // swiftlint:enable function_default_parameter_at_end
    }

    /// Configuration for capturing HTTP headers from network requests and responses.
    public enum TrackResourceHeaders {
        /// No header capture. This is the default.
        case disabled

        /// Capture a predefined set of common request and response headers for all URLs.
        ///
        /// Default request headers: `cache-control`, `content-type`.
        /// Default response headers: `cache-control`, `content-encoding`, `content-length`,
        /// `content-type`, `etag`, `age`, `expires`, `vary`, `server-timing`, `x-cache`.
        case defaults

        /// Capture headers based on custom rules for all URLs.
        ///
        /// Multiple rules can be combined. For example, to capture default headers plus
        /// additional custom headers:
        /// ```swift
        /// .custom([.defaults, .matchHeaders(["x-request-id"])])
        /// ```
        case custom([HeaderCaptureRule])
    }

    /// A rule that defines which HTTP headers to capture.
    public enum HeaderCaptureRule {
        /// Include the predefined set of default headers.
        case defaults

        /// Match headers by exact name (case-insensitive).
        case matchHeaders([String])
    }

    /// Configuration for automatic RUM resources tracking.
    /// - Parameters:
    ///   - firstPartyHostsTracing: Distributed tracing configuration for particular first-party hosts.
    ///   - resourceAttributesProvider: Custom attributes provider for intercepted RUM resources.
    ///   - trackResourceHeaders: Configuration for capturing HTTP headers. Default: `.disabled`.
    ///   - disallowList: URL patterns disallowed from automatic RUM resource tracking. Default: `[]`.
    public init(
        firstPartyHostsTracing: RUM.Configuration.URLSessionTracking.FirstPartyHostsTracing? = nil,
        resourceAttributesProvider: RUM.ResourceAttributesProvider? = nil,
        trackResourceHeaders: TrackResourceHeaders = .disabled,
        disallowList: [String] = []
    ) {
        self.firstPartyHostsTracing = firstPartyHostsTracing
        self.resourceAttributesProvider = resourceAttributesProvider
        self.trackResourceHeaders = trackResourceHeaders
        self.disallowList = disallowList
    }
}

extension RUM.Configuration.TimeseriesType {
    /// The timeseries types available for collection on the current platform.
    internal static var allAvailableOnCurrentPlatform: Set<Self> {
#if os(watchOS)
        // CPU usage is unavailable on watchOS (`TimeseriesSessionCollector.processCPU()` always returns `nil`).
        return [.memory]
#else
        return [.memory, .cpu]
#endif
    }
}

extension RUM.Configuration.Timeseries {
    /// `collectTypes` filtered down to the types actually available on the current platform.
    ///
    /// Empty means timeseries collection should be disabled entirely (e.g. `collectTypes: [.cpu]` on watchOS).
    internal var effectiveCollectTypes: Set<RUM.Configuration.TimeseriesType> {
        let available = RUM.Configuration.TimeseriesType.allAvailableOnCurrentPlatform
        return collectTypes.intersection(available)
    }
}

extension RUM.Configuration {
    #if os(watchOS)
    /// Creates RUM configuration.
    /// - Parameters:
    ///   - applicationID: The RUM application identifier.
    ///   - sessionSampleRate: The sampling rate for RUM sessions. Must be a value between `0` and `100`. Default: `100`.
    ///   - urlSessionTracking: The configuration for automatic RUM resources tracking. Default: `nil`.
    ///   - trackFrustrations: Determines whether automatic tracking of user frustrations should be enabled. Default: `true`.
    ///   - trackBackgroundEvents: Determines whether RUM events should be tracked when no view is active. Default: `false`.
    ///   - longTaskThreshold: The threshold for RUM long tasks tracking (in seconds). Default: `0.1`.
    ///   - appHangThreshold: The threshold for App Hangs monitoring (in seconds). Default: `nil`.
    ///   - trackWatchdogTerminations: Determines whether the SDK should track application termination by the watchdog. Default: `false`.
    ///   - vitalsUpdateFrequency: The preferred frequency for collecting RUM vitals. Default: `.average`.
    ///   - networkSettledResourcePredicate: Predicate used to classify resources for the Time-to-Network-Settled (TNS) metric calculation.
    ///     Default: `TimeBasedTNSResourcePredicate()`.
    ///   - nextViewActionPredicate: The predicate used to classify which action in the previous view is considered the "last interaction"
    ///     for the Interaction-to-Next-View (INV) metric. Default: `TimeBasedINVActionPredicate()`.
    ///   - viewEventMapper: Custom mapper for RUM view events. Default: `nil`.
    ///   - resourceEventMapper: Custom mapper for RUM resource events. Default: `nil`.
    ///   - actionEventMapper: Custom mapper for RUM action events. Default: `nil`.
    ///   - errorEventMapper: Custom mapper for RUM error events. Default: `nil`.
    ///   - longTaskEventMapper: Custom mapper for RUM long task events. Default: `nil`.
    ///   - sessionListener: RUM session start callback receiving a session ID matching emitted RUM event `session.id`. Default: `nil`.
    ///   - customEndpoint: Custom server url for sending RUM data. Default: `nil`.
    ///   - trackAnonymousUser: Enables the collection of anonymous user id across sessions. Default: `true`.
    ///   - trackSlowFrames: Enables the collection of slow frames (view hitches). Default: `true`.
    ///   - telemetrySampleRate: The sampling rate for SDK internal telemetry utilized by Datadog. Must be a value between `0` and `100`. Default: `20`.
    ///   - collectAccessibility: Determines whether accessibility data should be collected and included in RUM view events. Default: `false`.
    ///   - featureFlags: Experimental feature flags.
    ///
    /// - Note: On watchOS, automatic view and action tracking is unavailable. Use manual tracking APIs instead:
    ///   - `RUMMonitor.shared().startView(key:name:attributes:)` for view tracking
    ///   - `RUMMonitor.shared().addAction(type:name:attributes:)` for action tracking
    public init(
        applicationID: String,
        sessionSampleRate: SampleRate = .maxSampleRate,
        urlSessionTracking: URLSessionTracking? = nil,
        trackFrustrations: Bool = true,
        trackBackgroundEvents: Bool = false,
        longTaskThreshold: TimeInterval? = 0.1,
        appHangThreshold: TimeInterval? = nil,
        trackWatchdogTerminations: Bool = false,
        vitalsUpdateFrequency: VitalsFrequency? = .average,
        networkSettledResourcePredicate: NetworkSettledResourcePredicate = TimeBasedTNSResourcePredicate(),
        nextViewActionPredicate: NextViewActionPredicate? = TimeBasedINVActionPredicate(),
        viewEventMapper: RUM.ViewEventMapper? = nil,
        resourceEventMapper: RUM.ResourceEventMapper? = nil,
        actionEventMapper: RUM.ActionEventMapper? = nil,
        errorEventMapper: RUM.ErrorEventMapper? = nil,
        longTaskEventMapper: RUM.LongTaskEventMapper? = nil,
        sessionListener: RUM.SessionListener? = nil,
        customEndpoint: URL? = nil,
        trackAnonymousUser: Bool = true,
        trackSlowFrames: Bool = true,
        telemetrySampleRate: SampleRate = 20,
        collectAccessibility: Bool = false,
        featureFlags: FeatureFlags = .defaults
    ) {
        self.applicationID = applicationID
        self.sessionSampleRate = sessionSampleRate
        self.urlSessionTracking = urlSessionTracking
        self.trackFrustrations = trackFrustrations
        self.trackBackgroundEvents = trackBackgroundEvents
        self.longTaskThreshold = longTaskThreshold
        self.appHangThreshold = appHangThreshold
        self.vitalsUpdateFrequency = vitalsUpdateFrequency
        self.networkSettledResourcePredicate = networkSettledResourcePredicate
        self.nextViewActionPredicate = nextViewActionPredicate
        self.viewEventMapper = viewEventMapper
        self.resourceEventMapper = resourceEventMapper
        self.actionEventMapper = actionEventMapper
        self.errorEventMapper = errorEventMapper
        self.longTaskEventMapper = longTaskEventMapper
        self.sessionListener = sessionListener
        self.customEndpoint = customEndpoint
        self.trackAnonymousUser = trackAnonymousUser
        self.trackWatchdogTerminations = trackWatchdogTerminations
        self.trackSlowFrames = trackSlowFrames
        self.telemetrySampleRate = telemetrySampleRate
        self.collectAccessibility = collectAccessibility
        self.timeseries = nil
        self.featureFlags = featureFlags
    }

    // swiftlint:disable function_default_parameter_at_end
    /// Creates RUM configuration.
    /// - Parameters:
    ///   - applicationID: The RUM application identifier.
    ///   - sessionSampleRate: The sampling rate for RUM sessions. Must be a value between `0` and `100`. Default: `100`.
    ///   - urlSessionTracking: The configuration for automatic RUM resources tracking. Default: `nil`.
    ///   - trackFrustrations: Determines whether automatic tracking of user frustrations should be enabled. Default: `true`.
    ///   - trackBackgroundEvents: Determines whether RUM events should be tracked when no view is active. Default: `false`.
    ///   - longTaskThreshold: The threshold for RUM long tasks tracking (in seconds). Default: `0.1`.
    ///   - appHangThreshold: The threshold for App Hangs monitoring (in seconds). Default: `nil`.
    ///   - trackWatchdogTerminations: Determines whether the SDK should track application termination by the watchdog. Default: `false`.
    ///   - vitalsUpdateFrequency: The preferred frequency for collecting RUM vitals. Default: `.average`.
    ///   - networkSettledResourcePredicate: Predicate used to classify resources for the Time-to-Network-Settled (TNS) metric calculation.
    ///     Default: `TimeBasedTNSResourcePredicate()`.
    ///   - nextViewActionPredicate: The predicate used to classify which action in the previous view is considered the "last interaction"
    ///     for the Interaction-to-Next-View (INV) metric. Default: `TimeBasedINVActionPredicate()`.
    ///   - viewEventMapper: Custom mapper for RUM view events. Default: `nil`.
    ///   - resourceEventMapper: Custom mapper for RUM resource events. Default: `nil`.
    ///   - actionEventMapper: Custom mapper for RUM action events. Default: `nil`.
    ///   - errorEventMapper: Custom mapper for RUM error events. Default: `nil`.
    ///   - longTaskEventMapper: Custom mapper for RUM long task events. Default: `nil`.
    ///   - onSessionStart: RUM session start callback receiving a session ID matching emitted RUM event `session.id`.
    ///   - customEndpoint: Custom server url for sending RUM data. Default: `nil`.
    ///   - trackAnonymousUser: Enables the collection of anonymous user id across sessions. Default: `true`.
    ///   - trackSlowFrames: Enables the collection of slow frames (view hitches). Default: `true`.
    ///   - telemetrySampleRate: The sampling rate for SDK internal telemetry utilized by Datadog. Must be a value between `0` and `100`. Default: `20`.
    ///   - collectAccessibility: Determines whether accessibility data should be collected and included in RUM view events. Default: `false`.
    ///   - featureFlags: Experimental feature flags.
    ///
    /// - Note: On watchOS, automatic view and action tracking is unavailable. Use manual tracking APIs instead:
    ///   - `RUMMonitor.shared().startView(key:name:attributes:)` for view tracking
    ///   - `RUMMonitor.shared().addAction(type:name:attributes:)` for action tracking
    // TODO: RUM-20325 Remove in v4.
    @available(*, deprecated, renamed: "init(applicationID:sessionSampleRate:urlSessionTracking:trackFrustrations:trackBackgroundEvents:longTaskThreshold:appHangThreshold:trackWatchdogTerminations:vitalsUpdateFrequency:networkSettledResourcePredicate:nextViewActionPredicate:viewEventMapper:resourceEventMapper:actionEventMapper:errorEventMapper:longTaskEventMapper:sessionListener:customEndpoint:trackAnonymousUser:trackSlowFrames:telemetrySampleRate:collectAccessibility:featureFlags:)", message: "Use init(applicationID:sessionSampleRate:urlSessionTracking:trackFrustrations:trackBackgroundEvents:longTaskThreshold:appHangThreshold:trackWatchdogTerminations:vitalsUpdateFrequency:networkSettledResourcePredicate:nextViewActionPredicate:viewEventMapper:resourceEventMapper:actionEventMapper:errorEventMapper:longTaskEventMapper:sessionListener:customEndpoint:trackAnonymousUser:trackSlowFrames:telemetrySampleRate:collectAccessibility:featureFlags:) instead.")
    public init(
        applicationID: String,
        sessionSampleRate: SampleRate = .maxSampleRate,
        urlSessionTracking: URLSessionTracking? = nil,
        trackFrustrations: Bool = true,
        trackBackgroundEvents: Bool = false,
        longTaskThreshold: TimeInterval? = 0.1,
        appHangThreshold: TimeInterval? = nil,
        trackWatchdogTerminations: Bool = false,
        vitalsUpdateFrequency: VitalsFrequency? = .average,
        networkSettledResourcePredicate: NetworkSettledResourcePredicate = TimeBasedTNSResourcePredicate(),
        nextViewActionPredicate: NextViewActionPredicate? = TimeBasedINVActionPredicate(),
        viewEventMapper: RUM.ViewEventMapper? = nil,
        resourceEventMapper: RUM.ResourceEventMapper? = nil,
        actionEventMapper: RUM.ActionEventMapper? = nil,
        errorEventMapper: RUM.ErrorEventMapper? = nil,
        longTaskEventMapper: RUM.LongTaskEventMapper? = nil,
        onSessionStart: RUM.SessionListener?,
        customEndpoint: URL? = nil,
        trackAnonymousUser: Bool = true,
        trackSlowFrames: Bool = true,
        telemetrySampleRate: SampleRate = 20,
        collectAccessibility: Bool = false,
        featureFlags: FeatureFlags = .defaults
    ) {
        self.init(
            applicationID: applicationID,
            sessionSampleRate: sessionSampleRate,
            urlSessionTracking: urlSessionTracking,
            trackFrustrations: trackFrustrations,
            trackBackgroundEvents: trackBackgroundEvents,
            longTaskThreshold: longTaskThreshold,
            appHangThreshold: appHangThreshold,
            trackWatchdogTerminations: trackWatchdogTerminations,
            vitalsUpdateFrequency: vitalsUpdateFrequency,
            networkSettledResourcePredicate: networkSettledResourcePredicate,
            nextViewActionPredicate: nextViewActionPredicate,
            viewEventMapper: viewEventMapper,
            resourceEventMapper: resourceEventMapper,
            actionEventMapper: actionEventMapper,
            errorEventMapper: errorEventMapper,
            longTaskEventMapper: longTaskEventMapper,
            sessionListener: onSessionStart,
            customEndpoint: customEndpoint,
            trackAnonymousUser: trackAnonymousUser,
            trackSlowFrames: trackSlowFrames,
            telemetrySampleRate: telemetrySampleRate,
            collectAccessibility: collectAccessibility,
            featureFlags: featureFlags
        )
    }
    // swiftlint:enable function_default_parameter_at_end
    #elseif os(macOS)
    /// Creates RUM configuration.
    /// - Parameters:
    ///   - applicationID: The RUM application identifier.
    ///   - sessionSampleRate: The sampling rate for RUM sessions. Must be a value between `0` and `100`. Default: `100`.
    ///   - appKitViewsPredicate: The predicate for automatically tracking `NSViewControllers` in `AppKit` as RUM views. Default: `nil`.
    ///   - macOSActionsPredicate: The predicate for automatically tracking user interactions in `AppKit` as RUM actions. Default: `nil`.
    ///   - swiftUIViewsPredicate: The predicate for automatically tracking `SwiftUI` views as RUM views. Default: `nil`.
    ///   - urlSessionTracking: The configuration for automatic RUM resources tracking. Default: `nil`.
    ///   - trackFrustrations: Determines whether automatic tracking of user frustrations should be enabled. Default: `true`.
    ///   - longTaskThreshold: The threshold for RUM long tasks tracking (in seconds). Default: `0.1`.
    ///   - appHangThreshold: The threshold for App Hangs monitoring (in seconds). Default: `nil`.
    ///   - vitalsUpdateFrequency: The preferred frequency for collecting RUM vitals. Default: `.average`.
    ///   - networkSettledResourcePredicate: Predicate used to classify resources for the Time-to-Network-Settled (TNS) metric calculation.
    ///     Default: `TimeBasedTNSResourcePredicate()`.
    ///   - nextViewActionPredicate: The predicate used to classify which action in the previous view is considered the "last interaction"
    ///     for the Interaction-to-Next-View (INV) metric. Default: `TimeBasedINVActionPredicate()`.
    ///   - viewEventMapper: Custom mapper for RUM view events. Default: `nil`.
    ///   - resourceEventMapper: Custom mapper for RUM resource events. Default: `nil`.
    ///   - actionEventMapper: Custom mapper for RUM action events. Default: `nil`.
    ///   - errorEventMapper: Custom mapper for RUM error events. Default: `nil`.
    ///   - longTaskEventMapper: Custom mapper for RUM long task events. Default: `nil`.
    ///   - sessionListener: RUM session start callback receiving a session ID matching emitted RUM event `session.id`. Default: `nil`.
    ///   - customEndpoint: Custom server url for sending RUM data. Default: `nil`.
    ///   - trackAnonymousUser: Enables the collection of anonymous user id across sessions. Default: `true`.
    ///   - telemetrySampleRate: The sampling rate for SDK internal telemetry utilized by Datadog. Must be a value between `0` and `100`. Default: `20`.
    ///   - collectAccessibility: Determines whether accessibility data should be collected and included in RUM view events. Default: `false`.
    ///   - featureFlags: Experimental feature flags.
    public init(
        applicationID: String,
        sessionSampleRate: SampleRate = .maxSampleRate,
        appKitViewsPredicate: AppKitRUMViewsPredicate? = nil,
        macOSActionsPredicate: MacOSRUMActionsPredicate? = nil,
        swiftUIViewsPredicate: SwiftUIRUMViewsPredicate? = nil,
        urlSessionTracking: URLSessionTracking? = nil,
        trackFrustrations: Bool = true,
        longTaskThreshold: TimeInterval? = 0.1,
        appHangThreshold: TimeInterval? = nil,
        vitalsUpdateFrequency: VitalsFrequency? = .average,
        networkSettledResourcePredicate: NetworkSettledResourcePredicate = TimeBasedTNSResourcePredicate(),
        nextViewActionPredicate: NextViewActionPredicate? = TimeBasedINVActionPredicate(),
        viewEventMapper: RUM.ViewEventMapper? = nil,
        resourceEventMapper: RUM.ResourceEventMapper? = nil,
        actionEventMapper: RUM.ActionEventMapper? = nil,
        errorEventMapper: RUM.ErrorEventMapper? = nil,
        longTaskEventMapper: RUM.LongTaskEventMapper? = nil,
        sessionListener: RUM.SessionListener? = nil,
        customEndpoint: URL? = nil,
        trackAnonymousUser: Bool = true,
        telemetrySampleRate: SampleRate = 20,
        collectAccessibility: Bool = false,
        featureFlags: FeatureFlags = .defaults
    ) {
        self.applicationID = applicationID
        self.sessionSampleRate = sessionSampleRate
        self.appKitViewsPredicate = appKitViewsPredicate
        self.macOSActionsPredicate = macOSActionsPredicate
        self.swiftUIViewsPredicate = swiftUIViewsPredicate
        self.urlSessionTracking = urlSessionTracking
        self.trackFrustrations = trackFrustrations
        self.longTaskThreshold = longTaskThreshold
        self.appHangThreshold = appHangThreshold
        self.vitalsUpdateFrequency = vitalsUpdateFrequency
        self.networkSettledResourcePredicate = networkSettledResourcePredicate
        self.nextViewActionPredicate = nextViewActionPredicate
        self.viewEventMapper = viewEventMapper
        self.resourceEventMapper = resourceEventMapper
        self.actionEventMapper = actionEventMapper
        self.errorEventMapper = errorEventMapper
        self.longTaskEventMapper = longTaskEventMapper
        self.sessionListener = sessionListener
        self.customEndpoint = customEndpoint
        self.trackAnonymousUser = trackAnonymousUser
        self.telemetrySampleRate = telemetrySampleRate
        self.collectAccessibility = collectAccessibility
        self.timeseries = nil
        self.featureFlags = featureFlags
    }

    // swiftlint:disable function_default_parameter_at_end
    /// Creates RUM configuration.
    /// - Parameters:
    ///   - applicationID: The RUM application identifier.
    ///   - sessionSampleRate: The sampling rate for RUM sessions. Must be a value between `0` and `100`. Default: `100`.
    ///   - appKitViewsPredicate: The predicate for automatically tracking `NSViewControllers` in `AppKit` as RUM views. Default: `nil`.
    ///   - macOSActionsPredicate: The predicate for automatically tracking user interactions in `AppKit` as RUM actions. Default: `nil`.
    ///   - swiftUIViewsPredicate: The predicate for automatically tracking `SwiftUI` views as RUM views. Default: `nil`.
    ///   - urlSessionTracking: The configuration for automatic RUM resources tracking. Default: `nil`.
    ///   - trackFrustrations: Determines whether automatic tracking of user frustrations should be enabled. Default: `true`.
    ///   - longTaskThreshold: The threshold for RUM long tasks tracking (in seconds). Default: `0.1`.
    ///   - appHangThreshold: The threshold for App Hangs monitoring (in seconds). Default: `nil`.
    ///   - vitalsUpdateFrequency: The preferred frequency for collecting RUM vitals. Default: `.average`.
    ///   - networkSettledResourcePredicate: Predicate used to classify resources for the Time-to-Network-Settled (TNS) metric calculation.
    ///     Default: `TimeBasedTNSResourcePredicate()`.
    ///   - nextViewActionPredicate: The predicate used to classify which action in the previous view is considered the "last interaction"
    ///     for the Interaction-to-Next-View (INV) metric. Default: `TimeBasedINVActionPredicate()`.
    ///   - viewEventMapper: Custom mapper for RUM view events. Default: `nil`.
    ///   - resourceEventMapper: Custom mapper for RUM resource events. Default: `nil`.
    ///   - actionEventMapper: Custom mapper for RUM action events. Default: `nil`.
    ///   - errorEventMapper: Custom mapper for RUM error events. Default: `nil`.
    ///   - longTaskEventMapper: Custom mapper for RUM long task events. Default: `nil`.
    ///   - onSessionStart: RUM session start callback receiving a session ID matching emitted RUM event `session.id`.
    ///   - customEndpoint: Custom server url for sending RUM data. Default: `nil`.
    ///   - trackAnonymousUser: Enables the collection of anonymous user id across sessions. Default: `true`.
    ///   - telemetrySampleRate: The sampling rate for SDK internal telemetry utilized by Datadog. Must be a value between `0` and `100`. Default: `20`.
    ///   - collectAccessibility: Determines whether accessibility data should be collected and included in RUM view events. Default: `false`.
    ///   - featureFlags: Experimental feature flags.
    // TODO: RUM-20325 Remove in v4.
    @available(*, deprecated, renamed: "init(applicationID:sessionSampleRate:appKitViewsPredicate:macOSActionsPredicate:swiftUIViewsPredicate:urlSessionTracking:trackFrustrations:longTaskThreshold:appHangThreshold:vitalsUpdateFrequency:networkSettledResourcePredicate:nextViewActionPredicate:viewEventMapper:resourceEventMapper:actionEventMapper:errorEventMapper:longTaskEventMapper:sessionListener:customEndpoint:trackAnonymousUser:telemetrySampleRate:collectAccessibility:featureFlags:)", message: "Use init(applicationID:sessionSampleRate:appKitViewsPredicate:macOSActionsPredicate:swiftUIViewsPredicate:urlSessionTracking:trackFrustrations:longTaskThreshold:appHangThreshold:vitalsUpdateFrequency:networkSettledResourcePredicate:nextViewActionPredicate:viewEventMapper:resourceEventMapper:actionEventMapper:errorEventMapper:longTaskEventMapper:sessionListener:customEndpoint:trackAnonymousUser:telemetrySampleRate:collectAccessibility:featureFlags:) instead.")
    public init(
        applicationID: String,
        sessionSampleRate: SampleRate = .maxSampleRate,
        appKitViewsPredicate: AppKitRUMViewsPredicate? = nil,
        macOSActionsPredicate: MacOSRUMActionsPredicate? = nil,
        swiftUIViewsPredicate: SwiftUIRUMViewsPredicate? = nil,
        urlSessionTracking: URLSessionTracking? = nil,
        trackFrustrations: Bool = true,
        longTaskThreshold: TimeInterval? = 0.1,
        appHangThreshold: TimeInterval? = nil,
        vitalsUpdateFrequency: VitalsFrequency? = .average,
        networkSettledResourcePredicate: NetworkSettledResourcePredicate = TimeBasedTNSResourcePredicate(),
        nextViewActionPredicate: NextViewActionPredicate? = TimeBasedINVActionPredicate(),
        viewEventMapper: RUM.ViewEventMapper? = nil,
        resourceEventMapper: RUM.ResourceEventMapper? = nil,
        actionEventMapper: RUM.ActionEventMapper? = nil,
        errorEventMapper: RUM.ErrorEventMapper? = nil,
        longTaskEventMapper: RUM.LongTaskEventMapper? = nil,
        onSessionStart: RUM.SessionListener?,
        customEndpoint: URL? = nil,
        trackAnonymousUser: Bool = true,
        telemetrySampleRate: SampleRate = 20,
        collectAccessibility: Bool = false,
        featureFlags: FeatureFlags = .defaults
    ) {
        self.init(
            applicationID: applicationID,
            sessionSampleRate: sessionSampleRate,
            appKitViewsPredicate: appKitViewsPredicate,
            macOSActionsPredicate: macOSActionsPredicate,
            swiftUIViewsPredicate: swiftUIViewsPredicate,
            urlSessionTracking: urlSessionTracking,
            trackFrustrations: trackFrustrations,
            longTaskThreshold: longTaskThreshold,
            appHangThreshold: appHangThreshold,
            vitalsUpdateFrequency: vitalsUpdateFrequency,
            networkSettledResourcePredicate: networkSettledResourcePredicate,
            nextViewActionPredicate: nextViewActionPredicate,
            viewEventMapper: viewEventMapper,
            resourceEventMapper: resourceEventMapper,
            actionEventMapper: actionEventMapper,
            errorEventMapper: errorEventMapper,
            longTaskEventMapper: longTaskEventMapper,
            sessionListener: onSessionStart,
            customEndpoint: customEndpoint,
            trackAnonymousUser: trackAnonymousUser,
            telemetrySampleRate: telemetrySampleRate,
            collectAccessibility: collectAccessibility,
            featureFlags: featureFlags
        )
    }
    // swiftlint:enable function_default_parameter_at_end
    #else // iOS, everything else
    /// Creates RUM configuration.
    /// - Parameters:
    ///   - applicationID: The RUM application identifier.
    ///   - sessionSampleRate: The sampling rate for RUM sessions. Must be a value between `0` and `100`. Default: `100`.
    ///   - uiKitViewsPredicate: The predicate for automatically tracking `UIViewControllers` in `UIKit` as RUM views. Default: `nil`.
    ///   - uiKitActionsPredicate: The UIKit predicate for automatically tracking `UITouch` events as RUM actions. Default: `nil`.
    ///   - swiftUIViewsPredicate: The predicate for automatically tracking `UIViewControllers` in `SwiftUI` as RUM views. Default: `nil`.
    ///   - swiftUIActionsPredicate: The SwiftUI predicate for automatically tracking `UITouch` events as RUM actions. Default: `nil`.
    ///   - urlSessionTracking: The configuration for automatic RUM resources tracking. Default: `nil`.
    ///   - trackFrustrations: Determines whether automatic tracking of user frustrations should be enabled. Default: `true`.
    ///   - trackBackgroundEvents: Determines whether RUM events should be tracked when no view is active. Default: `false`.
    ///   - longTaskThreshold: The threshold for RUM long tasks tracking (in seconds). Default: `0.1`.
    ///   - appHangThreshold: The threshold for App Hangs monitoring (in seconds). Default: `nil`.
    ///   - trackWatchdogTerminations: Determines whether the SDK should track application termination by the watchdog. Default: `false`.
    ///   - vitalsUpdateFrequency: The preferred frequency for collecting RUM vitals. Default: `.average`.
    ///   - networkSettledResourcePredicate: Predicate used to classify resources for the Time-to-Network-Settled (TNS) metric calculation.
    ///     Default: `TimeBasedTNSResourcePredicate()`.
    ///   - nextViewActionPredicate: The predicate used to classify which action in the previous view is considered the "last interaction"
    ///     for the Interaction-to-Next-View (INV) metric. Default: `TimeBasedINVActionPredicate()`.
    ///   - viewEventMapper: Custom mapper for RUM view events. Default: `nil`.
    ///   - resourceEventMapper: Custom mapper for RUM resource events. Default: `nil`.
    ///   - actionEventMapper: Custom mapper for RUM action events. Default: `nil`.
    ///   - errorEventMapper: Custom mapper for RUM error events. Default: `nil`.
    ///   - longTaskEventMapper: Custom mapper for RUM long task events. Default: `nil`.
    ///   - sessionListener: RUM session start callback receiving a session ID matching emitted RUM event `session.id`. Default: `nil`.
    ///   - customEndpoint: Custom server url for sending RUM data. Default: `nil`.
    ///   - trackAnonymousUser: Enables the collection of anonymous user id across sessions. Default: `true`.
    ///   - trackMemoryWarnings: Enables the collection of memory warnings. Default: `true`.
    ///   - trackSlowFrames: Enables the collection of slow frames (view hitches). Default: `true`.
    ///   - telemetrySampleRate: The sampling rate for SDK internal telemetry utilized by Datadog. Must be a value between `0` and `100`. Default: `20`.
    ///   - collectAccessibility: Determines whether accessibility data should be collected and included in RUM view events. Default: `false`.
    ///   - featureFlags: Experimental feature flags.
    public init(
        applicationID: String,
        sessionSampleRate: SampleRate = .maxSampleRate,
        uiKitViewsPredicate: UIKitRUMViewsPredicate? = nil,
        uiKitActionsPredicate: UIKitRUMActionsPredicate? = nil,
        swiftUIViewsPredicate: SwiftUIRUMViewsPredicate? = nil,
        swiftUIActionsPredicate: SwiftUIRUMActionsPredicate? = nil,
        urlSessionTracking: URLSessionTracking? = nil,
        trackFrustrations: Bool = true,
        trackBackgroundEvents: Bool = false,
        longTaskThreshold: TimeInterval? = 0.1,
        appHangThreshold: TimeInterval? = nil,
        trackWatchdogTerminations: Bool = false,
        vitalsUpdateFrequency: VitalsFrequency? = .average,
        networkSettledResourcePredicate: NetworkSettledResourcePredicate = TimeBasedTNSResourcePredicate(),
        nextViewActionPredicate: NextViewActionPredicate? = TimeBasedINVActionPredicate(),
        viewEventMapper: RUM.ViewEventMapper? = nil,
        resourceEventMapper: RUM.ResourceEventMapper? = nil,
        actionEventMapper: RUM.ActionEventMapper? = nil,
        errorEventMapper: RUM.ErrorEventMapper? = nil,
        longTaskEventMapper: RUM.LongTaskEventMapper? = nil,
        sessionListener: RUM.SessionListener? = nil,
        customEndpoint: URL? = nil,
        trackAnonymousUser: Bool = true,
        trackMemoryWarnings: Bool = true,
        trackSlowFrames: Bool = true,
        telemetrySampleRate: SampleRate = 20,
        collectAccessibility: Bool = false,
        featureFlags: FeatureFlags = .defaults
    ) {
        self.applicationID = applicationID
        self.sessionSampleRate = sessionSampleRate
        self.uiKitViewsPredicate = uiKitViewsPredicate
        self.uiKitActionsPredicate = uiKitActionsPredicate
        self.swiftUIViewsPredicate = swiftUIViewsPredicate
        self.swiftUIActionsPredicate = swiftUIActionsPredicate
        self.urlSessionTracking = urlSessionTracking
        self.trackFrustrations = trackFrustrations
        self.trackBackgroundEvents = trackBackgroundEvents
        self.longTaskThreshold = longTaskThreshold
        self.appHangThreshold = appHangThreshold
        self.vitalsUpdateFrequency = vitalsUpdateFrequency
        self.networkSettledResourcePredicate = networkSettledResourcePredicate
        self.nextViewActionPredicate = nextViewActionPredicate
        self.viewEventMapper = viewEventMapper
        self.resourceEventMapper = resourceEventMapper
        self.actionEventMapper = actionEventMapper
        self.errorEventMapper = errorEventMapper
        self.longTaskEventMapper = longTaskEventMapper
        self.sessionListener = sessionListener
        self.customEndpoint = customEndpoint
        self.trackAnonymousUser = trackAnonymousUser
        self.trackWatchdogTerminations = trackWatchdogTerminations
        self.trackMemoryWarnings = trackMemoryWarnings
        self.trackSlowFrames = trackSlowFrames
        self.telemetrySampleRate = telemetrySampleRate
        self.collectAccessibility = collectAccessibility
        self.timeseries = nil
        self.featureFlags = featureFlags
    }

    // swiftlint:disable function_default_parameter_at_end
    /// Creates RUM configuration.
    /// - Parameters:
    ///   - applicationID: The RUM application identifier.
    ///   - sessionSampleRate: The sampling rate for RUM sessions. Must be a value between `0` and `100`. Default: `100`.
    ///   - uiKitViewsPredicate: The predicate for automatically tracking `UIViewControllers` in `UIKit` as RUM views. Default: `nil`.
    ///   - uiKitActionsPredicate: The UIKit predicate for automatically tracking `UITouch` events as RUM actions. Default: `nil`.
    ///   - swiftUIViewsPredicate: The predicate for automatically tracking `UIViewControllers` in `SwiftUI` as RUM views. Default: `nil`.
    ///   - swiftUIActionsPredicate: The SwiftUI predicate for automatically tracking `UITouch` events as RUM actions. Default: `nil`.
    ///   - urlSessionTracking: The configuration for automatic RUM resources tracking. Default: `nil`.
    ///   - trackFrustrations: Determines whether automatic tracking of user frustrations should be enabled. Default: `true`.
    ///   - trackBackgroundEvents: Determines whether RUM events should be tracked when no view is active. Default: `false`.
    ///   - longTaskThreshold: The threshold for RUM long tasks tracking (in seconds). Default: `0.1`.
    ///   - appHangThreshold: The threshold for App Hangs monitoring (in seconds). Default: `nil`.
    ///   - trackWatchdogTerminations: Determines whether the SDK should track application termination by the watchdog. Default: `false`.
    ///   - vitalsUpdateFrequency: The preferred frequency for collecting RUM vitals. Default: `.average`.
    ///   - networkSettledResourcePredicate: Predicate used to classify resources for the Time-to-Network-Settled (TNS) metric calculation.
    ///     Default: `TimeBasedTNSResourcePredicate()`.
    ///   - nextViewActionPredicate: The predicate used to classify which action in the previous view is considered the "last interaction"
    ///     for the Interaction-to-Next-View (INV) metric. Default: `TimeBasedINVActionPredicate()`.
    ///   - viewEventMapper: Custom mapper for RUM view events. Default: `nil`.
    ///   - resourceEventMapper: Custom mapper for RUM resource events. Default: `nil`.
    ///   - actionEventMapper: Custom mapper for RUM action events. Default: `nil`.
    ///   - errorEventMapper: Custom mapper for RUM error events. Default: `nil`.
    ///   - longTaskEventMapper: Custom mapper for RUM long task events. Default: `nil`.
    ///   - onSessionStart: RUM session start callback receiving a session ID matching emitted RUM event `session.id`.
    ///   - customEndpoint: Custom server url for sending RUM data. Default: `nil`.
    ///   - trackAnonymousUser: Enables the collection of anonymous user id across sessions. Default: `true`.
    ///   - trackMemoryWarnings: Enables the collection of memory warnings. Default: `true`.
    ///   - trackSlowFrames: Enables the collection of slow frames (view hitches). Default: `true`.
    ///   - telemetrySampleRate: The sampling rate for SDK internal telemetry utilized by Datadog. Must be a value between `0` and `100`. Default: `20`.
    ///   - collectAccessibility: Determines whether accessibility data should be collected and included in RUM view events. Default: `false`.
    ///   - featureFlags: Experimental feature flags.
    // TODO: RUM-20325 Remove in v4.
    @available(*, deprecated, renamed: "init(applicationID:sessionSampleRate:uiKitViewsPredicate:uiKitActionsPredicate:swiftUIViewsPredicate:swiftUIActionsPredicate:urlSessionTracking:trackFrustrations:trackBackgroundEvents:longTaskThreshold:appHangThreshold:trackWatchdogTerminations:vitalsUpdateFrequency:networkSettledResourcePredicate:nextViewActionPredicate:viewEventMapper:resourceEventMapper:actionEventMapper:errorEventMapper:longTaskEventMapper:sessionListener:customEndpoint:trackAnonymousUser:trackMemoryWarnings:trackSlowFrames:telemetrySampleRate:collectAccessibility:featureFlags:)", message: "Use init(applicationID:sessionSampleRate:uiKitViewsPredicate:uiKitActionsPredicate:swiftUIViewsPredicate:swiftUIActionsPredicate:urlSessionTracking:trackFrustrations:trackBackgroundEvents:longTaskThreshold:appHangThreshold:trackWatchdogTerminations:vitalsUpdateFrequency:networkSettledResourcePredicate:nextViewActionPredicate:viewEventMapper:resourceEventMapper:actionEventMapper:errorEventMapper:longTaskEventMapper:sessionListener:customEndpoint:trackAnonymousUser:trackMemoryWarnings:trackSlowFrames:telemetrySampleRate:collectAccessibility:featureFlags:) instead.")
    public init(
        applicationID: String,
        sessionSampleRate: SampleRate = .maxSampleRate,
        uiKitViewsPredicate: UIKitRUMViewsPredicate? = nil,
        uiKitActionsPredicate: UIKitRUMActionsPredicate? = nil,
        swiftUIViewsPredicate: SwiftUIRUMViewsPredicate? = nil,
        swiftUIActionsPredicate: SwiftUIRUMActionsPredicate? = nil,
        urlSessionTracking: URLSessionTracking? = nil,
        trackFrustrations: Bool = true,
        trackBackgroundEvents: Bool = false,
        longTaskThreshold: TimeInterval? = 0.1,
        appHangThreshold: TimeInterval? = nil,
        trackWatchdogTerminations: Bool = false,
        vitalsUpdateFrequency: VitalsFrequency? = .average,
        networkSettledResourcePredicate: NetworkSettledResourcePredicate = TimeBasedTNSResourcePredicate(),
        nextViewActionPredicate: NextViewActionPredicate? = TimeBasedINVActionPredicate(),
        viewEventMapper: RUM.ViewEventMapper? = nil,
        resourceEventMapper: RUM.ResourceEventMapper? = nil,
        actionEventMapper: RUM.ActionEventMapper? = nil,
        errorEventMapper: RUM.ErrorEventMapper? = nil,
        longTaskEventMapper: RUM.LongTaskEventMapper? = nil,
        onSessionStart: RUM.SessionListener?,
        customEndpoint: URL? = nil,
        trackAnonymousUser: Bool = true,
        trackMemoryWarnings: Bool = true,
        trackSlowFrames: Bool = true,
        telemetrySampleRate: SampleRate = 20,
        collectAccessibility: Bool = false,
        featureFlags: FeatureFlags = .defaults
    ) {
        self.init(
            applicationID: applicationID,
            sessionSampleRate: sessionSampleRate,
            uiKitViewsPredicate: uiKitViewsPredicate,
            uiKitActionsPredicate: uiKitActionsPredicate,
            swiftUIViewsPredicate: swiftUIViewsPredicate,
            swiftUIActionsPredicate: swiftUIActionsPredicate,
            urlSessionTracking: urlSessionTracking,
            trackFrustrations: trackFrustrations,
            trackBackgroundEvents: trackBackgroundEvents,
            longTaskThreshold: longTaskThreshold,
            appHangThreshold: appHangThreshold,
            trackWatchdogTerminations: trackWatchdogTerminations,
            vitalsUpdateFrequency: vitalsUpdateFrequency,
            networkSettledResourcePredicate: networkSettledResourcePredicate,
            nextViewActionPredicate: nextViewActionPredicate,
            viewEventMapper: viewEventMapper,
            resourceEventMapper: resourceEventMapper,
            actionEventMapper: actionEventMapper,
            errorEventMapper: errorEventMapper,
            longTaskEventMapper: longTaskEventMapper,
            sessionListener: onSessionStart,
            customEndpoint: customEndpoint,
            trackAnonymousUser: trackAnonymousUser,
            trackMemoryWarnings: trackMemoryWarnings,
            trackSlowFrames: trackSlowFrames,
            telemetrySampleRate: telemetrySampleRate,
            collectAccessibility: collectAccessibility,
            featureFlags: featureFlags
        )
    }
    // swiftlint:enable function_default_parameter_at_end
    #endif
}

extension RUM.Configuration: InternalExtended {}
extension InternalExtension where ExtendedType == RUM.Configuration {
    /// The sampling rate for configuration telemetry events. When set, it overwrites the value
    /// of `configurationTelemetrySampleRate` in `RUM.Configuration`.
    ///
    /// It is used to enable or disable telemetry events on internal plugins (e.g. flutter's `DatadogRumPlugin`) and when running test scenarios.
    /// Expects value between `0.0` and `100.0`.
    public var configurationTelemetrySampleRate: Float {
        get { type.configurationTelemetrySampleRate }
        set { type.configurationTelemetrySampleRate = newValue }
    }

    /// When `true`, the SDK does not detect the app's first frame to compute Time to Initial Display (TTID).
    /// A cross-platform SDK must report it with `RUMMonitor._internal.reportAppDisplayInitialized(at:)` instead.
    ///
    /// It is used by cross-platform SDKs whose first native frame is not the first frame of the app's UI.
    public var reportsAppDisplayInitializedManually: Bool {
        get { type.reportsAppDisplayInitializedManually }
        set { type.reportsAppDisplayInitializedManually = newValue }
    }
}

extension RUM.Configuration {
    public typealias FeatureFlags = [FeatureFlag: Bool]

    /// Feature Flag available in RUM
    public enum FeatureFlag: String {
        case none
        /// When `false`, disables automatic scroll and swipe action tracking
        /// performed by the SDK via `UIScrollView.delegate` swizzling.
        /// Defaults to `true`. Has no effect if `uiKitActionsPredicate` is `nil`.
        ///
        /// Note: in addition to suppressing `action.type = scroll/swipe` events, it also means these
        /// gestures will no longer count as candidate "last interactions" for INV
        /// (Interaction-to-Next-View) attribution.
        case trackScrollAndSwipeActions
        /// When `true`, changes how view updates are reported: after the first full `RUMViewEvent`
        /// for a view, subsequent updates are sent as `RUMViewUpdateEvent` deltas containing only the
        /// fields that changed, instead of resending the full event. A full event is still sent every
        /// 10th update so the view state can be reconstructed even if some deltas are lost in transit.
        /// Defaults to `true`.
        case viewUpdates
    }
}

extension RUM.Configuration.FeatureFlags {
    /// The defaults Feature Flags applied to RUM Configuration
    public static var defaults: Self {
        [
            .trackScrollAndSwipeActions: true,
            .viewUpdates: true
        ]
    }

    /// All flags with their resolved values, as `rum.<flag>:<value>` strings reported in configuration telemetry.
    ///
    /// Flags come from `.defaults` and from what the customer set, so **every new flag must have an entry in `.defaults`**.
    internal var telemetryValues: [String] {
        Self.defaults
            .merging(self) { _, custom in custom }
            .map { "rum.\($0.key.rawValue):\($0.value)" }
            .sorted()
    }

    /// Accesses the feature flag value.
    ///
    /// Falls back to the flag's entry in `.defaults` when not explicitly set, or `false` if it has no default.
    public subscript(flag: Key) -> Bool {
        self[flag] ?? Self.defaults[flag, default: false]
    }
}
