/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-2020 Datadog, Inc.
 */

import XCTest
import DatadogInternal
@testable import DatadogRUM
import TestUtilities

final class WatchdogTerminationReporterTests: XCTestCase {
    let featureScope = FeatureScopeMock()

    func testSend_whenViewHasSessionAttributes_itCarriesThemOverToErrorAndView() throws {
        let currentDate: Date = .mockDecember15th2019At10AMUTC()

        // Given
        let viewEvent: RUMViewEvent = .mockRandomWith(crashCount: 0, hasTimeseries: true, isMainProcess: false)
        let featureScope = FeatureScopeMock()

        let reporter = WatchdogTerminationReporter(
            featureScope: featureScope,
            dateProvider: RelativeDateProvider(using: currentDate),
            uuidGenerator: RUMUUIDGeneratorMock(),
            eventsMapper: .mockNoOp()
        )

        // When
        reporter.send(
            date: currentDate,
            state: .mockWith(trackingConsent: .granted),
            viewEvent: viewEvent
        )

        // Then
        let sentRUMError = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMErrorEvent.self).first)
        XCTAssertEqual(sentRUMError.session.isMainProcess, false)
        XCTAssertEqual(sentRUMError.session.hasTimeseries, true)

        let sentRUMView = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMViewEvent.self).first)
        XCTAssertEqual(sentRUMView.session.isMainProcess, viewEvent.session.isMainProcess)
        XCTAssertEqual(sentRUMView.session.hasTimeseries, viewEvent.session.hasTimeseries)
    }

    func testSend_sanitizesRUMErrorContextBeforeWriting() throws {
        let numberOfAttributes = AttributesSanitizer.Constraints.maxNumberOfAttributes * 2
        let currentDate: Date = .mockDecember15th2019At10AMUTC()

        // Given
        var viewEvent: RUMViewEvent = .mockRandomWith(crashCount: 0)
        viewEvent.context = RUMEventAttributes(
            contextInfo: Dictionary(uniqueKeysWithValues: (0..<numberOfAttributes).map { ("attribute-\($0)", String.mockAny() as Encodable) })
        )

        let reporter = WatchdogTerminationReporter(
            featureScope: featureScope,
            dateProvider: RelativeDateProvider(using: currentDate),
            uuidGenerator: RUMUUIDGeneratorMock(),
            eventsMapper: .mockNoOp()
        )

        // When
        reporter.send(
            date: currentDate,
            state: .mockWith(trackingConsent: .granted),
            viewEvent: viewEvent
        )

        // Then
        let sentRUMError = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMErrorEvent.self).first)
        let contextInfoCount = sentRUMError.context?.contextInfo.count ?? 0
        XCTAssertEqual(contextInfoCount, AttributesSanitizer.Constraints.maxNumberOfAttributes, "`contextInfo` is capped at the per-field limit")
    }

    func testSend_sanitizesRUMViewContextBeforeWriting() throws {
        let numberOfAttributes = AttributesSanitizer.Constraints.maxNumberOfAttributes * 2
        let currentDate: Date = .mockDecember15th2019At10AMUTC()

        // Given
        var viewEvent: RUMViewEvent = .mockRandomWith(crashCount: 0)
        viewEvent.context = RUMEventAttributes(
            contextInfo: Dictionary(uniqueKeysWithValues: (0..<numberOfAttributes).map { ("attribute-\($0)", String.mockAny() as Encodable) })
        )

        let reporter = WatchdogTerminationReporter(
            featureScope: featureScope,
            dateProvider: RelativeDateProvider(using: currentDate),
            uuidGenerator: RUMUUIDGeneratorMock(),
            eventsMapper: .mockNoOp()
        )

        // When
        reporter.send(
            date: currentDate,
            state: .mockWith(trackingConsent: .granted),
            viewEvent: viewEvent
        )

        // Then
        let sentRUMView = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMViewEvent.self).first)
        let contextInfoCount = sentRUMView.context?.contextInfo.count ?? 0
        XCTAssertEqual(contextInfoCount, AttributesSanitizer.Constraints.maxNumberOfAttributes, "`contextInfo` is capped at the per-field limit")
    }

    func testSend_itAppliesErrorEventMapperButNotViewEventMapperAgain() throws {
        let currentDate: Date = .mockDecember15th2019At10AMUTC()

        // Given
        let reporter = WatchdogTerminationReporter(
            featureScope: featureScope,
            dateProvider: RelativeDateProvider(using: currentDate),
            uuidGenerator: RUMUUIDGeneratorMock(),
            eventsMapper: .mockWith(
                viewEventMapper: { view in
                    var view = view
                    view.context = RUMEventAttributes(contextInfo: ["mapped": "view"])
                    return view
                },
                errorEventMapper: { error in
                    var error = error
                    error.context = RUMEventAttributes(contextInfo: ["mapped": "error"])
                    return error
                }
            )
        )

        // When
        reporter.send(date: currentDate, state: .mockWith(trackingConsent: .granted), viewEvent: .mockRandomWith(crashCount: 0))

        // Then
        let sentRUMError = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMErrorEvent.self).first)
        XCTAssertEqual(sentRUMError.context?.contextInfo["mapped"] as? String, "error")
        let sentRUMView = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMViewEvent.self).first)
        XCTAssertNil(sentRUMView.context?.contextInfo["mapped"], "The saved view was already mapped when it was built")
    }

    func testSend_whenTerminationIsTooOldForViewUpdate_itAppliesErrorEventMapper() throws {
        let currentDate: Date = .mockDecember15th2019At10AMUTC()

        // Given
        let reporter = WatchdogTerminationReporter(
            featureScope: featureScope,
            dateProvider: RelativeDateProvider(using: currentDate),
            uuidGenerator: RUMUUIDGeneratorMock(),
            eventsMapper: .mockWith(
                errorEventMapper: { error in
                    var error = error
                    error.context = RUMEventAttributes(contextInfo: ["mapped": "error"])
                    return error
                }
            )
        )

        // When
        reporter.send(
            date: currentDate.secondsAgo(.random(in: 4.hours..<24.hours)),
            state: .mockWith(trackingConsent: .granted),
            viewEvent: .mockRandomWith(crashCount: 0)
        )

        // Then
        let sentRUMError = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMErrorEvent.self).first)
        XCTAssertEqual(sentRUMError.context?.contextInfo["mapped"] as? String, "error")
        XCTAssertEqual(featureScope.eventsWritten(ofType: RUMViewEvent.self).count, 0)
    }

    func testSend_whenErrorEventMapperDropsTheError_itSendsTheUnmodifiedError() throws {
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }
        let currentDate: Date = .mockDecember15th2019At10AMUTC()

        // Given
        let reporter = WatchdogTerminationReporter(
            featureScope: featureScope,
            dateProvider: RelativeDateProvider(using: currentDate),
            uuidGenerator: RUMUUIDGeneratorMock(),
            eventsMapper: .mockWith(errorEventMapper: { _ in nil })
        )

        // When
        reporter.send(date: currentDate, state: .mockWith(trackingConsent: .granted), viewEvent: .mockRandomWith(crashCount: 0))

        // Then
        let sentRUMError = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMErrorEvent.self).first)
        XCTAssertEqual(sentRUMError.error.type, WatchdogTerminationReporter.Constants.errorType)
        XCTAssertEqual(featureScope.eventsWritten(ofType: RUMViewEvent.self).count, 1)
        XCTAssertEqual(
            dd.logger.warnLog?.message,
            "errorEventMapper returned 'nil' for a Watchdog Termination. Discarding Watchdog Terminations is not supported. The unmodified event will be sent."
        )
    }
}
