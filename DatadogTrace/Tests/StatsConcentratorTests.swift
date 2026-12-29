/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
import DatadogInternal

@testable import DatadogTrace

class StatsConcentratorTests: XCTestCase {
    private let bucketDuration: Nanoseconds = 10_000_000_000 // 10s

    private func makeConcentrator(
        now: Nanoseconds = 100_000_000_000,
        initialConsent: TrackingConsent = .granted,
        bufferLen: Int = StatsConcentrator.defaultBufferLen,
        peerTagKeys: [String] = StatsConcentrator.defaultPeerTagKeys,
        maxGroupsPerBucket: Int = StatsConcentrator.defaultMaxGroupsPerBucket,
        maxOverflowGroupsPerBucket: Int = StatsConcentrator.defaultMaxOverflowGroupsPerBucket,
        telemetry: Telemetry = NOPTelemetry(),
        suddenTermination: SuddenTerminationControl = SuddenTerminationControlMock(),
        queue: DispatchQueue = DispatchQueue(label: "stats-concentrator-tests")
    ) -> StatsConcentrator {
        return StatsConcentrator(
            now: now,
            initialConsent: initialConsent,
            bucketDuration: bucketDuration,
            bufferLen: bufferLen,
            peerTagKeys: peerTagKeys,
            maxGroupsPerBucket: maxGroupsPerBucket,
            maxOverflowGroupsPerBucket: maxOverflowGroupsPerBucket,
            telemetry: telemetry,
            suddenTermination: suddenTermination,
            queue: queue
        )
    }

    private func makeEligibleSnapshot(now: Nanoseconds = 0, trackingConsent: TrackingConsent = .granted) -> SpanSnapshot {
        return SpanSnapshot.mockWith(
            service: "web",
            operationName: "http.request",
            resource: "GET /api",
            startTime: now,
            duration: 2_000_000_000,
            isTopLevel: true,
            trackingConsent: trackingConsent
        )
    }

    // MARK: - Cardinality Limit

    func testWhenBucketIsFull_itKeepsUpdatingExistingGroupsAndCollapsesOverflow() throws {
        let telemetry = TelemetryMock()
        let concentrator = makeConcentrator(now: 0, maxGroupsPerBucket: 2, telemetry: telemetry)
        concentrator.add(.mockWith(resource: "a", startTime: 0, duration: 100))
        concentrator.add(.mockWith(resource: "b", startTime: 0, duration: 200))
        concentrator.add(.mockWith(resource: "overflow", startTime: 0, duration: 300))
        concentrator.add(.mockWith(resource: "overflow", isError: true, startTime: 0, duration: 400))
        concentrator.add(.mockWith(resource: "a", isError: true, startTime: 0, duration: 500))

        let bucket = try XCTUnwrap(concentrator.flush(now: 0, force: true).first)

        XCTAssertEqual(Set(bucket.stats.map(\.resource)), ["a", "b", "tracer_blocked_value"])
        XCTAssertEqual(bucket.stats.map(\.hits).reduce(0, +), 5)
        XCTAssertEqual(bucket.stats.map(\.errors).reduce(0, +), 2)
        XCTAssertEqual(bucket.stats.map(\.duration).reduce(0, +), 1_500)
        let overflow = try XCTUnwrap(bucket.stats.first { $0.resource == "tracer_blocked_value" })
        XCTAssertEqual(overflow.hits, 2)
        XCTAssertEqual(overflow.errors, 1)
        XCTAssertEqual(overflow.topLevelHits, 2)
        XCTAssertEqual(overflow.duration, 700)
        XCTAssertEqual(overflow.service, "tracer_blocked_value")
        XCTAssertEqual(overflow.name, "tracer_blocked_value")
        XCTAssertEqual(overflow.type, "tracer_blocked_value")
        XCTAssertEqual(overflow.spanKind, "tracer_blocked_value")
        XCTAssertEqual(overflow.serviceSource, "tracer_blocked_value")
        XCTAssertEqual(overflow.httpStatusCode, 0)
        XCTAssertEqual(overflow.isTraceRoot, .notSet)
        XCTAssertFalse(overflow.synthetics)
        XCTAssertEqual(overflow.peerTags, ["tracer_blocked_value"])
        var overflowOK = DDSketch.makeForStats()
        overflowOK.add(300)
        var overflowError = DDSketch.makeForStats()
        overflowError.add(400)
        XCTAssertEqual(overflow.okSummary, overflowOK.toProtoBytes())
        XCTAssertEqual(overflow.errorSummary, overflowError.toProtoBytes())
        let group = try XCTUnwrap(bucket.stats.first { $0.resource == "a" })
        XCTAssertEqual(group.hits, 2)
        XCTAssertEqual(group.errors, 1)
        XCTAssertEqual(group.topLevelHits, 2)
        XCTAssertEqual(group.duration, 600)
        var okSketch = DDSketch.makeForStats()
        okSketch.add(100)
        var errorSketch = DDSketch.makeForStats()
        errorSketch.add(500)
        XCTAssertEqual(group.okSummary, okSketch.toProtoBytes())
        XCTAssertEqual(group.errorSummary, errorSketch.toProtoBytes())
        let metric = try XCTUnwrap(telemetry.messages.firstMetric(named: TraceClientStatsMetric.collapsedSpansName))
        XCTAssertEqual(metric.attributes[TraceClientStatsMetric.collapsedSpansCountKey] as? UInt64, 2)
        XCTAssertEqual(metric.attributes[TraceClientStatsMetric.droppedSpansCountKey] as? UInt64, 0)
        XCTAssertEqual(metric.attributes[TraceClientStatsMetric.maxGroupsPerBucketKey] as? Int, 2)
        XCTAssertEqual(metric.attributes[TraceClientStatsMetric.maxOverflowGroupsPerBucketKey] as? Int, StatsConcentrator.defaultMaxOverflowGroupsPerBucket)
        XCTAssertEqual(metric.attributes[SDKMetricFields.typeKey] as? String, TraceClientStatsMetric.collapsedSpansTypeValue)
        XCTAssertEqual(metric.attributes["collapsed"] as? String, "whole_key")
        XCTAssertEqual(metric.attributes.count, 6, "No resource, peer tag or deployment values in telemetry")
    }

    func testLimitIncludesPeerTagsAndDeploymentIdentity() throws {
        let telemetry = TelemetryMock()
        let concentrator = makeConcentrator(now: 0, maxGroupsPerBucket: 2, telemetry: telemetry)
        for peer in ["a", "b", "c"] {
            concentrator.add(.mockWith(spanKind: "client", startTime: 0, duration: 100, peerTags: ["peer.service": peer]))
        }
        concentrator.add(.mockWith(startTime: 0, duration: 100, deployment: .mockWith(version: "new-version")))

        let buckets = concentrator.flush(now: 0, force: true)

        XCTAssertEqual(buckets.count, 2)
        XCTAssertEqual(buckets.flatMap(\.stats).count, 4)
        XCTAssertEqual(buckets.flatMap(\.stats).map(\.hits).reduce(0, +), 4)
        let newVersion = try XCTUnwrap(buckets.first { $0.version == "new-version" })
        XCTAssertEqual(newVersion.stats.map(\.resource), ["tracer_blocked_value"])
        XCTAssertEqual(newVersion.stats.first?.hits, 1)
        let metric = try XCTUnwrap(telemetry.messages.firstMetric(named: TraceClientStatsMetric.collapsedSpansName))
        XCTAssertEqual(metric.attributes[TraceClientStatsMetric.collapsedSpansCountKey] as? UInt64, 2)
    }

    func testEachTimeBucketHasItsOwnLimit() {
        let concentrator = makeConcentrator(now: 0, maxGroupsPerBucket: 1)
        for start in [UInt64(0), bucketDuration] {
            concentrator.add(.mockWith(resource: "a", startTime: start, duration: 100))
            concentrator.add(.mockWith(resource: "b", startTime: start, duration: 100))
        }

        let buckets = concentrator.flush(now: 0, force: true)

        XCTAssertEqual(buckets.count, 2)
        XCTAssertTrue(buckets.allSatisfy { $0.stats.count == 2 && $0.stats.map(\.hits).reduce(0, +) == 2 })
    }

    func testCollapsedSpanMetricIsEmittedOnceWhenBucketFlushesAndCapacityIsReleased() throws {
        let telemetry = TelemetryMock()
        let concentrator = makeConcentrator(now: 0, maxGroupsPerBucket: 1, telemetry: telemetry)
        concentrator.add(.mockWith(resource: "a", startTime: 0, duration: 100))
        concentrator.add(.mockWith(resource: "b", startTime: 0, duration: 100))

        XCTAssertTrue(concentrator.flush(now: bucketDuration, force: false).isEmpty)
        XCTAssertTrue(telemetry.messages.isEmpty)
        XCTAssertEqual(concentrator.flush(now: 2 * bucketDuration, force: false).count, 1)
        XCTAssertEqual(telemetry.messages.count, 1)
        XCTAssertTrue(concentrator.flush(now: 2 * bucketDuration, force: true).isEmpty)
        XCTAssertEqual(telemetry.messages.count, 1)

        concentrator.add(.mockWith(resource: "b", startTime: 2 * bucketDuration, duration: 100))
        let bucket = try XCTUnwrap(concentrator.flush(now: 2 * bucketDuration, force: true).first)
        XCTAssertEqual(bucket.stats.first?.resource, "b")
        XCTAssertEqual(telemetry.messages.count, 1, "No loss metric for a bucket below its cap")
    }

    func testRevokingConsentClearsCapacityAndCollapsedSpanCounts() throws {
        let telemetry = TelemetryMock()
        let concentrator = makeConcentrator(now: 0, maxGroupsPerBucket: 1, telemetry: telemetry)
        concentrator.add(.mockWith(resource: "a", startTime: 0, duration: 100))
        concentrator.add(.mockWith(resource: "b", startTime: 0, duration: 100))
        concentrator.updateConsent(.notGranted)
        concentrator.add(.mockWith(resource: "c", startTime: 0, duration: 100, trackingConsent: .notGranted))
        XCTAssertTrue(concentrator.flush(now: 0, force: true).isEmpty)
        concentrator.updateConsent(.granted)
        concentrator.add(.mockWith(resource: "b", startTime: 0, duration: 100))

        let bucket = try XCTUnwrap(concentrator.flush(now: 0, force: true).first)

        XCTAssertEqual(bucket.stats.first?.resource, "b")
        XCTAssertTrue(telemetry.messages.isEmpty)
    }

    func testIneligibleSpansNeitherConsumeCapacityNorCountAsCardinalityCollapse() {
        let telemetry = TelemetryMock()
        let concentrator = makeConcentrator(now: 0, maxGroupsPerBucket: 1, telemetry: telemetry)
        concentrator.add(.mockWith(resource: "ineligible", startTime: 0, duration: 100, isTopLevel: false))
        concentrator.add(.mockWith(resource: "eligible", startTime: 0, duration: 100))
        concentrator.add(.mockWith(resource: "ineligible", startTime: 0, duration: 100, isTopLevel: false))

        let buckets = concentrator.flush(now: 0, force: true)

        XCTAssertEqual(buckets.first?.stats.first?.resource, "eligible")
        XCTAssertTrue(telemetry.messages.isEmpty)
    }

    func testNonPositiveLimitsAreClampedToOne() {
        for limit in [0, -1] {
            let concentrator = makeConcentrator(now: 0, maxGroupsPerBucket: limit)
            for resource in ["a", "b"] {
                concentrator.add(.mockWith(resource: resource, startTime: 0, duration: 100))
            }
            XCTAssertEqual(concentrator.flush(now: 0, force: true).first?.stats.count, 2)
        }
    }

    func testConcurrentHighCardinalityAddsRespectTheLimit() throws {
        let telemetry = TelemetryMock()
        let limit = 10
        let spanCount = 1_000
        let concentrator = makeConcentrator(now: 0, maxGroupsPerBucket: limit, telemetry: telemetry)
        DispatchQueue.concurrentPerform(iterations: spanCount) { index in
            concentrator.add(.mockWith(resource: "resource-\(index)", startTime: 0, duration: 100))
        }

        let bucket = try XCTUnwrap(concentrator.flush(now: 0, force: true).first)

        XCTAssertEqual(bucket.stats.count, limit + 1)
        XCTAssertEqual(bucket.stats.map(\.hits).reduce(0, +), UInt64(spanCount))
        let metric = try XCTUnwrap(telemetry.messages.firstMetric(named: TraceClientStatsMetric.collapsedSpansName))
        XCTAssertEqual(metric.attributes[TraceClientStatsMetric.collapsedSpansCountKey] as? UInt64, UInt64(spanCount - limit))
    }

    func testAlternatingDeploymentsShareOneOverflowGroupEach() throws {
        let concentrator = makeConcentrator(now: 0, maxGroupsPerBucket: 1)
        concentrator.add(.mockWith(resource: "retained", startTime: 0, duration: 100))
        for version in ["one", "one", "two", "one", "two", "one"] {
            concentrator.add(.mockWith(resource: "overflow-\(version)", startTime: 0, duration: 100, deployment: .mockWith(version: version)))
        }

        XCTAssertTrue(concentrator.flush(now: bucketDuration, force: false).isEmpty, "Nothing is exported before the bucket completes")
        let buckets = concentrator.flush(now: 2 * bucketDuration, force: false)

        let overflowBuckets = buckets.filter { ["one", "two"].contains($0.version) }
        XCTAssertEqual(overflowBuckets.count, 2, "Each bucket and deployment is exported exactly once")
        XCTAssertEqual(overflowBuckets.first { $0.version == "one" }?.stats.map(\.hits), [4])
        XCTAssertEqual(overflowBuckets.first { $0.version == "two" }?.stats.map(\.hits), [2])
        XCTAssertTrue(overflowBuckets.allSatisfy { $0.start == 0 && $0.stats.first?.resource == "tracer_blocked_value" })
        XCTAssertEqual(buckets.flatMap(\.stats).map(\.hits).reduce(0, +), 7)
        XCTAssertTrue(concentrator.flush(now: 2 * bucketDuration, force: true).isEmpty)
    }

    func testOverflowGroupsAreBoundedAndExtraDeploymentsAreDroppedAndCounted() throws {
        let telemetry = TelemetryMock()
        let spanCount = 10_000
        let concentrator = makeConcentrator(now: 0, maxGroupsPerBucket: 2, maxOverflowGroupsPerBucket: 3, telemetry: telemetry)
        for resource in ["retained-a", "retained-b"] {
            concentrator.add(.mockWith(resource: resource, startTime: 0, duration: 100))
        }
        for index in 0..<spanCount {
            concentrator.add(.mockWith(
                resource: "overflow-\(index)",
                isError: true,
                startTime: 0,
                duration: 100,
                deployment: .mockWith(env: "env-\(index)", version: "version-\(index)", service: "service-\(index)")
            ))
        }
        // Spans of deployments that already have an overflow group are still aggregated.
        concentrator.add(.mockWith(resource: "overflow-again", startTime: 0, duration: 100, deployment: .mockWith(env: "env-1", version: "version-1", service: "service-1")))
        concentrator.add(.mockWith(resource: "retained-a", startTime: 0, duration: 100))

        let buckets = concentrator.flush(now: 0, force: true)

        XCTAssertEqual(buckets.flatMap(\.stats).count, 2 + 3)
        for index in 0..<3 {
            let bucket = try XCTUnwrap(buckets.first { $0.version == "version-\(index)" })
            XCTAssertEqual(bucket.env, "env-\(index)")
            XCTAssertEqual(bucket.service, "service-\(index)")
            XCTAssertEqual(bucket.stats.map(\.resource), ["tracer_blocked_value"])
            XCTAssertEqual(bucket.stats.first?.hits, index == 1 ? 2 : 1)
        }
        XCTAssertEqual(buckets.flatMap(\.stats).first { $0.resource == "retained-a" }?.hits, 2)
        let metric = try XCTUnwrap(telemetry.messages.firstMetric(named: TraceClientStatsMetric.collapsedSpansName))
        XCTAssertEqual(metric.attributes[TraceClientStatsMetric.collapsedSpansCountKey] as? UInt64, 4)
        XCTAssertEqual(metric.attributes[TraceClientStatsMetric.droppedSpansCountKey] as? UInt64, UInt64(spanCount - 3))
        XCTAssertEqual(metric.attributes[TraceClientStatsMetric.maxOverflowGroupsPerBucketKey] as? Int, 3)
        XCTAssertTrue(concentrator.flush(now: 0, force: true).isEmpty)
    }

    func testNonPositiveOverflowLimitsAreClampedToOne() {
        for limit in [0, -1] {
            let concentrator = makeConcentrator(now: 0, maxGroupsPerBucket: 1, maxOverflowGroupsPerBucket: limit)
            for resource in ["a", "b"] {
                concentrator.add(.mockWith(resource: resource, startTime: 0, duration: 100))
            }
            XCTAssertEqual(concentrator.flush(now: 0, force: true).first?.stats.count, 2)
        }
    }

    func testConcurrentDeploymentChurnPreservesEverySpanUnderItsOriginalIdentity() {
        let spanCount = 1_000
        let concentrator = makeConcentrator(now: 0, maxGroupsPerBucket: 1)
        concentrator.add(.mockWith(resource: "retained", startTime: 0, duration: 100))
        DispatchQueue.concurrentPerform(iterations: spanCount) { index in
            concentrator.add(.mockWith(
                resource: "overflow",
                startTime: 0,
                duration: 100,
                deployment: .mockWith(version: "v\(index % 3)")
            ))
        }
        let buckets = concentrator.flush(now: 0, force: true)
        XCTAssertEqual(buckets.flatMap(\.stats).count, 1 + 3)
        for identity in 0..<3 {
            let stats = buckets.filter { $0.version == "v\(identity)" }.flatMap(\.stats)
            XCTAssertEqual(stats.count, 1)
            XCTAssertEqual(stats.first?.hits, UInt64((0..<spanCount).filter { $0 % 3 == identity }.count))
        }
    }

    func testRevokingConsentClearsOverflowGroupsAndDroppedSpanCounts() throws {
        let telemetry = TelemetryMock()
        let concentrator = makeConcentrator(now: 0, maxGroupsPerBucket: 1, maxOverflowGroupsPerBucket: 1, telemetry: telemetry)
        concentrator.add(.mockWith(resource: "retained", startTime: 0, duration: 100))
        concentrator.add(.mockWith(startTime: 0, duration: 100, deployment: .mockWith(version: "v1")))
        concentrator.add(.mockWith(startTime: 0, duration: 100, deployment: .mockWith(version: "v2")))
        concentrator.updateConsent(.notGranted)
        XCTAssertTrue(concentrator.flush(now: 0, force: true).isEmpty)
        concentrator.updateConsent(.granted)
        concentrator.add(.mockWith(resource: "retained", startTime: 0, duration: 100))
        concentrator.add(.mockWith(startTime: 0, duration: 100, deployment: .mockWith(version: "v2")))

        let buckets = concentrator.flush(now: 0, force: true)

        XCTAssertEqual(buckets.first { $0.version == "v2" }?.stats.first?.hits, 1)
        XCTAssertNil(buckets.first { $0.version == "v1" })
        let metric = try XCTUnwrap(telemetry.messages.firstMetric(named: TraceClientStatsMetric.collapsedSpansName))
        XCTAssertEqual(metric.attributes[TraceClientStatsMetric.collapsedSpansCountKey] as? UInt64, 1)
        XCTAssertEqual(metric.attributes[TraceClientStatsMetric.droppedSpansCountKey] as? UInt64, 0)
        XCTAssertEqual(telemetry.messages.count, 1)
    }

    // MARK: - Clearing Data

    func testPerformUnlessClearedRunsOnlyWhenNoClearHappenedSinceTheExport() {
        let concentrator = makeConcentrator(now: 0)
        concentrator.updateConsent(.granted, revision: 1)
        concentrator.add(.mockWith(startTime: 0, duration: 100))
        let export = concentrator.flushForStorage(now: 0, force: true)
        XCTAssertEqual(export.buckets.count, 1)

        var runs: [String] = []
        concentrator.performUnlessCleared(since: export.clearGeneration, consentRevision: 1) { runs.append("before clear") }
        concentrator.clearAllData()
        concentrator.performUnlessCleared(since: export.clearGeneration, consentRevision: 1) { runs.append("after clear") }
        let later = concentrator.flushForStorage(now: 0, force: true)
        concentrator.performUnlessCleared(since: later.clearGeneration, consentRevision: 1) { runs.append("later export") }

        XCTAssertEqual(runs, ["before clear", "later export"])
    }

    func testWhenConsentIsRevokedAndGrantedAgain_anExportFromBeforeIsNeverWritten() {
        let queue = DispatchQueue(label: "stats-concentrator-tests")
        let concentrator = makeConcentrator(now: 0, initialConsent: .pending, queue: queue)
        concentrator.updateConsent(.pending, revision: 1)
        concentrator.add(.mockWith(startTime: 0, duration: 100, trackingConsent: .pending, trackingConsentRevision: 1))
        let export = concentrator.flushForStorage(now: 0, force: true)
        XCTAssertEqual(export.buckets.count, 1)

        concentrator.updateConsent(.notGranted, revision: 2)
        concentrator.updateConsent(.granted, revision: 3)
        queue.sync {} // the concentrator receives both changes
        var runs: [String] = []
        concentrator.performUnlessCleared(since: export.clearGeneration, consentRevision: 3) { runs.append("before revocation") }
        concentrator.add(.mockWith(startTime: 0, duration: 100, trackingConsentRevision: 3))
        let later = concentrator.flushForStorage(now: 0, force: true)
        XCTAssertEqual(later.buckets.count, 1)
        concentrator.performUnlessCleared(since: later.clearGeneration, consentRevision: 3) { runs.append("after grant") }

        XCTAssertEqual(runs, ["after grant"])
    }

    func testWhenTheWriteUsesAConsentRevisionNotReceivedYet_itIsSkippedUntilTheConcentratorCatchesUp() {
        // The message bus can deliver consent changes after the write context already reflects them.
        let queue = DispatchQueue(label: "stats-concentrator-tests")
        let concentrator = makeConcentrator(now: 0, initialConsent: .pending, queue: queue)
        concentrator.add(.mockWith(startTime: 0, duration: 100))
        let export = concentrator.flushForStorage(now: 0, force: true)

        var runs: [String] = []
        concentrator.performUnlessCleared(since: export.clearGeneration, consentRevision: 1) { runs.append("before any consent") }
        concentrator.updateConsent(.pending, revision: 1)
        queue.sync {} // the concentrator receives the change
        concentrator.performUnlessCleared(since: export.clearGeneration, consentRevision: 2) { runs.append("lagging") }
        concentrator.performUnlessCleared(since: export.clearGeneration, consentRevision: 1) { runs.append("same revision") }

        XCTAssertEqual(runs, ["same revision"])
    }

    func testWhenConsentReturnsToTheValueTheConcentratorLastReceived_aWriteBeforeItReceivesTheRevocationIsSkipped() {
        // Consent goes from pending to not granted and back to pending, and the write context already
        // reflects both changes while the concentrator has received neither.
        let queue = DispatchQueue(label: "stats-concentrator-tests")
        let concentrator = makeConcentrator(now: 0, initialConsent: .pending, queue: queue)
        concentrator.updateConsent(.pending, revision: 1)
        concentrator.add(.mockWith(startTime: 0, duration: 100))
        let export = concentrator.flushForStorage(now: 0, force: true)

        var runs: [String] = []
        concentrator.performUnlessCleared(since: export.clearGeneration, consentRevision: 3) { runs.append("before revocation is received") }
        concentrator.updateConsent(.notGranted, revision: 2)
        concentrator.updateConsent(.pending, revision: 3)
        queue.sync {} // the concentrator receives both changes
        concentrator.performUnlessCleared(since: export.clearGeneration, consentRevision: 3) { runs.append("after revocation is received") }

        XCTAssertTrue(runs.isEmpty)
    }

    func testWhenAllDataIsCleared_bufferedBucketsAreDroppedAndLaterSpansAreKept() throws {
        let concentrator = makeConcentrator(now: 0)
        concentrator.add(.mockWith(resource: "before", startTime: 0, duration: 100))

        concentrator.clearAllData()
        concentrator.add(.mockWith(resource: "after", startTime: 0, duration: 100))

        let buckets = concentrator.flush(now: 0, force: true)
        XCTAssertEqual(buckets.flatMap(\.stats).map(\.resource), ["after"])
    }

    func testWhenAllDataIsClearedBeforeQueuedSpansAreAggregated_theyAreDropped() throws {
        // Given: spans waiting for a busy queue.
        let queue = DispatchQueue(label: "stats-concentrator-tests")
        let concentrator = makeConcentrator(now: 0, queue: queue)
        let isBusy = DispatchSemaphore(value: 0)
        queue.async { isBusy.wait() }
        concentrator.add(.mockWith(resource: "before", startTime: 0, duration: 100))

        // When
        concentrator.clearAllData()
        concentrator.add(.mockWith(resource: "after", startTime: 0, duration: 100))
        isBusy.signal()

        // Then
        let buckets = concentrator.flush(now: 0, force: true)
        XCTAssertEqual(buckets.flatMap(\.stats).map(\.resource), ["after"])
    }

    func testWhenConsentIsRevokedAndGrantedAgainBeforeQueuedSpansAreAggregated_spansAddedAfterTheGrantAreKept() throws {
        // Given: consent changes waiting for a busy queue.
        let queue = DispatchQueue(label: "stats-concentrator-tests")
        let concentrator = makeConcentrator(now: 0, queue: queue)
        concentrator.updateConsent(.granted, revision: 1)
        let isBusy = DispatchSemaphore(value: 0)
        queue.async { isBusy.wait() }
        concentrator.add(.mockWith(resource: "before revocation", startTime: 0, duration: 100, trackingConsentRevision: 1))

        // When
        concentrator.updateConsent(.notGranted, revision: 2)
        concentrator.add(.mockWith(resource: "while revoked", startTime: 0, duration: 100, trackingConsent: .notGranted, trackingConsentRevision: 2))
        concentrator.updateConsent(.granted, revision: 3)
        concentrator.add(.mockWith(resource: "after grant", startTime: 0, duration: 100, trackingConsentRevision: 3))
        isBusy.signal()

        // Then
        let buckets = concentrator.flush(now: 0, force: true)
        XCTAssertEqual(buckets.flatMap(\.stats).map(\.resource), ["after grant"])
    }

    func testWhenASpanFinishesBeforeTheConcentratorReceivesTheGrant_itsStatsAreWrittenOnceTheGrantIsReceived() {
        for consent in [TrackingConsent.granted, .pending] {
            // Given
            let concentrator = makeConcentrator(now: 0)
            concentrator.updateConsent(.notGranted, revision: 1)

            // When
            concentrator.add(.mockWith(startTime: 0, duration: 100, trackingConsent: consent, trackingConsentRevision: 2))
            let whileGrantIsOnItsWay = concentrator.flushForStorage(now: 0, force: true)
            concentrator.updateConsent(consent, revision: 2)
            let export = concentrator.flushForStorage(now: 0, force: true)

            // Then
            XCTAssertTrue(whileGrantIsOnItsWay.buckets.isEmpty)
            XCTAssertEqual(export.buckets.flatMap(\.stats).map(\.hits), [1])
            var isWritten = false
            concentrator.performUnlessCleared(since: export.clearGeneration, consentRevision: 2) { isWritten = true }
            XCTAssertTrue(isWritten)
        }
    }

    func testWhenTheSameRevocationIsReceivedAgainBeforeTheGrant_spansWrittenUnderTheGrantAreKept() {
        // Given
        let concentrator = makeConcentrator(now: 0)
        concentrator.updateConsent(.notGranted, revision: 1)

        // When
        concentrator.add(.mockWith(startTime: 0, duration: 100, trackingConsentRevision: 2))
        concentrator.updateConsent(.notGranted, revision: 1)
        concentrator.updateConsent(.granted, revision: 2)
        let export = concentrator.flushForStorage(now: 0, force: true)

        // Then
        XCTAssertEqual(export.buckets.flatMap(\.stats).map(\.hits), [1])
        var isWritten = false
        concentrator.performUnlessCleared(since: export.clearGeneration, consentRevision: 2) { isWritten = true }
        XCTAssertTrue(isWritten)
    }

    func testWhenConsentIsGrantedAndRevokedBeforeTheConcentratorReceivesEither_spansWrittenUnderTheGrantAreDropped() {
        // Given
        let concentrator = makeConcentrator(now: 0)
        concentrator.updateConsent(.notGranted, revision: 1)

        // When
        concentrator.add(.mockWith(resource: "under grant", startTime: 0, duration: 100, trackingConsentRevision: 2))
        concentrator.add(.mockWith(resource: "after revocation", startTime: 0, duration: 100, trackingConsent: .notGranted, trackingConsentRevision: 3))
        concentrator.updateConsent(.granted, revision: 2)
        concentrator.updateConsent(.notGranted, revision: 3)
        concentrator.updateConsent(.granted, revision: 4)

        // Then
        XCTAssertTrue(concentrator.flush(now: 0, force: true).isEmpty)
    }

    func testWhenASpanWrittenBeforeARevocationIsAddedAfterConsentIsGrantedAgain_itIsDropped() {
        // Given
        let concentrator = makeConcentrator(now: 0)
        concentrator.updateConsent(.granted, revision: 1)
        concentrator.updateConsent(.notGranted, revision: 2)
        concentrator.updateConsent(.granted, revision: 3)

        // When
        concentrator.add(.mockWith(resource: "before revocation", startTime: 0, duration: 100, trackingConsentRevision: 1))
        concentrator.add(.mockWith(resource: "after grant", startTime: 0, duration: 100, trackingConsentRevision: 3))

        // Then
        let buckets = concentrator.flush(now: 0, force: true)
        XCTAssertEqual(buckets.flatMap(\.stats).map(\.resource), ["after grant"])
    }

    func testWhenASpanWrittenWhileConsentIsNotGrantedIsAddedAfterTheGrantIsReceived_itIsDropped() {
        // Given
        let concentrator = makeConcentrator(now: 0, initialConsent: .notGranted)
        concentrator.updateConsent(.granted, revision: 1)

        // When
        concentrator.add(.mockWith(startTime: 0, duration: 100, trackingConsent: .notGranted, trackingConsentRevision: 0))

        // Then
        XCTAssertTrue(concentrator.flush(now: 0, force: true).isEmpty)
    }

    func testWhileTheQueueIsBusy_clearingDataAndCheckingAWriteDoNotWaitForIt() {
        // Given: an export, and a queue busy as if exporting another one.
        let queue = DispatchQueue(label: "stats-concentrator-tests")
        let concentrator = makeConcentrator(now: 0, queue: queue)
        concentrator.updateConsent(.granted, revision: 1)
        concentrator.add(.mockWith(startTime: 0, duration: 100))
        let export = concentrator.flushForStorage(now: 0, force: true)
        let isBusy = DispatchSemaphore(value: 0)
        queue.async { isBusy.wait() }
        defer { isBusy.signal() }

        // When
        var runs: [String] = []
        let didReturn = expectation(description: "Clearing and checking writes return while the queue is busy")
        DispatchQueue.global().async {
            concentrator.performUnlessCleared(since: export.clearGeneration, consentRevision: 1) { runs.append("before clear") }
            concentrator.clearAllData()
            concentrator.performUnlessCleared(since: export.clearGeneration, consentRevision: 1) { runs.append("after clear") }
            didReturn.fulfill()
        }

        // Then
        wait(for: [didReturn], timeout: 5)
        XCTAssertEqual(runs, ["before clear"])
    }

    // MARK: - Sudden Termination

    func testWhenStatsAreBuffered_suddenTerminationStaysDisabledUntilEveryBucketIsFlushed() {
        // Given
        let suddenTermination = SuddenTerminationControlMock()
        let concentrator = makeConcentrator(now: 0, suddenTermination: suddenTermination)
        concentrator.add(makeEligibleSnapshot(), now: 0)

        // When
        _ = concentrator.flush(now: 0, force: false)
        let isDisabledWhileBuffered = suddenTermination.isDisabled
        _ = concentrator.flush(now: 0, force: true)

        // Then
        XCTAssertTrue(isDisabledWhileBuffered)
        XCTAssertEqual(suddenTermination.disableCount, 0)
    }

    func testWhenAllDataIsCleared_suddenTerminationIsEnabled() {
        // Given
        let suddenTermination = SuddenTerminationControlMock()
        let queue = DispatchQueue(label: "stats-concentrator-tests")
        let concentrator = makeConcentrator(now: 0, suddenTermination: suddenTermination, queue: queue)
        concentrator.add(makeEligibleSnapshot(), now: 0)

        // When
        concentrator.clearAllData()
        queue.sync {}

        // Then
        XCTAssertEqual(suddenTermination.disableCount, 0)
    }

    func testWhenConsentIsNotGranted_spansDoNotDisableSuddenTermination() {
        // Given
        let suddenTermination = SuddenTerminationControlMock()
        let concentrator = makeConcentrator(now: 0, initialConsent: .notGranted, suddenTermination: suddenTermination)

        // When
        concentrator.add(makeEligibleSnapshot(trackingConsent: .notGranted), now: 0)
        _ = concentrator.flush(now: 0, force: false)

        // Then
        XCTAssertEqual(suddenTermination.disableCount, 0)
    }

    // MARK: - Eligibility

    func testTopLevelSpanIsEligible() {
        let snapshot = SpanSnapshot.mockWith(spanKind: nil, isTopLevel: true, isMeasured: false)
        XCTAssertTrue(StatsConcentrator.isEligible(snapshot))
    }

    func testMeasuredSpanIsEligible() {
        let snapshot = SpanSnapshot.mockWith(spanKind: nil, isTopLevel: false, isMeasured: true)
        XCTAssertTrue(StatsConcentrator.isEligible(snapshot))
    }

    func testServerSpanKindIsEligible() {
        let snapshot = SpanSnapshot.mockWith(spanKind: "server", isTopLevel: false, isMeasured: false)
        XCTAssertTrue(StatsConcentrator.isEligible(snapshot))
    }

    func testConsumerSpanKindIsEligible() {
        let snapshot = SpanSnapshot.mockWith(spanKind: "consumer", isTopLevel: false, isMeasured: false)
        XCTAssertTrue(StatsConcentrator.isEligible(snapshot))
    }

    func testClientSpanKindIsEligible() {
        let snapshot = SpanSnapshot.mockWith(spanKind: "client", isTopLevel: false, isMeasured: false)
        XCTAssertTrue(StatsConcentrator.isEligible(snapshot))
    }

    func testProducerSpanKindIsEligible() {
        let snapshot = SpanSnapshot.mockWith(spanKind: "producer", isTopLevel: false, isMeasured: false)
        XCTAssertTrue(StatsConcentrator.isEligible(snapshot))
    }

    func testSpanKindIsCaseInsensitive() {
        let snapshot = SpanSnapshot.mockWith(spanKind: "SERVER", isTopLevel: false, isMeasured: false)
        XCTAssertTrue(StatsConcentrator.isEligible(snapshot))
    }

    func testInternalSpanKindIsNotEligible() {
        let snapshot = SpanSnapshot.mockWith(spanKind: "internal", isTopLevel: false, isMeasured: false)
        XCTAssertFalse(StatsConcentrator.isEligible(snapshot))
    }

    func testNilSpanKindAndNotTopLevelOrMeasuredIsNotEligible() {
        let snapshot = SpanSnapshot.mockWith(spanKind: nil, isTopLevel: false, isMeasured: false)
        XCTAssertFalse(StatsConcentrator.isEligible(snapshot))
    }

    // MARK: - Aggregation

    func testIneligibleSpansAreDiscarded() {
        let concentrator = makeConcentrator(now: 0)
        let snapshot = SpanSnapshot.mockWith(
            startTime: 0,
            duration: 5_000_000_000,
            isTopLevel: false,
            isMeasured: false
        )

        concentrator.add(snapshot)
        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertTrue(buckets.isEmpty)
    }

    func testSingleSpanProducesOneGroupInOneBucket() throws {
        let concentrator = makeConcentrator(now: 0)

        let snapshot = SpanSnapshot.mockWith(
            service: "web",
            operationName: "http.request",
            resource: "GET /api",
            startTime: 1_000_000_000,
            duration: 2_000_000_000,
            isTopLevel: true
        )

        concentrator.add(snapshot)
        let buckets = concentrator.flush(now: 100_000_000_000, force: true)

        XCTAssertEqual(buckets.count, 1)
        let bucket = try XCTUnwrap(buckets.first)
        XCTAssertEqual(bucket.stats.count, 1)

        let stats = try XCTUnwrap(bucket.stats.first)
        XCTAssertEqual(stats.service, "web")
        XCTAssertEqual(stats.name, "http.request")
        XCTAssertEqual(stats.resource, "GET /api")
        XCTAssertEqual(stats.hits, 1)
        XCTAssertEqual(stats.errors, 0)
        XCTAssertEqual(stats.topLevelHits, 1)
    }

    func testMultipleSpansWithSameKeyAggregateIntoOneGroup() throws {
        let concentrator = makeConcentrator(now: 0)

        for i in 0..<5 {
            let snapshot = SpanSnapshot.mockWith(
                spanID: SpanID(rawValue: UInt64(i + 1)),
                service: "web",
                operationName: "http.request",
                resource: "GET /api",
                startTime: UInt64(i) * 1_000_000_000,
                duration: 500_000_000,
                isTopLevel: true
            )
            concentrator.add(snapshot)
        }

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertEqual(buckets.count, 1)

        let stats = try XCTUnwrap(buckets.first?.stats.first)
        XCTAssertEqual(stats.hits, 5)
        XCTAssertEqual(stats.topLevelHits, 5)
    }

    func testDifferentServicesProduceSeparateGroups() {
        let concentrator = makeConcentrator(now: 0)

        concentrator.add(SpanSnapshot.mockWith(
            service: "web",
            operationName: "request",
            resource: "GET /",
            startTime: 1_000_000_000,
            duration: 1_000_000_000,
            isTopLevel: true
        ))
        concentrator.add(SpanSnapshot.mockWith(
            service: "api",
            operationName: "request",
            resource: "GET /",
            startTime: 1_000_000_000,
            duration: 1_000_000_000,
            isTopLevel: true
        ))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertEqual(buckets.count, 1)
        XCTAssertEqual(buckets.first?.stats.count, 2)
    }

    func testErrorSpansIncrementErrorCount() throws {
        let concentrator = makeConcentrator(now: 0)

        concentrator.add(SpanSnapshot.mockWith(
            isError: true,
            startTime: 1_000_000_000,
            duration: 1_000_000_000,
            isTopLevel: true
        ))
        concentrator.add(SpanSnapshot.mockWith(
            spanID: SpanID(rawValue: 2),
            isError: false,
            startTime: 1_000_000_000,
            duration: 1_000_000_000,
            isTopLevel: true
        ))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        let stats = try XCTUnwrap(buckets.first?.stats.first)
        XCTAssertEqual(stats.hits, 2)
        XCTAssertEqual(stats.errors, 1)
    }

    func testDurationIsAccumulatedAcrossSpans() throws {
        let concentrator = makeConcentrator(now: 0)

        concentrator.add(SpanSnapshot.mockWith(
            startTime: 0,
            duration: 3_000_000_000,
            isTopLevel: true
        ))
        concentrator.add(SpanSnapshot.mockWith(
            spanID: SpanID(rawValue: 2),
            startTime: 0,
            duration: 7_000_000_000,
            isTopLevel: true
        ))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        let stats = try XCTUnwrap(buckets.first?.stats.first)
        XCTAssertEqual(stats.duration, 10_000_000_000)
    }

    func testNonTopLevelSpanDoesNotIncrementTopLevelHits() throws {
        let concentrator = makeConcentrator(now: 0)

        concentrator.add(SpanSnapshot.mockWith(
            parentSpanID: SpanID(rawValue: 99),
            startTime: 0,
            duration: 1_000_000_000,
            isTopLevel: false,
            isMeasured: true
        ))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        let stats = try XCTUnwrap(buckets.first?.stats.first)
        XCTAssertEqual(stats.hits, 1)
        XCTAssertEqual(stats.topLevelHits, 0)
    }

    // MARK: - Time Bucketing

    func testSpansAreAssignedToBucketByEndTime() {
        let concentrator = makeConcentrator(now: 0)

        // End time = 5s (bucket 0s)
        concentrator.add(SpanSnapshot.mockWith(
            spanID: SpanID(rawValue: 1),
            startTime: 0,
            duration: 5_000_000_000,
            isTopLevel: true
        ))
        // End time = 15s (bucket 10s)
        concentrator.add(SpanSnapshot.mockWith(
            spanID: SpanID(rawValue: 2),
            startTime: 5_000_000_000,
            duration: 10_000_000_000,
            isTopLevel: true
        ))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertEqual(buckets.count, 2)

        let sortedBuckets = buckets.sorted { $0.start < $1.start }
        XCTAssertEqual(sortedBuckets.first?.start, 0)
        XCTAssertEqual(sortedBuckets.last?.start, 10_000_000_000)
    }

    func testBucketAlignment() {
        XCTAssertEqual(
            StatsConcentrator.alignTimestamp(15_500_000_000, bucketDuration: 10_000_000_000),
            10_000_000_000
        )
        XCTAssertEqual(
            StatsConcentrator.alignTimestamp(10_000_000_000, bucketDuration: 10_000_000_000),
            10_000_000_000
        )
        XCTAssertEqual(
            StatsConcentrator.alignTimestamp(9_999_999_999, bucketDuration: 10_000_000_000),
            0
        )
    }

    // MARK: - Flushing

    func testFlushOnlyReturnsCompletedBuckets() {
        let concentrator = makeConcentrator(now: 0)

        // Span ending at 5s goes into bucket 0s
        concentrator.add(SpanSnapshot.mockWith(
            spanID: SpanID(rawValue: 1),
            startTime: 0,
            duration: 5_000_000_000,
            isTopLevel: true
        ))

        // Span ending at 25s goes into bucket 20s
        concentrator.add(SpanSnapshot.mockWith(
            spanID: SpanID(rawValue: 2),
            startTime: 20_000_000_000,
            duration: 5_000_000_000,
            isTopLevel: true
        ))

        // At t=15s, cutoff = 15 - 20 = -5 (negative). No buckets are old enough.
        let earlyBuckets = concentrator.flush(now: 15_000_000_000, force: false)
        XCTAssertEqual(earlyBuckets.count, 0)

        // At t=25s, cutoff = 25 - 20 = 5. Bucket 0s (ts=0 <= 5) is flushed.
        // Bucket 20s (ts=20 > 5) stays.
        let midBuckets = concentrator.flush(now: 25_000_000_000, force: false)
        XCTAssertEqual(midBuckets.count, 1)
        XCTAssertEqual(midBuckets.first?.start, 0)

        // At t=45s, cutoff = 45 - 20 = 25. Bucket 20s (ts=20 <= 25) is flushed.
        let lateBuckets = concentrator.flush(now: 45_000_000_000, force: false)
        XCTAssertEqual(lateBuckets.count, 1)
        XCTAssertEqual(lateBuckets.first?.start, 20_000_000_000)
    }

    func testForceFlushReturnsAllBuckets() {
        let concentrator = makeConcentrator(now: 0)

        concentrator.add(SpanSnapshot.mockWith(
            spanID: SpanID(rawValue: 1),
            startTime: 0,
            duration: 1_000_000_000,
            isTopLevel: true
        ))
        concentrator.add(SpanSnapshot.mockWith(
            spanID: SpanID(rawValue: 2),
            startTime: 90_000_000_000,
            duration: 1_000_000_000,
            isTopLevel: true
        ))

        let buckets = concentrator.flush(now: 91_000_000_000, force: true)
        XCTAssertEqual(buckets.count, 2)
    }

    func testFlushRemovesBucketsFromConcentrator() {
        let concentrator = makeConcentrator(now: 0)

        concentrator.add(SpanSnapshot.mockWith(
            startTime: 0,
            duration: 1_000_000_000,
            isTopLevel: true
        ))

        let first = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertEqual(first.count, 1)

        let second = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertTrue(second.isEmpty)
    }

    func testFlushWithNoSpansReturnsEmpty() {
        let concentrator = makeConcentrator(now: 0)
        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertTrue(buckets.isEmpty)
    }

    // MARK: - Oldest Timestamp

    func testSpansOlderThanOldestTsGoToOldestBucket() {
        let now: Nanoseconds = 50_000_000_000
        let concentrator = makeConcentrator(now: now)

        // Flush to advance oldestTs
        _ = concentrator.flush(now: 80_000_000_000, force: false)

        // Add a span with end time well in the past
        concentrator.add(SpanSnapshot.mockWith(
            startTime: 0,
            duration: 1_000_000_000,
            isTopLevel: true
        ))

        let buckets = concentrator.flush(now: 200_000_000_000, force: true)
        XCTAssertEqual(buckets.count, 1)
    }

    // MARK: - Aggregation Key

    func testDifferentResourcesProduceSeparateGroups() {
        let concentrator = makeConcentrator(now: 0)

        concentrator.add(SpanSnapshot.mockWith(
            spanID: SpanID(rawValue: 1),
            resource: "GET /users",
            startTime: 0,
            duration: 1_000_000_000,
            isTopLevel: true
        ))
        concentrator.add(SpanSnapshot.mockWith(
            spanID: SpanID(rawValue: 2),
            resource: "POST /users",
            startTime: 0,
            duration: 1_000_000_000,
            isTopLevel: true
        ))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertEqual(buckets.first?.stats.count, 2)
    }

    func testDifferentHTTPStatusCodesProduceSeparateGroups() {
        let concentrator = makeConcentrator(now: 0)

        concentrator.add(SpanSnapshot.mockWith(
            spanID: SpanID(rawValue: 1),
            httpStatusCode: 200,
            startTime: 0,
            duration: 1_000_000_000,
            isTopLevel: true
        ))
        concentrator.add(SpanSnapshot.mockWith(
            spanID: SpanID(rawValue: 2),
            httpStatusCode: 404,
            startTime: 0,
            duration: 1_000_000_000,
            isTopLevel: true
        ))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertEqual(buckets.first?.stats.count, 2)
    }

    func testIsTraceRootDerivedFromParentSpanID() throws {
        let concentrator = makeConcentrator(now: 0)

        // Root span (no parent)
        concentrator.add(SpanSnapshot.mockWith(
            spanID: SpanID(rawValue: 1),
            parentSpanID: nil,
            startTime: 0,
            duration: 1_000_000_000,
            isTopLevel: true
        ))
        // Child span (has parent)
        concentrator.add(SpanSnapshot.mockWith(
            spanID: SpanID(rawValue: 2),
            parentSpanID: SpanID(rawValue: 1),
            startTime: 0,
            duration: 1_000_000_000,
            isTopLevel: true
        ))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        let stats = try XCTUnwrap(buckets.first).stats
        XCTAssertEqual(stats.count, 2)

        let root = stats.first { $0.isTraceRoot == .true }
        let child = stats.first { $0.isTraceRoot == .false }
        XCTAssertNotNil(root)
        XCTAssertNotNil(child)
    }

    // MARK: - Peer Tags

    func testPeerTagsIncludedForClientSpanKind() throws {
        let concentrator = makeConcentrator(now: 0, peerTagKeys: ["peer.service", "out.host"])

        concentrator.add(SpanSnapshot.mockWith(
            spanKind: "client",
            startTime: 0,
            duration: 1_000_000_000,
            isTopLevel: false,
            isMeasured: false,
            peerTags: ["peer.service": "downstream-svc", "out.host": "db.example.com"]
        ))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        let stats = try XCTUnwrap(buckets.first?.stats.first)
        XCTAssertEqual(stats.peerTags.count, 2)
        XCTAssertTrue(stats.peerTags.contains("peer.service:downstream-svc"))
        XCTAssertTrue(stats.peerTags.contains("out.host:db.example.com"))
    }

    func testPeerTagsNotIncludedForServerSpanKind() throws {
        let concentrator = makeConcentrator(now: 0, peerTagKeys: ["peer.service"])

        concentrator.add(SpanSnapshot.mockWith(
            spanKind: "server",
            startTime: 0,
            duration: 1_000_000_000,
            isTopLevel: false,
            isMeasured: false,
            peerTags: ["peer.service": "downstream-svc"]
        ))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        let stats = try XCTUnwrap(buckets.first?.stats.first)
        XCTAssertTrue(stats.peerTags.isEmpty)
    }

    func testPeerTagsIncludedForProducerSpanKind() throws {
        let concentrator = makeConcentrator(now: 0, peerTagKeys: ["peer.service"])

        concentrator.add(SpanSnapshot.mockWith(
            spanKind: "producer",
            startTime: 0,
            duration: 1_000_000_000,
            isTopLevel: false,
            isMeasured: false,
            peerTags: ["peer.service": "msg-queue"]
        ))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        let stats = try XCTUnwrap(buckets.first?.stats.first)
        XCTAssertTrue(stats.peerTags.contains("peer.service:msg-queue"))
    }

    // MARK: - FNV-64a Hash

    func testFNV64aEmptyReturnsZero() {
        XCTAssertEqual(StatsUtils.fnv64a([]), 0)
    }

    func testFNV64aDeterministic() {
        let tags = ["peer.service:web", "out.host:db.local"]
        let hash1 = StatsUtils.fnv64a(tags)
        let hash2 = StatsUtils.fnv64a(tags)
        XCTAssertEqual(hash1, hash2)
    }

    func testFNV64aSortsTags() {
        let hash1 = StatsUtils.fnv64a(["b:2", "a:1"])
        let hash2 = StatsUtils.fnv64a(["a:1", "b:2"])
        XCTAssertEqual(hash1, hash2)
    }

    func testFNV64aDifferentTagsProduceDifferentHash() {
        let hash1 = StatsUtils.fnv64a(["a:1"])
        let hash2 = StatsUtils.fnv64a(["b:2"])
        XCTAssertNotEqual(hash1, hash2)
    }

    func testGivenSpansFromTwoVersionsInOneWindow_whenFlushing_itExportsOneBucketPerVersion() throws {
        let concentrator = makeConcentrator(now: 0)
        concentrator.add(.mockWith(startTime: 1_000_000_000, duration: 1_000_000, isTopLevel: true, deployment: .mockWith(version: "1.0.0")))
        concentrator.add(.mockWith(startTime: 2_000_000_000, duration: 1_000_000, isTopLevel: true, deployment: .mockWith(version: "2.0.0")))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)

        XCTAssertEqual(buckets.count, 2, "Each version gets its own bucket")
        XCTAssertEqual(Set(buckets.map(\.start)).count, 1, "Both buckets cover the same time window")
        let bucketsByVersion = Dictionary(uniqueKeysWithValues: buckets.map { ($0.version, $0) })
        for version in ["1.0.0", "2.0.0"] {
            let bucket = try XCTUnwrap(bucketsByVersion[version], "No bucket for \(version)")
            XCTAssertEqual(bucket.stats.map(\.hits).reduce(0, +), 1, "\(version) counts only its own span")
            XCTAssertEqual(bucket.env, "test-env")
            XCTAssertEqual(bucket.service, "test-app")
        }
    }

    // MARK: - Stochastic Rounding

    func testStochasticRoundIntegerValues() {
        XCTAssertEqual(StatsUtils.stochasticRound(5.0), 5)
        XCTAssertEqual(StatsUtils.stochasticRound(0.0), 0)
        XCTAssertEqual(StatsUtils.stochasticRound(100.0), 100)
    }

    func testStochasticRoundSaturatesValuesOutsideTheUInt64Range() {
        // `Double(UInt64.max)` rounds up to exactly 2^64, the first value `UInt64` cannot hold.
        XCTAssertEqual(StatsUtils.stochasticRound(Double(UInt64.max)), .max)
        XCTAssertEqual(StatsUtils.stochasticRound(1e30), .max)
        XCTAssertEqual(StatsUtils.stochasticRound(.infinity), .max)
        XCTAssertEqual(StatsUtils.stochasticRound(-1), 0)
        XCTAssertEqual(StatsUtils.stochasticRound(.nan), 0)
        // The largest `Double` below 2^64 still converts exactly.
        XCTAssertEqual(StatsUtils.stochasticRound(18_446_744_073_709_549_568), 18_446_744_073_709_549_568)
    }

    // MARK: - Future Timestamps

    func testWhenSpansEndInManyFutureWindows_theyAreKeptInTheWindowAfterNow() {
        let concentrator = makeConcentrator(now: 0)
        let window = StatsConcentrator.defaultBucketDuration

        for index: UInt64 in 0..<1_000 {
            concentrator.add(.mockWith(startTime: index * window, duration: 100, isTopLevel: true), now: 0)
        }

        let buckets = concentrator.flush(now: 0, force: true)
        XCTAssertEqual(buckets.map(\.start).sorted(), [0, window])
        XCTAssertEqual(buckets.flatMap(\.stats).reduce(0) { $0 + $1.hits }, 1_000)
    }

    func testWhenNoFlushRanForALongTime_aSpanEndingNowKeepsItsWindow() {
        // For example, after the app was suspended for an hour.
        let concentrator = makeConcentrator(now: 0)
        let hour: UInt64 = 3_600_000_000_000

        concentrator.add(.mockWith(startTime: hour, duration: 100, isTopLevel: true), now: hour)

        XCTAssertEqual(concentrator.flush(now: hour, force: true).map(\.start), [hour])
    }

    // MARK: - Saturated Timestamps

    func testGivenSaturatedStartTime_whenAddingSpan_itAggregatesItWithoutOverflowing() throws {
        // A start time that saturated to `UInt64.max`, for example `Date.distantFuture`, plus any
        // positive duration overflows when computing the span's end time.
        let concentrator = makeConcentrator(now: 0)

        concentrator.add(.mockWith(startTime: .max, duration: 1_000_000_000, isTopLevel: true))
        let buckets = concentrator.flush(now: 100_000_000_000, force: true)

        let stats = try XCTUnwrap(buckets.first?.stats.first)
        XCTAssertEqual(stats.hits, 1)
    }

    func testGivenSaturatedDuration_whenFlushing_itSaturatesTheGroupDuration() throws {
        // A duration that saturated to `UInt64.max`, for example a span started at `Date.distantPast`,
        // is summed as exactly 2^64 and used to overflow when the group is exported.
        let concentrator = makeConcentrator(now: 0)

        concentrator.add(.mockWith(startTime: 0, duration: .max, isTopLevel: true))
        let buckets = concentrator.flush(now: 100_000_000_000, force: true)

        let stats = try XCTUnwrap(buckets.first?.stats.first)
        XCTAssertEqual(stats.hits, 1)
        XCTAssertEqual(stats.duration, .max)
    }

    // MARK: - Exported Bucket Structure

    func testExportedBucketContainsBucketDuration() {
        let concentrator = makeConcentrator(now: 0)

        concentrator.add(SpanSnapshot.mockWith(
            startTime: 0,
            duration: 1_000_000_000,
            isTopLevel: true
        ))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertEqual(buckets.first?.duration, bucketDuration)
    }

    // MARK: - Latency Sketches

    func testOkSpanPopulatesOkSummaryNotErrorSummary() throws {
        let concentrator = makeConcentrator(now: 0)

        concentrator.add(SpanSnapshot.mockWith(
            isError: false,
            startTime: 0,
            duration: 1_000_000_000, // 1s
            isTopLevel: true
        ))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        let stats = try XCTUnwrap(buckets.first?.stats.first)

        // An empty DDSketch encodes only the mapping field (11 bytes); a sketch
        // that has recorded at least one value also encodes a positive store.
        // The ok summary must therefore be longer than the empty (mapping-only)
        // baseline, and the error summary must be exactly the baseline.
        let emptySketchBytes = DDSketch.makeForStats().toProtoBytes()
        XCTAssertGreaterThan(stats.okSummary.count, emptySketchBytes.count)
        XCTAssertEqual(stats.errorSummary, emptySketchBytes)
    }

    func testErrorSpanPopulatesErrorSummaryNotOkSummary() throws {
        let concentrator = makeConcentrator(now: 0)

        concentrator.add(SpanSnapshot.mockWith(
            isError: true,
            startTime: 0,
            duration: 1_000_000_000,
            isTopLevel: true
        ))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        let stats = try XCTUnwrap(buckets.first?.stats.first)

        let emptySketchBytes = DDSketch.makeForStats().toProtoBytes()
        XCTAssertEqual(stats.okSummary, emptySketchBytes)
        XCTAssertGreaterThan(stats.errorSummary.count, emptySketchBytes.count)
    }

    func testMixedOkAndErrorSpans_populateBothSummaries() throws {
        let concentrator = makeConcentrator(now: 0)

        // Two ok spans + one error span, all into the same aggregation group.
        for _ in 0..<2 {
            concentrator.add(SpanSnapshot.mockWith(
                isError: false,
                startTime: 0,
                duration: 500_000_000, // 0.5s
                isTopLevel: true
            ))
        }
        concentrator.add(SpanSnapshot.mockWith(
            isError: true,
            startTime: 0,
            duration: 2_000_000_000, // 2s
            isTopLevel: true
        ))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertEqual(buckets.count, 1)
        let stats = try XCTUnwrap(buckets.first?.stats.first)

        XCTAssertEqual(stats.hits, 3)
        XCTAssertEqual(stats.errors, 1)

        // Both sketches contain values now, so both must exceed the empty baseline.
        let emptySketchBytes = DDSketch.makeForStats().toProtoBytes()
        XCTAssertGreaterThan(stats.okSummary.count, emptySketchBytes.count)
        XCTAssertGreaterThan(stats.errorSummary.count, emptySketchBytes.count)
    }

    func testIneligibleSpansDoNotContributeToSummaries() {
        let concentrator = makeConcentrator(now: 0)

        // Ineligible (not top-level, not measured, no qualifying span_kind).
        concentrator.add(SpanSnapshot.mockWith(
            isError: false,
            startTime: 0,
            duration: 1_000_000_000,
            isTopLevel: false,
            isMeasured: false
        ))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertTrue(buckets.isEmpty, "ineligible spans must not produce any group")
    }

    /// Fixture-style cross-check: the bytes emitted for a populated `okSummary` are
    /// exactly what a `DDSketch` built independently from the same input produces.
    /// Catches any future regression where the wiring stops feeding the sketch the
    /// raw `Double(duration)` we expect.
    func testOkSummaryBytesMatchIndependentlyBuiltSketch() throws {
        let concentrator = makeConcentrator(now: 0)
        let durations: [Nanoseconds] = [100_000_000, 250_000_000, 1_000_000_000, 2_500_000_000]

        for duration in durations {
            concentrator.add(SpanSnapshot.mockWith(
                isError: false,
                startTime: 0,
                duration: duration,
                isTopLevel: true
            ))
        }

        var reference = DDSketch.makeForStats()
        for duration in durations {
            reference.add(Double(duration))
        }

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        let stats = try XCTUnwrap(buckets.first?.stats.first)
        XCTAssertEqual(stats.okSummary, reference.toProtoBytes())
    }

    /// Two spans with different resources land in two distinct aggregation groups.
    /// Each group's sketch must reflect only its own span's duration, not the other's.
    func testDistinctAggregationKeysGetIndependentSketches() throws {
        let concentrator = makeConcentrator(now: 0)

        concentrator.add(SpanSnapshot.mockWith(
            resource: "GET /a",
            isError: false,
            startTime: 0,
            duration: 100_000_000,
            isTopLevel: true
        ))
        concentrator.add(SpanSnapshot.mockWith(
            resource: "GET /b",
            isError: false,
            startTime: 0,
            duration: 2_000_000_000,
            isTopLevel: true
        ))

        var sketchA = DDSketch.makeForStats()
        sketchA.add(100_000_000)
        var sketchB = DDSketch.makeForStats()
        sketchB.add(2_000_000_000)

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertEqual(buckets.count, 1)
        let allStats = try XCTUnwrap(buckets.first).stats
        XCTAssertEqual(allStats.count, 2)

        let statsByResource = Dictionary(uniqueKeysWithValues: allStats.map { ($0.resource, $0) })
        XCTAssertEqual(statsByResource["GET /a"]?.okSummary, sketchA.toProtoBytes())
        XCTAssertEqual(statsByResource["GET /b"]?.okSummary, sketchB.toProtoBytes())
    }

    // MARK: - Thread Safety

    func testConcurrentAddAndFlush() {
        let concentrator = makeConcentrator(now: 0)
        let iterations = 1_000
        let expectation = XCTestExpectation(description: "concurrent operations")
        expectation.expectedFulfillmentCount = iterations + 1

        for i in 0..<iterations {
            DispatchQueue.global().async {
                concentrator.add(SpanSnapshot.mockWith(
                    spanID: SpanID(rawValue: UInt64(i + 1)),
                    startTime: UInt64(i) * 1_000_000,
                    duration: 500_000,
                    isTopLevel: true
                ))
                expectation.fulfill()
            }
        }

        DispatchQueue.global().async {
            _ = concentrator.flush(now: 100_000_000_000, force: true)
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 10)
    }

    // MARK: - Service Source Passthrough

    func testServiceSourceIncludedInExportedStats() {
        let concentrator = makeConcentrator(now: 0)

        concentrator.add(SpanSnapshot.mockWith(
            startTime: 0,
            duration: 1_000_000_000,
            isTopLevel: true,
            serviceSource: "m"
        ))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertEqual(buckets.first?.stats.first?.serviceSource, "m")
    }

    // MARK: - Synthetics

    func testSyntheticsAlwaysFalseForMobile() {
        let concentrator = makeConcentrator(now: 0)

        concentrator.add(SpanSnapshot.mockWith(
            startTime: 0,
            duration: 1_000_000_000,
            isTopLevel: true
        ))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertEqual(buckets.first?.stats.first?.synthetics, false)
    }

    // MARK: - Span Type Passthrough

    func testSpanTypeIncludedInExportedStats() {
        let concentrator = makeConcentrator(now: 0)

        concentrator.add(SpanSnapshot.mockWith(
            type: "http",
            startTime: 0,
            duration: 1_000_000_000,
            isTopLevel: true
        ))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertEqual(buckets.first?.stats.first?.type, "http")
    }

    // MARK: - Consent

    func testWhenInitialConsentIsNotGranted_itDropsAllSpans() {
        let concentrator = makeConcentrator(now: 0, initialConsent: .notGranted)

        concentrator.add(makeEligibleSnapshot(trackingConsent: .notGranted))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertTrue(buckets.isEmpty)
    }

    func testWhenInitialConsentIsPending_itAggregatesSpans() {
        let concentrator = makeConcentrator(now: 0, initialConsent: .pending)

        concentrator.add(makeEligibleSnapshot())

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertEqual(buckets.count, 1)
    }

    func testWhenConsentIsRevoked_itDiscardsBufferedData() {
        let concentrator = makeConcentrator(now: 0, initialConsent: .granted)
        concentrator.add(makeEligibleSnapshot())

        // Revoke, then re-grant: the buffered span must stay dropped, proving the buffer was
        // discarded on revocation rather than merely gated while not granted.
        concentrator.updateConsent(.notGranted)
        concentrator.updateConsent(.granted)

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertTrue(buckets.isEmpty)
    }

    func testWhenConsentRevoked_itDropsSpansRecordedAfterRevocation() {
        let concentrator = makeConcentrator(now: 0, initialConsent: .granted)

        concentrator.updateConsent(.notGranted)
        concentrator.add(makeEligibleSnapshot(trackingConsent: .notGranted))

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertTrue(buckets.isEmpty)
    }

    func testWhenConsentMovesBetweenGrantedAndPending_itKeepsAggregating() {
        let concentrator = makeConcentrator(now: 0, initialConsent: .granted)
        concentrator.add(makeEligibleSnapshot())

        // Both are recording states, so neither transition should drop the buffered span.
        concentrator.updateConsent(.pending)
        concentrator.updateConsent(.granted)

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertEqual(buckets.count, 1)
        XCTAssertEqual(buckets.first?.stats.first?.hits, 1)
    }

    func testWhenConsentIsGrantedAfterNotGranted_itResumesAggregating() {
        let concentrator = makeConcentrator(now: 0, initialConsent: .notGranted)

        concentrator.updateConsent(.granted)
        concentrator.add(makeEligibleSnapshot())

        let buckets = concentrator.flush(now: 100_000_000_000, force: true)
        XCTAssertEqual(buckets.count, 1)
    }
}

private extension StatsConcentrator {
    /// Delivers a consent change whose revision the test does not write under.
    func updateConsent(_ consent: TrackingConsent) {
        updateConsent(consent, revision: 0)
    }
}

extension StatsConcentrator {
    /// Records a snapshot at the time it ends, which never moves it to another window.
    func add(_ snapshot: SpanSnapshot) {
        let (end, didOverflow) = snapshot.startTime.addingReportingOverflow(snapshot.duration)
        add(snapshot, now: didOverflow ? .max : end)
    }
}
