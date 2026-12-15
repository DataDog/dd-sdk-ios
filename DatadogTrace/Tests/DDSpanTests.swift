/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
import DatadogInternal

@testable import DatadogTrace

@MainActor
class DDSpanTests: XCTestCase {
    // MARK: - Sending SpanEvent

    func testWhenSpanIsFinished_itWritesSpanEventToCore() throws {
        let writeSpansExpectation = expectation(description: "write span event")
        let core = PassthroughCoreMock()
        core.onEventWriteContext = { _ in writeSpansExpectation.fulfill() }

        // Given
        let tracer: DatadogTracer = .mockWith(core: core)
        let span = tracer.startSpan(operationName: .mockAny())

        // When
        span.finish()

        // Then
        waitForExpectations(timeout: 0.5, handler: nil)
    }

    // MARK: - Customizing SpanEvents

    func testWhenSettingCustomOperationName_itOverwritesOriginalName() throws {
        let writeSpansExpectation = expectation(description: "write 2 span events")
        writeSpansExpectation.expectedFulfillmentCount = 2
        let core = PassthroughCoreMock()
        core.onEventWriteContext = { _ in writeSpansExpectation.fulfill() }

        // Given
        let defaultOperationName: String = .mockRandom()
        let tracer: DatadogTracer = .mockWith(core: core)
        let defaultSpan = tracer.startSpan(operationName: defaultOperationName)
        let customizedSpan = tracer.startSpan(operationName: defaultOperationName)

        // When
        let customizedOperationName: String = .mockRandom()
        customizedSpan.setOperationName(customizedOperationName)

        // Then
        defaultSpan.finish()
        customizedSpan.finish()

        waitForExpectations(timeout: 0.5, handler: nil)
        let events: [SpanEventsEnvelope] = core.events()
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events[0].spans.first?.operationName, defaultOperationName)
        XCTAssertEqual(events[1].spans.first?.operationName, customizedOperationName)
    }

    func testWhenSettingCustomTags_theyAreMergedWithDefaultTags() throws {
        let writeSpansExpectation = expectation(description: "write 2 span events")
        writeSpansExpectation.expectedFulfillmentCount = 2
        let core = PassthroughCoreMock()
        core.onEventWriteContext = { _ in writeSpansExpectation.fulfill() }

        // Given
        let defaultTags: [String: String] = .mockRandom()
        let tracer: DatadogTracer = .mockWith(core: core)
        let defaultSpan = tracer.startSpan(operationName: .mockAny(), tags: defaultTags)
        let customizedSpan = tracer.startSpan(operationName: .mockAny(), tags: defaultTags)

        // When
        let customTags: [String: String] = .mockRandom()
        customTags.forEach { tagKey, tagValue in
            customizedSpan.setTag(key: tagKey, value: tagValue)
        }

        // Then
        defaultSpan.finish()
        customizedSpan.finish()

        waitForExpectations(timeout: 0.5, handler: nil)
        let events: [SpanEventsEnvelope] = core.events()
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events[0].spans.first?.tags, defaultTags)
        XCTAssertEqual(events[1].spans.first?.tags, defaultTags.merging(customTags) { _, custom in custom })
    }

    func testWhenSettingDictionaryTags_theyAreFlattenedIntoLeafTags() throws {
        let core = PassthroughCoreMock()

        // Given
        let tracer: DatadogTracer = .mockWith(core: core)
        let span = tracer.startSpan(operationName: .mockAny())

        // When
        span.setTag(key: "flat", value: ["foo": "foo-value", "bar": "bar-value"])
        span.setTag(key: "nested", value: ["foo": ["bar": "bar-value"]])
        span.setTag(key: "mixed", value: ["a": "1", "b": 2])
        span.setTag(key: "mixedNested", value: ["a": ["b": 1], "c": "x"])
        span.setTag(key: "collision", value: ["ctx": ["foo": "nested-value"], "ctx.foo": "literal-value"])
        span.finish()

        // Then
        let events: [SpanEventsEnvelope] = core.events()
        XCTAssertEqual(
            events.first?.spans.first?.tags,
            [
                "flat.foo": "foo-value",
                "flat.bar": "bar-value",
                "nested.foo.bar": "bar-value",
                "mixed.a": "1",
                "mixed.b": "2",
                "mixedNested.a.b": "1",
                "mixedNested.c": "x",
                "collision.ctx.foo": "literal-value",
            ]
        )
    }

    func testWhenStartingSpanWithDictionaryTags_theyAreFlattenedIntoLeafTags() throws {
        let core = PassthroughCoreMock()

        // Given
        let tracer: DatadogTracer = .mockWith(
            core: core,
            tags: [
                "global": ["foo": "foo-value"],
                "overridden": ["foo": "foo-value"],
                "globalDotted.foo": "global-value",
                "globalNested": ["foo": "global-value"],
            ]
        )

        // When
        let span = tracer.startSpan(
            operationName: .mockAny(),
            tags: [
                "local": ["foo": ["bar": "bar-value"]],
                "overridden": "local-value",
                "collision": ["foo": "nested-value"],
                "collision.foo": "literal-value",
                "globalDotted": ["foo": "local-value"],
                "globalNested.foo": "local-value",
            ]
        )
        span.finish()

        // Then
        let events: [SpanEventsEnvelope] = core.events()
        XCTAssertEqual(
            events.first?.spans.first?.tags,
            [
                "global.foo": "foo-value",
                "local.foo.bar": "bar-value",
                "overridden": "local-value",
                "collision.foo": "literal-value",
                "globalDotted.foo": "local-value",
                "globalNested.foo": "local-value",
            ]
        )
    }

    func testSettingBaggageItems() {
        // Given
        let span: DDSpan = .mockWith(
            core: PassthroughCoreMock(),
            context: .mockWith(baggageItems: BaggageItems())
        )
        XCTAssertEqual(span.ddContext.baggageItems.all, [:])

        // When
        span.setBaggageItem(key: "foo", value: "bar")
        span.setBaggageItem(key: "bizz", value: "buzz")

        // Then
        XCTAssertEqual(span.baggageItem(withKey: "foo"), "bar")
        XCTAssertEqual(span.baggageItem(withKey: "bizz"), "buzz")
        XCTAssertEqual(span.ddContext.baggageItems.all, ["foo": "bar", "bizz": "buzz"])
    }

    // MARK: - Thread Safety

    func testSpanCanBeSafelyAccessedFromDifferentThreads() throws {
        let writeSpansExpectation = expectation(description: "write span event")
        let core = PassthroughCoreMock()
        core.onEventWriteContext = { _ in writeSpansExpectation.fulfill() }

        // Given
        let tracer: DatadogTracer = .mockWith(core: core)
        let span = tracer.startSpan(operationName: .mockAny())

        // When
        callConcurrently(
            closures: [
                // swiftlint:disable opening_brace
                { span.setTag(key: .mockRandom(), value: "value") },
                { span.setBaggageItem(key: .mockRandom(), value: "value") },
                { _ = span.baggageItem(withKey: .mockRandom()) },
                { _ = span.context.forEachBaggageItem { _, _ in return false } },
                // swiftlint:enable opening_brace
            ],
            iterations: 100
        )

        span.finish()

        // Then
        waitForExpectations(timeout: 2, handler: nil)
        let events: [SpanEventsEnvelope] = core.events()
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].spans.first?.tags.count, 200, "It should contain 200 tags (100 explicit tags + 100 baggage items as tags)")
    }

    // MARK: - Usage

    func testGivenFinishedSpan_whenCallingItsAPI_itPrintsErrors() {
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }

        let core = PassthroughCoreMock(messageReceiver: FeatureMessageReceiverMock())
        let tracer: DatadogTracer = .mockWith(core: core)
        let span = tracer.startSpan(operationName: "the span")
        span.finish()

        let fixtures: [(() -> Void, String)] = [
            ({ span.setOperationName(.mockAny()) },
            "🔥 Calling `setOperationName(_:)` on a finished span (\"the span\") is not allowed."),
            ({ span.setTag(key: .mockAny(), value: 0) },
            "🔥 Calling `setTag(key:value:)` on a finished span (\"the span\") is not allowed."),
            ({ span.setBaggageItem(key: .mockAny(), value: .mockAny()) },
            "🔥 Calling `setBaggageItem(key:value:)` on a finished span (\"the span\") is not allowed."),
            ({ _ = span.baggageItem(withKey: .mockAny()) },
            "🔥 Calling `baggageItem(withKey:)` on a finished span (\"the span\") is not allowed."),
            ({ span.finish(at: .mockAny()) },
            "🔥 Calling `finish(at:)` on a finished span (\"the span\") is not allowed."),
            ({ span.log(fields: [:], timestamp: .mockAny()) },
            "🔥 Calling `log(fields:timestamp:)` on a finished span (\"the span\") is not allowed."),
        ]

        fixtures.forEach { tracerMethod, expectedConsoleWarning in
            tracerMethod()
            XCTAssertEqual(dd.logger.warnLog?.message, expectedConsoleWarning)
        }
    }

    // MARK: Sampling convenience methods

    func testKeepTraceFunctionSetsExpectedSamplingDecision() {
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }

        let core = PassthroughCoreMock(messageReceiver: FeatureMessageReceiverMock())
        let tracer: DatadogTracer = .mockWith(core: core)
        let span = tracer.startSpan(operationName: "the span") as! DDSpan
        let context = span.context as! DDSpanContext

        XCTAssertTrue(context.samplingDecision.samplingPriority == .autoKeep || context.samplingDecision.samplingPriority == .autoDrop)
        XCTAssertEqual(context.samplingDecision.decisionMaker, .agentRate)

        span.keepTrace()

        XCTAssertEqual(context.samplingDecision.samplingPriority, .manualKeep)
        XCTAssertEqual(context.samplingDecision.decisionMaker, .manual)
    }

    func testWhenDictionaryTagIsWrappedInAnyEncodable_itIsFlattened() throws {
        let core = PassthroughCoreMock()

        // Given
        let tracer: DatadogTracer = .mockWith(core: core, tags: ["global": AnyEncodable(["foo": "global-value"])])
        let span = tracer.startSpan(operationName: .mockAny())

        // When
        span.setTag(key: "local", value: AnyEncodable(["foo": "local-value", "count": 2]) as! OTTagValue)
        span.finish()

        // Then
        let events: [SpanEventsEnvelope] = core.events()
        XCTAssertEqual(
            events.first?.spans.first?.tags,
            [
                "global.foo": "global-value",
                "local.foo": "local-value",
                "local.count": "2",
            ]
        )
    }

    func testWhenNestedDictionaryIsWrappedInAnyEncodable_itIsFlattened() throws {
        let core = PassthroughCoreMock()
        let tracer: DatadogTracer = .mockWith(core: core)
        let span = tracer.startSpan(operationName: .mockAny())

        span.setTag(key: "ctx", value: AnyEncodable(["nested": AnyEncodable(["leaf": "value"])]) as! OTTagValue)
        span.finish()

        let events: [SpanEventsEnvelope] = core.events()
        XCTAssertEqual(events.first?.spans.first?.tags, ["ctx.nested.leaf": "value"])
    }

    func testWhenSettingSamplingTagInDictionaryWrappedInAnyEncodable_itSetsSamplingDecision() {
        let core = PassthroughCoreMock(messageReceiver: FeatureMessageReceiverMock())
        let tracer: DatadogTracer = .mockWith(core: core)
        let span = tracer.startSpan(operationName: "the span") as! DDSpan
        let context = span.context as! DDSpanContext

        span.setTag(key: "manual", value: AnyEncodable(["drop": true]) as! OTTagValue)

        XCTAssertEqual(context.samplingDecision.samplingPriority, .manualDrop)
        XCTAssertEqual(context.samplingDecision.decisionMaker, .manual)
    }

    func testWhenSettingDictionaryWithBothSamplingTags_itAppliesThemInKeyOrder() {
        let core = PassthroughCoreMock(messageReceiver: FeatureMessageReceiverMock())
        let tracer: DatadogTracer = .mockWith(core: core)
        let span = tracer.startSpan(operationName: "the span") as! DDSpan
        let context = span.context as! DDSpanContext

        span.setTag(key: "manual", value: ["keep": true, "drop": true])

        XCTAssertEqual(context.samplingDecision.samplingPriority, .manualKeep)
        XCTAssertEqual(context.samplingDecision.decisionMaker, .manual)
    }

    func testDropTraceFunctionSetsExpectedSamplingDecision() {
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }

        let core = PassthroughCoreMock(messageReceiver: FeatureMessageReceiverMock())
        let tracer: DatadogTracer = .mockWith(core: core)
        let span = tracer.startSpan(operationName: "the span") as! DDSpan
        let context = span.context as! DDSpanContext

        XCTAssertTrue(context.samplingDecision.samplingPriority == .autoKeep || context.samplingDecision.samplingPriority == .autoDrop)
        XCTAssertEqual(context.samplingDecision.decisionMaker, .agentRate)

        span.dropTrace()

        XCTAssertEqual(context.samplingDecision.samplingPriority, .manualDrop)
        XCTAssertEqual(context.samplingDecision.decisionMaker, .manual)
    }

    // MARK: - Attribute Encoding Error Handling

    /// These tests use `AnyEncodable` to wrap non-`Encodable` types, simulating real production scenarios.
    /// There are 2 possible use-cases:
    /// - **ObjC APIs** (primary production path): Customers use ObjC APIs like `startSpan(_:tags:)` which accepts `NSDictionary`.
    ///   SDK automatically wraps non-String/URL values in `AnyEncodable`, losing type safety. Telemetry shows this is the dominant error path.
    /// - **Swift APIs with manual wrapping**: Swift API requires `Encodable`, but customers can explicitly wrap non-encodable
    ///   types using `AnyEncodable(value)` to bypass compile-time checks.

    func testWhenMultipleSpanTagsFailToEncode_itSkipsAllMalformedTags() throws {
        // Given
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }

        let core = PassthroughCoreMock()
        let tracer: DatadogTracer = .mockWith(core: core)
        let span = tracer.startSpan(operationName: "test operation")

        // When - test various non-encodable types (closures are most common from telemetry)
        let closure1: (NSArray) -> Void = { _ in }
        let closure2: () -> Void = { }
        span.setTag(key: "valid_tag", value: "test_value")
        span.setTag(key: "onComplete", value: AnyEncodable(closure1) as! OTTagValue)
        span.setTag(key: "callback", value: AnyEncodable(closure2) as! OTTagValue)
        span.setTag(key: "custom_object", value: AnyEncodable(NSObject()) as! OTTagValue)
        span.finish()

        // Then
        let events: [SpanEventsEnvelope] = core.events()
        XCTAssertEqual(events.count, 1)

        let spanEvent = try XCTUnwrap(events.first?.spans.first)

        // Encode to JSON to trigger attribute encoding
        let jsonData = try JSONEncoder().encode(spanEvent)
        let jsonObject = try JSONSerialization.jsonObject(with: jsonData) as! [String: Any]

        // Span sent with only valid tag
        XCTAssertEqual(jsonObject["meta.valid_tag"] as? String, "test_value")
        XCTAssertNil(jsonObject["meta.onComplete"])
        XCTAssertNil(jsonObject["meta.callback"])
        XCTAssertNil(jsonObject["meta.custom_object"])

        // And all errors logged
        XCTAssertEqual(
            dd.logger.errorLogs.filter { $0.message.contains("Failed to encode attribute") }.count,
            3
        )
    }

    // MARK: - EventMapper Invocation Count
    //
    // The `SpanEventMapper` must run at most once per finished span. When client-side stats is
    // enabled, the stats path builds the `SpanEvent` (running the mapper) to derive the snapshot,
    // and the same event is reused for upload when sampled in. Running the mapper twice would
    // amplify any side effects the customer's mapper relies on and would double the per-span cost
    // for high-volume mappers.

    func testWhenStatsEnabled_eventMapperRunsExactlyOnce_forSampledInSpan() {
        let invocations = MapperInvocationCounter()
        let core = PassthroughCoreMock()
        let tracer: DatadogTracer = .mockWith(
            core: core,
            samplingProvider: TracerSamplerProviderMock.mockKeepAll(),
            spanEventBuilder: .mockWith(eventsMapper: invocations.mapper),
            onSpanFinished: { _ in /* stats hook installed */ }
        )

        tracer.startSpan(operationName: .mockAny()).finish()

        XCTAssertEqual(invocations.count, 1)
        let envelopes: [SpanEventsEnvelope] = core.events()
        XCTAssertEqual(envelopes.count, 1, "Sampled-in span should produce one upload")
    }

    func testWhenStatsEnabled_eventMapperRunsExactlyOnce_forSampledOutSpan() {
        let invocations = MapperInvocationCounter()
        let core = PassthroughCoreMock()
        let capture = SpanSnapshotCapture()
        let tracer: DatadogTracer = .mockWith(
            core: core,
            samplingProvider: TracerSamplerProviderMock.mockRejectAll(),
            spanEventBuilder: .mockWith(eventsMapper: invocations.mapper),
            onSpanFinished: capture.capture
        )

        tracer.startSpan(operationName: .mockAny()).finish()

        XCTAssertEqual(invocations.count, 1, "Mapper must run for the snapshot even when sampled out")
        XCTAssertNotNil(capture.snapshot)
        let envelopes: [SpanEventsEnvelope] = core.events()
        XCTAssertEqual(envelopes.count, 0, "Sampled-out span must not be uploaded")
    }

    func testWhenStatsDisabled_eventMapperOnlyRunsOnUploadPath_forSampledInSpan() {
        let invocations = MapperInvocationCounter()
        let core = PassthroughCoreMock()
        let tracer: DatadogTracer = .mockWith(
            core: core,
            samplingProvider: TracerSamplerProviderMock.mockKeepAll(),
            spanEventBuilder: .mockWith(eventsMapper: invocations.mapper)
        )
        XCTAssertNil(tracer.onSpanFinished)

        tracer.startSpan(operationName: .mockAny()).finish()

        XCTAssertEqual(invocations.count, 1)
    }

    func testWhenStatsDisabled_eventMapperDoesNotRun_forSampledOutSpan() {
        let invocations = MapperInvocationCounter()
        let core = PassthroughCoreMock()
        let tracer: DatadogTracer = .mockWith(
            core: core,
            samplingProvider: TracerSamplerProviderMock.mockRejectAll(),
            spanEventBuilder: .mockWith(eventsMapper: invocations.mapper)
        )
        XCTAssertNil(tracer.onSpanFinished)

        tracer.startSpan(operationName: .mockAny()).finish()

        XCTAssertEqual(invocations.count, 0, "Mapper must not run when stats is disabled and span is sampled out")
    }

    // MARK: - Stats Tags And The Attribute Limit

    func testWhenStatsEnabled_itUploadsStatsTagsOutsideTheAttributeLimit() throws {
        // Given
        let core = PassthroughCoreMock(context: .mockWith(userInfo: nil))
        let tracer: DatadogTracer = .mockWith(
            core: core,
            samplingProvider: TracerSamplerProviderMock.mockKeepAll(),
            onSpanFinished: { _ in }
        )

        // When
        tracer.startSpan(operationName: .mockAny(), tags: tagsExceedingTheLimitWithStatsTags()).finish()

        // Then
        let meta = try uploadedTestMeta(in: core)
        XCTAssertEqual(meta.count, AttributesSanitizer.Constraints.maxNumberOfAttributes + statsTags.count)
        for (key, value) in statsTags {
            XCTAssertEqual(meta["meta.\(key)"] as? String, value)
        }
    }

    func testWhenStatsDisabled_itUploadsStatsTagsWithinTheAttributeLimit() throws {
        // Given
        let core = PassthroughCoreMock(context: .mockWith(userInfo: nil))
        let tracer: DatadogTracer = .mockWith(
            core: core,
            samplingProvider: TracerSamplerProviderMock.mockKeepAll()
        )

        // When
        tracer.startSpan(operationName: .mockAny(), tags: tagsExceedingTheLimitWithStatsTags()).finish()

        // Then
        let meta = try uploadedTestMeta(in: core)
        XCTAssertEqual(meta.count, AttributesSanitizer.Constraints.maxNumberOfAttributes)
    }

    private let statsTags = [
        SpanTags.computeStats: "0",
        SpanTags.kind: "client",
        SpanTags.topLevel: "1",
        SpanTags.measured: "1"
    ]

    private func tagsExceedingTheLimitWithStatsTags() -> [String: Encodable] {
        var tags = (0..<AttributesSanitizer.Constraints.maxNumberOfAttributes).reduce(into: [String: Encodable]()) { tags, index in
            tags["tag-\(index)"] = "value"
        }
        statsTags.forEach { tags[$0.key] = $0.value }
        return tags
    }

    /// Returns the encoded `meta.*` entries of the uploaded span that come from `tagsExceedingTheLimitWithStatsTags()`.
    private func uploadedTestMeta(in core: PassthroughCoreMock) throws -> [String: Any] {
        let envelopes: [SpanEventsEnvelope] = core.events()
        let span = try XCTUnwrap(envelopes.first?.spans.first)
        let json = try JSONEncoder().encode(span).toJSONObject()
        let testKeys = Set(statsTags.keys.map { "meta.\($0)" })
        return json.filter { $0.key.hasPrefix("meta.tag-") || testKeys.contains($0.key) }
    }

    func testWhenOnlyMalformedSpanTagsAdded_itSendsSpanWithoutCustomTags() throws {
        // Given
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }

        let core = PassthroughCoreMock()
        let tracer: DatadogTracer = .mockWith(core: core)
        let span = tracer.startSpan(operationName: "test operation")

        // When
        span.setTag(key: "invalid_tag1", value: AnyEncodable(NSObject()) as! OTTagValue)
        span.setTag(key: "invalid_tag2", value: AnyEncodable(NSObject()) as! OTTagValue)
        span.finish()

        // Then
        let events: [SpanEventsEnvelope] = core.events()
        XCTAssertEqual(events.count, 1)

        let spanEvent = try XCTUnwrap(events.first?.spans.first)
        XCTAssertEqual(spanEvent.operationName, "test operation")

        // Encode to JSON
        let jsonData = try JSONEncoder().encode(spanEvent)
        let jsonObject = try JSONSerialization.jsonObject(with: jsonData) as! [String: Any]

        // Span still sent, just without custom tags
        XCTAssertNil(jsonObject["meta.invalid_tag1"])
        XCTAssertNil(jsonObject["meta.invalid_tag2"])

        // And errors logged
        XCTAssertEqual(
            dd.logger.errorLogs.filter { $0.message.contains("Failed to encode attribute") }.count,
            2
        )
    }
}

/// Reference-typed counter used to count `SpanEventMapper` invocations across closure captures.
/// Tests rely on `PassthroughCoreMock` running synchronously on the calling thread, so no
/// locking is required.
private final class MapperInvocationCounter {
    private(set) var count = 0

    var mapper: SpanEventMapper {
        return { event in
            self.count += 1
            return event
        }
    }
}
