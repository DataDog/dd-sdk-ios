/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
import DatadogInternal
@testable import DatadogRUM

class RUMMonitorProtocol_ConvenienceTests: XCTestCase {
    /// Sanity check if calling methods from `RUMMonitorProtocol+Convenience.swift` doesn't cause
    /// infinite loop and crash.
    ///
    /// TODO: RUMM-3347 Remove this test once protocol extension methods are safe by desing
    func testCallingExtensionMethodsIsSafe() {
        // Given
        let monitor = Monitor(
            dependencies: .mockAny(),
            dateProvider: SystemDateProvider()
        )

        // When & Then (no crash)
        #if !os(watchOS)
        monitor.startView(viewController: mockView)
        monitor.stopView(viewController: mockView)
        #endif
        monitor.startView(key: "view-key")
        monitor.stopView(key: "view-key")
        monitor.addError(message: .mockAny())
        monitor.addError(error: ProgrammerError(description: .mockAny()))
        monitor.startResource(key: .mockAny(), request: .mockAny())
        monitor.startResource(key: .mockAny(), url: .mockRandom())
        monitor.startResource(key: .mockAny(), httpMethod: .mockAny(), urlString: .mockAny())
        monitor.addResourceMetrics(key: .mockAny(), metrics: .mockAny())
        monitor.stopResource(key: .mockAny(), response: .mockAny())
        monitor.stopResource(key: .mockAny(), kind: .mockAny())
        monitor.stopResourceWithError(key: .mockAny(), error: ProgrammerError(description: .mockAny()))
        monitor.stopResourceWithError(key: .mockAny(), message: .mockAny())
        monitor.addAction(type: .click, name: .mockAny())
        monitor.startAction(type: .click, name: .mockAny())
        monitor.stopAction(type: .click)
        monitor.startOperation(name: .mockAny())
        monitor.succeedOperation(name: .mockAny())
        monitor.failOperation(name: .mockAny(), reason: .mockAny())
    }

    func testStartResourceWithKeyAndDefaults() {
        let monitor = RUMMonitorCommandSpy()

        monitor.startResource(key: "k", url: .mockRandom())

        XCTAssertEqual(monitor.resourceCommands, ["RUMStartResourceCommand k"])
    }

    func testAddErrorMessageOnly() {
        let monitor = RUMMonitorCommandSpy()

        monitor.addError(message: "m")

        XCTAssertEqual((monitor.commands.last as? RUMAddCurrentViewErrorCommand)?.message, "m")
    }

    @available(*, deprecated)
    func testResourceKeyExtensionMethodsForwardToKey() {
        let monitor = RUMMonitorCommandSpy()

        monitor.startResource(resourceKey: "k1", request: .mockAny())
        monitor.startResource(resourceKey: "k2", url: .mockRandom())
        monitor.startResource(resourceKey: "k3", httpMethod: .mockAny(), urlString: .mockAny())
        monitor.addResourceMetrics(resourceKey: "k4", metrics: .mockAny())
        monitor.stopResource(resourceKey: "k5", response: .mockAny())
        monitor.stopResource(resourceKey: "k6", kind: .mockAny())
        monitor.stopResourceWithError(resourceKey: "k7", error: ProgrammerError(description: .mockAny()))
        monitor.stopResourceWithError(resourceKey: "k8", message: .mockAny())

        XCTAssertEqual(monitor.resourceCommands, [
            "RUMStartResourceCommand k1",
            "RUMStartResourceCommand k2",
            "RUMStartResourceCommand k3",
            "RUMAddResourceMetricsCommand k4",
            "RUMStopResourceCommand k5",
            "RUMStopResourceCommand k6",
            "RUMStopResourceWithErrorCommand k7",
            "RUMStopResourceWithErrorCommand k8",
        ])
    }
}
