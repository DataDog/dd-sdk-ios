/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
import DatadogInternal
@testable import DatadogRUM

class RUMConfigurationTests: XCTestCase {
    func testDefaultConfiguration() {
        // When
        let config = RUM.Configuration(applicationID: "app-id")

        // Then
        XCTAssertEqual(config.applicationID, "app-id")
        XCTAssertEqual(config.sessionSampleRate, 100)
        XCTAssertEqual(config.telemetrySampleRate, 20)
        #if !os(watchOS)
        #if os(macOS)
        XCTAssertNil(config.appKitViewsPredicate)
        XCTAssertNil(config.macOSActionsPredicate)
        #else
        XCTAssertNil(config.uiKitViewsPredicate)
        XCTAssertNil(config.uiKitActionsPredicate)
        #endif
        XCTAssertNil(config.swiftUIViewsPredicate)
        #if !os(macOS)
        XCTAssertNil(config.swiftUIActionsPredicate)
        XCTAssertTrue(config.trackMemoryWarnings)
        #endif
        #endif
        XCTAssertNil(config.urlSessionTracking)
        XCTAssertTrue(config.trackFrustrations)
        #if !os(macOS)
        XCTAssertFalse(config.trackBackgroundEvents)
        #endif
        XCTAssertEqual(config.longTaskThreshold, 0.1)
        XCTAssertNil(config.appHangThreshold)
        XCTAssertEqual(config.vitalsUpdateFrequency, .average)
        XCTAssertNil(config.viewEventMapper)
        XCTAssertNil(config.resourceEventMapper)
        XCTAssertNil(config.actionEventMapper)
        XCTAssertNil(config.errorEventMapper)
        XCTAssertNil(config.longTaskEventMapper)
        XCTAssertNil(config.sessionListener)
        XCTAssertNil(config.customEndpoint)
        XCTAssertTrue(config.trackAnonymousUser)
        XCTAssertTrue(config.featureFlags[.trackScrollAndSwipeActions])
    }

    func testFeatureFlagsSubscriptFallsBackToDefaults() {
        // When
        let emptyFlags: RUM.Configuration.FeatureFlags = [:]
        let overriddenFlags: RUM.Configuration.FeatureFlags = [.trackScrollAndSwipeActions: false]

        // Then
        XCTAssertTrue(emptyFlags[.trackScrollAndSwipeActions], "should fall back to `.defaults` when not set")
        XCTAssertFalse(overriddenFlags[.trackScrollAndSwipeActions], "should use the explicitly set value")
        XCTAssertTrue(emptyFlags[.viewUpdates], "should fall back to `.defaults` when not set")
        XCTAssertFalse(emptyFlags[.none], "should be `false` when the flag has no default")
    }

    func testFeatureFlagsTelemetryValues_reportAllFlagsWithResolvedValues() {
        // Given
        let defaults: RUM.Configuration.FeatureFlags = .defaults
        let overridden: RUM.Configuration.FeatureFlags = [.trackScrollAndSwipeActions: false]

        // Then
        XCTAssertEqual(defaults.telemetryValues, ["rum.trackScrollAndSwipeActions:true", "rum.viewUpdates:true"])
        XCTAssertEqual(overridden.telemetryValues, ["rum.trackScrollAndSwipeActions:false", "rum.viewUpdates:true"])
    }

    func testDefaultURLSessionTrackingConfiguration() {
        // When
        let tracking = RUM.Configuration.URLSessionTracking()

        // Then
        XCTAssertNil(tracking.firstPartyHostsTracing)
        XCTAssertNil(tracking.resourceAttributesProvider)
        DDAssertReflectionEqual(tracking.disallowList, [])
    }

    func testURLSessionTrackingConfiguration_withDisallowList() {
        // When
        let tracking = RUM.Configuration.URLSessionTracking(
            disallowList: ["https://foo.com/", "https://bar.com/*", "https://*.baz.com/"]
        )

        // Then
        DDAssertReflectionEqual(
            tracking.disallowList,
            ["https://foo.com/", "https://bar.com/*", "https://*.baz.com/"]
        )
    }

    // MARK: - SessionListener

    func testSessionListenerInInit() {
        let config = RUM.Configuration(applicationID: "a", sessionListener: { _, _ in })

        XCTAssertNotNil(config.sessionListener)
    }

    func testDefaultInitHasNoSessionListener() {
        let config = RUM.Configuration(applicationID: "a")

        XCTAssertNil(config.sessionListener)
    }

    @available(*, deprecated)
    func testOnSessionStartPropertyRoundTrip() {
        var config = RUM.Configuration(applicationID: "a")

        config.onSessionStart = { _, _ in }
        XCTAssertNotNil(config.sessionListener)
        config.sessionListener = nil
        XCTAssertNil(config.sessionListener)
        config.sessionListener = { _, _ in }
        XCTAssertNotNil(config.onSessionStart)
        config.onSessionStart = nil
        XCTAssertNil(config.sessionListener)
    }

    @available(*, deprecated)
    func testOnSessionStartInitLabelForwards() {
        let config = RUM.Configuration(applicationID: "a", sessionSampleRate: 50, onSessionStart: { _, _ in }, telemetrySampleRate: 10)

        XCTAssertNotNil(config.sessionListener)
        XCTAssertEqual(config.sessionSampleRate, 50)
        XCTAssertEqual(config.telemetrySampleRate, 10)
    }

    // MARK: - FirstPartyHostsTracing

    typealias FirstPartyHostsTracing = RUM.Configuration.URLSessionTracking.FirstPartyHostsTracing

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
