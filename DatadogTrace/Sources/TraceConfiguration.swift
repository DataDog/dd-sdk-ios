/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

// Export `URLSessionInstrumentation` elements to be available with `import DatadogTrace`:
// swiftlint:disable duplicate_imports
@_exported import struct DatadogInternal.URLSessionInstrumentation

@_exported import class DatadogInternal.HTTPHeadersWriter
@_exported import class DatadogInternal.B3HTTPHeadersWriter
@_exported import class DatadogInternal.W3CHTTPHeadersWriter
@_exported import enum DatadogInternal.TraceContextInjection
@_exported import enum DatadogInternal.TracingHeaderType
// swiftlint:enable duplicate_imports

extension Trace {
    /// Trace feature configuration.
    public struct Configuration: SampledTelemetry, Sendable {
        public typealias EventMapper = @Sendable (SpanEvent) -> SpanEvent

        /// A callback that allows customizing the span created for each intercepted network request.
        ///
        /// This closure receives an ``InterceptedRequest`` (a thread-safe snapshot of the original
        /// request), the ``OTSpan`` created for it, the HTTP response (if any), and an error (if any).
        /// You can use the span's `setTag(key:value:)` or `setOperationName(_:)` methods to add custom
        /// attributes.
        ///
        /// Example — tagging GraphQL requests with the operation name:
        /// ```swift
        /// Trace.Configuration.SpanCustomization { request, span, response, error in
        ///     if let body = request.httpBody,
        ///        let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
        ///        let operationName = json["operationName"] as? String {
        ///         span.setTag(key: "graphql.operation.name", value: operationName)
        ///         span.setOperationName("graphql.\(operationName)")
        ///     }
        /// }
        /// ```
        ///
        /// - Note: Keep the implementation fast and do not make any assumptions on the thread used to run it.
        public typealias SpanCustomization = @Sendable (InterceptedRequest, OTSpan, URLResponse?, Error?) -> Void

        /// The sampling rate for spans created with the default tracer.
        ///
        /// It must be a number between 0.0 and 100.0, where 0 means no spans will be collected.
        ///
        /// Default: `100.0`.
        public var sampleRate: SampleRate

        /// The `service` value for spans.
        ///
        /// If not specified, the SDK default `service` will be used.
        public var service: String?

        /// Global tags associated with each span created with the default tracer.
        public var tags: [String: OTTagValue]?

        /// The configuration for automatic network requests tracing.
        ///
        /// Spans are created for requests to first-party hosts. First-party hosts tracing and detailed timing
        /// breakdowns (DNS, SSL, TTFB, etc.) are configured in `Datadog.Configuration.urlSessionInstrumentation`,
        /// shared with RUM. When RUM tracks a request, the RUM backend creates its span instead.
        ///
        /// Note: Automatic tracking involves swizzling `URLSession` and `URLSessionTask` methods.
        ///
        /// Default: `nil` - which means automatic tracing is not enabled by default.
        public var urlSessionTracking: URLSessionTracking?

        /// Enables the integration of traces with RUM.
        ///
        /// When enabled, all spans will be enriched with the current RUM view information.
        ///
        /// Default: `true`.
        public var bundleWithRumEnabled: Bool

        /// Enriches traces with network connection information.
        ///
        /// This includes reachability status, connection type, mobile carrier name, and more, which will be added to every span and span log.
        ///
        /// Default: `false`
        public var networkInfoEnabled: Bool

        /// Custom mapper for span events.
        ///
        /// It can be used to modify span events before they are sent. The implementation of the mapper should
        /// obtain a mutable copy of `SpanEvent`, modify it, and return it. Keep the implementation fast
        /// and do not make any assumptions on the thread used to run it.
        /// Do not dispatch to other queues in it: dispatching synchronously to the main queue, for example with
        /// `DispatchQueue.main.sync`, may cause a deadlock.
        ///
        /// Default: `nil`.
        public var eventMapper: EventMapper?

        /// Custom server url for sending traces.
        ///
        /// Default: `nil`.
        public var customEndpoint: URL?

        /// Enables client-side APM stats.
        ///
        /// When enabled, the SDK computes trace statistics (hit counts, error rates, latency
        /// distributions) locally over eligible finished spans, including sampled-out ones, and
        /// uploads them to the Datadog stats intake. Eligible spans are top-level and measured spans,
        /// and spans of kind client, server, producer or consumer. This yields accurate RED metrics
        /// regardless of the trace `sampleRate`. To avoid double counting, uploaded spans are stamped
        /// with `_dd.compute_stats=0` so the backend does not recompute stats for the same traffic.
        ///
        /// Default: `false`.
        public var statsComputationEnabled: Bool

        /// Custom server url for sending client-side stats.
        ///
        /// Stats are uploaded to a different intake than spans (`/api/v0.2/stats` vs `/api/v2/spans`),
        /// so a separate override is required. Used mainly for integration tests against mock servers
        /// and for advanced setups with self-hosted collectors.
        ///
        /// Has no effect unless client-side stats are enabled, see `statsComputationEnabled`.
        ///
        /// Default: `nil`.
        public var customStatsEndpoint: URL?

        /// Feature flags to preview experimental features in Trace.
        public var featureFlags: FeatureFlags

        // MARK: - Nested Types

        /// Configuration of automatic network requests tracing.
        public struct URLSessionTracking: Sendable {
            /// Optional callback to customize spans for intercepted network requests.
            ///
            /// - SeeAlso: ``SpanCustomization``
            public var spanCustomization: SpanCustomization?

            /// The default set of HTTP status codes whose `resource.name` span tag is redacted.
            public static let defaultRedactedStatusCodes: Set<Int> = [404]

            /// The set of HTTP status codes whose `resource.name` span tag will be replaced
            /// with the status code string (e.g. `"404"`). An empty set disables all redaction.
            /// Defaults to `defaultRedactedStatusCodes` (`[404]`) for backward compatibility.
            public var redactedStatusCodes: Set<Int>

            /// Configuration for automatic network requests tracing.
            ///
            /// Spans are created for first-party requests only. First-party hosts are configured in
            /// `Datadog.Configuration.urlSessionInstrumentation`, shared with RUM.
            ///
            /// - Parameters:
            ///   - redactedStatusCodes: HTTP status codes whose `resource.name` span tag is replaced with the
            ///     status code string. Defaults to `defaultRedactedStatusCodes` for backward compatibility.
            ///   - spanCustomization: Optional callback to customize spans for intercepted requests.
            public init(
                redactedStatusCodes: Set<Int> = defaultRedactedStatusCodes,
                spanCustomization: SpanCustomization? = nil
            ) {
                self.redactedStatusCodes = redactedStatusCodes
                self.spanCustomization = spanCustomization
            }
        }

        // MARK: - Internal

        internal var traceIDGenerator: TraceIDGenerator = DefaultTraceIDGenerator()
        internal var spanIDGenerator: SpanIDGenerator = DefaultSpanIDGenerator()
        internal var dateProvider: DateProvider = SystemDateProvider()
        internal var debugSDK: Bool = ProcessInfo.processInfo.arguments.contains(LaunchArguments.Debug)

        /// Creates Trace configuration.
        /// - Parameters:
        ///   - sampleRate: The sampling rate for spans created with the default tracer.
        ///   - service: The `service` value for spans.
        ///   - tags: Global tags associated with each span created with the default tracer.
        ///   - urlSessionTracking: The configuration for automatic network requests tracing.
        ///   - bundleWithRumEnabled: Determines if traces should be enriched with RUM information.
        ///   - networkInfoEnabled: Determines if traces should be enriched with network connection information.
        ///   - eventMapper: Custom mapper for span events.
        ///   - customEndpoint: Custom server url for sending traces.
        ///   - statsComputationEnabled: Determines if the SDK computes client-side APM stats.
        ///   - customStatsEndpoint: Custom server url for sending client-side stats.
        ///   - featureFlags: Feature flags to preview experimental features in Trace.
        public init(
            sampleRate: SampleRate = .maxSampleRate,
            service: String? = nil,
            tags: [String: OTTagValue]? = nil,
            urlSessionTracking: URLSessionTracking? = nil,
            bundleWithRumEnabled: Bool = true,
            networkInfoEnabled: Bool = false,
            eventMapper: EventMapper? = nil,
            customEndpoint: URL? = nil,
            statsComputationEnabled: Bool = false,
            customStatsEndpoint: URL? = nil,
            featureFlags: FeatureFlags = .defaults
        ) {
            self.sampleRate = sampleRate
            self.service = service
            self.tags = tags
            self.urlSessionTracking = urlSessionTracking
            self.bundleWithRumEnabled = bundleWithRumEnabled
            self.networkInfoEnabled = networkInfoEnabled
            self.eventMapper = eventMapper
            self.customEndpoint = customEndpoint
            self.statsComputationEnabled = statsComputationEnabled
            self.customStatsEndpoint = customStatsEndpoint
            self.featureFlags = featureFlags
        }
    }
}

extension Trace.Configuration {
    public typealias FeatureFlags = [FeatureFlag: Bool]

    /// Feature flags available in Trace.
    public enum FeatureFlag: String, Sendable {
        /// Client-side APM stats.
        ///
        /// Setting it to `true` enables client-side APM stats, even when `statsComputationEnabled` is `false`.
        @available(*, deprecated, message: "Use Trace.Configuration.statsComputationEnabled instead.")
        case clientSideStats = "client_side_stats"
    }
}

extension Trace.Configuration.FeatureFlags {
    /// The default feature flags applied to the Trace configuration.
    public static var defaults: Self {
        [:]
    }

    /// Accesses the feature flag value.
    ///
    /// Falls back to the flag's entry in `.defaults` when not explicitly set, or `false` if it has no default.
    public subscript(flag: Key) -> Bool {
        self[flag] ?? Self.defaults[flag, default: false]
    }
}

extension Trace.Configuration {
    /// Turns on `statsComputationEnabled` when the deprecated `clientSideStats` feature flag is set.
    ///
    /// The flag is matched by raw value so the SDK does not use the deprecated case itself.
    // TODO: RUM-20506 Remove with the `clientSideStats` feature flag in v4.
    internal mutating func applyDeprecatedFeatureFlags() {
        if featureFlags.contains(where: { $0.key.rawValue == "client_side_stats" && $0.value }) {
            statsComputationEnabled = true
        }
    }
}
