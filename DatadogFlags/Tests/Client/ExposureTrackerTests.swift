/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import DatadogInternal
import TestUtilities

@_spi(Internal)
@testable import DatadogFlags

final class ExposureTrackingConsentTests: XCTestCase {
    private let receiver = ExposureTrackingConsent()
    private let exposure = ExposureTracker.Exposure(targetingKey: "user", flagKey: "flag", allocationKey: "allocation", variationKey: "on", serialID: nil)

    func testRegistrationAppliesTheLatestConsentWhenGrantOvertakesIt() {
        let lock = PausingLock()
        let tracker = ExposureTracker(lock: lock)
        send(.notGranted, revision: 0)

        whilePaused(lock, applying: { self.receiver.register(tracker) }) {
            self.send(.granted, revision: 1)
        }

        XCTAssertTrue(tracker.track(exposure))
        XCTAssertFalse(tracker.track(exposure))
    }

    func testGrantCarriesAnOutstandingDenialAndClearsOnlyOnce() {
        let lock = PausingLock()
        let tracker = ExposureTracker(lock: lock)
        receiver.register(tracker)
        XCTAssertTrue(tracker.track(exposure))

        whilePaused(lock, applying: { self.send(.notGranted, revision: 1) }) {
            self.send(.granted, revision: 2)
            XCTAssertTrue(tracker.track(self.exposure))
        }

        XCTAssertFalse(tracker.track(exposure))
    }

    func testOlderContextCannotReenableRecordingForANewTracker() {
        send(.notGranted, revision: 2)
        send(.granted, revision: 1)
        let tracker = ExposureTracker()
        receiver.register(tracker)
        XCTAssertTrue(tracker.track(exposure))
        XCTAssertTrue(tracker.track(exposure))
        XCTAssertFalse(receiver.receive(message: .payload("unused"), from: NOPDatadogCore()))
    }

    private func send(_ consent: TrackingConsent, revision: UInt64) {
        var context = DatadogContext.mockWith(trackingConsent: consent)
        context.trackingConsentRevision = revision
        XCTAssertTrue(receiver.receive(message: .context(context), from: NOPDatadogCore()))
    }

    private func whilePaused(_ lock: PausingLock, applying first: @escaping () -> Void, run second: @escaping () -> Void) {
        let firstDone = expectation(description: "first update applied")
        let secondDone = expectation(description: "second update applied while first is paused")
        lock.arm.signal()
        DispatchQueue.global().async { first(); firstDone.fulfill() }
        XCTAssertEqual(lock.entered.wait(timeout: .now() + 2), .success)
        DispatchQueue.global().async { second(); secondDone.fulfill() }
        wait(for: [secondDone], timeout: 2)
        lock.resume.signal()
        wait(for: [firstDone], timeout: 2)
    }

    private final class PausingLock: NSLocking {
        let arm = DispatchSemaphore(value: 0)
        let entered = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        private let underlying = NSLock()

        func lock() {
            if arm.wait(timeout: .now()) == .success {
                entered.signal()
                resume.wait()
            }
            underlying.lock()
        }

        func unlock() { underlying.unlock() }
    }
}

final class ExposureTrackerTests: XCTestCase {
    func testItSuppressesRepeatedAssignment() {
        // Given
        let tracker = ExposureTracker()
        let exposure = ExposureTracker.Exposure(
            targetingKey: "subject-1",
            flagKey: "flag-1",
            allocationKey: "allocation-a",
            variationKey: "variation-a",
            serialID: nil
        )

        // When
        let firstTrack = tracker.track(exposure)
        let secondTrack = tracker.track(exposure)

        // Then
        XCTAssertTrue(firstTrack)
        XCTAssertFalse(secondTrack)
    }

    func testItTracksAssignmentCycle() {
        // Given
        let tracker = ExposureTracker()
        let exposureA = ExposureTracker.Exposure(
            targetingKey: "subject-1",
            flagKey: "flag-1",
            allocationKey: "allocation-a",
            variationKey: "variation-a",
            serialID: nil
        )
        let exposureB = ExposureTracker.Exposure(
            targetingKey: "subject-1",
            flagKey: "flag-1",
            allocationKey: "allocation-b",
            variationKey: "variation-b",
            serialID: nil
        )

        // When
        let firstTrack = tracker.track(exposureA)
        let secondTrack = tracker.track(exposureB)
        let thirdTrack = tracker.track(exposureA)

        // Then
        XCTAssertTrue(firstTrack)
        XCTAssertTrue(secondTrack)
        XCTAssertTrue(thirdTrack)
    }

    func testItTracksSerialIDAppearingOnAnUnchangedAssignment() {
        // Given
        let tracker = ExposureTracker()
        let withoutSerialID = ExposureTracker.Exposure(
            targetingKey: "subject-1",
            flagKey: "flag-1",
            allocationKey: "allocation-a",
            variationKey: "variation-a",
            serialID: nil
        )
        let withSerialID = ExposureTracker.Exposure(
            targetingKey: "subject-1",
            flagKey: "flag-1",
            allocationKey: "allocation-a",
            variationKey: "variation-a",
            serialID: 0
        )

        // When
        let firstTrack = tracker.track(withoutSerialID)
        let secondTrack = tracker.track(withSerialID)
        let thirdTrack = tracker.track(withSerialID)

        // Then
        XCTAssertTrue(firstTrack)
        XCTAssertTrue(secondTrack)
        XCTAssertFalse(thirdTrack)
    }

    func testItTracksSerialIDChangingOnAnUnchangedAssignment() {
        // Given
        let tracker = ExposureTracker()
        let exposureA = ExposureTracker.Exposure(
            targetingKey: "subject-1",
            flagKey: "flag-1",
            allocationKey: "allocation-a",
            variationKey: "variation-a",
            serialID: 340_132
        )
        let exposureB = ExposureTracker.Exposure(
            targetingKey: "subject-1",
            flagKey: "flag-1",
            allocationKey: "allocation-a",
            variationKey: "variation-a",
            serialID: 340_133
        )

        // When
        let firstTrack = tracker.track(exposureA)
        let secondTrack = tracker.track(exposureB)

        // Then
        XCTAssertTrue(firstTrack)
        XCTAssertTrue(secondTrack)
    }

    func testItTracksTwoSubjectsAcrossManyFlags() {
        // Given
        let tracker = ExposureTracker()
        let targetingKeys = ["subject-1", "subject-2"]
        let flagKeys = (0..<2_500).map { "flag-\($0)" }

        // Then
        for targetingKey in targetingKeys {
            for flagKey in flagKeys {
                XCTAssertTrue(
                    tracker.track(
                        .init(
                            targetingKey: targetingKey,
                            flagKey: flagKey,
                            allocationKey: "allocation-a",
                            variationKey: "variation-a",
                            serialID: nil
                        )
                    )
                )
            }
        }

        for targetingKey in targetingKeys {
            for flagKey in flagKeys {
                XCTAssertFalse(
                    tracker.track(
                        .init(
                            targetingKey: targetingKey,
                            flagKey: flagKey,
                            allocationKey: "allocation-a",
                            variationKey: "variation-a",
                            serialID: nil
                        )
                    )
                )
            }
        }
    }
}
