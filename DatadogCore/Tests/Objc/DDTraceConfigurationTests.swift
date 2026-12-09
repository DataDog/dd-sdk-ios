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
@testable import DatadogTrace

class DDTraceConfigurationTests: XCTestCase {
    private var objc = objc_TraceConfiguration()
    private var swift: Trace.Configuration { objc.swiftConfig }

    func testSampleRate() {
        objc.sampleRate = 30
        XCTAssertEqual(objc.sampleRate, 30)
        XCTAssertEqual(swift.sampleRate, 30)
    }

    func testService() {
        objc.service = "custom-service"
        XCTAssertEqual(objc.service, "custom-service")
        XCTAssertEqual(swift.service, "custom-service")
    }

    func testTags() {
        let random: [String: Any] = mockRandomAttributes()
        objc.tags = random
        DDAssertJSONEqual(objc.tags!, random)
        DDAssertReflectionEqual(swift.tags!, random.dd.swiftAttributes)
    }

    func testSetDDTraceURLSessionTracking() {
        var tracking: objc_TraceURLSessionTracking

        tracking = objc_TraceURLSessionTracking(firstPartyHostsTracing: .init(hosts: ["foo.com"]))
        objc.setURLSessionTracking(tracking)
        DDAssertReflectionEqual(swift.urlSessionTracking, .init(firstPartyHostsTracing: .trace(hosts: ["foo.com"])))

        tracking = objc_TraceURLSessionTracking(firstPartyHostsTracing: .init(hosts: ["foo.com"], sampleRate: 99))
        objc.setURLSessionTracking(tracking)
        DDAssertReflectionEqual(swift.urlSessionTracking, .init(firstPartyHostsTracing: .trace(hosts: ["foo.com"], sampleRate: 99)))

        tracking = objc_TraceURLSessionTracking(firstPartyHostsTracing: .init(hostsWithHeaderTypes: ["foo.com": [.b3, .datadog]]))
        objc.setURLSessionTracking(tracking)
        DDAssertReflectionEqual(swift.urlSessionTracking, .init(firstPartyHostsTracing: .traceWithHeaders(hostsWithHeaders: ["foo.com": [.b3, .datadog]])))

        tracking = objc_TraceURLSessionTracking(firstPartyHostsTracing: .init(hostsWithHeaderTypes: ["foo.com": [.b3, .datadog]], sampleRate: 99))
        objc.setURLSessionTracking(tracking)
        DDAssertReflectionEqual(swift.urlSessionTracking, .init(firstPartyHostsTracing: .traceWithHeaders(hostsWithHeaders: ["foo.com": [.b3, .datadog]], sampleRate: 99)))
    }

    func testSetSpanCustomization() {
        let expectation = expectation(description: "Call span customization")
        let url: URL = .mockRandom()
        let httpBody: Data = .mockRandom()
        let response: HTTPURLResponse = .mockResponseWith(statusCode: 200)
        let error = ErrorMock("error")

        let tracking = objc_TraceURLSessionTracking(firstPartyHostsTracing: .init(hosts: ["foo.com"]))
        tracking.setSpanCustomization { objcRequest, objcSpan, objcResponse, objcError in
            XCTAssertEqual(objcRequest.url, url)
            XCTAssertEqual(objcRequest.httpMethod, "POST")
            XCTAssertEqual(objcRequest.httpBody, httpBody)
            XCTAssertTrue((objcSpan as? objc_SpanObjc)?.swiftSpan is DDNoopSpan)
            XCTAssertIdentical(objcResponse, response)
            XCTAssertEqual((objcError as? ErrorMock)?.description, error.description)
            expectation.fulfill()
        }
        objc.setURLSessionTracking(tracking)

        swift.urlSessionTracking?.networkTracedRequestListener?(
            .init(url: url, httpMethod: "POST", httpBody: httpBody),
            DDNoopSpan(),
            response,
            error
        )

        waitForExpectations(timeout: 1)
    }

    func testBundleWithRUM() {
        let random: Bool = .mockRandom()
        objc.bundleWithRumEnabled = random
        XCTAssertEqual(objc.bundleWithRumEnabled, random)
        XCTAssertEqual(swift.bundleWithRumEnabled, random)
    }

    func testSendNetworkInfo() {
        let random: Bool = .mockRandom()
        objc.networkInfoEnabled = random
        XCTAssertEqual(objc.networkInfoEnabled, random)
        XCTAssertEqual(swift.networkInfoEnabled, random)
    }

    func testCustomEndpoint() {
        let random: URL = .mockRandom()
        objc.customEndpoint = random
        XCTAssertEqual(objc.customEndpoint, random)
        XCTAssertEqual(swift.customEndpoint, random)
    }

    func testStatsComputationEnabled() {
        let random: Bool = .mockRandom()
        objc.statsComputationEnabled = random
        XCTAssertEqual(objc.statsComputationEnabled, random)
        XCTAssertEqual(swift.statsComputationEnabled, random)
    }

    @available(*, deprecated)
    func testFeatureFlags() {
        XCTAssertEqual(objc.featureFlags, [:], "No flags are set by default")

        objc.featureFlags = ["client_side_stats": true, "unknown_flag": true]
        XCTAssertEqual(objc.featureFlags, ["client_side_stats": true], "Unknown flag names are ignored")
        XCTAssertTrue(swift.featureFlags[.clientSideStats])
    }
}
