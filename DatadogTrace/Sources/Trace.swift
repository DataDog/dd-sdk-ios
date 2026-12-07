/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
@_spi(Internal)
@preconcurrency import DatadogInternal

/// An entry point to Datadog Trace feature.
public enum Trace {
    /// Enables Datadog Trace feature.
    ///
    /// After Trace is enabled, use `Tracer.shared(in:)` to collect spans.
    ///
    /// - Parameters:
    ///   - configuration: Configuration of the feature.
    ///   - core: The instance of Datadog SDK to enable Trace in (global instance by default).
    public static func enable(
        with configuration: Trace.Configuration = .init(), in core: DatadogCoreProtocol = CoreRegistry.default
    ) {
        do {
            // To ensure the correct registration order between Core and Features,
            // the entire initialization flow is synchronized on the main thread.
            try runOnMainThreadSync {
                try enableOrThrow(with: configuration, in: core)
            }
        } catch let error {
            consolePrint("\(error)", .error)
        }
    }

    internal static func enableOrThrow(
        with configuration: Trace.Configuration, in core: DatadogCoreProtocol
    ) throws {
        guard !(core is NOPDatadogCore) else {
            throw ProgrammerError(
                description: "Datadog SDK must be initialized before calling `Trace.enable(with:)`."
            )
        }

        // The remote `trace` namespace configures distributed tracing in the `URLSession` instrumentation shared
        // with RUM, when the SDK is initialized. It doesn't apply to the spans created with the tracer.
        var configuration = configuration
        configuration.applyDeprecatedFeatureFlags()

        // Register Client-Side Stats feature first if enabled, so the Trace feature (which stamps
        // `meta._dd.compute_stats=0` on every span) is only registered once the stats pipeline is
        // known to be installed. If stats registration fails, we return before any span is stamped,
        // which prevents suppressing the backend's own stats while no client stats are uploaded.
        var stats: ClientStatsFeature?
        if configuration.statsComputationEnabled {
            let statsFeature = ClientStatsFeature(core: core, configuration: configuration, dateProvider: configuration.dateProvider)
            try core.register(feature: statsFeature)
            stats = statsFeature
        }

        let onSpanFinished: (@Sendable (SpanSnapshot) -> Void)?
        if let stats {
            onSpanFinished = { [weak stats] snapshot in
                stats?.record(snapshot)
            }
        } else {
            onSpanFinished = nil
        }

        // Register Trace feature:
        let trace = TraceFeature(
            in: core,
            configuration: configuration,
            onSpanFinished: onSpanFinished
        )
        try core.register(feature: trace)

        // If `URLSession` tracking is configured, register `URLSessionHandler` to enable distributed tracing:
        // Distributed tracing is configured in the `URLSession` instrumentation shared with RUM:
        if let urlSessionTracking = configuration.urlSessionTracking {
            if let firstPartyHostsTracing = core.urlSessionInstrumentation.firstPartyHostsTracing {
                let urlSessionHandler = TracingURLSessionHandler(
                    tracer: trace.tracer,
                    contextReceiver: trace.contextReceiver,
                    samplingRate: configuration.debugSDK ? 100 : firstPartyHostsTracing.sampleRate,
                    traceContextInjection: firstPartyHostsTracing.traceControlInjection,
                    telemetry: core.telemetry,
                    redactedStatusCodes: urlSessionTracking.redactedStatusCodes,
                    sessionSampler: core.sessionSampler,
                    spanCustomization: urlSessionTracking.spanCustomization
                )

                try core.register(urlSessionHandler: urlSessionHandler)

                // Enable automatic network tracking. Accurate timing from `URLSessionTaskMetrics` is collected when
                // `URLSessionInstrumentation.trackDetailedTimings` is enabled.
                try URLSessionInstrumentation.enableOrThrow(in: core)
            } else {
                DD.logger.warn(
                    """
                    Trace `urlSessionTracking` is set, but no first-party hosts are configured: Trace only creates spans for
                    first-party requests. Set `firstPartyHostsTracing` in `Datadog.Configuration.urlSessionInstrumentation`.
                    """
                )
            }
        }

        core.set(context: TraceCoreContext.ActiveSpanProvider { [weak tracer = trace.tracer] in
            tracer?.activeSpan?.context.dd.map {
                ActiveSpanContext(
                    traceID: $0.traceID,
                    activeSpanID: $0.spanID,
                    samplingPriority: $0.samplingDecision.samplingPriority,
                    samplingMechanismType: $0.samplingDecision.decisionMaker,
                    samplingRate: $0.sampleRate
                )
            }
        })
    }
}
