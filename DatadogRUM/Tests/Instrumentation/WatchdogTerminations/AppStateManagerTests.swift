/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-2020 Datadog, Inc.
 */

import XCTest
import DatadogInternal
@testable import DatadogRUM
import TestUtilities

final class AppStateManagerTests: XCTestCase {
    // swiftlint:disable implicitly_unwrapped_optional
    var sut: AppStateManager!
    var featureScope: FeatureScopeMock!
    // swiftlint:enable implicitly_unwrapped_optional

    override func setUpWithError() throws {
        try super.setUpWithError()

        featureScope = FeatureScopeMock()
        sut = AppStateManager(
            featureScope: featureScope,
            processId: .init(),
            syntheticsEnvironment: false
        )
    }

    func testDeleteAppState() {
        waitForInitialState(of: sut)

        let isActiveExpectation = expectation(description: "isActive is set")
        featureScope.rumDataStore.value(forKey: .appStateKey) { (appState: AppStateInfo?) in
            XCTAssertNotNil(appState)
            isActiveExpectation.fulfill()
        }
        wait(for: [isActiveExpectation], timeout: 1)

        let deleteExpectation = expectation(description: "isActive is set to false")
        sut.deleteAppState()
        featureScope.rumDataStore.value(forKey: .appStateKey) { (appState: AppStateInfo?) in
            XCTAssertNil(appState)
            deleteExpectation.fulfill()
        }

        wait(for: [deleteExpectation], timeout: 1)
    }

    func testOnInitialStateLoaded_thereIsAPreviousAppState() {
        // Given
        let dataStore = DataStoreAsyncMock()
        let featureScope = FeatureScopeMock(dataStore: dataStore)
        let mockedPreviousState: AppStateInfo = .mockRandom()
        featureScope.rumDataStore.setValue(mockedPreviousState, forKey: .appStateKey)
        dataStore.flush()

        // When
        let appStateManager = AppStateManager(
            featureScope: featureScope,
            processId: .init(),
            syntheticsEnvironment: false
        )

        let appStateExpectation = expectation(description: "There is a previous app state")
        appStateManager.previousAppStateInfo { previousAppState in
            // Then
            XCTAssertEqual(previousAppState?.debugDescription, mockedPreviousState.debugDescription)
            appStateExpectation.fulfill()
        }

        wait(for: [appStateExpectation], timeout: 0.1)
    }

    func testWhenTrackingConsentChanges_itSavesTheLatestConsent() throws {
        // Given
        let dataStore = DataStoreAsyncMock()
        let featureScope = FeatureScopeMock(dataStore: dataStore)
        featureScope.contextMock.trackingConsent = .granted
        let appStateManager = AppStateManager(featureScope: featureScope, processId: .init(), syntheticsEnvironment: false)
        waitForInitialState(of: appStateManager)

        for trackingConsent in [TrackingConsent.notGranted, .pending, .granted] {
            // When
            appStateManager.updateTrackingConsent(trackingConsent)
            dataStore.flush()

            // Then
            let appState = try XCTUnwrap(storedAppState(in: featureScope))
            XCTAssertEqual(appState.trackingConsent, trackingConsent)
        }
    }

    func testWhenAppStateAndTrackingConsentChangeTogether_itSavesBoth() throws {
        // Given
        let dataStore = DataStoreAsyncMock()
        let featureScope = FeatureScopeMock(dataStore: dataStore)
        featureScope.contextMock.trackingConsent = .granted
        let appStateManager = AppStateManager(featureScope: featureScope, processId: .init(), syntheticsEnvironment: false)
        waitForInitialState(of: appStateManager)

        // When
        appStateManager.updateAppState(state: backgroundState)
        appStateManager.updateTrackingConsent(.notGranted)
        dataStore.flush()

        // Then
        let appState = try XCTUnwrap(storedAppState(in: featureScope))
        XCTAssertFalse(appState.isActive)
        XCTAssertEqual(appState.trackingConsent, .notGranted)
    }

    func testWhenContextMessageIsReceived_itSavesItsAppStateAndTrackingConsent() throws {
        // Given
        let dataStore = DataStoreAsyncMock()
        let featureScope = FeatureScopeMock(dataStore: dataStore)
        featureScope.contextMock.trackingConsent = .granted
        let appStateManager = AppStateManager(featureScope: featureScope, processId: .init(), syntheticsEnvironment: false)
        waitForInitialState(of: appStateManager)

        // When
        let context: DatadogContext = .mockWith(
            trackingConsent: .notGranted,
            applicationStateHistory: .init(initialState: backgroundState, date: Date())
        )
        let isConsumed = appStateManager.receive(message: .context(context), from: NOPDatadogCore())
        dataStore.flush()

        // Then
        XCTAssertFalse(isConsumed)
        let appState = try XCTUnwrap(storedAppState(in: featureScope))
        XCTAssertFalse(appState.isActive)
        XCTAssertEqual(appState.trackingConsent, .notGranted)
    }

    func testWhenChangesArriveBeforeInitialStateIsStored_itSavesThemWithTheInitialState() throws {
        // Given
        let dataStore = DataStoreAsyncMock()
        let featureScope = FeatureScopeMock(dataStore: dataStore, deferContext: true)
        featureScope.contextMock.trackingConsent = .granted
        let appStateManager = AppStateManager(featureScope: featureScope, processId: .init(), syntheticsEnvironment: false)
        dataStore.flush()

        // When
        appStateManager.updateAppState(state: backgroundState)
        appStateManager.updateTrackingConsent(.notGranted)
        featureScope.flushDeferredContexts()
        dataStore.flush()

        // Then
        let appState = try XCTUnwrap(storedAppState(in: featureScope))
        XCTAssertFalse(appState.isActive)
        XCTAssertEqual(appState.trackingConsent, .notGranted)
    }

    func testWhenChangeKeepsTheAppState_itDoesNotWriteIt() {
        // Given
        let dataStore = DataStoreAsyncMock()
        let featureScope = FeatureScopeMock(dataStore: dataStore)
        featureScope.contextMock.trackingConsent = .granted
        let appStateManager = AppStateManager(featureScope: featureScope, processId: .init(), syntheticsEnvironment: false)
        waitForInitialState(of: appStateManager)
        appStateManager.deleteAppState()

        // When
        appStateManager.updateTrackingConsent(.granted)
        appStateManager.updateAppState(state: .active)
        dataStore.flush()

        // Then
        XCTAssertNil(storedAppState(in: featureScope))
    }

    func testCurrentAppStateInfo_itReturnsTheAppStateOfThisRunWithItsChanges() throws {
        // Given
        let featureScope = FeatureScopeMock()
        featureScope.contextMock.trackingConsent = .granted
        let processId = UUID()
        let appStateManager = AppStateManager(featureScope: featureScope, processId: processId, syntheticsEnvironment: true)
        waitForInitialState(of: appStateManager)

        // When
        appStateManager.updateTrackingConsent(.notGranted)
        var currentAppState: AppStateInfo?
        let currentStateExpectation = expectation(description: "Current app state is returned")
        appStateManager.currentAppStateInfo { appState in
            currentAppState = appState
            currentStateExpectation.fulfill()
        }
        wait(for: [currentStateExpectation], timeout: 1)

        // Then
        let appState = try XCTUnwrap(currentAppState)
        XCTAssertEqual(appState.processId, processId)
        XCTAssertTrue(appState.syntheticsEnvironment)
        XCTAssertEqual(appState.trackingConsent, .notGranted)
    }

    func testWhenFieldsChangeConcurrently_itSavesAllOfThem() throws {
        // Given
        let dataStore = DataStoreAsyncMock()
        let featureScope = FeatureScopeMock(dataStore: dataStore, deferContext: true)
        featureScope.contextMock.trackingConsent = .granted
        let appStateManager = AppStateManager(featureScope: featureScope, processId: .init(), syntheticsEnvironment: false)
        dataStore.flush()

        // When
        callConcurrently(
            closures: [
                { appStateManager.updateAppState(state: self.backgroundState) },
                { appStateManager.updateTrackingConsent(.notGranted) },
                { featureScope.flushDeferredContexts() }
            ],
            iterations: 50
        )
        dataStore.flush()

        // Then
        let appState = try XCTUnwrap(storedAppState(in: featureScope))
        XCTAssertFalse(appState.isActive)
        XCTAssertEqual(appState.trackingConsent, .notGranted)
    }

    private var backgroundState: AppState {
        #if os(macOS)
        return .hidden
        #else
        return .background
        #endif
    }

    private func waitForInitialState(of appStateManager: AppStateManager) {
        let initialStateExpectation = expectation(description: "Initial state is loaded")
        appStateManager.previousAppStateInfo { _ in initialStateExpectation.fulfill() }
        wait(for: [initialStateExpectation], timeout: 1)
    }

    private func storedAppState(in featureScope: FeatureScopeMock) -> AppStateInfo? {
        var appState: AppStateInfo?
        let readExpectation = expectation(description: "App state is read")
        featureScope.rumDataStore.value(forKey: .appStateKey) { (value: AppStateInfo?) in
            appState = value
            readExpectation.fulfill()
        }
        wait(for: [readExpectation], timeout: 1)
        return appState
    }

    #if os(macOS)
    func testUpdateAppState_itUpdatesCorrectly() {
        // Given
        let dataStore = DataStoreAsyncMock()
        let featureScope = FeatureScopeMock(dataStore: dataStore)
        let initialStateQueue = DispatchQueue(label: "com.datadoghq.tests.initial-state-update")
        let initialState = AppStateInfo.mockWith(wasTerminated: false, isActive: true)
        featureScope.rumDataStore.setValue(initialState, forKey: .appStateKey)
        dataStore.flush()

        let appStateManager = AppStateManager(
            featureScope: featureScope,
            processId: .init(),
            syntheticsEnvironment: false,
            queue: initialStateQueue
        )

        let initialStateExpectation = expectation(description: "Initial state is loaded")
        appStateManager.previousAppStateInfo { previousAppState in
            XCTAssertEqual(previousAppState?.wasTerminated, false)
            XCTAssertEqual(previousAppState?.isActive, true)
            initialStateExpectation.fulfill()
        }
        wait(for: [initialStateExpectation], timeout: 0.1)

        let transitions: [(state: AppState, isActive: Bool, wasTerminated: Bool)] = [
            (.active, true, false),
            (.inactive, false, false),
            (.hidden, false, false),
            (.lockScreen, false, false),
            (.sleeping, false, false),
            (.terminating, false, true)
        ]

        for transition in transitions {
            // When
            appStateManager.updateAppState(state: transition.state)
            dataStore.flush()

            // Then
            let stateExpectation = expectation(description: "App state is updated for \(transition.state)")
            featureScope.rumDataStore.value(forKey: .appStateKey) { (appState: AppStateInfo?) in
                XCTAssertEqual(appState?.isActive, transition.isActive)
                XCTAssertEqual(appState?.wasTerminated, transition.wasTerminated)
                stateExpectation.fulfill()
            }
            wait(for: [stateExpectation], timeout: 0.1)
        }
    }
    #else
    func testUpdateAppState_itUpdatesCorrectly() {
        // Given
        let dataStore = DataStoreAsyncMock()
        let featureScope = FeatureScopeMock(dataStore: dataStore)
        let initialStateQueue = DispatchQueue(label: "com.datadoghq.tests.initial-state-update")
        let initialState = AppStateInfo.mockWith(wasTerminated: false, isActive: true)
        featureScope.rumDataStore.setValue(initialState, forKey: .appStateKey)
        dataStore.flush()

        let appStateManager = AppStateManager(
            featureScope: featureScope,
            processId: .init(),
            syntheticsEnvironment: false,
            queue: initialStateQueue
        )

        let initialStateExpectation = expectation(description: "Initial state is loaded")
        appStateManager.previousAppStateInfo { previousAppState in
            XCTAssertEqual(previousAppState?.wasTerminated, false)
            XCTAssertEqual(previousAppState?.isActive, true)
            initialStateExpectation.fulfill()
        }
        wait(for: [initialStateExpectation], timeout: 0.1)

        // When
        appStateManager.updateAppState(state: .active)
        dataStore.flush()

        // Then
        let isActiveExpectation = expectation(description: "isActive is set to true")
        featureScope.rumDataStore.value(forKey: .appStateKey) { (appState: AppStateInfo?) in
            XCTAssertTrue(appState?.isActive == true)
            isActiveExpectation.fulfill()
        }
        wait(for: [isActiveExpectation], timeout: 0.1)

        // When
        appStateManager.updateAppState(state: .background)
        dataStore.flush()

        // Then
        let isBackgroundedExpectation = expectation(description: "isActive is set to false")
        featureScope.rumDataStore.value(forKey: .appStateKey) { (appState: AppStateInfo?) in
            XCTAssertTrue(appState?.isActive == false)
            isBackgroundedExpectation.fulfill()
        }

        wait(for: [isBackgroundedExpectation], timeout: 0.1)
    }

    func testUpdateAppState_whenAppBecomesInactive_itIsStillActive() throws {
        // Given
        let dataStore = DataStoreAsyncMock()
        let featureScope = FeatureScopeMock(dataStore: dataStore)
        let appStateManager = AppStateManager(featureScope: featureScope, processId: .init(), syntheticsEnvironment: false)
        waitForInitialState(of: appStateManager)
        appStateManager.updateAppState(state: .active)

        // When
        appStateManager.updateAppState(state: .inactive)
        dataStore.flush()

        // Then
        let appState = try XCTUnwrap(storedAppState(in: featureScope))
        XCTAssertTrue(appState.isActive, "An inactive app is still in the foreground")
    }
    #endif
}
