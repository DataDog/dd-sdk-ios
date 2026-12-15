/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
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
        XCTAssertNil(config.onSessionStart)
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
}
