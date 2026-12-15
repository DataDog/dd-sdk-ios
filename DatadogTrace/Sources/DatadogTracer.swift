/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal
import OpenTelemetryApi

internal final class DatadogTracer: OTTracer, OpenTelemetryApi.Tracer {
    /// Trace feature scope.
    let featureScope: FeatureScope

    /// Global tags configured for Trace feature.
    let tags: [String: OTTagValue]
    /// Global tags with dictionary values flattened, computed once as `tags` never change.
    let flattenedTags: [String: OTTagValue]
    /// Integration with Logging.
    let loggingIntegration: TracingWithLoggingIntegration

    let traceIDGenerator: TraceIDGenerator

    let spanIDGenerator: SpanIDGenerator

    /// Date provider for traces.
    let dateProvider: DateProvider

    let activeSpansPool = ActiveSpansPool()

    /// Provides a sampler used by spans created with tracer API.
    ///
    /// Refer to ``TracerSamplerProvider`` documentation for details on why using a dynamic
    /// sampler provider.
    let samplerProvider: TracerSamplerProvider

    /// Creates span events.
    let spanEventBuilder: SpanEventBuilder

    /// Optional callback invoked when any span finishes, regardless of sampling.
    let onSpanFinished: (@Sendable (SpanSnapshot) -> Void)?

    /// The default service shared by this tracer's spans for client-side stats, or `nil` when stats are disabled.
    let defaultServiceForStats: SpanService.DefaultService?
    /// Services of this tracer's unfinished spans for client-side stats, or `nil` when stats are disabled.
    let localSpanServices: LocalSpanServices?

    // MARK: - Initialization

    convenience init(
        core: DatadogCoreProtocol,
        samplingProvider: TracerSamplerProvider,
        tags: [String: OTTagValue],
        traceIDGenerator: TraceIDGenerator,
        spanIDGenerator: SpanIDGenerator,
        dateProvider: DateProvider,
        loggingIntegration: TracingWithLoggingIntegration,
        spanEventBuilder: SpanEventBuilder,
        onSpanFinished: (@Sendable (SpanSnapshot) -> Void)? = nil
    ) {
        self.init(
            featureScope: core.scope(for: TraceFeature.self),
            samplingProvider: samplingProvider,
            tags: tags,
            traceIDGenerator: traceIDGenerator,
            spanIDGenerator: spanIDGenerator,
            dateProvider: dateProvider,
            loggingIntegration: loggingIntegration,
            spanEventBuilder: spanEventBuilder,
            onSpanFinished: onSpanFinished
        )
    }

    init(
        featureScope: FeatureScope,
        samplingProvider: TracerSamplerProvider,
        tags: [String: OTTagValue],
        traceIDGenerator: TraceIDGenerator,
        spanIDGenerator: SpanIDGenerator,
        dateProvider: DateProvider,
        loggingIntegration: TracingWithLoggingIntegration,
        spanEventBuilder: SpanEventBuilder,
        onSpanFinished: (@Sendable (SpanSnapshot) -> Void)? = nil
    ) {
        self.featureScope = featureScope
        self.tags = tags
        self.flattenedTags = tags.flattened
        self.traceIDGenerator = traceIDGenerator
        self.spanIDGenerator = spanIDGenerator
        self.dateProvider = dateProvider
        self.loggingIntegration = loggingIntegration
        self.samplerProvider = samplingProvider
        self.spanEventBuilder = spanEventBuilder
        self.onSpanFinished = onSpanFinished

        if onSpanFinished != nil {
            let defaultService = SpanService.DefaultService(value: spanEventBuilder.service)
            if spanEventBuilder.service == nil {
                featureScope.context { context in
                    defaultService.value = context.service
                }
            }
            self.defaultServiceForStats = defaultService
            self.localSpanServices = LocalSpanServices()
        } else {
            self.defaultServiceForStats = nil
            self.localSpanServices = nil
        }
    }

    // MARK: - Open Tracing interface

    func startSpan(operationName: String, references: [OTReference]? = nil, tags: [String: OTTagValue]? = nil, startTime: Date? = nil) -> OTSpan {
        let parentSpanContext = references?.compactMap { $0.context.dd }.last ?? activeSpan?.context as? DDSpanContext
        return startSpan(
            spanContext: createSpanContext(parentSpanContext: parentSpanContext, using: samplerProvider.sampler),
            operationName: operationName,
            tags: tags,
            startTime: startTime
        )
    }

    func startRootSpan(operationName: String, tags: [String: OTTagValue]? = nil, startTime: Date? = nil, customSampleRate: SampleRate? = nil) -> OTSpan {
        let sampler: Sampling = if let customSampleRate {
            samplerProvider.makeSamplerFor(samplingRate: customSampleRate)
        } else {
            samplerProvider.sampler
        }

        return startSpan(
            spanContext: createSpanContext(parentSpanContext: nil, using: sampler),
            operationName: operationName,
            tags: tags,
            startTime: startTime
        )
    }

    func inject(spanContext: OTSpanContext, writer: OTFormatWriter) {
        writer.inject(spanContext: spanContext)
    }

    func extract(reader: OTFormatReader) -> OTSpanContext? {
        // TODO: RUMM-385 - make `HTTPHeadersReader` available in public API
        guard let context = reader.extract() as? DDSpanContext else {
            return nil
        }

        return DDSpanContext(
            traceID: context.traceID,
            spanID: context.spanID,
            parentSpanID: context.parentSpanID,
            baggageItems: context.baggageItems,
            sampleRate: samplerProvider.sampler.samplingRate,
            samplingDecision: context.samplingDecision,
            isRemote: context.isRemote
        )
    }

    var activeSpan: OTSpan? {
        return activeSpansPool.getActiveSpan()
    }

    // MARK: - Internal

    internal func createSpanContext(parentSpanContext: DDSpanContext?, using sampler: Sampling) -> DDSpanContext {
        DDSpanContext(
            traceID: parentSpanContext?.traceID ?? traceIDGenerator.generate(),
            spanID: spanIDGenerator.generate(),
            parentSpanID: parentSpanContext?.spanID,
            baggageItems: BaggageItems(parent: parentSpanContext?.baggageItems),
            sampleRate: parentSpanContext?.sampleRate ?? sampler.samplingRate,
            samplingDecision: parentSpanContext?.samplingDecision ?? SamplingDecision(sampling: sampler),
            parentForStats: DDSpanContext.StatsParent(forChildOf: parentSpanContext)
        )
    }

    internal func startSpan(
        spanContext: DDSpanContext,
        operationName: String,
        tags: [String: OTTagValue]? = nil,
        startTime: Date? = nil,
        eventWriter: SpanWriteContext? = nil
    ) -> OTSpan {
        // Flatten global and span tags separately, so span tags win over global ones also after flattening.
        // Global tags replaced by a span tag with the same top-level key are dropped first.
        var combinedTags = flattenedTags
        if let userTags = tags, !userTags.isEmpty {
            combinedTags = self.tags
                .filter { userTags[$0.key] == nil }
                .flattened
                .merging(userTags.flattened) { _, user in user }
        }

        // Initialize `LazySpanWriteContext` here in `startSpan()` so it captures the `DatadogContext` valid
        // for this moment of time. Added in RUM-699 to ensure spans are correctly linked with RUM information
        // available on the caller thread.
        let writer = eventWriter ?? LazySpanWriteContext(featureScope: featureScope)
        let span = DDSpan(
            tracer: self,
            context: spanContext,
            operationName: operationName,
            startTime: startTime ?? dateProvider.now,
            tags: combinedTags,
            eventBuilder: spanEventBuilder,
            eventWriter: writer
        )
        return span
    }

    internal func addSpan(span: DDSpan, activityReference: ActivityReference) {
        activeSpansPool.addSpan(span: span, activityReference: activityReference)
        updateCoreAttributes()
    }

    internal func removeSpan(span: DDSpan) {
        activeSpansPool.removeSpan(span: span)
        updateCoreAttributes()
    }

    private func updateCoreAttributes() {
        let context = activeSpan?.context as? DDSpanContext

        featureScope.set(
            context: context.map {
                TraceCoreContext.Span(
                    traceID: String($0.traceID, representation: .hexadecimal),
                    spanID: String($0.spanID, representation: .decimal)
                )
            }
        )
    }

    // MARK: - OpenTelemetry

    func spanBuilder(spanName: String) -> OpenTelemetryApi.SpanBuilder {
        OTelSpanBuilder(
            active: false,
            attributes: [:],
            parent: .currentSpan,
            spanKind: .internal,
            spanName: spanName,
            startTime: nil,
            tracer: self
        )
    }
}
