/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
import DatadogInternal
@testable import DatadogRUM

/// Covers the type-erased last RUM view (`CrashContext.lastRUMView`) that `CrashReportReceiver` decodes after a restart.
class CrashReportReceiverLastViewTests: XCTestCase {
    private let featureScope = FeatureScopeMock()

    private func createReceiver() -> CrashReportReceiver {
        CrashReportReceiver(
            featureScope: featureScope,
            applicationID: .mockAny(),
            dateProvider: SystemDateProvider(),
            sessionSampler: .mockKeepAll(),
            trackBackgroundEvents: true,
            uuidGenerator: DefaultRUMUUIDGenerator(),
            ciTest: nil,
            syntheticsTest: nil,
            eventsMapper: .mockNoOp()
        )
    }

    private func crashContext(lastRUMView: AnyCodable?) -> CrashContext {
        var context: CrashContext = .mockWith(lastRUMSessionState: .mockRandom())
        context.lastRUMView = lastRUMView
        return context
    }

    func testGivenLastViewPersistedAsJSON_itDecodesItAndSendsErrorAndView() throws {
        // Given
        let view: RUMViewEvent = .mockRandomWith(crashCount: 0)
        let persisted = try JSONDecoder().decode(AnyCodable.self, from: JSONEncoder().encode(view))
        XCTAssertFalse(persisted.value is RUMViewEvent, "The value must be a JSON tree, as after an app restart")

        // When
        let crash = Crash(report: .mockWith(date: Date()), context: crashContext(lastRUMView: persisted))
        let handled = createReceiver().receive(message: .payload(crash), from: NOPDatadogCore())

        // Then
        XCTAssertTrue(handled)
        let error = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMErrorEvent.self).first)
        XCTAssertEqual(error.view.id, view.view.id, "The crash must be linked to the persisted view")
        XCTAssertEqual(featureScope.eventsWritten(ofType: RUMViewEvent.self).count, 1)
        XCTAssertNil(featureScope.telemetryMock.messages.firstError())
    }

    func testGivenLastViewWithFeatureFlagsPersistedAsJSON_itKeepsEveryFlagValueOnTheFatalErrorAndTheView() throws {
        // Given
        // Every value type that a flag evaluation can annotate the view with (`RUMFlagEvaluationMessage.value`).
        let flags: [String: Encodable] = [
            "string-flag": "variant-a",
            "bool-flag": true,
            "int-flag": 42,
            "double-flag": 0.25,
            "object-flag": AnyEncodable(["color": "blue", "size": 3, "nested": ["on": false]] as [String: Any]),
            "array-flag": AnyEncodable(["a", 1, true] as [Any]),
            "null-flag": AnyEncodable(nil as String?),
        ]
        let view: RUMViewEvent = .mockRandomWith(crashCount: 0, featureFlags: .init(featureFlagsInfo: flags))

        // The whole crash context goes through JSON, as it does on disk before the next app launch.
        var context = crashContext(lastRUMView: AnyCodable(view))
        context = try JSONDecoder().decode(CrashContext.self, from: JSONEncoder().encode(context))
        XCTAssertFalse(context.lastRUMView?.value is RUMViewEvent, "The value must be a JSON tree, as after an app restart")

        // When
        let crash = Crash(report: .mockWith(date: Date()), context: context)
        XCTAssertTrue(createReceiver().receive(message: .payload(crash), from: NOPDatadogCore()))

        // Then
        let error = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMErrorEvent.self).first)
        let sentView = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMViewEvent.self).first)
        DDAssertJSONEqual(
            AnyEncodable(error.featureFlags?.featureFlagsInfo),
            AnyEncodable(flags),
            "The fatal error must keep every flag annotation of the last view"
        )
        DDAssertJSONEqual(
            AnyEncodable(sentView.featureFlags?.featureFlagsInfo),
            AnyEncodable(flags),
            "The updated view must keep every flag annotation"
        )
        XCTAssertNil(featureScope.telemetryMock.messages.firstError())
    }

    func testGivenUndecodableLastView_itReportsTelemetryAndUsesTheSessionState() throws {
        // Given
        let persisted = try JSONDecoder().decode(AnyCodable.self, from: #"{"view":{"id":"abc"}}"#.data(using: .utf8)!)

        // When
        let crash = Crash(report: .mockWith(date: Date()), context: crashContext(lastRUMView: persisted))
        let handled = createReceiver().receive(message: .payload(crash), from: NOPDatadogCore())

        // Then
        XCTAssertTrue(handled, "It must handle the crash through the last session state")
        let telemetryError = try XCTUnwrap(featureScope.telemetryMock.messages.firstError())
        XCTAssertTrue(telemetryError.message.contains("Failed to decode the last RUM view event from the crash context"))
    }

    func testGivenUndecodableLastViewThatAlreadyHasACrash_itDoesNotSendTheCrash() throws {
        // Given
        let persisted = try JSONDecoder().decode(AnyCodable.self, from: #"{"view":{"crash":{"count":1}}}"#.data(using: .utf8)!)

        // When
        let crash = Crash(report: .mockWith(date: Date()), context: crashContext(lastRUMView: persisted))
        let handled = createReceiver().receive(message: .payload(crash), from: NOPDatadogCore())

        // Then
        XCTAssertFalse(handled, "RUMM-2516: a crash that the last view already reports must not be sent twice")
        XCTAssertEqual(featureScope.eventsWritten(ofType: RUMErrorEvent.self).count, 0)
    }
}
