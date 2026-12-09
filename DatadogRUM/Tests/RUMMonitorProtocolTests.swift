/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
import DatadogInternal

@testable import DatadogRUM

class NOPMonitorTests: XCTestCase {
    func testWhenUsingNOPMonitorAPIs_itPrintsWarning() {
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }

        // Given
        let noop = NOPMonitor()

        // When
        noop.addAttribute(forKey: .mockAny(), value: String.mockAny())
        noop.addAttributes(mockRandomAttributes())
        noop.removeAttribute(forKey: .mockAny())
        noop.removeAttributes(forKeys: .mockAny())
        noop.stopSession()
        noop.reportAppFullyDisplayed()
        noop.addViewAttribute(forKey: .mockAny(), value: String.mockAny())
        noop.addViewAttributes(mockRandomAttributes())
        noop.removeViewAttribute(forKey: .mockAny())
        noop.removeViewAttributes(forKeys: .mockAny())
        noop.startView(key: "view-key")
        noop.stopView(key: "view-key")
        noop.addTiming(name: .mockAny())
        noop.addViewLoadingTime(overwrite: .mockAny())
        noop.addError(message: .mockAny())
        noop.addError(error: ProgrammerError(description: .mockAny()))
        noop.startResource(key: .mockAny(), request: .mockAny())
        noop.startResource(key: .mockAny(), url: .mockRandom())
        noop.startResource(key: .mockAny(), httpMethod: .mockAny(), urlString: .mockAny())
        noop.addResourceMetrics(key: .mockAny(), metrics: .mockAny())
        noop.stopResource(key: .mockAny(), response: .mockAny())
        noop.stopResource(key: .mockAny(), kind: .mockAny())
        noop.stopResourceWithError(key: .mockAny(), error: ProgrammerError(description: .mockAny()))
        noop.stopResourceWithError(key: .mockAny(), message: .mockAny())
        noop.stopResourceWithError(key: .mockAny(), message: .mockAny(), type: nil, stack: .mockAny(), response: nil, attributes: [:])
        noop.addAction(type: .click, name: .mockAny())
        noop.startAction(type: .click, name: .mockAny())
        noop.stopAction(type: .click)
        noop.addFeatureFlagEvaluation(name: .mockAny(), value: String.mockAny())
        noop.startOperation(name: .mockAny())
        noop.succeedOperation(name: .mockAny())
        noop.failOperation(name: .mockAny(), reason: .mockAny())

        noop.debug = .mockRandom()
        _ = noop.debug

        // Then
        XCTAssertEqual(dd.logger.criticalLogs.count, 34)
        let actualMessages = dd.logger.criticalLogs.map { $0.message }
        let expectedMessages = [
            "addAttribute(forKey:value:)",
            "addAttributes(_:)",
            "removeAttribute(forKey:)",
            "removeAttributes(forKeys:)",
            "stopSession()",
            "reportAppFullyDisplayed()",
            "addViewAttribute(forKey:value:)",
            "addViewAttributes(_:)",
            "removeViewAttribute(forKey:)",
            "removeViewAttributes(forKeys:)",
            "startView(key:name:attributes:)",
            "stopView(key:attributes:)",
            "addTiming(name:)",
            "addViewLoadingTime(overwrite:)",
            "addError(message:type:stack:source:attributes:file:line:)",
            "addError(error:source:attributes:)",
            "startResource(key:request:attributes:)",
            "startResource(key:url:attributes:)",
            "startResource(key:httpMethod:urlString:attributes:)",
            "addResourceMetrics(key:metrics:attributes:)",
            "stopResource(key:response:size:attributes:)",
            "stopResource(key:statusCode:kind:size:attributes:)",
            "stopResourceWithError(key:error:response:attributes:)",
            "stopResourceWithError(key:message:type:response:attributes:)",
            "stopResourceWithError(key:message:type:stack:response:attributes:)",
            "addAction(type:name:attributes:)",
            "startAction(type:name:attributes:)",
            "stopAction(type:name:attributes:)",
            "addFeatureFlagEvaluation(name:value:)",
            "startOperation(name:operationKey:attributes:options:)",
            "succeedOperation(name:operationKey:attributes:)",
            "failOperation(name:operationKey:reason:attributes:)",
            "debug",
            "debug",
        ].map { method in
            """
            Calling `\(method)` on NOPMonitor.
            Make sure RUM feature is enabled before using `RUMMonitor.shared()`.
            """
        }
        XCTAssertEqual(expectedMessages, actualMessages)
    }

    @available(*, deprecated)
    func testWhenUsingNOPMonitorResourceKeyAPIs_itPrintsWarningWithKeyName() {
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }

        // Given
        let noop = NOPMonitor()

        // When
        noop.startResource(resourceKey: .mockAny(), request: .mockAny(), attributes: [:])
        noop.startResource(resourceKey: .mockAny(), url: .mockRandom(), attributes: [:])
        noop.startResource(resourceKey: .mockAny(), httpMethod: .mockAny(), urlString: .mockAny(), attributes: [:])
        noop.addResourceMetrics(resourceKey: .mockAny(), metrics: .mockAny(), attributes: [:])
        noop.stopResource(resourceKey: .mockAny(), response: .mockAny(), size: nil, attributes: [:])
        noop.stopResource(resourceKey: .mockAny(), statusCode: nil, kind: .mockAny(), size: nil, attributes: [:])
        noop.stopResourceWithError(resourceKey: .mockAny(), error: ProgrammerError(description: .mockAny()), response: nil, attributes: [:])
        noop.stopResourceWithError(resourceKey: .mockAny(), message: .mockAny(), type: nil, response: nil, attributes: [:])
        noop.stopResourceWithError(resourceKey: .mockAny(), message: .mockAny(), type: nil, stack: .mockAny(), response: nil, attributes: [:])

        // Then
        let expectedMessages = [
            "startResource(key:request:attributes:)",
            "startResource(key:url:attributes:)",
            "startResource(key:httpMethod:urlString:attributes:)",
            "addResourceMetrics(key:metrics:attributes:)",
            "stopResource(key:response:size:attributes:)",
            "stopResource(key:statusCode:kind:size:attributes:)",
            "stopResourceWithError(key:error:response:attributes:)",
            "stopResourceWithError(key:message:type:response:attributes:)",
            "stopResourceWithError(key:message:type:stack:response:attributes:)",
        ].map { method in
            """
            Calling `\(method)` on NOPMonitor.
            Make sure RUM feature is enabled before using `RUMMonitor.shared()`.
            """
        }
        XCTAssertEqual(dd.logger.criticalLogs.map { $0.message }, expectedMessages)
    }
}

/// Records the commands `Monitor` sends instead of processing them.
internal final class RUMMonitorCommandSpy: Monitor {
    private(set) var commands: [RUMCommand] = []

    convenience init() {
        self.init(dependencies: .mockAny(), dateProvider: SystemDateProvider())
    }

    override func process(command: RUMCommand) {
        commands.append(command)
    }

    var resourceCommands: [String] {
        commands.compactMap { command in
            (command as? RUMResourceCommand).map { "\(type(of: $0)) \($0.resourceKey)" }
        }
    }
}

class RUMMonitorProtocolResourceKeyTests: XCTestCase {
    private let expectedResourceCommands = [
        "RUMStartResourceCommand k1",
        "RUMStartResourceCommand k2",
        "RUMStartResourceCommand k3",
        "RUMAddResourceMetricsCommand k4",
        "RUMStopResourceCommand k5",
        "RUMStopResourceCommand k6",
        "RUMStopResourceWithErrorCommand k7",
        "RUMStopResourceWithErrorCommand k8",
        "RUMStopResourceWithErrorCommand k9",
    ]

    func testResourceAPIsWithKeySendCommandsWithThatKey() {
        // Given
        let spy = RUMMonitorCommandSpy()
        let monitor: RUMMonitorProtocol = spy

        // When
        monitor.startResource(key: "k1", request: .mockAny(), attributes: [:])
        monitor.startResource(key: "k2", url: .mockRandom(), attributes: [:])
        monitor.startResource(key: "k3", httpMethod: .mockAny(), urlString: .mockAny(), attributes: [:])
        monitor.addResourceMetrics(key: "k4", metrics: .mockAny(), attributes: [:])
        monitor.stopResource(key: "k5", response: .mockAny(), size: nil, attributes: [:])
        monitor.stopResource(key: "k6", statusCode: nil, kind: .mockAny(), size: nil, attributes: [:])
        monitor.stopResourceWithError(key: "k7", error: ProgrammerError(description: .mockAny()), response: nil, attributes: [:])
        monitor.stopResourceWithError(key: "k8", message: .mockAny(), type: nil, response: nil, attributes: [:])
        monitor.stopResourceWithError(key: "k9", message: .mockAny(), type: nil, stack: nil, response: nil, attributes: [:])

        // Then
        XCTAssertEqual(spy.resourceCommands, expectedResourceCommands)
    }

    @available(*, deprecated)
    func testResourceAPIsWithResourceKeyForwardToKey() {
        // Given
        let spy = RUMMonitorCommandSpy()
        let monitor: RUMMonitorProtocol = spy

        // When
        monitor.startResource(resourceKey: "k1", request: .mockAny(), attributes: [:])
        monitor.startResource(resourceKey: "k2", url: .mockRandom(), attributes: [:])
        monitor.startResource(resourceKey: "k3", httpMethod: .mockAny(), urlString: .mockAny(), attributes: [:])
        monitor.addResourceMetrics(resourceKey: "k4", metrics: .mockAny(), attributes: [:])
        monitor.stopResource(resourceKey: "k5", response: .mockAny(), size: nil, attributes: [:])
        monitor.stopResource(resourceKey: "k6", statusCode: nil, kind: .mockAny(), size: nil, attributes: [:])
        monitor.stopResourceWithError(resourceKey: "k7", error: ProgrammerError(description: .mockAny()), response: nil, attributes: [:])
        monitor.stopResourceWithError(resourceKey: "k8", message: .mockAny(), type: nil, response: nil, attributes: [:])
        monitor.stopResourceWithError(resourceKey: "k9", message: .mockAny(), type: nil, stack: nil, response: nil, attributes: [:])

        // Then
        XCTAssertEqual(spy.resourceCommands, expectedResourceCommands)
    }

    func testMonitorImplementingOnlyResourceKeyAPIsReceivesKeyCalls() {
        // Given
        let legacy = ResourceKeyOnlyMonitor()
        let monitor: RUMMonitorProtocol = legacy

        // When
        monitor.startResource(key: "k1", request: .mockAny(), attributes: [:])
        monitor.startResource(key: "k2", url: .mockRandom(), attributes: [:])
        monitor.startResource(key: "k3", httpMethod: .mockAny(), urlString: .mockAny(), attributes: [:])
        monitor.addResourceMetrics(key: "k4", metrics: .mockAny(), attributes: [:])
        monitor.stopResource(key: "k5", response: .mockAny(), size: nil, attributes: [:])
        monitor.stopResource(key: "k6", statusCode: nil, kind: .mockAny(), size: nil, attributes: [:])
        monitor.stopResourceWithError(key: "k7", error: ProgrammerError(description: .mockAny()), response: nil, attributes: [:])
        monitor.stopResourceWithError(key: "k8", message: .mockAny(), type: nil, response: nil, attributes: [:])
        monitor.stopResourceWithError(key: "k9", message: .mockAny(), type: nil, stack: nil, response: nil, attributes: [:])

        // Then
        XCTAssertEqual(legacy.resourceKeys, ["k1", "k2", "k3", "k4", "k5", "k6", "k7", "k8", "k9"])
    }
}

/// A monitor written against the 3.x API before `key:`: it implements only the `resourceKey:` methods.
private final class ResourceKeyOnlyMonitor: RUMMonitorProtocol {
    private(set) var resourceKeys: [String] = []

    func startResource(resourceKey: String, request: URLRequest, attributes: [AttributeKey: AttributeValue]) { resourceKeys.append(resourceKey) }
    func startResource(resourceKey: String, url: URL, attributes: [AttributeKey: AttributeValue]) { resourceKeys.append(resourceKey) }
    func startResource(resourceKey: String, httpMethod: RUMMethod, urlString: String, attributes: [AttributeKey: AttributeValue]) { resourceKeys.append(resourceKey) }
    func addResourceMetrics(resourceKey: String, metrics: URLSessionTaskMetrics, attributes: [AttributeKey: AttributeValue]) { resourceKeys.append(resourceKey) }
    func stopResource(resourceKey: String, response: URLResponse, size: Int64?, attributes: [AttributeKey: AttributeValue]) { resourceKeys.append(resourceKey) }
    func stopResource(resourceKey: String, statusCode: Int?, kind: RUMResourceType, size: Int64?, attributes: [AttributeKey: AttributeValue]) { resourceKeys.append(resourceKey) }
    func stopResourceWithError(resourceKey: String, error: Error, response: URLResponse?, attributes: [AttributeKey: AttributeValue]) { resourceKeys.append(resourceKey) }
    func stopResourceWithError(resourceKey: String, message: String, type: String?, response: URLResponse?, attributes: [AttributeKey: AttributeValue]) { resourceKeys.append(resourceKey) }
    func stopResourceWithError(resourceKey: String, message: String, type: String?, stack: String?, response: URLResponse?, attributes: [AttributeKey: AttributeValue]) { resourceKeys.append(resourceKey) }

    func currentSessionID(completion: (String?) -> Void) {}
    func addAttribute(forKey key: AttributeKey, value: AttributeValue) {}
    func addAttributes(_ attributes: [AttributeKey: AttributeValue]) {}
    func removeAttribute(forKey key: AttributeKey) {}
    func removeAttributes(forKeys keys: [AttributeKey]) {}
    func stopSession() {}
    func reportAppFullyDisplayed() {}
    func addError(message: String, type: String?, stack: String?, source: RUMErrorSource, attributes: [AttributeKey: AttributeValue], file: StaticString?, line: UInt?) {}
    func addError(error: Error, source: RUMErrorSource, attributes: [AttributeKey: AttributeValue]) {}
    func addAction(type: RUMActionType, name: String, attributes: [AttributeKey: AttributeValue]) {}
    func startAction(type: RUMActionType, name: String, attributes: [AttributeKey: AttributeValue]) {}
    func stopAction(type: RUMActionType, name: String?, attributes: [AttributeKey: AttributeValue]) {}
    func addFeatureFlagEvaluation(name: String, value: Encodable) {}
    func startOperation(name: String, operationKey: String?, attributes: [AttributeKey: AttributeValue], options: OperationOptions?) {}
    func startFeatureOperation(name: String, operationKey: String?, attributes: [AttributeKey: AttributeValue]) {}
    func succeedOperation(name: String, operationKey: String?, attributes: [AttributeKey: AttributeValue]) {}
    func succeedFeatureOperation(name: String, operationKey: String?, attributes: [AttributeKey: AttributeValue]) {}
    func failOperation(name: String, operationKey: String?, reason: RUMFeatureOperationFailureReason, attributes: [AttributeKey: AttributeValue]) {}
    func failFeatureOperation(name: String, operationKey: String?, reason: RUMFeatureOperationFailureReason, attributes: [AttributeKey: AttributeValue]) {}
    var debug = false

    func addViewAttribute(forKey key: AttributeKey, value: AttributeValue) {}
    func addViewAttributes(_ attributes: [AttributeKey: AttributeValue]) {}
    func removeViewAttribute(forKey key: AttributeKey) {}
    func removeViewAttributes(forKeys keys: [AttributeKey]) {}
    #if !os(watchOS)
    func startView(viewController: DDViewController, name: String?, attributes: [AttributeKey: AttributeValue]) {}
    func stopView(viewController: DDViewController, attributes: [AttributeKey: AttributeValue]) {}
    #endif
    func startView(key: String, name: String?, attributes: [AttributeKey: AttributeValue]) {}
    func stopView(key: String, attributes: [AttributeKey: AttributeValue]) {}
    func addTiming(name: String) {}
    func addViewLoadingTime(overwrite: Bool) {}
}
