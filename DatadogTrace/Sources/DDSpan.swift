/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

internal final class DDSpan: OTSpan, @unchecked Sendable {
    /// The `Tracer` which created this span.
    private let ddTracer: DatadogTracer
    /// Span context.
    internal let ddContext: DDSpanContext
    /// Span creation date
    internal let startTime: Date
    /// Writes span logs to Logging Feature. `nil` if Logging feature is disabled.
    private let loggingIntegration: TracingWithLoggingIntegration

    /// Span operation name.
    @ReadWriteLock
    private var operationName: String
    /// Span tags.
    @ReadWriteLock
    private var tags: [String: OTTagValue]
    /// Span log fields.
    @ReadWriteLock
    private var logFields: [[String: Encodable & Sendable]]
    /// If this span has completed.
    @ReadWriteLock
    private var isFinished: Bool
    @ReadWriteLock
    private var activityReference: ActivityReference?
    /// Builds span events.
    private let eventBuilder: SpanEventBuilder
    /// Writes span events to core.
    private let eventWriter: SpanWriteContext
    /// The service this span keeps in the tracer's `localSpanServices` while unfinished, or `nil` if it is not kept there.
    private let localService: SpanService?

    init(
        tracer: DatadogTracer,
        context: DDSpanContext,
        operationName: String,
        startTime: Date,
        tags: [String: OTTagValue],
        eventBuilder: SpanEventBuilder,
        eventWriter: SpanWriteContext,
        keepsServiceForBareContextChildren: Bool = false
    ) {
        self.ddTracer = tracer
        var context = context
        var localService: SpanService?
        if let defaultService = tracer.defaultServiceForStats {
            let service = SpanService(
                defaultService: defaultService,
                serviceOverride: tags[SpanTags.service]?.dd.decode()
            )
            context.serviceForStats = service
            // Only OpenTelemetry children look a parent up by its bare `SpanContext`, so other spans are not kept.
            if keepsServiceForBareContextChildren, let localSpanServices = tracer.localSpanServices {
                localSpanServices.insert(service, traceID: context.traceID, spanID: context.spanID)
                localService = service
            }
        }
        self.localService = localService
        self.ddContext = context
        self.startTime = startTime
        self.loggingIntegration = tracer.loggingIntegration
        self.operationName = operationName
        self.tags = tags
        self.logFields = []
        self.isFinished = false
        self.eventBuilder = eventBuilder
        self.eventWriter = eventWriter
    }

    deinit {
        // A span released without finishing must not stay in the tracer's services.
        if !isFinished {
            unregisterServiceForStats()
        }
    }

    // MARK: - Open Tracing interface

    var context: OTSpanContext {
        return ddContext
    }

    func tracer() -> OTTracer {
        return ddTracer
    }

    func setOperationName(_ operationName: String) {
        if warnIfFinished("setOperationName(_:)") {
            return
        }
        self.operationName = operationName
    }

    func setTag(key: String, value: OTTagValue) {
        if warnIfFinished("setTag(key:value:)") {
            return
        }

        if let nested = tagDictionary(from: value) {
            setTag(key: key, value: nested)
            return
        }

        if ddContext.span(self, willSetTagWithKey: key, value: value) {
            _tags.mutate {
                $0[key] = value
                if key == SpanTags.service {
                    ddContext.serviceForStats?.serviceOverride = value.dd.decode()
                }
            }
        }
    }

    func setBaggageItem(key: String, value: String) {
        if warnIfFinished("setBaggageItem(key:value:)") {
            return
        }
        ddContext.baggageItems.set(key: key, value: value)
    }

    func baggageItem(withKey key: String) -> String? {
        if warnIfFinished("baggageItem(withKey:)") {
            return nil
        }
        return ddContext.baggageItems.get(key: key)
    }

    @discardableResult
    func setActive() -> OTSpan {
        activityReference = ActivityReference()
        if let activityReference = activityReference {
            ddTracer.addSpan(span: self, activityReference: activityReference)
        }
        return self
    }

    func log(fields: [String: Encodable & Sendable], timestamp: Date) {
        log(message: nil, fields: fields, timestamp: timestamp)
    }

    func log(message: String?, fields: [String: Encodable & Sendable], timestamp: Date) {
        if warnIfFinished("log(fields:timestamp:)") {
            return
        }
        logFields.append(fields)
        sendSpanLogs(message: message, fields: fields, date: timestamp)
    }

    func finish(at time: Date) {
        var shouldRun = true
        _isFinished.mutate {
            if warnIfFinished("finish(at:)", isFinished: $0) {
                shouldRun = false
                return
            }
            $0 = true
        }
        if !shouldRun {
            return
        }

        if let activity = activityReference {
            ddTracer.removeSpan(span: self)
            activity.leave()
        }
        unregisterServiceForStats()

        buildEventAndDispatch(finishTime: time, onSpanFinished: ddTracer.onSpanFinished)
    }

    // MARK: - Writing SpanEvent

    /// Builds the `SpanEvent` once (running the mapper), optionally delivers the stats snapshot,
    /// and writes the upload envelope when the span is sampled in.
    private func buildEventAndDispatch(finishTime: Date, onSpanFinished: ((SpanSnapshot) -> Void)?) {
        let shouldWriteSpan = ddContext.samplingDecision.samplingPriority.isKept
        guard shouldWriteSpan || onSpanFinished != nil else {
            return
        }

        let service = ddContext.serviceForStats?.snapshot()
        let parentService: SpanService.Snapshot?
        let hasRemoteParent: Bool
        switch ddContext.parentForStats {
        case .local(let parent):
            parentService = parent.snapshot()
            hasRemoteParent = false
        case .remote:
            parentService = nil
            hasRemoteParent = true
        case .unknown:
            parentService = nil
            hasRemoteParent = false
        }

        eventWriter.spanWriteContext { context, writer in
            var event = self.eventBuilder.createSpanEvent(
                context: context,
                traceID: self.ddContext.traceID,
                spanID: self.ddContext.spanID,
                parentSpanID: self.ddContext.parentSpanID,
                operationName: self.operationName,
                startTime: self.startTime,
                finishTime: finishTime,
                samplingRate: self.ddContext.sampleRate / 100.0,
                samplingPriority: self.ddContext.samplingDecision.samplingPriority,
                samplingDecisionMaker: self.ddContext.samplingDecision.decisionMaker,
                tags: self.tags,
                baggageItems: self.ddContext.baggageItems.all,
                logFields: self.logFields
            )

            // Derive the snapshot from the sanitized event so client-side stats aggregate the same
            // tags the uploaded span carries. Reading the raw event here would let stats emit
            // peer/dimension tags the upload dropped or renamed, a divergence
            // the backend cannot correct because `_dd.compute_stats=0` suppresses its recomputation.
            if let onSpanFinished {
                event = SpanSanitizer(reservesStatsTags: true).sanitize(span: event)
                // Compare pre-mapper services at finish. Do not wait for the parent's mapper or
                // reclassify this child if the parent's service changes later.
                let crossesServiceBoundary = parentService?.service.map { parent in
                    service?.service.map { $0 != parent } ?? false
                } ?? false
                onSpanFinished(SpanSnapshot(
                    from: event,
                    startTime: self.startTime,
                    // The default service of spans, which `Trace.Configuration.service` can override.
                    deployment: DeploymentIdentity(
                        env: context.env,
                        version: context.version,
                        service: self.eventBuilder.service ?? context.service
                    ),
                    trackingConsent: context.trackingConsent,
                    trackingConsentRevision: context.trackingConsentRevision,
                    isServiceEntry: hasRemoteParent || crossesServiceBoundary
                ))
            }

            if shouldWriteSpan {
                let envelope = SpanEventsEnvelope(span: event, environment: context.env)
                writer.write(value: envelope)
            }
        }
    }

    private func sendSpanLogs(message: String?, fields: [String: Encodable], date: Date) {
        loggingIntegration.writeLog(withSpanContext: ddContext, message: message, fields: fields, date: date, else: {
            DD.logger.warn("The log for span \"\(self.operationName)\" will not be send, because the Logs feature is not enabled.")
        })
    }

    // MARK: - Private

    private func unregisterServiceForStats() {
        if let service = localService {
            ddTracer.localSpanServices?.remove(service, for: ddContext.spanID)
        }
    }

    private func warnIfFinished(_ methodName: String) -> Bool {
        warnIfFinished(methodName, isFinished: isFinished)
    }

    private func warnIfFinished(_ methodName: String, isFinished: Bool) -> Bool {
        return warn(
            if: isFinished,
            message: "🔥 Calling `\(methodName)` on a finished span (\"\(operationName)\") is not allowed."
        )
    }
}
