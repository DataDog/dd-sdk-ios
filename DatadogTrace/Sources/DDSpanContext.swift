/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

internal struct DDSpanContext: OTSpanContext {
    /// This span's trace ID.
    let traceID: TraceID
    /// This span ID.
    let spanID: SpanID
    /// The ID of the parent span or `nil` if this span is the root span.
    let parentSpanID: SpanID?
    /// The baggage items of this span.
    let baggageItems: BaggageItems
    /// The sample rate used for sampling this span.
    ///
    /// It is a value between `0.0` (drop) and `100.0` (keep), determined by the local or distributed trace sampler.
    let sampleRate: Float
    /// The sampling decision for the span.
    let samplingDecision: SamplingDecision
    /// Set only by propagation readers, not inferred from missing local metadata.
    var isRemote: Bool = false
    /// Lightweight service metadata shared with local children when stats are enabled.
    var serviceForStats: SpanService? = nil
    var parentForStats: StatsParent = .unknown

    enum StatsParent {
        case unknown
        case remote
        case local(SpanService)

        /// The stats parent of a span created as a child of `parent`.
        init(forChildOf parent: DDSpanContext?) {
            if let parent, parent.isRemote {
                self = .remote
            } else if let service = parent?.serviceForStats {
                self = .local(service)
            } else {
                self = .unknown
            }
        }
    }

    /// Delegate method called by ``DDSpan.setTag(key:value:)`` that filters and runs custom actions for specific tags.
    ///
    /// Currently, two special tags are supported: ``SpanTags.manualKeep`` and ``SpanTags.manualDrop``. Iff the value
    /// os those tags is set to true, the span is marked with a manual override to be sampled, or not, respectively.
    ///
    /// - parameters:
    ///    - span: The span where a tag is being set.
    ///    - key: The tag key.
    ///    - value: The tag value.
    /// - returns: `true` if the tag should be kept by the span as it would normally be, `false` if the tag should be ignored
    /// and not kept by the span.
    func span(_ span: DDSpan, willSetTagWithKey key: String, value: Encodable) -> Bool {
        if key == SpanTags.manualDrop && value as? Bool == true {
            samplingDecision.addManualDropOverride()
            return false
        } else if key == SpanTags.manualKeep && value as? Bool == true {
            samplingDecision.addManualKeepOverride()
            return false
        }
        return true
    }

    // MARK: - Open Tracing interface

    func forEachBaggageItem(callback: (String, String) -> Bool) {
        for (itemKey, itemValue) in baggageItems.all {
            if callback(itemKey, itemValue) {
                break
            }
        }
    }
}

/// Retains a span's pre-mapper service without retaining the span or its ancestors.
internal final class SpanService: @unchecked Sendable {
    /// The default service of the tracer that created the span, shared by all its spans.
    let defaultService: DefaultService
    @ReadWriteLock
    var serviceOverride: String?

    init(defaultService: DefaultService, serviceOverride: String?) {
        self.defaultService = defaultService
        self.serviceOverride = serviceOverride
    }

    /// Freezes the override at finish while allowing the queued tracer default to resolve.
    func snapshot() -> Snapshot {
        Snapshot(serviceOverride: serviceOverride, source: self)
    }

    struct Snapshot {
        let serviceOverride: String?
        let source: SpanService

        var service: String? { serviceOverride ?? source.defaultService.value }
    }

    /// The default service of a tracer's spans: `Trace.Configuration.service`, or the core service when it is unset.
    ///
    /// `DatadogContext.service` is fixed when the SDK starts, so the tracer reads it once from the core context queue.
    /// Span finish callbacks run later on the same queue, so they always observe the resolved value.
    final class DefaultService: @unchecked Sendable {
        @ReadWriteLock
        var value: String?

        init(value: String?) {
            self.value = value
        }
    }
}

/// Services of a tracer's unfinished OpenTelemetry spans, by span ID, so a child started from a bare local `SpanContext`
/// can compare its service with its parent's.
///
/// It retains only `SpanService`, never spans. An entry is removed when its span finishes, or when the span is
/// released without finishing, so the size is bounded by the number of unfinished spans in memory.
internal final class LocalSpanServices: @unchecked Sendable {
    private struct Entry {
        let traceID: TraceID
        let service: SpanService
    }

    @ReadWriteLock
    private var entries: [SpanID: Entry] = [:]

    func insert(_ service: SpanService, traceID: TraceID, spanID: SpanID) {
        _entries.mutate { $0[spanID] = Entry(traceID: traceID, service: service) }
    }

    /// Removes the entry only if it still belongs to `service`, so a colliding span ID cannot drop another span's entry.
    func remove(_ service: SpanService, for spanID: SpanID) {
        _entries.mutate {
            if $0[spanID]?.service === service {
                $0[spanID] = nil
            }
        }
    }

    /// Returns the service of the unfinished span with these IDs. The trace ID must match too, so a context that only
    /// shares a span ID with an unfinished span is not compared with it.
    func service(traceID: TraceID, spanID: SpanID) -> SpanService? {
        guard let entry = entries[spanID], entry.traceID == traceID else {
            return nil
        }
        return entry.service
    }
}

/// Baggage items are used to propagate span information from parent to child. This propagation is
/// unidirectional and recursive, so the grandchild of a span `A` will contain the `A's` baggage items,
/// but `A` won't contain items of its descendants.
internal class BaggageItems: @unchecked Sendable {
    /// Baggage items of the parent `DDSpan` or`nil` for items of the root span.
    private let parent: BaggageItems?

    /// Baggage items dictionary. This property uses a read-write lock.
    @ReadWriteLock
    private var items: [String: String] = [:]

    init(parent: BaggageItems? = nil) {
        self.parent = parent
    }

    func set(key: String, value: String) {
        _items.mutate { $0[key] = value }
    }

    func get(key: String) -> String? {
        all[key]
    }

    /// Returns all baggage items for the span, including its parent items.
    var all: [String: String] {
        guard let parent = parent?.all else {
            return items
        }
        return parent.merging(items) { $1 }
    }
}
