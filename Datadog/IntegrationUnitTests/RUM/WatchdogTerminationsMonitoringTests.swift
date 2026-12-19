/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
@testable import TestUtilities
import DatadogInternal
import DatadogCrashReporting
@testable import DatadogCore
@testable import DatadogRUM

class WatchdogTerminationsMonitoringTests: XCTestCase {
    var core: DatadogCoreProxy! // swiftlint:disable:this implicitly_unwrapped_optional
    /// The core behind `core`. `Datadog.set(trackingConsent:in:)` does nothing on the proxy.
    var datadogCore: DatadogCore! // swiftlint:disable:this implicitly_unwrapped_optional
    var rumConfig = RUM.Configuration(applicationID: .mockAny())
    let device: DeviceInfo = .init(
        name: .mockAny(),
        model: .mockAny(),
        osName: .mockAny(),
        architecture: .mockAny(),
        isSimulator: false,
        vendorId: .mockAny(),
        isDebugging: false,
        systemBootTime: .init(),
        logicalCpuCount: .mockRandom(),
        totalRam: .mockRandom()
    )

    override func setUp() {
        super.setUp()
        core = DatadogCoreProxy()
        rumConfig.trackWatchdogTerminations = true
    }

        override func tearDownWithError() throws {
        try core.flushAndTearDown()
        core = nil
        datadogCore = nil

        super.tearDown()
    }

    func testGivenRUMAndCrashReportingEnabled_whenWatchdogTerminatesTheApp_thenWatchdogTerminationEventIsReported() throws {
        // given
        core.context = .mockWith(
            device: device,
            trackingConsent: .granted,
            applicationStateHistory: .mockAppInForeground()
        )
        rumConfig.processID = .mockRandom()
        oneOf(
            [ // no matter of RUM or CR initialization order
                {
                    RUM.enable(with: self.rumConfig, in: self.core)
                    CrashReporting.enable(in: self.core)
                },
                {
                    CrashReporting.enable(in: self.core)
                    RUM.enable(with: self.rumConfig, in: self.core)
                },
            ]
        )

        try waitForWatchdogTerminationCheck(core: core)
        let monitor = RUMMonitor.shared(in: core)
        monitor.startView(key: "foo")
        let views = core.waitAndReturnEvents(ofFeature: RUMFeature.name, ofType: RUMViewEvent.self)
        let errorsBeforeCrash = core.waitAndReturnEvents(ofFeature: RUMFeature.name, ofType: RUMErrorEvent.self)
        XCTAssertEqual(errorsBeforeCrash.count, 0)

        let erroringView = try XCTUnwrap(views.last)
        XCTAssertEqual(erroringView.view.name, "foo")

        core.context = .mockWith(
            device: device,
            trackingConsent: .pending,
            applicationStateHistory: .mockAppInForeground()
        )

        // re-enable RUM to trigger the watchdog termination event
        // update the process ID to make sure check treats it as a new app launch
        rumConfig.processID = .mockRandom()
        oneOf(
            [ // no matter of RUM or CR initialization order
                {
                    RUM.enable(with: self.rumConfig, in: self.core)
                    CrashReporting.enable(in: self.core)
                },
                {
                    CrashReporting.enable(in: self.core)
                    RUM.enable(with: self.rumConfig, in: self.core)
                },
            ]
        )

        try waitForWatchdogTerminationCheck(core: core)

        let errors = core.waitAndReturnEvents(ofFeature: RUMFeature.name, ofType: RUMErrorEvent.self)
        let watchdogCrash = try XCTUnwrap(errors.first)
        XCTAssertEqual(watchdogCrash.error.stack, WatchdogTerminationReporter.Constants.stackNotAvailableErrorMessage)
        XCTAssertEqual(watchdogCrash.view.name, "foo")

        XCTAssertEqual(watchdogCrash.error.message, WatchdogTerminationReporter.Constants.errorMessage)
        XCTAssertEqual(watchdogCrash.error.type, WatchdogTerminationReporter.Constants.errorType)
        XCTAssertEqual(watchdogCrash.error.source, .source)
        XCTAssertEqual(watchdogCrash.error.category, .watchdogTermination)
    }

    func testGivenConsentRevokedAfterStart_whenWatchdogTerminatesTheAppAndConsentIsGrantedOnNextLaunch_thenWatchdogTerminationIsNotReported() throws {
        // Given
        try launch(trackingConsent: .granted)
        startView()
        set(trackingConsent: .notGranted)

        // When
        try relaunch(trackingConsent: .granted)

        // Then
        XCTAssertNil(reportedWatchdogTermination())
    }

    func testGivenConsentSetToPendingAfterStart_whenWatchdogTerminatesTheAppAndConsentIsGrantedOnNextLaunch_thenWatchdogTerminationIsNotReported() throws {
        // Given
        try launch(trackingConsent: .granted)
        startView()
        set(trackingConsent: .pending)

        // When
        try relaunch(trackingConsent: .granted)

        // Then
        XCTAssertNil(reportedWatchdogTermination())
    }

    func testGivenConsentPending_whenWatchdogTerminatesTheAppAndConsentIsGrantedOnNextLaunch_thenWatchdogTerminationIsNotReported() throws {
        // Given
        try launch(trackingConsent: .pending)
        startView()

        // When
        try relaunch(trackingConsent: .granted)

        // Then
        XCTAssertNil(reportedWatchdogTermination())
    }

    func testGivenConsentGrantedAfterStart_whenWatchdogTerminatesTheApp_thenWatchdogTerminationIsReported() throws {
        // Given
        try launch(trackingConsent: .pending)
        startView()
        set(trackingConsent: .granted)

        // When
        try relaunch(trackingConsent: .granted)

        // Then
        let watchdogTermination = try XCTUnwrap(reportedWatchdogTermination())
        XCTAssertEqual(watchdogTermination.view.name, "foo")
    }

    func testGivenConsentGrantedAfterStart_whenWatchdogTerminatesTheAppAndConsentIsNotGrantedOnNextLaunch_thenWatchdogTerminationIsReported() throws {
        // Given
        try launch(trackingConsent: .notGranted)
        startView()
        set(trackingConsent: .granted)

        // When
        try relaunch(trackingConsent: .notGranted)

        // Then
        let watchdogTermination = try XCTUnwrap(reportedWatchdogTermination())
        XCTAssertEqual(watchdogTermination.view.name, "foo")
    }

    /// Starts the SDK in a new core, as on the first launch of the app.
    private func launch(trackingConsent: TrackingConsent) throws {
        try core.flushAndTearDown()
        try startSDK(trackingConsent: trackingConsent)
    }

    /// Stops the SDK without deleting its data, as when the app is killed, and starts it again in a new core.
    private func relaunch(trackingConsent: TrackingConsent) throws {
        datadogCore.flushAndTearDown()
        try startSDK(trackingConsent: trackingConsent)
    }

    private func startSDK(trackingConsent: TrackingConsent) throws {
        let context: DatadogContext = .mockWith(device: device, trackingConsent: trackingConsent, applicationStateHistory: .mockAppInForeground())
        datadogCore = DatadogCore(
            directory: temporaryCoreDirectory,
            dateProvider: SystemDateProvider(),
            initialConsent: trackingConsent,
            performance: .mockAny(),
            httpClient: HTTPClientMock(),
            encryption: nil,
            contextProvider: DatadogContextProvider(context: context),
            applicationVersion: context.version,
            maxBatchesPerUpload: 1,
            backgroundTasksEnabled: false
        )
        core = DatadogCoreProxy(core: datadogCore)
        // update the process ID to make sure check treats it as a new app launch
        rumConfig.processID = .mockRandom()
        RUM.enable(with: rumConfig, in: core)
        CrashReporting.enable(in: core)
        try waitForWatchdogTerminationCheck(core: core)
    }

    private func startView() {
        RUMMonitor.shared(in: core).startView(key: "foo")
        waitUntilStored(RUMViewEvent.self, forKey: .watchdogRUMViewEvent) { $0?.view.name == "foo" }
    }

    private func set(trackingConsent: TrackingConsent) {
        Datadog.set(trackingConsent: trackingConsent, in: datadogCore)
        waitUntilStored(AppStateInfo.self, forKey: .appStateKey) { $0?.trackingConsent == trackingConsent }
    }

    private func reportedWatchdogTermination() -> RUMErrorEvent? {
        let errors = core.waitAndReturnEvents(ofFeature: RUMFeature.name, ofType: RUMErrorEvent.self)
        return errors.first { $0.error.category == .watchdogTermination }
    }

    /// Reads the RUM data store until the value stored for the given key matches the predicate.
    private func waitUntilStored<Value: Codable>(
        _ type: Value.Type,
        forKey key: RUMDataStore.Key,
        timeout: TimeInterval = 5,
        where predicate: @escaping (Value?) -> Bool
    ) {
        let dataStore = core.scope(for: RUMFeature.self).rumDataStore
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let read = expectation(description: "Value is read from the data store")
            var matches = false
            dataStore.value(forKey: key) { (value: Value?) in
                matches = predicate(value)
                read.fulfill()
            }
            wait(for: [read], timeout: 1)
            if matches {
                return
            }
        }
        XCTFail("The value stored for \(key) does not match")
    }

    /// Watchdog Termination check is done in the background, we need to wait for it to finish before we can proceed with the test
    /// - Parameter core: `DatadogCoreProxy` instance
    func waitForWatchdogTerminationCheck(core: DatadogCoreProxy) throws {
        let watchdogTermination = try XCTUnwrap(core.get(feature: RUMFeature.self)?.instrumentation.watchdogTermination)
        while watchdogTermination.currentState != .started {
            Thread.sleep(forTimeInterval: .fromMilliseconds(100))
        }
    }
}
