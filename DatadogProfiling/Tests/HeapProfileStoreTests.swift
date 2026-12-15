/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

#if !os(watchOS) && !os(macOS)

import XCTest
@preconcurrency import DatadogInternal
import TestUtilities
@testable import DatadogProfiling

final class HeapProfileStoreTests: XCTestCase {
    private let queue = DispatchQueue(label: "test.heap-profile-store")
    private let dataStore = DataStoreMock()
    private let capturedAt = Date(timeIntervalSince1970: 1_800_000_000)
    private let previousLaunch = Date(timeIntervalSince1970: 1_799_999_900.1234567)
    private let sessionID = UUID()

    func testRecoveryPreservesHeapTimeContextTagsAndErrorID() throws {
        try saveCheckpoint()
        let core = makeCore()
        let store = makeStore(core: core)
        receiveTermination(on: store, core: core)
        // Repeated context broadcasts must not enqueue another recovery.
        receiveTermination(on: store, core: core)

        let event = try XCTUnwrap(core.events(ofType: ProfileEvent.self).first)
        XCTAssertEqual(core.events.count, 1)
        XCTAssertEqual(event.start, capturedAt.addingTimeInterval(-60))
        XCTAssertEqual(event.end, capturedAt)
        XCTAssertEqual(event.additionalAttributes?["application.id"] as? String, "application")
        XCTAssertEqual(event.additionalAttributes?["session.id"] as? String, sessionID.uuidString.lowercased())
        XCTAssertEqual(event.additionalAttributes?["view.id"] as? [String], ["captured-view"])
        XCTAssertEqual(event.additionalAttributes?["error.id"] as? [String], ["termination-error"])
        XCTAssertTrue(event.tags.contains("service:previous-service"))
        XCTAssertTrue(event.tags.contains("operation:trigger"))
        let attachments = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        XCTAssertEqual(attachments.pprofs.map(\.data), [Data([1, 2, 3])])
        let events = try XCTUnwrap(JSONSerialization.jsonObject(with: attachments.rumEvents) as? [[String: Any]])
        XCTAssertEqual(events.first?["id"] as? String, "termination-error")
        XCTAssertEqual(events.first?["start_ns"] as? Int64, 1_800_000_005_000_000_000)
    }

    func testNewCaptureDoesNotOverwritePreviousRunAwaitingDetection() throws {
        try saveCheckpoint()
        let core = makeCore()
        let store = makeStore(core: core)
        store.save(snapshot(data: Data([9])), context: core.context)
        drain()

        receiveTermination(on: store, core: core)

        let attachments = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        XCTAssertEqual(attachments.pprofs.first?.data, Data([1, 2, 3]))
    }

    func testMismatchedProcessApplicationOrSessionDoesNotRecover() throws {
        try saveCheckpoint()
        for field in 0..<3 {
            let core = makeCore()
            let store = makeStore(core: core)
            receiveTermination(
                on: store,
                core: core,
                processLaunchDate: field == 0 ? previousLaunch.addingTimeInterval(-1) : previousLaunch,
                applicationID: field == 1 ? "another-application" : "application",
                sessionID: field == 2 ? UUID() : sessionID
            )
            XCTAssertTrue(core.events.isEmpty)
        }
    }

    func testSameProcessCannotRecoverItsOwnCheckpoint() throws {
        try saveCheckpoint()
        let core = makeCore(launch: previousLaunch)
        let store = makeStore(core: core)
        receiveTermination(on: store, core: core)
        XCTAssertTrue(core.events.isEmpty)
    }

    func testMissingCorruptAndIncompatibleCheckpointsDoNotRecover() {
        for value in [DataStoreValueResult.noValue, .value(Data([0, 1]), dataStoreDefaultKeyVersion), .value(Data(), 999)] {
            dataStore.storage[HeapProfileStore.Constants.key] = value
            let core = makeCore()
            let store = makeStore(core: core)
            receiveTermination(on: store, core: core)
            XCTAssertTrue(core.events.isEmpty)
        }
    }

    func testExpiredAndFutureCheckpointsDoNotRecover() throws {
        try saveCheckpoint()
        for now in [capturedAt.addingTimeInterval(-1), capturedAt.addingTimeInterval(HeapProfileStore.Constants.maxAge + 1)] {
            let core = makeCore()
            let store = makeStore(core: core, now: now)
            receiveTermination(on: store, core: core)
            XCTAssertTrue(core.events.isEmpty)
        }
    }

    func testPendingConsentDefersRecoveryUntilGranted() throws {
        try saveCheckpoint()
        let core = makeCore()
        let store = makeStore(core: core)
        receiveTermination(on: store, core: core, consent: .pending)
        XCTAssertTrue(core.events.isEmpty)
        receiveTermination(on: store, core: core, consent: .granted)
        XCTAssertEqual(core.events.count, 1)
    }

    func testRevocationDeletesCheckpointAndPreventsRecoveryAfterRegrant() throws {
        try saveCheckpoint()
        let core = makeCore()
        let store = makeStore(core: core)
        receiveTermination(on: store, core: core, consent: .notGranted)
        XCTAssertNil(dataStore.storage[HeapProfileStore.Constants.key])
        receiveTermination(on: store, core: core, consent: .granted)
        XCTAssertTrue(core.events.isEmpty)
    }

    func testDisabledMemoryDeletesCheckpointWithoutRecovery() throws {
        try saveCheckpoint()
        let core = makeCore()
        let store = makeStore(core: core, isEnabled: false)
        receiveTermination(on: store, core: core)
        XCTAssertTrue(core.events.isEmpty)
        XCTAssertNil(dataStore.storage[HeapProfileStore.Constants.key])
    }

    func testPendingAndDeniedConsentDoNotSaveCheckpoint() {
        for consent in [TrackingConsent.pending, .notGranted] {
            let core = makeCore()
            let store = makeStore(core: core)
            var context = core.context
            context.trackingConsent = consent
            store.save(snapshot(), context: context)
            drain()
            XCTAssertNil(dataStore.storage[HeapProfileStore.Constants.key])
        }
    }

    func testRevocationBeforeDeferredPersistencePreventsWrite() {
        let scope = FeatureScopeMock(context: makeCore().context)
        let writer = ProfileWriter(featureScope: scope)
        let store = HeapProfileStore(featureScope: scope, writer: writer, isEnabled: true, queue: queue)
        scope.contextMock.trackingConsent = .notGranted
        store.save(snapshot(), context: makeCore().context)
        drain()
        XCTAssertNil(scope.dataStoreMock.storage[HeapProfileStore.Constants.key])
    }

    func testFailedAndOversizedReplacementPreserveLastValidCheckpoint() throws {
        try saveCheckpoint()
        let original = dataStore.storage[HeapProfileStore.Constants.key]?.data()
        let core = makeCore()
        let store = makeStore(core: core)
        receiveTermination(on: store, core: core)
        dataStore.failingWriteKeys = [HeapProfileStore.Constants.key]
        store.save(snapshot(data: Data([9])), context: core.context)
        drain()
        XCTAssertEqual(dataStore.storage[HeapProfileStore.Constants.key]?.data(), original)

        dataStore.failingWriteKeys = []
        store.save(snapshot(data: Data(repeating: 1, count: HeapProfileStore.Constants.maxSize)), context: core.context)
        drain()
        XCTAssertEqual(dataStore.storage[HeapProfileStore.Constants.key]?.data(), original)
    }

    func testNoTerminationDoesNotUploadSavedCheckpoint() throws {
        try saveCheckpoint()
        let core = makeCore()
        let store = makeStore(core: core)
        _ = store.receive(message: .context(core.context), from: core)
        drain()
        XCTAssertTrue(core.events.isEmpty)
    }

    func testWatchdogTrackingDisabledDoesNotSaveCheckpoint() {
        let core = makeCore()
        let store = makeStore(core: core)
        store.save(snapshot(), context: core.context)
        drain()
        XCTAssertNil(dataStore.storage[HeapProfileStore.Constants.key])
    }

    func testSuccessfulReplacementKeepsOnlyLatestCompleteCapture() throws {
        let core = makeCore(launch: previousLaunch)
        core.context.set(additionalContext: WatchdogTerminationContext.notDetected)
        let store = makeStore(core: core)
        store.save(snapshot(), context: core.context)
        drain()
        store.save(snapshot(data: Data([4, 5])), context: core.context)
        drain()

        let nextCore = makeCore()
        let nextStore = makeStore(core: nextCore)
        receiveTermination(on: nextStore, core: nextCore)
        let attachments = try XCTUnwrap(nextCore.metadata.first as? ProfileAttachments)
        XCTAssertEqual(attachments.pprofs.first?.data, Data([4, 5]))
        XCTAssertEqual(dataStore.storage.count, 1)
    }

    func testReadInProgressRetainsPreviousCaptureWhileNewLaunchWrites() throws {
        try saveCheckpoint()
        let deferred = CheckpointDataStore(storage: dataStore.storage, defersReads: true)
        let core = makeCore()
        core.dataStore = deferred
        let store = makeStore(core: core)
        receiveTermination(on: store, core: core)
        XCTAssertTrue(core.events.isEmpty)
        store.save(snapshot(data: Data([9])), context: core.context)
        drain()
        deferred.completeRead()
        drain()

        let attachments = try XCTUnwrap(core.metadata.first as? ProfileAttachments)
        XCTAssertEqual(attachments.pprofs.first?.data, Data([1, 2, 3]))
    }

    func testBusyDiskDoesNotAccumulateCheckpointWrites() {
        let blocked = expectation(description: "Checkpoint write is in progress")
        let disk = CheckpointDataStore()
        disk.onFlush = { blocked.fulfill() }
        let core = makeCore()
        core.dataStore = disk
        core.context.set(additionalContext: WatchdogTerminationContext.notDetected)
        let store = makeStore(core: core)
        store.save(snapshot(), context: core.context)
        wait(for: [blocked], timeout: 2)
        for _ in 0..<100 {
            store.save(snapshot(data: Data([9])), context: core.context)
        }
        disk.resume.signal()
        drain()
        XCTAssertEqual(disk.writeCount, 1)
    }

    func testConcurrentCapturesAndContextsCannotRestoreDataAfterRevocation() {
        let core = makeCore()
        var context = core.context
        context.set(additionalContext: WatchdogTerminationContext.notDetected)
        let store = makeStore(core: core)
        let sampledContext = context
        let captured = snapshot()
        DispatchQueue.concurrentPerform(iterations: 1_000) { index in
            if index.isMultiple(of: 2) {
                store.save(captured, context: sampledContext)
            } else {
                _ = store.receive(message: .context(sampledContext), from: core)
            }
        }
        context.trackingConsent = .notGranted
        core.context = context
        _ = store.receive(message: .context(context), from: core)
        drain()
        XCTAssertNil(dataStore.storage[HeapProfileStore.Constants.key])
        XCTAssertTrue(core.events.isEmpty)
    }

    func testWaitingForPersistenceDoesNotBlockConsentRevocation() {
        let blocked = expectation(description: "Persistence acknowledgement is blocked")
        let disk = CheckpointDataStore()
        disk.onFlush = { blocked.fulfill() }
        let core = makeCore()
        core.dataStore = disk
        core.context.set(additionalContext: WatchdogTerminationContext.notDetected)
        let persistenceQueue = DispatchQueue(label: "test.blocked-persistence")
        let store = HeapProfileStore(
            featureScope: core,
            writer: ProfileWriter(featureScope: core),
            isEnabled: true,
            queue: queue,
            persistenceQueue: persistenceQueue
        )
        store.save(snapshot(), context: core.context)
        wait(for: [blocked], timeout: 2)

        core.context.trackingConsent = .notGranted
        _ = store.receive(message: .context(core.context), from: core)
        drain()
        disk.value(forKey: HeapProfileStore.Constants.key) { result in
            XCTAssertNil(result.data())
        }
        disk.resume.signal()
        persistenceQueue.sync {}
    }

    private func drain() {
        queue.sync {}
        queue.sync {}
    }

    private func saveCheckpoint() throws {
        let core = makeCore(launch: previousLaunch, service: "previous-service")
        let store = makeStore(core: core)
        core.context.set(additionalContext: WatchdogTerminationContext.notDetected)
        store.save(snapshot(), context: core.context)
        drain()
        XCTAssertNotNil(dataStore.storage[HeapProfileStore.Constants.key]?.data())
    }

    private func makeCore(launch: Date? = nil, service: String = "current-service") -> PassthroughCoreMock {
        PassthroughCoreMock(context: .mockWith(
            service: service,
            trackingConsent: .granted,
            launchInfo: .mockWith(processLaunchDate: launch ?? capturedAt.addingTimeInterval(10))
        ), dataStore: dataStore)
    }

    private func makeStore(core: PassthroughCoreMock, isEnabled: Bool = true, now: Date? = nil) -> HeapProfileStore {
        HeapProfileStore(
            featureScope: core,
            writer: ProfileWriter(featureScope: core),
            isEnabled: isEnabled,
            queue: queue,
            persistenceQueue: queue,
            dateProvider: RelativeDateProvider(using: now ?? capturedAt)
        )
    }

    private func snapshot(data: Data = Data([1, 2, 3])) -> ProfileSnapshot {
        ProfileSnapshot(
            start: capturedAt.addingTimeInterval(-60),
            end: capturedAt,
            attachment: .init(filename: "heap.pprof", data: data),
            rumEvents: [],
            attributes: [:],
            rumContext: .mockWith(applicationID: "application", sessionID: sessionID, viewID: "captured-view")
        )
    }

    private func receiveTermination(
        on store: HeapProfileStore,
        core: PassthroughCoreMock,
        processLaunchDate: Date? = nil,
        applicationID: String = "application",
        sessionID: UUID? = nil,
        consent: TrackingConsent = .granted
    ) {
        var context = core.context
        context.trackingConsent = consent
        context.set(additionalContext: WatchdogTerminationContext.detected(
            error: .init(id: "termination-error", type: .error, start: 1_800_000_005_000_000_000, duration: 0),
            applicationID: applicationID,
            sessionID: (sessionID ?? self.sessionID).uuidString.lowercased(),
            processLaunchDate: processLaunchDate ?? previousLaunch
        ))
        core.context = context
        _ = store.receive(message: .context(context), from: core)
        drain()
    }
}

private final class CheckpointDataStore: DataStore {
    private let mock: DataStoreMock
    private let defersReads: Bool
    private var completion: (() -> Void)?
    let resume = DispatchSemaphore(value: 0)
    var onFlush: (() -> Void)?
    @ReadWriteLock
    private(set) var writeCount = 0

    init(storage: [String: DataStoreValueResult] = [:], defersReads: Bool = false) {
        mock = DataStoreMock(storage: storage)
        self.defersReads = defersReads
    }

    func setValue(_ value: Data, forKey key: String, version: DataStoreKeyVersion) {
        writeCount += 1
        mock.setValue(value, forKey: key, version: version)
    }

    func value(forKey key: String, callback: @escaping (DataStoreValueResult) -> Void) {
        let value = mock.storage[key] ?? .noValue
        if defersReads {
            completion = { callback(value) }
        } else {
            callback(value)
        }
    }

    func removeValue(forKey key: String) { mock.removeValue(forKey: key) }
    func clearAllData() { mock.clearAllData() }

    func completeRead() {
        completion?()
        completion = nil
    }

    func flush() {
        if let onFlush {
            onFlush()
            resume.wait()
        }
    }
}

#endif
