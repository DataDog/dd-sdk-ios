/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import OpenTelemetryApi

internal class OTelSpanBuilder: OpenTelemetryApi.SpanBuilder {
    var tracer: DatadogTracer
    var spanName: String
    var spanKind = SpanKind.client
    var attributes: [String: OpenTelemetryApi.AttributeValue]
    var startTime: Date?
    var active: Bool
    var parent: Parent
    var spanLinks: [OTelSpanLink] = []

    enum Parent {
        case currentSpan
        case span(OpenTelemetryApi.Span)
        case spanContext(OpenTelemetryApi.SpanContext)
        case noParent

        func resolved() -> (context: OpenTelemetryApi.SpanContext?, service: SpanService?) {
            switch self {
            case .currentSpan:
                let span = OpenTelemetry.instance.contextProvider.activeSpan
                return (span?.context, (span as? OTelSpan)?.ddSpan.ddContext.serviceForStats)
            case .span(let span):
                return (span.context, (span as? OTelSpan)?.ddSpan.ddContext.serviceForStats)
            case .spanContext(let context):
                return (context, nil)
            case .noParent:
                return (nil, nil)
            }
        }
    }

    init(
        active: Bool,
        attributes: [String: OpenTelemetryApi.AttributeValue],
        parent: Parent,
        spanKind: SpanKind,
        spanName: String,
        startTime: Date?,
        tracer: DatadogTracer
    ) {
        self.tracer = tracer
        self.spanName = spanName
        self.spanKind = spanKind
        self.attributes = attributes
        self.startTime = startTime
        self.active = active
        self.parent = parent
    }

    func setParent(_ parent: OpenTelemetryApi.Span) -> Self {
        self.parent = .span(parent)
        return self
    }

    func setParent(_ parent: OpenTelemetryApi.SpanContext) -> Self {
        self.parent = .spanContext(parent)
        return self
    }

    func setNoParent() -> Self {
        self.parent = .noParent
        return self
    }

    func addLink(spanContext: OpenTelemetryApi.SpanContext) -> Self {
        self.spanLinks.append(OTelSpanLink(context: spanContext, attributes: [:]))
        return self
    }

    func addLink(spanContext: OpenTelemetryApi.SpanContext, attributes: [String: OpenTelemetryApi.AttributeValue]) -> Self {
        self.spanLinks.append(OTelSpanLink(context: spanContext, attributes: attributes))
        return self
    }

    func setSpanKind(spanKind: OpenTelemetryApi.SpanKind) -> Self {
        self.spanKind = spanKind
        return self
    }

    func setStartTime(time: Date) -> Self {
        self.startTime = time
        return self
    }

    func setActive(_ active: Bool) -> Self {
        self.active = active
        return self
    }

    func startSpan() -> OpenTelemetryApi.Span {
        let createdSpan = prepareSpan()

        if active {
            OpenTelemetry.instance.contextProvider.setActiveSpan(createdSpan)
            createdSpan.ddSpan.setActive()
        }

        return createdSpan
    }

    private func prepareSpan() -> OTelSpan {
        let resolvedParent = parent.resolved()
        let parentContext = resolvedParent.context
        let traceId: TraceId
        let spanId = SpanId.random()
        let traceState: TraceState
        let parentSpanID: SpanId?
        let parentForStats: DDSpanContext.StatsParent

        if let parentContext = parentContext, parentContext.isValid {
            traceId = parentContext.traceId
            traceState = parentContext.traceState
            parentSpanID = parentContext.spanId
            if parentContext.isRemote {
                parentForStats = .remote
            } else {
                // A local parent known only by its context, such as a bare `SpanContext`, carries no service, so look
                // it up while the parent is unfinished.
                let parentService = resolvedParent.service ?? tracer.localSpanServices?.service(
                    traceID: parentContext.traceId.toDatadog(),
                    spanID: parentContext.spanId.toDatadog()
                )
                parentForStats = parentService.map(DDSpanContext.StatsParent.local) ?? .unknown
            }
        } else {
            // An invalid parent context starts a new trace, so the span has no parent.
            traceId = TraceId.random()
            traceState = .init()
            parentSpanID = nil
            parentForStats = resolvedParent.service.map(DDSpanContext.StatsParent.local) ?? .unknown
        }

        let spanContext = SpanContext.create(
            traceId: traceId,
            spanId: spanId,
            traceFlags: TraceFlags(),
            traceState: traceState
        )

        let writer = LazySpanWriteContext(featureScope: tracer.featureScope)

        let createdSpan = OTelSpan(
            attributes: attributes,
            kind: spanKind,
            name: spanName,
            parentSpanID: parentSpanID,
            spanContext: spanContext,
            spanKind: spanKind,
            spanLinks: spanLinks,
            startTime: startTime ?? Date(),
            tracer: tracer,
            eventBuilder: tracer.spanEventBuilder,
            eventWriter: writer,
            parentForStats: parentForStats
        )
        return createdSpan
    }

    func setAttribute(key: String, value: OpenTelemetryApi.AttributeValue) -> Self {
        attributes[key] = value
        return self
    }

    func withActiveSpan<T>(_ operation: (any OpenTelemetryApi.SpanBase) throws -> T) rethrows -> T {
        let createdSpan = self.prepareSpan()
        defer { createdSpan.end() }
        return try OpenTelemetry.instance.contextProvider.withActiveSpan(createdSpan) {
            try operation(createdSpan)
        }
    }

#if canImport(_Concurrency)
    /// Ref.: https://github.com/open-telemetry/opentelemetry-swift/issues/578
    func withActiveSpan<T>(_ operation: (any OpenTelemetryApi.SpanBase) async throws -> T) async rethrows -> T {
        let createdSpan = self.prepareSpan()
        defer { createdSpan.end() }
        return try await OpenTelemetry.instance.contextProvider.withActiveSpan(createdSpan) {
            try await operation(createdSpan)
        }
    }
#endif
}
