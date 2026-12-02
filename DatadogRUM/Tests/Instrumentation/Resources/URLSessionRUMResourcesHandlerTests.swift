/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
@testable import DatadogInternal
@testable import DatadogRUM

class URLSessionRUMResourcesHandlerTests: XCTestCase {
    private let dateProvider = RelativeDateProvider(using: .mockDecember15th2019At10AMUTC())
    private let commandSubscriber = RUMCommandSubscriberMock()

    /// The RUM session most tests in this file run against.
    ///
    /// The handler reads the session from RUM's sampling store rather than from `networkContext`, so
    /// tests that assert on the injected session ID or on a sampling decision have to set it here.
    /// The sampler keeps everything except a 0% rate, which is what these tests previously got from
    /// `Sampler(samplingRate: .maxSampleRate)`.
    private static let testSessionID = "abcdef01-2345-6789-abcd-ef0123456789"
    private lazy var testSessionSampling = SessionSamplerMock.keepAll(sessionID: Self.testSessionID)

    /// A session ID that is deliberately NOT the one the store holds.
    ///
    /// Tests below still pass a `networkContext` carrying a RUM context, because the handler continues
    /// to read the active span, user and account from it. Its session ID differs from the store's so
    /// that every `rumSessionId` / `baggage` assertion proves the value came from the store, which is
    /// the behaviour this handler changed. See RUM-17921.
    private static let staleBusSessionID = "99999999-9999-4999-8999-999999999999"

    private func createHandler(
        rumAttributesProvider: RUM.ResourceAttributesProvider? = nil,
        distributedTracing: DistributedTracing? = nil,
        headerProcessor: HeaderProcessor? = nil,
        disallowList: DisallowList? = nil,
        telemetry: Telemetry = NOPTelemetry()
    ) -> URLSessionRUMResourcesHandler {
        let handler = URLSessionRUMResourcesHandler(
            dateProvider: dateProvider,
            rumAttributesProvider: rumAttributesProvider,
            distributedTracing: distributedTracing,
            headerProcessor: headerProcessor,
            disallowList: disallowList,
            telemetry: telemetry
        )
        handler.publish(to: commandSubscriber)
        return handler
    }

    private lazy var handler = createHandler(rumAttributesProvider: nil)

    func testGivenFirstPartyInterception_withSampledTrace_itInjectDDTraceHeaders() throws {
        // Given
        let handler = createHandler(
            distributedTracing: .init(
                samplingRate: .maxSampleRate,
                firstPartyHosts: .init(),
                traceIDGenerator: RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100)),
                spanIDGenerator: RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 0),
                traceContextInjection: .all,
                sessionSampling: testSessionSampling
            )
        )

        // When
        let (request, traceContext, _) = handler.modify(
            request: .mockWith(url: "https://www.example.com"),
            headerTypes: [.datadog],
            networkContext: NetworkContext(
                rumContext: .mockWith(
                    applicationID: .mockRandom(),
                    sessionID: .mockWith(Self.staleBusSessionID)
                )
            )
        )

        XCTAssertEqual(request.value(forHTTPHeaderField: TracingHTTPHeaders.originField), "rum")
        XCTAssertEqual(request.value(forHTTPHeaderField: TracingHTTPHeaders.traceIDField), "100")
        XCTAssertEqual(request.value(forHTTPHeaderField: TracingHTTPHeaders.tagsField), "_dd.p.tid=a,_dd.p.dm=-1")
        XCTAssertEqual(request.value(forHTTPHeaderField: TracingHTTPHeaders.parentSpanIDField), "100")
        XCTAssertEqual(request.value(forHTTPHeaderField: TracingHTTPHeaders.samplingPriorityField), "1")
        XCTAssertEqual(request.value(forHTTPHeaderField: W3CHTTPHeaders.baggage), "session.id=abcdef01-2345-6789-abcd-ef0123456789")

        let injectedTraceContext = try XCTUnwrap(traceContext, "It must return injected trace context")
        XCTAssertEqual(injectedTraceContext.traceID, .init(idHi: 10, idLo: 100))
        XCTAssertEqual(injectedTraceContext.spanID, 100)
        XCTAssertNil(injectedTraceContext.parentSpanID)
        XCTAssertEqual(injectedTraceContext.sampleRate, 100)
        XCTAssertEqual(injectedTraceContext.samplingPriority, SamplingPriority.autoKeep)
        XCTAssertEqual(injectedTraceContext.samplingDecisionMaker, SamplingMechanismType.agentRate)
        XCTAssertEqual(injectedTraceContext.rumSessionId, "abcdef01-2345-6789-abcd-ef0123456789")
    }

    func testGivenFirstPartyInterception_withSampledTrace_itInjectB3TraceHeaders() throws {
        // Given
        let handler = createHandler(
            distributedTracing: .init(
                samplingRate: .maxSampleRate,
                firstPartyHosts: .init(),
                traceIDGenerator: RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100)),
                spanIDGenerator: RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 0),
                traceContextInjection: .all,
                sessionSampling: testSessionSampling
            )
        )

        // When
        let (request, traceContext, _) = handler.modify(
            request: .mockWith(url: "https://www.example.com"),
            headerTypes: [.b3],
            networkContext: NetworkContext(
                rumContext: .mockWith(
                    applicationID: .mockRandom(),
                    sessionID: .mockWith(Self.staleBusSessionID)
                )
            )
        )

        XCTAssertNil(request.value(forHTTPHeaderField: TracingHTTPHeaders.originField))
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Single.b3Field), "000000000000000a0000000000000064-0000000000000064-1")

        let injectedTraceContext = try XCTUnwrap(traceContext, "It must return injected trace context")
        XCTAssertEqual(injectedTraceContext.traceID, .init(idHi: 10, idLo: 100))
        XCTAssertEqual(injectedTraceContext.spanID, 100)
        XCTAssertNil(injectedTraceContext.parentSpanID)
        XCTAssertEqual(injectedTraceContext.sampleRate, 100)
        XCTAssertEqual(injectedTraceContext.samplingPriority, SamplingPriority.autoKeep)
        XCTAssertEqual(injectedTraceContext.samplingDecisionMaker, SamplingMechanismType.agentRate)
        XCTAssertEqual(injectedTraceContext.rumSessionId, "abcdef01-2345-6789-abcd-ef0123456789")
    }

    func testGivenFirstPartyInterception_withSampledTrace_itInjectB3MultiTraceHeaders() throws {
        // Given
        let handler = createHandler(
            distributedTracing: .init(
                samplingRate: .maxSampleRate,
                firstPartyHosts: .init(),
                traceIDGenerator: RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100)),
                spanIDGenerator: RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 0),
                traceContextInjection: .all,
                sessionSampling: testSessionSampling
            )
        )

        // When
        let (request, traceContext, _) = handler.modify(
            request: .mockWith(url: "https://www.example.com"),
            headerTypes: [.b3multi],
            networkContext: NetworkContext(
                rumContext: .mockWith(
                    applicationID: .mockRandom(),
                    sessionID: .mockWith(Self.staleBusSessionID)
                )
            )
        )

        XCTAssertNil(request.value(forHTTPHeaderField: TracingHTTPHeaders.originField))
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Multiple.traceIDField), "000000000000000a0000000000000064")
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Multiple.spanIDField), "0000000000000064")
        XCTAssertNil(request.value(forHTTPHeaderField: B3HTTPHeaders.Multiple.parentSpanIDField))
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Multiple.sampledField), "1")

        let injectedTraceContext = try XCTUnwrap(traceContext, "It must return injected trace context")
        XCTAssertEqual(injectedTraceContext.traceID, .init(idHi: 10, idLo: 100))
        XCTAssertEqual(injectedTraceContext.spanID, 100)
        XCTAssertNil(injectedTraceContext.parentSpanID)
        XCTAssertEqual(injectedTraceContext.sampleRate, 100)
        XCTAssertEqual(injectedTraceContext.samplingPriority, SamplingPriority.autoKeep)
        XCTAssertEqual(injectedTraceContext.samplingDecisionMaker, SamplingMechanismType.agentRate)
        XCTAssertEqual(injectedTraceContext.rumSessionId, "abcdef01-2345-6789-abcd-ef0123456789")
    }

    func testGivenFirstPartyInterception_withSampledTrace_itInjectW3CTraceHeaders() throws {
        // Given
        let handler = createHandler(
            distributedTracing: .init(
                samplingRate: .maxSampleRate,
                firstPartyHosts: .init(),
                traceIDGenerator: RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100)),
                spanIDGenerator: RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 0),
                traceContextInjection: .all,
                sessionSampling: testSessionSampling
            )
        )

        // When
        let (request, traceContext, _) = handler.modify(
            request: .mockWith(url: "https://www.example.com"),
            headerTypes: [.tracecontext],
            networkContext: NetworkContext(
                rumContext: .mockWith(
                    applicationID: .mockRandom(),
                    sessionID: .mockWith(Self.staleBusSessionID)
                )
            )
        )

        XCTAssertNil(request.value(forHTTPHeaderField: TracingHTTPHeaders.originField))
        XCTAssertEqual(request.value(forHTTPHeaderField: W3CHTTPHeaders.traceparent), "00-000000000000000a0000000000000064-0000000000000064-01")

        let injectedTraceContext = try XCTUnwrap(traceContext, "It must return injected trace context")
        XCTAssertEqual(injectedTraceContext.traceID, .init(idHi: 10, idLo: 100))
        XCTAssertEqual(injectedTraceContext.spanID, 100)
        XCTAssertNil(injectedTraceContext.parentSpanID)
        XCTAssertEqual(injectedTraceContext.sampleRate, 100)
        XCTAssertEqual(injectedTraceContext.samplingPriority, SamplingPriority.autoKeep)
        XCTAssertEqual(injectedTraceContext.samplingDecisionMaker, SamplingMechanismType.agentRate)
        XCTAssertEqual(injectedTraceContext.rumSessionId, "abcdef01-2345-6789-abcd-ef0123456789")
    }

    func testGivenFirstPartyInterception_withRejectedTrace_itDoesNotInjectDDTraceHeaders() throws {
        /// Given
        let handler = createHandler(
            distributedTracing: .init(
                samplingRate: 0,
                firstPartyHosts: .init(),
                traceIDGenerator: RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100)),
                spanIDGenerator: RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 0),
                traceContextInjection: .sampled,
                sessionSampling: testSessionSampling
            )
        )

        // When
        let (request, traceContext, _) = handler.modify(
            request: .mockWith(url: "https://www.example.com"),
            headerTypes: [.datadog],
            networkContext: NetworkContext(
                rumContext: .mockWith(
                    applicationID: .mockRandom(),
                    sessionID: .mockWith(Self.staleBusSessionID)
                )
            )
        )

        XCTAssertEqual(request.value(forHTTPHeaderField: TracingHTTPHeaders.originField), "rum")
        XCTAssertNil(request.value(forHTTPHeaderField: TracingHTTPHeaders.traceIDField))
        XCTAssertNil(request.value(forHTTPHeaderField: TracingHTTPHeaders.parentSpanIDField))
        XCTAssertNil(request.value(forHTTPHeaderField: TracingHTTPHeaders.samplingPriorityField))

        XCTAssertNil(traceContext, "It must return no trace context")
    }

    func testGivenFirstPartyInterception_withRejectedTrace_itDoesNotInjectB3TraceHeaders() throws {
        /// Given
        let handler = createHandler(
            distributedTracing: .init(
                samplingRate: 0,
                firstPartyHosts: .init(),
                traceIDGenerator: RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100)),
                spanIDGenerator: RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 0),
                traceContextInjection: .all,
                sessionSampling: testSessionSampling
            )
        )

        // When
        let (request, traceContext, _) = handler.modify(
            request: .mockWith(url: "https://www.example.com"),
            headerTypes: [.b3],
            networkContext: NetworkContext(
                rumContext: .mockWith(
                    applicationID: .mockRandom(),
                    sessionID: .mockWith(Self.staleBusSessionID)
                )
            )
        )

        XCTAssertNil(request.value(forHTTPHeaderField: TracingHTTPHeaders.originField))
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Single.b3Field), "000000000000000a0000000000000064-0000000000000064-0")

        XCTAssertNil(traceContext, "It must return no trace context")
    }

    func testGivenFirstPartyInterception_withRejectedTrace_itDoesNotInjectB3MultiTraceHeaders() throws {
        /// Given
        let handler = createHandler(
            distributedTracing: .init(
                samplingRate: 0,
                firstPartyHosts: .init(),
                traceIDGenerator: RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100)),
                spanIDGenerator: RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 0),
                traceContextInjection: .all,
                sessionSampling: testSessionSampling
            )
        )

        // When
        let (request, traceContext, _) = handler.modify(
            request: .mockWith(url: "https://www.example.com"),
            headerTypes: [.b3multi],
            networkContext: NetworkContext(
                rumContext: .mockWith(
                    applicationID: .mockRandom(),
                    sessionID: .mockWith(Self.staleBusSessionID)
                )
            )
        )

        XCTAssertNil(request.value(forHTTPHeaderField: TracingHTTPHeaders.originField))
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Multiple.traceIDField), "000000000000000a0000000000000064")
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Multiple.spanIDField), "0000000000000064")
        XCTAssertNil(request.value(forHTTPHeaderField: B3HTTPHeaders.Multiple.parentSpanIDField))
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Multiple.sampledField), "0")

        XCTAssertNil(traceContext, "It must return no trace context")
    }

    func testGivenFirstPartyInterception_withRejectedTrace_itDoesNotInjectW3CTraceHeaders() throws {
        /// Given
        let handler = createHandler(
            distributedTracing: .init(
                samplingRate: 0,
                firstPartyHosts: .init(),
                traceIDGenerator: RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100)),
                spanIDGenerator: RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 0),
                traceContextInjection: .all,
                sessionSampling: testSessionSampling
            )
        )

        // When
        let (request, traceContext, _) = handler.modify(
            request: .mockWith(url: "https://www.example.com"),
            headerTypes: [.tracecontext],
            networkContext: NetworkContext(
                rumContext: .mockWith(
                    applicationID: .mockRandom(),
                    sessionID: .mockWith(Self.staleBusSessionID)
                )
            )
        )

        XCTAssertNil(request.value(forHTTPHeaderField: TracingHTTPHeaders.originField))
        XCTAssertEqual(request.value(forHTTPHeaderField: W3CHTTPHeaders.traceparent), "00-000000000000000a0000000000000064-0000000000000064-00")

        XCTAssertNil(traceContext, "It must return no trace context")
    }

    func testGivenFirstPartyInterceptionAndShouldSetBaggageHeaderAndBaggageHeaderValuesToSet_withSampledTrace_itDoesNotOverwriteTraceHeadersExceptBaggage() throws {
        // Given
        let handler = createHandler(
            distributedTracing: .init(
                samplingRate: .maxSampleRate,
                firstPartyHosts: .init(),
                traceIDGenerator: RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100)),
                spanIDGenerator: RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 0),
                traceContextInjection: .all,
                sessionSampling: testSessionSampling
            )
        )

        // When
        var orgRequest: URLRequest = .mockWith(url: "https://www.example.com")
        orgRequest.setValue("custom", forHTTPHeaderField: TracingHTTPHeaders.traceIDField)
        orgRequest.setValue("custom", forHTTPHeaderField: TracingHTTPHeaders.tagsField)
        orgRequest.setValue("custom", forHTTPHeaderField: TracingHTTPHeaders.parentSpanIDField)
        orgRequest.setValue("custom", forHTTPHeaderField: TracingHTTPHeaders.samplingPriorityField)
        orgRequest.setValue("custom", forHTTPHeaderField: B3HTTPHeaders.Multiple.traceIDField)
        orgRequest.setValue("custom", forHTTPHeaderField: B3HTTPHeaders.Multiple.spanIDField)
        orgRequest.setValue("custom", forHTTPHeaderField: B3HTTPHeaders.Multiple.parentSpanIDField)
        orgRequest.setValue("custom", forHTTPHeaderField: B3HTTPHeaders.Multiple.sampledField)
        orgRequest.setValue("custom", forHTTPHeaderField: B3HTTPHeaders.Single.b3Field)
        orgRequest.setValue("custom", forHTTPHeaderField: W3CHTTPHeaders.traceparent)
        orgRequest.setValue("custom", forHTTPHeaderField: W3CHTTPHeaders.tracestate)
        let initialBaggageHeaderValue = "custom=12"
        orgRequest.setValue(initialBaggageHeaderValue, forHTTPHeaderField: W3CHTTPHeaders.baggage)

        let (request, _, _) = handler.modify(
            request: orgRequest,
            headerTypes: [
                .datadog,
                .b3,
                .b3multi,
                .tracecontext
            ],
            networkContext: NetworkContext(
                rumContext: .mockWith(
                    applicationID: .mockRandom(),
                    sessionID: .mockWith(Self.staleBusSessionID)
                ),
                userConfigurationContext: .mockWith(id: "some_user_id"),
                accountConfigurationContext: .mockRandom()
            )
        )

        XCTAssertEqual(request.value(forHTTPHeaderField: TracingHTTPHeaders.traceIDField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: TracingHTTPHeaders.tagsField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: TracingHTTPHeaders.parentSpanIDField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: TracingHTTPHeaders.samplingPriorityField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Multiple.traceIDField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Multiple.spanIDField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Multiple.parentSpanIDField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Multiple.sampledField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Single.b3Field), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: W3CHTTPHeaders.traceparent), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: W3CHTTPHeaders.tracestate), "custom")
        XCTAssertNotEqual(request.value(forHTTPHeaderField: W3CHTTPHeaders.baggage), initialBaggageHeaderValue)
    }

    func testGivenFirstPartyInterceptionAndShouldNotSetBaggageHeaderAndBaggageHeaderValuesToSet_withSampledTrace_itDoesNotOverwriteTraceHeaders() throws {
        // Given
        let handler = createHandler(
            distributedTracing: .init(
                samplingRate: .maxSampleRate,
                firstPartyHosts: .init(),
                traceIDGenerator: RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100)),
                spanIDGenerator: RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 0),
                traceContextInjection: .all,
                sessionSampling: testSessionSampling
            )
        )

        // When
        var orgRequest: URLRequest = .mockWith(url: "https://www.example.com")
        orgRequest.setValue("custom", forHTTPHeaderField: TracingHTTPHeaders.traceIDField)
        orgRequest.setValue("custom", forHTTPHeaderField: TracingHTTPHeaders.tagsField)
        orgRequest.setValue("custom", forHTTPHeaderField: TracingHTTPHeaders.parentSpanIDField)
        orgRequest.setValue("custom", forHTTPHeaderField: TracingHTTPHeaders.samplingPriorityField)
        orgRequest.setValue("custom", forHTTPHeaderField: B3HTTPHeaders.Multiple.traceIDField)
        orgRequest.setValue("custom", forHTTPHeaderField: B3HTTPHeaders.Multiple.spanIDField)
        orgRequest.setValue("custom", forHTTPHeaderField: B3HTTPHeaders.Multiple.parentSpanIDField)
        orgRequest.setValue("custom", forHTTPHeaderField: B3HTTPHeaders.Multiple.sampledField)
        orgRequest.setValue("custom", forHTTPHeaderField: B3HTTPHeaders.Single.b3Field)
        orgRequest.setValue("custom", forHTTPHeaderField: W3CHTTPHeaders.traceparent)
        orgRequest.setValue("custom", forHTTPHeaderField: W3CHTTPHeaders.tracestate)
        orgRequest.setValue("custom=12", forHTTPHeaderField: W3CHTTPHeaders.baggage)

        let (request, traceContext, _) = handler.modify(
            request: orgRequest,
            headerTypes: [
                .b3,
                .b3multi,
            ],
            networkContext: NetworkContext(
                rumContext: .mockWith(
                    applicationID: .mockRandom(),
                    sessionID: .mockWith(Self.staleBusSessionID)
                ),
                userConfigurationContext: .mockWith(id: "some_user_id"),
                accountConfigurationContext: .mockRandom()
            )
        )

        XCTAssertEqual(request.value(forHTTPHeaderField: TracingHTTPHeaders.traceIDField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: TracingHTTPHeaders.tagsField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: TracingHTTPHeaders.parentSpanIDField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: TracingHTTPHeaders.samplingPriorityField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Multiple.traceIDField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Multiple.spanIDField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Multiple.parentSpanIDField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Multiple.sampledField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Single.b3Field), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: W3CHTTPHeaders.traceparent), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: W3CHTTPHeaders.tracestate), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: W3CHTTPHeaders.baggage), "custom=12")

        XCTAssertNil(traceContext, "It must return no trace context")
    }

    func testGivenFirstPartyInterceptionAndShouldSetBaggageHeaderAndBaggageHeaderValuesEmpty_withSampledTrace_itDoesNotOverwriteTraceHeaders() throws {
        // Given
        let handler = createHandler(
            distributedTracing: .init(
                samplingRate: .maxSampleRate,
                firstPartyHosts: .init(),
                traceIDGenerator: RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100)),
                spanIDGenerator: RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 0),
                traceContextInjection: .all,
                sessionSampling: testSessionSampling
            )
        )

        // When
        var orgRequest: URLRequest = .mockWith(url: "https://www.example.com")
        orgRequest.setValue("custom", forHTTPHeaderField: TracingHTTPHeaders.traceIDField)
        orgRequest.setValue("custom", forHTTPHeaderField: TracingHTTPHeaders.tagsField)
        orgRequest.setValue("custom", forHTTPHeaderField: TracingHTTPHeaders.parentSpanIDField)
        orgRequest.setValue("custom", forHTTPHeaderField: TracingHTTPHeaders.samplingPriorityField)
        orgRequest.setValue("custom", forHTTPHeaderField: B3HTTPHeaders.Multiple.traceIDField)
        orgRequest.setValue("custom", forHTTPHeaderField: B3HTTPHeaders.Multiple.spanIDField)
        orgRequest.setValue("custom", forHTTPHeaderField: B3HTTPHeaders.Multiple.parentSpanIDField)
        orgRequest.setValue("custom", forHTTPHeaderField: B3HTTPHeaders.Multiple.sampledField)
        orgRequest.setValue("custom", forHTTPHeaderField: B3HTTPHeaders.Single.b3Field)
        orgRequest.setValue("custom", forHTTPHeaderField: W3CHTTPHeaders.traceparent)
        orgRequest.setValue("custom", forHTTPHeaderField: W3CHTTPHeaders.tracestate)
        orgRequest.setValue("custom=12", forHTTPHeaderField: W3CHTTPHeaders.baggage)

        let (request, traceContext, _) = handler.modify(
            request: orgRequest,
            headerTypes: [
                .b3,
                .b3multi,
            ],
            networkContext: NetworkContext(
                rumContext: nil,
                userConfigurationContext: nil,
                accountConfigurationContext: nil
            )
        )

        XCTAssertEqual(request.value(forHTTPHeaderField: TracingHTTPHeaders.traceIDField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: TracingHTTPHeaders.tagsField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: TracingHTTPHeaders.parentSpanIDField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: TracingHTTPHeaders.samplingPriorityField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Multiple.traceIDField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Multiple.spanIDField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Multiple.parentSpanIDField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Multiple.sampledField), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: B3HTTPHeaders.Single.b3Field), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: W3CHTTPHeaders.traceparent), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: W3CHTTPHeaders.tracestate), "custom")
        XCTAssertEqual(request.value(forHTTPHeaderField: W3CHTTPHeaders.baggage), "custom=12")

        XCTAssertNil(traceContext, "It must return no trace context")
    }

    func testGivenTaskInterceptionWithNoSpanContext_whenInterceptionStarts_itStartsRUMResource() throws {
        let receiveCommand = expectation(description: "Receive RUM command")
        commandSubscriber.onCommandReceived = { _ in receiveCommand.fulfill() }

        // Given
        let request: ImmutableRequest = .mockWith(
            url: .mockRandom(),
            httpMethod: ["GET", "POST", "PUT", "DELETE"].randomElement()!
        )
        let taskInterception = URLSessionTaskInterception(request: request, isFirstParty: .random(), trackingMode: .mockRandom())
        XCTAssertNil(taskInterception.trace)

        // When
        handler.interceptionDidStart(interception: taskInterception, capturedStates: [])

        // Then
        waitForExpectations(timeout: 0.5, handler: nil)

        let resourceStartCommand = try XCTUnwrap(commandSubscriber.lastReceivedCommand as? RUMStartResourceCommand)
        XCTAssertEqual(resourceStartCommand.resourceKey, taskInterception.identifier.uuidString)
        XCTAssertEqual(resourceStartCommand.time, .mockDecember15th2019At10AMUTC())
        XCTAssertEqual(resourceStartCommand.attributes.count, 0)
        XCTAssertEqual(resourceStartCommand.url, taskInterception.request.url?.absoluteString)
        XCTAssertEqual(resourceStartCommand.httpMethod, RUMMethod(httpMethod: request.httpMethod))
        XCTAssertNil(resourceStartCommand.spanContext)
    }

    func testGivenTaskInterceptionWithSpanContext_whenInterceptionStarts_itStartsRUMResource() throws {
        let receiveCommand = expectation(description: "Receive RUM command")
        commandSubscriber.onCommandReceived = { _ in receiveCommand.fulfill() }

        // Given
        let traceSamplingRate: Float = .mockRandom(min: 0, max: 100)

        let handler = createHandler(
            distributedTracing: .init(
                samplingRate: traceSamplingRate,
                firstPartyHosts: .init(),
                traceIDGenerator: DefaultTraceIDGenerator(),
                spanIDGenerator: DefaultSpanIDGenerator(),
                traceContextInjection: .all,
                sessionSampling: testSessionSampling
            )
        )

        let taskInterception = URLSessionTaskInterception(request: .mockAny(), isFirstParty: .random(), trackingMode: .mockRandom())
        taskInterception.register(trace: TraceContext(
            traceID: 100,
            spanID: 200,
            parentSpanID: nil,
            sampleRate: traceSamplingRate,
            samplingPriority: .mockAny(),
            samplingDecisionMaker: .mockAny(),
            rumSessionId: .mockAny()
        ))
        XCTAssertNotNil(taskInterception.trace)

        // When
        handler.interceptionDidStart(interception: taskInterception, capturedStates: [])

        // Then
        waitForExpectations(timeout: 0.5, handler: nil)

        let resourceStartCommand = try XCTUnwrap(commandSubscriber.lastReceivedCommand as? RUMStartResourceCommand)
        let spanContext = try XCTUnwrap(resourceStartCommand.spanContext)
        XCTAssertEqual(spanContext.traceID, .init(idLo: 100))
        XCTAssertEqual(spanContext.spanID, .init(rawValue: 200))
        XCTAssertEqual(spanContext.samplingRate, Double(traceSamplingRate / 100), accuracy: 0.01)
    }

    func testGivenTaskInterceptionWithMetricsAndResponse_whenInterceptionCompletes_itStopsRUMResourceWithMetrics() throws {
        let receiveCommands = expectation(description: "Receive 2 RUM commands")
        receiveCommands.expectedFulfillmentCount = 2
        var commandsReceived: [RUMCommand] = []
        commandSubscriber.onCommandReceived = { command in
            commandsReceived.append(command)
            receiveCommands.fulfill()
        }

        // Given
        let taskInterception = URLSessionTaskInterception(request: .mockAny(), isFirstParty: .random(), trackingMode: .mockRandom())
        let resourceMetrics: ResourceMetrics = .mockAny()
        taskInterception.register(metrics: resourceMetrics)
        let response: HTTPURLResponse = .mockResponseWith(statusCode: 200)
        taskInterception.register(response: response, error: nil)

        // When
        handler.interceptionDidComplete(interception: taskInterception)

        // Then
        waitForExpectations(timeout: 0.5, handler: nil)

        let resourceMetricsCommand = try XCTUnwrap(commandsReceived[0] as? RUMAddResourceMetricsCommand)
        XCTAssertEqual(resourceMetricsCommand.resourceKey, taskInterception.identifier.uuidString)
        XCTAssertEqual(resourceMetricsCommand.time, .mockDecember15th2019At10AMUTC())
        XCTAssertEqual(resourceMetricsCommand.attributes.count, 0)
        DDAssertReflectionEqual(resourceMetricsCommand.metrics, taskInterception.metrics)

        let resourceStopCommand = try XCTUnwrap(commandsReceived[1] as? RUMStopResourceCommand)
        XCTAssertEqual(resourceStopCommand.resourceKey, taskInterception.identifier.uuidString)
        XCTAssertEqual(resourceStopCommand.time, .mockDecember15th2019At10AMUTC())
        XCTAssertEqual(resourceStopCommand.attributes.count, 0)
        XCTAssertEqual(resourceStopCommand.kind, RUMResourceType(response: response))
        XCTAssertEqual(resourceStopCommand.httpStatusCode, 200)
        XCTAssertEqual(resourceStopCommand.size, taskInterception.metrics?.responseBodySize?.decoded)
    }

    func testGivenTaskInterceptionWithZeroMetricsSize_whenInterceptionCompletes_itFallsBackToResponseSize() throws {
        let receiveCommands = expectation(description: "Receive 2 RUM commands")
        receiveCommands.expectedFulfillmentCount = 2
        var commandsReceived: [RUMCommand] = []
        commandSubscriber.onCommandReceived = { command in
            commandsReceived.append(command)
            receiveCommands.fulfill()
        }

        // Given
        let taskInterception = URLSessionTaskInterception(request: .mockAny(), isFirstParty: .random(), trackingMode: .registeredDelegate)

        // Create metrics with responseBodySize.decoded = 0
        let resourceMetrics = ResourceMetrics.mockWith(responseBodySize: (encoded: 0, decoded: 0))
        taskInterception.register(metrics: resourceMetrics)

        // Set responseSize from countOfBytesReceived
        taskInterception.register(responseSize: 10)

        let response: HTTPURLResponse = .mockResponseWith(statusCode: 200)
        taskInterception.register(response: response, error: nil)

        // When
        handler.interceptionDidComplete(interception: taskInterception)

        // Then
        waitForExpectations(timeout: 0.5, handler: nil)

        let resourceMetricsCommand = try XCTUnwrap(commandsReceived[0] as? RUMAddResourceMetricsCommand)
        XCTAssertEqual(resourceMetricsCommand.resourceKey, taskInterception.identifier.uuidString)
        DDAssertReflectionEqual(resourceMetricsCommand.metrics, taskInterception.metrics)

        let resourceStopCommand = try XCTUnwrap(commandsReceived[1] as? RUMStopResourceCommand)
        XCTAssertEqual(resourceStopCommand.resourceKey, taskInterception.identifier.uuidString)
        XCTAssertEqual(resourceStopCommand.kind, RUMResourceType(response: response))
        XCTAssertEqual(resourceStopCommand.httpStatusCode, 200)

        // Verify fallback to responseSize when metrics.responseBodySize?.decoded is 0
        XCTAssertEqual(resourceStopCommand.size, 10, "Should fallback to interception.responseSize when metrics.responseBodySize?.decoded is 0")
        XCTAssertNotEqual(resourceStopCommand.size, taskInterception.metrics?.responseBodySize?.decoded, "Should not use metrics.responseBodySize?.decoded when it is 0")
    }

    func testGivenTaskInterceptionWithMetricsAndError_whenInterceptionCompletes_itStopsRUMResourceWithErrorAndMetrics() throws {
        let receiveCommands = expectation(description: "Receive 2 RUM commands")
        receiveCommands.expectedFulfillmentCount = 2
        var commandsReceived: [RUMCommand] = []
        commandSubscriber.onCommandReceived = { command in
            commandsReceived.append(command)
            receiveCommands.fulfill()
        }

        // Given
        let taskInterception = URLSessionTaskInterception(request: .mockAny(), isFirstParty: .random(), trackingMode: .mockRandom())
        let taskError = NSError(domain: "domain", code: 123, userInfo: [NSLocalizedDescriptionKey: "network error"])
        let resourceMetrics: ResourceMetrics = .mockAny()
        taskInterception.register(metrics: resourceMetrics)
        taskInterception.register(response: nil, error: taskError)

        // When
        handler.interceptionDidComplete(interception: taskInterception)

        // Then
        waitForExpectations(timeout: 0.5, handler: nil)

        let resourceMetricsCommand = try XCTUnwrap(commandsReceived[0] as? RUMAddResourceMetricsCommand)
        XCTAssertEqual(resourceMetricsCommand.resourceKey, taskInterception.identifier.uuidString)
        XCTAssertEqual(resourceMetricsCommand.time, .mockDecember15th2019At10AMUTC())
        XCTAssertEqual(resourceMetricsCommand.attributes.count, 0)
        DDAssertReflectionEqual(resourceMetricsCommand.metrics, taskInterception.metrics)

        let resourceStopCommand = try XCTUnwrap(commandsReceived[1] as? RUMStopResourceWithErrorCommand)
        XCTAssertEqual(resourceStopCommand.resourceKey, taskInterception.identifier.uuidString)
        XCTAssertEqual(resourceStopCommand.time, .mockDecember15th2019At10AMUTC())
        XCTAssertEqual(resourceStopCommand.attributes.count, 0)
        XCTAssertEqual(resourceStopCommand.errorType, DDError(error: taskError).type)
        XCTAssertEqual(resourceStopCommand.errorMessage, DDError(error: taskError).message)
        XCTAssertEqual(resourceStopCommand.errorSource, .network)
        XCTAssertEqual(resourceStopCommand.stack, DDError(error: taskError).stack)
        XCTAssertNil(resourceStopCommand.httpStatusCode)
    }

    // MARK: - RUM Resource Attributes Provider

    func testGivenRUMAttributesProviderRegistered_whenInterceptionCompletesWithResponse_itAddsCustomRUMAttributes() throws {
        let receiveCommand = expectation(description: "Receive RUMStopResourceCommand")
        var stopResourceCommand: RUMStopResourceCommand?
        commandSubscriber.onCommandReceived = { command in
            if let command = command as? RUMStopResourceCommand {
                stopResourceCommand = command
                receiveCommand.fulfill()
            }
        }

        // Given
        let mockRequest: ImmutableRequest = .mockAny()
        let mockResponse: URLResponse = .mockAny()
        let mockData: Data = .mockRandom()
        let mockAttributes: [AttributeKey: AttributeValue] = mockRandomAttributes()

        let handler = createHandler { request, response, data, error in
            XCTAssertEqual(request, mockRequest.unsafeOriginal)
            XCTAssertEqual(response, mockResponse)
            XCTAssertEqual(data, mockData)
            XCTAssertNil(error)
            return mockAttributes
        }

        // When
        let taskInterception = URLSessionTaskInterception(request: mockRequest, isFirstParty: .random(), trackingMode: .mockRandom())
        taskInterception.register(nextData: mockData)
        taskInterception.register(metrics: .mockAny())
        taskInterception.register(response: mockResponse, error: nil)
        handler.interceptionDidComplete(interception: taskInterception)

        // Then
        waitForExpectations(timeout: 0.5, handler: nil)

        DDAssertDictionariesEqual(stopResourceCommand!.attributes, mockAttributes)
    }

    func testGivenTaskInterceptionWithError_whenInterceptionCompletes_itAsksForCustomRUMAttributes() throws {
        let receiveCommand = expectation(description: "Receive RUMStopResourceWithErrorCommand")
        var stopResourceWithErrorCommand: RUMStopResourceWithErrorCommand?
        commandSubscriber.onCommandReceived = { command in
            if let command = command as? RUMStopResourceWithErrorCommand {
                stopResourceWithErrorCommand = command
                receiveCommand.fulfill()
            }
        }

        // Given
        let mockRequest: ImmutableRequest = .mockAny()
        let mockError = ErrorMock()
        let mockAttributes: [AttributeKey: AttributeValue] = mockRandomAttributes()

        let handler = createHandler { request, response, data, error in
            XCTAssertEqual(request, mockRequest.unsafeOriginal)
            XCTAssertNil(response)
            XCTAssertNil(data)
            XCTAssertTrue(error is ErrorMock)
            return mockAttributes
        }

        // When
        let taskInterception = URLSessionTaskInterception(request: mockRequest, isFirstParty: .random(), trackingMode: .mockRandom())
        taskInterception.register(metrics: .mockAny())
        taskInterception.register(response: nil, error: mockError)
        handler.interceptionDidComplete(interception: taskInterception)

        // Then
        waitForExpectations(timeout: 0.5, handler: nil)

        DDAssertDictionariesEqual(stopResourceWithErrorCommand!.attributes, mockAttributes)
    }

    func testGivenAllTracingHeaderTypes_itUsesTheSameIds() throws {
        let handler = createHandler(
            distributedTracing: .init(
                samplingRate: .maxSampleRate,
                firstPartyHosts: .init(),
                traceIDGenerator: RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100)),
                spanIDGenerator: RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 0),
                traceContextInjection: .all,
                sessionSampling: testSessionSampling
            )
        )
        let request: URLRequest = .mockWith(httpMethod: "GET")
        let (modifiedRequest, _, _) = handler.modify(
            request: request,
            headerTypes: [.datadog, .tracecontext, .b3, .b3multi],
            networkContext: NetworkContext(
                rumContext: .mockWith(
                    applicationID: .mockRandom(),
                    sessionID: .mockWith(Self.staleBusSessionID)
                )
            )
        )

        XCTAssertEqual(
            modifiedRequest.allHTTPHeaderFields,
            [
                "tracestate": "dd=o:rum;p:0000000000000064;s:1;t.dm:-1",
                "traceparent": "00-000000000000000a0000000000000064-0000000000000064-01",
                "X-B3-SpanId": "0000000000000064",
                "X-B3-Sampled": "1",
                "X-B3-TraceId": "000000000000000a0000000000000064",
                "b3": "000000000000000a0000000000000064-0000000000000064-1",
                "x-datadog-trace-id": "100",
                "x-datadog-parent-id": "100",
                "x-datadog-sampling-priority": "1",
                "x-datadog-origin": "rum",
                "x-datadog-tags": "_dd.p.tid=a,_dd.p.dm=-1",
                "baggage": "session.id=abcdef01-2345-6789-abcd-ef0123456789",
            ]
        )
    }

    // MARK: - Baggage Header Merging Tests

    func testGivenRequestWithExistingBaggageHeader_whenTraceContextIsInjected_itMergesBaggageHeaders() throws {
        // Given
        let handler = createHandler(
            distributedTracing: .init(
                samplingRate: .maxSampleRate,
                firstPartyHosts: .init(),
                traceIDGenerator: RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100)),
                spanIDGenerator: RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 0),
                traceContextInjection: .all,
                sessionSampling: testSessionSampling
            )
        )

        var request = URLRequest.mockWith(url: "https://www.example.com")
        request.setValue("custom.key=custom.value,another.key=another.value", forHTTPHeaderField: W3CHTTPHeaders.baggage)

        // When
        let (modifiedRequest, _, _) = handler.modify(
            request: request,
            headerTypes: [.datadog],
            networkContext: NetworkContext(
                rumContext: .mockWith(
                    applicationID: .mockRandom(),
                    sessionID: .mockWith(Self.staleBusSessionID)
                )
            )
        )

        // Then
        let baggageHeader = modifiedRequest.value(forHTTPHeaderField: W3CHTTPHeaders.baggage)
        XCTAssertNotNil(baggageHeader)

        // Verify that both existing and new baggage values are present
        XCTAssertTrue(baggageHeader?.contains("custom.key=custom.value") == true)
        XCTAssertTrue(baggageHeader?.contains("another.key=another.value") == true)
        XCTAssertTrue(baggageHeader?.contains("session.id=abcdef01-2345-6789-abcd-ef0123456789") == true)
    }

    func testGivenRequestWithExistingBaggageHeader_whenTraceContextIsInjectedWithW3C_itMergesBaggageHeaders() throws {
        // Given
        let handler = createHandler(
            distributedTracing: .init(
                samplingRate: .maxSampleRate,
                firstPartyHosts: .init(),
                traceIDGenerator: RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100)),
                spanIDGenerator: RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 0),
                traceContextInjection: .all,
                sessionSampling: testSessionSampling
            )
        )

        var request = URLRequest.mockWith(url: "https://www.example.com")
        request.setValue("custom.key=custom.value,session.id=old.session.id", forHTTPHeaderField: W3CHTTPHeaders.baggage)

        // When
        let (modifiedRequest, _, _) = handler.modify(
            request: request,
            headerTypes: [.tracecontext],
            networkContext: NetworkContext(
                rumContext: .mockWith(
                    applicationID: .mockRandom(),
                    sessionID: .mockWith(Self.staleBusSessionID)
                )
            )
        )

        // Then
        let baggageHeader = modifiedRequest.value(forHTTPHeaderField: W3CHTTPHeaders.baggage)
        XCTAssertNotNil(baggageHeader)

        // Verify that existing custom key is preserved
        XCTAssertTrue(baggageHeader?.contains("custom.key=custom.value") == true)
        // Verify that session.id is overridden with new value
        XCTAssertTrue(baggageHeader?.contains("session.id=abcdef01-2345-6789-abcd-ef0123456789") == true)
        XCTAssertFalse(baggageHeader?.contains("session.id=old.session.id") == true)
    }

    func testGivenRequestWithComplexBaggageHeader_whenTraceContextIsInjected_itMergesBaggageHeadersCorrectly() throws {
        // Given
        let handler = createHandler(
            distributedTracing: .init(
                samplingRate: .maxSampleRate,
                firstPartyHosts: .init(),
                traceIDGenerator: RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100)),
                spanIDGenerator: RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 0),
                traceContextInjection: .all,
                sessionSampling: testSessionSampling
            )
        )

        var request = URLRequest.mockWith(url: "https://www.example.com")
        // This is the complex scenario from the user's requirement
        request.setValue(" toto=1,car= Dacia Sandero ,session.id = 2,testProp=1; testProp2=4;prop3 ", forHTTPHeaderField: W3CHTTPHeaders.baggage)

        // When
        let (modifiedRequest, _, _) = handler.modify(
            request: request,
            headerTypes: [.tracecontext],
            networkContext: NetworkContext(
                rumContext: .mockWith(
                    applicationID: .mockRandom(),
                    sessionID: .mockWith(Self.staleBusSessionID)
                ),
                userConfigurationContext: .init(id: "user123"),
                accountConfigurationContext: .init(id: "account456")
            )
        )

        // Then
        let baggageHeader = modifiedRequest.value(forHTTPHeaderField: W3CHTTPHeaders.baggage)
        XCTAssertNotNil(baggageHeader)

        // Parse the result to verify merging behavior
        let baggageDict = extractBaggageKeyValuePairs(from: baggageHeader!)

        // Verify that new values override previous ones
        XCTAssertEqual(baggageDict["session.id"], "abcdef01-2345-6789-abcd-ef0123456789")

        // Verify that previous values are preserved when not overridden
        XCTAssertEqual(baggageDict["toto"], "1")
        XCTAssertEqual(baggageDict["car"], "Dacia Sandero")
        XCTAssertEqual(baggageDict["testProp"], "1; testProp2=4;prop3")

        // Verify that new values are added
        XCTAssertEqual(baggageDict["user.id"], "user123")
        XCTAssertEqual(baggageDict["account.id"], "account456")

        // Verify all expected keys are present
        XCTAssertEqual(baggageDict.keys.count, 6)
    }

    func testGivenRequestWithoutBaggageHeader_whenTraceContextIsInjected_itAddsBaggageHeader() throws {
        // Given
        let handler = createHandler(
            distributedTracing: .init(
                samplingRate: .maxSampleRate,
                firstPartyHosts: .init(),
                traceIDGenerator: RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100)),
                spanIDGenerator: RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 0),
                traceContextInjection: .all,
                sessionSampling: testSessionSampling
            )
        )

        let request = URLRequest.mockWith(url: "https://www.example.com")

        // When
        let (modifiedRequest, _, _) = handler.modify(
            request: request,
            headerTypes: [.tracecontext],
            networkContext: NetworkContext(
                rumContext: .mockWith(
                    applicationID: .mockRandom(),
                    sessionID: .mockWith(Self.staleBusSessionID)
                )
            )
        )

        // Then
        let baggageHeader = modifiedRequest.value(forHTTPHeaderField: W3CHTTPHeaders.baggage)
        XCTAssertNotNil(baggageHeader)
        XCTAssertEqual(baggageHeader, "session.id=abcdef01-2345-6789-abcd-ef0123456789")
    }

    func testGivenRequestWithBaggageHeader_whenMultipleHeaderTypesAreInjected_itMergesBaggageOnlyOnce() throws {
        // Given
        let handler = createHandler(
            distributedTracing: .init(
                samplingRate: .maxSampleRate,
                firstPartyHosts: .init(),
                traceIDGenerator: RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100)),
                spanIDGenerator: RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 0),
                traceContextInjection: .all,
                sessionSampling: testSessionSampling
            )
        )

        var request = URLRequest.mockWith(url: "https://www.example.com")
        request.setValue("custom.key=custom.value", forHTTPHeaderField: W3CHTTPHeaders.baggage)

        // When
        let (modifiedRequest, _, _) = handler.modify(
            request: request,
            headerTypes: [.datadog, .tracecontext], // Both inject baggage headers
            networkContext: NetworkContext(
                rumContext: .mockWith(
                    applicationID: .mockRandom(),
                    sessionID: .mockWith(Self.staleBusSessionID)
                )
            )
        )

        // Then
        let baggageHeader = modifiedRequest.value(forHTTPHeaderField: W3CHTTPHeaders.baggage)
        XCTAssertNotNil(baggageHeader)

        // Verify that session.id appears only once (not duplicated)
        let sessionIdMatches = baggageHeader?.components(separatedBy: "session.id=").count ?? 0
        XCTAssertEqual(sessionIdMatches, 2) // Original string + 1 occurrence = 2

        // Verify that both custom and session values are present
        XCTAssertTrue(baggageHeader?.contains("custom.key=custom.value") == true)
        XCTAssertTrue(baggageHeader?.contains("session.id=abcdef01-2345-6789-abcd-ef0123456789") == true)
    }

    // MARK: - GraphQL Header Extraction Tests

    func testGivenRequestWithGraphQLHeaders_whenModifyingRequest_itExtractsGraphQLHeadersIntoTraceContext() throws {
        // Given
        let handler = createHandler(
            distributedTracing: .init(
                samplingRate: .maxSampleRate,
                firstPartyHosts: .init(),
                traceIDGenerator: RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100)),
                spanIDGenerator: RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 0),
                traceContextInjection: .all,
                sessionSampling: testSessionSampling
            )
        )

        var mockRequest: URLRequest = .mockWith(url: "https://graphql.example.com/api")
        mockRequest.setValue("GetUser", forHTTPHeaderField: ExpectedGraphQLHeaders.operationName)
        mockRequest.setValue("query", forHTTPHeaderField: ExpectedGraphQLHeaders.operationType)
        mockRequest.setValue("{\"userId\":\"123\"}", forHTTPHeaderField: ExpectedGraphQLHeaders.variables)
        mockRequest.setValue("query GetUser($userId: ID!) { user(id: $userId) { name } }", forHTTPHeaderField: ExpectedGraphQLHeaders.payload)

        // When
        let (_, traceContext, _) = handler.modify(
            request: mockRequest,
            headerTypes: [.datadog],
            networkContext: NetworkContext(
                rumContext: .mockWith(
                    applicationID: .mockRandom(),
                    sessionID: .mockWith(Self.staleBusSessionID)
                )
            )
        )

        // Then
        let graphqlAttributes = try XCTUnwrap(traceContext?.graphql, "GraphQL attributes must be extracted into TraceContext")
        XCTAssertEqual(graphqlAttributes.operationName, "GetUser")
        XCTAssertEqual(graphqlAttributes.operationType, "query")
        XCTAssertEqual(graphqlAttributes.variables, "{\"userId\":\"123\"}")
        XCTAssertEqual(graphqlAttributes.payload, "query GetUser($userId: ID!) { user(id: $userId) { name } }")
    }

    func testGivenRequestWithGraphQLHeaders_whenInterceptionCompletes_itExtractsGraphQLAttributesFromTraceContext() throws {
        let receiveCommand = expectation(description: "Receive RUMStopResourceCommand")
        var stopResourceCommand: RUMStopResourceCommand?
        commandSubscriber.onCommandReceived = { command in
            if let command = command as? RUMStopResourceCommand {
                stopResourceCommand = command
                receiveCommand.fulfill()
            }
        }

        // Given
        let mockRequest: URLRequest = .mockWith(url: "https://graphql.example.com/api")
        let immutableRequest = ImmutableRequest(request: mockRequest)
        let taskInterception = URLSessionTaskInterception(request: immutableRequest, isFirstParty: false, trackingMode: .mockRandom())

        // Register trace context with GraphQL attributes
        let traceContext = TraceContext(
            traceID: .init(idHi: 10, idLo: 100),
            spanID: 100,
            parentSpanID: nil,
            sampleRate: 100,
            samplingPriority: .autoKeep,
            samplingDecisionMaker: .agentRate,
            rumSessionId: "abcdef01-2345-6789-abcd-ef0123456789",
            graphql: GraphQLRequestAttributes(
                operationName: "GetUser",
                operationType: "query",
                variables: "{\"userId\":\"123\"}",
                payload: "query GetUser($userId: ID!) { user(id: $userId) { name } }"
            )
        )
        taskInterception.register(trace: traceContext)

        let response: HTTPURLResponse = .mockResponseWith(statusCode: 200)
        taskInterception.register(response: response, error: nil)

        // When
        handler.interceptionDidComplete(interception: taskInterception)

        // Then
        waitForExpectations(timeout: 0.5, handler: nil)

        let attributes = try XCTUnwrap(stopResourceCommand?.attributes)
        XCTAssertEqual(attributes[CrossPlatformAttributes.graphqlOperationName] as? String, "GetUser")
        XCTAssertEqual(attributes[CrossPlatformAttributes.graphqlOperationType] as? String, "query")
        XCTAssertEqual(attributes[CrossPlatformAttributes.graphqlVariables] as? String, "{\"userId\":\"123\"}")
        XCTAssertEqual(attributes[CrossPlatformAttributes.graphqlPayload] as? String, "query GetUser($userId: ID!) { user(id: $userId) { name } }")
    }

    func testGivenRequestWithGraphQLHeaders_whenInterceptionCompletesWithError_itExtractsGraphQLAttributesFromTraceContext() throws {
        let receiveCommand = expectation(description: "Receive RUMStopResourceWithErrorCommand")
        var stopResourceWithErrorCommand: RUMStopResourceWithErrorCommand?
        commandSubscriber.onCommandReceived = { command in
            if let command = command as? RUMStopResourceWithErrorCommand {
                stopResourceWithErrorCommand = command
                receiveCommand.fulfill()
            }
        }

        // Given
        let mockRequest: URLRequest = .mockWith(url: "https://graphql.example.com/api")
        let immutableRequest = ImmutableRequest(request: mockRequest)
        let taskInterception = URLSessionTaskInterception(request: immutableRequest, isFirstParty: false, trackingMode: .mockRandom())

        // Register trace context with GraphQL attributes
        let traceContext = TraceContext(
            traceID: .init(idHi: 10, idLo: 100),
            spanID: 100,
            parentSpanID: nil,
            sampleRate: 100,
            samplingPriority: .autoKeep,
            samplingDecisionMaker: .agentRate,
            rumSessionId: "abcdef01-2345-6789-abcd-ef0123456789",
            graphql: GraphQLRequestAttributes(
                operationName: "FailedMutation",
                operationType: "mutation"
            )
        )
        taskInterception.register(trace: traceContext)

        let taskError = NSError(domain: "network", code: -1, userInfo: [NSLocalizedDescriptionKey: "Connection failed"])
        taskInterception.register(response: nil, error: taskError)

        // When
        handler.interceptionDidComplete(interception: taskInterception)

        // Then
        waitForExpectations(timeout: 0.5, handler: nil)

        let attributes = try XCTUnwrap(stopResourceWithErrorCommand?.attributes)
        XCTAssertEqual(attributes[CrossPlatformAttributes.graphqlOperationName] as? String, "FailedMutation")
        XCTAssertEqual(attributes[CrossPlatformAttributes.graphqlOperationType] as? String, "mutation")
    }

    // MARK: - Deterministic Sampling Tests

    func testGivenSameSessionID_withDeterministicSampling_itProducesConsistentSamplingDecision() throws {
        // Given
        let sessionUUID: UUID = .mockWith("12345678-1234-4abc-9def-123456789abc")
        let sessionSampling = SessionSamplerMock(
            identity: .init(
                sessionID: sessionUUID.uuidString.lowercased(),
                sampler: DeterministicSampler(uuid: sessionUUID, samplingRate: .maxSampleRate)
            )
        )
        let handler = createHandler(
            distributedTracing: .init(
                samplingRate: 50,
                firstPartyHosts: .init(),
                traceIDGenerator: RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100)),
                spanIDGenerator: RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 1),
                traceContextInjection: .all,
                sessionSampling: sessionSampling
            )
        )

        // When - Make multiple requests while the same session is active
        var samplingDecisions: [SamplingPriority] = []
        for _ in 1...10 {
            let (_, traceContext, _) = handler.modify(
                request: .mockWith(url: "https://www.example.com"),
                headerTypes: [.datadog],
                networkContext: nil
            )
            samplingDecisions.append(traceContext?.samplingPriority ?? .autoDrop)
        }

        // Then - All sampling decisions should be the same
        let firstDecision = try XCTUnwrap(samplingDecisions.first)
        XCTAssertTrue(samplingDecisions.allSatisfy { $0 == firstDecision }, "All sampling decisions for the same session should be identical")
    }

    func testGivenGraphQLResponseBodyWithErrors_whenInterceptionCompletes_itExtractsErrors() throws {
        let receiveCommand = expectation(description: "Receive RUMStopResourceCommand")
        var stopResourceCommand: RUMStopResourceCommand?
        commandSubscriber.onCommandReceived = { command in
            if let command = command as? RUMStopResourceCommand {
                stopResourceCommand = command
                receiveCommand.fulfill()
            }
        }

        // Given
        var mockRequest: URLRequest = .mockWith(url: "https://graphql.example.com/api")
        mockRequest.setValue("GetUser", forHTTPHeaderField: ExpectedGraphQLHeaders.operationName)

        let responseWithErrors = """
        {
            "errors": [{"message": "Not found"}],
            "data": null
        }
        """

        let immutableRequest = ImmutableRequest(request: mockRequest)
        let taskInterception = URLSessionTaskInterception(request: immutableRequest, isFirstParty: false, trackingMode: .mockRandom())
        let response: HTTPURLResponse = .mockWith(statusCode: 200, mimeType: "application/json")
        taskInterception.register(nextData: responseWithErrors.data(using: .utf8)!)
        taskInterception.register(response: response, error: nil)

        // When
        handler.interceptionDidComplete(interception: taskInterception)

        // Then
        waitForExpectations(timeout: 0.5, handler: nil)

        let attributes = try XCTUnwrap(stopResourceCommand?.attributes)
        XCTAssertNotNil(attributes[CrossPlatformAttributes.graphqlErrors])
        let errorsString = try XCTUnwrap(attributes[CrossPlatformAttributes.graphqlErrors] as? String)
        XCTAssertTrue(errorsString.contains("Not found"))
    }

    func testGivenGraphQLResponseWithNonJSONContentType_whenInterceptionCompletes_itDoesNotParseErrors() throws {
        let receiveCommand = expectation(description: "Receive RUMStopResourceCommand")
        var stopResourceCommand: RUMStopResourceCommand?
        commandSubscriber.onCommandReceived = { command in
            if let command = command as? RUMStopResourceCommand {
                stopResourceCommand = command
                receiveCommand.fulfill()
            }
        }

        // Given
        var mockRequest: URLRequest = .mockWith(url: "https://graphql.example.com/api")
        mockRequest.setValue("GetUser", forHTTPHeaderField: ExpectedGraphQLHeaders.operationName)

        let responseWithErrors = """
        {
            "errors": [{"message": "Not found"}],
            "data": null
        }
        """

        let immutableRequest = ImmutableRequest(request: mockRequest)
        let taskInterception = URLSessionTaskInterception(request: immutableRequest, isFirstParty: false, trackingMode: .mockRandom())
        let nonJSONResponse: HTTPURLResponse = .mockWith(statusCode: 200, mimeType: "text/html")
        taskInterception.register(nextData: responseWithErrors.data(using: .utf8)!)
        taskInterception.register(response: nonJSONResponse, error: nil)

        // When
        handler.interceptionDidComplete(interception: taskInterception)

        // Then
        waitForExpectations(timeout: 0.5, handler: nil)

        XCTAssertNil(stopResourceCommand?.attributes[CrossPlatformAttributes.graphqlErrors])
    }

    // MARK: - LLM Requests

    func testGivenStreamedLLMResponse_whenInterceptionCompletes_itAddsLLMAttributes() throws {
        let receiveCommand = expectation(description: "Receive RUMStopResourceCommand")
        var stopResourceCommand: RUMStopResourceCommand?
        commandSubscriber.onCommandReceived = { command in
            if let command = command as? RUMStopResourceCommand {
                stopResourceCommand = command
                receiveCommand.fulfill()
            }
        }

        // Given
        let stream = """
        data: {"model":"gpt-4o-mini-2024-07-18","choices":[{"delta":{"content":"Hi"},"finish_reason":null}],"usage":null}

        data: {"model":"gpt-4o-mini-2024-07-18","choices":[{"delta":{},"finish_reason":"stop"}],"usage":null}

        data: {"model":"gpt-4o-mini-2024-07-18","choices":[],"usage":{"prompt_tokens":12,"completion_tokens":3,"total_tokens":15}}

        data: [DONE]

        """
        let requestStart: Date = .mockDecember15th2019At10AMUTC()
        var urlRequest: URLRequest = .mockWith(url: "https://api.openai.com/v1/chat/completions")
        urlRequest.httpBody = Data(#"{"model":"gpt-4o-mini","stream":true}"#.utf8)
        urlRequest.setValue("Bearer test-key", forHTTPHeaderField: "Authorization")
        let request = ImmutableRequest(request: urlRequest)
        let taskInterception = URLSessionTaskInterception(request: request, isFirstParty: false, trackingMode: .registeredDelegate)
        taskInterception.register(startDate: requestStart)
        // Four chunks: the longest gap is 1 s, and 1.2 s pass between the first and the last one.
        [0.5, 0.6, 1.6, 1.7].forEach { taskInterception.register(chunkDate: requestStart.addingTimeInterval($0)) }
        taskInterception.register(nextData: Data(stream.utf8))
        let response = try XCTUnwrap(HTTPURLResponse(
            url: .mockAny(),
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Type": "text/event-stream", "openai-processing-ms": "420"]
        ))
        taskInterception.register(response: response, error: nil)

        // When
        handler.interceptionDidComplete(interception: taskInterception)

        // Then
        waitForExpectations(timeout: 0.5, handler: nil)

        let attributes = try XCTUnwrap(stopResourceCommand?.attributes)
        XCTAssertEqual(attributes["llm.model_provider"] as? String, "openai")
        XCTAssertEqual(attributes["llm.requested_model"] as? String, "gpt-4o-mini")
        XCTAssertEqual(attributes["llm.model_name"] as? String, "gpt-4o-mini-2024-07-18")
        XCTAssertEqual(attributes["llm.finish_reason"] as? String, "stop")
        XCTAssertEqual(attributes["llm.client_side_key"] as? Bool, true)
        XCTAssertEqual(attributes["llm.input_tokens"] as? Int, 12)
        XCTAssertEqual(attributes["llm.output_tokens"] as? Int, 3)
        XCTAssertEqual(attributes["llm.total_tokens"] as? Int, 15)
        XCTAssertEqual(try XCTUnwrap(attributes["llm.estimated_cost"] as? Double), 0.0000036, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(attributes["llm.time_to_first_token"] as? Double), 0.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(attributes["llm.provider_processing_time"] as? Double), 0.42, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(attributes["llm.longest_network_gap"] as? Double), 1.0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(attributes["llm.time_per_output_token"] as? Double), 0.4, accuracy: 0.001)
    }

    func testGivenStreamedLLMErrorResponse_whenInterceptionCompletes_itDoesNotAddTimeToFirstToken() throws {
        let receiveCommand = expectation(description: "Receive RUMStopResourceCommand")
        var stopResourceCommand: RUMStopResourceCommand?
        commandSubscriber.onCommandReceived = { command in
            if let command = command as? RUMStopResourceCommand {
                stopResourceCommand = command
                receiveCommand.fulfill()
            }
        }

        // Given - Gemini sends errors as `text/event-stream` when streaming was requested
        let errorBody = #"{"error":{"code":503,"message":"This model is currently experiencing high demand.","status":"UNAVAILABLE"}}"#
        let requestStart: Date = .mockDecember15th2019At10AMUTC()
        let request = ImmutableRequest(request: .mockWith(url: "https://generativelanguage.googleapis.com/v1beta/models/m:streamGenerateContent?alt=sse"))
        let taskInterception = URLSessionTaskInterception(request: request, isFirstParty: false, trackingMode: .registeredDelegate)
        taskInterception.register(startDate: requestStart)
        taskInterception.register(chunkDate: requestStart.addingTimeInterval(0.9))
        taskInterception.register(nextData: Data(errorBody.utf8))
        taskInterception.register(response: HTTPURLResponse.mockWith(statusCode: 503, mimeType: "text/event-stream"), error: nil)

        // When
        handler.interceptionDidComplete(interception: taskInterception)

        // Then
        waitForExpectations(timeout: 0.5, handler: nil)

        let attributes = try XCTUnwrap(stopResourceCommand?.attributes)
        XCTAssertEqual(attributes["llm.model_provider"] as? String, "google")
        XCTAssertEqual(attributes["llm.requested_model"] as? String, "m", "Gemini puts the model in the URL path")
        XCTAssertEqual(attributes["llm.client_side_key"] as? Bool, false)
        XCTAssertNil(attributes["llm.time_to_first_token"], "A failed request has no answer, so it has no time to first token")
        XCTAssertNil(attributes["llm.time_per_output_token"])
    }

    // MARK: - Disallow List

    func testGivenDisallowedURL_whenInterceptionStartsAndCompletes_itDoesNotSendAnyRUMCommand() throws {
        // Given
        let handler = createHandler(disallowList: DisallowList(["https://excluded.example.com/"]))
        commandSubscriber.onCommandReceived = { _ in XCTFail("No RUM command should be sent for a disallowed URL") }

        let request: ImmutableRequest = .mockWith(url: URL(string: "https://excluded.example.com/")!)
        let taskInterception = URLSessionTaskInterception(request: request, isFirstParty: .random(), trackingMode: .mockRandom())
        taskInterception.register(metrics: .mockAny())
        taskInterception.register(response: .mockResponseWith(statusCode: 200), error: nil)

        // When & Then (fails via `onCommandReceived` above if any RUM command is sent)
        handler.interceptionDidStart(interception: taskInterception, capturedStates: [])
        handler.interceptionDidComplete(interception: taskInterception)
    }

    func testGivenDisallowedURL_whenInterceptionStarts_itDoesNotRegisterRUMOriginOnInterception() throws {
        // Given
        let handler = createHandler(disallowList: DisallowList(["https://excluded.example.com/"]))
        let request: ImmutableRequest = .mockWith(url: URL(string: "https://excluded.example.com/")!)
        let taskInterception = URLSessionTaskInterception(request: request, isFirstParty: .random(), trackingMode: .mockRandom())

        // When
        handler.interceptionDidStart(interception: taskInterception, capturedStates: [])

        // Then
        XCTAssertNil(taskInterception.origin)
    }

    func testGivenNonDisallowedURL_whenDisallowListIsConfigured_itStartsRUMResourceAsUsual() throws {
        let receiveCommand = expectation(description: "Receive RUM command")
        commandSubscriber.onCommandReceived = { _ in receiveCommand.fulfill() }

        // Given
        let handler = createHandler(disallowList: DisallowList(["https://excluded.example.com/"]))
        let request: ImmutableRequest = .mockWith(url: URL(string: "https://allowed.example.com/")!)
        let taskInterception = URLSessionTaskInterception(request: request, isFirstParty: .random(), trackingMode: .mockRandom())

        // When
        handler.interceptionDidStart(interception: taskInterception, capturedStates: [])

        // Then
        waitForExpectations(timeout: 0.5, handler: nil)
        XCTAssertTrue(commandSubscriber.lastReceivedCommand is RUMStartResourceCommand)
    }

    // MARK: - Helper Methods

    private func extractBaggageKeyValuePairs(from header: String) -> [String: String] {
        var dict: [String: String] = [:]
        let fields = header.split(separator: ",")

        for field in fields {
            let fieldString = String(field)
            if let equalIndex = fieldString.firstIndex(of: "=") {
                let key = fieldString[..<equalIndex].trimmingCharacters(in: .whitespaces)
                let value = fieldString[fieldString.index(after: equalIndex)...].trimmingCharacters(in: .whitespaces)
                if !key.isEmpty {
                    dict[key] = value
                }
            }
        }

        return dict
    }

    // MARK: - Synchronous RUM session sampling

    /*
     These tests deliberately pass `networkContext: nil`. That is the early-request window: the
     message bus has not delivered a RUM context yet, which is when the tracing headers used to be
     dropped. The handler now reads RUM's sampling store instead, so a decision and a session ID are
     available on the calling thread. See RUM-17921.
     */

    /// A session UUID whose Knuth hash fraction is roughly 6.4%: kept at a 20% rate applied alone,
    /// dropped at the 2% that composing 20% with a 10% session rate produces.
    private static let policyVectorUUID = UUID(uuidString: "a1b2c3d4-e5f6-7890-abcd-ceb01cf21171")!
    private static let policyVectorSessionID = "a1b2c3d4-e5f6-7890-abcd-ceb01cf21171"

    private func makeSessionSampling(sessionRate: SampleRate = 10) -> SessionSamplerMock {
        SessionSamplerMock(
            identity: .init(
                sessionID: Self.policyVectorSessionID,
                sampler: DeterministicSampler(uuid: Self.policyVectorUUID, samplingRate: sessionRate)
            )
        )
    }

    private func makeDistributedTracing(
        samplingRate: SampleRate,
        sessionSampling: SessionSampler?
    ) -> DistributedTracing {
        .init(
            samplingRate: samplingRate,
            firstPartyHosts: .init(),
            traceIDGenerator: RelativeTracingUUIDGenerator(startingFrom: .init(idHi: 10, idLo: 100)),
            spanIDGenerator: RelativeSpanIDGenerator(startingFrom: 100, advancingByCount: 0),
            traceContextInjection: .all,
            sessionSampling: sessionSampling
        )
    }

    func testGivenARUMSession_itComposesTheTracingRateWithTheSessionRate() throws {
        // Given
        let sessionSampling = makeSessionSampling()
        let handler = createHandler(
            distributedTracing: makeDistributedTracing(samplingRate: 20, sessionSampling: sessionSampling)
        )

        // When — no `networkContext`, so nothing here comes from the message bus
        let (request, traceContext, _) = handler.modify(
            request: .mockWith(url: "https://www.example.com"),
            headerTypes: [.datadog],
            networkContext: nil
        )

        // Then — 20% of a 10% session is an effective 2%, which drops this vector. `modify` returns
        // no trace context for a dropped request, and `.all` injection still writes the headers with
        // priority 0 so the backend agrees with the decision.
        XCTAssertNil(traceContext)
        XCTAssertEqual(
            request.value(forHTTPHeaderField: TracingHTTPHeaders.samplingPriorityField),
            "0",
            "The tracing rate is a share of the session, so it must be composed with the session rate"
        )
        XCTAssertEqual(sessionSampling.requests.map(\.policy), [.combinedWithSessionRate])
        XCTAssertEqual(sessionSampling.requests.map(\.rate), [20])
    }

    func testGivenARUMSession_itKeepsTheRequestWhenTheComposedRateAllowsIt() throws {
        // Given — a 100% session rate leaves the tracing rate untouched
        let handler = createHandler(
            distributedTracing: makeDistributedTracing(
                samplingRate: 100,
                sessionSampling: makeSessionSampling(sessionRate: .maxSampleRate)
            )
        )

        // When
        let (request, traceContext, _) = handler.modify(
            request: .mockWith(url: "https://www.example.com"),
            headerTypes: [.datadog],
            networkContext: nil
        )

        // Then
        XCTAssertTrue(try XCTUnwrap(traceContext).samplingPriority.isKept)
        XCTAssertEqual(request.value(forHTTPHeaderField: TracingHTTPHeaders.samplingPriorityField), "1")
    }

    func testGivenARUMSession_itInjectsTheSessionIDTheDecisionWasMadeFor() throws {
        // Given
        let handler = createHandler(
            distributedTracing: makeDistributedTracing(
                samplingRate: .maxSampleRate,
                sessionSampling: makeSessionSampling(sessionRate: .maxSampleRate)
            )
        )

        // When
        let (_, traceContext, _) = handler.modify(
            request: .mockWith(url: "https://www.example.com"),
            headerTypes: [.datadog],
            networkContext: nil
        )

        // Then
        XCTAssertEqual(try XCTUnwrap(traceContext).rumSessionId, Self.policyVectorSessionID)
    }

    func testWithNoRUMSession_itFallsBackToRandomSamplingAndInjectsNoSessionID() throws {
        // Given — RUM enabled but between sessions, or no store wired at all
        let handler = createHandler(
            distributedTracing: makeDistributedTracing(
                samplingRate: .maxSampleRate,
                sessionSampling: SessionSamplerMock()
            )
        )

        // When
        let (_, traceContext, _) = handler.modify(
            request: .mockWith(url: "https://www.example.com"),
            headerTypes: [.datadog],
            networkContext: nil
        )

        // Then — a decision is still made, it just is not tied to a session
        let injected = try XCTUnwrap(traceContext)
        XCTAssertTrue(injected.samplingPriority.isKept, "A 100% tracing rate keeps every request")
        XCTAssertNil(injected.rumSessionId)
    }
}

// MARK: - Test Helpers

struct ExpectedGraphQLHeaders {
    static let operationName: String = "_dd-custom-header-graph-ql-operation-name"
    static let operationType: String = "_dd-custom-header-graph-ql-operation-type"
    static let variables: String = "_dd-custom-header-graph-ql-variables"
    static let payload: String = "_dd-custom-header-graph-ql-payload"
}

extension URLSessionRUMResourcesHandlerTests {
    func testGivenResponseAndMissingBodyError_whenCompleting_itReportsOnlyNetworkError() throws {
        try assertTransferCompletion(status: 200, body: nil, error: URLError(.networkConnectionLost))
    }

    func testGivenResponseAndPartialBodyError_whenCompleting_itPreservesErrorMetricsAndAttributes() throws {
        try assertTransferCompletion(status: 200, body: Data("part".utf8), error: URLError(.networkConnectionLost), metrics: true)
    }

    func testGivenCompleteBody_whenCompleting_itReportsResource() throws {
        try assertTransferCompletion(status: 200, body: Data("complete".utf8), error: nil)
    }

    func testGivenCompleteBodyWithMetrics_whenCompleting_itPreservesDeliveryTypeAndTransferSize() throws {
        try assertTransferCompletion(status: 200, body: Data("complete".utf8), error: nil, metrics: true)
    }

    func testGivenSuccessfulHEAD_whenCompleting_itReportsEmptyResource() throws {
        try assertTransferCompletion(status: 200, body: Data(), error: nil, method: "HEAD")
    }

    func testGivenSuccessful204_whenCompleting_itReportsEmptyResource() throws {
        try assertTransferCompletion(status: 204, body: Data(), error: nil)
    }

    func testGivenNoResponseError_whenCompleting_itPreservesNetworkError() throws {
        try assertTransferCompletion(status: nil, body: nil, error: URLError(.cannotConnectToHost))
    }

    func testGivenCompleteHTTPErrorResponse_whenCompleting_itPreservesResourcePolicy() throws {
        try assertTransferCompletion(status: 404, body: Data("missing".utf8), error: nil)
    }

    private func assertTransferCompletion(
        status: Int?,
        body: Data?,
        error: Error?,
        method: String = "GET",
        metrics: Bool = false,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        var request = URLRequest(url: URL(string: "https://example.com/transfer")!)
        request.httpMethod = method
        let interception = URLSessionTaskInterception(request: .init(request: request), isFirstParty: false, trackingMode: .automatic)
        let response = status.map { HTTPURLResponse(url: request.url!, statusCode: $0, httpVersion: "HTTP/1.1", headerFields: ["Content-Length": "128"])! }
        if let body { interception.register(nextData: body) }
        if metrics { interception.register(metrics: .mockWith(deliveryType: .cache, transferSize: 128)) }
        interception.register(response: response, error: error)
        var providerCalls = 0
        let handler = createHandler(rumAttributesProvider: { providedRequest, providedResponse, providedData, providedError in
            providerCalls += 1
            XCTAssertEqual(providedRequest.httpMethod, method, file: file, line: line)
            XCTAssertEqual((providedResponse as? HTTPURLResponse)?.statusCode, status, file: file, line: line)
            XCTAssertEqual(providedData, body, file: file, line: line)
            XCTAssertEqual((providedError as NSError?)?.code, (error as NSError?)?.code, file: file, line: line)
            return ["transfer.control": "preserved"]
        })
        handler.interceptionDidComplete(interception: interception)
        let commands = commandSubscriber.receivedCommands
        XCTAssertEqual(providerCalls, 1, file: file, line: line)
        XCTAssertEqual(commands.count, metrics ? 2 : 1, file: file, line: line)
        XCTAssertEqual(commands.compactMap { $0 as? RUMAddResourceMetricsCommand }.count, metrics ? 1 : 0, file: file, line: line)
        if metrics {
            let command = try XCTUnwrap(commands.first as? RUMAddResourceMetricsCommand, file: file, line: line)
            XCTAssertEqual(command.resourceKey, interception.identifier.uuidString, file: file, line: line)
            XCTAssertEqual(command.metrics.deliveryType, .cache, file: file, line: line)
            XCTAssertEqual(command.metrics.transferSize, 128, file: file, line: line)
        }
        let successes = commands.compactMap { $0 as? RUMStopResourceCommand }
        let failures = commands.compactMap { $0 as? RUMStopResourceWithErrorCommand }
        XCTAssertEqual(successes.count, error == nil ? 1 : 0, file: file, line: line)
        XCTAssertEqual(failures.count, error == nil ? 0 : 1, file: file, line: line)
        if error != nil {
            let failure = try XCTUnwrap(failures.first, file: file, line: line)
            XCTAssertEqual(failure.resourceKey, interception.identifier.uuidString, file: file, line: line)
            XCTAssertEqual(failure.httpStatusCode, status, file: file, line: line)
            XCTAssertEqual(failure.errorSource, .network, file: file, line: line)
            XCTAssertTrue(failure.isNetworkError, file: file, line: line)
            XCTAssertEqual(failure.attributes["transfer.control"] as? String, "preserved", file: file, line: line)
            XCTAssertEqual(Set(failure.attributes.keys), ["transfer.control"], file: file, line: line)
        } else {
            let success = try XCTUnwrap(successes.first, file: file, line: line)
            XCTAssertEqual(success.resourceKey, interception.identifier.uuidString, file: file, line: line)
            XCTAssertEqual(success.httpStatusCode, status, file: file, line: line)
            XCTAssertEqual(success.attributes["transfer.control"] as? String, "preserved", file: file, line: line)
        }
    }
}
