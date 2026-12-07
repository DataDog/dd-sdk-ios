/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// Configuration of `URLSession` instrumentation, shared by every feature that tracks network requests (RUM and Trace).
///
/// It is set once, in `Datadog.Configuration.urlSessionInstrumentation`. Features still turn network tracking on
/// through their own `urlSessionTracking` configuration, which only holds product-specific options.
public struct URLSessionInstrumentation {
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
    /// Tracing headers are injected in first-party requests. Each request carries a single trace context: when RUM
    /// tracks the request, RUM injects it and the RUM backend creates the APM span; otherwise Trace injects it and
    /// creates the span. If your backend is also instrumented with Datadog, you will see the full trace (app → backend).
    ///
    /// Default: `nil` - which means distributed tracing is not enabled by default.
    public var firstPartyHostsTracing: FirstPartyHostsTracing?

    /// Determines if detailed timings are collected for network requests.
    ///
    /// When enabled, the SDK attaches its own task delegate (`URLSessionTask.delegate`) to each request before it
    /// starts, to collect `URLSessionTaskMetrics`. This provides:
    /// - a breakdown of RUM resource durations (DNS, connection, SSL, first byte, download);
    /// - exact start and end times on APM spans;
    /// - response bodies of delegate-based requests, for the RUM resource attributes provider and GraphQL errors.
    ///
    /// The SDK's task delegate forwards every callback to the delegate that would otherwise receive it (an existing
    /// task delegate or the session delegate), so no delegate needs to be registered. Note that code reading
    /// `task.delegate` after the task resumes sees the SDK's delegate. Background sessions are not tracked.
    ///
    /// Default: `false`.
    public var trackDetailedTimings: Bool

    /// Creates `URLSession` instrumentation configuration.
    ///
    /// - Parameters:
    ///   - firstPartyHostsTracing: Distributed tracing configuration for particular first-party hosts. Default: `nil`.
    ///   - trackDetailedTimings: Determines if detailed timings are collected for network requests. Default: `false`.
    public init(
        firstPartyHostsTracing: FirstPartyHostsTracing? = nil,
        trackDetailedTimings: Bool = false
    ) {
        self.firstPartyHostsTracing = firstPartyHostsTracing
        self.trackDetailedTimings = trackDetailedTimings
    }
}

extension URLSessionInstrumentation {
    /// Defines configuration for first-party hosts in distributed tracing.
    public enum FirstPartyHostsTracing {
        /// Trace the specified hosts using Datadog and W3C `tracecontext` tracing headers.
        ///
        /// Wildcard patterns using `*` are supported (e.g. `"*.example.com"`).
        ///
        /// - Parameters:
        ///   - hosts: The set of hosts to inject tracing headers. Note: Hosts must not include the "http(s)://" prefix.
        ///   - sampleRate: The sampling rate for tracing network requests. When RUM is enabled, it applies to the sampled
        ///     RUM sessions. It is ignored if Trace is enabled and there is an active sampled span. Must be a value between
        ///     `0.0` and `100.0`. Default: `100`.
        ///   - traceControlInjection: The strategy for injecting trace context into requests. Default: `.sampled`.
        case trace(
            hosts: Set<String>,
            sampleRate: SampleRate = .maxSampleRate,
            traceControlInjection: TraceContextInjection = .sampled
        )

        /// Trace given hosts with using custom tracing headers.
        ///
        /// Wildcard patterns using `*` are supported (e.g. `"*.example.com"`).
        ///
        /// - Parameters:
        ///   - hostsWithHeaders: Dictionary of hosts and tracing header types to use. Note: Hosts must not include
        ///     "http(s)://" prefix.
        ///   - sampleRate: The sampling rate for tracing network requests. When RUM is enabled, it applies to the sampled
        ///     RUM sessions. It is ignored if Trace is enabled and there is an active sampled span. Must be a value between
        ///     `0.0` and `100.0`. Default: `100`.
        ///   - traceControlInjection: The strategy for injecting trace context into requests. Default: `.sampled`.
        case traceWithHeaders(
            hostsWithHeaders: [String: Set<TracingHeaderType>],
            sampleRate: SampleRate = .maxSampleRate,
            traceControlInjection: TraceContextInjection = .sampled
        )
    }
}

@_spi(Internal)
extension URLSessionInstrumentation.FirstPartyHostsTracing {
    /// The first-party hosts and their tracing header types.
    public var firstPartyHosts: FirstPartyHosts {
        switch self {
        case let .trace(hosts, _, _):
            return FirstPartyHosts(hosts)
        case let .traceWithHeaders(hostsWithHeaders, _, _):
            return FirstPartyHosts(hostsWithHeaders)
        }
    }

    /// The sampling rate for tracing network requests.
    public var sampleRate: SampleRate {
        switch self {
        case let .trace(_, sampleRate, _), let .traceWithHeaders(_, sampleRate, _):
            return sampleRate
        }
    }

    /// The strategy for injecting trace context into requests.
    public var traceControlInjection: TraceContextInjection {
        switch self {
        case let .trace(_, _, injection), let .traceWithHeaders(_, _, injection):
            return injection
        }
    }
}

@_spi(Internal)
extension URLSessionInstrumentation {
    /// Starts intercepting `URLSession` tasks in the given core.
    ///
    /// Features call this after registering their `DatadogURLSessionHandler`. Calling it more than once has no effect.
    ///
    /// - Parameter core: The instance of Datadog SDK to start the instrumentation in.
    public static func enableOrThrow(in core: DatadogCoreProtocol) throws {
        guard let feature = core.get(feature: NetworkInstrumentationFeature.self) else {
            throw ProgrammerError(description: "URLSession tracking must be enabled before enabling URLSessionInstrumentation using either RUM or Trace feature.")
        }

        try feature.bind()
    }

    /// Resolves the configuration to use, merging the remote `trace` namespace on top of the in-code configuration.
    ///
    /// The remote first-party hosts tracing is merged field by field: the host list drives whether tracing exists (a
    /// non-empty list configures or replaces it, an explicit empty list clears it), while the remote sample rate and
    /// injection strategy each replace the in-code value only when present. When `tracedHosts` is omitted, a present
    /// sample rate or injection strategy updates the in-code tracing, if any.
    ///
    /// Each entry in `tracedHosts` carries its own `propagatorTypes`, mapped directly onto the host's header types. An
    /// empty list yields no header types for that host, which makes it a third-party host.
    ///
    /// - Parameters:
    ///   - configuration: The in-code configuration, or `nil` if none was set.
    ///   - trace: The remote `trace` namespace, or `nil` when no remote configuration is available.
    /// - Returns: The configuration to use, or `nil` when neither the in-code nor the remote configuration sets it.
    internal static func resolve(_ configuration: URLSessionInstrumentation?, applying trace: RemoteConfiguration.Trace?) -> URLSessionInstrumentation? {
        guard let trace else {
            return configuration
        }

        var resolved = configuration ?? URLSessionInstrumentation()
        resolved.firstPartyHostsTracing = resolved.firstPartyHostsTracing.overriding(with: trace)

        if configuration == nil && resolved.firstPartyHostsTracing == nil {
            return nil // nothing to configure
        }
        return resolved
    }
}

private extension Optional where Wrapped == URLSessionInstrumentation.FirstPartyHostsTracing {
    /// Returns the first-party hosts tracing resulting from merging the remote `trace` namespace on top of this one.
    func overriding(with trace: RemoteConfiguration.Trace) -> Self {
        let sampleRate = trace.sampleRate.map { SampleRate($0) }
        let traceControlInjection = trace.traceContextInjection.map { TraceContextInjection($0) }

        guard let tracedHosts = trace.tracedHosts else {
            // No hosts in the remote config: keep whatever tracing exists, refreshing only its
            // sample rate / injection strategy when the remote provides them.
            return self?.overriding(sampleRate: sampleRate, traceControlInjection: traceControlInjection)
        }

        if tracedHosts.isEmpty {
            // Explicit empty list: clear tracing.
            return nil
        }

        // Non-empty list: configure (or replace) tracing for these hosts.
        return .traceWithHeaders(
            hostsWithHeaders: tracedHosts.reduce(into: [:]) {
                $0[$1.host] = Set($1.propagatorTypes.map { TracingHeaderType($0) })
            },
            sampleRate: sampleRate ?? self?.sampleRate ?? .maxSampleRate,
            traceControlInjection: traceControlInjection ?? self?.traceControlInjection ?? .sampled
        )
    }
}

private extension URLSessionInstrumentation.FirstPartyHostsTracing {
    /// Returns a copy overriding the sample rate and/or injection strategy while preserving the hosts and their
    /// header types. A `nil` argument keeps the current value.
    func overriding(sampleRate: SampleRate?, traceControlInjection: TraceContextInjection?) -> Self {
        switch self {
        case let .trace(hosts, currentSampleRate, currentInjection):
            return .trace(
                hosts: hosts,
                sampleRate: sampleRate ?? currentSampleRate,
                traceControlInjection: traceControlInjection ?? currentInjection
            )
        case let .traceWithHeaders(hostsWithHeaders, currentSampleRate, currentInjection):
            return .traceWithHeaders(
                hostsWithHeaders: hostsWithHeaders,
                sampleRate: sampleRate ?? currentSampleRate,
                traceControlInjection: traceControlInjection ?? currentInjection
            )
        }
    }
}

private extension TraceContextInjection {
    /// Maps a remote trace context injection strategy onto the in-code `TraceContextInjection`.
    init(_ remote: RemoteConfiguration.Trace.TraceContextInjection) {
        switch remote {
        case .all: self = .all
        case .sampled: self = .sampled
        }
    }
}

private extension TracingHeaderType {
    /// Maps a remote propagator type onto the in-code `TracingHeaderType`.
    init(_ remote: RemoteConfiguration.Trace.TracedHosts.PropagatorTypes) {
        switch remote {
        case .datadog: self = .datadog
        case .b3: self = .b3
        case .b3multi: self = .b3multi
        case .tracecontext: self = .tracecontext
        }
    }
}
