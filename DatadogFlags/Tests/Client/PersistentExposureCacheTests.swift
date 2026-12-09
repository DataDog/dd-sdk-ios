/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import TestUtilities
import DatadogInternal

@_spi(Internal)
@testable import DatadogFlags

final class PersistentExposureCacheTests: XCTestCase {
    private let storageKey = PersistentExposureCache.Constants.storageKey
    private let storageVersion = PersistentExposureCache.Constants.storageVersion

    // MARK: - Repeat exposures

    func testARepeatIsNotNew() {
        let cache = makeCache()

        XCTAssertTrue(cache.admit(entry("flag")))
        XCTAssertFalse(cache.admit(entry("flag")))
        XCTAssertTrue(cache.admit(entry("other-flag")))
    }

    func testOnlyOneConcurrentCallAdmitsANewExposure() {
        let cache = makeCache()
        let admitted = ReadWriteLock(wrappedValue: 0)

        DispatchQueue.concurrentPerform(iterations: 100) { index in
            if cache.admit(entry("flag")) {
                admitted.mutate { $0 += 1 }
            }
            _ = cache.admit(entry("flag-\(index % 10)"))
        }

        XCTAssertEqual(admitted.wrappedValue, 1)
        XCTAssertEqual((0..<10).filter { cache.admit(entry("flag-\($0)")) }, [])
    }

    func testAnotherAssignmentOrConfigurationIsNew() {
        let cache = makeCache()

        XCTAssertTrue(cache.admit(entry("flag", variant: "a")))
        XCTAssertTrue(cache.admit(entry("flag", variant: "b")))
        XCTAssertFalse(cache.admit(entry("flag", variant: "b")))
        // The browser SDK keeps one value for each key, so going back is new again.
        XCTAssertTrue(cache.admit(entry("flag", variant: "a")))
        XCTAssertTrue(cache.admit(entry("flag", variant: "a", configurationID: "configuration-2")))
    }

    // MARK: - Limit and eviction

    func testEvictsTheLeastRecentlyUsedEntryAtCapacity() {
        let cache = makeCache(capacity: 3)
        XCTAssertTrue(cache.admit(entry("a")))
        XCTAssertTrue(cache.admit(entry("b")))
        XCTAssertTrue(cache.admit(entry("c")))

        // A repeat counts as use, as a `has` check does in the browser SDK. Order: b, c, a.
        XCTAssertFalse(cache.admit(entry("a")))
        // Order: c, a, d. `b` is evicted.
        XCTAssertTrue(cache.admit(entry("d")))

        XCTAssertFalse(cache.admit(entry("a")))
        XCTAssertFalse(cache.admit(entry("c")))
        XCTAssertFalse(cache.admit(entry("d")))
        XCTAssertTrue(cache.admit(entry("b")), "The evicted entry is new again")
        // Adding `b` evicted `a`, the least recently used after the checks above.
        XCTAssertTrue(cache.admit(entry("a")))
    }

    func testAChangedValueCountsAsUse() {
        let cache = makeCache(capacity: 2)
        XCTAssertTrue(cache.admit(entry("a")))
        XCTAssertTrue(cache.admit(entry("b")))
        XCTAssertTrue(cache.admit(entry("a", variant: "other")))

        XCTAssertTrue(cache.admit(entry("c")))

        XCTAssertFalse(cache.admit(entry("a", variant: "other")))
        XCTAssertTrue(cache.admit(entry("b")))
    }

    func testTheLRUIteratesFromTheLeastRecentlyUsedEntry() {
        let (a, b, c, d) = (entry("a"), entry("b"), entry("c"), entry("d"))
        var lru = ExposureLRU(capacity: 3)
        [a, b, c].forEach { lru.set($0.value, forKey: $0.key) }
        XCTAssertEqual(Array(lru), [a, b, c])

        XCTAssertEqual(lru.value(forKey: b.key), b.value)
        XCTAssertEqual(Array(lru), [a, c, b], "A read moves an entry in the middle")
        XCTAssertEqual(lru.value(forKey: a.key), a.value)
        XCTAssertEqual(Array(lru), [c, b, a], "A read moves the oldest entry")
        XCTAssertEqual(lru.value(forKey: a.key), a.value)
        XCTAssertEqual(Array(lru), [c, b, a], "A read of the newest entry changes nothing")

        lru.set(d.value, forKey: d.key)
        XCTAssertEqual(Array(lru), [b, a, d])
        XCTAssertNil(lru.value(forKey: c.key))
        XCTAssertEqual(lru.count, 3)

        XCTAssertEqual(lru.newestKey, d.key)
        lru.removeAll()
        XCTAssertTrue(Array(lru).isEmpty)
        XCTAssertNil(lru.newestKey)
        lru.set(c.value, forKey: c.key)
        XCTAssertEqual(Array(lru), [c])
    }

    func testAnLRUWithoutCapacityKeepsNothing() {
        var lru = ExposureLRU(capacity: 0)

        lru.set(entry("a").value, forKey: entry("a").key)

        XCTAssertEqual(lru.count, 0)
        XCTAssertNil(lru.value(forKey: entry("a").key))
        XCTAssertTrue(Array(lru).isEmpty)
    }

    func testKeepsTheBrowserLimitOf50000Entries() throws {
        XCTAssertEqual(PersistentExposureCache.Constants.capacity, 50_000)
        let dataStore = ExposureCacheDataStoreMock()
        let cache = makeCache(dataStore: dataStore, capacity: PersistentExposureCache.Constants.capacity)
        let entries = (0...50_000).map { entry("flag-\($0)") }

        XCTAssertEqual(entries.filter { cache.admit($0) }.count, 50_001)

        XCTAssertTrue(cache.admit(entries[0]), "The first entry was evicted by the 50,001st")
        XCTAssertFalse(cache.admit(entries[2]))
        XCTAssertFalse(cache.admit(entries[50_000]))
        cache.flush()
        let saved = try XCTUnwrap(dataStore.savedEntries(forKey: storageKey))
        XCTAssertEqual(saved.count, 50_000)
    }

    // MARK: - Restarts

    func testEntriesSurviveARestart() {
        let dataStore = ExposureCacheDataStoreMock()
        let beforeRestart = makeCache(dataStore: dataStore)
        XCTAssertTrue(beforeRestart.admit(entry("a")))
        XCTAssertTrue(beforeRestart.admit(entry("b", variant: "x")))
        beforeRestart.flush()

        let afterRestart = makeCache(dataStore: dataStore)

        XCTAssertFalse(afterRestart.admit(entry("a")))
        XCTAssertFalse(afterRestart.admit(entry("b", variant: "x")))
        XCTAssertTrue(afterRestart.admit(entry("b", variant: "y")))
        XCTAssertTrue(afterRestart.admit(entry("c")))
    }

    func testARestartKeepsTheUseOrder() {
        let dataStore = ExposureCacheDataStoreMock()
        let beforeRestart = makeCache(dataStore: dataStore, capacity: 2)
        XCTAssertTrue(beforeRestart.admit(entry("a")))
        XCTAssertTrue(beforeRestart.admit(entry("b")))
        XCTAssertFalse(beforeRestart.admit(entry("a")))
        beforeRestart.flush()

        let afterRestart = makeCache(dataStore: dataStore, capacity: 2)
        XCTAssertTrue(afterRestart.admit(entry("c")))

        XCTAssertFalse(afterRestart.admit(entry("a")), "`a` was used after `b`, so `b` is evicted")
        XCTAssertTrue(afterRestart.admit(entry("b")))
    }

    func testARestartKeepsTheOrderOfARepeatAfterASave() {
        let dataStore = ExposureCacheDataStoreMock()
        let beforeRestart = makeCache(dataStore: dataStore, capacity: 2)
        XCTAssertTrue(beforeRestart.admit(entry("a")))
        XCTAssertTrue(beforeRestart.admit(entry("b")))
        beforeRestart.flush()
        XCTAssertFalse(beforeRestart.admit(entry("a")))
        beforeRestart.flush()
        XCTAssertEqual(dataStore.writeCount, 2, "The flush saves the new order")

        let afterRestart = makeCache(dataStore: dataStore, capacity: 2)
        XCTAssertTrue(afterRestart.admit(entry("c")))

        XCTAssertFalse(afterRestart.admit(entry("a")), "`a` was used after `b`, so `b` is evicted")
        XCTAssertTrue(afterRestart.admit(entry("b")))
    }

    func testALowerCapacityKeepsTheMostRecentSavedEntries() throws {
        let dataStore = ExposureCacheDataStoreMock()
        let beforeRestart = makeCache(dataStore: dataStore, capacity: 3)
        ["a", "b", "c"].forEach { XCTAssertTrue(beforeRestart.admit(entry($0))) }
        beforeRestart.flush()

        let afterRestart = makeCache(dataStore: dataStore, capacity: 2)
        afterRestart.load()
        afterRestart.flush()

        XCTAssertEqual(try XCTUnwrap(dataStore.savedEntries(forKey: storageKey)).count, 2, "The smaller cache saves again")
        XCTAssertFalse(afterRestart.admit(entry("c")))
        XCTAssertFalse(afterRestart.admit(entry("b")))
        XCTAssertTrue(afterRestart.admit(entry("a")))
    }

    func testSavesOnlyDigests() throws {
        let dataStore = ExposureCacheDataStoreMock()
        let cache = makeCache(dataStore: dataStore)
        let subject = FlagsEvaluationContext(targetingKey: "jane.doe@example.com", attributes: ["street": .string("Main Street")])

        XCTAssertTrue(cache.admit(ExposureCacheEntry(flagKey: "secret-flag", subject: subject, assignment: assignment(), configurationID: "configuration")))
        cache.flush()

        guard case .value(let data, let version)? = dataStore.storage[storageKey] else {
            return XCTFail("The cache was not saved")
        }
        XCTAssertEqual(version, storageVersion)
        XCTAssertEqual(data.count, 16 + 32, "A scope digest and one entry of two digests")
        for text in ["jane.doe", "Main Street", "secret-flag", "allocation", "variant", "configuration"] {
            XCTAssertNil(data.range(of: Data(text.utf8)), "\(text) is saved")
        }
    }

    // MARK: - Scope

    func testEntriesOfAnotherScopeAreNotLoaded() {
        let reference = DatadogContext.mockWith(site: .us1, clientToken: "token", service: "service", env: "prod", source: "ios")
        let otherScopes: [(String, DatadogContext, URL?)] = [
            ("site", .mockWith(site: .eu1, clientToken: "token", service: "service", env: "prod", source: "ios"), nil),
            ("client token", .mockWith(site: .us1, clientToken: "other", service: "service", env: "prod", source: "ios"), nil),
            ("service", .mockWith(site: .us1, clientToken: "token", service: "other", env: "prod", source: "ios"), nil),
            ("env", .mockWith(site: .us1, clientToken: "token", service: "service", env: "staging", source: "ios"), nil),
            ("source", .mockWith(site: .us1, clientToken: "token", service: "service", env: "prod", source: "flutter"), nil),
            ("exposure endpoint", reference, URL(string: "https://exposures.example.com"))
        ]

        for (field, context, exposureEndpoint) in otherScopes {
            let dataStore = ExposureCacheDataStoreMock()
            let beforeRestart = makeCache(dataStore: dataStore, context: reference)
            XCTAssertTrue(beforeRestart.admit(entry("flag")))
            beforeRestart.flush()

            let otherScope = makeCache(dataStore: dataStore, context: context, exposureEndpoint: exposureEndpoint)
            XCTAssertTrue(otherScope.admit(entry("flag")), "A change of \(field) starts another scope")

            let sameScope = makeCache(dataStore: dataStore, context: reference)
            XCTAssertFalse(sameScope.admit(entry("flag")), "The \(field) check keeps the saved entries of the scope")
        }
    }

    func testTheScopeIgnoresTheRUMSessionAndOtherContext() {
        let reference = DatadogContext.mockWith(site: .us1, clientToken: "token", service: "service", env: "prod", source: "ios")
        var other = DatadogContext.mockWith(
            site: .us1,
            clientToken: "token",
            service: "service",
            env: "prod",
            version: "2.0.0",
            source: "ios",
            sdkVersion: "9.9.9",
            serverTimeOffset: 42,
            trackingConsent: .granted
        )
        other.set(additionalContext: RUMCoreContext(applicationID: "app", sessionID: "session", sessionSampler: .mockKeepAll()))

        XCTAssertEqual(
            PersistentExposureCache.scope(of: reference, exposureEndpoint: nil),
            PersistentExposureCache.scope(of: other, exposureEndpoint: nil)
        )
    }

    // MARK: - Loading

    func testWaitsForTheSavedEntriesBeforeDeciding() {
        let dataStore = ExposureCacheDataStoreMock()
        let beforeRestart = makeCache(dataStore: dataStore)
        XCTAssertTrue(beforeRestart.admit(entry("flag")))
        beforeRestart.flush()
        dataStore.readQueue = DispatchQueue(label: "slow-reads")

        let afterRestart = makeCache(dataStore: dataStore, readTimeout: 10)

        XCTAssertFalse(afterRestart.admit(entry("flag")))
    }

    func testStopsWaitingWhenTheReadIsSlow() {
        let dataStore = ExposureCacheDataStoreMock()
        dataStore.defersReads = true
        let cache = makeCache(dataStore: dataStore, readTimeout: 0.01)

        XCTAssertTrue(cache.admit(entry("a")))
        XCTAssertFalse(cache.admit(entry("a")), "Entries recorded before the read stay in memory")
    }

    func testEntriesRecordedDuringTheReadWinOverSavedOnes() throws {
        let dataStore = ExposureCacheDataStoreMock()
        let beforeRestart = makeCache(dataStore: dataStore)
        XCTAssertTrue(beforeRestart.admit(entry("flag", variant: "saved")))
        XCTAssertTrue(beforeRestart.admit(entry("other-flag")))
        beforeRestart.flush()
        dataStore.defersReads = true

        let afterRestart = makeCache(dataStore: dataStore, readTimeout: 0)
        XCTAssertTrue(afterRestart.admit(entry("flag", variant: "recorded")))
        dataStore.completeReads()

        XCTAssertFalse(afterRestart.admit(entry("flag", variant: "recorded")))
        XCTAssertFalse(afterRestart.admit(entry("other-flag")))
        XCTAssertTrue(afterRestart.admit(entry("flag", variant: "saved")))
    }

    func testDoesNotSaveBeforeTheReadFinishes() throws {
        let dataStore = ExposureCacheDataStoreMock()
        dataStore.defersReads = true
        let cache = makeCache(dataStore: dataStore, readTimeout: 0)
        XCTAssertTrue(cache.admit(entry("a")))

        cache.flush()
        XCTAssertEqual(dataStore.writeCount, 0, "A save now would replace entries that are still loading")

        dataStore.completeReads()
        cache.flush()
        XCTAssertEqual(dataStore.writeCount, 1)
        XCTAssertEqual(try XCTUnwrap(dataStore.savedEntries(forKey: storageKey)).count, 1)
    }

    func testLoadCallsItsCompletionAfterTheRead() {
        let dataStore = ExposureCacheDataStoreMock()
        dataStore.defersReads = true
        let cache = makeCache(dataStore: dataStore)
        let loaded = expectation(description: "loaded")
        let loadedAgain = expectation(description: "loaded again")

        cache.load { loaded.fulfill() }
        dataStore.completeReads()
        wait(for: [loaded], timeout: 5)
        cache.load { loadedAgain.fulfill() }
        wait(for: [loadedAgain], timeout: 5)
        XCTAssertEqual(dataStore.readCount, 1)
    }

    func testIgnoresAnUnreadableSave() throws {
        let dataStore = ExposureCacheDataStoreMock()
        dataStore.storage[storageKey] = .value(Data([1, 2, 3]), storageVersion)
        let featureScope = FeatureScopeMock(context: .mockAny(), dataStore: dataStore)
        let cache = PersistentExposureCache(featureScope: featureScope, exposureEndpoint: nil, trackingConsent: .granted, saveDelay: 3_600)

        XCTAssertTrue(cache.admit(entry("a")))
        XCTAssertEqual(featureScope.telemetryMock.messages.compactMap { $0.asError?.message }, ["Failed to decode the Flags exposure cache"])
        cache.flush()
        XCTAssertEqual(try XCTUnwrap(dataStore.savedEntries(forKey: storageKey)).count, 1)
    }

    func testIgnoresOtherVersionsAndReadErrors() {
        for result: DataStoreValueResult in [
            .value(PersistentExposureCache.encode(scope: scope(), entries: [entry("a")]), storageVersion + 1),
            .error(ProgrammerError(description: "read failed"))
        ] {
            let dataStore = ExposureCacheDataStoreMock()
            dataStore.storage[storageKey] = result
            let featureScope = FeatureScopeMock(context: .mockAny(), dataStore: dataStore)
            let cache = PersistentExposureCache(featureScope: featureScope, exposureEndpoint: nil, saveDelay: 3_600)

            XCTAssertTrue(cache.admit(entry("a")))
            XCTAssertTrue(featureScope.telemetryMock.messages.isEmpty)
        }
    }

    // MARK: - Saving

    func testSavesAfterTheDelay() {
        let dataStore = ExposureCacheDataStoreMock()
        let saved = expectation(description: "saved")
        dataStore.onWrite = { saved.fulfill() }
        let cache = makeCache(dataStore: dataStore, saveDelay: 0.01)

        XCTAssertTrue(cache.admit(entry("a")))

        wait(for: [saved], timeout: 5)
        XCTAssertEqual(dataStore.savedEntries(forKey: storageKey)?.count, 1)
    }

    func testCombinesNewEntriesInOneSave() {
        let dataStore = ExposureCacheDataStoreMock()
        let cache = makeCache(dataStore: dataStore)

        (0..<10).forEach { XCTAssertTrue(cache.admit(entry("flag-\($0)"))) }
        XCTAssertFalse(cache.admit(entry("flag-0")))
        cache.flush()
        cache.flush()

        XCTAssertEqual(dataStore.writeCount, 1)
        XCTAssertEqual(dataStore.savedEntries(forKey: storageKey)?.count, 10)
    }

    func testARepeatOfTheNewestEntryDoesNotSave() {
        let dataStore = ExposureCacheDataStoreMock()
        let cache = makeCache(dataStore: dataStore)
        XCTAssertTrue(cache.admit(entry("a")))
        XCTAssertTrue(cache.admit(entry("b")))
        cache.flush()

        XCTAssertFalse(cache.admit(entry("b")))
        cache.flush()

        XCTAssertEqual(dataStore.writeCount, 1, "The order did not change")
    }

    // MARK: - Tracking consent

    func testSavesOnlyUnderGrantedConsent() {
        let dataStore = ExposureCacheDataStoreMock()
        let cache = makeCache(dataStore: dataStore, trackingConsent: .pending)
        XCTAssertTrue(cache.admit(entry("a")))
        cache.flush()
        XCTAssertEqual(dataStore.writeCount, 0, "The core can still delete the events of pending consent")

        cache.update(trackingConsent: .granted)
        XCTAssertTrue(cache.admit(entry("b")))
        cache.update(trackingConsent: .pending)
        cache.flush()
        XCTAssertEqual(dataStore.writeCount, 0, "A save waits for granted consent")

        cache.update(trackingConsent: .granted)
        cache.flush()
        XCTAssertEqual(dataStore.savedEntries(forKey: storageKey), [entry("a"), entry("b")])
    }

    func testLeavingDenialDropsTheEntries() {
        for nextConsent in [TrackingConsent.granted, .pending] {
            let cache = makeCache()
            XCTAssertTrue(cache.admit(entry("a")))

            cache.update(trackingConsent: .notGranted)
            XCTAssertFalse(cache.admit(entry("a")), "It keeps deduplicating under denial")
            XCTAssertTrue(cache.admit(entry("b")))
            cache.update(trackingConsent: nextConsent)

            XCTAssertTrue(cache.admit(entry("a")))
            XCTAssertTrue(cache.admit(entry("b")), "The core dropped its exposure")
            XCTAssertFalse(cache.admit(entry("b")))
        }
    }

    func testARestartForgetsTheExposuresOfADenial() {
        let dataStore = ExposureCacheDataStoreMock()
        let beforeRestart = makeCache(dataStore: dataStore)
        XCTAssertTrue(beforeRestart.admit(entry("a")))
        beforeRestart.flush()
        beforeRestart.update(trackingConsent: .notGranted)
        XCTAssertTrue(beforeRestart.admit(entry("b")))
        beforeRestart.flush()

        let afterRestart = makeCache(dataStore: dataStore)

        XCTAssertFalse(afterRestart.admit(entry("a")), "Its exposure was sent before the denial")
        XCTAssertTrue(afterRestart.admit(entry("b")), "The core dropped its exposure")
    }

    // MARK: - Clearing

    func testAClearForgetsTheEntries() {
        let dataStore = ExposureCacheDataStoreMock()
        let cache = makeCache(dataStore: dataStore)
        XCTAssertTrue(cache.admit(entry("saved")))
        cache.flush()
        XCTAssertTrue(cache.admit(entry("unsaved")))

        cache.clearAllData()
        dataStore.clearAllData()
        XCTAssertTrue(cache.admit(entry("after-clear")))
        cache.flush()

        XCTAssertEqual(dataStore.savedEntries(forKey: storageKey), [entry("after-clear")])
        XCTAssertTrue(cache.admit(entry("saved")))
        XCTAssertTrue(cache.admit(entry("unsaved")))
    }

    func testAClearWaitsForASaveInProgress() {
        let dataStore = ExposureCacheDataStoreMock()
        let cache = makeCache(dataStore: dataStore)
        XCTAssertTrue(cache.admit(entry("a")))
        let writeStarted = DispatchSemaphore(value: 0)
        let finishWrite = DispatchSemaphore(value: 0)
        dataStore.beforeWrite = {
            writeStarted.signal()
            finishWrite.wait()
        }
        let flushed = expectation(description: "flushed")
        DispatchQueue.global().async {
            cache.flush()
            flushed.fulfill()
        }
        writeStarted.wait()
        // The write finishes after the clear starts.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { finishWrite.signal() }

        cache.clearAllData()
        dataStore.clearAllData()

        wait(for: [flushed], timeout: 5)
        XCTAssertNil(dataStore.storage[storageKey], "The save wrote after the data store was cleared")
    }

    func testAClearDropsTheSavedEntriesOfAReadInProgress() {
        let dataStore = ExposureCacheDataStoreMock()
        let beforeRestart = makeCache(dataStore: dataStore)
        XCTAssertTrue(beforeRestart.admit(entry("saved")))
        beforeRestart.flush()
        dataStore.defersReads = true
        let cache = makeCache(dataStore: dataStore, readTimeout: 0)
        let loaded = expectation(description: "loaded")
        cache.load { loaded.fulfill() }
        XCTAssertTrue(cache.admit(entry("before-clear")))

        cache.clearAllData()
        XCTAssertTrue(cache.admit(entry("after-clear")))
        // The read ran before the data store was cleared, so it returns the entries saved before the clear.
        dataStore.completeReads()

        wait(for: [loaded], timeout: 5)
        cache.flush()
        XCTAssertEqual(dataStore.savedEntries(forKey: storageKey), [entry("after-clear")])
        XCTAssertFalse(cache.admit(entry("after-clear")))
        XCTAssertTrue(cache.admit(entry("saved")))
        XCTAssertTrue(cache.admit(entry("before-clear")))
    }

    func testFormatRoundTrip() throws {
        let entries = [entry("a"), entry("b", variant: "x"), entry("c", configurationID: nil)]
        let data = PersistentExposureCache.encode(scope: scope(), entries: entries)

        let decoded = try XCTUnwrap(PersistentExposureCache.decode(data))

        XCTAssertEqual(decoded.scope, scope())
        XCTAssertEqual(decoded.entries, entries)
        XCTAssertNil(PersistentExposureCache.decode(Data()))
        XCTAssertNil(PersistentExposureCache.decode(data.dropLast()))
        XCTAssertNotNil(PersistentExposureCache.decode(data.dropFirst(32)), "A slice keeps its own indices")
    }

    // MARK: - Helpers

    private func makeCache(
        dataStore: DataStore = ExposureCacheDataStoreMock(),
        context: DatadogContext = .mockAny(),
        exposureEndpoint: URL? = nil,
        trackingConsent: TrackingConsent = .granted,
        capacity: Int = 50_000,
        saveDelay: TimeInterval = 3_600,
        readTimeout: TimeInterval = 1
    ) -> PersistentExposureCache {
        PersistentExposureCache(
            featureScope: FeatureScopeMock(context: context, dataStore: dataStore),
            exposureEndpoint: exposureEndpoint,
            trackingConsent: trackingConsent,
            capacity: capacity,
            saveDelay: saveDelay,
            readTimeout: readTimeout
        )
    }

    private func scope() -> ExposureDigest {
        PersistentExposureCache.scope(of: .mockAny(), exposureEndpoint: nil)
    }

    private func assignment(variant: String = "variant") -> FlagAssignment {
        FlagAssignment(allocationKey: "allocation", variationKey: variant, variation: .boolean(true), reason: "TARGETING_MATCH", doLog: true)
    }

    private func entry(_ flagKey: String, variant: String = "variant", configurationID: String? = "configuration-1") -> ExposureCacheEntry {
        ExposureCacheEntry(
            flagKey: flagKey,
            subject: FlagsEvaluationContext(targetingKey: "user", attributes: ["plan": .string("pro")]),
            assignment: assignment(variant: variant),
            configurationID: configurationID
        )
    }
}

/// A data store that counts writes and can delay reads.
final class ExposureCacheDataStoreMock: DataStore {
    @ReadWriteLock
    var storage: [String: DataStoreValueResult] = [:]
    @ReadWriteLock
    private(set) var writeCount = 0
    @ReadWriteLock
    private(set) var readCount = 0
    /// Keeps read callbacks until `completeReads()`.
    @ReadWriteLock
    var defersReads = false
    /// Calls read callbacks on this queue.
    @ReadWriteLock
    var readQueue: DispatchQueue?
    @ReadWriteLock
    var onWrite: (() -> Void)?
    /// Runs before a write is stored.
    @ReadWriteLock
    var beforeWrite: (() -> Void)?
    @ReadWriteLock
    private var pendingReads: [(key: String, callback: (DataStoreValueResult) -> Void)] = []

    func setValue(_ value: Data, forKey key: String, version: DataStoreKeyVersion) {
        beforeWrite?()
        storage[key] = .value(value, version)
        writeCount += 1
        onWrite?()
    }

    func value(forKey key: String, callback: @escaping (DataStoreValueResult) -> Void) {
        readCount += 1
        guard !defersReads else {
            pendingReads.append((key, callback))
            return
        }
        let result = storage[key] ?? .noValue
        if let readQueue {
            readQueue.asyncAfter(deadline: .now() + 0.05) { callback(result) }
        } else {
            callback(result)
        }
    }

    func completeReads() {
        let reads = pendingReads
        pendingReads = []
        reads.forEach { $0.callback(storage[$0.key] ?? .noValue) }
    }

    func removeValue(forKey key: String) {
        storage[key] = nil
    }

    func clearAllData() {
        storage.removeAll()
    }

    func flush() {}

    func savedEntries(forKey key: String) -> [ExposureCacheEntry]? {
        guard case .value(let data, _)? = storage[key] else {
            return nil
        }
        return PersistentExposureCache.decode(data)?.entries
    }
}
