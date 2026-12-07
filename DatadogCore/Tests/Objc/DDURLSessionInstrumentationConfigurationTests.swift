/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
@_spi(objc)
import DatadogInternal
@_spi(objc)
@testable import DatadogCore

final class DDURLSessionInstrumentationConfigurationTests: XCTestCase {
    private var objc = objc_URLSessionInstrumentationConfiguration()
    private var swift: URLSessionInstrumentation { objc.swiftConfig }

    func testDefaults() {
        XCTAssertNil(swift.firstPartyHostsTracing)
        XCTAssertFalse(swift.trackDetailedTimings)
    }

    func testFirstPartyHostsTracing() {
        objc.setFirstPartyHostsTracing(.init(hosts: ["example.com", "example.org"]))
        DDAssertReflectionEqual(swift.firstPartyHostsTracing, .trace(hosts: ["example.com", "example.org"]))

        objc.setFirstPartyHostsTracing(.init(hosts: ["example.com"], sampleRate: 99))
        DDAssertReflectionEqual(swift.firstPartyHostsTracing, .trace(hosts: ["example.com"], sampleRate: 99))

        objc.setFirstPartyHostsTracing(.init(hostsWithHeaderTypes: ["example.com": [.b3, .datadog]]))
        DDAssertReflectionEqual(swift.firstPartyHostsTracing, .traceWithHeaders(hostsWithHeaders: ["example.com": [.b3, .datadog]]))

        objc.setFirstPartyHostsTracing(.init(hostsWithHeaderTypes: ["example.com": [.b3, .datadog]], sampleRate: 99))
        DDAssertReflectionEqual(swift.firstPartyHostsTracing, .traceWithHeaders(hostsWithHeaders: ["example.com": [.b3, .datadog]], sampleRate: 99))
    }

    func testTrackDetailedTimings() {
        objc.trackDetailedTimings = true
        XCTAssertTrue(objc.trackDetailedTimings)
        XCTAssertTrue(swift.trackDetailedTimings)

        objc.trackDetailedTimings = false
        XCTAssertFalse(objc.trackDetailedTimings)
        XCTAssertFalse(swift.trackDetailedTimings)
    }

    func testSetURLSessionInstrumentationInDDConfiguration() {
        let objcConfig = objc_Configuration(clientToken: "abc-123", env: "tests")
        XCTAssertNil(objcConfig.sdkConfiguration.urlSessionInstrumentation)

        objc.setFirstPartyHostsTracing(.init(hosts: ["example.com"], sampleRate: 42))
        objc.trackDetailedTimings = true
        objcConfig.setURLSessionInstrumentation(objc)

        let instrumentation = objcConfig.sdkConfiguration.urlSessionInstrumentation
        DDAssertReflectionEqual(instrumentation?.firstPartyHostsTracing, .trace(hosts: ["example.com"], sampleRate: 42))
        XCTAssertEqual(instrumentation?.trackDetailedTimings, true)

        objcConfig.setURLSessionInstrumentation(nil)
        XCTAssertNil(objcConfig.sdkConfiguration.urlSessionInstrumentation)
    }
}
