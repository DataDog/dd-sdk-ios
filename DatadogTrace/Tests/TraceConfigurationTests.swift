/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import DatadogInternal
@testable import DatadogTrace

class TraceConfigurationTests: XCTestCase {
    func testDefaultConfiguration() {
        // When
        let config = Trace.Configuration()

        // Then
        XCTAssertEqual(config.sampleRate, 100)
        XCTAssertNil(config.service)
        XCTAssertNil(config.tags)
        XCTAssertNil(config.urlSessionTracking)
        XCTAssertTrue(config.bundleWithRumEnabled)
        XCTAssertFalse(config.networkInfoEnabled)
        XCTAssertNil(config.eventMapper)
        XCTAssertNil(config.customEndpoint)
        XCTAssertFalse(config.statsComputationEnabled)
        XCTAssertNil(config.customStatsEndpoint)
        XCTAssertTrue(config.featureFlags.isEmpty)
    }

    @available(*, deprecated)
    func testFeatureFlagsSubscriptFallsBackToDefaults() {
        // When
        let emptyFlags: Trace.Configuration.FeatureFlags = [:]
        let overriddenFlags: Trace.Configuration.FeatureFlags = [.clientSideStats: true]

        // Then
        XCTAssertFalse(emptyFlags[.clientSideStats], "should fall back to `false` when not set")
        XCTAssertTrue(overriddenFlags[.clientSideStats], "should use the explicitly set value")
    }

    func testStatsComputationEnabledInitParameter() {
        // When
        let config = Trace.Configuration(statsComputationEnabled: true)

        // Then
        XCTAssertTrue(config.statsComputationEnabled)
    }

    func testCustomStatsEndpointInitParameter() {
        // Given
        let endpoint = URL(string: "https://stats.example.com")!

        // When
        let config = Trace.Configuration(customStatsEndpoint: endpoint)

        // Then
        XCTAssertEqual(config.customStatsEndpoint, endpoint)
        XCTAssertNil(config.customEndpoint, "customEndpoint should remain independent of customStatsEndpoint")
    }

    func testDefaultURLSessionTrackingConfiguration() {
        // When
        let tracking = Trace.Configuration.URLSessionTracking(
            firstPartyHostsTracing: .trace(hosts: [])
        )

        // Then
        XCTAssertEqual(tracking.redactedStatusCodes, [404])
    }

    // MARK: - NetworkTracedRequestListener

    func testNetworkTracedRequestListenerIsCalled() {
        let expectation = expectation(description: "Call network traced request listener")
        let listener: Trace.Configuration.NetworkTracedRequestListener = { request, _, _, _ in
            XCTAssertEqual(request.httpMethod, "POST")
            expectation.fulfill()
        }
        let tracking = Trace.Configuration.URLSessionTracking(
            firstPartyHostsTracing: .trace(hosts: []),
            networkTracedRequestListener: listener
        )

        tracking.networkTracedRequestListener?(.init(url: nil, httpMethod: "POST", httpBody: nil), DDNoopSpan(), nil, nil)

        waitForExpectations(timeout: 1)
    }

    func testURLSessionTrackingHasNoNetworkTracedRequestListenerByDefault() {
        let tracking = Trace.Configuration.URLSessionTracking(firstPartyHostsTracing: .trace(hosts: []))

        XCTAssertNil(tracking.networkTracedRequestListener)
    }

    @available(*, deprecated)
    func testSpanCustomizationPropertyRoundTrip() {
        var tracking = Trace.Configuration.URLSessionTracking(firstPartyHostsTracing: .trace(hosts: []))
        let customization: Trace.Configuration.SpanCustomization = { _, _, _, _ in }

        tracking.spanCustomization = customization
        XCTAssertNotNil(tracking.networkTracedRequestListener)
        tracking.networkTracedRequestListener = nil
        XCTAssertNil(tracking.spanCustomization)
        tracking.networkTracedRequestListener = { _, _, _, _ in }
        XCTAssertNotNil(tracking.spanCustomization)
        tracking.spanCustomization = nil
        XCTAssertNil(tracking.networkTracedRequestListener)
    }

    @available(*, deprecated)
    func testSpanCustomizationInitLabelForwards() {
        let tracking = Trace.Configuration.URLSessionTracking(
            firstPartyHostsTracing: .trace(hosts: []),
            redactedStatusCodes: [500],
            spanCustomization: { _, _, _, _ in }
        )

        XCTAssertNotNil(tracking.networkTracedRequestListener)
        XCTAssertEqual(tracking.redactedStatusCodes, [500])
    }

    // MARK: - FirstPartyHostsTracing

    typealias FirstPartyHostsTracing = Trace.Configuration.URLSessionTracking.FirstPartyHostsTracing

    func testTraceCaseWithContextInjection() {
        let trace: FirstPartyHostsTracing = .trace(hosts: ["a"], contextInjection: .all)
        let traceWithHeaders: FirstPartyHostsTracing = .traceWithHeaders(hostsWithHeaders: ["a": [.datadog]], contextInjection: .all)

        XCTAssertEqual(injection(of: trace), .all)
        XCTAssertEqual(injection(of: traceWithHeaders), .all)
    }

    func testTraceCaseWithOnlyHosts() {
        let trace: FirstPartyHostsTracing = .trace(hosts: ["a"])
        let traceWithHeaders: FirstPartyHostsTracing = .traceWithHeaders(hostsWithHeaders: ["a": [.datadog]])

        XCTAssertEqual(injection(of: trace), .sampled)
        XCTAssertEqual(injection(of: traceWithHeaders), .sampled)
    }

    func testPositionalPatternStillMatches() {
        let tracing: FirstPartyHostsTracing = .trace(hosts: ["a"], sampleRate: 20, contextInjection: .all)

        guard case let .trace(hosts, rate, injection) = tracing else {
            return XCTFail("Expected `.trace`")
        }
        XCTAssertEqual(hosts, ["a"])
        XCTAssertEqual(rate, 20)
        XCTAssertEqual(injection, .all)
    }

    @available(*, deprecated)
    func testTraceControlInjectionFactoriesBuildTheSameValue() {
        let trace: FirstPartyHostsTracing = .trace(hosts: ["a"], traceControlInjection: .all)
        let traceWithHeaders: FirstPartyHostsTracing = .traceWithHeaders(hostsWithHeaders: ["a": [.datadog]], sampleRate: 20, traceControlInjection: .all)

        guard case let .trace(hosts, rate, injection) = trace else {
            return XCTFail("Expected `.trace`")
        }
        XCTAssertEqual(hosts, ["a"])
        XCTAssertEqual(rate, 100)
        XCTAssertEqual(injection, .all)
        guard case let .traceWithHeaders(hostsWithHeaders, headersRate, headersInjection) = traceWithHeaders else {
            return XCTFail("Expected `.traceWithHeaders`")
        }
        XCTAssertEqual(hostsWithHeaders, ["a": [.datadog]])
        XCTAssertEqual(headersRate, 20)
        XCTAssertEqual(headersInjection, .all)
    }

    private func injection(of tracing: FirstPartyHostsTracing) -> TraceContextInjection {
        switch tracing {
        case let .trace(_, _, injection), let .traceWithHeaders(_, _, injection):
            return injection
        }
    }
}
