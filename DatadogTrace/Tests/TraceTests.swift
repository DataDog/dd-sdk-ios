/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
@_spi(Internal)
@testable import DatadogInternal
@testable import DatadogTrace

class TraceTests: XCTestCase {
    private var core: FeatureRegistrationCoreMock! // swiftlint:disable:this implicitly_unwrapped_optional
    private var config: Trace.Configuration! // swiftlint:disable:this implicitly_unwrapped_optional

    override func setUpWithError() throws {
        core = FeatureRegistrationCoreMock()
        config = Trace.Configuration()
    }

    override func tearDown() {
        core = nil
        config = nil
        XCTAssertEqual(FeatureRegistrationCoreMock.referenceCount, 0)
    }

    func testWhenNotEnabled_thenTracerIsNotAvailable() {
        // When
        XCTAssertNil(core.get(feature: TraceFeature.self))

        // Then
        XCTAssertTrue(Tracer.shared(in: core) is DDNoopTracer)
    }

    func testWhenEnabledInNOPCore_itPrintsError() {
        let printFunction = PrintFunctionSpy()
        consolePrint = printFunction.print
        defer { consolePrint = { message, _ in print(message) } }

        // When
        Trace.enable(with: config, in: NOPDatadogCore())

        // Then
        XCTAssertEqual(
            printFunction.printedMessage,
            "🔥 Datadog SDK usage error: Datadog SDK must be initialized before calling `Trace.enable(with:)`."
        )
    }

    func testWhenEnabled_thenTracerIsAvailable() {
        // When
        Trace.enable(with: config, in: core)
        XCTAssertNotNil(core.get(feature: TraceFeature.self))

        // Then
        XCTAssertTrue(Tracer.shared(in: core) is DatadogTracer)
    }

    // MARK: - Remote Configuration

    func testWhenEnabledWithRemoteTrace_itDoesNotChangeSampleRateNorNetworkInstrumentation() {
        // Given no in-code URLSession tracking, but a remote `trace` namespace with a full configuration
        config = Trace.Configuration(urlSessionTracking: nil)
        core.remoteConfiguration = .mockWith(
            trace: .init(
                sampleRate: 55,
                traceContextInjection: .all,
                tracedHosts: [
                    .init(host: "api.example.com", propagatorTypes: [.datadog, .b3]),
                    .init(host: "example.com", propagatorTypes: [.datadog, .b3])
                ]
            )
        )

        // When
        Trace.enable(with: config, in: core)

        // Then
        let tracer = Tracer.shared(in: core).dd
        XCTAssertEqual(tracer.samplerProvider.sampler.samplingRate, config.sampleRate, "Remote `trace` sample rate applies to network requests, not to manual spans")
        XCTAssertNil(
            core.get(feature: NetworkInstrumentationFeature.self),
            "Remote `trace` is merged into `Datadog.Configuration.urlSessionInstrumentation` at SDK initialization, not when Trace is enabled"
        )
    }

    func testWhenEnabledWithNoRemoteConfiguration_itUsesInCodeConfiguration() {
        // Given
        config = Trace.Configuration(urlSessionTracking: nil)
        core.remoteConfiguration = nil

        // When
        Trace.enable(with: config, in: core)

        // Then
        XCTAssertNotNil(core.get(feature: TraceFeature.self))
        XCTAssertNil(
            core.get(feature: NetworkInstrumentationFeature.self),
            "Without remote configuration, Trace must behave exactly as configured in-code"
        )
    }

    // MARK: - Configuration Tests

    func testWhenEnabledWithDefaultConfiguration() throws {
        // When
        Trace.enable(in: core)

        // Then
        let tracer = Tracer.shared(in: core).dd
        let trace = try XCTUnwrap(core.get(feature: TraceFeature.self))
        XCTAssertEqual(tracer.samplerProvider.sampler.samplingRate, 100)
        XCTAssertNil(tracer.spanEventBuilder.service)
        XCTAssertNil(tracer.loggingIntegration.service)
        XCTAssertTrue(tracer.tags.isEmpty)
        XCTAssertNil(core.get(feature: NetworkInstrumentationFeature.self))
        XCTAssertEqual(tracer.spanEventBuilder.networkInfoEnabled, false)
        XCTAssertNil(tracer.spanEventBuilder.eventsMapper)
        XCTAssertNil((trace.requestBuilder as? TracingRequestBuilder)?.customIntakeURL)
    }

    func testWhenEnabledWithSampleRate() {
        // Given
        let random: Float = .mockRandom(min: 0, max: 100)
        config.sampleRate = random

        // When
        Trace.enable(with: config, in: core)

        // Then
        let tracer = Tracer.shared(in: core).dd
        XCTAssertEqual(tracer.samplerProvider.sampler.samplingRate, random, accuracy: 0.001)
    }

    func testWhenEnabled_itUpdateCoreContext() {
        let core = PassthroughCoreMock()
        XCTAssertNil(core.context.additionalContext(ofType: TraceCoreContext.ActiveSpanProvider.self))

        // When
        Trace.enable(with: config, in: core)

        // Then
        XCTAssertNotNil(core.context.additionalContext(ofType: TraceCoreContext.ActiveSpanProvider.self))
    }

    func testWhenEnabledWithService() {
        // Given
        let random: String = .mockRandom()
        config.service = random

        // When
        Trace.enable(with: config, in: core)

        // Then
        let tracer = Tracer.shared(in: core).dd
        XCTAssertEqual(tracer.spanEventBuilder.service, random)
        XCTAssertEqual(tracer.loggingIntegration.service, random)
    }

    func testWhenEnabledWithTags() {
        // Given
        let random = mockRandomAttributes()
        config.tags = random

        // When
        Trace.enable(with: config, in: core)

        // Then
        let tracer = Tracer.shared(in: core).dd
        DDAssertDictionariesEqual(tracer.tags, random)
    }

    func testWhenEnabledWithURLSessionTracking() throws {
        // Given
        // swiftlint:disable opening_brace
        oneOf([
            { try? self.core.register(urlSessionInstrumentation: .init(firstPartyHostsTracing: .trace(hosts: ["example.com"])))
            self.config.urlSessionTracking = .init()
            },
            { try? self.core.register(urlSessionInstrumentation: .init(firstPartyHostsTracing: .traceWithHeaders(hostsWithHeaders: ["example.com": [.datadog, .b3]])))
            self.config.urlSessionTracking = .init()
            },
        ])
        // swiftlint:enable opening_brace

        // When
        Trace.enable(with: config, in: core)

        // Then
        let networkInstrumentation = try XCTUnwrap(
            core.get(feature: NetworkInstrumentationFeature.self),
            "It should enable `NetworkInstrumentationFeature`"
        )
        let tracingHandler = try XCTUnwrap(
            networkInstrumentation.handlers.firstElement(of: TracingURLSessionHandler.self),
            "It should register `TracingURLSessionHandler` to `NetworkInstrumentationFeature`"
        )
        XCTAssertEqual(tracingHandler.samplingRate, 100)
    }

    func testWhenEnabledWithURLSessionTrackingWithoutFirstPartyHosts_itWarnsAndDoesNotTrackRequests() throws {
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }

        // Given
        config.urlSessionTracking = .init()

        // When
        Trace.enable(with: config, in: core)

        // Then
        XCTAssertNil(core.get(feature: NetworkInstrumentationFeature.self)?.handlers.firstElement(of: TracingURLSessionHandler.self))
        XCTAssertEqual(
            dd.logger.warnLog?.message,
            """
            Trace `urlSessionTracking` is set, but no first-party hosts are configured: Trace only creates spans for
            first-party requests. Set `firstPartyHostsTracing` in `Datadog.Configuration.urlSessionInstrumentation`.
            """
        )
    }

    func testWhenEnabledWithURLSessionTracking_itUsesSharedTraceContextInjection() throws {
        // Given
        let injection = TraceContextInjection.allCases.randomElement()!
        try core.register(urlSessionInstrumentation: .init(firstPartyHostsTracing: .trace(hosts: ["example.com"], traceControlInjection: injection)))
        config.urlSessionTracking = .init()

        // When
        Trace.enable(with: config, in: core)

        // Then
        let tracingHandler = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self)?.handlers.firstElement(of: TracingURLSessionHandler.self))
        XCTAssertEqual(tracingHandler.traceContextInjection, injection)
        XCTAssertEqual(tracingHandler.precedence, .trace)
        XCTAssertTrue(tracingHandler.records(request: .mockAny()))
    }

    func testWhenEnabledWithURLSessionTrackingAndCustomRedactedStatusCodes() throws {
        // Given
        try? core.register(urlSessionInstrumentation: .init(firstPartyHostsTracing: .trace(hosts: ["example.com"])))
            config.urlSessionTracking = .init(redactedStatusCodes: [401])

        // When
        Trace.enable(with: config, in: core)

        // Then
        let networkInstrumentation = try XCTUnwrap(
            core.get(feature: NetworkInstrumentationFeature.self)
        )
        let tracingHandler = try XCTUnwrap(
            networkInstrumentation.handlers.firstElement(of: TracingURLSessionHandler.self)
        )
        XCTAssertEqual(tracingHandler.redactedStatusCodes, [401])
    }

    func testWhenEnabledWithURLSessionTrackingAndCustomSampleRate() throws {
        // Given
        let random: Float = .mockRandom(min: 0, max: 100)
        // swiftlint:disable opening_brace
        oneOf([
            { try? self.core.register(urlSessionInstrumentation: .init(firstPartyHostsTracing: .trace(hosts: ["example.com"], sampleRate: random)))
            self.config.urlSessionTracking = .init()
            },
            { try? self.core.register(urlSessionInstrumentation: .init(firstPartyHostsTracing: .traceWithHeaders(hostsWithHeaders: ["example.com": [.datadog, .b3]], sampleRate: random)))
            self.config.urlSessionTracking = .init()
            },
        ])
        // swiftlint:enable opening_brace

        // When
        Trace.enable(with: config, in: core)

        // Then
        let networkInstrumentation = try XCTUnwrap(
            core.get(feature: NetworkInstrumentationFeature.self),
            "It should enable `NetworkInstrumentationFeature`"
        )
        let tracingHandler = try XCTUnwrap(
            networkInstrumentation.handlers.firstElement(of: TracingURLSessionHandler.self),
            "It should register `TracingURLSessionHandler` to `NetworkInstrumentationFeature`"
        )
        XCTAssertEqual(tracingHandler.samplingRate, random, accuracy: 0.001)
    }

    func testWhenEnabledWithBundleWithRUM() throws {
        // Given
        let random: Bool = .mockRandom()
        config.bundleWithRumEnabled = random

        // When
        Trace.enable(with: config, in: core)

        // Then
        let tracer = Tracer.shared(in: core).dd
        XCTAssertEqual(tracer.spanEventBuilder.bundleWithRUM, random)
    }

    func testWhenEnabledWithSendNetworkInfo() {
        // Given
        let random: Bool = .mockRandom()
        config.networkInfoEnabled = random

        // When
        Trace.enable(with: config, in: core)

        // Then
        let tracer = Tracer.shared(in: core).dd
        XCTAssertEqual(tracer.spanEventBuilder.networkInfoEnabled, random)
        XCTAssertEqual(tracer.loggingIntegration.networkInfoEnabled, random)
    }

    func testWhenEnabledWithStatsComputation() {
        // Given
        let random: Bool = .mockRandom()
        config.statsComputationEnabled = random

        // When
        Trace.enable(with: config, in: core)

        // Then
        let tracer = Tracer.shared(in: core).dd
        XCTAssertEqual(tracer.spanEventBuilder.statsComputationEnabled, random)
    }

    @available(*, deprecated)
    func testWhenEnabledWithDeprecatedClientSideStatsFlag_itEnablesStatsComputation() {
        // Given
        config.featureFlags[.clientSideStats] = true

        // When
        Trace.enable(with: config, in: core)

        // Then
        let tracer = Tracer.shared(in: core).dd
        XCTAssertTrue(tracer.spanEventBuilder.statsComputationEnabled)
    }

    func testWhenEnabledWithStatsComputation_itReportsItInConfigurationTelemetry() throws {
        // Given
        let telemetry = TelemetryReceiverMock()
        let core = PassthroughCoreMock(messageReceiver: telemetry)
        let random: Bool = .mockRandom()
        config.statsComputationEnabled = random

        // When
        Trace.enable(with: config, in: core)

        // Then
        let configuration = try XCTUnwrap(telemetry.messages.firstConfiguration())
        XCTAssertEqual(configuration.useClientSideStats, random)
    }

    @available(*, deprecated)
    func testWhenEnabledWithDeprecatedClientSideStatsFlag_itReportsStatsComputationInConfigurationTelemetry() throws {
        // Given
        let telemetry = TelemetryReceiverMock()
        let core = PassthroughCoreMock(messageReceiver: telemetry)
        config.featureFlags[.clientSideStats] = true

        // When
        Trace.enable(with: config, in: core)

        // Then
        let configuration = try XCTUnwrap(telemetry.messages.firstConfiguration())
        XCTAssertTrue(try XCTUnwrap(configuration.useClientSideStats))
    }

    func testWhenEnabledWithEventMapper() {
        // Given
        let random: Bool = .mockRandom()
        config.networkInfoEnabled = random

        // When
        Trace.enable(with: config, in: core)

        // Then
        let tracer = Tracer.shared(in: core).dd
        XCTAssertEqual(tracer.spanEventBuilder.networkInfoEnabled, random)
        XCTAssertEqual(tracer.loggingIntegration.networkInfoEnabled, random)
    }

    func testWhenEnabledWithCustomEndpoint() throws {
        // Given
        let random: URL = .mockRandom()
        config.customEndpoint = random

        // When
        Trace.enable(with: config, in: core)

        // Then
        let trace = try XCTUnwrap(core.get(feature: TraceFeature.self))
        XCTAssertEqual((trace.requestBuilder as? TracingRequestBuilder)?.customIntakeURL, random)
    }

    func testWhenEnabledWithDebugSDKArgument() throws {
        // Given
        let random: Float = .mockRandom(min: 0, max: 100)
        config.sampleRate = random
        // swiftlint:disable opening_brace
        oneOf([
            { try? self.core.register(urlSessionInstrumentation: .init(firstPartyHostsTracing: .trace(hosts: [], sampleRate: random)))
            self.config.urlSessionTracking = .init()
            },
            { try? self.core.register(urlSessionInstrumentation: .init(firstPartyHostsTracing: .traceWithHeaders(hostsWithHeaders: [:], sampleRate: random)))
            self.config.urlSessionTracking = .init()
            },
        ])
        // swiftlint:enable opening_brace
        config.debugSDK = true

        // When
        Trace.enable(with: config, in: core)

        // Then
        let tracer = try XCTUnwrap(Tracer.shared(in: core) as? DatadogTracer)
        let networkInstrumentation = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))
        let tracingHandler = try XCTUnwrap(networkInstrumentation.handlers.firstElement(of: TracingURLSessionHandler.self))
        XCTAssertEqual(tracer.samplerProvider.sampler.samplingRate, 100)
        XCTAssertEqual(tracingHandler.samplingRate, 100)
    }

    func testWhenEnabledWithNoDebugSDKArgument() throws {
        // Given
        let random: Float = .mockRandom(min: 0, max: 100)
        config.sampleRate = random
        // swiftlint:disable opening_brace
        oneOf([
            { try? self.core.register(urlSessionInstrumentation: .init(firstPartyHostsTracing: .trace(hosts: [], sampleRate: random)))
            self.config.urlSessionTracking = .init()
            },
            { try? self.core.register(urlSessionInstrumentation: .init(firstPartyHostsTracing: .traceWithHeaders(hostsWithHeaders: [:], sampleRate: random)))
            self.config.urlSessionTracking = .init()
            },
        ])
        // swiftlint:enable opening_brace
        config.debugSDK = false

        // When
        Trace.enable(with: config, in: core)

        // Then
        let tracer = try XCTUnwrap(Tracer.shared(in: core) as? DatadogTracer)
        let networkInstrumentation = try XCTUnwrap(core.get(feature: NetworkInstrumentationFeature.self))
        let tracingHandler = try XCTUnwrap(networkInstrumentation.handlers.firstElement(of: TracingURLSessionHandler.self))
        XCTAssertEqual(tracer.samplerProvider.sampler.samplingRate, random)
        XCTAssertEqual(tracingHandler.samplingRate, random)
    }
}
