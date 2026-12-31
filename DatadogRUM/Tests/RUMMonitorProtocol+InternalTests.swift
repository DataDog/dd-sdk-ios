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

    // MARK: - Views and Actions

    private let time: Date = .mockDecember15th2019At10AMUTC()

    func testWhenStartingAndStoppingView_itUsesGivenTimeAndInstrumentationType() throws {
        // Given
        let subscriber = RUMCommandSubscriberMock()
        let interface = DatadogInternalInterface(monitor: subscriber)

        // When
        interface.startView(at: time, key: "key", name: "name", instrumentationType: "flutter", attributes: ["custom": "start"])
        interface.stopView(at: time.addingTimeInterval(1), key: "key", attributes: ["custom": "stop"])

        // Then
        XCTAssertEqual(subscriber.receivedCommands.count, 2)
        let start = try XCTUnwrap(subscriber.receivedCommands.first as? RUMStartViewCommand)
        XCTAssertEqual(start.time, time)
        XCTAssertEqual(start.identity, ViewIdentifier("key"))
        XCTAssertEqual(start.name, "name")
        XCTAssertEqual(start.path, "key")
        XCTAssertEqual(start.instrumentationType, .crossPlatform("flutter"))
        XCTAssertEqual(start.attributes as? [String: String], ["custom": "start"])

        let stop = try XCTUnwrap(subscriber.receivedCommands.last as? RUMStopViewCommand)
        XCTAssertEqual(stop.time, time.addingTimeInterval(1))
        XCTAssertEqual(stop.identity, ViewIdentifier("key"))
        XCTAssertEqual(stop.attributes as? [String: String], ["custom": "stop"])
    }

    func testWhenStartingViewWithoutInstrumentationType_itReadsAttributeKey() throws {
        // Given
        let subscriber = RUMCommandSubscriberMock()
        let interface = DatadogInternalInterface(monitor: subscriber)
        let attributes = [CrossPlatformAttributes.instrumentationType: "react-native"]

        // When
        interface.startView(at: time, key: "key", name: nil, instrumentationType: nil, attributes: attributes)
        interface.startView(at: time, key: "key", name: nil, instrumentationType: "flutter", attributes: attributes)
        interface.startView(at: time, key: "key", name: nil, instrumentationType: nil)

        // Then
        let commands = subscriber.receivedCommands.compactMap { $0 as? RUMStartViewCommand }
        XCTAssertEqual(commands.map { $0.instrumentationType }, [.crossPlatform("react-native"), .crossPlatform("flutter"), .manual])
        XCTAssertEqual(commands.map { $0.name }, ["key", "key", "key"])
        XCTAssertTrue(commands.allSatisfy { $0.attributes.isEmpty })
    }

    func testWhenStartingAndStoppingAction_itUsesGivenTime() throws {
        // Given
        let subscriber = RUMCommandSubscriberMock()
        let interface = DatadogInternalInterface(monitor: subscriber)

        // When
        interface.startAction(at: time, type: .scroll, name: "start", attributes: ["custom": "start"])
        interface.stopAction(at: time.addingTimeInterval(1), type: .swipe, name: "stop", attributes: ["custom": "stop"])

        // Then
        XCTAssertEqual(subscriber.receivedCommands.count, 2)
        let start = try XCTUnwrap(subscriber.receivedCommands.first as? RUMStartUserActionCommand)
        XCTAssertEqual(start.time, time)
        XCTAssertEqual(start.actionType, .scroll)
        XCTAssertEqual(start.name, "start")
        XCTAssertEqual(start.instrumentation, .manual)
        XCTAssertEqual(start.attributes as? [String: String], ["custom": "start"])

        let stop = try XCTUnwrap(subscriber.receivedCommands.last as? RUMStopUserActionCommand)
        XCTAssertEqual(stop.time, time.addingTimeInterval(1))
        XCTAssertEqual(stop.actionType, .swipe)
        XCTAssertEqual(stop.name, "stop")
        XCTAssertEqual(stop.attributes as? [String: String], ["custom": "stop"])
    }

    func testWhenViewAndActionAttributesContainTimestamp_itKeepsGivenTime() throws {
        // Given
        let subscriber = RUMCommandSubscriberMock()
        let interface = DatadogInternalInterface(monitor: subscriber)
        let attributes = [CrossPlatformAttributes.timestampInMilliseconds: Int64(1_000)]

        // When
        interface.startView(at: time, key: "key", name: nil, instrumentationType: nil, attributes: attributes)
        interface.stopView(at: time, key: "key", attributes: attributes)
        interface.startAction(at: time, type: .scroll, name: "action", attributes: attributes)
        interface.stopAction(at: time, type: .scroll, name: nil, attributes: attributes)

        // Then
        XCTAssertEqual(subscriber.receivedCommands.count, 4)
        XCTAssertTrue(subscriber.receivedCommands.allSatisfy { $0.time == time && $0.attributes.isEmpty })
    }

    func testWhenAddingActionWithTimestampAttribute_itUsesTheAttribute() throws {
        // Given
        let monitor = createMonitor()
        monitor.startView(key: "key")

        // When
        monitor._internal?.addAction(
            at: time,
            type: .custom,
            name: "action",
            heatmapAttributes: nil,
            attributes: [CrossPlatformAttributes.timestampInMilliseconds: Int64(1_000)]
        )

        // Then
        let action = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMActionEvent.self).last { $0.action.type == .custom })
        XCTAssertEqual(action.date, 1_000)
    }

    func testWhenSettingInteractionToNextViewTime_itSetsInternalViewAttributeInNanoseconds() throws {
        // Given
        let subscriber = RUMCommandSubscriberMock()
        let interface = DatadogInternalInterface(monitor: subscriber)

        // When
        interface.setInteractionToNextViewTime(at: time, value: 0.25)

        // Then
        let command = try XCTUnwrap(subscriber.lastReceivedCommand as? RUMAddViewAttributesCommand)
        XCTAssertEqual(command.time, time)
        XCTAssertTrue(command.areInternalAttributes)
        XCTAssertEqual(command.attributes as? [String: Int64], [CrossPlatformAttributes.customINVValue: 250_000_000])
    }

    // MARK: - Resources

    func testWhenResourceStopsWithInternalAttributes_itMergesThemWithTheOnesFromStart() throws {
        // Given
        let monitor = createMonitor()

        // When
        monitor._internal?.startResource(
            at: time,
            resourceKey: "resource",
            httpMethod: .post,
            urlString: "https://example.com/graphql",
            attributes: ["custom": "value"],
            internalAttributes: .init(
                trace: .init(traceID: "a1", spanID: "20", parentSpanID: "30"),
                traceSampleRate: 0.5,
                graphQL: .init(operationType: "query", operationName: "start", payload: "payload", variables: "{}"),
                requestHeaders: ["request": "header"]
            )
        )
        monitor._internal?.stopResource(
            at: time.addingTimeInterval(2),
            resourceKey: "resource",
            statusCode: 200,
            kind: .fetch,
            size: 10,
            attributes: [:],
            internalAttributes: .init(
                graphQL: .init(operationName: "stop", errors: #"[{"message": "error"}]"#),
                responseHeaders: ["response": "header"]
            )
        )

        // Then
        let event = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMResourceEvent.self).last)
        XCTAssertEqual(event.date, time.timeIntervalSince1970.dd.toInt64Milliseconds)
        XCTAssertEqual(event.resource.duration, 2_000_000_000)
        XCTAssertEqual(event.resource.method, .post)
        XCTAssertEqual(event.resource.url, "https://example.com/graphql")
        XCTAssertEqual(event.resource.statusCode, 200)
        XCTAssertEqual(event.resource.type, .fetch)
        XCTAssertEqual(event.resource.size, 10)
        XCTAssertEqual(event.dd.traceId, "a1")
        XCTAssertEqual(event.dd.spanId, "20")
        XCTAssertEqual(event.dd.parentSpanId, "30")
        XCTAssertEqual(event.dd.rulePsr, 0.5)
        let graphQL = try XCTUnwrap(event.resource.graphql)
        XCTAssertEqual(graphQL.operationType, .query)
        XCTAssertEqual(graphQL.operationName, "stop")
        XCTAssertEqual(graphQL.payload, "payload")
        XCTAssertEqual(graphQL.variables, "{}")
        XCTAssertEqual(graphQL.errors?.map { $0.message }, ["error"])
        XCTAssertEqual(event.resource.request?.headers?.headersInfo, ["request": "header"])
        XCTAssertEqual(event.resource.response?.headers?.headersInfo, ["response": "header"])
        let context = try XCTUnwrap(event.context)
        XCTAssertEqual(Array(context.contextInfo.keys), ["custom"])
    }

    func testWhenResourceStopsWithErrorAndInternalAttributes_itSendsThemWithTheError() throws {
        // Given
        let monitor = createMonitor()

        // When
        monitor._internal?.startResource(
            at: time,
            resourceKey: "resource",
            httpMethod: .get,
            urlString: "https://example.com",
            attributes: [:],
            internalAttributes: .init(requestHeaders: ["request": "header"])
        )
        monitor._internal?.stopResourceWithError(
            at: time.addingTimeInterval(1),
            resourceKey: "resource",
            message: "message",
            type: "type",
            stack: "stack",
            statusCode: 500,
            attributes: ["custom": "value"],
            internalAttributes: .init(
                trace: .init(traceID: "a1", spanID: "20"),
                graphQL: .init(operationType: "mutation"),
                responseHeaders: ["response": "header"]
            )
        )

        // Then
        let event = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMErrorEvent.self).last)
        XCTAssertEqual(event.date, time.addingTimeInterval(1).timeIntervalSince1970.dd.toInt64Milliseconds)
        XCTAssertEqual(event.error.message, "message")
        XCTAssertEqual(event.error.type, "type")
        XCTAssertEqual(event.error.stack, "stack")
        XCTAssertEqual(event.error.source, .network)
        XCTAssertEqual(event.error.resource?.statusCode, 500)
        XCTAssertEqual(event.error.resource?.graphql?.operationType, .mutation)
        XCTAssertEqual(event.dd.traceId, "a1")
        XCTAssertEqual(event.dd.spanId, "20")
        XCTAssertNil(event.dd.parentSpanId)
        let context = try XCTUnwrap(event.context)
        XCTAssertEqual(Array(context.contextInfo.keys), ["custom"])
    }

    func testWhenResourceHasInternalAttributes_itPrefersThemOverAttributeKeys() throws {
        // Given
        let monitor = createMonitor()

        // When
        monitor._internal?.startResource(
            at: time,
            resourceKey: "resource",
            httpMethod: .get,
            urlString: "https://example.com",
            attributes: [CrossPlatformAttributes.rulePSR: 1.0, CrossPlatformAttributes.graphqlOperationType: "query"],
            internalAttributes: .init(traceSampleRate: 0.5)
        )
        monitor._internal?.stopResource(
            at: time.addingTimeInterval(1),
            resourceKey: "resource",
            statusCode: nil,
            kind: .native,
            size: nil,
            attributes: [:],
            internalAttributes: .init()
        )

        // Then
        let event = try XCTUnwrap(featureScope.eventsWritten(ofType: RUMResourceEvent.self).last)
        XCTAssertEqual(event.dd.rulePsr, 0.5)
        XCTAssertEqual(event.resource.graphql?.operationType, .query)
    }

    func testWhenResourceAttributesContainTimestamp_itKeepsGivenTime() throws {
        // Given
        let subscriber = RUMCommandSubscriberMock()
        let interface = DatadogInternalInterface(monitor: subscriber)
        let attributes = [CrossPlatformAttributes.timestampInMilliseconds: Int64(1_000)]

        // When
        interface.startResource(
            at: time,
            resourceKey: "resource",
            httpMethod: .get,
            urlString: "https://example.com",
            attributes: attributes,
            internalAttributes: .init()
        )
        interface.stopResource(
            at: time,
            resourceKey: "resource",
            statusCode: 200,
            kind: .native,
            size: nil,
            attributes: attributes,
            internalAttributes: .init()
        )
        interface.stopResourceWithError(
            at: time,
            resourceKey: "resource",
            message: "message",
            type: nil,
            stack: nil,
            statusCode: nil,
            attributes: attributes,
            internalAttributes: .init()
        )

        // Then
        XCTAssertEqual(subscriber.receivedCommands.count, 3)
        XCTAssertTrue(subscriber.receivedCommands.allSatisfy { $0.time == time && $0.attributes.isEmpty })
    }
}
