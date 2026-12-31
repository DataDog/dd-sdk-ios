/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import DatadogInternal
@testable import TestUtilities
@testable import DatadogRUM

class RUMMonitorProtocol_InternalTests: XCTestCase {
    func testInternalInterfaceIsAvailableOnMonitor() {
        let monitor: RUMMonitorProtocol

        // When
        monitor = Monitor(
            dependencies: .mockAny(),
            dateProvider: SystemDateProvider()
        )

        // Then
        XCTAssertIdentical(monitor._internal?.monitor, monitor)
    }

    func testInternalInterfaceIsNotAvailableOnNOPMonitor() {
        let monitor: RUMMonitorProtocol

        // When
        monitor = NOPMonitor()

        // Then
        XCTAssertNil(monitor._internal)
    }

    // MARK: - Add Error

    private let featureScope = FeatureScopeMock()
    private let backtrace: BacktraceReport = .mockRandom()

    private func createMonitor() -> Monitor {
        let monitor = Monitor(
            dependencies: .mockWith(
                featureScope: featureScope,
                backtraceReporter: BacktraceReporterMock(backtrace: backtrace),
                featureFlags: [.viewUpdates: false]
            ),
            dateProvider: SystemDateProvider()
        )
        monitor.notifySDKInit()
        monitor.startView(key: "view")
        return monitor
    }

    func testWhenAddingErrorWithInternalAttributes_itSendsThemWithTheError() throws {
        // Given
        let monitor = createMonitor()
        let time: Date = .mockDecember15th2019At10AMUTC()

        // When
        monitor._internal?.addError(
            at: time,
            message: "message",
            type: "type",
            stack: "stack",
            source: .source,
            attributes: ["custom": "value"],
            internalAttributes: .init(
                sourceType: "flutter",
                isCrash: true,
                includeBinaryImages: true,
                fingerprint: "fingerprint"
            )
        )

        // Then
        let error = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMErrorEvent.self).last)
        XCTAssertEqual(error.date, time.timeIntervalSince1970.dd.toInt64Milliseconds)
        XCTAssertEqual(error.error.message, "message")
        XCTAssertEqual(error.error.type, "type")
        XCTAssertEqual(error.error.stack, "stack")
        XCTAssertEqual(error.error.source, .source)
        XCTAssertEqual(error.error.sourceType, .flutter)
        XCTAssertEqual(error.error.isCrash, true)
        XCTAssertEqual(error.error.binaryImages?.count, backtrace.binaryImages.count)
        XCTAssertEqual(error.error.fingerprint, "fingerprint")
        let context = try XCTUnwrap(error.context)
        XCTAssertEqual(context.contextInfo.keys.sorted(), ["custom"])
    }

    func testWhenAddingErrorWithInternalAttributes_itPrefersThemOverAttributeKeys() throws {
        // Given
        let monitor = createMonitor()

        // When
        monitor._internal?.addError(
            at: .mockAny(),
            message: "message",
            type: nil,
            stack: nil,
            source: .source,
            attributes: [
                CrossPlatformAttributes.errorSourceType: "react-native",
                CrossPlatformAttributes.errorIsCrash: true,
                CrossPlatformAttributes.includeBinaryImages: true,
                RUM.Attributes.errorFingerprint: "attribute-fingerprint",
            ],
            internalAttributes: .init(
                sourceType: "flutter",
                isCrash: false,
                includeBinaryImages: false,
                fingerprint: "fingerprint"
            )
        )

        // Then
        let error = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMErrorEvent.self).last)
        XCTAssertEqual(error.error.sourceType, .flutter)
        XCTAssertEqual(error.error.isCrash, false)
        XCTAssertNil(error.error.binaryImages)
        XCTAssertEqual(error.error.fingerprint, "fingerprint")
        let context = try XCTUnwrap(error.context)
        XCTAssertTrue(context.contextInfo.isEmpty, "Attribute keys must not be sent in the error context")
    }

    func testWhenAddingErrorWithoutOptionalInternalAttributes_itReadsAttributeKeys() throws {
        // Given
        let monitor = createMonitor()

        // When
        monitor._internal?.addError(
            at: .mockAny(),
            message: "message",
            type: nil,
            stack: nil,
            source: .source,
            attributes: [
                CrossPlatformAttributes.errorSourceType: "react-native",
                CrossPlatformAttributes.errorIsCrash: true,
                CrossPlatformAttributes.includeBinaryImages: true,
                RUM.Attributes.errorFingerprint: "attribute-fingerprint",
            ],
            internalAttributes: .init()
        )

        // Then
        let error = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMErrorEvent.self).last)
        XCTAssertEqual(error.error.sourceType, .reactNative)
        XCTAssertEqual(error.error.isCrash, true)
        XCTAssertEqual(error.error.binaryImages?.count, backtrace.binaryImages.count)
        XCTAssertEqual(error.error.fingerprint, "attribute-fingerprint")
        let context = try XCTUnwrap(error.context)
        XCTAssertTrue(context.contextInfo.isEmpty, "Attribute keys must not be sent in the error context")
    }

    func testWhenAddingErrorWithUnknownSourceType_itSendsIOS() throws {
        // Given
        let monitor = createMonitor()

        // When
        monitor._internal?.addError(
            at: .mockAny(),
            message: "message",
            type: nil,
            stack: nil,
            source: .source,
            attributes: [CrossPlatformAttributes.errorSourceType: "react-native"],
            internalAttributes: .init(sourceType: "unknown")
        )

        // Then
        let error = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMErrorEvent.self).last)
        XCTAssertEqual(error.error.sourceType, .ios)
    }

    func testWhenFingerprintIsAGlobalAttribute_itIsUsedWhenNoInternalFingerprintIsSet() throws {
        // Given
        let monitor = createMonitor()
        monitor.addAttribute(forKey: RUM.Attributes.errorFingerprint, value: "global-fingerprint")

        // When
        monitor._internal?.addError(
            at: .mockAny(),
            message: "first",
            type: nil,
            stack: nil,
            source: .source,
            attributes: [:],
            internalAttributes: .init()
        )
        monitor._internal?.addError(
            at: .mockAny(),
            message: "second",
            type: nil,
            stack: nil,
            source: .source,
            attributes: [:],
            internalAttributes: .init(fingerprint: "fingerprint")
        )

        // Then
        let errors = featureScope.eventsWritten(ofType: RUMErrorEvent.self)
        let first = try XCTUnwrap(errors.first { $0.error.message == "first" })
        let second = try XCTUnwrap(errors.first { $0.error.message == "second" })
        XCTAssertEqual(first.error.fingerprint, "global-fingerprint")
        XCTAssertEqual(second.error.fingerprint, "fingerprint")
    }

    func testWhenAddingErrorWithTimestampAttribute_itKeepsGivenTime() throws {
        // Given
        let time: Date = .mockDecember15th2019At10AMUTC()
        let monitor = createMonitor()

        // When
        monitor._internal?.addError(
            at: time,
            message: "message",
            type: nil,
            stack: nil,
            source: .source,
            attributes: [CrossPlatformAttributes.timestampInMilliseconds: Int64(1_000)],
            internalAttributes: .init()
        )

        // Then
        let error = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMErrorEvent.self).last)
        XCTAssertEqual(error.date, time.timeIntervalSince1970.dd.toInt64Milliseconds)
        let context = try XCTUnwrap(error.context)
        XCTAssertTrue(context.contextInfo.isEmpty)
    }
}
