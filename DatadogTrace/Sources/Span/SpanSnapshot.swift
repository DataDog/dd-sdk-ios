/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

/// Nanosecond-precision time value used across client-side stats.
internal typealias Nanoseconds = UInt64

/// A lightweight, immutable snapshot of span data needed for client-side stats computation.
///
/// Created in `DDSpan.finish()` **before** the sampling decision, so that all spans
/// (including sampled-out ones) contribute to accurate aggregate metrics.
///
/// The snapshot is derived from a post-`SpanEventMapper` `SpanEvent`, which guarantees
/// that stats and trace uploads agree on resource name, service name, tags, and the
/// `isError` flag. Without this, a customer-supplied mapper that rewrites resource
/// names (e.g. to redact PII or normalize cardinality) would key stats off the
/// pre-mapper values while traces carry post-mapper values, leading to dashboard
/// inconsistencies and potential cardinality explosions in the stats pipeline.
internal struct SpanSnapshot: Encodable, Sendable {
    /// Span tag keys that participate in peer-service aggregation. Mirrors the
    /// `peer_tags_aggregation` set used by the Datadog Agent.
    static let peerTagKeys: [String] = [
        "peer.service",
        "db.instance",
        "db.system",
        "out.host",
        "net.peer.name",
        "server.address"
    ]

    let traceID: TraceID
    let spanID: SpanID
    let parentSpanID: SpanID?
    var service: String
    let operationName: String
    let resource: String
    /// Span type (e.g. `"custom"`, `"http"`, `"web"`).
    let type: String
    let spanKind: String?
    let httpStatusCode: UInt32
    let isError: Bool
    /// Span start time in nanoseconds since Unix epoch.
    let startTime: Nanoseconds
    /// Span duration in nanoseconds.
    let duration: Nanoseconds
    let isTopLevel: Bool
    let isMeasured: Bool
    /// Peer tag values for downstream-service aggregation (e.g. `peer.service`, `out.host`).
    let peerTags: [String: String]
    /// The source of the service name override, from `_dd.svc_src` span meta tag.
    let serviceSource: String
    /// The deployment the span was recorded under, from the same context its uploaded event uses.
    let deployment: DeploymentIdentity
    /// Whether the tracking consent of the context the span was written under is `.notGranted`. Stats of
    /// such a span must never be uploaded.
    let isWrittenWhileConsentIsNotGranted: Bool
    /// The `DatadogContext.trackingConsentRevision` of the context the span was written under, which orders
    /// the span with the consent changes the stats concentrator receives.
    let trackingConsentRevision: UInt64
}

extension SpanSnapshot {
    /// Creates a snapshot from a post-mapper `SpanEvent`.
    ///
    /// All field values that the `SpanEventMapper` may mutate (resource,
    /// operation name and tags) are read from the event so that any mutation
    /// applied by the user-configured mapper is reflected in stats aggregation.
    ///
    /// - Parameter event: the post-mapper `SpanEvent`.
    /// - Parameter startTime: the raw device-local span start time.
    /// - Parameter trackingConsent: the tracking consent of the context the span is written under.
    /// - Parameter trackingConsentRevision: the consent revision of the context the span is written under.
    ///
    /// - Note: `SpanEvent.startTime` has already been shifted by `context.serverTimeOffset`
    ///   for trace uploads, but `StatsConcentrator.flush(now:)` runs against the device-local
    ///   clock. Using the server-adjusted time here would bucket snapshots in the future
    ///   relative to the flush clock on devices whose clock is behind the server, delaying
    ///   or dropping stats. Stats are bucketed on the device-local clock, and `ClientStatsFeature`
    ///   moves each bucket's start to the server clock when it stores it.
    init(
        from event: SpanEvent,
        startTime: Date,
        deployment: DeploymentIdentity,
        trackingConsent: TrackingConsent,
        trackingConsentRevision: UInt64,
        isServiceEntry: Bool = false
    ) {
        let spanKind = event.tags[SpanTags.kind]
        let httpStatusCode: UInt32 = {
            // OpenTelemetry's stable HTTP conventions use `http.response.status_code`; the OpenTracing
            // `http.status_code` is the fallback.
            guard let raw = event.tags[SpanTags.httpResponseStatusCode] ?? event.tags[OTTags.httpStatusCode],
                  let intValue = Int(raw),
                  let uint32 = UInt32(exactly: intValue) else {
                return 0
            }
            return uint32
        }()
        // Service-entry classification is internal to stats. Keep a remote parent's ID:
        // a local service entry is not necessarily the root of the distributed trace.
        // The zero span ID is reserved for a root span.
        let parentSpanID = event.parentID == .invalid ? nil : event.parentID
        let isTopLevel = parentSpanID == nil || isServiceEntry || event.tags[SpanTags.topLevel] == "1"
        let isMeasured = event.tags[SpanTags.measured] == "1"
        let serviceSource = event.tags[SpanTags.serviceSource] ?? ""

        var peerTags: [String: String] = [:]
        for key in SpanSnapshot.peerTagKeys {
            if let value = event.tags[key], !value.isEmpty {
                peerTags[key] = value
            }
        }

        self.init(
            traceID: event.traceID,
            spanID: event.spanID,
            parentSpanID: parentSpanID,
            service: event.serviceName,
            operationName: event.operationName,
            resource: event.resource,
            // `SpanEventEncoder.encode` writes `"custom"` unconditionally for the
            // span's top-level type, regardless of any `span.type` tag the mapper
            // may set. The snapshot must match so stats and uploads agree on every
            // aggregation dimension. If the encoder ever starts honoring
            // `span.type`, this value needs to be updated in lock-step.
            type: "custom",
            spanKind: spanKind,
            httpStatusCode: httpStatusCode,
            isError: event.isError,
            startTime: startTime.timeIntervalSince1970.dd.toNanoseconds,
            duration: event.duration.dd.toNanoseconds,
            isTopLevel: isTopLevel,
            isMeasured: isMeasured,
            peerTags: peerTags,
            serviceSource: serviceSource,
            deployment: deployment,
            isWrittenWhileConsentIsNotGranted: trackingConsent == .notGranted,
            trackingConsentRevision: trackingConsentRevision
        )
    }
}
