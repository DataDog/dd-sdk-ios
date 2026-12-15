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

final class FlagsRepositoryTests: XCTestCase {
    private let featureScope = FeatureScopeMock()

    func testResetClearsInvalidContext() {
        for mode in [FlagsClient.ExperimentationOptOutMode.immediate, .futureExperimentsOnly] {
            let repository = FlagsRepository(
                clientName: UUID().uuidString,
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, _ in },
                dateProvider: DateProviderMock(),
                featureScope: FeatureScopeMock(),
                flagSelection: nil,
                initializationTimeout: nil,
                experimentationOptOutMode: mode
            )
            defer { repository.flush() }
            let invalid = expectation(description: "invalid \(mode)")
            repository.setEvaluationContext(.init(
                targetingKey: "subject",
                attributes: ["dd_experimentation_opt_out_at": .bool(true)]
            )) { result in
                guard case .failure(.invalidContext) = result else {
                    return XCTFail("Expected invalid context")
                }
                invalid.fulfill()
            }
            wait(for: [invalid], timeout: 1)
            XCTAssertEqual(repository.evaluationSnapshot(for: "flag").error, .invalidContext)
            repository.reset()
            XCTAssertEqual(repository.state.currentState, .notReady, "Mode: \(mode)")
            XCTAssertNil(repository.evaluationSnapshot(for: "flag").error, "Mode: \(mode)")
        }
    }

    func testInvalidFirstContextPreservesDelayedCacheForLaterValidContext() throws {
        for mode in [FlagsClient.ExperimentationOptOutMode.immediate, .futureExperimentsOnly] {
            for readBeforeValidContext in [false, true] {
                let context = FlagsEvaluationContext(targetingKey: "subject")
                let cached = FlagsData(flags: ["flag": .mockAnyBoolean()], context: context, date: .mockAny())
                let store = DelayedReadDataStore(storage: [
                    "client": .value(try JSONEncoder().encode(cached), dataStoreDefaultKeyVersion)
                ])
                var scheduledTimeouts = 0
                let repository = FlagsRepository(
                    clientName: "client",
                    flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, complete in
                        complete(.failure(.networkError(URLError(.notConnectedToInternet))))
                    },
                    dateProvider: DateProviderMock(),
                    featureScope: FeatureScopeMock(dataStore: store),
                    flagSelection: nil,
                    scheduleInitializationTimeout: { _, _ in
                        scheduledTimeouts += 1
                        return {}
                    },
                    experimentationOptOutMode: mode
                )
                defer { store.resumeRead(); store.flush(); repository.flush() }
                wait(for: [store.readStarted], timeout: 1)
                let invalidCompleted = expectation(description: "invalid context")
                repository.setEvaluationContext(.init(targetingKey: "subject", attributes: [
                    "dd_experimentation_opt_out_at": .bool(true)
                ])) { result in
                    if case .failure(.invalidContext) = result {} else { XCTFail("Expected invalid context") }
                    invalidCompleted.fulfill()
                }
                wait(for: [invalidCompleted], timeout: 1)
                XCTAssertEqual(repository.state.currentState, .error)
                if readBeforeValidContext { store.resumeRead(); store.flush() }
                let validCompleted = expectation(description: "valid context with offline cache")
                repository.setEvaluationContext(context) { result in
                    if case .failure(.networkError) = result {} else { XCTFail("Expected network error") }
                    validCompleted.fulfill()
                }
                if !readBeforeValidContext { store.resumeRead(); store.flush() }
                wait(for: [validCompleted], timeout: 1)
                XCTAssertEqual(scheduledTimeouts, 0)
                XCTAssertEqual(repository.state.currentState, .stale)
                XCTAssertEqual(repository.flagAssignment(for: "flag")?.reason, "CACHED")
                XCTAssertNil(repository.evaluationSnapshot(for: "flag").error)
            }
        }
    }

    func testValidContextAfterInvalidContextRecovers() {
        for mode in [FlagsClient.ExperimentationOptOutMode.immediate, .futureExperimentsOnly] {
            let repository = makeRepository(
                dataStore: featureScope.dataStore,
                fetcher: FlagAssignmentsFetcherMock { _, complete in
                    complete(.success(.init(flags: ["flag": .mockAnyBoolean()])))
                },
                initializationTimeout: nil,
                experimentationOptOutMode: mode
            )
            featureScope.dataStore.flush()
            let invalidCompleted = expectation(description: "invalid context")
            repository.setEvaluationContext(.init(
                targetingKey: "subject",
                attributes: ["dd_experimentation_opt_out_at": .bool(true)]
            )) { result in
                if case .failure(.invalidContext) = result {} else { XCTFail("Expected invalid context") }
                invalidCompleted.fulfill()
            }
            wait(for: [invalidCompleted], timeout: 1)
            XCTAssertEqual(repository.state.currentState, .error, "Mode: \(mode)")
            var result: Result<Void, FlagsError>?
            repository.setEvaluationContext(.init(targetingKey: "subject")) { result = $0 }
            guard case .success? = result else {
                return XCTFail("Expected success, got \(String(describing: result)). Mode: \(mode)")
            }
            XCTAssertNil(repository.evaluationSnapshot(for: "flag").error, "Mode: \(mode)")
            XCTAssertEqual(repository.state.currentState, .ready, "Mode: \(mode)")
            XCTAssertNotNil(repository.flagAssignment(for: "flag"), "Mode: \(mode)")
            repository.flush()
        }
    }

    func testInvalidFirstContextConsumesInitializationTimeout() {
        for mode in [FlagsClient.ExperimentationOptOutMode.immediate, .futureExperimentsOnly] {
            var scheduledTimeouts = 0
            let repository = FlagsRepository(
                clientName: "invalid-first-\(mode)",
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, complete in complete(.success(.init(flags: [:]))) },
                dateProvider: DateProviderMock(),
                featureScope: featureScope,
                flagSelection: nil,
                scheduleInitializationTimeout: { _, _ in
                    scheduledTimeouts += 1
                    return {}
                },
                experimentationOptOutMode: mode
            )
            featureScope.dataStore.flush()
            let invalidCompleted = expectation(description: "invalid context")
            repository.setEvaluationContext(.init(
                targetingKey: "subject",
                attributes: ["dd_experimentation_opt_out_at": .bool(true)]
            )) { result in
                if case .failure(.invalidContext) = result {} else { XCTFail("Expected invalid context") }
                invalidCompleted.fulfill()
            }
            wait(for: [invalidCompleted], timeout: 1)
            let validCompleted = expectation(description: "later valid context")
            repository.setEvaluationContext(.init(targetingKey: "subject")) { _ in validCompleted.fulfill() }
            wait(for: [validCompleted], timeout: 1)
            XCTAssertEqual(scheduledTimeouts, 0, "Later calls have no timer. Mode: \(mode)")
        }
    }

    func testEnabledOptOutWithholdsPreviousSubjectWithoutAttributeWhileRefreshIsPending() {
        for mode in [FlagsClient.ExperimentationOptOutMode.disabled, .immediate, .futureExperimentsOnly] {
            let scope = FeatureScopeMock()
            var responses: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
            let fetcher = FlagAssignmentsFetcherMock { _, complete in responses.append(complete) }
            let repository = FlagsRepository(
                clientName: UUID().uuidString,
                flagAssignmentsFetcher: fetcher,
                dateProvider: DateProviderMock(),
                featureScope: scope,
                flagSelection: nil,
                initializationTimeout: nil,
                experimentationOptOutMode: mode
            )
            scope.dataStore.flush()
            repository.setEvaluationContext(.init(targetingKey: "subject-A")) { _ in }
            responses[0](.success(.init(flags: ["flag": .mockAnyBoolean()])))
            XCTAssertNotNil(repository.flagAssignment(for: "flag"))

            repository.setEvaluationContext(.init(targetingKey: "subject-B")) { _ in }
            XCTAssertEqual(fetcher.experimentationOptOutPolicies.map { $0 != nil }, [false, false])
            let pending = repository.evaluationSnapshot(for: "flag")
            XCTAssertEqual(pending.assignment == nil, mode != .disabled)
            XCTAssertEqual(pending.requestedContext?.targetingKey, mode == .disabled ? nil : "subject-B")
            responses[1](.success(.init(flags: ["flag": .mockAnyBoolean()])))
            XCTAssertEqual(repository.context?.targetingKey, "subject-B")
            XCTAssertNotNil(repository.flagAssignment(for: "flag"))
            repository.flush()
        }
    }

    func testImmediatePendingLoggedTelemetryUsesRequestedContext() {
        assertRequestedContextTelemetry(mode: .immediate, suppress: false, outcome: "pending")
    }

    func testImmediatePendingSuppressedTelemetryUsesRequestedContext() {
        assertRequestedContextTelemetry(mode: .immediate, suppress: true, outcome: "pending")
    }

    func testFutureExperimentsOnlyPendingLoggedTelemetryUsesRequestedContext() {
        assertRequestedContextTelemetry(mode: .futureExperimentsOnly, suppress: false, outcome: "pending")
    }

    func testFutureExperimentsOnlyPendingSuppressedTelemetryUsesRequestedContext() {
        assertRequestedContextTelemetry(mode: .futureExperimentsOnly, suppress: true, outcome: "pending")
    }

    func testImmediateFailedLoggedTelemetryUsesRequestedContext() {
        assertRequestedContextTelemetry(mode: .immediate, suppress: false, outcome: "failed")
    }

    func testImmediateFailedSuppressedTelemetryUsesRequestedContext() {
        assertRequestedContextTelemetry(mode: .immediate, suppress: true, outcome: "failed")
    }

    func testFutureExperimentsOnlyFailedLoggedTelemetryUsesRequestedContext() {
        assertRequestedContextTelemetry(mode: .futureExperimentsOnly, suppress: false, outcome: "failed")
    }

    func testFutureExperimentsOnlyFailedSuppressedTelemetryUsesRequestedContext() {
        assertRequestedContextTelemetry(mode: .futureExperimentsOnly, suppress: true, outcome: "failed")
    }

    func testImmediateInvalidLoggedTelemetryUsesRequestedContext() {
        assertRequestedContextTelemetry(mode: .immediate, suppress: false, outcome: "invalid")
    }

    func testImmediateInvalidSuppressedTelemetryUsesRequestedContext() {
        assertRequestedContextTelemetry(mode: .immediate, suppress: true, outcome: "invalid")
    }

    func testFutureExperimentsOnlyInvalidLoggedTelemetryUsesRequestedContext() {
        assertRequestedContextTelemetry(mode: .futureExperimentsOnly, suppress: false, outcome: "invalid")
    }

    func testFutureExperimentsOnlyInvalidSuppressedTelemetryUsesRequestedContext() {
        assertRequestedContextTelemetry(mode: .futureExperimentsOnly, suppress: true, outcome: "invalid")
    }

    private func assertRequestedContextTelemetry(mode: FlagsClient.ExperimentationOptOutMode, suppress: Bool, outcome: String) {
        let scope = FeatureScopeMock()
        var responses: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
        let repository = FlagsRepository(
            clientName: UUID().uuidString,
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, complete in responses.append(complete) },
            dateProvider: DateProviderMock(),
            featureScope: scope,
            flagSelection: nil,
            initializationTimeout: nil,
            experimentationOptOutMode: mode
        )
        defer { repository.flush() }
        scope.dataStore.flush()
        let evaluations = EvaluationLoggerMock()
        let exposures = ExposureLoggerMock()
        let rum = RUMFlagEvaluationReporterMock()
        let client = FlagsClient(
            repository: repository,
            exposureLogger: exposures,
            evaluationLogger: evaluations,
            rumFlagEvaluationReporter: rum,
            configuration: .init(enableEvaluationTelemetryOptOutParameter: true, experimentationOptOutMode: mode)
        )
        let context = FlagsEvaluationContext(targetingKey: "requested-subject", attributes: [
            "dd_experimentation_opt_out_at": outcome == "invalid" ? .bool(true) : .string("2026-10-21T12:00:00Z"),
            "dd_evaluation_telemetry_opt_out": .bool(suppress)
        ])
        client.setEvaluationContext(context) { _ in }
        if outcome == "failed" { responses[0](.failure(.invalidResponse)) }
        let details = client.getDetails(key: "flag", defaultValue: false)
        XCTAssertFalse(details.value)
        XCTAssertEqual(details.error, outcome == "invalid" ? .invalidContext : .providerNotReady)
        XCTAssertEqual(evaluations.logEvaluationCalls.count, suppress ? 0 : 1)
        if !suppress {
            XCTAssertEqual(evaluations.logEvaluationCalls.first?.context, context)
            XCTAssertEqual(evaluations.logEvaluationCalls.first?.error, outcome == "invalid" ? "INVALID_CONTEXT" : "PROVIDER_NOT_READY")
        }
        XCTAssertTrue(exposures.logExposureCalls.isEmpty)
        XCTAssertTrue(rum.sendFlagEvaluationCalls.isEmpty)
        XCTAssertEqual(responses.count, outcome == "invalid" ? 0 : 1)
    }

    func testInvalidContextCompletionCanAcquireCallerLock() {
        for mode in [FlagsClient.ExperimentationOptOutMode.immediate, .futureExperimentsOnly] {
            let scope = FeatureScopeMock()
            let repository = FlagsRepository(
                clientName: UUID().uuidString,
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, _ in },
                dateProvider: DateProviderMock(),
                featureScope: scope,
                flagSelection: nil,
                initializationTimeout: nil,
                experimentationOptOutMode: mode
            )
            scope.dataStore.flush()
            let callerLock = NSLock()
            let completed = expectation(description: "caller lock remains usable")
            callerLock.lock()
            repository.setEvaluationContext(.init(targetingKey: "subject", attributes: [
                "dd_experimentation_opt_out_at": .string("not-a-time")
            ])) { result in
                let acquired = callerLock.lock(before: Date().addingTimeInterval(1))
                if acquired { callerLock.unlock() }
                XCTAssertTrue(acquired, "Inline completion cannot acquire the caller-held lock")
                guard case .failure(.invalidContext) = result else {
                    completed.fulfill()
                    return XCTFail("Expected invalid context")
                }
                completed.fulfill()
            }
            callerLock.unlock()
            wait(for: [completed], timeout: 2)
            repository.flush()
        }
    }

    func testInvalidContextKeepsLastGoodSnapshotForOfflineRestart() throws {
        for mode in [FlagsClient.ExperimentationOptOutMode.immediate, .futureExperimentsOnly] {
            let scope = FeatureScopeMock()
            let context = FlagsEvaluationContext(targetingKey: "subject")
            let repository = FlagsRepository(
                clientName: "retained",
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, complete in
                    complete(.success(.init(flags: ["flag": .mockAnyBoolean()])))
                },
                dateProvider: DateProviderMock(),
                featureScope: scope,
                flagSelection: nil,
                experimentationOptOutMode: mode
            )
            repository.setEvaluationContext(context) { _ in }
            repository.flush()
            scope.dataStore.flush()
            let persisted = try XCTUnwrap(scope.dataStoreMock.value(forKey: "retained")?.data())
            let invalidCompleted = expectation(description: "invalid context")
            repository.setEvaluationContext(.init(targetingKey: "subject", attributes: ["dd_experimentation_opt_out_at": .null])) { result in
                defer { invalidCompleted.fulfill() }
                guard case .failure(.invalidContext) = result else {
                    return XCTFail("Expected invalid context")
                }
            }
            wait(for: [invalidCompleted], timeout: 1)
            XCTAssertNil(repository.evaluationSnapshot(for: "flag").assignment)
            repository.flush()
            scope.dataStore.flush()
            XCTAssertEqual(scope.dataStoreMock.value(forKey: "retained")?.data(), persisted)

            let restored = FlagsRepository(
                clientName: "retained",
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, complete in
                    complete(.failure(.networkError(URLError(.notConnectedToInternet))))
                },
                dateProvider: DateProviderMock(),
                featureScope: scope,
                flagSelection: nil,
                experimentationOptOutMode: mode
            )
            let finished = expectation(description: "offline restoration")
            restored.setEvaluationContext(context) { _ in finished.fulfill() }
            wait(for: [finished], timeout: 2)
            XCTAssertEqual(restored.state.currentState, .stale)
            XCTAssertEqual(restored.flagAssignment(for: "flag")?.reason, "CACHED")
        }
    }

    func testInterleavedContextUpdatesKeepAssignmentAndTelemetryIdentityTogether() throws {
        for mode in [FlagsClient.ExperimentationOptOutMode.disabled, .immediate, .futureExperimentsOnly] {
            var requests: [(FlagsEvaluationContext, (Result<FlagAssignmentsResponse, FlagsError>) -> Void)] = []
            let repository = FlagsRepository(
                clientName: UUID().uuidString,
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock { context, complete in requests.append((context, complete)) },
                dateProvider: DateProviderMock(),
                featureScope: FeatureScopeMock(),
                flagSelection: nil,
                initializationTimeout: nil,
                experimentationOptOutMode: mode
            )
            defer { repository.flush() }
            let evaluations = EvaluationLoggerMock()
            let client = FlagsClient(repository: repository, exposureLogger: ExposureLoggerMock(), evaluationLogger: evaluations, rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock())
            func deliver(_ index: Int) {
                let subject = requests[index].0.targetingKey
                requests[index].1(.success(.init(flags: [
                    "flag": .init(allocationKey: subject, variationKey: subject, variation: .string(subject), reason: "TARGETING_MATCH", doLog: false)
                ])))
            }
            repository.setEvaluationContext(.init(targetingKey: "A")) { _ in }
            deliver(0)
            XCTAssertEqual(client.getDetails(key: "flag", defaultValue: "default").value, "A")
            repository.setEvaluationContext(.init(targetingKey: "B")) { _ in }
            _ = client.getDetails(key: "flag", defaultValue: "default")
            repository.setEvaluationContext(.init(targetingKey: "C")) { _ in }
            deliver(2)
            deliver(1)
            XCTAssertEqual(client.getDetails(key: "flag", defaultValue: "default").value, "C")
            let successful = evaluations.logEvaluationCalls.filter { $0.error == nil }
            XCTAssertGreaterThanOrEqual(successful.count, 2, "Mode: \(mode)")
            for evaluation in successful {
                XCTAssertEqual(evaluation.context.targetingKey, evaluation.assignment.variationKey, "Mode: \(mode)")
            }
        }
    }

    func testLegacySnapshotHasNoOptOutPolicyAndUnreleasedBooleanIsIgnored() throws {
        let flags: [String: FlagAssignment] = ["flag": .mockAnyBoolean()]
        let data = FlagsData(flags: flags, context: .init(targetingKey: "subject"), date: .mockAny())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(data)) as? [String: Any])
        object.removeValue(forKey: "experimentationOptOutPolicy")
        for legacyBoolean: Bool? in [nil, true] {
            object["experimentationOptOut"] = legacyBoolean
            let bytes = try JSONSerialization.data(withJSONObject: object)
            let decoded = try JSONDecoder().decode(FlagsData.self, from: bytes)
            XCTAssertNil(decoded.experimentationOptOutPolicy)
            XCTAssertEqual(decoded.flags, flags)
            for mode in [FlagsClient.ExperimentationOptOutMode.disabled, .immediate, .futureExperimentsOnly] {
                let scope = FeatureScopeMock()
                scope.dataStoreMock.setValue(bytes, forKey: "legacy")
                let repository = FlagsRepository(
                    clientName: "legacy",
                    flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, complete in complete(.failure(.invalidResponse)) },
                    dateProvider: DateProviderMock(),
                    featureScope: scope,
                    flagSelection: nil,
                    experimentationOptOutMode: mode
                )
                let completed = expectation(description: "legacy cache")
                repository.setEvaluationContext(data.context) { _ in completed.fulfill() }
                wait(for: [completed], timeout: 2)
                XCTAssertEqual(repository.state.currentState, .stale)
                XCTAssertEqual(repository.flagAssignment(for: "flag")?.reason, "CACHED")
                if mode != .disabled {
                    let context = FlagsEvaluationContext(targetingKey: "subject", attributes: ["dd_experimentation_opt_out_at": .string("2026-10-21T12:00:00Z")])
                    repository.setEvaluationContext(context) { _ in }
                    XCTAssertNil(repository.flagAssignment(for: "flag"))
                }
            }
        }
    }

    func testNumericVariationsCachedByEarlierVersionsReadWithoutLoss() throws {
        // SDK 3.21.0 and earlier write whole "number" values to the cache as "integer" and decimal values as "float".
        // Every version writes a stored `.double` as "float", and the cache restores it as `.double`: above
        // 2^53 - 1, its `Int` read stays rejected after a restore.
        let cases: [(variationType: String, variationValue: Any, integer: Int?, double: Double)] = [
            ("integer", 5, 5, 5.0),
            ("float", 5.0, 5, 5.0),
            ("float", 1.2, nil, 1.2),
            ("float", 9_007_199_254_740_994.0, nil, 9_007_199_254_740_994.0)
        ]
        for (index, entry) in cases.enumerated() {
            // Given
            let label = "\(entry.variationType) \(entry.variationValue)"
            let clientName = "legacy-\(index)"
            let data = FlagsData(flags: ["flag": .mockAnyBoolean()], context: .init(targetingKey: "subject"), date: .mockAny())
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(data)) as? [String: Any])
            var flags = try XCTUnwrap(object["flags"] as? [String: Any])
            var flag = try XCTUnwrap(flags["flag"] as? [String: Any])
            flag["variationType"] = entry.variationType
            flag["variationValue"] = entry.variationValue
            flags["flag"] = flag
            object["flags"] = flags
            let scope = FeatureScopeMock()
            scope.dataStoreMock.setValue(try JSONSerialization.data(withJSONObject: object), forKey: clientName)
            let repository = FlagsRepository(
                clientName: clientName,
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, complete in complete(.failure(.invalidResponse)) },
                dateProvider: DateProviderMock(),
                featureScope: scope,
                flagSelection: nil
            )
            let completed = expectation(description: "cache restored \(label)")
            repository.setEvaluationContext(data.context) { _ in completed.fulfill() }
            wait(for: [completed], timeout: 2)
            let client = FlagsClient(
                repository: repository,
                exposureLogger: ExposureLoggerMock(),
                evaluationLogger: EvaluationLoggerMock(),
                rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
            )

            // When
            let doubleDetails = client.getDoubleDetails(key: "flag", defaultValue: -1)
            let integerDetails = client.getIntegerDetails(key: "flag", defaultValue: -1)

            // Then
            XCTAssertEqual(doubleDetails.value, entry.double, label)
            XCTAssertNil(doubleDetails.error, label)
            XCTAssertEqual(doubleDetails.reason, "CACHED", label)
            if let integer = entry.integer {
                XCTAssertEqual(integerDetails.value, integer, label)
                XCTAssertNil(integerDetails.error, label)
            } else {
                XCTAssertEqual(integerDetails.value, -1, label)
                XCTAssertEqual(integerDetails.error, .typeMismatch, label)
            }
        }
    }

    func testEnabledPendingSubjectDoesNotInheritPreviousSubjectsTelemetryOptOut() {
        for mode in [FlagsClient.ExperimentationOptOutMode.immediate, .futureExperimentsOnly] {
            var responses: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
            let scope = FeatureScopeMock()
            let repository = FlagsRepository(
                clientName: UUID().uuidString,
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, complete in responses.append(complete) },
                dateProvider: DateProviderMock(),
                featureScope: scope,
                flagSelection: nil,
                initializationTimeout: nil,
                experimentationOptOutMode: mode
            )
            scope.dataStore.flush()
            repository.setEvaluationContext(.init(targetingKey: "old", attributes: ["dd_evaluation_telemetry_opt_out": .bool(true)])) { _ in }
            responses[0](.success(.init(flags: ["flag": .mockAnyBoolean()])))
            repository.setEvaluationContext(.init(targetingKey: "new")) { _ in }
            let snapshot = repository.evaluationSnapshot(for: "flag")
            XCTAssertNil(snapshot.assignment)
            XCTAssertEqual(snapshot.requestedContext?.targetingKey, "new")
            XCTAssertFalse(snapshot.telemetryOptedOut)
            repository.flush()
        }
    }

    func testImmediateOptOutContextValidationAndForwarding() throws {
        let values: [(AnyValue?, Bool?, String)] = [
            (nil, false, "absent"),
            (.string("2026-10-21T12:00:00Z"), true, "UTC"),
            (.string("2026-10-21T12:00:00.123456789+02:00"), true, "fraction and offset"),
            (.string("2026-10-21T12:00:00.123456789123Z"), true, "precision beyond nanoseconds"),
            (.string("2099-01-01T00:00:00Z"), true, "future applies immediately"),
            (.string(""), nil, "empty"),
            (.string("not-a-date"), nil, "malformed"),
            (.string("2026-10-21"), nil, "missing time"),
            (.string("2026-02-30T12:00:00Z"), nil, "impossible date"),
            (.string("2026-10-21T24:00:00Z"), nil, "impossible hour"),
            (.string("2026-10-21T12:00:00+24:00"), nil, "invalid offset hour"),
            (.string("2026-10-21T12:00:00+00:60"), nil, "invalid offset minute"),
            (.string("2026-10-21T12:00:00Z\n"), nil, "trailing newline"),
            (.bool(true), nil, "boolean"),
            (.int(1), nil, "integer"),
            (.null, nil, "null")
        ]
        for (value, expected, label) in values {
            for mode in [FlagsClient.ExperimentationOptOutMode.disabled, .immediate, .futureExperimentsOnly] {
                let fetcher = FlagAssignmentsFetcherMock { _, complete in
                    let timestamp: String?
                    if case .string(let value) = value { timestamp = value } else { timestamp = nil }
                    complete(.success(.init(
                        flags: ["flag": .mockAnyBoolean(doLog: false)],
                        experimentationOptOut: mode != .disabled && expected == true ? true : nil,
                        experimentationOptOutMode: mode == .futureExperimentsOnly && expected == true ? "future_experiments_only" : nil,
                        experimentationOptOutAt: mode == .futureExperimentsOnly && expected == true ? timestamp : nil
                    )))
                }
                let repository = FlagsRepository(
                    clientName: UUID().uuidString,
                    flagAssignmentsFetcher: fetcher,
                    dateProvider: DateProviderMock(),
                    featureScope: featureScope,
                    flagSelection: nil,
                    experimentationOptOutMode: mode
                )
                var attributes: [String: AnyValue] = [:]
                attributes["dd_experimentation_opt_out_at"] = value
                let complete = expectation(description: label)
                var invalid = false
                repository.setEvaluationContext(.init(targetingKey: "subject", attributes: attributes)) {
                    if case .failure(.invalidContext) = $0 { invalid = true }
                    complete.fulfill()
                }
                waitForExpectations(timeout: 1)
                XCTAssertEqual(invalid, mode != .disabled && expected == nil, label)
                XCTAssertEqual(repository.evaluationSnapshot(for: "flag").error == .invalidContext, invalid, label)
                XCTAssertEqual(fetcher.experimentationOptOutPolicies.map { $0 != nil }, invalid ? [] : [mode != .disabled && expected == true], label)
                XCTAssertEqual(repository.flagAssignment(for: "flag") == nil, invalid, label)
            }
        }
    }

    func testFutureOptOutRequiresExactAcknowledgement() throws {
        let cutoff = "2026-10-21T12:00:00.123456789Z"
        let cases: [(String?, String?, Bool)] = [
            ("future_experiments_only", "2026-10-21T12:00:00.123456788Z", false),
            ("future_experiments_only", cutoff, true)
        ]
        for (mode, acknowledged, accepted) in cases {
            let repository = FlagsRepository(
                clientName: UUID().uuidString,
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, complete in
                    complete(.success(.init(
                        flags: ["flag": .mockAnyBoolean()],
                        experimentationOptOut: true,
                        experimentationOptOutMode: mode,
                        experimentationOptOutAt: acknowledged
                    )))
                },
                dateProvider: DateProviderMock(),
                featureScope: featureScope,
                flagSelection: nil,
                experimentationOptOutMode: .futureExperimentsOnly
            )
            defer { repository.flush() }
            let completed = expectation(description: "acknowledgement")
            repository.setEvaluationContext(.init(targetingKey: "subject", attributes: [
                "dd_experimentation_opt_out_at": .string(cutoff)
            ])) { result in
                if case .success = result { XCTAssertTrue(accepted) }
                if case .failure = result { XCTAssertFalse(accepted) }
                completed.fulfill()
            }
            waitForExpectations(timeout: 1)
            XCTAssertEqual(repository.flagAssignment(for: "flag") != nil, accepted)
        }
    }

    func testFutureOptOutCacheSeparatesModeAndCutoffAcrossRestart() throws {
        let cutoff = "2026-10-21T12:00:00.123456789Z"
        let context = FlagsEvaluationContext(targetingKey: "subject", attributes: [
            "dd_experimentation_opt_out_at": .string(cutoff)
        ])
        let name = UUID().uuidString
        let original = FlagsRepository(
            clientName: name,
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, complete in
                complete(.success(.init(
                    flags: ["flag": .mockAnyBoolean()],
                    experimentationOptOutMode: "future_experiments_only",
                    experimentationOptOutAt: cutoff
                )))
            },
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil,
            experimentationOptOutMode: .futureExperimentsOnly
        )
        let loaded = expectation(description: "first delivery")
        original.setEvaluationContext(context) { _ in loaded.fulfill() }
        waitForExpectations(timeout: 1)
        original.flush()
        featureScope.dataStore.flush()
        let stored = featureScope.dataStoreMock.storage
        for mode in [FlagsClient.ExperimentationOptOutMode.disabled, .immediate, .futureExperimentsOnly] {
            let featureScope = FeatureScopeMock(dataStore: DataStoreMock(storage: stored))
            let restored = FlagsRepository(
                clientName: name,
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, complete in
                    complete(.failure(.networkError(URLError(.notConnectedToInternet))))
                },
                dateProvider: DateProviderMock(),
                featureScope: featureScope,
                flagSelection: nil,
                experimentationOptOutMode: mode
            )
            defer { restored.flush() }
            featureScope.dataStore.flush()
            XCTAssertNil(restored.flagAssignment(for: "flag"))
            restored.setEvaluationContext(context) { _ in }
            XCTAssertEqual(restored.flagAssignment(for: "flag") != nil, mode == .futureExperimentsOnly)
            restored.setEvaluationContext(.init(targetingKey: "subject", attributes: [
                "dd_experimentation_opt_out_at": .string("2026-10-21T12:00:00.123456788Z")
            ])) { _ in }
            XCTAssertNil(restored.flagAssignment(for: "flag"))
        }
    }

    func testFutureOptOutCutoffChangeRejectsLateResponse() throws {
        let cutoffs = ["2026-10-21T12:00:00.123456789Z", "2026-10-21T12:00:00.123456788Z"]
        var completions: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
        let fetcher = FlagAssignmentsFetcherMock { _, complete in completions.append(complete) }
        let repository = FlagsRepository(
            clientName: UUID().uuidString,
            flagAssignmentsFetcher: fetcher,
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil,
            experimentationOptOutMode: .futureExperimentsOnly
        )
        featureScope.dataStore.flush()
        for cutoff in cutoffs {
            repository.setEvaluationContext(.init(targetingKey: "subject", attributes: [
                "dd_experimentation_opt_out_at": .string(cutoff)
            ])) { _ in }
        }
        XCTAssertEqual(fetcher.experimentationOptOutPolicies, try cutoffs.map { .futureExperimentsOnly(cutoff: try OptOutInstant(rfc3339: $0)) })
        completions[1](.success(.init(
            flags: ["new": .mockAnyBoolean()],
            experimentationOptOutMode: "future_experiments_only",
            experimentationOptOutAt: cutoffs[1]
        )))
        completions[0](.success(.init(
            flags: ["old": .mockAnyBoolean()],
            experimentationOptOutMode: "future_experiments_only",
            experimentationOptOutAt: cutoffs[0]
        )))
        XCTAssertNotNil(repository.flagAssignment(for: "new"))
        XCTAssertNil(repository.flagAssignment(for: "old"))
    }

    func testImmediateOptOutRejectsLegacyCache() throws {
        let optedOut = FlagsEvaluationContext(
            targetingKey: "subject",
            attributes: ["dd_experimentation_opt_out_at": .string("2026-10-21T12:00:00Z")]
        )
        featureScope.flagsDataStore.setFlagsData(
            .init(flags: ["flag": .mockAnyBoolean()], context: optedOut, date: .mockAny()),
            forClientNamed: "optout"
        )
        featureScope.dataStore.flush()
        var responses: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
        let fetcher = FlagAssignmentsFetcherMock { _, complete in responses.append(complete) }
        let repository = FlagsRepository(
            clientName: "optout",
            flagAssignmentsFetcher: fetcher,
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil,
            experimentationOptOutMode: .immediate
        )
        featureScope.dataStore.flush()
        defer { repository.flush() }
        XCTAssertNil(repository.flagAssignment(for: "flag"), "Legacy assignments require a matching policy")
        XCTAssertTrue(responses.isEmpty)
    }

    func testImmediateOptOutRejectsLateEligibleResponse() throws {
        let optedOut = FlagsEvaluationContext(
            targetingKey: "subject",
            attributes: ["dd_experimentation_opt_out_at": .string("2026-10-21T12:00:00Z")]
        )
        let eligible = FlagsEvaluationContext(targetingKey: "subject")
        featureScope.flagsDataStore.setFlagsData(
            .init(flags: ["flag": .mockAnyBoolean()], context: optedOut, date: .mockAny()),
            forClientNamed: "optout"
        )
        featureScope.dataStore.flush()
        var responses: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
        let fetcher = FlagAssignmentsFetcherMock { _, complete in responses.append(complete) }
        let repository = FlagsRepository(
            clientName: "optout",
            flagAssignmentsFetcher: fetcher,
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil,
            experimentationOptOutMode: .immediate
        )
        featureScope.dataStore.flush()
        defer { repository.flush() }
        repository.setEvaluationContext(eligible) { _ in }
        repository.setEvaluationContext(optedOut) { _ in }
        responses[1](.success(.init(flags: ["flag": .mockAnyBoolean(doLog: false)], experimentationOptOut: true)))
        responses[0](.success(.init(flags: ["flag": .mockAnyBoolean()])))
        XCTAssertEqual(repository.context, optedOut)
        XCTAssertEqual(repository.flagAssignment(for: "flag")?.doLog, false)
    }

    func testImmediateOptOutInvalidContextRejectsLateResponse() throws {
        let optedOut = FlagsEvaluationContext(
            targetingKey: "subject",
            attributes: ["dd_experimentation_opt_out_at": .string("2026-10-21T12:00:00Z")]
        )
        featureScope.flagsDataStore.setFlagsData(
            .init(flags: ["flag": .mockAnyBoolean()], context: optedOut, date: .mockAny()),
            forClientNamed: "optout"
        )
        featureScope.dataStore.flush()
        var responses: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
        let fetcher = FlagAssignmentsFetcherMock { _, complete in responses.append(complete) }
        let repository = FlagsRepository(
            clientName: "optout",
            flagAssignmentsFetcher: fetcher,
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil,
            experimentationOptOutMode: .immediate
        )
        featureScope.dataStore.flush()
        defer { repository.flush() }
        repository.setEvaluationContext(optedOut) { _ in }
        var attributes = optedOut.attributes
        attributes["dd_experimentation_opt_out_at"] = .bool(true)
        let completed = expectation(description: "invalid context")
        repository.setEvaluationContext(.init(targetingKey: "subject", attributes: attributes)) { result in
            guard case .failure(.invalidContext) = result else {
                completed.fulfill()
                return XCTFail("Expected invalid context")
            }
            completed.fulfill()
        }
        wait(for: [completed], timeout: 1)
        responses[0](.success(.init(flags: ["flag": .mockAnyBoolean(doLog: false)], experimentationOptOut: true)))
        XCTAssertEqual(repository.evaluationSnapshot(for: "flag").error, .invalidContext)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        XCTAssertNil(repository.flagAssignments())
    }

    func testImmediateOptOutRejectsUnacknowledgedAssignmentsAndRestoresMatchingCache() throws {
        let context = FlagsEvaluationContext(
            targetingKey: "subject",
            attributes: ["dd_experimentation_opt_out_at": .string("2026-10-21T12:00:00Z")]
        )
        for acknowledgement in [nil, false, true] as [Bool?] {
            let name = UUID().uuidString
            let repository = FlagsRepository(
                clientName: name,
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, complete in
                    complete(.success(.init(flags: ["flag": .mockAnyBoolean(doLog: false)], experimentationOptOut: acknowledgement)))
                },
                dateProvider: DateProviderMock(),
                featureScope: featureScope,
                flagSelection: nil,
                experimentationOptOutMode: .immediate
            )
            let complete = expectation(description: "response")
            repository.setEvaluationContext(context) { _ in complete.fulfill() }
            waitForExpectations(timeout: 1)
            XCTAssertEqual(repository.flagAssignment(for: "flag") != nil, acknowledgement == true)
            repository.flush()
            featureScope.dataStore.flush()
            let restored = FlagsRepository(
                clientName: name,
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, complete in
                    complete(.failure(.networkError(URLError(.notConnectedToInternet))))
                },
                dateProvider: DateProviderMock(),
                featureScope: featureScope,
                flagSelection: nil,
                experimentationOptOutMode: .immediate
            )
            featureScope.dataStore.flush()
            XCTAssertNil(restored.flagAssignment(for: "flag"))
            restored.setEvaluationContext(context) { _ in }
            XCTAssertEqual(restored.flagAssignment(for: "flag") != nil, acknowledgement == true)
            restored.setEvaluationContext(.init(targetingKey: "another-subject", attributes: context.attributes)) { _ in }
            XCTAssertNil(restored.flagAssignment(for: "flag"))
        }
    }

    func testImmediateOptOutOlderTimeoutDoesNotReplaceNewerReconcilingState() throws {
        var timeout: (() -> Void)?
        var completions: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
        let repository = FlagsRepository(
            clientName: "timeout",
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, complete in completions.append(complete) },
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil,
            scheduleInitializationTimeout: { _, action in timeout = action; return {} },
            experimentationOptOutMode: .immediate
        )
        featureScope.dataStore.flush()
        repository.setEvaluationContext(.init(targetingKey: "eligible")) { _ in }
        repository.setEvaluationContext(.init(
            targetingKey: "opted-out",
            attributes: ["dd_experimentation_opt_out_at": .string("2026-10-21T12:00:00Z")]
        )) { _ in }
        try XCTUnwrap(timeout)()
        XCTAssertEqual(repository.state.currentState, .reconciling)
        completions[0](.success(.mockAny()))
        XCTAssertEqual(repository.state.currentState, .reconciling)
        XCTAssertNil(repository.flagAssignments())
        completions[1](.success(.init(flags: ["flag": .mockAnyBoolean(doLog: false)], experimentationOptOut: true)))
        XCTAssertEqual(repository.state.currentState, .ready)
        XCTAssertEqual(repository.flagAssignment(for: "flag")?.doLog, false)
    }

    // MARK: - Initialization Latency

    func testMemoryAllocationFailureUpdatesStateWithoutReportingSDKDefect() throws {
        let context = FlagsEvaluationContext(targetingKey: "user-A")
        let cachedContexts: [FlagsEvaluationContext?] = [nil, context, .init(targetingKey: "user-B")]

        for cachedContext in cachedContexts {
            // Given
            let scope = FeatureScopeMock()
            if let cachedContext {
                let cachedData = FlagsData(flags: ["cached": .mockAny()], context: cachedContext, date: .mockAny())
                try scope.dataStoreMock.setValue(JSONEncoder().encode(cachedData), forKey: "client")
            }
            let allocationError = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOMEM))
            var fetchCount = 0
            let fetcher = FlagAssignmentsFetcher(
                customEndpoint: nil,
                customHeaders: nil,
                flagSelection: nil,
                featureScope: scope,
                fetch: { _, completion in
                    fetchCount += 1
                    completion(.failure(allocationError))
                }
            )
            let repository = FlagsRepository(
                clientName: "client",
                flagAssignmentsFetcher: fetcher,
                dateProvider: DateProviderMock(),
                featureScope: scope,
                flagSelection: nil
            )
            scope.dataStore.flush()
            var results: [Result<Void, FlagsError>] = []
            var stateAtCompletion: FlagsClientState?

            let completed = expectation(description: "completed for \(String(describing: cachedContext))")

            // When
            repository.setEvaluationContext(context) { result in
                stateAtCompletion = repository.state.currentState
                results.append(result)
                completed.fulfill()
            }

            // Then
            wait(for: [completed], timeout: 1)
            let hasMatchingCache = cachedContext == context
            let expectedState: FlagsClientState = hasMatchingCache ? .stale : .error
            XCTAssertEqual(fetchCount, 1)
            XCTAssertEqual(results.count, 1)
            guard case .failure(.networkError(let error)) = results.first else {
                return XCTFail("Expected the allocation failure")
            }
            XCTAssertEqual(error as NSError, allocationError)
            // The OpenFeature provider reads this state inside the failure callback.
            XCTAssertEqual(stateAtCompletion, expectedState)
            XCTAssertEqual(repository.state.currentState, expectedState)
            XCTAssertEqual(repository.context, hasMatchingCache ? context : nil)
            XCTAssertEqual(repository.flagAssignment(for: "cached") != nil, hasMatchingCache)
            XCTAssertNil(scope.telemetryMock.messages.firstError())
        }
    }

    func testTelemetryPolicy_whenInitialCacheReadIsDelayed_suppressesUntilPolicyIsKnown() throws {
        for enabled in [false, true] {
            for cachedOptOut: Bool? in [nil, false, true] {
                // Given a cache read that outlasts the synchronous getter's timeout
                let cachedData = cachedOptOut.map { optedOut in
                    FlagsData(
                        flags: ["flag": .mockAnyBoolean()],
                        context: FlagsEvaluationContext(
                            targetingKey: "cached-user",
                            attributes: ["dd_evaluation_telemetry_opt_out": .bool(optedOut)]
                        ),
                        date: .mockAny()
                    )
                }
                let cachedValue = try cachedData.map {
                    DataStoreValueResult.value(try JSONEncoder().encode($0), dataStoreDefaultKeyVersion)
                } ?? .noValue
                let dataStore = DelayedReadDataStore(storage: ["client": cachedValue])
                let repository = FlagsRepository(
                    clientName: "client",
                    flagAssignmentsFetcher: FlagAssignmentsFetcherMock(),
                    dateProvider: DateProviderMock(),
                    featureScope: FeatureScopeMock(dataStore: dataStore),
                    flagSelection: nil,
                    readTimeout: 0,
                    initializationTimeout: nil
                )
                defer {
                    dataStore.resumeRead()
                    dataStore.flush()
                    repository.flush()
                }
                let evaluations = EvaluationLoggerMock()
                let exposures = ExposureLoggerMock()
                let rum = RUMFlagEvaluationReporterMock()
                let client = FlagsClient(
                    repository: repository,
                    exposureLogger: exposures,
                    evaluationLogger: evaluations,
                    rumFlagEvaluationReporter: rum,
                    configuration: .init(enableEvaluationTelemetryOptOutParameter: enabled)
                )
                wait(for: [dataStore.readStarted], timeout: 1)

                // When evaluated before any context or cached policy is known
                let initialDetails = client.getDetails(key: "flag", defaultValue: false)

                // Then the default is returned, with telemetry suppressed only when the control is enabled
                XCTAssertEqual(initialDetails.error, .providerNotReady)
                XCTAssertFalse(initialDetails.value)
                let initialEventCount = enabled ? 0 : 1
                XCTAssertEqual(evaluations.logEvaluationCalls.count, initialEventCount)
                XCTAssertTrue(exposures.logExposureCalls.isEmpty)
                XCTAssertTrue(rum.sendFlagEvaluationCalls.isEmpty)

                // When the cache read completes, its policy applies without affecting cached values or exposures
                dataStore.resumeRead()
                dataStore.flush()
                let details = client.getDetails(key: "flag", defaultValue: false)
                let shouldSuppress = enabled && cachedOptOut == true
                XCTAssertEqual(evaluations.logEvaluationCalls.count, initialEventCount + (shouldSuppress ? 0 : 1))
                XCTAssertEqual(exposures.logExposureCalls.count, cachedData == nil ? 0 : 1)
                XCTAssertEqual(rum.sendFlagEvaluationCalls.count, cachedData != nil && !shouldSuppress ? 1 : 0)
                XCTAssertEqual(details.error, cachedData == nil ? .providerNotReady : nil)
                XCTAssertEqual(details.value, cachedData?.flags["flag"]?.variation(as: Bool.self) ?? false)
            }
        }
    }

    func testTelemetryPolicy_whenContextIsRequestedBeforeCacheRead_usesRequestedDecision() throws {
        for optedOut in [false, true] {
            // Given a pending cache read with the opposite reporting decision
            let cachedData = FlagsData(
                flags: ["flag": .mockAnyBoolean()],
                context: FlagsEvaluationContext(
                    targetingKey: "subject",
                    attributes: ["dd_evaluation_telemetry_opt_out": .bool(!optedOut)]
                ),
                date: .mockAny()
            )
            let dataStore = DelayedReadDataStore(storage: [
                "client": .value(try JSONEncoder().encode(cachedData), dataStoreDefaultKeyVersion)
            ])
            let repository = FlagsRepository(
                clientName: "client",
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, _ in },
                dateProvider: DateProviderMock(),
                featureScope: FeatureScopeMock(dataStore: dataStore),
                flagSelection: nil,
                readTimeout: 0,
                initializationTimeout: nil
            )
            defer {
                dataStore.resumeRead()
                dataStore.flush()
                repository.flush()
            }
            wait(for: [dataStore.readStarted], timeout: 1)
            XCTAssertTrue(repository.evaluationSnapshot(for: "flag").telemetryOptedOut)

            // When the application supplies an explicit context before disk or network completes
            repository.setEvaluationContext(FlagsEvaluationContext(
                targetingKey: "subject",
                attributes: ["dd_evaluation_telemetry_opt_out": .bool(optedOut)]
            )) { _ in }

            // Then the requested decision applies immediately and survives the delayed cache read
            XCTAssertEqual(repository.evaluationSnapshot(for: "flag").telemetryOptedOut, optedOut)
            dataStore.resumeRead()
            dataStore.flush()
            XCTAssertEqual(repository.evaluationSnapshot(for: "flag").telemetryOptedOut, optedOut)
        }
    }

    func testTelemetryPolicy_whenFetchSupersedesInitialCacheRead_preservesLatestDecision() throws {
        for optedOut in [false, true] {
            // Given an older cache whose reporting decision differs from the requested context
            let cachedContext = FlagsEvaluationContext(
                targetingKey: "subject",
                attributes: ["dd_evaluation_telemetry_opt_out": .bool(!optedOut)]
            )
            let requestedContext = FlagsEvaluationContext(
                targetingKey: "subject",
                attributes: ["dd_evaluation_telemetry_opt_out": .bool(optedOut)]
            )
            let cachedData = FlagsData(flags: ["cached": .mockAny()], context: cachedContext, date: .mockAny())
            let dataStore = DelayedReadDataStore(storage: [
                "client": .value(try JSONEncoder().encode(cachedData), dataStoreDefaultKeyVersion)
            ])
            var fetchCompletion: ((Result<FlagAssignmentsResponse, FlagsError>) -> Void)?
            let repository = makeRepository(
                dataStore: dataStore,
                fetcher: FlagAssignmentsFetcherMock { _, completion in fetchCompletion = completion },
                initializationTimeout: nil
            )
            defer {
                dataStore.resumeRead()
                dataStore.flush()
                repository.flush()
            }
            wait(for: [dataStore.readStarted], timeout: 1)

            // When the requested assignments arrive before the initial cache read
            repository.setEvaluationContext(requestedContext) { _ in }
            try XCTUnwrap(fetchCompletion)(.success(.init(flags: ["fresh": .mockAny()])))

            // Then assignments and reporting policy are installed together
            let snapshot = repository.evaluationSnapshot(for: "fresh")
            XCTAssertEqual(snapshot.context, requestedContext)
            XCTAssertNotNil(snapshot.assignment)
            XCTAssertEqual(snapshot.telemetryOptedOut, optedOut)

            // When the older cache read completes, neither assignments nor policy can roll back
            dataStore.resumeRead()
            dataStore.flush()
            let restoredSnapshot = repository.evaluationSnapshot(for: "fresh")
            XCTAssertEqual(restoredSnapshot.context, requestedContext)
            XCTAssertEqual(restoredSnapshot.assignment, snapshot.assignment)
            XCTAssertEqual(restoredSnapshot.telemetryOptedOut, optedOut)
            XCTAssertNil(repository.flagAssignment(for: "cached"))
        }
    }

    func testSetEvaluationContext_whenInitialReadIsDelayed_becomesReadyBeforeReadAndPreservesFetchedFlags() throws {
        // Given an initial cache read that remains blocked, with or without cached flags
        let clientName = "client"
        let requestedContext = FlagsEvaluationContext(targetingKey: "fresh-user")
        let cachedData = FlagsData(
            flags: ["cached": .mockAny()],
            context: FlagsEvaluationContext(targetingKey: "cached-user"),
            date: .mockAny()
        )
        let cachedValue = DataStoreValueResult.value(try JSONEncoder().encode(cachedData), dataStoreDefaultKeyVersion)

        let obfuscation = try JSONDecoder().decode(
            FlagKeyObfuscation.self,
            from: Data(#"{"scheme":"flag-key-sha256-v1","salt":"00000000000000000000000000000000"}"#.utf8)
        )
        let scenarios: [(DataStoreValueResult, FlagKeyObfuscation?)] = [
            (cachedValue, nil), (.noValue, nil), (cachedValue, obfuscation), (.noValue, obfuscation)
        ]
        for (initialValue, obfuscation) in scenarios {
            let dataStore = DelayedReadDataStore(storage: [clientName: initialValue])
            let fetchStarted = expectation(description: "fetch started")
            let response = FlagAssignmentsResponse(
                flags: [obfuscation?.lookupKey(for: "fresh") ?? "fresh": .mockAny()],
                obfuscation: obfuscation
            )
            let repository = FlagsRepository(
                clientName: clientName,
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                    fetchStarted.fulfill()
                    completion(.success(response))
                },
                dateProvider: DateProviderMock(),
                featureScope: FeatureScopeMock(context: .mockWith(source: "ios"), dataStore: dataStore),
                flagSelection: nil
            )
            defer {
                dataStore.resumeRead()
                dataStore.flush()
                repository.flush()
            }
            wait(for: [dataStore.readStarted], timeout: 1)

            // When the assignment fetch succeeds
            let completed = expectation(description: "completed before cache read")
            repository.setEvaluationContext(requestedContext) { result in
                if case .failure(let error) = result {
                    XCTFail("Expected success, got \(error)")
                }
                completed.fulfill()
            }

            // Then initialization completes with fresh flags before the cache read
            wait(for: [fetchStarted, completed], timeout: 1)
            XCTAssertEqual(repository.state.currentState, .ready)
            XCTAssertEqual(repository.context, requestedContext)
            XCTAssertNotNil(repository.flagAssignment(for: "fresh"))
            XCTAssertNil(repository.flagAssignment(for: "cached"))

            // When the delayed cache read finishes
            dataStore.resumeRead()
            dataStore.flush()

            // Then it cannot replace the fresh flags
            XCTAssertEqual(repository.state.currentState, .ready)
            XCTAssertEqual(repository.context, requestedContext)
            XCTAssertNotNil(repository.flagAssignment(for: "fresh"))
            XCTAssertNil(repository.flagAssignment(for: "cached"))

            repository.flush()
            let version: DataStoreKeyVersion = obfuscation == nil ? dataStoreDefaultKeyVersion : 2
            let persisted = try XCTUnwrap(dataStore.value(forKey: clientName)?.data(expectedVersion: version))
            let restored = try JSONDecoder().decode(FlagsData.self, from: persisted)
            XCTAssertEqual(restored.context, requestedContext)
            XCTAssertEqual(restored.flags, response.flags)
            XCTAssertEqual(restored.obfuscation, obfuscation)
        }
    }

    func testSetEvaluationContext_whenCacheWriteIsBlocked_doesNotDelayReadyOrCompletion() {
        withBlockedCacheWrite { repository, dataStore in
            XCTAssertEqual(repository.state.currentState, .ready)
            XCTAssertFalse(dataStore.isWriteFinished)
        }
    }

    // MARK: - Cache Read and Fallback

    func testInitialDataStoreRead_duringFirstReconciliation_onlyServesMatchingContextRegardlessOfReadTiming() throws {
        // Given cached flags and a fetch whose completion is controlled by the test
        let cachedContext = FlagsEvaluationContext(targetingKey: "cached-user", attributes: ["tier": .string("gold")])
        let cachedData = FlagsData(flags: ["cached": .mockAny()], context: cachedContext, date: .mockAny())
        let cachedValue = DataStoreValueResult.value(try JSONEncoder().encode(cachedData), dataStoreDefaultKeyVersion)
        let requestedContexts = [
            cachedContext,
            FlagsEvaluationContext(targetingKey: "another-user", attributes: cachedContext.attributes),
            FlagsEvaluationContext(targetingKey: cachedContext.targetingKey, attributes: ["tier": .string("silver")])
        ]
        for readFirst in [true, false] {
            for context in requestedContexts {
                let dataStore = DelayedReadDataStore(storage: ["client": cachedValue])
                var fetchCompletion: ((Result<FlagAssignmentsResponse, FlagsError>) -> Void)?
                let repository = makeRepository(
                    dataStore: dataStore,
                    fetcher: FlagAssignmentsFetcherMock { _, completion in fetchCompletion = completion },
                    initializationTimeout: nil
                )
                defer {
                    dataStore.resumeRead()
                    dataStore.flush()
                    repository.flush()
                }
                wait(for: [dataStore.readStarted], timeout: 1)

                // When the context is set and the cache becomes available, in either order
                if readFirst {
                    dataStore.resumeRead()
                    dataStore.flush()
                }

                var completionCount = 0
                repository.setEvaluationContext(context) { result in
                    if case .failure(let error) = result {
                        XCTFail("Expected success, got \(error)")
                    }
                    completionCount += 1
                }
                if !readFirst {
                    dataStore.resumeRead()
                    dataStore.flush()
                }

                // Then only matching cached flags are served while the fetch remains pending
                XCTAssertEqual(repository.state.currentState, .reconciling)
                XCTAssertEqual(repository.context, context == cachedContext ? cachedContext : nil)
                XCTAssertEqual(repository.flagAssignment(for: "cached") != nil, context == cachedContext)
                XCTAssertEqual(repository.flagAssignment(for: "cached")?.reason, context == cachedContext ? "CACHED" : nil)
                XCTAssertNil(repository.flagAssignment(for: "fresh"))
                XCTAssertEqual(completionCount, 0)

                if context == cachedContext {
                    // When the fetch succeeds
                    try XCTUnwrap(fetchCompletion)(.success(.init(flags: ["fresh": .mockAny()])))

                    // Then fresh flags replace the cache and initialization completes
                    XCTAssertEqual(completionCount, 1)
                    XCTAssertEqual(repository.state.currentState, .ready)
                    XCTAssertEqual(repository.context, context)
                    XCTAssertNil(repository.flagAssignment(for: "cached"))
                    XCTAssertEqual(repository.flagAssignment(for: "fresh"), .mockAny())
                } else {
                    // When we switch back before any successful fetch
                    repository.setEvaluationContext(cachedContext) { _ in }

                    // Then the matching cache is still available
                    XCTAssertNotNil(repository.flagAssignment(for: "cached"))
                }
            }
        }
    }

    func testInitialDataStoreRead_whenFetchFails_waitsForReadAndOnlyUsesMatchingCachedFlags() throws {
        // Given a blocked cache read and a fetch that fails
        let clientName = "client"
        let cachedContext = FlagsEvaluationContext(targetingKey: "cached-user")
        let otherContext = FlagsEvaluationContext(targetingKey: "other-user")
        let cachedData = FlagsData(flags: ["cached": .mockAny()], context: cachedContext, date: .mockAny())
        let cachedValue = DataStoreValueResult.value(try JSONEncoder().encode(cachedData), dataStoreDefaultKeyVersion)

        for requestedContext in [cachedContext, otherContext] {
            let dataStore = DelayedReadDataStore(storage: [clientName: cachedValue])
            let repository = makeRepository(
                dataStore: dataStore,
                fetcher: FlagAssignmentsFetcherMock { _, completion in
                    completion(.failure(.networkError(URLError(.notConnectedToInternet))))
                }
            )
            defer {
                dataStore.resumeRead()
                dataStore.flush()
            }
            wait(for: [dataStore.readStarted], timeout: 1)
            let completed = expectation(description: "completed after cache read")
            var didComplete = false

            // When the requested context triggers the failed fetch
            repository.setEvaluationContext(requestedContext) { result in
                didComplete = true
                if case .success = result {
                    XCTFail("Expected failure")
                }
                completed.fulfill()
            }

            // Then reconciliation waits for the cache before completing
            XCTAssertEqual(repository.state.currentState, .reconciling)
            XCTAssertFalse(didComplete)

            // When the cache read finishes
            dataStore.resumeRead()
            dataStore.flush()
            wait(for: [completed], timeout: 1)

            // Then only a matching cache provides a stale fallback
            let hasMatchingCache = requestedContext == cachedContext
            XCTAssertEqual(repository.state.currentState, hasMatchingCache ? .stale : .error)
            XCTAssertEqual(repository.context, hasMatchingCache ? requestedContext : nil)
            XCTAssertEqual(repository.flagAssignment(for: "cached") != nil, hasMatchingCache)
            XCTAssertEqual(repository.flagAssignment(for: "cached")?.reason, hasMatchingCache ? "CACHED" : nil)
        }
    }

    func testInitialDataStoreRead_whenCompletesAfterSuccess_preservesFetchedFallback() throws {
        let clientName = "client"
        let context = FlagsEvaluationContext(targetingKey: "user-A", attributes: [:])
        let otherContext = FlagsEvaluationContext(targetingKey: "user-B", attributes: [:])
        let cachedData = FlagsData(flags: ["old": .mockAny()], context: context, date: .mockAny())
        let cachedValue = DataStoreValueResult.value(try JSONEncoder().encode(cachedData), dataStoreDefaultKeyVersion)

        for initialValue in [cachedValue, .noValue] {
            // Given
            let dataStore = DelayedReadDataStore(storage: [clientName: initialValue])
            var fetchResult: Result<FlagAssignmentsResponse, FlagsError> = .success(.init(flags: ["fresh": .mockAny()]))
            let repository = makeRepository(
                dataStore: dataStore,
                fetcher: FlagAssignmentsFetcherMock { _, completion in completion(fetchResult) }
            )
            defer {
                dataStore.resumeRead()
                dataStore.flush()
                repository.flush()
            }
            wait(for: [dataStore.readStarted], timeout: 1)

            let initialized = expectation(description: "initialized")
            repository.setEvaluationContext(context) { result in
                if case .failure(let error) = result {
                    XCTFail("Expected success, got \(error)")
                }
                initialized.fulfill()
            }
            wait(for: [initialized], timeout: 1)

            // When
            dataStore.resumeRead()
            dataStore.flush()
            fetchResult = .failure(.networkError(URLError(.notConnectedToInternet)))
            let otherContextCompleted = expectation(description: "other context completed")
            repository.setEvaluationContext(otherContext) { _ in otherContextCompleted.fulfill() }
            wait(for: [otherContextCompleted], timeout: 1)
            XCTAssertEqual(repository.state.currentState, .error)
            XCTAssertNil(repository.flagAssignments())

            let originalContextCompleted = expectation(description: "original context completed")
            repository.setEvaluationContext(context) { result in
                if case .success = result {
                    XCTFail("Expected failure")
                }
                originalContextCompleted.fulfill()
            }
            wait(for: [originalContextCompleted], timeout: 1)

            // Then
            XCTAssertEqual(repository.state.currentState, .stale)
            XCTAssertEqual(repository.context, context)
            XCTAssertNotNil(repository.flagAssignment(for: "fresh"))
            XCTAssertNil(repository.flagAssignment(for: "old"))
        }
    }

    func testFailedContextUpdate_whenInitialReadIsDelayed_doesNotWaitAfterSuccess() {
        let context = FlagsEvaluationContext(targetingKey: "user-A", attributes: [:])
        let otherContext = FlagsEvaluationContext(targetingKey: "user-B", attributes: [:])

        for requestedContext in [context, otherContext] {
            // Given
            let dataStore = DelayedReadDataStore()
            var fetchResult: Result<FlagAssignmentsResponse, FlagsError> = .success(.init(flags: ["fresh": .mockAny()]))
            let repository = makeRepository(
                dataStore: dataStore,
                fetcher: FlagAssignmentsFetcherMock { _, completion in completion(fetchResult) }
            )
            defer {
                dataStore.resumeRead()
                dataStore.flush()
                repository.flush()
            }
            wait(for: [dataStore.readStarted], timeout: 1)
            let initialized = expectation(description: "initialized")
            repository.setEvaluationContext(context) { _ in initialized.fulfill() }
            wait(for: [initialized], timeout: 1)

            // When
            fetchResult = .failure(.networkError(URLError(.notConnectedToInternet)))
            let completed = DispatchSemaphore(value: 0)
            repository.setEvaluationContext(requestedContext) { result in
                if case .success = result {
                    XCTFail("Expected failure")
                }
                completed.signal()
            }

            // Then
            let completionBeforeRead = completed.wait(timeout: .now() + 1)
            XCTAssertEqual(completionBeforeRead, .success)
            XCTAssertEqual(repository.state.currentState, requestedContext == context ? .stale : .error)
            XCTAssertEqual(repository.context, requestedContext == context ? context : nil)
            XCTAssertEqual(repository.flagAssignment(for: "fresh") != nil, requestedContext == context)

            dataStore.resumeRead()
            dataStore.flush()
            if completionBeforeRead == .timedOut {
                XCTAssertEqual(completed.wait(timeout: .now() + 1), .success)
            }
        }
    }

    func testPendingFailedContextUpdates_whenCacheReadCompletes_doNotBlockEachOtherOrDataStoreQueue() {
        // Given
        let dataStore = DelayedReadDataStore()
        let olderCompletionStarted = expectation(description: "older completion started")
        let olderCompletionFinished = expectation(description: "older completion finished")
        let releaseOlderCompletion = DispatchSemaphore(value: 0)

        let flagsRepository = makeRepository(
            dataStore: dataStore,
            fetcher: FlagAssignmentsFetcherMock { _, completion in
                completion(.failure(.networkError(URLError(.notConnectedToInternet))))
            }
        )
        defer {
            releaseOlderCompletion.signal()
            dataStore.resumeRead()
            dataStore.flush()
            wait(for: [olderCompletionFinished], timeout: 1)
        }
        wait(for: [dataStore.readStarted], timeout: 1)

        let errorStateObserved = expectation(description: "error state observed")
        var wasErrorStateNotifiedOnDataStoreQueue: Bool?
        let listener = ClosureFlagsStateListener { state in
            guard state == .error else {
                return
            }
            wasErrorStateNotifiedOnDataStoreQueue = dataStore.isOnReadQueue
            errorStateObserved.fulfill()
        }
        flagsRepository.state.addListener(listener)

        let completed = expectation(description: "completed")
        var wasCompletionCalledOnDataStoreQueue: Bool?

        // When
        flagsRepository.setEvaluationContext(FlagsEvaluationContext(targetingKey: "older")) { result in
            if case .success = result {
                XCTFail("Expected the older fetch to fail")
            }
            XCTAssertFalse(dataStore.isOnReadQueue)
            olderCompletionStarted.fulfill()
            releaseOlderCompletion.wait()
            olderCompletionFinished.fulfill()
        }
        flagsRepository.setEvaluationContext(.mockAny()) { _ in
            wasCompletionCalledOnDataStoreQueue = dataStore.isOnReadQueue
            completed.fulfill()
        }
        XCTAssertEqual(flagsRepository.state.currentState, .reconciling)

        dataStore.resumeRead()

        // Then
        wait(for: [olderCompletionStarted, errorStateObserved, completed], timeout: 1)
        XCTAssertEqual(flagsRepository.state.currentState, .error)
        XCTAssertEqual(wasErrorStateNotifiedOnDataStoreQueue, false)
        XCTAssertEqual(wasCompletionCalledOnDataStoreQueue, false)
    }

    // MARK: - Cache Lifecycle

    func testFlush_whenCacheWriteIsBlocked_waitsForCacheWrite() {
        withBlockedCacheWrite { repository, dataStore in
            let flushCompleted = DispatchSemaphore(value: 0)

            DispatchQueue.global().async {
                repository.flush()
                flushCompleted.signal()
            }

            XCTAssertEqual(flushCompleted.wait(timeout: .now() + 0.05), .timedOut)
            dataStore.resumeWrite()
            XCTAssertEqual(flushCompleted.wait(timeout: .now() + 1), .success)
            XCTAssertTrue(dataStore.isWriteFinished)
        }
    }

    func testReset_whenCacheWriteIsBlocked_doesNotLeaveStaleFlagsOnDisk() {
        withBlockedCacheWrite { repository, dataStore in
            let cacheRemoveCompleted = expectation(description: "cache remove completed")
            dataStore.onRemoveValue = { cacheRemoveCompleted.fulfill() }
            let resetStarted = expectation(description: "reset started")
            let resetCompleted = expectation(description: "reset completed")

            DispatchQueue.global().async {
                resetStarted.fulfill()
                repository.reset()
                resetCompleted.fulfill()
            }
            wait(for: [resetStarted], timeout: 1)
            XCTAssertFalse(dataStore.isWriteFinished)

            dataStore.resumeWrite()
            wait(for: [resetCompleted, cacheRemoveCompleted], timeout: 1)

            XCTAssertEqual(repository.state.currentState, .notReady)
            XCTAssertNil(repository.context)
            XCTAssertNil(repository.flagAssignment(for: "test"))
            XCTAssertNil(dataStore.value(forKey: "client")?.data())
        }
    }

    func testReset_whenNewerSuccessArrivesAfterStateReset_preservesNewerCache() throws {
        // Given a failed request waiting for the initial cache read
        let dataStore = DelayedReadDataStore()
        let fetcher = FlagAssignmentsFetcherMock { _, completion in completion(.failure(.invalidResponse)) }
        var onTimeoutCancellation: (() -> Void)?
        let repository = FlagsRepository(
            clientName: "client",
            flagAssignmentsFetcher: fetcher,
            dateProvider: DateProviderMock(),
            featureScope: FeatureScopeMock(dataStore: dataStore),
            flagSelection: nil,
            initializationTimeout: 5,
            scheduleInitializationTimeout: { _, _ in { onTimeoutCancellation?() } }
        )
        defer {
            dataStore.resumeRead()
            dataStore.flush()
            repository.flush()
        }
        wait(for: [dataStore.readStarted], timeout: 1)
        let failedRequestCompleted = expectation(description: "pending failure completed")
        repository.setEvaluationContext(.mockAny()) { result in
            guard case .failure(.invalidResponse) = result else {
                return XCTFail("Expected the original fetch error, got \(result)")
            }
            failedRequestCompleted.fulfill()
        }

        // When reset releases pending failures, a newer request succeeds before reset returns
        let newerContext = FlagsEvaluationContext(targetingKey: "newer-user")
        let freshFlags: [String: FlagAssignment] = ["fresh": .mockAny()]
        fetcher.flagAssignmentsStub = { _, completion in completion(.success(.init(flags: freshFlags))) }
        onTimeoutCancellation = { [weak repository] in
            guard let repository else {
                return XCTFail("Expected repository to remain alive")
            }
            // Cancellation runs after reset releases the repository lock, before draining persistence.
            XCTAssertEqual(repository.state.currentState, .notReady)
            repository.setEvaluationContext(newerContext) { result in
                if case .failure(let error) = result {
                    XCTFail("Expected success, got \(error)")
                }
            }
            repository.flush()
        }
        repository.reset()
        wait(for: [failedRequestCompleted], timeout: 1)

        // Then reset cannot delete the newer success's persisted fallback
        XCTAssertEqual(repository.state.currentState, .ready)
        XCTAssertEqual(repository.context, newerContext)
        XCTAssertEqual(repository.flagAssignments(), freshFlags)
        let persistedData = try XCTUnwrap(dataStore.value(forKey: "client")?.data())
        let persistedFlags = try JSONDecoder().decode(FlagsData.self, from: persistedData)
        XCTAssertEqual(persistedFlags.context, newerContext)
        XCTAssertEqual(persistedFlags.flags, freshFlags)
    }

    func testPendingFailedContextUpdates_whenCacheReadIsSuperseded_completeBeforeListenersWithoutWaitingForDisk() throws {
        // Given failed requests waiting for the initial cache read
        let scenarios = [
            (shouldReset: false, hasCache: false),
            (shouldReset: false, hasCache: true),
            (shouldReset: true, hasCache: true)
        ]
        for (shouldReset, hasCache) in scenarios {
            let context = FlagsEvaluationContext(targetingKey: "user-A")
            let newerContext = FlagsEvaluationContext(targetingKey: "user-B")
            let cachedData = FlagsData(flags: ["cached": .mockAny()], context: context, date: .mockAny())
            let cachedValue = DataStoreValueResult.value(try JSONEncoder().encode(cachedData), dataStoreDefaultKeyVersion)
            let dataStore = DelayedReadDataStore(storage: ["client": hasCache ? cachedValue : .noValue])
            var fetchCompletions: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
            var timeoutAction: (() -> Void)?
            @ReadWriteLock
            var timeoutCancellationCount = 0
            @ReadWriteLock
            var callbackCount = 0
            let completed = DispatchSemaphore(value: 0)
            let expectedState: FlagsClientState = shouldReset ? .notReady : .ready
            let repository = FlagsRepository(
                clientName: "client",
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                    fetchCompletions.append(completion)
                },
                dateProvider: DateProviderMock(),
                featureScope: FeatureScopeMock(dataStore: dataStore),
                flagSelection: nil,
                initializationTimeout: 5,
                scheduleInitializationTimeout: { _, action in
                    timeoutAction = action
                    return { _timeoutCancellationCount.mutate { $0 += 1 } }
                }
            )
            defer {
                dataStore.resumeRead()
                dataStore.flush()
                repository.flush()
            }
            wait(for: [dataStore.readStarted], timeout: 1)

            for index in 0..<2 {
                repository.setEvaluationContext(context) { result in
                    switch result {
                    case .failure(.invalidResponse):
                        break
                    default:
                        XCTFail("Expected the original fetch error, got \(result)")
                    }
                    XCTAssertEqual(repository.state.currentState, expectedState)
                    XCTAssertFalse(dataStore.isOnReadQueue)
                    // Reentrant getters verify that callbacks do not run under the repository lock.
                    XCTAssertEqual(repository.context, shouldReset ? nil : newerContext)
                    _callbackCount.mutate { $0 += 1 }
                    completed.signal()
                }
                fetchCompletions[index](.failure(.invalidResponse))
            }
            XCTAssertEqual(callbackCount, 0)

            let stateObserved = expectation(description: "state listener completed")
            let listener = ClosureFlagsStateListener { state in
                guard state == expectedState else {
                    return
                }
                XCTAssertEqual(timeoutCancellationCount, 1)
                timeoutAction?()
                // Pending failures must complete even while this listener is blocked.
                XCTAssertEqual(completed.wait(timeout: .now() + 1), .success)
                XCTAssertEqual(completed.wait(timeout: .now() + 1), .success)
                stateObserved.fulfill()
            }
            repository.state.addListener(listener)
            defer { repository.state.removeListener(listener) }

            // When a reset or a newer success supersedes the pending cache read
            if shouldReset {
                repository.reset()
            } else {
                repository.setEvaluationContext(newerContext) { result in
                    if case .failure(let error) = result {
                        XCTFail("Expected success, got \(error)")
                    }
                    timeoutAction?()
                }
                fetchCompletions[2](.success(.init(flags: ["fresh": .mockAny()])))
            }

            // Then pending failures complete even while the listener is blocked and disk is unread
            wait(for: [stateObserved], timeout: 1)
            XCTAssertEqual(callbackCount, 2)
            XCTAssertEqual(timeoutCancellationCount, 1)

            // When the late disk read and an already-scheduled timeout finish
            dataStore.resumeRead()
            dataStore.flush()
            try XCTUnwrap(timeoutAction)()

            // Then requests do not complete again and the newer state is preserved
            XCTAssertEqual(completed.wait(timeout: .now() + 0.05), .timedOut)
            XCTAssertEqual(callbackCount, 2)
            XCTAssertEqual(repository.state.currentState, expectedState)
            XCTAssertEqual(repository.context, shouldReset ? nil : newerContext)
            XCTAssertEqual(repository.flagAssignment(for: "fresh") != nil, !shouldReset)
            XCTAssertNil(repository.flagAssignment(for: "cached"))
        }
    }

    func testWaitingGetters_whenInitialDataBecomesAvailable_allResumeBeforeTimeout() throws {
        enum DataSource {
            case fetch, reset, disk
        }

        for source in [DataSource.fetch, .reset, .disk] {
            // Given
            let cachedContext = FlagsEvaluationContext(targetingKey: "cached-user")
            let freshContext = FlagsEvaluationContext(targetingKey: "fresh-user")
            let flags = ["test": FlagAssignment.mockAny()]
            let cachedData = FlagsData(flags: flags, context: cachedContext, date: .mockAny())
            let dataStore = DelayedReadDataStore(storage: [
                "client": .value(try JSONEncoder().encode(cachedData), dataStoreDefaultKeyVersion)
            ])
            let repository = FlagsRepository(
                clientName: "client",
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                    completion(.success(.init(flags: flags)))
                },
                dateProvider: DateProviderMock(),
                featureScope: FeatureScopeMock(dataStore: dataStore),
                flagSelection: nil,
                readTimeout: 5
            )
            let started = DispatchGroup()
            let finished = DispatchGroup()
            defer {
                dataStore.resumeRead()
                dataStore.flush()
                XCTAssertEqual(finished.wait(timeout: .now() + 6), .success)
                repository.flush()
            }
            wait(for: [dataStore.readStarted], timeout: 1)
            let expectedContext = source == .fetch ? freshContext : cachedContext
            let expectedFlags = source == .disk ? flags.mapValues { assignment in
                var cachedAssignment = assignment
                cachedAssignment.reason = "CACHED"
                return cachedAssignment
            } : flags
            let getters: [() -> Void] = [
                { XCTAssertEqual(repository.context, source == .reset ? nil : expectedContext) },
                { XCTAssertEqual(repository.flagAssignment(for: "test"), source == .reset ? nil : expectedFlags["test"]) },
                { XCTAssertEqual(repository.flagAssignments(), source == .reset ? nil : expectedFlags) }
            ]
            for getter in getters {
                started.enter()
                finished.enter()
                DispatchQueue.global().async {
                    started.leave()
                    getter()
                    finished.leave()
                }
            }
            XCTAssertEqual(started.wait(timeout: .now() + 1), .success)
            XCTAssertEqual(finished.wait(timeout: .now() + 0.05), .timedOut)

            // When
            switch source {
            case .fetch:
                repository.setEvaluationContext(freshContext) { result in
                    if case .failure(let error) = result {
                        XCTFail("Expected success, got \(error)")
                    }
                }
            case .reset:
                repository.reset()
            case .disk:
                dataStore.resumeRead()
                dataStore.flush()
            }

            // Then: all three getters finish well before their five-second timeout.
            XCTAssertEqual(finished.wait(timeout: .now() + 1), .success)
            dataStore.resumeRead()
            dataStore.flush()
            XCTAssertEqual(repository.context, source == .reset ? nil : expectedContext)
        }
    }

    func testInitialDataStoreRead_whenPending_doesNotRetainRepository() {
        // Given
        let dataStore = DelayedReadDataStore()
        var repository: FlagsRepository? = makeRepository(dataStore: dataStore)
        weak var weakRepository = repository
        wait(for: [dataStore.readStarted], timeout: 1)

        // When
        repository = nil

        // Then
        XCTAssertNil(weakRepository)
        dataStore.resumeRead()
        dataStore.flush()
    }

    func testPendingFailedContextUpdate_whenRepositoryIsReleased_completesAfterCacheRead() {
        let dataStore = DelayedReadDataStore()
        var repository: FlagsRepository? = makeRepository(
            dataStore: dataStore,
            fetcher: FlagAssignmentsFetcherMock { _, completion in completion(.failure(.invalidResponse)) },
            initializationTimeout: nil
        )
        weak var weakRepository = repository
        wait(for: [dataStore.readStarted], timeout: 1)
        let completed = expectation(description: "released repository completes pending failure")
        repository?.setEvaluationContext(.mockAny()) { result in
            guard case .failure(.clientNotInitialized) = result else {
                return XCTFail("Expected clientNotInitialized, got \(result)")
            }
            completed.fulfill()
        }

        repository = nil
        XCTAssertNil(weakRepository)
        dataStore.resumeRead()
        dataStore.flush()

        wait(for: [completed], timeout: 1)
    }

    func testInitialDataStoreRead_whenCompletesAfterReset_doesNotRestoreCachedFlags() throws {
        // Given
        let clientName = "client"
        let context = FlagsEvaluationContext.mockAny()
        let cachedData = FlagsData(flags: ["old": .mockAny()], context: context, date: .mockAny())
        let dataStore = DelayedReadDataStore(storage: [
            clientName: .value(try JSONEncoder().encode(cachedData), dataStoreDefaultKeyVersion)
        ])
        let repository = makeRepository(
            dataStore: dataStore,
            fetcher: FlagAssignmentsFetcherMock { _, completion in
                completion(.failure(.networkError(URLError(.notConnectedToInternet))))
            }
        )
        defer {
            dataStore.resumeRead()
            dataStore.flush()
        }
        wait(for: [dataStore.readStarted], timeout: 1)

        // When
        repository.reset()
        dataStore.resumeRead()
        dataStore.flush()

        // Then
        XCTAssertEqual(repository.state.currentState, .notReady)
        XCTAssertNil(repository.flagAssignments())

        let completed = expectation(description: "failed request completed")
        repository.setEvaluationContext(context) { _ in completed.fulfill() }
        wait(for: [completed], timeout: 1)
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.flagAssignments())
    }

    // MARK: - Disk Restoration and Context Updates

    func testDiskProjectionPreservesPersistenceAndUsesCachedReasonForCapturedSPITelemetry() throws {
        let context = FlagsEvaluationContext.mockAny()
        let original = FlagAssignment(
            allocationKey: "allocation",
            variationKey: "variant",
            variation: .boolean(true),
            reason: "DEFAULT",
            doLog: true,
            serialID: 42
        )
        let diskData = FlagsData(flags: ["flag": original], context: context, date: .mockAny())
        let diskBytes = try JSONEncoder().encode(diskData)
        featureScope.dataStoreMock.setValue(diskBytes, forKey: "cached")
        var network = original
        network.reason = "TARGETING_MATCH"
        let repository = FlagsRepository(
            clientName: "cached",
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                completion(.success(.init(flags: ["flag": network])))
            },
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil
        )
        featureScope.dataStore.flush()
        let aggregator = EvaluationAggregator(
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flushInterval: 100
        )
        let exposures = ExposureLoggerMock()
        let rum = RUMFlagEvaluationReporterMock()
        let client = FlagsClient(
            repository: repository,
            exposureLogger: exposures,
            evaluationLogger: EvaluationLogger(aggregator: aggregator),
            rumFlagEvaluationReporter: rum
        )
        let captured = try XCTUnwrap(client.getFlagAssignments()?["flag"])
        var expected = original
        expected.reason = "CACHED"
        XCTAssertEqual(captured, expected)
        XCTAssertEqual(repository.context, context)
        XCTAssertEqual(featureScope.dataStoreMock.storage["cached"]?.data(), diskBytes)
        XCTAssertEqual(client.snapshot()?.assignments["flag"]?.reason, "CACHED")
        XCTAssertTrue(exposures.logExposureCalls.isEmpty)
        XCTAssertTrue(rum.sendFlagEvaluationCalls.isEmpty)
        aggregator.sendEvaluations()
        XCTAssertTrue(featureScope.eventsWritten.isEmpty)

        let details = client.getDetails(key: "flag", defaultValue: false)
        XCTAssertEqual(details.reason, "CACHED")
        XCTAssertTrue(details.value)
        XCTAssertNil(details.error)
        aggregator.sendEvaluations()
        let first = try XCTUnwrap(featureScope.eventsWritten(ofType: FlagEvaluationEvent.self).first)
        XCTAssertNil(first.runtimeDefaultUsed)
        XCTAssertEqual(first.variant?.key, "variant")
        XCTAssertEqual(first.allocation?.key, "allocation")

        let completed = expectation(description: "network")
        repository.setEvaluationContext(context) { result in
            if case .failure(let error) = result {
                XCTFail("Unexpected network failure: \(error)")
            }
            completed.fulfill()
        }
        waitForExpectations(timeout: 1)
        repository.flush()
        featureScope.dataStore.flush()
        XCTAssertEqual(repository.flagAssignment(for: "flag"), network)
        let persisted = try XCTUnwrap(featureScope.dataStoreMock.storage["cached"]?.data())
        let restored = try JSONDecoder().decode(FlagsData.self, from: persisted)
        XCTAssertEqual(restored.flags["flag"], network)
        client.sendFlagEvaluation(key: "captured", assignment: captured, context: context)
        _ = client.getDetails(key: "flag", defaultValue: false)
        aggregator.sendEvaluations()
        let events = featureScope.eventsWritten(ofType: FlagEvaluationEvent.self)
        let capturedEvent = try XCTUnwrap(events.first { $0.flag.key == "captured" })
        XCTAssertNil(capturedEvent.runtimeDefaultUsed)
        XCTAssertEqual(capturedEvent.variant?.key, "variant")
        XCTAssertEqual(capturedEvent.allocation?.key, "allocation")
        let networkEvent = try XCTUnwrap(events.last { $0.flag.key == "flag" })
        XCTAssertNil(networkEvent.runtimeDefaultUsed)
        XCTAssertEqual(networkEvent.variant?.key, "variant")
        XCTAssertEqual(networkEvent.allocation?.key, "allocation")

        let reloaded = FlagsRepository(
            clientName: "cached",
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock(),
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil
        )
        featureScope.dataStore.flush()
        XCTAssertEqual(reloaded.flagAssignment(for: "flag")?.reason, "CACHED")
        XCTAssertEqual(featureScope.dataStoreMock.storage["cached"]?.data(), persisted)
    }

    func testEmptyAndInvalidDiskRestoration() throws {
        for valid in [true, false] {
            let scope = FeatureScopeMock()
            let data = valid
                ? try JSONEncoder().encode(FlagsData(flags: [:], context: .mockAny(), date: .mockAny()))
                : Data("invalid".utf8)
            scope.dataStoreMock.setValue(data, forKey: "cached")
            let repository = FlagsRepository(
                clientName: "cached",
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock(),
                dateProvider: DateProviderMock(),
                featureScope: scope,
                flagSelection: nil
            )
            scope.dataStore.flush()
            XCTAssertEqual(repository.flagAssignments(), valid ? [:] : nil)
            XCTAssertEqual(repository.state.currentState, .notReady)
        }
    }

    func testInitAndReset() throws {
        // Given
        let initialState = FlagsData(
            flags: ["test": .mockAny()],
            context: .mockAny(),
            date: .mockAny()
        )
        try featureScope.dataStoreMock.setValue(
            JSONEncoder().encode(initialState),
            forKey: .mockAny()
        )

        // When
        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock(),
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil
        )
        featureScope.dataStore.flush()

        // Then
        XCTAssertEqual(flagsRepository.clientName, .mockAny())
        XCTAssertEqual(flagsRepository.context, .mockAny())
        var cachedAssignment = FlagAssignment.mockAny()
        cachedAssignment.reason = "CACHED"
        XCTAssertEqual(flagsRepository.flagAssignment(for: "test"), cachedAssignment)

        // When
        flagsRepository.reset()
        featureScope.dataStore.flush()

        // Then
        XCTAssertNil(flagsRepository.context)
        XCTAssertNil(flagsRepository.flagAssignment(for: "test"))
        XCTAssertTrue(featureScope.dataStoreMock.storage.isEmpty)
    }

    func testSetEvaluationContext() throws {
        // Given
        let evaluationContext = FlagsEvaluationContext.mockAny()
        let flags = ["test": FlagAssignment.mockAny()]
        let dateProvider = DateProviderMock(now: .mockAny())
        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                completion(.success(.init(flags: flags)))
            },
            dateProvider: dateProvider,
            featureScope: featureScope,
            flagSelection: nil
        )
        let completed = expectation(description: "completed")

        // When
        var capturedResult: Result<Void, FlagsError>?
        flagsRepository.setEvaluationContext(evaluationContext) { result in
            capturedResult = result
            completed.fulfill()
        }

        // Then
        wait(for: [completed], timeout: 0)

        XCTAssertNotNil(capturedResult)
        XCTAssertNoThrow(try capturedResult?.get())

        XCTAssertEqual(flagsRepository.context, .mockAny())
        XCTAssertEqual(flagsRepository.flagAssignment(for: "test"), .mockAny())

        flagsRepository.flush()
        let data = try XCTUnwrap(featureScope.dataStoreMock.storage[.mockAny()]?.data())
        let storedState = try JSONDecoder().decode(FlagsData.self, from: data)

        XCTAssertEqual(
            storedState,
            FlagsData(
                flags: flags,
                context: evaluationContext,
                date: dateProvider.now,
                assignmentAuthorized: false,
                storageScope: FlagsRepository.storageScope(of: featureScope.contextMock, customFlagsEndpoint: nil)
            )
        )
    }

    func testSetEvaluationContextError() throws {
        // Given
        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                completion(.failure(.invalidResponse))
            },
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil
        )
        let completed = expectation(description: "completed")

        // When
        var capturedResult: Result<Void, FlagsError>?
        flagsRepository.setEvaluationContext(.mockAny()) { result in
            capturedResult = result
            completed.fulfill()
        }

        // Then
        waitForExpectations(timeout: 0)

        XCTAssertNotNil(capturedResult)
        XCTAssertThrowsError(try capturedResult?.get())
        XCTAssertNil(flagsRepository.context)
        XCTAssertNil(flagsRepository.flagAssignment(for: "test"))
    }

    // MARK: - Initialization Timeout and Completion Ordering

    func testInitializationTimeoutReturnsFailureAndAllowsLateReadyState() throws {
        // Given
        var fetchCompletion: ((Result<FlagAssignmentsResponse, FlagsError>) -> Void)?
        var timeoutAction: (() -> Void)?
        var scheduledTimeout: TimeInterval?
        var callbackResults: [Result<Void, FlagsError>] = []
        var stateAtTimeoutCallback: FlagsClientState?
        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                fetchCompletion = completion
            },
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil,
            initializationTimeout: 2.5,
            scheduleInitializationTimeout: { timeout, action in
                scheduledTimeout = timeout
                timeoutAction = action
                return {}
            }
        )

        flagsRepository.setEvaluationContext(.mockAny()) {
            stateAtTimeoutCallback = flagsRepository.state.currentState
            callbackResults.append($0)
        }

        // When
        try XCTUnwrap(timeoutAction)()

        // Then
        XCTAssertEqual(scheduledTimeout, 2.5)
        XCTAssertEqual(callbackResults.count, 1)
        guard case .failure(.initializationTimedOut) = callbackResults[0] else {
            return XCTFail("Expected initialization timeout")
        }
        XCTAssertEqual(stateAtTimeoutCallback, .error)
        XCTAssertEqual(flagsRepository.state.currentState, .error)

        // When
        try XCTUnwrap(fetchCompletion)(.success(.init(flags: ["test": .mockAny()])))

        // Then
        XCTAssertEqual(callbackResults.count, 1)
        XCTAssertEqual(flagsRepository.state.currentState, .ready)
        XCTAssertNotNil(flagsRepository.flagAssignment(for: "test"))
    }

    func testInitializationTimeoutKeepsSameSubjectAssignmentsDuringTokenRefresh() throws {
        let cachedContext = FlagsEvaluationContext(
            targetingKey: "subject",
            attributes: ["plan": .string("downloaded")]
        )
        let cachedData = FlagsData(
            flags: ["cached": .mockAnyBoolean()],
            context: cachedContext,
            date: .mockAny()
        )
        let scope = FeatureScopeMock()
        try scope.dataStoreMock.setValue(JSONEncoder().encode(cachedData), forKey: "client")
        var fetchCompletion: ((Result<FlagAssignmentsResponse, FlagsError>) -> Void)?
        var timeoutAction: (() -> Void)?
        var callbackResult: Result<Void, FlagsError>?
        let repository = FlagsRepository(
            clientName: "client",
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                fetchCompletion = completion
            },
            dateProvider: DateProviderMock(),
            featureScope: scope,
            flagSelection: nil,
            initializationTimeout: 1,
            scheduleInitializationTimeout: { _, action in
                timeoutAction = action
                return {}
            }
        )
        defer { repository.flush() }
        scope.dataStore.flush()

        repository.setEvaluationContext(
            .init(
                targetingKey: "subject",
                attributes: [
                    "plan": .string("refreshed"),
                    AssignmentAuthorization.contextAttribute: .string("opaque-token")
                ]
            )
        ) { callbackResult = $0 }

        XCTAssertNotNil(repository.flagAssignment(for: "cached"))
        XCTAssertEqual(repository.context, cachedContext)

        try XCTUnwrap(timeoutAction)()

        guard case .failure(.initializationTimedOut)? = callbackResult else {
            return XCTFail("Expected initialization timeout, got \(String(describing: callbackResult))")
        }
        XCTAssertEqual(repository.state.currentState, .stale)
        XCTAssertNotNil(repository.flagAssignment(for: "cached"))
        XCTAssertEqual(repository.context, cachedContext)
        XCTAssertNil(repository.evaluationSnapshot(for: "cached").error)

        try XCTUnwrap(fetchCompletion)(.failure(.networkError(URLError(.timedOut))))

        XCTAssertEqual(repository.state.currentState, .stale)
        XCTAssertNotNil(repository.flagAssignment(for: "cached"))
        XCTAssertEqual(repository.context, cachedContext)
    }

    func testInitializationTimeout_whenCacheReadIsBlocked_boundsFailedOrPendingFetch() throws {
        // Given initialization waiting on a blocked cache read and a failed or pending fetch
        let context = FlagsEvaluationContext(targetingKey: "cached-user")
        let cachedData = FlagsData(flags: ["cached": .mockAny()], context: context, date: .mockAny())
        let cachedValue = DataStoreValueResult.value(try JSONEncoder().encode(cachedData), dataStoreDefaultKeyVersion)
        for fetchFailsBeforeTimeout in [true, false] {
            for hasCache in [true, false] {
                let dataStore = DelayedReadDataStore(storage: hasCache ? ["client": cachedValue] : [:])
                var fetchCompletion: ((Result<FlagAssignmentsResponse, FlagsError>) -> Void)?
                var timeoutAction: (() -> Void)?
                var scheduledTimeout: TimeInterval?
                var timeoutCancelled = false
                @ReadWriteLock
                var results: [Result<Void, FlagsError>] = []
                let duplicateCompletion = XCTestExpectation(description: "initialization completed twice")
                duplicateCompletion.isInverted = true
                let repository = FlagsRepository(
                    clientName: "client",
                    flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in fetchCompletion = completion },
                    dateProvider: DateProviderMock(),
                    featureScope: FeatureScopeMock(dataStore: dataStore),
                    flagSelection: nil,
                    initializationTimeout: 5,
                    scheduleInitializationTimeout: { timeout, action in
                        scheduledTimeout = timeout
                        timeoutAction = action
                        return { timeoutCancelled = true }
                    }
                )
                defer {
                    dataStore.resumeRead()
                    dataStore.flush()
                    repository.flush()
                }
                wait(for: [dataStore.readStarted], timeout: 1)
                repository.setEvaluationContext(context) { result in
                    _results.mutate { $0.append(result) }
                    if results.count > 1 { duplicateCompletion.fulfill() }
                }
                if fetchFailsBeforeTimeout {
                    try XCTUnwrap(fetchCompletion)(.failure(.invalidResponse))
                }
                XCTAssertEqual(scheduledTimeout, 5)
                XCTAssertFalse(timeoutCancelled, "Waiting for disk must not cancel the initialization deadline")
                XCTAssertTrue(results.isEmpty)
                XCTAssertEqual(repository.state.currentState, .reconciling)

                // When the initialization deadline expires
                try XCTUnwrap(timeoutAction)()

                // Then initialization fails once without waiting for disk or the fetch
                XCTAssertEqual(results.count, 1)
                guard case .failure(.initializationTimedOut)? = results.first else {
                    XCTFail("Expected initializationTimedOut, got \(results)")
                    continue
                }
                XCTAssertEqual(repository.state.currentState, .error)
                let staleObserved = XCTestExpectation(description: "late matching cache becomes stale")
                let listener = ClosureFlagsStateListener { state in
                    if state == .stale { staleObserved.fulfill() }
                }
                repository.state.addListener(listener)
                defer { repository.state.removeListener(listener) }

                // When the cache read finishes and any pending fetch fails
                dataStore.resumeRead()
                dataStore.flush()
                if !fetchFailsBeforeTimeout {
                    try XCTUnwrap(fetchCompletion)(.failure(.invalidResponse))
                }

                // Then matching cache can become stale without completing initialization again
                if hasCache { wait(for: [staleObserved], timeout: 1) }
                wait(for: [duplicateCompletion], timeout: 0.2)
                XCTAssertEqual(results.count, 1)
                XCTAssertEqual(repository.state.currentState, hasCache ? .stale : .error)
                XCTAssertEqual(repository.flagAssignment(for: "cached") != nil, hasCache)
            }
        }
    }

    func testInitializationTimeoutCompletesWhenRepositoryIsReleased() throws {
        // Given
        var timeoutAction: (() -> Void)?
        var callbackResult: Result<Void, FlagsError>?
        var flagsRepository: FlagsRepository? = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, _ in },
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil,
            initializationTimeout: 2.5,
            scheduleInitializationTimeout: { _, action in
                timeoutAction = action
                return {}
            }
        )
        featureScope.dataStore.flush()
        flagsRepository?.setEvaluationContext(.mockAny()) { callbackResult = $0 }

        // When
        flagsRepository = nil
        try XCTUnwrap(timeoutAction)()

        // Then
        guard case .failure(.clientNotInitialized) = callbackResult else {
            return XCTFail("Expected client-not-initialized failure")
        }
    }

    func testInitializationTimeoutPublishesStaleForMatchingCachedContext() throws {
        // Given
        let context = FlagsEvaluationContext.mockAny()
        let cachedData = FlagsData(
            flags: ["cached": .mockAny()],
            context: context,
            date: .mockAny()
        )
        try featureScope.dataStoreMock.setValue(
            JSONEncoder().encode(cachedData),
            forKey: .mockAny()
        )
        var timeoutAction: (() -> Void)?
        var callbackResult: Result<Void, FlagsError>?
        var stateAtTimeoutCallback: FlagsClientState?
        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, _ in },
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil,
            initializationTimeout: 2.5,
            scheduleInitializationTimeout: { _, action in
                timeoutAction = action
                return {}
            }
        )
        featureScope.dataStore.flush()

        flagsRepository.setEvaluationContext(context) { result in
            stateAtTimeoutCallback = flagsRepository.state.currentState
            callbackResult = result
        }

        // When
        try XCTUnwrap(timeoutAction)()

        // Then
        guard case .failure(.initializationTimedOut) = callbackResult else {
            return XCTFail("Expected initialization timeout")
        }
        XCTAssertEqual(stateAtTimeoutCallback, .stale)
        XCTAssertEqual(flagsRepository.state.currentState, .stale)
        XCTAssertNotNil(flagsRepository.flagAssignment(for: "cached"))
    }

    func testInitializationTimeoutDoesNotEvaluateCachedAssignmentsFromAnotherContext() throws {
        // Given
        let cachedContext = FlagsEvaluationContext(targetingKey: "user-A")
        let requestedContext = FlagsEvaluationContext(targetingKey: "user-B")
        let cachedAssignment = FlagAssignment(
            allocationKey: "allocation",
            variationKey: "enabled",
            variation: .boolean(true),
            reason: "TARGETING_MATCH",
            doLog: true
        )
        let cachedData = FlagsData(
            flags: ["promotion": cachedAssignment],
            context: cachedContext,
            date: .mockAny()
        )
        try featureScope.dataStoreMock.setValue(
            JSONEncoder().encode(cachedData),
            forKey: .mockAny()
        )
        var fetchCompletion: ((Result<FlagAssignmentsResponse, FlagsError>) -> Void)?
        var timeoutAction: (() -> Void)?
        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                fetchCompletion = completion
            },
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil,
            initializationTimeout: 2.5,
            scheduleInitializationTimeout: { _, action in
                timeoutAction = action
                return {}
            }
        )
        let exposureLogger = ExposureLoggerMock()
        let client = FlagsClient(
            repository: flagsRepository,
            exposureLogger: exposureLogger,
            evaluationLogger: EvaluationLoggerMock(),
            rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
        )
        featureScope.dataStore.flush()
        XCTAssertEqual(flagsRepository.context, cachedContext)

        // When
        client.setEvaluationContext(requestedContext) { _ in }
        try XCTUnwrap(timeoutAction)()
        let details = client.getBooleanDetails(key: "promotion", defaultValue: false)

        // Then
        XCTAssertFalse(details.value)
        XCTAssertEqual(details.error, .providerNotReady)
        XCTAssertNil(flagsRepository.context)
        XCTAssertNil(flagsRepository.flagAssignment(for: "promotion"))
        XCTAssertNil(flagsRepository.flagAssignments())
        XCTAssertTrue(exposureLogger.logExposureCalls.isEmpty)

        // When a late response finishes the same request
        try XCTUnwrap(fetchCompletion)(.success(.init(flags: ["promotion": .mockRandom()])))

        // Then the requested context becomes readable
        XCTAssertEqual(flagsRepository.context, requestedContext)
        XCTAssertNotNil(flagsRepository.flagAssignment(for: "promotion"))
    }

    func testInitializationTimeoutDoesNotReplaceStateFromANewerRequest() throws {
        for expectedState: FlagsClientState in [.reconciling, .ready, .error, .notReady] {
            // Given
            let featureScope = FeatureScopeMock()
            var fetchCompletions: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
            var timeoutAction: (() -> Void)?
            var firstResult: Result<Void, FlagsError>?
            let flagsRepository = FlagsRepository(
                clientName: .mockAny(),
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                    fetchCompletions.append(completion)
                },
                dateProvider: DateProviderMock(),
                featureScope: featureScope,
                flagSelection: nil,
                initializationTimeout: 2.5,
                scheduleInitializationTimeout: { _, action in
                    timeoutAction = action
                    return {}
                }
            )
            featureScope.dataStore.flush()
            defer { flagsRepository.flush() }

            flagsRepository.setEvaluationContext(.mockAny()) { firstResult = $0 }
            flagsRepository.setEvaluationContext(.mockRandom()) { _ in }
            XCTAssertEqual(fetchCompletions.count, 2)

            // When
            switch expectedState {
            case .ready: fetchCompletions[1](.success(.init(flags: ["newer": .mockAny()])))
            case .error: fetchCompletions[1](.failure(.invalidResponse))
            case .notReady: flagsRepository.reset()
            default: break
            }
            XCTAssertEqual(flagsRepository.state.currentState, expectedState)
            try XCTUnwrap(timeoutAction)()

            // Then
            guard case .failure(.initializationTimedOut) = firstResult else {
                return XCTFail("Expected the first request to time out")
            }
            XCTAssertEqual(flagsRepository.state.currentState, expectedState)
        }
    }

    func testInitializationSuccessDeliversCompletionBeforeReadyListeners() throws {
        // Given
        let dateProvider = PausingDateProvider()
        var fetchCompletion: ((Result<FlagAssignmentsResponse, FlagsError>) -> Void)?
        var timeoutAction: (() -> Void)?
        var callbackResult: Result<Void, FlagsError>?
        var callbackWasDeliveredBeforeReadyListener = false
        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                fetchCompletion = completion
            },
            dateProvider: dateProvider,
            featureScope: featureScope,
            flagSelection: nil,
            initializationTimeout: 2.5,
            scheduleInitializationTimeout: { _, action in
                timeoutAction = action
                return {}
            }
        )
        featureScope.dataStore.flush()
        let listener = ClosureFlagsStateListener { state in
            if state == .ready {
                callbackWasDeliveredBeforeReadyListener = callbackResult != nil
                timeoutAction?()
            }
        }
        flagsRepository.state.addListener(listener)
        flagsRepository.setEvaluationContext(.mockAny()) { callbackResult = $0 }

        // When
        let completeFetch = try XCTUnwrap(fetchCompletion)
        let fetchFinished = DispatchGroup()
        fetchFinished.enter()
        defer {
            dateProvider.resume.signal()
            XCTAssertEqual(fetchFinished.wait(timeout: .now() + 2), .success)
            flagsRepository.flush()
        }
        DispatchQueue.global().async {
            completeFetch(.success(.init(flags: [:])))
            fetchFinished.leave()
        }
        XCTAssertEqual(dateProvider.started.wait(timeout: .now() + 2), .success)
        // A received success must claim completion before assignment processing can delay it.
        try XCTUnwrap(timeoutAction)()
        XCTAssertNil(callbackResult)
        dateProvider.resume.signal()
        XCTAssertEqual(fetchFinished.wait(timeout: .now() + 2), .success)

        // Then
        XCTAssertTrue(callbackWasDeliveredBeforeReadyListener)
        XCTAssertNoThrow(try XCTUnwrap(callbackResult).get())
        XCTAssertEqual(flagsRepository.state.currentState, .ready)
    }

    func testLaterContextUpdate_deliversTerminalStateListenersBeforeCompletion() {
        for succeeds in [true, false] {
            let featureScope = FeatureScopeMock()
            var completions: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
            var events: [String] = []
            let repository = makeRepository(
                dataStore: featureScope.dataStore,
                fetcher: FlagAssignmentsFetcherMock { _, completion in completions.append(completion) },
                initializationTimeout: nil
            )
            featureScope.dataStore.flush()
            defer { repository.flush() }
            repository.setEvaluationContext(FlagsEvaluationContext(targetingKey: "user-A")) { _ in }
            completions[0](.success(.init(flags: [:])))
            let expectedState: FlagsClientState = succeeds ? .ready : .error
            let listener = ClosureFlagsStateListener { state in
                if state == expectedState { events.append("listener") }
            }
            repository.state.addListener(listener)
            events.removeAll()

            repository.setEvaluationContext(FlagsEvaluationContext(targetingKey: "user-B")) { _ in
                events.append("completion")
            }
            completions[1](succeeds ? .success(.init(flags: [:])) : .failure(.invalidResponse))

            XCTAssertEqual(events, ["listener", "completion"])
            XCTAssertEqual(repository.state.currentState, expectedState)
        }
    }

    func testInitializationFailureClaimsCompletionBeforeStateListeners() throws {
        for hasCache in [false, true] {
            // Given
            let featureScope = FeatureScopeMock()
            let context = FlagsEvaluationContext.mockAny()
            let expectedState: FlagsClientState = hasCache ? .stale : .error
            if hasCache {
                let cachedData = FlagsData(flags: ["cached": .mockAny()], context: context, date: .mockAny())
                try featureScope.dataStoreMock.setValue(JSONEncoder().encode(cachedData), forKey: .mockAny())
            }
            var fetchCompletion: ((Result<FlagAssignmentsResponse, FlagsError>) -> Void)?
            var timeoutAction: (() -> Void)?
            var timeoutCancellationCount = 0
            var callbackResults: [Result<Void, FlagsError>] = []
            var stateAtCompletion: FlagsClientState?
            var callbackWasDeliveredBeforeListener = false
            let flagsRepository = FlagsRepository(
                clientName: .mockAny(),
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                    fetchCompletion = completion
                },
                dateProvider: DateProviderMock(),
                featureScope: featureScope,
                flagSelection: nil,
                initializationTimeout: 2.5,
                scheduleInitializationTimeout: { _, action in
                    timeoutAction = action
                    return { timeoutCancellationCount += 1 }
                }
            )
            featureScope.dataStore.flush()
            let listener = ClosureFlagsStateListener { state in
                if state == expectedState {
                    callbackWasDeliveredBeforeListener = !callbackResults.isEmpty
                    timeoutAction?()
                }
            }
            flagsRepository.state.addListener(listener)
            flagsRepository.setEvaluationContext(context) {
                stateAtCompletion = flagsRepository.state.currentState
                callbackResults.append($0)
            }

            // When
            try XCTUnwrap(fetchCompletion)(.failure(.networkError(URLError(.notConnectedToInternet))))

            // Then
            XCTAssertTrue(callbackWasDeliveredBeforeListener)
            XCTAssertEqual(callbackResults.count, 1)
            XCTAssertEqual(timeoutCancellationCount, 1)
            XCTAssertEqual(stateAtCompletion, expectedState)
            XCTAssertEqual(flagsRepository.state.currentState, expectedState)
            guard case .failure(.networkError(let error)) = try XCTUnwrap(callbackResults.first) else {
                return XCTFail("Expected the network error, not an initialization timeout")
            }
            XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet)
        }
    }

    func testInitializationTimeoutCompletesBeforeErrorListeners() throws {
        // Given
        var timeoutAction: (() -> Void)?
        var callbackResult: Result<Void, FlagsError>?
        var callbackWasDeliveredBeforeErrorListener = false
        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, _ in },
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil,
            initializationTimeout: 2.5,
            scheduleInitializationTimeout: { _, action in
                timeoutAction = action
                return {}
            }
        )
        featureScope.dataStore.flush()
        let listener = ClosureFlagsStateListener { state in
            if state == .error {
                callbackWasDeliveredBeforeErrorListener = callbackResult != nil
            }
        }
        flagsRepository.state.addListener(listener)
        flagsRepository.setEvaluationContext(.mockAny()) { callbackResult = $0 }

        // When
        try XCTUnwrap(timeoutAction)()

        // Then
        XCTAssertTrue(callbackWasDeliveredBeforeErrorListener)
        guard case .failure(.initializationTimedOut) = callbackResult else {
            return XCTFail("Expected initialization timeout")
        }
    }

    func testNonPositiveOrNonFiniteInitializationTimeoutDisablesTimeout() throws {
        let disabledTimeouts: [TimeInterval] = [0, -1, .nan, .infinity, -.infinity]

        for timeout in disabledTimeouts {
            // Given
            let featureScope = FeatureScopeMock()
            var scheduledTimeoutCount = 0
            var callbackResult: Result<Void, FlagsError>?
            let flagsRepository = FlagsRepository(
                clientName: .mockAny(),
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                    completion(.success(.init(flags: [:])))
                },
                dateProvider: DateProviderMock(),
                featureScope: featureScope,
                flagSelection: nil,
                initializationTimeout: timeout,
                scheduleInitializationTimeout: { _, _ in
                    scheduledTimeoutCount += 1
                    return {}
                }
            )
            featureScope.dataStore.flush()

            // When
            flagsRepository.setEvaluationContext(.mockAny()) { callbackResult = $0 }

            // Then
            XCTAssertEqual(scheduledTimeoutCount, 0, "Unexpected timer for \(timeout)")
            XCTAssertNoThrow(try XCTUnwrap(callbackResult).get())
            XCTAssertEqual(flagsRepository.state.currentState, .ready)
        }
    }

    func testInitializationCompletionCancelsTimeout() throws {
        // Given
        var timeoutAction: (() -> Void)?
        var timeoutCancellationCount = 0
        var callbackCount = 0
        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                completion(.success(.init(flags: [:])))
            },
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil,
            initializationTimeout: 2.5,
            scheduleInitializationTimeout: { _, action in
                timeoutAction = action
                return { timeoutCancellationCount += 1 }
            }
        )

        // When
        flagsRepository.setEvaluationContext(.mockAny()) { _ in callbackCount += 1 }
        try XCTUnwrap(timeoutAction)()

        // Then
        XCTAssertEqual(timeoutCancellationCount, 1)
        XCTAssertEqual(callbackCount, 1)
        XCTAssertEqual(flagsRepository.state.currentState, .ready)
    }

    func testInitializationTimeoutOnlyAppliesToFirstContext() {
        // Given
        var scheduledTimeoutCount = 0
        var callbackCount = 0
        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                completion(.success(.init(flags: [:])))
            },
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil,
            initializationTimeout: 2.5,
            scheduleInitializationTimeout: { _, _ in
                scheduledTimeoutCount += 1
                return {}
            }
        )

        // When
        flagsRepository.setEvaluationContext(.mockAny()) { _ in callbackCount += 1 }
        flagsRepository.setEvaluationContext(.mockRandom()) { _ in callbackCount += 1 }

        // Then
        XCTAssertEqual(scheduledTimeoutCount, 1)
        XCTAssertEqual(callbackCount, 2)
    }

    func testInitializationTimeoutDefaultsToFiveSeconds() {
        // Given
        var scheduledTimeoutCount = 0
        var scheduledTimeout: TimeInterval?
        var callbackCount = 0
        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                completion(.success(.init(flags: [:])))
            },
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil,
            scheduleInitializationTimeout: { timeout, _ in
                scheduledTimeoutCount += 1
                scheduledTimeout = timeout
                return {}
            }
        )

        // When
        flagsRepository.setEvaluationContext(.mockAny()) { _ in callbackCount += 1 }

        // Then
        XCTAssertEqual(scheduledTimeoutCount, 1)
        XCTAssertEqual(scheduledTimeout, 5)
        XCTAssertEqual(callbackCount, 1)
        XCTAssertEqual(flagsRepository.state.currentState, .ready)
    }

    func testInitializationTimeoutDeadlineDoesNotUsePlatformIntWidth() {
        // Given
        let start = DispatchTime(uptimeNanoseconds: 1_000_000_000)

        // When
        let deadline = FlagsRepository.initializationTimeoutDeadline(after: 5, from: start)
        let delay = deadline.uptimeNanoseconds - start.uptimeNanoseconds

        // Then
        XCTAssertEqual(delay, 5_000_000_000)
        XCTAssertGreaterThan(delay, UInt64(Int32.max))
    }

    // MARK: - State Transitions

    func testStateTransitionsToReadyOnSuccess() {
        // Given
        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                completion(.success(.init(flags: ["test": .mockAny()])))
            },
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil
        )
        XCTAssertEqual(flagsRepository.state.currentState, .notReady)
        let completed = expectation(description: "completed")

        // When
        flagsRepository.setEvaluationContext(.mockAny()) { _ in
            completed.fulfill()
        }

        // Then
        waitForExpectations(timeout: 0)
        XCTAssertEqual(flagsRepository.state.currentState, .ready)
    }

    func testStateTransitionsToErrorOnFailureWithNoCache() {
        // Given
        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                completion(.failure(.networkError(URLError(.notConnectedToInternet))))
            },
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil
        )
        XCTAssertEqual(flagsRepository.state.currentState, .notReady)
        let completed = expectation(description: "completed")

        // When
        flagsRepository.setEvaluationContext(.mockAny()) { _ in
            completed.fulfill()
        }

        // Then
        waitForExpectations(timeout: 0)
        XCTAssertEqual(flagsRepository.state.currentState, .error)
    }

    func testStateTransitionsToStaleOnFailureWithCache() {
        // Given — first set context successfully to populate cache
        let fetcherMock = FlagAssignmentsFetcherMock { _, completion in
            completion(.success(.init(flags: ["test": .mockAny()])))
        }
        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: fetcherMock,
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil
        )
        let firstCompleted = expectation(description: "first completed")
        flagsRepository.setEvaluationContext(.mockAny()) { _ in
            firstCompleted.fulfill()
        }
        waitForExpectations(timeout: 0)
        XCTAssertEqual(flagsRepository.state.currentState, .ready)

        // Given — now make the fetcher fail
        fetcherMock.flagAssignmentsStub = { _, completion in
            completion(.failure(.networkError(URLError(.notConnectedToInternet))))
        }
        let secondCompleted = expectation(description: "second completed")

        // When
        flagsRepository.setEvaluationContext(.mockAny()) { _ in
            secondCompleted.fulfill()
        }

        // Then
        waitForExpectations(timeout: 0)
        XCTAssertEqual(flagsRepository.state.currentState, .stale)
        // Cached flags should still be available
        XCTAssertNotNil(flagsRepository.flagAssignment(for: "test"))
    }

    func testStateTransitionsToReconcilingDuringFetch() {
        // Given
        var capturedCompletion: ((Result<FlagAssignmentsResponse, FlagsError>) -> Void)?
        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                capturedCompletion = completion
            },
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil
        )
        XCTAssertEqual(flagsRepository.state.currentState, .notReady)

        // When — start the fetch (but don't complete it)
        flagsRepository.setEvaluationContext(.mockAny()) { _ in }

        // Then — state should be reconciling while fetch is in progress
        XCTAssertEqual(flagsRepository.state.currentState, .reconciling)

        // Complete the fetch
        capturedCompletion?(.success(.init(flags: ["test": .mockAny()])))
        XCTAssertEqual(flagsRepository.state.currentState, .ready)
    }

    func testResetTransitionsToNotReady() {
        // Given — set context to reach ready state
        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                completion(.success(.init(flags: ["test": .mockAny()])))
            },
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil
        )
        let completed = expectation(description: "completed")
        flagsRepository.setEvaluationContext(.mockAny()) { _ in
            completed.fulfill()
        }
        waitForExpectations(timeout: 0)
        XCTAssertEqual(flagsRepository.state.currentState, .ready)

        // When
        flagsRepository.reset()

        // Then
        XCTAssertEqual(flagsRepository.state.currentState, .notReady)
    }

    func testStateTransitionsToStaleOnFailureWithDiskCache() throws {
        // Given — pre-populate the data store with cached flags, using an async
        // data store that delays the callback to simulate production behavior
        // where the disk read may not complete before setEvaluationContext is called.
        let cachedData = FlagsData(
            flags: ["cached": .mockAny()],
            context: .mockAny(),
            date: .mockAny()
        )
        let asyncStore = DataStoreAsyncMock()
        try asyncStore.setValue(
            JSONEncoder().encode(cachedData),
            forKey: .mockAny()
        )
        let asyncFeatureScope = FeatureScopeMock(dataStore: asyncStore)

        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                completion(.failure(.networkError(URLError(.notConnectedToInternet))))
            },
            dateProvider: DateProviderMock(),
            featureScope: asyncFeatureScope,
            flagSelection: nil
        )

        // When — call setEvaluationContext while the disk read may still be in-flight.
        // The repository waits for the disk read before deciding stale vs error on failure.
        let completed = expectation(description: "completed")
        flagsRepository.setEvaluationContext(.mockAny()) { _ in
            completed.fulfill()
        }

        // Then — should be .stale (not .error) because cached flags exist on disk
        waitForExpectations(timeout: 1)
        XCTAssertEqual(flagsRepository.state.currentState, .stale)
        XCTAssertEqual(flagsRepository.flagAssignment(for: "cached")?.reason, "CACHED")
    }

    func testStateTransitionsToErrorOnFailureWithMismatchedCachedContext() {
        // Given — first set context successfully to populate cache with context A
        let contextA = FlagsEvaluationContext(targetingKey: "user-A", attributes: [:])
        let contextB = FlagsEvaluationContext(targetingKey: "user-B", attributes: [:])

        let fetcherMock = FlagAssignmentsFetcherMock { _, completion in
            completion(.success(.init(flags: ["test": .mockAny()])))
        }
        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: fetcherMock,
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil
        )
        let firstCompleted = expectation(description: "first completed")
        flagsRepository.setEvaluationContext(contextA) { _ in
            firstCompleted.fulfill()
        }
        waitForExpectations(timeout: 0)
        XCTAssertEqual(flagsRepository.state.currentState, .ready)

        // Given — now make the fetcher fail and request a DIFFERENT context
        fetcherMock.flagAssignmentsStub = { _, completion in
            completion(.failure(.networkError(URLError(.notConnectedToInternet))))
        }
        let secondCompleted = expectation(description: "second completed")

        // When — set context B (different from cached context A)
        flagsRepository.setEvaluationContext(contextB) { _ in
            secondCompleted.fulfill()
        }

        // Then — should be .error (not .stale) because cached context A != requested context B
        // This prevents serving user A's flags to user B
        waitForExpectations(timeout: 0)
        XCTAssertEqual(flagsRepository.state.currentState, .error)
    }

    func testStateRecoveryFromStaleToReady() {
        // Given — first succeed, then fail (stale), then succeed again
        let fetcherMock = FlagAssignmentsFetcherMock { _, completion in
            completion(.success(.init(flags: ["test": .mockAny()])))
        }
        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: fetcherMock,
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil
        )

        // Reach ready state
        let first = expectation(description: "first")
        flagsRepository.setEvaluationContext(.mockAny()) { _ in first.fulfill() }
        waitForExpectations(timeout: 0)
        XCTAssertEqual(flagsRepository.state.currentState, .ready)

        // Reach stale state
        fetcherMock.flagAssignmentsStub = { _, completion in
            completion(.failure(.networkError(URLError(.timedOut))))
        }
        let second = expectation(description: "second")
        flagsRepository.setEvaluationContext(.mockAny()) { _ in second.fulfill() }
        waitForExpectations(timeout: 0)
        XCTAssertEqual(flagsRepository.state.currentState, .stale)

        // Recover to ready
        fetcherMock.flagAssignmentsStub = { _, completion in
            completion(.success(.init(flags: ["test": .mockAny()])))
        }
        let third = expectation(description: "third")
        flagsRepository.setEvaluationContext(.mockAny()) { _ in third.fulfill() }
        waitForExpectations(timeout: 0)
        XCTAssertEqual(flagsRepository.state.currentState, .ready)
    }

    // MARK: - Overlapping Requests

    func testOverlappingContextUpdates_whenSuccessPublicationIsDelayed_preservesNewerState() {
        for expectedState: FlagsClientState in [.reconciling, .error, .ready, .notReady] {
            // Given A's success paused after applying assignments but before notifying listeners
            let featureScope = FeatureScopeMock()
            let successApplied = DispatchSemaphore(value: 0)
            let resumePublication = DispatchSemaphore(value: 0)
            var completions: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
            let repository = FlagsRepository(
                clientName: "client",
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                    completions.append(completion)
                },
                dateProvider: DateProviderMock(),
                featureScope: featureScope,
                flagSelection: nil,
                initializationTimeout: 5,
                scheduleInitializationTimeout: { _, _ in {} }
            )
            featureScope.dataStore.flush()
            @ReadWriteLock
            var states: [FlagsClientState] = []
            let listener = ClosureFlagsStateListener { state in _states.mutate { $0.append(state) } }
            repository.state.addListener(listener)
            let olderFinished = DispatchGroup()
            olderFinished.enter()
            defer {
                resumePublication.signal()
                XCTAssertEqual(olderFinished.wait(timeout: .now() + 2), .success)
                repository.flush()
            }

            repository.setEvaluationContext(FlagsEvaluationContext(targetingKey: "user-A")) { result in
                if case .failure(let error) = result {
                    XCTFail("Expected success, got \(error)")
                }
                // Pause after applying A's assignments but before notifying its listeners.
                successApplied.signal()
                resumePublication.wait()
            }
            let olderCompletion = completions[0]
            DispatchQueue.global().async {
                olderCompletion(.success(.init(flags: ["old": .mockAny()])))
                olderFinished.leave()
            }
            XCTAssertEqual(successApplied.wait(timeout: .now() + 2), .success)

            // When a newer context update or reset changes the state
            let newerContext = FlagsEvaluationContext(targetingKey: "user-B")
            repository.setEvaluationContext(newerContext) { _ in }
            switch expectedState {
            case .error: completions[1](.failure(.invalidResponse))
            case .ready: completions[1](.success(.init(flags: ["new": .mockAny()])))
            case .notReady: repository.reset()
            default: break
            }

            // Then the newer state is visible before A resumes
            XCTAssertEqual(repository.state.currentState, expectedState)
            let statesBeforeResuming = states

            // When A resumes listener notification
            resumePublication.signal()
            XCTAssertEqual(olderFinished.wait(timeout: .now() + 2), .success)

            // Then it cannot overwrite the newer state or deliver its superseded notification
            XCTAssertEqual(repository.state.currentState, expectedState)
            XCTAssertEqual(states, statesBeforeResuming, "A must not deliver a superseded ready notification")
            if expectedState == .ready {
                XCTAssertEqual(repository.context, newerContext)
                XCTAssertNotNil(repository.flagAssignment(for: "new"))
            } else if expectedState != .reconciling {
                XCTAssertNil(repository.flagAssignments())
            }
        }
    }

    func testOverlappingContextUpdates_whenResultDeliveryIsReordered_preservesNewerSuccess() throws {
        // Given overlapping requests for A and B with controllable result delivery
        let dateProvider = PausingDateProvider()
        let requested = expectation(description: "both requests started")
        requested.expectedFulfillmentCount = 2
        @ReadWriteLock
        var networkCompletions: [(Result<(Data, HTTPURLResponse), Error>) -> Void] = []
        let fetcher = FlagAssignmentsFetcher(
            customEndpoint: nil,
            customHeaders: nil,
            flagSelection: nil,
            featureScope: featureScope,
            fetch: { _, completion in
                _networkCompletions.mutate { $0.append(completion) }
                requested.fulfill()
            }
        )
        let repository = FlagsRepository(
            clientName: "client",
            flagAssignmentsFetcher: fetcher,
            dateProvider: dateProvider,
            featureScope: featureScope,
            flagSelection: nil,
            initializationTimeout: nil
        )
        featureScope.dataStore.flush()
        let contextA = FlagsEvaluationContext(targetingKey: "user-A")
        let contextB = FlagsEvaluationContext(targetingKey: "user-B")
        let finished = DispatchGroup()
        let secondFinished = DispatchSemaphore(value: 0)
        finished.enter()
        finished.enter()
        defer {
            dateProvider.resume.signal()
            _ = finished.wait(timeout: .now() + 2)
            repository.flush()
        }
        repository.setEvaluationContext(contextA) { result in
            if case .failure(let error) = result {
                XCTFail("Expected success, got \(error)")
            }
            finished.leave()
        }
        repository.setEvaluationContext(contextB) { result in
            if case .failure(let error) = result {
                XCTFail("Expected success, got \(error)")
            }
            secondFinished.signal()
            finished.leave()
        }
        wait(for: [requested], timeout: 1)

        let completions = networkCompletions
        XCTAssertEqual(completions.count, 2)
        guard completions.count == 2 else {
            return
        }

        // When A's success processing is paused and B's success arrives
        completions[0](.success((.mockAnyFlagAssignmentsResponse(), .mockAny())))
        XCTAssertEqual(dateProvider.started.wait(timeout: .now() + 1), .success)
        completions[1](.success((.mockAnyFlagAssignmentsResponse(), .mockAny())))

        // Then B completes without waiting for A
        XCTAssertEqual(secondFinished.wait(timeout: .now() + 1), .success)

        // When A resumes
        dateProvider.resume.signal()
        XCTAssertEqual(finished.wait(timeout: .now() + 1), .success)

        // Then B's ready state and persisted context remain authoritative
        XCTAssertEqual(repository.context, contextB)
        XCTAssertEqual(repository.state.currentState, .ready)

        repository.flush()
        featureScope.dataStore.flush()
        let persisted = try XCTUnwrap(featureScope.dataStoreMock.storage["client"]?.data())
        XCTAssertEqual(try JSONDecoder().decode(FlagsData.self, from: persisted).context, contextB)
    }

    func testOverlappingContextUpdates_whenSuccessesArriveInEitherOrder_preservesNewerFlags() {
        for responseOrder in [[0, 1], [1, 0]] {
            let featureScope = FeatureScopeMock()
            var completions: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
            let repository = makeRepository(
                dataStore: featureScope.dataStore,
                fetcher: FlagAssignmentsFetcherMock { _, completion in completions.append(completion) },
                initializationTimeout: nil
            )
            featureScope.dataStore.flush()
            defer { repository.flush() }
            let olderContext = FlagsEvaluationContext(targetingKey: "user-A")
            let newerContext = FlagsEvaluationContext(targetingKey: "user-B")
            var callbackCounts = [0, 0]
            for (index, context) in [olderContext, newerContext].enumerated() {
                repository.setEvaluationContext(context) { result in
                    if case .failure(let error) = result {
                        XCTFail("Expected the original success, got \(error)")
                    }
                    callbackCounts[index] += 1
                }
            }

            for index in responseOrder {
                completions[index](.success(.init(flags: [index == 0 ? "old" : "new": .mockAny()])))

                if index == 0 && responseOrder[0] == 0 {
                    XCTAssertEqual(callbackCounts, [1, 0])
                    XCTAssertEqual(repository.state.currentState, .reconciling)
                    XCTAssertNil(repository.context)
                    XCTAssertNil(repository.flagAssignments())
                    repository.flush()
                    featureScope.dataStore.flush()
                    XCTAssertNil(featureScope.dataStoreMock.storage["client"]?.data())
                }
            }

            XCTAssertEqual(callbackCounts, [1, 1])
            XCTAssertEqual(repository.context, newerContext)
            XCTAssertEqual(repository.state.currentState, .ready)
            XCTAssertNotNil(repository.flagAssignment(for: "new"))
            XCTAssertNil(repository.flagAssignment(for: "old"))
        }
    }

    func testOverlappingContextUpdates_withSameContext_preservesFreshSuccess() throws {
        for (mode, attributes, policy) in try overlappingContextScenarios() {
            for latestSucceeds in [false, true] {
                for responseOrder in [[0, 1], [1, 0]] {
                    let featureScope = FeatureScopeMock()
                    var completions: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
                    let repository = makeRepository(
                        dataStore: featureScope.dataStore,
                        fetcher: FlagAssignmentsFetcherMock { _, completion in completions.append(completion) },
                        initializationTimeout: nil,
                        experimentationOptOutMode: mode
                    )
                    featureScope.dataStore.flush()
                    defer { repository.flush() }
                    let context = FlagsEvaluationContext(targetingKey: "user-A", attributes: attributes)
                    var callbackCounts = [0, 0]
                    for index in 0..<2 {
                        repository.setEvaluationContext(context) { result in
                            XCTAssertEqual((try? result.get()) != nil, index == 0 || latestSucceeds)
                            callbackCounts[index] += 1
                        }
                    }
                    let results: [Result<FlagAssignmentsResponse, FlagsError>] = [
                        .success(.init(
                            flags: ["older": .mockAny()],
                            experimentationOptOut: policy == .immediate ? true : nil,
                            experimentationOptOutMode: policy?.wireMode,
                            experimentationOptOutAt: policy == nil ? nil : "2026-10-21T12:00:00Z"
                        )),
                        latestSucceeds ? .success(.init(
                            flags: ["newer": .mockAny()],
                            experimentationOptOut: policy == .immediate ? true : nil,
                            experimentationOptOutMode: policy?.wireMode,
                            experimentationOptOutAt: policy == nil ? nil : "2026-10-21T12:00:00Z"
                        )) : .failure(.invalidResponse)
                    ]

                    for index in responseOrder {
                        completions[index](results[index])
                    }

                    XCTAssertEqual(callbackCounts, [1, 1])
                    XCTAssertEqual(repository.state.currentState, .ready)
                    XCTAssertEqual(repository.context, context)
                    XCTAssertEqual(Set(repository.flagAssignments()?.keys ?? [:].keys), [latestSucceeds ? "newer" : "older"])
                }
            }
        }
    }

    func testOverlappingContextUpdates_withSameContext_afterReset_rejectsEarlierSuccess() throws {
        for (mode, attributes, policy) in try overlappingContextScenarios() {
            let featureScope = FeatureScopeMock()
            var completions: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
            let repository = makeRepository(
                dataStore: featureScope.dataStore,
                fetcher: FlagAssignmentsFetcherMock { _, completion in completions.append(completion) },
                initializationTimeout: nil,
                experimentationOptOutMode: mode
            )
            featureScope.dataStore.flush()
            defer { repository.flush() }
            let context = FlagsEvaluationContext(targetingKey: "user-A", attributes: attributes)
            repository.setEvaluationContext(context) { _ in }
            repository.reset()
            repository.setEvaluationContext(context) { _ in }

            completions[0](.success(.init(
                flags: ["old": .mockAny()],
                experimentationOptOut: policy == .immediate ? true : nil,
                experimentationOptOutMode: policy?.wireMode,
                experimentationOptOutAt: policy == nil ? nil : "2026-10-21T12:00:00Z"
            )))

            XCTAssertEqual(repository.state.currentState, .reconciling)
            XCTAssertNil(repository.flagAssignments())
            completions[1](.success(.init(
                flags: ["new": .mockAny()],
                experimentationOptOut: policy == .immediate ? true : nil,
                experimentationOptOutMode: policy?.wireMode,
                experimentationOptOutAt: policy == nil ? nil : "2026-10-21T12:00:00Z"
            )))
            XCTAssertEqual(repository.state.currentState, .ready)
            XCTAssertNotNil(repository.flagAssignment(for: "new"))
            XCTAssertNil(repository.flagAssignment(for: "old"))
        }
    }

    func testOverlappingContextUpdates_whenSupersededSuccessArrives_doesNotEndNewerReconciliation() {
        var completions: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
        let repository = makeRepository(
            dataStore: featureScope.dataStore,
            fetcher: FlagAssignmentsFetcherMock { _, completion in completions.append(completion) },
            initializationTimeout: nil
        )
        defer { repository.flush() }
        repository.setEvaluationContext(FlagsEvaluationContext(targetingKey: "user-A")) { _ in }
        let newerContext = FlagsEvaluationContext(targetingKey: "user-B")
        repository.setEvaluationContext(newerContext) { _ in }
        completions[1](.success(.init(flags: ["new": .mockAny()])))
        repository.setEvaluationContext(FlagsEvaluationContext(targetingKey: "user-C")) { _ in }

        completions[0](.success(.init(flags: ["old": .mockAny()])))

        XCTAssertEqual(repository.state.currentState, .reconciling)
        XCTAssertEqual(repository.context, newerContext)
        XCTAssertNotNil(repository.flagAssignment(for: "new"))
        XCTAssertNil(repository.flagAssignment(for: "old"))
        completions[2](.success(.init(flags: ["latest": .mockAny()])))
        XCTAssertEqual(repository.state.currentState, .ready)
        XCTAssertNotNil(repository.flagAssignment(for: "latest"))
    }

    func testSetEvaluationContext_whenSuccessArrivesAfterReset_doesNotRestoreFlags() {
        var fetchCompletion: ((Result<FlagAssignmentsResponse, FlagsError>) -> Void)?
        let repository = makeRepository(
            dataStore: featureScope.dataStore,
            fetcher: FlagAssignmentsFetcherMock { _, completion in fetchCompletion = completion },
            initializationTimeout: nil
        )
        var completed = false
        repository.setEvaluationContext(.mockAny()) { _ in completed = true }
        repository.reset()

        fetchCompletion?(.success(.init(flags: ["old": .mockAny()])))
        repository.flush()
        featureScope.dataStore.flush()

        XCTAssertTrue(completed)
        XCTAssertEqual(repository.state.currentState, .notReady)
        XCTAssertNil(repository.context)
        XCTAssertNil(repository.flagAssignments())
        XCTAssertNil(featureScope.dataStoreMock.storage["client"]?.data())
    }

    func testOverlappingContextUpdates_whenBothFail_onlyLatestContextCanUseCache() throws {
        let olderContext = FlagsEvaluationContext(targetingKey: "user-A")
        let newerContext = FlagsEvaluationContext(targetingKey: "user-B")
        let cachedContexts: [FlagsEvaluationContext?] = [olderContext, newerContext, nil]

        for cachedContext in cachedContexts {
            for responseOrder in [[0, 1], [1, 0]] {
                for delayCacheRead in [false, true] {
                    var storage: [String: DataStoreValueResult] = [:]
                    if let cachedContext {
                        let data = FlagsData(flags: ["cached": .mockAny()], context: cachedContext, date: .mockAny())
                        storage["client"] = .value(try JSONEncoder().encode(data), dataStoreDefaultKeyVersion)
                    }
                    let dataStore = DelayedReadDataStore(storage: storage)
                    var completions: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
                    let repository = makeRepository(
                        dataStore: dataStore,
                        fetcher: FlagAssignmentsFetcherMock { _, completion in completions.append(completion) },
                        initializationTimeout: nil
                    )
                    defer {
                        dataStore.resumeRead()
                        dataStore.flush()
                    }
                    wait(for: [dataStore.readStarted], timeout: 1)
                    if !delayCacheRead {
                        dataStore.resumeRead()
                        dataStore.flush()
                    }
                    let completed = expectation(description: "both failures completed")
                    completed.expectedFulfillmentCount = 2
                    @ReadWriteLock
                    var callbackCounts = [0, 0]
                    for (index, context) in [olderContext, newerContext].enumerated() {
                        repository.setEvaluationContext(context) { result in
                            guard case .failure(.invalidResponse) = result else {
                                return XCTFail("Expected the original fetch error, got \(result)")
                            }
                            _callbackCounts.mutate { $0[index] += 1 }
                            completed.fulfill()
                        }
                    }

                    for index in responseOrder {
                        completions[index](.failure(.invalidResponse))
                        if index == 0 && responseOrder[0] == 0 && !delayCacheRead {
                            XCTAssertEqual(callbackCounts, [1, 0])
                            XCTAssertEqual(repository.state.currentState, .reconciling)
                            XCTAssertEqual(repository.context, cachedContext == newerContext ? newerContext : nil)
                            XCTAssertEqual(repository.flagAssignment(for: "cached") != nil, cachedContext == newerContext)
                        }
                    }
                    dataStore.resumeRead()
                    dataStore.flush()
                    wait(for: [completed], timeout: 1)

                    let hasMatchingCache = cachedContext == newerContext
                    XCTAssertEqual(callbackCounts, [1, 1])
                    XCTAssertEqual(repository.state.currentState, hasMatchingCache ? .stale : .error)
                    XCTAssertEqual(repository.context, hasMatchingCache ? newerContext : nil)
                    XCTAssertEqual(repository.flagAssignment(for: "cached") != nil, hasMatchingCache)
                    XCTAssertEqual(repository.flagAssignments() != nil, hasMatchingCache)
                }
            }
        }
    }

    func testOverlappingContextUpdates_whenLatestRequestFails_olderSuccessCannotRestoreWrongContext() {
        for responseOrder in [[0, 1], [1, 0]] {
            let featureScope = FeatureScopeMock()
            var completions: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
            let repository = makeRepository(
                dataStore: featureScope.dataStore,
                fetcher: FlagAssignmentsFetcherMock { _, completion in completions.append(completion) },
                initializationTimeout: nil
            )
            featureScope.dataStore.flush()
            defer { repository.flush() }
            var callbackCounts = [0, 0]
            repository.setEvaluationContext(FlagsEvaluationContext(targetingKey: "user-A")) { result in
                if case .failure(let error) = result {
                    XCTFail("Expected the original success, got \(error)")
                }
                callbackCounts[0] += 1
            }
            repository.setEvaluationContext(FlagsEvaluationContext(targetingKey: "user-B")) { result in
                if case .success = result {
                    XCTFail("Expected the original fetch error")
                }
                callbackCounts[1] += 1
            }

            for index in responseOrder {
                completions[index](index == 0 ? .success(.init(flags: ["old": .mockAny()])) : .failure(.invalidResponse))
            }

            XCTAssertEqual(callbackCounts, [1, 1])
            XCTAssertEqual(repository.state.currentState, .error)
            XCTAssertNil(repository.context)
            XCTAssertNil(repository.flagAssignment(for: "old"))
            XCTAssertNil(repository.flagAssignments())
        }
    }

    func testOverlappingContextUpdates_laterSuccessShouldNotBeClearedByEarlierFailure() {
        // This test reproduces the race condition from Codex feedback #24:
        // 1. Request A starts (captures hadFlags = false)
        // 2. Request B starts and succeeds (writes flags)
        // 3. Request A fails (should NOT clear request B's flags)

        // Given — a fetcher that captures completions so we can control timing
        var capturedCompletions: [(context: FlagsEvaluationContext, completion: (Result<FlagAssignmentsResponse, FlagsError>) -> Void)] = []
        let fetcherMock = FlagAssignmentsFetcherMock { context, completion in
            capturedCompletions.append((context, completion))
        }

        let contextA = FlagsEvaluationContext(targetingKey: "user-A", attributes: [:])
        let contextB = FlagsEvaluationContext(targetingKey: "user-B", attributes: [:])
        let flagsForB: [String: FlagAssignment] = ["feature": .mockAny()]

        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: fetcherMock,
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil
        )

        let completedA = expectation(description: "request A completed")
        let completedB = expectation(description: "request B completed")

        // When — start request A (captures hadFlags = false)
        flagsRepository.setEvaluationContext(contextA) { _ in
            completedA.fulfill()
        }

        // When — start request B (also captures hadFlags = false)
        flagsRepository.setEvaluationContext(contextB) { _ in
            completedB.fulfill()
        }

        // Both requests should be in-flight
        XCTAssertEqual(capturedCompletions.count, 2)

        // When — request B completes successfully first (writes flags)
        capturedCompletions[1].completion(.success(.init(flags: flagsForB)))

        // When — request A fails after B succeeded
        capturedCompletions[0].completion(.failure(.networkError(URLError(.notConnectedToInternet))))

        waitForExpectations(timeout: 1)

        // Then — request B's flags should still be available
        // This is the key assertion: the later successful request's flags should NOT
        // be wiped out by the earlier failing request
        XCTAssertNotNil(
            flagsRepository.flagAssignment(for: "feature"),
            "Request B's flags should not be cleared by request A's failure"
        )
        XCTAssertEqual(flagsRepository.context, contextB, "Context should be from request B")
    }

    // MARK: - State-Before-Completion Ordering

    func testStateIsUpdatedBeforeCompletionOnSuccess() {
        // Given
        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                completion(.success(.init(flags: ["test": .mockAny()])))
            },
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil
        )
        let completed = expectation(description: "completed")

        // When
        var stateInCompletion: FlagsClientState?
        flagsRepository.setEvaluationContext(.mockAny()) { _ in
            stateInCompletion = flagsRepository.state.currentState
            completed.fulfill()
        }

        // Then — state must already be .ready when completion is called
        // (dd-openfeature-provider-swift depends on this ordering)
        waitForExpectations(timeout: 0)
        XCTAssertEqual(stateInCompletion, .ready)
    }

    func testStateIsUpdatedBeforeCompletionOnFailure() {
        // Given
        let flagsRepository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                completion(.failure(.networkError(URLError(.notConnectedToInternet))))
            },
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: nil
        )
        let completed = expectation(description: "completed")

        // When
        var stateInCompletion: FlagsClientState?
        flagsRepository.setEvaluationContext(.mockAny()) { _ in
            stateInCompletion = flagsRepository.state.currentState
            completed.fulfill()
        }

        // Then — state must already be .error when completion is called (no cached flags)
        // (dd-openfeature-provider-swift depends on this ordering)
        waitForExpectations(timeout: 0)
        XCTAssertEqual(stateInCompletion, .error)
    }

    // MARK: - Flag Selection

    func testCachedFlagsDataWithMatchingFlagSelectionIsLoaded() throws {
        // Given
        let selection = CanonicalFlagSelection(tags: ["mobile"], keyPatterns: ["checkout.*"])
        let cachedData = FlagsData(flags: ["flag": .mockAny()], context: .mockAny(), date: .mockAny(), flagSelection: selection)
        featureScope.flagsDataStore.setFlagsData(cachedData, forClientNamed: "cached")

        // When
        let repository = FlagsRepository(
            clientName: "cached",
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock(),
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: CanonicalFlagSelection(tags: ["mobile"], keyPatterns: ["checkout.*"])
        )
        featureScope.dataStore.flush()

        // Then
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        XCTAssertEqual(repository.context, .mockAny())
    }

    func testCachedFlagsDataWithDifferentFlagSelectionIsNotLoaded() throws {
        let mobile = CanonicalFlagSelection(tags: ["mobile"], keyPatterns: [])
        let cases: [(cached: CanonicalFlagSelection?, configured: CanonicalFlagSelection?)] = [
            (mobile, CanonicalFlagSelection(tags: ["web"], keyPatterns: [])),
            (mobile, CanonicalFlagSelection(tags: [], keyPatterns: ["mobile"])),
            (nil, mobile),
            (mobile, nil),
            (CanonicalFlagSelection(tags: ["caf\u{00E9}"], keyPatterns: []), CanonicalFlagSelection(tags: ["cafe\u{0301}"], keyPatterns: [])),
        ]

        for (cached, configured) in cases {
            // Given
            let scope = FeatureScopeMock()
            let cachedData = FlagsData(flags: ["flag": .mockAny()], context: .mockAny(), date: .mockAny(), flagSelection: cached)
            scope.flagsDataStore.setFlagsData(cachedData, forClientNamed: "cached")

            // When
            let repository = FlagsRepository(
                clientName: "cached",
                flagAssignmentsFetcher: FlagAssignmentsFetcherMock(),
                dateProvider: DateProviderMock(),
                featureScope: scope,
                flagSelection: configured
            )
            scope.dataStore.flush()

            // Then
            XCTAssertNil(repository.flagAssignment(for: "flag"), "cached: \(String(describing: cached)), configured: \(String(describing: configured))")
            XCTAssertNil(repository.flagAssignments())
            XCTAssertNil(repository.context)
        }
    }

    func testFlagSelectionMatchingNothingIsReadyWithoutFlags() throws {
        // Given
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }
        let fetcher = FlagAssignmentsFetcherMock { _, completion in
            completion(.success(.init(flags: [:])))
        }
        let repository = FlagsRepository(
            clientName: .mockAny(),
            flagAssignmentsFetcher: fetcher,
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: CanonicalFlagSelection(tags: ["no-such-tag"], keyPatterns: [])
        )
        featureScope.dataStore.flush()
        let client = FlagsClient(
            repository: repository,
            exposureLogger: ExposureLoggerMock(),
            evaluationLogger: EvaluationLoggerMock(),
            rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
        )
        let completed = expectation(description: "completed")
        var capturedResult: Result<Void, FlagsError>?

        // When
        client.setEvaluationContext(.mockAny()) { result in
            capturedResult = result
            completed.fulfill()
        }

        // Then
        waitForExpectations(timeout: 1)
        repository.flush()
        XCTAssertNoThrow(try XCTUnwrap(capturedResult).get())
        XCTAssertEqual(client.state.currentState, .ready)
        XCTAssertEqual(repository.flagAssignments(), [:])
        let details = client.getDetails(key: "checkout.enabled", defaultValue: false)
        XCTAssertFalse(details.value)
        XCTAssertEqual(details.error, .flagNotFound)
        XCTAssertTrue(dd.logger.recordedLogs.isEmpty)
        XCTAssertTrue(featureScope.telemetryMock.messages.isEmpty)

        // When a later fetch for the same context fails
        fetcher.flagAssignmentsStub = { _, completion in
            completion(.failure(.networkError(URLError(.notConnectedToInternet))))
        }
        let failed = expectation(description: "failed")
        client.setEvaluationContext(.mockAny()) { _ in
            failed.fulfill()
        }

        // Then the empty configuration is still the loaded configuration for that context
        waitForExpectations(timeout: 1)
        XCTAssertEqual(client.state.currentState, .stale)
        XCTAssertEqual(repository.flagAssignments(), [:])
    }

    func testEqualCanonicalFlagSelectionsShareTheCachedSnapshot() throws {
        // Given
        let cached = try XCTUnwrap(CanonicalFlagSelection.make(from: .init(tags: [" checkout", "checkout"])).get())
        let configured = try XCTUnwrap(CanonicalFlagSelection.make(from: .init(tags: ["checkout"])).get())
        let cachedData = FlagsData(flags: ["flag": .mockAny()], context: .mockAny(), date: .mockAny(), flagSelection: cached)
        featureScope.flagsDataStore.setFlagsData(cachedData, forClientNamed: "cached")

        // When
        let repository = FlagsRepository(
            clientName: "cached",
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock(),
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: configured
        )
        featureScope.dataStore.flush()

        // Then
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        XCTAssertEqual(repository.context, .mockAny())
    }

    func testFetchedFlagsDataIsPersistedWithFlagSelection() throws {
        // Given
        let selection = CanonicalFlagSelection(tags: ["mobile"], keyPatterns: [])
        let repository = FlagsRepository(
            clientName: "persisted",
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in
                completion(.success(.init(flags: ["flag": .mockAny()])))
            },
            dateProvider: DateProviderMock(),
            featureScope: featureScope,
            flagSelection: selection
        )
        featureScope.dataStore.flush()
        let completed = expectation(description: "completed")

        // When
        repository.setEvaluationContext(.mockAny()) { _ in
            completed.fulfill()
        }

        // Then
        waitForExpectations(timeout: 1)
        repository.flush()
        featureScope.dataStore.flush()
        let persisted = try XCTUnwrap(featureScope.dataStoreMock.storage["persisted"]?.data(expectedVersion: 3))
        XCTAssertEqual(try JSONDecoder().decode(FlagsData.self, from: persisted).flagSelection, selection)
    }

    func testFlagsDataWithFlagSelectionIsStoredAtAVersionThatOlderSDKsDoNotRead() throws {
        // Given
        let selection = CanonicalFlagSelection(tags: ["cafe\u{0301}"], keyPatterns: ["checkout.*"])
        let obfuscation = try mockObfuscation()

        for obfuscation in [nil, obfuscation] {
            let scope = FeatureScopeMock()
            let flagsData = FlagsData(
                flags: ["flag": .mockAny()],
                context: .mockAny(),
                date: .mockAny(),
                obfuscation: obfuscation,
                flagSelection: selection
            )

            // When
            scope.flagsDataStore.setFlagsData(flagsData, forClientNamed: "cached")

            // Then
            // SDKs without flag selection read only versions 1 and 2, and would load the selected flags as the full configuration.
            let stored = try XCTUnwrap(scope.dataStoreMock.storage["cached"])
            XCTAssertNil(stored.data(), "obfuscation: \(String(describing: obfuscation))")
            XCTAssertNil(stored.data(expectedVersion: 2), "obfuscation: \(String(describing: obfuscation))")
            XCTAssertNotNil(stored.data(expectedVersion: 3), "obfuscation: \(String(describing: obfuscation))")
            let restored = expectation(description: "restored")
            scope.flagsDataStore.flagsData(forClientNamed: "cached") {
                XCTAssertEqual($0, flagsData)
                restored.fulfill()
            }
            waitForExpectations(timeout: 1)
        }
    }

    func testFlagsDataStoredAtAVersionThatDoesNotMatchItsFlagSelectionIsNotLoaded() throws {
        let selection = CanonicalFlagSelection(tags: ["mobile"], keyPatterns: [])
        let obfuscation = try mockObfuscation()
        let selected = FlagsData(flags: ["flag": .mockAny()], context: .mockAny(), date: .mockAny(), flagSelection: selection)
        let selectedObfuscated = FlagsData(
            flags: ["flag": .mockAny()],
            context: .mockAny(),
            date: .mockAny(),
            obfuscation: obfuscation,
            flagSelection: selection
        )
        let unselected = FlagsData(flags: ["flag": .mockAny()], context: .mockAny(), date: .mockAny())

        for (flagsData, version) in [(selected, DataStoreKeyVersion(1)), (selected, 2), (selectedObfuscated, 2), (unselected, 3)] {
            // Given
            let scope = FeatureScopeMock()
            try scope.dataStoreMock.setValue(JSONEncoder().encode(flagsData), forKey: "cached", version: version)
            let completed = expectation(description: "inconsistent cache rejected")

            // When
            scope.flagsDataStore.flagsData(forClientNamed: "cached") {
                // Then
                XCTAssertNil($0, "version: \(version), obfuscated: \(flagsData.obfuscation != nil)")
                completed.fulfill()
            }
            waitForExpectations(timeout: 1)
        }
    }

    func testNumericMetadataUsesACacheVersionThatLegacyReadersReject() throws {
        for literal in ["1e400", "1e-400", "100000000000000000001", "1.00000000000000001"] {
            let json = #"{"allocationKey":"a","variationKey":"v","variationType":"number","variationValue":\#(literal),"reason":"STATIC","doLog":false}"#
            let assignment = try FlagsNumericJSON.decode(FlagAssignment.self, from: Data(json.utf8))
            let flagsData = FlagsData(flags: ["flag": assignment], context: .mockAny(), date: .mockAny())
            let scope = FeatureScopeMock()
            scope.flagsDataStore.setFlagsData(flagsData, forClientNamed: "numeric")
            let stored = try XCTUnwrap(scope.dataStoreMock.storage["numeric"])
            for version: DataStoreKeyVersion in [1, 2, 3] {
                XCTAssertNil(stored.data(expectedVersion: version), literal)
            }
            XCTAssertNotNil(stored.data(expectedVersion: 4), literal)
            let completed = expectation(description: "restored numeric metadata")
            scope.flagsDataStore.flagsData(forClientNamed: "numeric") {
                XCTAssertEqual($0, flagsData, literal)
                XCTAssertNil($0?.flags["flag"]?.variation(as: Int.self), literal)
                completed.fulfill()
            }
            waitForExpectations(timeout: 1)
        }
    }

    func testCacheRestoreWithoutNumericTokensKeepsEveryRead() throws {
        let literals = [
            "0", "-0.0", "5", "5.0", "1.5", "-2.25", "1e20", "1.20000000000000001", "1.00000000000000001",
            "4503599627370497.5", "9007199254740993", "9007199254740993.5", "100000000000000000001",
            "1e400", "1e-400", "0e999999"
        ]
        var flags: [String: FlagAssignment] = [:]
        for label in ["number", "integer", "float"] {
            for (index, literal) in literals.enumerated() {
                let json = #"{"allocationKey":"a","variationKey":"v","variationType":"\#(label)","variationValue":\#(literal),"reason":"STATIC","doLog":false}"#
                flags["\(label)-\(index)"] = try FlagsNumericJSON.decode(FlagAssignment.self, from: Data(json.utf8))
            }
        }
        let flagsData = FlagsData(flags: flags, context: .mockAny(), date: .mockAny())
        let scope = FeatureScopeMock()
        scope.flagsDataStore.setFlagsData(flagsData, forClientNamed: "numeric")
        let completed = expectation(description: "restored numeric cache")
        scope.flagsDataStore.flagsData(forClientNamed: "numeric") { restored in
            XCTAssertEqual(restored, flagsData)
            for (key, assignment) in flags {
                XCTAssertEqual(restored?.flags[key]?.variation(as: Int.self), assignment.variation(as: Int.self), key)
                XCTAssertEqual(restored?.flags[key]?.variation(as: Double.self), assignment.variation(as: Double.self), key)
            }
            completed.fulfill()
        }
        waitForExpectations(timeout: 1)
    }

    func testCacheRestoreReadsReleasedSDKNumericCaches() throws {
        // Released SDKs write numbers as "integer" or "float", without `_numericLiteral`.
        var cases: [(String, String, FlagAssignment.Variation)] = [
            ("integer", "-7", .integer(-7)),
            ("float", "1.5", .double(1.5)),
            ("float", "5", .double(5)),
            ("float", "1e+20", .double(1e20))
        ]
        // `Int` cannot hold this value on 32-bit targets such as arm64_32.
        if let value = Int("4503599627370498") {
            cases.append(("integer", "4503599627370498", .integer(value)))
        }
        for (label, value, expected) in cases {
            let assignment = #"{"allocationKey":"a","variationKey":"v","variationType":"\#(label)","variationValue":\#(value),"reason":"STATIC","doLog":false}"#
            let cache = try JSONEncoder().encode(FlagsData(flags: ["flag": .mockAnyBoolean()], context: .mockAny(), date: .mockAny()))
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: cache) as? [String: Any])
            object["flags"] = ["flag": try JSONSerialization.jsonObject(with: Data(assignment.utf8))]
            let scope = FeatureScopeMock()
            try scope.dataStoreMock.setValue(JSONSerialization.data(withJSONObject: object), forKey: "legacy", version: dataStoreDefaultKeyVersion)
            let completed = expectation(description: "restored released cache")
            scope.flagsDataStore.flagsData(forClientNamed: "legacy") { restored in
                XCTAssertEqual(restored?.flags["flag"]?.variation, expected, value)
                XCTAssertNil(restored?.flags["flag"]?.numericConversion, value)
                completed.fulfill()
            }
            waitForExpectations(timeout: 1)
        }
    }

    func testOrdinaryNumericCacheKeepsItsExistingVersion() throws {
        for literal in ["0", "5", "1.5", "1e20"] {
            let json = #"{"allocationKey":"a","variationKey":"v","variationType":"number","variationValue":\#(literal),"reason":"STATIC","doLog":false}"#
            let assignment = try FlagsNumericJSON.decode(FlagAssignment.self, from: Data(json.utf8))
            let flagsData = FlagsData(flags: ["flag": assignment], context: .mockAny(), date: .mockAny())
            let scope = FeatureScopeMock()
            scope.flagsDataStore.setFlagsData(flagsData, forClientNamed: "numeric")
            let stored = try XCTUnwrap(scope.dataStoreMock.storage["numeric"]?.data())
            let restored = try FlagsNumericJSON.decode(FlagsData.self, from: stored, cached: true)
            XCTAssertEqual(restored, flagsData, literal)
        }
    }

    func testFlagsDataStoredAtAnUnknownVersionIsNotLoadedAndNotReported() throws {
        // Given
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }
        let scope = FeatureScopeMock()
        let flagsData = FlagsData(
            flags: ["flag": .mockAny()],
            context: .mockAny(),
            date: .mockAny(),
            flagSelection: CanonicalFlagSelection(tags: ["mobile"], keyPatterns: [])
        )
        try scope.dataStoreMock.setValue(JSONEncoder().encode(flagsData), forKey: "cached", version: 5)
        let completed = expectation(description: "unknown version skipped")

        // When
        scope.flagsDataStore.flagsData(forClientNamed: "cached") {
            // Then
            XCTAssertNil($0)
            completed.fulfill()
        }
        waitForExpectations(timeout: 1)
        XCTAssertEqual(dd.logger.errorMessages, [])
        XCTAssertEqual(scope.telemetryMock.messages.count, 0)
    }

    private func mockObfuscation() throws -> FlagKeyObfuscation {
        try JSONDecoder().decode(
            FlagKeyObfuscation.self,
            from: Data(#"{"scheme":"flag-key-sha256-v1","salt":"00000000000000000000000000000000"}"#.utf8)
        )
    }

    private func withBlockedCacheWrite(_ assertions: (FlagsRepository, BlockingWriteDataStore) -> Void) {
        let dataStore = BlockingWriteDataStore()
        let cacheWriteStarted = expectation(description: "cache write started")
        dataStore.onSetValueStarted = { cacheWriteStarted.fulfill() }
        let repository = makeRepository(
            dataStore: dataStore,
            fetcher: FlagAssignmentsFetcherMock { _, completion in
                completion(.success(.init(flags: ["test": .mockAny()])))
            }
        )
        defer {
            dataStore.resumeWrite()
            repository.flush()
            XCTAssertTrue(dataStore.isWriteFinished)
        }
        let completed = expectation(description: "ready before cache write completes")
        DispatchQueue.global().async {
            repository.setEvaluationContext(.mockAny()) { result in
                if case .failure(let error) = result {
                    XCTFail("Expected success, got \(error)")
                }
                XCTAssertEqual(repository.state.currentState, .ready)
                completed.fulfill()
            }
        }
        wait(for: [completed, cacheWriteStarted], timeout: 1)

        assertions(repository, dataStore)
    }

    private func overlappingContextScenarios() throws -> [(FlagsClient.ExperimentationOptOutMode, [String: AnyValue], ExperimentationOptOut?)] {
        let cutoff = "2026-10-21T12:00:00Z"
        let attributes: [String: AnyValue] = ["dd_experimentation_opt_out_at": .string(cutoff)]
        return [
            (.disabled, [:], nil),
            (.immediate, [:], nil),
            (.futureExperimentsOnly, [:], nil),
            (.immediate, attributes, .immediate),
            (.futureExperimentsOnly, attributes, .futureExperimentsOnly(cutoff: try OptOutInstant(rfc3339: cutoff)))
        ]
    }

    func testSameContextSnapshotWithDifferentPolicyIsNeverServed() throws {
        let cutoff = "2026-10-21T12:00:00Z"
        let context = FlagsEvaluationContext(targetingKey: "subject", attributes: [
            "dd_experimentation_opt_out_at": .string(cutoff)
        ])
        // Each persisted policy is followed by a launch in a mode that requests a different policy.
        let cases: [(ExperimentationOptOut?, FlagsClient.ExperimentationOptOutMode)] = [
            (nil, .immediate),
            (nil, .futureExperimentsOnly),
            (.immediate, .futureExperimentsOnly),
            (.futureExperimentsOnly(cutoff: try OptOutInstant(rfc3339: cutoff)), .immediate)
        ]
        for (cachedPolicy, mode) in cases {
            for readAfterContext in [false, true] {
                let label = "cached \(String(describing: cachedPolicy)), mode \(mode), read after context \(readAfterContext)"
                let cached = FlagsData(
                    flags: ["flag": .mockAnyBoolean()],
                    context: context,
                    date: .mockAny(),
                    experimentationOptOutPolicy: cachedPolicy
                )
                let version: DataStoreKeyVersion = cachedPolicy == nil ? dataStoreDefaultKeyVersion : 3
                let store = DelayedReadDataStore(storage: [
                    "client": .value(try JSONEncoder().encode(cached), version)
                ])
                var responses: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
                let repository = FlagsRepository(
                    clientName: "client",
                    flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, complete in responses.append(complete) },
                    dateProvider: DateProviderMock(),
                    featureScope: FeatureScopeMock(dataStore: store),
                    flagSelection: nil,
                    initializationTimeout: nil,
                    experimentationOptOutMode: mode
                )
                defer { store.resumeRead(); store.flush(); repository.flush() }
                wait(for: [store.readStarted], timeout: 1)
                if !readAfterContext { store.resumeRead(); store.flush() }

                let failed = expectation(description: label)
                repository.setEvaluationContext(context) { result in
                    if case .failure(.networkError) = result {} else { XCTFail("Expected network error, got \(result). \(label)") }
                    failed.fulfill()
                }
                if readAfterContext { store.resumeRead(); store.flush() }

                XCTAssertNil(repository.flagAssignment(for: "flag"), "Pending: \(label)")
                XCTAssertEqual(responses.count, 1, label)
                responses[0](.failure(.networkError(URLError(.notConnectedToInternet))))
                wait(for: [failed], timeout: 1)
                XCTAssertEqual(repository.state.currentState, .error, label)
                XCTAssertNil(repository.flagAssignment(for: "flag"), "Failed: \(label)")
            }
        }
    }

    func testSupersededSuccessForAnotherContextFailsOnlyInEnabledModes() {
        for mode in [FlagsClient.ExperimentationOptOutMode.disabled, .immediate, .futureExperimentsOnly] {
            let featureScope = FeatureScopeMock()
            var responses: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
            let repository = makeRepository(
                dataStore: featureScope.dataStore,
                fetcher: FlagAssignmentsFetcherMock { _, complete in responses.append(complete) },
                initializationTimeout: nil,
                experimentationOptOutMode: mode
            )
            featureScope.dataStore.flush()
            let completed = expectation(description: "superseded context")
            var supersededResult: Result<Void, FlagsError>?
            repository.setEvaluationContext(.init(targetingKey: "subject-a")) { supersededResult = $0; completed.fulfill() }
            repository.setEvaluationContext(.init(targetingKey: "subject-b")) { _ in }

            responses[0](.success(.init(flags: ["flag": .mockAnyBoolean()])))

            wait(for: [completed], timeout: 1)
            switch (mode, supersededResult) {
            case (.disabled, .success?), (.immediate, .failure(.invalidResponse)?), (.futureExperimentsOnly, .failure(.invalidResponse)?):
                break
            default:
                XCTFail("Unexpected superseded result \(String(describing: supersededResult)). Mode: \(mode)")
            }
            XCTAssertEqual(repository.state.currentState, .reconciling, "Mode: \(mode)")
            repository.flush()
        }
    }

    func testUsableAssignmentTokenEstablishesImmediateSubjectIsolationAndSurvivesFailure() {
        let scope = FeatureScopeMock()
        var requestedContexts: [FlagsEvaluationContext] = []
        var responses: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
        let fetcher = FlagAssignmentsFetcherMock { context, completion in
            requestedContexts.append(context)
            responses.append(completion)
        }
        let repository = FlagsRepository(
            clientName: "authorization",
            flagAssignmentsFetcher: fetcher,
            dateProvider: DateProviderMock(),
            featureScope: scope,
            flagSelection: nil,
            initializationTimeout: nil
        )
        scope.dataStore.flush()
        defer { repository.flush() }
        let assignment = FlagAssignment.mockAnyBoolean()
        let subjectA = FlagsEvaluationContext(targetingKey: "subject-a", attributes: ["plan": .string("old")])
        let subjectB = FlagsEvaluationContext(
            targetingKey: "subject-b",
            attributes: ["plan": .string("new"), AssignmentAuthorization.contextAttribute: .string("opaque-token")]
        )

        repository.setEvaluationContext(subjectA) { _ in }
        responses[0](.success(.init(flags: ["flag": assignment])))
        XCTAssertEqual(repository.flagAssignment(for: "flag"), assignment)

        repository.setEvaluationContext(subjectB) { result in
            guard case .failure(.networkError) = result else {
                return XCTFail("Expected network failure, got \(result)")
            }
        }

        XCTAssertEqual(fetcher.assignmentTokens, [nil, "opaque-token"])
        XCTAssertEqual(requestedContexts[1], .init(targetingKey: "subject-b", attributes: ["plan": .string("new")]))
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        XCTAssertEqual(repository.evaluationSnapshot(for: "flag").error, .general)
        XCTAssertEqual(repository.state.currentState, .reconciling)

        responses[1](.failure(.networkError(URLError(.notConnectedToInternet))))
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        XCTAssertEqual(repository.evaluationSnapshot(for: "flag").error, .general)

        repository.setEvaluationContext(
            .init(targetingKey: "subject-b", attributes: ["plan": .string("retry")])
        ) { _ in }
        XCTAssertNil(repository.flagAssignment(for: "flag"), "Removing the token must not restore another subject")
        XCTAssertEqual(repository.evaluationSnapshot(for: "flag").error, .general)

        responses[2](.success(.init(flags: ["new": assignment])))
        XCTAssertEqual(repository.state.currentState, .ready)
        XCTAssertEqual(repository.context, .init(targetingKey: "subject-b", attributes: ["plan": .string("retry")]))
        XCTAssertNotNil(repository.flagAssignment(for: "new"))
        XCTAssertNil(repository.evaluationSnapshot(for: "new").error)
    }

    func testSuccessfulTokenRequestPersistsOnlySanitizedContext() throws {
        let scope = FeatureScopeMock()
        let fetcher = FlagAssignmentsFetcherMock { _, completion in
            completion(.success(.init(flags: ["flag": .mockAnyBoolean()])))
        }
        let repository = FlagsRepository(
            clientName: "sanitized-token",
            flagAssignmentsFetcher: fetcher,
            dateProvider: DateProviderMock(),
            featureScope: scope,
            flagSelection: nil,
            initializationTimeout: nil
        )
        scope.dataStore.flush()
        defer { repository.flush() }
        let completed = expectation(description: "token request")
        repository.setEvaluationContext(
            .init(
                targetingKey: "subject",
                attributes: [
                    "plan": .string("premium"),
                    AssignmentAuthorization.contextAttribute: .string("opaque-token")
                ]
            )
        ) { result in
            if case .failure(let error) = result {
                XCTFail("Expected successful context update, got \(error)")
            }
            completed.fulfill()
        }
        wait(for: [completed], timeout: 1)

        XCTAssertEqual(fetcher.assignmentTokens, ["opaque-token"])
        XCTAssertEqual(repository.context?.attributes, ["plan": .string("premium")])
        repository.flush()
        scope.dataStore.flush()
        let persisted = try XCTUnwrap(scope.dataStoreMock.storage["sanitized-token"]?.data())
        let persistedContext = try JSONDecoder().decode(FlagsData.self, from: persisted).context
        XCTAssertEqual(persistedContext.attributes, ["plan": .string("premium")])
        XCTAssertFalse(String(decoding: persisted, as: UTF8.self).contains("opaque-token"))
    }

    func testSuccessfulAuthorizationEndsBoundaryAndPreservesLaterNoTokenIOSBehavior() {
        let scope = FeatureScopeMock()
        var responses: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
        let repository = makeRepository(
            dataStore: scope.dataStore,
            fetcher: FlagAssignmentsFetcherMock { _, completion in responses.append(completion) },
            initializationTimeout: nil
        )
        scope.dataStore.flush()
        defer { repository.flush() }
        repository.setEvaluationContext(.init(
            targetingKey: "subject-a",
            attributes: [AssignmentAuthorization.contextAttribute: .string("opaque-token")]
        )) { _ in }
        responses[0](.success(.init(flags: ["flag": .mockAnyBoolean()])))
        XCTAssertEqual(repository.state.currentState, .ready)

        repository.setEvaluationContext(.init(targetingKey: "subject-b")) { _ in }
        XCTAssertNotNil(repository.flagAssignment(for: "flag"), "Recovery ends the temporary subject boundary")
        XCTAssertNil(repository.evaluationSnapshot(for: "flag").error)

        responses[1](.failure(.networkError(URLError(.notConnectedToInternet))))
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.flagAssignment(for: "flag"), "iOS preserves its exact-context fallback rule")
        XCTAssertNil(repository.evaluationSnapshot(for: "flag").error, "Ordinary failures do not become authorization errors")
    }

    func testTokenRefreshForSameSubjectKeepsOriginalDownloadedContextAndFallsBackStale() {
        let scope = FeatureScopeMock()
        var requestedContexts: [FlagsEvaluationContext] = []
        var responses: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
        let fetcher = FlagAssignmentsFetcherMock { context, completion in
            requestedContexts.append(context)
            responses.append(completion)
        }
        let repository = FlagsRepository(
            clientName: "same-subject-authorization",
            flagAssignmentsFetcher: fetcher,
            dateProvider: DateProviderMock(),
            featureScope: scope,
            flagSelection: nil,
            initializationTimeout: nil
        )
        scope.dataStore.flush()
        defer { repository.flush() }
        let original = FlagsEvaluationContext(targetingKey: "subject", attributes: ["plan": .string("original")])
        let refresh = FlagsEvaluationContext(
            targetingKey: "subject",
            attributes: ["plan": .string("updated"), AssignmentAuthorization.contextAttribute: .string("opaque-token")]
        )

        repository.setEvaluationContext(original) { _ in }
        responses[0](.success(.init(flags: ["flag": .mockAnyBoolean()])))
        repository.setEvaluationContext(refresh) { result in
            guard case .failure(.networkError) = result else {
                return XCTFail("Expected network failure, got \(result)")
            }
        }

        XCTAssertNotNil(repository.flagAssignment(for: "flag"), "Same-subject assignments remain usable while pending")
        XCTAssertEqual(repository.context, original, "Pending assignments retain their downloaded context")
        XCTAssertEqual(requestedContexts[1], .init(targetingKey: "subject", attributes: ["plan": .string("updated")]))
        XCTAssertEqual(fetcher.assignmentTokens[1], "opaque-token")

        responses[1](.failure(.networkError(URLError(.timedOut))))
        XCTAssertEqual(repository.state.currentState, .stale)
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        XCTAssertEqual(repository.context, original, "Fallback must not relabel assignments with newer attributes")
        XCTAssertNil(repository.evaluationSnapshot(for: "flag").error)

        repository.setEvaluationContext(.init(targetingKey: "another-subject")) { _ in }
        XCTAssertNotNil(
            repository.flagAssignment(for: "flag"),
            "An eligible fallback clears isolation and restores the SDK's ordinary no-token pending behavior"
        )
    }

    func testTypedAuthorizationRejectionWithoutTokenEstablishesIsolationUntilEligibleFallback() {
        let scope = FeatureScopeMock()
        var responses: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
        let repository = FlagsRepository(
            clientName: "rejection-authorization",
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, completion in responses.append(completion) },
            dateProvider: DateProviderMock(),
            featureScope: scope,
            flagSelection: nil,
            initializationTimeout: nil
        )
        scope.dataStore.flush()
        defer { repository.flush() }

        repository.setEvaluationContext(.init(targetingKey: "subject-a")) { _ in }
        responses[0](.success(.init(flags: ["flag": .mockAnyBoolean()])))
        repository.setEvaluationContext(.init(targetingKey: "subject-b")) { result in
            guard case .failure(.assignmentAuthorizationFailed) = result else {
                return XCTFail("Expected typed rejection, got \(result)")
            }
        }
        XCTAssertNotNil(repository.flagAssignment(for: "flag"), "No-token behavior remains unchanged before a rejection")

        responses[1](.failure(.assignmentAuthorizationFailed))
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        XCTAssertEqual(repository.evaluationSnapshot(for: "flag").error, .general)

        repository.setEvaluationContext(.init(targetingKey: "subject-a")) { result in
            guard case .failure(.networkError) = result else {
                return XCTFail("Expected the retry failure, got \(result)")
            }
        }
        XCTAssertNotNil(
            repository.flagAssignment(for: "flag"),
            "Returning to retained assignments for the isolated subject recovers immediately"
        )
        XCTAssertEqual(repository.context?.targetingKey, "subject-a")
        XCTAssertNil(repository.evaluationSnapshot(for: "flag").error)
        responses[2](.failure(.networkError(URLError(.notConnectedToInternet))))

        XCTAssertEqual(repository.state.currentState, .stale)
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        XCTAssertEqual(repository.context?.targetingKey, "subject-a")
        XCTAssertNil(repository.evaluationSnapshot(for: "flag").error)
    }

    func testUnusableAssignmentTokenIsStrippedAndDoesNotEstablishIsolation() {
        let logger = CoreLoggerMock()
        let dd = DD.mockWith(logger: logger)
        defer { dd.reset() }
        let scope = FeatureScopeMock()
        var requestedContexts: [FlagsEvaluationContext] = []
        var responses: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
        let fetcher = FlagAssignmentsFetcherMock { context, completion in
            requestedContexts.append(context)
            responses.append(completion)
        }
        let repository = FlagsRepository(
            clientName: "unusable-token",
            flagAssignmentsFetcher: fetcher,
            dateProvider: DateProviderMock(),
            featureScope: scope,
            flagSelection: nil,
            initializationTimeout: nil
        )
        scope.dataStore.flush()
        defer { repository.flush() }

        repository.setEvaluationContext(.init(targetingKey: "subject-a")) { _ in }
        responses[0](.success(.init(flags: ["flag": .mockAnyBoolean()])))
        repository.setEvaluationContext(
            .init(
                targetingKey: "subject-b",
                attributes: [AssignmentAuthorization.contextAttribute: .string("not usable")]
            )
        ) { _ in }

        XCTAssertNotNil(repository.flagAssignment(for: "flag"), "An unusable token preserves ordinary no-token behavior")
        XCTAssertEqual(fetcher.assignmentTokens, [nil, nil])
        XCTAssertEqual(requestedContexts.last, .init(targetingKey: "subject-b"))
        XCTAssertEqual(
            logger.warnMessages.last,
            AssignmentAuthorization.unusableTokenWarning
        )
        XCTAssertFalse(logger.recordedLogs.description.contains("not usable"))
    }

    func testSupersededTokenResponsesCannotInstallAssignmentsForAnIdenticalTargetingContext() {
        for responseOrder in [[0, 1], [1, 0]] {
            for latestSucceeds in [false, true] {
                let scope = FeatureScopeMock()
                var responses: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
                let repository = makeRepository(
                    dataStore: scope.dataStore,
                    fetcher: FlagAssignmentsFetcherMock { _, completion in responses.append(completion) },
                    initializationTimeout: nil
                )
                scope.dataStore.flush()
                defer { repository.flush() }
                var callbackCount = 0
                for token in ["old-token", "replacement-token"] {
                    repository.setEvaluationContext(.init(
                        targetingKey: "subject",
                        attributes: [AssignmentAuthorization.contextAttribute: .string(token)]
                    )) { _ in callbackCount += 1 }
                }

                for index in responseOrder {
                    if index == 0 {
                        responses[index](.success(.init(flags: ["superseded": .mockAnyBoolean()])))
                        XCTAssertNil(repository.flagAssignment(for: "superseded"))
                    } else if latestSucceeds {
                        responses[index](.success(.init(flags: ["current": .mockAnyBoolean()])))
                    } else {
                        responses[index](.failure(.assignmentAuthorizationFailed))
                    }
                }

                XCTAssertEqual(callbackCount, 2)
                XCTAssertEqual(repository.state.currentState, latestSucceeds ? .ready : .error)
                XCTAssertEqual(repository.flagAssignment(for: "current") != nil, latestSucceeds)
                XCTAssertNil(repository.flagAssignment(for: "superseded"))
                XCTAssertEqual(repository.evaluationSnapshot(for: "current").error, latestSucceeds ? nil : .general)
            }
        }
    }

    func testSupersededSubjectResponseCannotInstallAssignmentsWhileProtectedRequestIsPending() {
        let scope = FeatureScopeMock()
        var responses: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
        let repository = makeRepository(
            dataStore: scope.dataStore,
            fetcher: FlagAssignmentsFetcherMock { _, completion in responses.append(completion) },
            initializationTimeout: nil
        )
        scope.dataStore.flush()
        defer { repository.flush() }
        repository.setEvaluationContext(.init(targetingKey: "subject-a")) { _ in }
        repository.setEvaluationContext(.init(
            targetingKey: "subject-b",
            attributes: [AssignmentAuthorization.contextAttribute: .string("token-b")]
        )) { _ in }

        responses[0](.success(.init(flags: ["superseded": .mockAnyBoolean()])))
        XCTAssertEqual(repository.state.currentState, .reconciling)
        XCTAssertNil(repository.flagAssignments())
        XCTAssertEqual(repository.evaluationSnapshot(for: "superseded").error, .general)

        responses[1](.success(.init(flags: ["current": .mockAnyBoolean()])))
        XCTAssertEqual(repository.state.currentState, .ready)
        XCTAssertEqual(repository.context?.targetingKey, "subject-b")
        XCTAssertNotNil(repository.flagAssignment(for: "current"))
        XCTAssertNil(repository.flagAssignment(for: "superseded"))
    }

    func testProtectedAssignmentsKeepUnicodeDistinctSubjectIdentitiesSeparate() {
        for sendsToken in [false, true] {
            let scope = FeatureScopeMock()
            var responses: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
            let repository = makeRepository(
                dataStore: scope.dataStore,
                fetcher: FlagAssignmentsFetcherMock { _, completion in responses.append(completion) },
                initializationTimeout: nil
            )
            scope.dataStore.flush()
            defer { repository.flush() }
            repository.setEvaluationContext(.init(targetingKey: "caf\u{00e9}")) { _ in }
            responses[0](.success(.init(flags: ["flag": .mockAnyBoolean()])))

            repository.setEvaluationContext(.init(
                targetingKey: "cafe\u{0301}",
                attributes: sendsToken ? [AssignmentAuthorization.contextAttribute: .string("opaque-token")] : [:]
            )) { _ in }
            if sendsToken {
                XCTAssertNil(repository.flagAssignment(for: "flag"))
                XCTAssertEqual(repository.evaluationSnapshot(for: "flag").error, .general)
            }
            responses[1](.failure(.assignmentAuthorizationFailed))
            XCTAssertEqual(repository.state.currentState, .error)
            XCTAssertNil(repository.flagAssignment(for: "flag"))
            XCTAssertEqual(repository.evaluationSnapshot(for: "flag").error, .general)
        }
    }

    func testTypedRejectionAfterNoTokenSameSubjectAttributeChangeRetainsOriginalAssignments() {
        let scope = FeatureScopeMock()
        var responses: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
        let fetcher = FlagAssignmentsFetcherMock { _, completion in responses.append(completion) }
        let repository = makeRepository(dataStore: scope.dataStore, fetcher: fetcher, initializationTimeout: nil)
        scope.dataStore.flush()
        defer { repository.flush() }
        let original = FlagsEvaluationContext(targetingKey: "subject", attributes: ["country": .string("US")])
        repository.setEvaluationContext(original) { _ in }
        responses[0](.success(.init(flags: ["flag": .mockAnyBoolean()])))
        repository.setEvaluationContext(.init(targetingKey: "subject", attributes: ["country": .string("CA")])) { _ in }
        responses[1](.failure(.assignmentAuthorizationFailed))

        XCTAssertEqual(fetcher.assignmentTokens, [nil, nil])
        XCTAssertEqual(repository.state.currentState, .stale)
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        XCTAssertEqual(repository.context, original)
        XCTAssertEqual(repository.evaluationSnapshot(for: "flag").context, original)
        XCTAssertNil(repository.evaluationSnapshot(for: "flag").error)
    }

    func testFirstTypedRejectionMarksAnOverlappingSameContextSuccessStale() {
        let scope = FeatureScopeMock()
        var responses: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
        let repository = makeRepository(
            dataStore: scope.dataStore,
            fetcher: FlagAssignmentsFetcherMock { _, completion in responses.append(completion) },
            initializationTimeout: nil
        )
        scope.dataStore.flush()
        defer { repository.flush() }
        for _ in 0..<2 {
            repository.setEvaluationContext(.init(targetingKey: "subject")) { _ in }
        }
        responses[0](.success(.init(flags: ["flag": .mockAnyBoolean()])))
        XCTAssertEqual(repository.state.currentState, .ready)

        responses[1](.failure(.assignmentAuthorizationFailed))

        XCTAssertEqual(repository.state.currentState, .stale)
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        XCTAssertNil(repository.evaluationSnapshot(for: "flag").error)
    }

    func testAuthorizationFallbackKeepsStricterExperimentationContextMatching() {
        for mode in [FlagsClient.ExperimentationOptOutMode.immediate, .futureExperimentsOnly] {
            let scope = FeatureScopeMock()
            var responses: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
            let repository = makeRepository(
                dataStore: scope.dataStore,
                fetcher: FlagAssignmentsFetcherMock { _, completion in responses.append(completion) },
                initializationTimeout: nil,
                experimentationOptOutMode: mode
            )
            scope.dataStore.flush()
            defer { repository.flush() }
            repository.setEvaluationContext(.init(targetingKey: "subject", attributes: ["plan": .string("old")])) { _ in }
            responses[0](.success(.init(flags: ["flag": .mockAnyBoolean()])))
            repository.setEvaluationContext(.init(targetingKey: "subject", attributes: [
                "plan": .string("new"), AssignmentAuthorization.contextAttribute: .string("opaque-token")
            ])) { _ in }

            XCTAssertNil(repository.flagAssignments())
            responses[1](.failure(.assignmentAuthorizationFailed))
            XCTAssertEqual(repository.state.currentState, .error)
            XCTAssertNil(repository.flagAssignment(for: "flag"))
            XCTAssertEqual(repository.evaluationSnapshot(for: "flag").error, .general)
        }
    }

    func testDelayedCacheReadCannotRestoreAnotherSubjectAfterTypedRejection() throws {
        for sameSubject in [false, true] {
            let cached = FlagsData(
                flags: ["flag": .mockAnyBoolean()],
                context: .init(targetingKey: "subject-a", attributes: ["plan": .string("old")]),
                date: .mockAny()
            )
            let store = DelayedReadDataStore(storage: [
                "client": .value(try JSONEncoder().encode(cached), dataStoreDefaultKeyVersion)
            ])
            let repository = makeRepository(
                dataStore: store,
                fetcher: FlagAssignmentsFetcherMock { _, completion in completion(.failure(.assignmentAuthorizationFailed)) },
                initializationTimeout: nil
            )
            defer { store.resumeRead(); store.flush(); repository.flush() }
            wait(for: [store.readStarted], timeout: 1)
            let completed = expectation(description: "fallback after disk read")
            repository.setEvaluationContext(.init(
                targetingKey: sameSubject ? "subject-a" : "subject-b",
                attributes: ["plan": .string("new")]
            )) { _ in completed.fulfill() }
            store.resumeRead()
            store.flush()
            wait(for: [completed], timeout: 1)

            XCTAssertEqual(repository.state.currentState, sameSubject ? .stale : .error)
            XCTAssertEqual(repository.flagAssignment(for: "flag") != nil, sameSubject)
            XCTAssertEqual(repository.evaluationSnapshot(for: "flag").error, sameSubject ? nil : .general)
            if sameSubject {
                XCTAssertEqual(repository.context, cached.context)
            }
        }
    }

    private func makeRepository(
        dataStore: any DataStore,
        fetcher: any FlagAssignmentsFetching = FlagAssignmentsFetcherMock(),
        initializationTimeout: TimeInterval? = Flags.Configuration.defaultInitializationTimeout,
        experimentationOptOutMode: FlagsClient.ExperimentationOptOutMode = .disabled
    ) -> FlagsRepository {
        FlagsRepository(
            clientName: "client",
            flagAssignmentsFetcher: fetcher,
            dateProvider: DateProviderMock(),
            featureScope: FeatureScopeMock(dataStore: dataStore),
            flagSelection: nil,
            initializationTimeout: initializationTimeout,
            experimentationOptOutMode: experimentationOptOutMode
        )
    }
}

private final class BlockingWriteDataStore: DataStore, @unchecked Sendable {
    @ReadWriteLock
    private var storage: [String: DataStoreValueResult] = [:]

    @ReadWriteLock
    private var hasFinishedWrite = false

    private let writeSemaphore = DispatchSemaphore(value: 0)

    var onSetValueStarted: (() -> Void)?
    var onRemoveValue: (() -> Void)?

    var isWriteFinished: Bool {
        hasFinishedWrite
    }

    func setValue(_ value: Data, forKey key: String, version: DataStoreKeyVersion) {
        onSetValueStarted?()
        writeSemaphore.wait()
        storage[key] = .value(value, version)
        hasFinishedWrite = true
    }

    func value(forKey key: String, callback: @escaping (DataStoreValueResult) -> Void) {
        callback(storage[key] ?? .noValue)
    }

    func removeValue(forKey key: String) {
        storage[key] = nil
        onRemoveValue?()
    }

    func clearAllData() {
        storage.removeAll()
    }

    func flush() {}

    func resumeWrite() {
        writeSemaphore.signal()
    }

    func value(forKey key: String) -> DataStoreValueResult? {
        storage[key]
    }
}

private final class DelayedReadDataStore: DataStore, @unchecked Sendable {
    @ReadWriteLock
    private var storage: [String: DataStoreValueResult]

    private let queue = DispatchQueue(label: "com.datadoghq.flags-delayed-read-data-store")
    private let queueKey = DispatchSpecificKey<Void>()
    private let readSemaphore = DispatchSemaphore(value: 0)

    let readStarted = XCTestExpectation(description: "initial cache read started")

    var isOnReadQueue: Bool {
        DispatchQueue.getSpecific(key: queueKey) != nil
    }

    init(storage: [String: DataStoreValueResult] = [:]) {
        self.storage = storage
        queue.setSpecific(key: queueKey, value: ())
    }

    func setValue(_ value: Data, forKey key: String, version: DataStoreKeyVersion) {
        storage[key] = .value(value, version)
    }

    func value(forKey key: String, callback: @escaping (DataStoreValueResult) -> Void) {
        queue.async {
            let result = self.storage[key] ?? .noValue
            self.readStarted.fulfill()
            self.readSemaphore.wait()
            callback(result)
        }
    }

    func removeValue(forKey key: String) {
        storage[key] = nil
    }

    func clearAllData() {
        storage.removeAll()
    }

    func flush() {
        queue.sync {}
    }

    func resumeRead() {
        readSemaphore.signal()
    }

    func value(forKey key: String) -> DataStoreValueResult? {
        storage[key]
    }
}

private final class PausingDateProvider: DateProvider {
    @ReadWriteLock
    private var calls = 0
    let started = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)

    var now: Date {
        var shouldPause = false
        _calls.mutate { value in
            shouldPause = value == 0
            value += 1
        }
        if shouldPause {
            started.signal()
            resume.wait()
        }
        return Date()
    }
}

private final class ClosureFlagsStateListener: FlagsStateListener {
    private let onStateChange: (FlagsClientState) -> Void

    init(onStateChange: @escaping (FlagsClientState) -> Void) {
        self.onStateChange = onStateChange
    }

    func flagsStateDidChange(_ newState: FlagsClientState) {
        onStateChange(newState)
    }
}

extension FlagsRepositoryTests {
    func testConsentSurvivesRefreshOfflineAndDelayedBridgeEmission() throws {
        for initialConsent in [false, true] {
            let scope = FeatureScopeMock()
            let context = FlagsEvaluationContext(targetingKey: "jane.doe@datadoghq.com", attributes: ["private": .string("CANARY")])
            let assignment = FlagAssignment.mockAnyBoolean(doLog: false)
            let disk = FlagsData(flags: ["flag": assignment], context: context, date: .mockAny(), observeFullEvaluationData: initialConsent)
            scope.dataStoreMock.setValue(try JSONEncoder().encode(disk), forKey: "privacy")
            let fetcher = FlagAssignmentsFetcherMock { _, completion in
                completion(.failure(.networkError(URLError(.notConnectedToInternet))))
            }
            let repository = FlagsRepository(clientName: "privacy", flagAssignmentsFetcher: fetcher, dateProvider: DateProviderMock(), featureScope: scope, flagSelection: nil)
            scope.dataStore.flush()
            let aggregator = EvaluationAggregator(dateProvider: DateProviderMock(), featureScope: scope, flushInterval: 100)
            let client = FlagsClient(repository: repository, exposureLogger: ExposureLoggerMock(), evaluationLogger: EvaluationLogger(aggregator: aggregator), rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock())
            let captured = try XCTUnwrap(client.getFlagAssignmentsWithConsent())
            XCTAssertEqual(captured.observeFullEvaluationData, initialConsent)
            let offline = expectation(description: "offline")
            client.setEvaluationContext(context) { _ in offline.fulfill() }
            waitForExpectations(timeout: 1)
            XCTAssertEqual(repository.state.currentState, .stale)
            XCTAssertEqual(client.getBooleanDetails(key: "flag", defaultValue: false).observeFullEvaluationData, initialConsent)
            XCTAssertEqual(client.getBooleanDetails(key: "missing", defaultValue: false).observeFullEvaluationData, initialConsent)
            XCTAssertEqual(client.getStringDetails(key: "flag", defaultValue: "fallback").observeFullEvaluationData, initialConsent)
            fetcher.flagAssignmentsStub = { _, completion in
                completion(.success(.init(flags: ["flag": assignment], observeFullEvaluationData: !initialConsent)))
            }
            let refreshed = expectation(description: "refresh")
            client.setEvaluationContext(context) { _ in refreshed.fulfill() }
            waitForExpectations(timeout: 1)
            client.sendFlagEvaluationEvent(key: "bridge", assignment: assignment, context: context, telemetryTargetingKey: context.targetingKey, observeFullEvaluationData: captured.observeFullEvaluationData, errorCode: "HOSTILE_ERROR")
            aggregator.sendEvaluations()
            let events = scope.eventsWritten(ofType: FlagEvaluationEvent.self)
            XCTAssertEqual(events.count, 4)
            XCTAssertTrue(events.allSatisfy { ($0.context != nil) == initialConsent })
            XCTAssertTrue(events.allSatisfy { $0.targetingKey == (initialConsent ? context.targetingKey : "sha256_b4698f9b6d186781fa8dc59e533578fa2d8379a46b1cf6db85cda6aa9c99e51b") })
            XCTAssertEqual(events.first { $0.flag.key == "bridge" }?.error?.message, "GENERAL")
            XCTAssertEqual(client.getBooleanDetails(key: "flag", defaultValue: false).observeFullEvaluationData, !initialConsent)
            repository.reset()
            XCTAssertFalse(client.getBooleanDetails(key: "flag", defaultValue: false).observeFullEvaluationData)
            aggregator.sendEvaluations()
            XCTAssertEqual(scope.eventsWritten(ofType: FlagEvaluationEvent.self).filter { $0.error?.message == "PROVIDER_NOT_READY" }.count, 1)
        }
    }
}

extension FlagsRepositoryTests {
    func testRejectedAndPendingContextsStayProtectedWhenStoredConfigurationOptsIn() throws {
        for mode in [FlagsClient.ExperimentationOptOutMode.immediate, .futureExperimentsOnly] {
            let scope = FeatureScopeMock()
            let fetcher = FlagAssignmentsFetcherMock { _, completion in
                completion(.success(.init(flags: ["flag": .mockAnyBoolean(doLog: false)], observeFullEvaluationData: true)))
            }
            let repository = FlagsRepository(
                clientName: UUID().uuidString,
                flagAssignmentsFetcher: fetcher,
                dateProvider: DateProviderMock(),
                featureScope: scope,
                flagSelection: nil,
                initializationTimeout: nil,
                experimentationOptOutMode: mode
            )
            defer { repository.flush() }
            let aggregator = EvaluationAggregator(dateProvider: DateProviderMock(), featureScope: scope, flushInterval: 100)
            let client = FlagsClient(
                repository: repository,
                exposureLogger: ExposureLoggerMock(),
                evaluationLogger: EvaluationLogger(aggregator: aggregator),
                rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock(),
                configuration: .init(experimentationOptOutMode: mode)
            )
            let ready = expectation(description: "ready \(mode)")
            client.setEvaluationContext(.init(targetingKey: "served", attributes: ["private": .string("CANARY")])) { _ in ready.fulfill() }
            wait(for: [ready], timeout: 1)
            XCTAssertTrue(client.getBooleanDetails(key: "flag", defaultValue: false).observeFullEvaluationData)

            // A rejected context reports in protected mode, whatever the stored configuration allows.
            let invalid = expectation(description: "invalid \(mode)")
            client.setEvaluationContext(.init(
                targetingKey: "subject",
                attributes: ["dd_experimentation_opt_out_at": .bool(true), "private": .string("CANARY")]
            )) { _ in invalid.fulfill() }
            wait(for: [invalid], timeout: 1)
            let rejectedDetails = client.getBooleanDetails(key: "flag", defaultValue: true)
            XCTAssertEqual(rejectedDetails.error, .invalidContext)
            XCTAssertFalse(rejectedDetails.observeFullEvaluationData)

            // A pending context, for a new subject whose configuration is still loading, also reports in protected mode.
            fetcher.flagAssignmentsStub = { _, _ in }
            client.setEvaluationContext(.init(targetingKey: "subject", attributes: ["private": .string("CANARY")])) { _ in }
            XCTAssertEqual(client.getBooleanDetails(key: "flag", defaultValue: true).error, .providerNotReady)

            aggregator.sendEvaluations()
            let events = scope.eventsWritten(ofType: FlagEvaluationEvent.self)
            for code in ["INVALID_CONTEXT", "PROVIDER_NOT_READY"] {
                let event = try XCTUnwrap(events.first { $0.error?.message == code }, "\(code) \(mode)")
                XCTAssertEqual(event.targetingKey, "sha256_a9491f4c1bf7b0cffbadcba2db8f028e4b3f2867cb59e1f3a0bc1968f3c51242", "\(code) \(mode)")
                XCTAssertNil(event.context, "\(code) \(mode)")
            }
        }
    }
}

// MARK: - refetchAfter

extension FlagsRepositoryTests {
    private static let refetchContext = FlagsEvaluationContext(targetingKey: "user-1", attributes: ["plan": .string("pro")])

    private static func refetchContext(token: String?) -> FlagsEvaluationContext {
        var attributes = refetchContext.attributes
        attributes[AssignmentAuthorization.contextAttribute] = token.map { .string($0) }
        return FlagsEvaluationContext(targetingKey: refetchContext.targetingKey, attributes: attributes)
    }

    /// The storage scope of `FeatureScopeMock`'s SDK context, without a custom flags endpoint.
    private static let mockStorageScope = FlagsRepository.storageScope(of: FeatureScopeMock().contextMock, customFlagsEndpoint: nil)

    private func storedFlagsData(
        age: TimeInterval,
        now: Date,
        context: FlagsEvaluationContext = refetchContext,
        assignmentAuthorized: Bool? = false,
        storageScope: String? = mockStorageScope
    ) -> FlagsData {
        FlagsData(
            flags: ["flag": .mockAnyBoolean()],
            context: context,
            date: now.addingTimeInterval(-age),
            assignmentAuthorized: assignmentAuthorized,
            storageScope: storageScope
        )
    }

    private func makeRefetchRepository(
        fetcher: FlagAssignmentsFetcherMock,
        dateProvider: DateProviderMock,
        refetchAfter: TimeInterval,
        stored: FlagsData? = nil,
        scope: FeatureScopeMock = FeatureScopeMock(),
        uptime: @escaping () -> TimeInterval = { 0 },
        staleAfter: TimeInterval? = nil,
        expireAfter: TimeInterval? = nil
    ) throws -> FlagsRepository {
        if let stored {
            scope.dataStoreMock.setValue(try JSONEncoder().encode(stored), forKey: "client")
        }
        let repository = FlagsRepository(
            clientName: "client",
            flagAssignmentsFetcher: fetcher,
            dateProvider: dateProvider,
            featureScope: scope,
            flagSelection: nil,
            initializationTimeout: nil,
            staleAfter: staleAfter,
            expireAfter: expireAfter,
            refetchAfter: refetchAfter,
            uptime: uptime
        )
        scope.dataStore.flush()
        return repository
    }

    private func setContextAndWait(
        _ repository: FlagsRepository,
        _ context: FlagsEvaluationContext = refetchContext
    ) -> Result<Void, FlagsError>? {
        let done = expectation(description: "context set")
        var result: Result<Void, FlagsError>?
        repository.setEvaluationContext(context) {
            result = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        return result
    }

    private func successFetcher() -> FlagAssignmentsFetcherMock {
        FlagAssignmentsFetcherMock { _, complete in complete(.success(.init(flags: ["flag": .mockAnyBoolean()]))) }
    }

    func testRefetchAfterReusesYoungDiskFlagsWithoutRequest() throws {
        let now = Date()
        let fetcher = successFetcher()
        let repository = try makeRefetchRepository(
            fetcher: fetcher,
            dateProvider: DateProviderMock(now: now),
            refetchAfter: 60,
            stored: storedFlagsData(age: 10, now: now)
        )
        defer { repository.flush() }

        guard case .success? = setContextAndWait(repository) else {
            return XCTFail("Expected success")
        }
        XCTAssertEqual(fetcher.assignmentTokens.count, 0)
        XCTAssertEqual(repository.state.currentState, .ready)
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        XCTAssertEqual(repository.context, Self.refetchContext)
    }

    func testRefetchAfterLogsADebugMessageOnReuseOnly() throws {
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }
        let now = Date()
        let repository = try makeRefetchRepository(
            fetcher: successFetcher(),
            dateProvider: DateProviderMock(now: now),
            refetchAfter: 60,
            stored: storedFlagsData(age: 10, now: now)
        )
        defer { repository.flush() }

        _ = setContextAndWait(repository)
        _ = setContextAndWait(repository, FlagsEvaluationContext(targetingKey: "user-2"))

        XCTAssertEqual(dd.logger.debugMessages.filter { $0 == FlagsRepository.refetchAfterReuseMessage }.count, 1)
    }

    func testRefetchAfterReportsReconcilingThenReadyOnReuse() throws {
        let now = Date()
        let repository = try makeRefetchRepository(
            fetcher: successFetcher(),
            dateProvider: DateProviderMock(now: now),
            refetchAfter: 60,
            stored: storedFlagsData(age: 10, now: now)
        )
        defer { repository.flush() }
        var states: [FlagsClientState] = []
        let listener = ClosureFlagsStateListener { states.append($0) }
        repository.state.addListener(listener)

        _ = setContextAndWait(repository)

        XCTAssertEqual(states.suffix(2), [.reconciling, .ready])
        withExtendedLifetime(listener) {}
    }

    func testRefetchAfterReusesFlagsInMemoryForTheSameContext() throws {
        let now = Date()
        let fetcher = successFetcher()
        let repository = try makeRefetchRepository(fetcher: fetcher, dateProvider: DateProviderMock(now: now), refetchAfter: 60)
        defer { repository.flush() }

        _ = setContextAndWait(repository)
        guard case .success? = setContextAndWait(repository) else {
            return XCTFail("Expected success")
        }

        XCTAssertEqual(fetcher.assignmentTokens.count, 1)
        XCTAssertEqual(repository.state.currentState, .ready)
    }

    func testRefetchAfterFetchesWhenStoredFlagsAreNotEligible() throws {
        let now = Date()
        let other = FlagsEvaluationContext(targetingKey: "user-2")
        let cases: [(String, FlagsData)] = [
            ("too old", storedFlagsData(age: 120, now: now)),
            ("same age as refetchAfter", storedFlagsData(age: 60, now: now)),
            ("fetch time in the future", storedFlagsData(age: -10, now: now)),
            ("different context", storedFlagsData(age: 10, now: now, context: other)),
            ("downloaded with a token", storedFlagsData(age: 10, now: now, assignmentAuthorized: true)),
            ("written before the marker", storedFlagsData(age: 10, now: now, assignmentAuthorized: nil)),
            ("written before the storage scope", storedFlagsData(age: 10, now: now, storageScope: nil)),
            ("another client token or env", storedFlagsData(age: 10, now: now, storageScope: "another-scope")),
        ]
        for (name, stored) in cases {
            let fetcher = successFetcher()
            let repository = try makeRefetchRepository(
                fetcher: fetcher,
                dateProvider: DateProviderMock(now: now),
                refetchAfter: 60,
                stored: stored
            )
            _ = setContextAndWait(repository)
            XCTAssertEqual(fetcher.assignmentTokens.count, 1, name)
            XCTAssertEqual(repository.state.currentState, .ready, name)
            repository.flush()
        }
    }

    func testRefetchAfterDisabledValuesAlwaysFetch() throws {
        let now = Date()
        for refetchAfter in [0, -1, TimeInterval.nan] {
            let fetcher = successFetcher()
            let repository = try makeRefetchRepository(
                fetcher: fetcher,
                dateProvider: DateProviderMock(now: now),
                refetchAfter: refetchAfter,
                stored: storedFlagsData(age: 10, now: now)
            )
            _ = setContextAndWait(repository)
            _ = setContextAndWait(repository)
            XCTAssertEqual(fetcher.assignmentTokens.count, 2, "refetchAfter: \(refetchAfter)")
            repository.flush()
        }
    }

    func testRefetchAfterInfinityReusesFlagsOfAnyAge() throws {
        let now = Date()
        let fetcher = successFetcher()
        let repository = try makeRefetchRepository(
            fetcher: fetcher,
            dateProvider: DateProviderMock(now: now),
            refetchAfter: .infinity,
            stored: storedFlagsData(age: 365 * 24 * 3_600, now: now)
        )
        defer { repository.flush() }

        _ = setContextAndWait(repository)

        XCTAssertEqual(fetcher.assignmentTokens.count, 0)
        XCTAssertEqual(repository.state.currentState, .ready)
    }

    func testRefetchAfterAlwaysFetchesForAContextWithAnAssignmentToken() throws {
        let now = Date()
        let fetcher = successFetcher()
        let repository = try makeRefetchRepository(
            fetcher: fetcher,
            dateProvider: DateProviderMock(now: now),
            refetchAfter: 60,
            stored: storedFlagsData(age: 10, now: now)
        )
        defer { repository.flush() }
        let withToken = Self.refetchContext(token: "opaque-token")

        _ = setContextAndWait(repository, withToken)
        _ = setContextAndWait(repository, withToken)

        XCTAssertEqual(fetcher.assignmentTokens, ["opaque-token", "opaque-token"])
    }

    func testRefetchAfterDoesNotReuseFlagsDownloadedWithATokenForARequestWithoutOne() throws {
        let now = Date()
        let fetcher = successFetcher()
        let repository = try makeRefetchRepository(fetcher: fetcher, dateProvider: DateProviderMock(now: now), refetchAfter: 60)
        let withToken = Self.refetchContext(token: "opaque-token")

        _ = setContextAndWait(repository, withToken)
        _ = setContextAndWait(repository)
        XCTAssertEqual(fetcher.assignmentTokens, ["opaque-token", nil])
        repository.flush()
    }

    func testRefetchAfterReusesPersistedFlagsAfterAReloadOnlyWhenNoTokenWasUsed() throws {
        let now = Date()
        for token in [nil, "opaque-token"] as [String?] {
            let scope = FeatureScopeMock()
            let context = Self.refetchContext(token: token)
            let first = try makeRefetchRepository(fetcher: successFetcher(), dateProvider: DateProviderMock(now: now), refetchAfter: 60, scope: scope)
            _ = setContextAndWait(first, context)
            first.flush()

            let fetcher = successFetcher()
            let reloaded = try makeRefetchRepository(fetcher: fetcher, dateProvider: DateProviderMock(now: now.addingTimeInterval(10)), refetchAfter: 60, scope: scope)
            _ = setContextAndWait(reloaded)
            XCTAssertEqual(fetcher.assignmentTokens.count, token == nil ? 0 : 1, "token: \(String(describing: token))")
            reloaded.flush()
        }
    }

    func testRefetchAfterDoesNotReuseAFallbackKeptAfterAnAuthorizationRejection() throws {
        let now = Date()
        var rejects = true
        let fetcher = FlagAssignmentsFetcherMock { _, complete in
            if rejects {
                complete(.failure(.assignmentAuthorizationFailed))
            } else {
                complete(.success(.init(flags: ["flag": .mockAnyBoolean()])))
            }
        }
        let repository = try makeRefetchRepository(
            fetcher: fetcher,
            dateProvider: DateProviderMock(now: now),
            refetchAfter: 300,
            stored: storedFlagsData(age: 120, now: now)
        )
        defer { repository.flush() }
        let withToken = Self.refetchContext(token: "opaque-token")

        _ = setContextAndWait(repository, withToken)
        XCTAssertEqual(repository.state.currentState, .stale)
        rejects = false
        _ = setContextAndWait(repository)

        XCTAssertEqual(fetcher.assignmentTokens, ["opaque-token", nil])
        XCTAssertEqual(repository.state.currentState, .ready)
    }

    func testRefetchAfterSendsTheRequestWhenTheDiskReadIsSlow() throws {
        let now = Date()
        let store = DelayedReadDataStore(storage: [
            "client": .value(try JSONEncoder().encode(storedFlagsData(age: 10, now: now)), dataStoreDefaultKeyVersion)
        ])
        let fetcher = successFetcher()
        let repository = FlagsRepository(
            clientName: "client",
            flagAssignmentsFetcher: fetcher,
            dateProvider: DateProviderMock(now: now),
            featureScope: FeatureScopeMock(dataStore: store),
            flagSelection: nil,
            readTimeout: 0.05,
            initializationTimeout: nil,
            refetchAfter: 60
        )
        defer { store.resumeRead(); store.flush(); repository.flush() }
        wait(for: [store.readStarted], timeout: 1)

        _ = setContextAndWait(repository)

        XCTAssertEqual(fetcher.assignmentTokens.count, 1)
        XCTAssertEqual(repository.state.currentState, .ready)
    }

    func testRefetchAfterWaitsForADiskReadThatFinishesInTime() throws {
        let now = Date()
        let store = DelayedReadDataStore(storage: [
            "client": .value(try JSONEncoder().encode(storedFlagsData(age: 10, now: now)), dataStoreDefaultKeyVersion)
        ])
        let fetcher = successFetcher()
        let repository = FlagsRepository(
            clientName: "client",
            flagAssignmentsFetcher: fetcher,
            dateProvider: DateProviderMock(now: now),
            featureScope: FeatureScopeMock(dataStore: store),
            flagSelection: nil,
            readTimeout: 5,
            initializationTimeout: nil,
            refetchAfter: 60
        )
        defer { store.flush(); repository.flush() }
        wait(for: [store.readStarted], timeout: 1)
        let done = expectation(description: "context set")
        repository.setEvaluationContext(Self.refetchContext) { _ in done.fulfill() }
        store.resumeRead()
        wait(for: [done], timeout: 2)

        XCTAssertEqual(fetcher.assignmentTokens.count, 0)
        XCTAssertEqual(repository.state.currentState, .ready)
    }

    func testRefetchAfterSettingTheClockBackDoesNotMakeFlagsInMemoryYoung() throws {
        let now = Date()
        var uptime: TimeInterval = 1_000
        let dateProvider = DateProviderMock(now: now)
        let fetcher = successFetcher()
        let repository = try makeRefetchRepository(
            fetcher: fetcher,
            dateProvider: dateProvider,
            refetchAfter: 60,
            uptime: { uptime }
        )
        defer { repository.flush() }

        _ = setContextAndWait(repository)
        // 120 s pass on the monotonic clock, but the device clock is set back to the fetch time.
        uptime += 120
        _ = setContextAndWait(repository)
        XCTAssertEqual(fetcher.assignmentTokens.count, 2)

        // Within refetchAfter on both clocks, the flags are reused.
        uptime += 10
        dateProvider.now = now.addingTimeInterval(10)
        _ = setContextAndWait(repository)
        XCTAssertEqual(fetcher.assignmentTokens.count, 2)
    }

    func testRefetchAfterPersistsTheAssignmentTokenMarker() throws {
        for token in [nil, "opaque-token"] as [String?] {
            let scope = FeatureScopeMock()
            let repository = try makeRefetchRepository(fetcher: successFetcher(), dateProvider: DateProviderMock(), refetchAfter: 60, scope: scope)
            let context = Self.refetchContext(token: token)
            _ = setContextAndWait(repository, context)
            repository.flush()
            guard case .value(let data, _)? = scope.dataStoreMock.value(forKey: "client") else {
                return XCTFail("Expected persisted flags")
            }
            let stored = try JSONDecoder().decode(FlagsData.self, from: data)
            XCTAssertEqual(stored.assignmentAuthorized, token != nil)
        }
    }

    func testRefetchAfterReuseDoesNotUseUpARequestSequenceNumber() throws {
        let now = Date()
        let fetcher = successFetcher()
        let repository = try makeRefetchRepository(
            fetcher: fetcher,
            dateProvider: DateProviderMock(now: now),
            refetchAfter: 60,
            stored: storedFlagsData(age: 10, now: now)
        )
        defer { repository.flush() }

        _ = setContextAndWait(repository)
        _ = setContextAndWait(repository, FlagsEvaluationContext(targetingKey: "user-2"))

        XCTAssertEqual(fetcher.diagnostics.count, 1)
        let fetch = try XCTUnwrap(fetcher.diagnostics.first??.fetch)
        XCTAssertEqual(fetch.sequence, 1)
        XCTAssertEqual(fetch.trigger, .initialization)
    }

    func testRefetchAfterDoesNotReuseFlagsPastAnAgeLimit() throws {
        let now = Date()
        for (name, staleAfter, expireAfter) in [("staleAfter", 20, nil), ("expireAfter", nil, 20)] as [(String, TimeInterval?, TimeInterval?)] {
            let fetcher = successFetcher()
            let repository = try makeRefetchRepository(
                fetcher: fetcher,
                dateProvider: DateProviderMock(now: now),
                refetchAfter: 60,
                stored: storedFlagsData(age: 30, now: now),
                staleAfter: staleAfter,
                expireAfter: expireAfter
            )
            _ = setContextAndWait(repository)
            XCTAssertEqual(fetcher.assignmentTokens.count, 1, name)
            repository.flush()
        }
    }

    func testRefetchAfterReusesFlagsUnderTheAgeLimits() throws {
        let now = Date()
        let fetcher = successFetcher()
        let repository = try makeRefetchRepository(
            fetcher: fetcher,
            dateProvider: DateProviderMock(now: now),
            refetchAfter: 60,
            stored: storedFlagsData(age: 10, now: now),
            staleAfter: 120,
            expireAfter: 240
        )
        defer { repository.flush() }

        _ = setContextAndWait(repository)

        XCTAssertEqual(fetcher.assignmentTokens.count, 0)
        XCTAssertEqual(repository.state.currentState, .ready)
    }

    func testRefetchAfterFetchesWhenFlagsInMemoryReachStaleAfterOnTheMonotonicClock() throws {
        let now = Date()
        var uptime: TimeInterval = 1_000
        let dateProvider = DateProviderMock(now: now)
        let fetcher = successFetcher()
        let repository = try makeRefetchRepository(
            fetcher: fetcher,
            dateProvider: dateProvider,
            refetchAfter: 60,
            uptime: { uptime },
            staleAfter: 20
        )
        defer { repository.flush() }

        _ = setContextAndWait(repository)
        // The device clock is set back: only the monotonic clock shows that the flags reached `staleAfter`.
        uptime += 25
        _ = setContextAndWait(repository)

        XCTAssertEqual(fetcher.assignmentTokens.count, 2)
    }

    func testRefetchAfterCountsTheAgeFromTheRequestStart() throws {
        let now = Date()
        var uptime: TimeInterval = 1_000
        let dateProvider = DateProviderMock(now: now)
        // The response arrives 50 s after the request starts.
        let fetcher = FlagAssignmentsFetcherMock { _, complete in
            dateProvider.now = dateProvider.now.addingTimeInterval(50)
            uptime += 50
            complete(.success(.init(flags: ["flag": .mockAnyBoolean()])))
        }
        let repository = try makeRefetchRepository(
            fetcher: fetcher,
            dateProvider: dateProvider,
            refetchAfter: 60,
            uptime: { uptime }
        )
        defer { repository.flush() }

        _ = setContextAndWait(repository)
        // 15 s after the response and 65 s after the request start.
        dateProvider.now = dateProvider.now.addingTimeInterval(15)
        uptime += 15
        _ = setContextAndWait(repository)

        XCTAssertEqual(fetcher.assignmentTokens.count, 2)
    }

    func testRefetchAfterWarnsWhenItIsNotLessThanAnAgeLimit() {
        let cases: [(refetchAfter: TimeInterval, staleAfter: TimeInterval?, expireAfter: TimeInterval?, warning: String?)] = [
            (120, 60, nil, FlagsFeature.refetchAfterNotLessThanAgeLimitWarning),
            (60, nil, 60, FlagsFeature.refetchAfterNotLessThanAgeLimitWarning),
            (30, 60, 120, nil),
            (.infinity, nil, 60, nil),
            (.infinity, nil, nil, FlagsFeature.refetchAfterNeverRefetchesWarning),
        ]
        for testCase in cases {
            let dd = DD.mockWith(logger: CoreLoggerMock())
            defer { dd.reset() }
            let configuration = Flags.Configuration(
                trackEvaluations: false,
                staleAfter: testCase.staleAfter,
                expireAfter: testCase.expireAfter,
                refetchAfter: testCase.refetchAfter
            )
            _ = FlagsFeature(configuration: configuration, featureScope: FeatureScopeMock(), core: FeatureRegistrationCoreMock())
            XCTAssertEqual(dd.logger.warnMessages, testCase.warning.map { [$0] } ?? [], "\(testCase)")
        }
    }

    func testRefetchAfterStorageScopeDependsOnTheClientTokenEnvSiteAndEndpoint() {
        let context = FeatureScopeMock().contextMock
        let scope = FlagsRepository.storageScope(of: context, customFlagsEndpoint: nil)
        XCTAssertEqual(scope, FlagsRepository.storageScope(of: context, customFlagsEndpoint: nil))
        XCTAssertFalse(scope.contains(context.clientToken))
        let others = [
            FlagsRepository.storageScope(of: .mockWith(site: context.site, clientToken: "other-token", env: context.env), customFlagsEndpoint: nil),
            FlagsRepository.storageScope(of: .mockWith(site: context.site, clientToken: context.clientToken, env: "other-env"), customFlagsEndpoint: nil),
            FlagsRepository.storageScope(of: .mockWith(site: context.site == .eu1 ? .us1 : .eu1, clientToken: context.clientToken, env: context.env), customFlagsEndpoint: nil),
            FlagsRepository.storageScope(of: context, customFlagsEndpoint: URL(string: "https://flags.example.com")),
        ]
        XCTAssertFalse(others.contains(scope))
    }

    func testRefetchAfterDoesNotReuseFlagsFromAnotherCustomFlagsEndpoint() throws {
        let now = Date()
        let scope = FeatureScopeMock()
        scope.dataStoreMock.setValue(try JSONEncoder().encode(storedFlagsData(age: 10, now: now)), forKey: "client")
        let fetcher = successFetcher()
        let repository = FlagsRepository(
            clientName: "client",
            flagAssignmentsFetcher: fetcher,
            dateProvider: DateProviderMock(now: now),
            featureScope: scope,
            flagSelection: nil,
            initializationTimeout: nil,
            refetchAfter: 60,
            customFlagsEndpoint: URL(string: "https://flags.example.com")
        )
        scope.dataStore.flush()
        defer { repository.flush() }

        _ = setContextAndWait(repository)

        XCTAssertEqual(fetcher.assignmentTokens.count, 1)
    }

    func testRefetchAfterInfinityLogsAWarning() {
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }
        var configuration = Flags.Configuration(trackEvaluations: false)

        configuration.refetchAfter = 60
        _ = FlagsFeature(configuration: configuration, featureScope: FeatureScopeMock(), core: FeatureRegistrationCoreMock())
        XCTAssertEqual(dd.logger.warnMessages.count, 0)

        configuration.refetchAfter = .infinity
        let feature = FlagsFeature(configuration: configuration, featureScope: FeatureScopeMock(), core: FeatureRegistrationCoreMock())
        XCTAssertEqual(feature.refetchAfter, .infinity)
        XCTAssertEqual(dd.logger.warnMessages.count, 1)
        XCTAssertTrue(dd.logger.warnMessages[0].contains("refetchAfter"))
    }

    func testRefetchAfterNormalizesInvalidValuesToZero() {
        for value in [-1, TimeInterval.nan] {
            var configuration = Flags.Configuration(trackEvaluations: false)
            configuration.refetchAfter = value
            let feature = FlagsFeature(configuration: configuration, featureScope: FeatureScopeMock(), core: FeatureRegistrationCoreMock())
            XCTAssertEqual(feature.refetchAfter, 0)
        }
    }

    func testRefetchAfterDoesNotReuseFlagsForACanonicallyEquivalentTargetingKey() throws {
        let fetcher = successFetcher()
        let repository = try makeRefetchRepository(fetcher: fetcher, dateProvider: DateProviderMock(now: Date()), refetchAfter: 60)
        defer { repository.flush() }

        _ = setContextAndWait(repository, FlagsEvaluationContext(targetingKey: "caf\u{E9}"))
        _ = setContextAndWait(repository, FlagsEvaluationContext(targetingKey: "cafe\u{301}"))

        XCTAssertEqual(fetcher.assignmentTokens.count, 2)
    }

    func testRefetchAfterDoesNotReuseARejectedFallbackAfterAnotherContextFails() throws {
        let now = Date()
        var responses: [Result<FlagAssignmentsResponse, FlagsError>] = [
            .failure(.assignmentAuthorizationFailed),
            .failure(.networkError(URLError(.notConnectedToInternet))),
            .success(.init(flags: ["flag": .mockAnyBoolean()])),
        ]
        let fetcher = FlagAssignmentsFetcherMock { _, complete in complete(responses.removeFirst()) }
        let repository = try makeRefetchRepository(
            fetcher: fetcher,
            dateProvider: DateProviderMock(now: now),
            refetchAfter: 300,
            stored: storedFlagsData(age: 120, now: now)
        )
        defer { repository.flush() }

        _ = setContextAndWait(repository, Self.refetchContext(token: "opaque-token"))
        _ = setContextAndWait(repository, FlagsEvaluationContext(targetingKey: "user-2"))
        _ = setContextAndWait(repository)

        XCTAssertEqual(fetcher.assignmentTokens, ["opaque-token", nil, nil])
    }

    func testRefetchAfterSupersededCallDuringTheDiskWaitSendsNoRequest() throws {
        let now = Date()
        let store = DelayedReadDataStore(storage: [
            "client": .value(try JSONEncoder().encode(storedFlagsData(age: 10, now: now)), dataStoreDefaultKeyVersion)
        ])
        let fetcher = successFetcher()
        let repository = FlagsRepository(
            clientName: "client",
            flagAssignmentsFetcher: fetcher,
            dateProvider: DateProviderMock(now: now),
            featureScope: FeatureScopeMock(dataStore: store),
            flagSelection: nil,
            readTimeout: 5,
            initializationTimeout: nil,
            refetchAfter: 60
        )
        defer { store.flush(); repository.flush() }
        wait(for: [store.readStarted], timeout: 1)
        let first = expectation(description: "first")
        let second = expectation(description: "second")
        repository.setEvaluationContext(Self.refetchContext) { _ in first.fulfill() }
        repository.setEvaluationContext(Self.refetchContext) { _ in second.fulfill() }
        store.resumeRead()
        wait(for: [first, second], timeout: 2)

        XCTAssertEqual(fetcher.assignmentTokens.count, 0)
    }

    func testRefetchAfterResetDuringTheDiskWaitSendsNoRequest() throws {
        let now = Date()
        let store = DelayedReadDataStore(storage: [
            "client": .value(try JSONEncoder().encode(storedFlagsData(age: 10, now: now)), dataStoreDefaultKeyVersion)
        ])
        let fetcher = successFetcher()
        let repository = FlagsRepository(
            clientName: "client",
            flagAssignmentsFetcher: fetcher,
            dateProvider: DateProviderMock(now: now),
            featureScope: FeatureScopeMock(dataStore: store),
            flagSelection: nil,
            readTimeout: 5,
            initializationTimeout: nil,
            refetchAfter: 60
        )
        defer { store.resumeRead(); store.flush(); repository.flush() }
        wait(for: [store.readStarted], timeout: 1)
        let done = expectation(description: "done")
        repository.setEvaluationContext(Self.refetchContext) { _ in done.fulfill() }
        repository.reset()
        wait(for: [done], timeout: 2)

        XCTAssertEqual(fetcher.assignmentTokens.count, 0)
    }

    func testRefetchAfterFetchesAfterARejectionWithNoFallback() throws {
        let now = Date()
        var rejects = true
        let fetcher = FlagAssignmentsFetcherMock { _, complete in
            complete(rejects ? .failure(.assignmentAuthorizationFailed) : .success(.init(flags: ["flag": .mockAnyBoolean()])))
        }
        let repository = try makeRefetchRepository(
            fetcher: fetcher,
            dateProvider: DateProviderMock(now: now),
            refetchAfter: 60,
            stored: storedFlagsData(age: 10, now: now)
        )
        defer { repository.flush() }
        let user2 = FlagsEvaluationContext(targetingKey: "user-2", attributes: [AssignmentAuthorization.contextAttribute: .string("t")])

        _ = setContextAndWait(repository, user2)
        rejects = false
        _ = setContextAndWait(repository)

        XCTAssertEqual(fetcher.assignmentTokens, ["t", nil])
    }

    func testRefetchAfterRequestSupersededDuringTheDiskReadDoesNotInstallItsFlags() throws {
        let now = Date()
        let store = DelayedReadDataStore(storage: [
            "client": .value(try JSONEncoder().encode(storedFlagsData(age: 10, now: now)), dataStoreDefaultKeyVersion)
        ])
        let fetcher = successFetcher()
        let repository = FlagsRepository(
            clientName: "client",
            flagAssignmentsFetcher: fetcher,
            dateProvider: DateProviderMock(now: now),
            featureScope: FeatureScopeMock(dataStore: store),
            flagSelection: nil,
            readTimeout: 5,
            initializationTimeout: nil,
            refetchAfter: 60
        )
        defer { store.flush(); repository.flush() }
        wait(for: [store.readStarted], timeout: 1)
        let other = FlagsEvaluationContext(targetingKey: "user-2")
        let done = expectation(description: "both set")
        done.expectedFulfillmentCount = 2
        repository.setEvaluationContext(Self.refetchContext) { _ in done.fulfill() }
        repository.setEvaluationContext(other) { _ in done.fulfill() }
        store.resumeRead()
        wait(for: [done], timeout: 2)

        XCTAssertEqual(repository.context, other)
        XCTAssertEqual(repository.state.currentState, .ready)
    }
}

/// `Flags.Configuration.expireAfter`: the maximum age of served flags from their request.
final class FlagsExpireAfterTests: XCTestCase {
    private final class ExpiryScheduler {
        var calls: [(delay: TimeInterval, work: () -> Void)] = []
        var cancelled: [Int] = []
        var delays: [TimeInterval] { calls.map(\.delay) }
        var activeCount: Int { calls.count - cancelled.count }

        func schedule(_ delay: TimeInterval, _ work: @escaping () -> Void) -> FlagsInitializationTimeoutCancellation {
            let index = calls.count
            calls.append((delay, work))
            return { [weak self] in self?.cancelled.append(index) }
        }
    }

    private let context = FlagsEvaluationContext(targetingKey: "subject")
    private var failFetch = false
    /// When set, the fetch keeps its completion here instead of completing.
    private var deferFetch = false
    private var pendingFetches: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
    private let success: Result<FlagAssignmentsResponse, FlagsError> = .success(FlagAssignmentsResponse(flags: ["flag": .mockAnyBoolean()]))
    private let failure: Result<FlagAssignmentsResponse, FlagsError> = .failure(.networkError(URLError(.notConnectedToInternet)))

    private func makeRepository(
        expireAfter: TimeInterval?,
        clock: DateProviderMock,
        scheduler: ExpiryScheduler,
        staleAfter: TimeInterval? = nil,
        dataStore: any DataStore = DataStoreMock(),
        notificationCenter: NotificationCenter = NotificationCenter(),
        initializationTimeout: TimeInterval? = nil,
        scheduleInitializationTimeout: FlagsInitializationTimeoutScheduler? = nil,
        uptime: @escaping () -> TimeInterval = { 0 }
    ) -> FlagsRepository {
        FlagsRepository(
            clientName: "client",
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { [unowned self] _, completion in
                if self.deferFetch {
                    self.pendingFetches.append(completion)
                } else {
                    completion(self.failFetch ? self.failure : self.success)
                }
            },
            dateProvider: clock,
            featureScope: FeatureScopeMock(dataStore: dataStore),
            flagSelection: nil,
            initializationTimeout: initializationTimeout,
            staleAfter: staleAfter,
            expireAfter: expireAfter,
            uptime: uptime,
            scheduleInitializationTimeout: scheduleInitializationTimeout,
            scheduleExpirationCheck: scheduler.schedule,
            notificationCenter: notificationCenter
        )
    }

    private func cachedStore(date: Any?, context: FlagsEvaluationContext? = nil) throws -> DataStoreMock {
        let cached = FlagsData(
            flags: ["flag": .mockAnyBoolean()],
            context: context ?? self.context,
            date: Date(timeIntervalSince1970: 0)
        )
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(cached)) as? [String: Any])
        json["date"] = date
        return DataStoreMock(
            storage: ["client": .value(try JSONSerialization.data(withJSONObject: json), dataStoreDefaultKeyVersion)]
        )
    }

    /// `Date` encodes as seconds since 2001-01-01.
    private func storedDate(_ timeIntervalSince1970: TimeInterval) -> TimeInterval {
        Date(timeIntervalSince1970: timeIntervalSince1970).timeIntervalSinceReferenceDate
    }

    // MARK: - Limits

    func testThereIsNoLimitByDefault() {
        XCTAssertNil(Flags.Configuration().expireAfter)
        for limit in [nil, .infinity] as [TimeInterval?] {
            let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
            let scheduler = ExpiryScheduler()
            let repository = makeRepository(expireAfter: limit, clock: clock, scheduler: scheduler)
            repository.setEvaluationContext(context) { _ in }
            XCTAssertEqual(scheduler.delays, [], "\(String(describing: limit))")
            clock.now = Date(timeIntervalSince1970: 1_000 + 10 * 365 * 24 * 60 * 60)
            XCTAssertNotNil(repository.flagAssignment(for: "flag"), "\(String(describing: limit))")
            XCTAssertEqual(repository.state.currentState, .ready, "\(String(describing: limit))")
            repository.flush()
        }
    }

    /// A limit of 0, a negative limit and NaN serve no flags: a response is over the limit at its install.
    func testZeroOrNegativeLimitServesNoFlags() {
        for limit in [0, -1, -.infinity, .nan] as [TimeInterval] {
            let repository = makeRepository(
                expireAfter: limit,
                clock: DateProviderMock(now: Date(timeIntervalSince1970: 1_000)),
                scheduler: ExpiryScheduler()
            )
            var result: Result<Void, FlagsError>?
            repository.setEvaluationContext(context) { result = $0 }
            guard case .failure(.flagsExpired)? = result else {
                return XCTFail("\(limit): expected flagsExpired, got \(String(describing: result))")
            }
            XCTAssertEqual(repository.state.currentState, .error, "\(limit)")
            XCTAssertNil(repository.flagAssignment(for: "flag"), "\(limit)")
            repository.flush()
        }
    }

    // MARK: - Age from the request start

    func testTheAgeCountsFromTheRequestStart() throws {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        let dataStore = DataStoreMock()
        var uptime: TimeInterval = 500
        deferFetch = true
        let repository = makeRepository(expireAfter: 60, clock: clock, scheduler: scheduler, dataStore: dataStore) { uptime }
        repository.setEvaluationContext(context) { _ in }
        // The response arrives 20 s after the request.
        uptime = 520
        clock.now = Date(timeIntervalSince1970: 1_020)
        pendingFetches.removeFirst()(success)
        XCTAssertEqual(repository.state.currentState, .ready)
        XCTAssertEqual(scheduler.delays, [40])
        repository.flush()

        // The persisted time is the request start too.
        guard case .value(let data, _)? = dataStore.storage["client"] else {
            return XCTFail("expected stored flags")
        }
        XCTAssertEqual(try JSONDecoder().decode(FlagsData.self, from: data).date, Date(timeIntervalSince1970: 1_000))

        // A read uses the wall clock from the request start.
        clock.now = Date(timeIntervalSince1970: 1_060)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        XCTAssertEqual(repository.state.currentState, .error)
    }

    func testResponseThatReachesTheLimitBeforeTheInstallIsFlagsExpired() {
        // Each monotonic read is 100 s after the one before, so the response is 100 s old at the install.
        var uptime: TimeInterval = 0
        let repository = makeRepository(
            expireAfter: 50,
            clock: DateProviderMock(now: Date(timeIntervalSince1970: 1_000)),
            scheduler: ExpiryScheduler(),
            uptime: {
                uptime += 100
                return uptime
            }
        )
        var result: Result<Void, FlagsError>?
        repository.setEvaluationContext(context) { result = $0 }
        guard case .failure(.flagsExpired)? = result else {
            return XCTFail("expected flagsExpired, got \(String(describing: result))")
        }
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        repository.flush()
    }

    // MARK: - Other contexts

    /// After the flags of one context expire, a failure for another context reports its own error.
    func testAFailureOfAnotherContextAfterExpirationReportsItsOwnError() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: 60, clock: clock, scheduler: scheduler) { uptime }
        repository.setEvaluationContext(context) { _ in }
        uptime = 60
        clock.now = Date(timeIntervalSince1970: 1_060)
        scheduler.calls[0].work()
        XCTAssertEqual(repository.state.currentState, .error)

        deferFetch = true
        var result: Result<Void, FlagsError>?
        repository.setEvaluationContext(FlagsEvaluationContext(targetingKey: "other")) { result = $0 }
        // The client served the expired flags, so reads report the expiration, but the failure is the request's own.
        XCTAssertEqual(repository.evaluationSnapshot(for: "flag").error, .general)
        pendingFetches.removeFirst()(failure)
        guard case .failure(.networkError)? = result else {
            return XCTFail("expected networkError, got \(String(describing: result))")
        }
        repository.flush()
    }

    /// An older request for the same context gets a response over the limit while the latest request is in flight.
    /// The latest request then fails, and its failure reports the expiration.
    func testAFailureOfTheLatestRequestAfterAnOlderOverAgeResponseReportsFlagsExpired() {
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        deferFetch = true
        let repository = makeRepository(
            expireAfter: 60,
            clock: DateProviderMock(now: Date(timeIntervalSince1970: 1_000)),
            scheduler: scheduler
        ) { uptime }
        var olderResult: Result<Void, FlagsError>?
        var latestResult: Result<Void, FlagsError>?
        repository.setEvaluationContext(context) { olderResult = $0 }
        uptime = 10
        repository.setEvaluationContext(context) { latestResult = $0 }

        // The older response arrives 70 s after its request.
        uptime = 70
        pendingFetches.removeFirst()(success)
        XCTAssertEqual(repository.state.currentState, .error)
        guard case .failure(.flagsExpired)? = olderResult else {
            return XCTFail("expected flagsExpired for the older request, got \(String(describing: olderResult))")
        }

        pendingFetches.removeFirst()(failure)
        guard case .failure(.flagsExpired)? = latestResult else {
            return XCTFail("expected flagsExpired for the latest request, got \(String(describing: latestResult))")
        }
        XCTAssertEqual(repository.state.currentState, .error)
        repository.flush()
    }

    /// With `experimentationOptOutMode: .immediate`, the first context update installs the startup cache. A cache that
    /// is past the limit, with its age timer still pending, must not announce the first flags.
    func testAnExpiredStartupCacheDoesNotAnnounceTheFirstFlagsAtTheFirstContextUpdate() throws {
        let policy = try context.experimentationOptOut(mode: .immediate)
        let cached = FlagsData(
            flags: ["cached": .mockAnyBoolean()],
            context: context,
            date: Date(timeIntervalSince1970: 990),
            experimentationOptOutPolicy: policy
        )
        let dataStore = DataStoreMock(
            storage: ["client": .value(try JSONEncoder().encode(cached), dataStoreDefaultKeyVersion)]
        )
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = FlagsRepository(
            clientName: "client",
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { [unowned self] _, completion in
                self.pendingFetches.append(completion)
            },
            dateProvider: clock,
            featureScope: FeatureScopeMock(dataStore: dataStore),
            flagSelection: nil,
            initializationTimeout: nil,
            expireAfter: 60,
            uptime: { uptime },
            experimentationOptOutMode: .immediate,
            scheduleExpirationCheck: scheduler.schedule
        )
        // The cache is 10 s old at launch, so its age timer is due at 50 s.
        XCTAssertEqual(scheduler.delays, [50])

        // Both clocks pass the limit, and the age timer has not run yet.
        uptime = 100
        clock.now = Date(timeIntervalSince1970: 1_100)
        let announced = expectation(description: "first flags")
        let events = ReadWriteLock<[[String]]>(wrappedValue: [])
        let subscription = repository.onFirstFlags { event in
            events.mutate { $0.append(event.flagsChanged) }
            announced.fulfill()
        }
        repository.setEvaluationContext(context) { _ in }
        XCTAssertNil(repository.flagAssignment(for: "cached"))
        pendingFetches.removeFirst()(.success(FlagAssignmentsResponse(flags: ["fresh": .mockAnyBoolean()])))
        wait(for: [announced], timeout: 2)
        XCTAssertEqual(events.wrappedValue, [["fresh"]])
        withExtendedLifetime(subscription) {}
        repository.flush()
    }

    /// A cache of another context that was already past the limit at launch was never served, so neither the reads nor
    /// the failure of the first request report its expiration.
    func testAnExpiredCacheOfAnotherContextAtLaunchDoesNotReportTheExpiration() throws {
        let repository = makeRepository(
            expireAfter: 60,
            clock: DateProviderMock(now: Date(timeIntervalSince1970: 1_000)),
            scheduler: ExpiryScheduler(),
            dataStore: try cachedStore(date: storedDate(0))
        )
        deferFetch = true
        var result: Result<Void, FlagsError>?
        repository.setEvaluationContext(FlagsEvaluationContext(targetingKey: "other")) { result = $0 }
        // `FlagsClient` reports `providerNotReady` for a read with no error.
        XCTAssertNil(repository.evaluationSnapshot(for: "flag").error)
        pendingFetches.removeFirst()(failure)
        guard case .failure(.networkError)? = result else {
            return XCTFail("expected networkError, got \(String(describing: result))")
        }
        XCTAssertNil(repository.evaluationSnapshot(for: "flag").error)
        repository.flush()
    }

    // MARK: - Initialization timeout and pending cache reads

    /// The initialization timeout can run before the age timer. With the device clock set back, a startup cache past its
    /// monotonic deadline still passes the wall-clock check. The timeout retires it instead of publishing `stale`.
    func testTheInitializationTimeoutRetiresAStartupCachePastItsMonotonicDeadline() throws {
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        var timeoutAction: (() -> Void)?
        // The cache is 10 s old at launch, so its monotonic deadline is at 50 s.
        let repository = makeRepository(
            expireAfter: 60,
            clock: DateProviderMock(now: Date(timeIntervalSince1970: 1_000)),
            scheduler: scheduler,
            dataStore: try cachedStore(date: storedDate(990)),
            initializationTimeout: 5,
            scheduleInitializationTimeout: { _, action in
                timeoutAction = action
                return {}
            }
        ) { uptime }
        XCTAssertEqual(scheduler.delays, [50])

        // The monotonic deadline passes. The device clock stays at launch time, and the age timer has not run.
        uptime = 100
        deferFetch = true
        var result: Result<Void, FlagsError>?
        repository.setEvaluationContext(context) { result = $0 }
        try XCTUnwrap(timeoutAction)()

        guard case .failure(.initializationTimedOut)? = result else {
            return XCTFail("expected initializationTimedOut, got \(String(describing: result))")
        }
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        XCTAssertEqual(repository.evaluationSnapshot(for: "flag").error, .general)
        XCTAssertEqual(dd.logger.warnMessages.filter { $0.contains("expireAfter") }.count, 1)

        // A failed fetch cannot select the retired cache, and the limit stays the cause.
        pendingFetches.removeFirst()(failure)
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        repository.flush()
    }

    /// A response over the limit supersedes a startup cache read that is still in progress. A cache whose stored time
    /// is after now gets age 0, so without this rule a later failed fetch could serve it.
    func testAnOverAgeResponseSupersedesAPendingStartupCacheRead() throws {
        let stored = try XCTUnwrap(try cachedStore(date: storedDate(2_000)).storage["client"])
        let dataStore = DelayedReadDataStore(storage: ["client": stored])
        var uptime: TimeInterval = 0
        let repository = makeRepository(
            expireAfter: 60,
            clock: DateProviderMock(now: Date(timeIntervalSince1970: 1_000)),
            scheduler: ExpiryScheduler(),
            dataStore: dataStore
        ) { uptime }
        wait(for: [dataStore.readStarted], timeout: 1)

        // An earlier request fails while the cache read is in progress, so its completion waits for the read.
        deferFetch = true
        let earlierCompleted = expectation(description: "earlier request completed")
        var earlier: Result<Void, FlagsError>?
        repository.setEvaluationContext(context) {
            earlier = $0
            earlierCompleted.fulfill()
        }
        var result: Result<Void, FlagsError>?
        repository.setEvaluationContext(context) { result = $0 }
        pendingFetches.removeFirst()(failure)

        // The latest response arrives 100 s after its request.
        uptime = 100
        pendingFetches.removeFirst()(success)
        guard case .failure(.flagsExpired)? = result else {
            return XCTFail("expected flagsExpired, got \(String(describing: result))")
        }
        // The rejection releases the waiting completion before the read finishes.
        wait(for: [earlierCompleted], timeout: 1)
        guard case .failure(.networkError)? = earlier else {
            return XCTFail("expected networkError, got \(String(describing: earlier))")
        }

        dataStore.resumeRead()
        dataStore.flush()
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.flagAssignment(for: "flag"))

        // A later failed fetch does not serve the late cache.
        repository.setEvaluationContext(context) { result = $0 }
        pendingFetches.removeFirst()(failure)
        guard case .failure(.flagsExpired)? = result else {
            return XCTFail("expected flagsExpired, got \(String(describing: result))")
        }
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        repository.flush()
    }

    /// A startup cache with a stored time after now that loads during the request gets a later deadline than the
    /// request. A response over the limit still drops it, so a later failed fetch cannot serve it.
    func testAnOverAgeResponseDropsAStartupCacheThatLoadedDuringTheRequest() throws {
        let stored = try XCTUnwrap(try cachedStore(date: storedDate(2_000)).storage["client"])
        let dataStore = DelayedReadDataStore(storage: ["client": stored])
        var uptime: TimeInterval = 0
        let repository = makeRepository(
            expireAfter: 60,
            clock: DateProviderMock(now: Date(timeIntervalSince1970: 1_000)),
            scheduler: ExpiryScheduler(),
            dataStore: dataStore
        ) { uptime }
        wait(for: [dataStore.readStarted], timeout: 1)
        deferFetch = true
        var result: Result<Void, FlagsError>?
        repository.setEvaluationContext(context) { result = $0 }

        // The cache loads 50 s after the request starts, so its deadline (110 s) is after the request's (60 s).
        uptime = 50
        dataStore.resumeRead()
        dataStore.flush()

        uptime = 100
        pendingFetches.removeFirst()(success)
        guard case .failure(.flagsExpired)? = result else {
            return XCTFail("expected flagsExpired, got \(String(describing: result))")
        }

        repository.setEvaluationContext(context) { result = $0 }
        pendingFetches.removeFirst()(failure)
        guard case .failure(.flagsExpired)? = result else {
            return XCTFail("expected flagsExpired, got \(String(describing: result))")
        }
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        repository.flush()
    }

    // MARK: - Timer

    func testTheTimerRetiresTheFlagsAndAFailedRefreshKeepsTheCause() {
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: 60, clock: clock, scheduler: scheduler) { uptime }
        repository.setEvaluationContext(context) { _ in }
        XCTAssertEqual(repository.state.currentState, .ready)
        XCTAssertEqual(scheduler.delays, [60])

        // A failed refresh inside the limit keeps the flags as `stale`, with the age of the first request.
        failFetch = true
        uptime = 30
        clock.now = Date(timeIntervalSince1970: 1_030)
        var result: Result<Void, FlagsError>?
        repository.setEvaluationContext(context) { result = $0 }
        guard case .failure(.networkError)? = result else {
            return XCTFail("expected networkError, got \(String(describing: result))")
        }
        XCTAssertEqual(repository.state.currentState, .stale)
        XCTAssertEqual(scheduler.delays, [60])

        uptime = 60
        clock.now = Date(timeIntervalSince1970: 1_060)
        scheduler.calls[0].work()
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        XCTAssertNil(repository.context)
        XCTAssertNil(repository.flagAssignments())
        XCTAssertNil(repository.assignmentsSnapshot())

        // A failed refresh after the retirement keeps the limit as the cause, and does not bring the flags back.
        repository.setEvaluationContext(context) { result = $0 }
        guard case .failure(.flagsExpired)? = result else {
            return XCTFail("expected flagsExpired, got \(String(describing: result))")
        }
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        // One warning for each episode.
        XCTAssertEqual(dd.logger.warnMessages.filter { $0.contains("expireAfter") }.count, 1)

        // A new response returns the state to ready, with a new limit from its request.
        failFetch = false
        repository.setEvaluationContext(context) { result = $0 }
        guard case .success? = result else {
            return XCTFail("expected success, got \(String(describing: result))")
        }
        XCTAssertEqual(repository.state.currentState, .ready)
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        XCTAssertEqual(scheduler.delays, [60, 60])
        repository.flush()
    }

    func testARefreshBeforeTheLimitRestartsTheAge() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: 60, clock: clock, scheduler: scheduler) { uptime }
        repository.setEvaluationContext(context) { _ in }
        uptime = 50
        clock.now = Date(timeIntervalSince1970: 1_050)
        repository.setEvaluationContext(context) { _ in }
        XCTAssertEqual(scheduler.delays, [60, 60])
        XCTAssertEqual(scheduler.cancelled, [0])
        XCTAssertEqual(scheduler.activeCount, 1)

        // The timer of the first response cannot retire the new flags.
        uptime = 60
        clock.now = Date(timeIntervalSince1970: 1_060)
        scheduler.calls[0].work()
        XCTAssertEqual(repository.state.currentState, .ready)
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))

        uptime = 110
        clock.now = Date(timeIntervalSince1970: 1_110)
        scheduler.calls[1].work()
        XCTAssertEqual(repository.state.currentState, .error)
        repository.flush()
    }

    /// The monotonic clock decides at the timer. A device clock set back does not keep the flags.
    func testTheTimerRetiresTheFlagsWhenTheWallClockMovesBack() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 500
        let repository = makeRepository(expireAfter: 60, clock: clock, scheduler: scheduler) { uptime }
        repository.setEvaluationContext(context) { _ in }
        // The device clock goes back 1 h. Reads use the wall clock only, so they still serve the flags.
        clock.now = Date(timeIntervalSince1970: 1_000 - 3_600)
        uptime = 559
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        uptime = 560
        scheduler.calls[0].work()
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        repository.flush()
    }

    /// After a device clock set back, the device can sleep past the limit while neither timer deadline is due.
    /// A clock change re-arms the timer from the monotonic clock.
    func testAClockChangeReArmsTheTimerFromTheMonotonicClock() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        let notificationCenter = NotificationCenter()
        var uptime: TimeInterval = 0
        let repository = makeRepository(
            expireAfter: 60,
            clock: clock,
            scheduler: scheduler,
            notificationCenter: notificationCenter
        ) { uptime }
        repository.setEvaluationContext(context) { _ in }
        XCTAssertEqual(scheduler.delays, [60])

        clock.now = Date(timeIntervalSince1970: 1_000 - 3_600)
        uptime = 10
        notificationCenter.post(name: .NSSystemClockDidChange, object: nil)
        XCTAssertEqual(scheduler.delays, [60, 50])
        XCTAssertEqual(scheduler.activeCount, 1)
        XCTAssertEqual(repository.state.currentState, .ready)

        uptime = 60
        notificationCenter.post(name: .NSSystemClockDidChange, object: nil)
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        XCTAssertEqual(scheduler.activeCount, 0)

        // With no timer, a clock change does nothing.
        notificationCenter.post(name: .NSSystemClockDidChange, object: nil)
        XCTAssertEqual(scheduler.calls.count, 2)
        repository.flush()
    }

    /// A timer that wakes early (for example, at a wall deadline after a clock step forward) waits for the rest.
    func testAnEarlyTimerWaitsForTheRestOfTheMonotonicLimit() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: 60, clock: clock, scheduler: scheduler) { uptime }
        repository.setEvaluationContext(context) { _ in }
        uptime = 45
        scheduler.calls[0].work()
        XCTAssertEqual(repository.state.currentState, .ready)
        XCTAssertEqual(scheduler.delays, [60, 15])
        uptime = 60
        scheduler.calls[1].work()
        XCTAssertEqual(repository.state.currentState, .error)
        repository.flush()
    }

    func testTheLimitPassesWhileARefreshIsInFlight() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: 60, clock: clock, scheduler: scheduler) { uptime }
        repository.setEvaluationContext(context) { _ in }

        deferFetch = true
        uptime = 50
        clock.now = Date(timeIntervalSince1970: 1_050)
        var result: Result<Void, FlagsError>?
        repository.setEvaluationContext(context) { result = $0 }
        XCTAssertEqual(repository.state.currentState, .reconciling)
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))

        uptime = 60
        clock.now = Date(timeIntervalSince1970: 1_060)
        scheduler.calls[0].work()
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.flagAssignment(for: "flag"))

        pendingFetches.removeFirst()(failure)
        guard case .failure(.flagsExpired)? = result else {
            return XCTFail("expected flagsExpired, got \(String(describing: result))")
        }
        XCTAssertEqual(repository.state.currentState, .error)
        repository.flush()
    }

    func testResetAndDeallocationCancelTheTimer() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        let repository = makeRepository(expireAfter: 60, clock: clock, scheduler: scheduler)
        repository.setEvaluationContext(context) { _ in }
        repository.reset()
        XCTAssertEqual(scheduler.cancelled, [0])
        scheduler.calls[0].work()
        XCTAssertEqual(repository.state.currentState, .notReady)

        var other: FlagsRepository? = makeRepository(expireAfter: 60, clock: clock, scheduler: scheduler)
        other?.setEvaluationContext(context) { _ in }
        other?.flush()
        other = nil
        XCTAssertEqual(scheduler.cancelled, [0, 1])
    }

    // MARK: - Reads

    func testAReadAppliesTheWallClockLimitWithoutTheTimer() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        let repository = makeRepository(expireAfter: 60, clock: clock, scheduler: scheduler)
        repository.setEvaluationContext(context) { _ in }
        clock.now = Date(timeIntervalSince1970: 1_060)
        XCTAssertNil(repository.assignmentsSnapshot())
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        repository.flush()
    }

    /// Reads never read the monotonic clock.
    func testReadsDoNotReadTheMonotonicClock() {
        var reads = 0
        let repository = makeRepository(
            expireAfter: 60,
            clock: DateProviderMock(now: Date(timeIntervalSince1970: 1_000)),
            scheduler: ExpiryScheduler(),
            uptime: {
                reads += 1
                return 0
            }
        )
        repository.setEvaluationContext(context) { _ in }
        let readsAfterFetch = reads
        _ = repository.flagAssignment(for: "flag")
        _ = repository.context
        _ = repository.flagAssignments()
        _ = repository.assignmentsSnapshot()
        XCTAssertEqual(reads, readsAfterFetch)
        repository.flush()
    }

    // MARK: - Context switch

    func testAContextSwitchNeverServesThePreviousContextFlags() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let repository = makeRepository(expireAfter: 60, clock: clock, scheduler: ExpiryScheduler())
        repository.setEvaluationContext(FlagsEvaluationContext(targetingKey: "a")) { _ in }
        failFetch = true
        repository.setEvaluationContext(FlagsEvaluationContext(targetingKey: "b")) { _ in }
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        XCTAssertNil(repository.context)
        repository.flush()
    }

    /// Cached flags of the new context that reach the limit return defaults until new flags are installed.
    func testCachedFlagsOfTheNewContextThatReachTheLimitReturnDefaults() throws {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        let dataStore = try cachedStore(date: storedDate(900))
        deferFetch = true
        let repository = makeRepository(expireAfter: 150, clock: clock, scheduler: scheduler, dataStore: dataStore)
        repository.setEvaluationContext(context) { _ in }
        XCTAssertEqual(repository.state.currentState, .reconciling)
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))

        clock.now = Date(timeIntervalSince1970: 1_050)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        XCTAssertEqual(repository.state.currentState, .error)

        pendingFetches.removeFirst()(success)
        XCTAssertEqual(repository.state.currentState, .ready)
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        repository.flush()
    }

    // MARK: - Local cache

    func testCachedFlagsHaveOnlyTheRestOfTheLimit() throws {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        let dataStore = try cachedStore(date: storedDate(900))
        failFetch = true
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: 150, clock: clock, scheduler: scheduler, dataStore: dataStore) { uptime }
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        // The flags were requested 100 s before this process loaded them.
        XCTAssertEqual(scheduler.delays, [50])
        repository.setEvaluationContext(context) { _ in }
        XCTAssertEqual(repository.state.currentState, .stale)

        uptime = 50
        scheduler.calls[0].work()
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        repository.flush()
    }

    func testCachedFlagsOverTheLimitAreNotServed() throws {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        let dataStore = try cachedStore(date: storedDate(800))
        failFetch = true
        let repository = makeRepository(expireAfter: 150, clock: clock, scheduler: scheduler, dataStore: dataStore)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        XCTAssertNil(repository.context)
        XCTAssertNil(repository.flagAssignments())
        XCTAssertEqual(scheduler.delays, [])
        var result: Result<Void, FlagsError>?
        repository.setEvaluationContext(context) { result = $0 }
        guard case .failure(.flagsExpired)? = result else {
            return XCTFail("expected flagsExpired, got \(String(describing: result))")
        }
        XCTAssertEqual(repository.state.currentState, .error)
        repository.flush()
    }

    /// A stored time after now (a device clock set back) is tolerated: the flags count as age 0 at the load.
    func testCachedFlagsWithAFutureTimeHaveAtMostTheLimitFromTheLoad() throws {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        let dataStore = try cachedStore(date: storedDate(5_000))
        let repository = makeRepository(expireAfter: 150, clock: clock, scheduler: scheduler, dataStore: dataStore)
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        XCTAssertEqual(scheduler.delays, [150])
    }

    /// Flags with no stored time fail closed: the client loads no flags, with or without a limit. Each load would
    /// otherwise give them a full limit again.
    func testCachedFlagsWithoutAStoredTimeAreNotLoaded() throws {
        for expireAfter in [150, nil] as [TimeInterval?] {
            for date in [nil, NSNull()] as [Any?] {
                let scheduler = ExpiryScheduler()
                let repository = makeRepository(
                    expireAfter: expireAfter,
                    clock: DateProviderMock(now: Date(timeIntervalSince1970: 1_000)),
                    scheduler: scheduler,
                    dataStore: try cachedStore(date: date)
                )
                let name = "expireAfter=\(String(describing: expireAfter)), date=\(String(describing: date))"
                XCTAssertNil(repository.flagAssignment(for: "flag"), name)
                XCTAssertEqual(scheduler.delays, [], name)
            }
        }
    }

    /// A stored time that does not decode fails closed: the client loads no flags.
    func testCachedFlagsWithAnInvalidStoredTimeAreNotLoaded() throws {
        for date in ["yesterday", true, ["seconds": 1]] as [Any] {
            let dataStore = try cachedStore(date: date)
            let repository = makeRepository(
                expireAfter: 150,
                clock: DateProviderMock(now: Date(timeIntervalSince1970: 1_000)),
                scheduler: ExpiryScheduler(),
                dataStore: dataStore
            )
            XCTAssertNil(repository.flagAssignment(for: "flag"), "\(date)")
        }
    }

    /// The evaluation telemetry opt-out of cached flags outlives the flags, until the app requests a context.
    func testCachedFlagsKeepTheTelemetryOptOutAfterTheLimit() throws {
        let optedOut = FlagsEvaluationContext(
            targetingKey: "subject",
            attributes: ["dd_evaluation_telemetry_opt_out": .bool(true)]
        )
        // The timer retires the cached flags.
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let retired = makeRepository(
            expireAfter: 150,
            clock: clock,
            scheduler: scheduler,
            dataStore: try cachedStore(date: storedDate(900), context: optedOut)
        ) { uptime }
        XCTAssertTrue(retired.evaluationSnapshot(for: "flag").telemetryOptedOut)
        uptime = 50
        scheduler.calls[0].work()
        XCTAssertNil(retired.flagAssignment(for: "flag"))
        XCTAssertTrue(retired.evaluationSnapshot(for: "flag").telemetryOptedOut)

        // The load rejects the cached flags.
        let rejected = makeRepository(
            expireAfter: 150,
            clock: clock,
            scheduler: ExpiryScheduler(),
            dataStore: try cachedStore(date: storedDate(800), context: optedOut)
        )
        XCTAssertNil(rejected.flagAssignment(for: "flag"))
        XCTAssertTrue(rejected.evaluationSnapshot(for: "flag").telemetryOptedOut)

        // A requested context replaces the kept decision.
        rejected.setEvaluationContext(context) { _ in }
        XCTAssertFalse(rejected.evaluationSnapshot(for: "flag").telemetryOptedOut)
        retired.flush()
        rejected.flush()
    }

    // MARK: - Configuration

    /// Records the states after the listener registers. Registration sends the current state first.
    private func recordStates(of repository: FlagsRepository) -> (listener: FlagsStateListener, states: () -> [FlagsClientState]) {
        final class Box: @unchecked Sendable { var states: [FlagsClientState] = [] }
        let box = Box()
        let listener = ClosureFlagsStateListener { box.states.append($0) }
        repository.state.addListener(listener)
        return (listener, { Array(box.states.dropFirst()) })
    }

    func testFeatureReadsTheLimitFromTheConfiguration() throws {
        let core = FeatureRegistrationCoreMock()
        Flags.enable(with: Flags.Configuration(expireAfter: 300), in: core)
        XCTAssertEqual(try XCTUnwrap(core.get(feature: FlagsFeature.self)).expireAfter, 300)
    }
}

// MARK: - expireAfter review regressions

private final class HookedDateProvider: DateProvider, @unchecked Sendable {
    var date: Date
    var onRead: (() -> Void)?
    init(_ date: Date) { self.date = date }
    var now: Date {
        let hook = onRead
        onRead = nil
        hook?()
        return date
    }
}

extension FlagsExpireAfterTests {
    /// After retirement, a typed authorization rejection must stay visible so the app can renew its token.
    func testAnAuthorizationRejectionAfterRetirementStaysVisible() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: 60, clock: clock, scheduler: scheduler) { uptime }
        repository.setEvaluationContext(context) { _ in }
        uptime = 60
        clock.now = Date(timeIntervalSince1970: 1_060)
        scheduler.calls[0].work()
        XCTAssertEqual(repository.state.currentState, .error)
        deferFetch = true
        var result: Result<Void, FlagsError>?
        repository.setEvaluationContext(context) { result = $0 }
        pendingFetches.removeFirst()(.failure(.assignmentAuthorizationFailed))
        guard case .failure(.assignmentAuthorizationFailed)? = result else {
            return XCTFail("expected assignmentAuthorizationFailed, got \(String(describing: result))")
        }
        repository.flush()
    }

    /// The monotonic limit passes during a refresh, and the refresh fails before the timer runs.
    func testAFailedRefreshPastTheMonotonicLimitBeforeTheTimerIsError() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: 60, clock: clock, scheduler: scheduler) { uptime }
        repository.setEvaluationContext(context) { _ in }
        deferFetch = true
        uptime = 50
        clock.now = Date(timeIntervalSince1970: 1_050)
        var result: Result<Void, FlagsError>?
        var states: [FlagsClientState] = []
        let listener = ClosureFlagsStateListener { states.append($0) }
        repository.state.addListener(listener)
        repository.setEvaluationContext(context) { result = $0 }
        // The wall clock says time is left. The monotonic clock is past the limit. The timer has not run.
        uptime = 61
        pendingFetches.removeFirst()(failure)
        guard case .failure(.flagsExpired)? = result else {
            return XCTFail("expected flagsExpired, got \(String(describing: result))")
        }
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertFalse(states.contains(.stale), "\(states)")
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        repository.flush()
    }

    /// A read sees expired flags, then fresh flags install before the read takes the lock.
    func testAReadCheckDoesNotRetireFlagsInstalledDuringTheCheck() {
        let clock = HookedDateProvider(Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = FlagsRepository(
            clientName: "client",
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { [unowned self] _, completion in
                if self.deferFetch { self.pendingFetches.append(completion) } else { completion(self.success) }
            },
            dateProvider: clock,
            featureScope: FeatureScopeMock(dataStore: DataStoreMock()),
            flagSelection: nil,
            initializationTimeout: nil,
            expireAfter: 60,
            uptime: { uptime },
            scheduleExpirationCheck: scheduler.schedule,
            notificationCenter: NotificationCenter()
        )
        repository.setEvaluationContext(context) { _ in }
        deferFetch = true
        uptime = 10
        clock.date = Date(timeIntervalSince1970: 1_010)
        repository.setEvaluationContext(context) { _ in }
        uptime = 65
        clock.date = Date(timeIntervalSince1970: 1_065)
        // The first wall-clock read of the read path installs the fresh response.
        clock.onRead = { [unowned self] in self.pendingFetches.removeFirst()(self.success) }
        let value = repository.flagAssignment(for: "flag")
        XCTAssertEqual(repository.state.currentState, .ready)
        XCTAssertNotNil(value)
        repository.flush()
    }

    /// A response over the limit at its install stops the timer. Older cached flags must not come back.
    func testAResponseOverTheLimitDoesNotLeaveOlderCachedFlagsSelectable() throws {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        let dataStore = try cachedStore(date: storedDate(990))
        var uptime: TimeInterval = 0
        deferFetch = true
        let repository = makeRepository(expireAfter: 60, clock: clock, scheduler: scheduler, dataStore: dataStore) { uptime }
        XCTAssertEqual(scheduler.delays, [50])
        uptime = 1
        var first: Result<Void, FlagsError>?
        repository.setEvaluationContext(context) { first = $0 }
        uptime = 100
        clock.now = Date(timeIntervalSince1970: 1_010)
        pendingFetches.removeFirst()(success)
        guard case .failure(.flagsExpired)? = first else {
            return XCTFail("expected flagsExpired, got \(String(describing: first))")
        }
        repository.setEvaluationContext(context) { _ in }
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        XCTAssertNil(repository.assignmentsSnapshot())
        pendingFetches.removeAll()
        repository.flush()
    }

    /// Retired cached flags are not installed again by a context request.
    func testRetiredCachedFlagsAreNotInstalledAgainByAContextRequest() throws {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        deferFetch = true
        let repository = makeRepository(
            expireAfter: 150, clock: clock, scheduler: scheduler, dataStore: try cachedStore(date: storedDate(900))
        ) { uptime }
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        uptime = 50
        scheduler.calls[0].work()
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        XCTAssertEqual(repository.state.currentState, .notReady)
        repository.setEvaluationContext(context) { _ in }
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        pendingFetches.removeAll()
        repository.flush()
    }

    /// A failed refresh past the monotonic deadline drops the expired cached flags, before the timer runs.
    func testAFailedRefreshPastTheMonotonicLimitDropsTheExpiredCachedFlags() throws {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        deferFetch = true
        let repository = makeRepository(
            expireAfter: 60, clock: clock, scheduler: scheduler, dataStore: try cachedStore(date: storedDate(990))
        ) { uptime }
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        var result: Result<Void, FlagsError>?
        repository.setEvaluationContext(context) { result = $0 }
        // The wall clock says time is left. The monotonic clock is past the limit. The timer has not run.
        uptime = 55
        pendingFetches.removeFirst()(failure)
        guard case .failure(.flagsExpired)? = result else {
            return XCTFail("expected flagsExpired, got \(String(describing: result))")
        }
        repository.setEvaluationContext(context) { _ in }
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        XCTAssertNil(repository.assignmentsSnapshot())
        pendingFetches.removeAll()
        repository.flush()
    }

    /// Past the limit, an initialized client reports `.general`. Before the first context update, it is not ready.
    func testEvaluationsPastTheLimitReportGeneralOnlyAfterAContextUpdate() throws {
        let cold = makeRepository(
            expireAfter: 60,
            clock: DateProviderMock(now: Date(timeIntervalSince1970: 1_000)),
            scheduler: ExpiryScheduler(),
            dataStore: try cachedStore(date: storedDate(900))
        )
        XCTAssertEqual(cold.state.currentState, .notReady)
        XCTAssertNil(cold.evaluationSnapshot(for: "flag").error)
        cold.flush()

        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: 60, clock: clock, scheduler: scheduler) { uptime }
        repository.setEvaluationContext(context) { _ in }
        uptime = 60
        clock.now = Date(timeIntervalSince1970: 1_060)
        scheduler.calls[0].work()
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertEqual(repository.evaluationSnapshot(for: "flag").error, .general)

        // A refresh in flight keeps the error.
        deferFetch = true
        repository.setEvaluationContext(context) { _ in }
        XCTAssertEqual(repository.state.currentState, .reconciling)
        XCTAssertEqual(repository.evaluationSnapshot(for: "flag").error, .general)

        // A new response ends the episode. A later failure with no fallback keeps its usual error.
        pendingFetches.removeFirst()(success)
        XCTAssertNil(repository.evaluationSnapshot(for: "flag").error)
        deferFetch = false
        failFetch = true
        repository.setEvaluationContext(FlagsEvaluationContext(targetingKey: "other")) { _ in }
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.evaluationSnapshot(for: "flag").error)
        repository.flush()
    }

    /// An install over the limit and a cold-start cache over the limit each log the warning once.
    func testEveryExceededPathLogsOneWarning() throws {
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }
        let repository = makeRepository(expireAfter: 0, clock: DateProviderMock(now: Date(timeIntervalSince1970: 1_000)), scheduler: ExpiryScheduler())
        repository.setEvaluationContext(context) { _ in }
        repository.setEvaluationContext(context) { _ in }
        XCTAssertEqual(dd.logger.warnMessages.filter { $0.contains("expireAfter") }.count, 1)
        repository.flush()

        let cold = makeRepository(
            expireAfter: 60,
            clock: DateProviderMock(now: Date(timeIntervalSince1970: 1_000)),
            scheduler: ExpiryScheduler(),
            dataStore: try cachedStore(date: storedDate(900))
        )
        XCTAssertNil(cold.flagAssignment(for: "flag"))
        XCTAssertEqual(dd.logger.warnMessages.filter { $0.contains("expireAfter") }.count, 2)
        cold.flush()
    }

    /// A new response and a reset end the episode.
    func testANewResponseAndAResetEndTheExpirationEpisode() {
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: 60, clock: clock, scheduler: scheduler) { uptime }
        repository.setEvaluationContext(context) { _ in }
        uptime = 60
        scheduler.calls[0].work()
        XCTAssertEqual(repository.state.currentState, .error)
        repository.setEvaluationContext(context) { _ in }
        XCTAssertEqual(repository.state.currentState, .ready)
        uptime = 120
        scheduler.calls[1].work()
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertEqual(dd.logger.warnMessages.filter { $0.contains("expireAfter") }.count, 2)
        repository.reset()
        failFetch = true
        var result: Result<Void, FlagsError>?
        repository.setEvaluationContext(context) { result = $0 }
        guard case .failure(.networkError)? = result else {
            return XCTFail("expected networkError, got \(String(describing: result))")
        }
        repository.flush()
    }
}

// MARK: - staleAfter

extension FlagsExpireAfterTests {
    // MARK: Configuration (C1-C9)

    func testAgeLimitsNormalizeStaleAfter() {
        XCTAssertNil(Flags.Configuration().staleAfter)
        for limit in [-1, .nan, -.infinity] as [TimeInterval] {
            XCTAssertEqual(FlagsAgeLimits(staleAfter: limit, expireAfter: nil).staleAfter, 0, "\(limit)")
        }
        XCTAssertNil(FlagsAgeLimits(staleAfter: .infinity, expireAfter: nil).staleAfter)
        XCTAssertNil(FlagsAgeLimits(staleAfter: .infinity, expireAfter: .infinity).expireAfter)
        XCTAssertEqual(FlagsAgeLimits(staleAfter: 60, expireAfter: 120), FlagsAgeLimits(staleAfter: 60, expireAfter: 120))
        XCTAssertEqual(FlagsAgeLimits(staleAfter: 60, expireAfter: 120).staleAfter, 60)
        XCTAssertFalse(FlagsAgeLimits(staleAfter: 60, expireAfter: 120).staleAfterIsIgnored)
        // A soft limit that is not less than the hard limit is ignored: the flags expire without a stale period.
        for staleAfter in [120, 200] as [TimeInterval] {
            let limits = FlagsAgeLimits(staleAfter: staleAfter, expireAfter: 120)
            XCTAssertNil(limits.staleAfter, "\(staleAfter)")
            XCTAssertEqual(limits.expireAfter, 120)
            XCTAssertTrue(limits.staleAfterIsIgnored)
        }
    }

    func testFeatureReadsStaleAfterAndWarnsOnceWhenItIsNotLessThanExpireAfter() throws {
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }
        let core = FeatureRegistrationCoreMock()
        Flags.enable(with: Flags.Configuration(staleAfter: 60, expireAfter: 300), in: core)
        XCTAssertEqual(try XCTUnwrap(core.get(feature: FlagsFeature.self)).staleAfter, 60)
        XCTAssertFalse(dd.logger.warnMessages.contains { $0.contains("staleAfter") })

        let equal = FeatureRegistrationCoreMock()
        Flags.enable(with: Flags.Configuration(staleAfter: 300, expireAfter: 300), in: equal)
        XCTAssertNil(try XCTUnwrap(equal.get(feature: FlagsFeature.self)).staleAfter)
        XCTAssertEqual(
            dd.logger.warnMessages.filter { $0.contains("staleAfter") },
            [FlagsAgeLimits.staleAfterNotLessThanExpireAfterWarning]
        )
    }

    /// C5, C6: with `staleAfter` not less than `expireAfter`, a ready client goes to `error` with no `stale` state.
    func testStaleAfterNotLessThanExpireAfterExpiresWithoutAStalePeriod() {
        for staleAfter in [60, 90] as [TimeInterval] {
            let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
            let scheduler = ExpiryScheduler()
            var uptime: TimeInterval = 0
            let repository = makeRepository(expireAfter: 60, clock: clock, scheduler: scheduler, staleAfter: staleAfter) { uptime }
            repository.setEvaluationContext(context) { _ in }
            let recorder = recordStates(of: repository)
            XCTAssertEqual(scheduler.delays, [60], "\(staleAfter)")
            uptime = 60
            clock.now = Date(timeIntervalSince1970: 1_060)
            scheduler.calls[0].work()
            XCTAssertEqual(repository.state.currentState, .error)
            XCTAssertEqual(recorder.states(), [.error], "\(staleAfter)")
            withExtendedLifetime(recorder.listener) {}
            repository.flush()
        }
    }

    /// C2, K6: only `staleAfter` set. The flags never expire, past the limit they have reason `STALE`, and the request
    /// time is stored.
    func testOnlyStaleAfterServesStaleFlagsAndStoresTheRequestTime() throws {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        let dataStore = DataStoreMock()
        var uptime: TimeInterval = 0
        deferFetch = true
        let repository = makeRepository(expireAfter: nil, clock: clock, scheduler: scheduler, staleAfter: 60, dataStore: dataStore) { uptime }
        repository.setEvaluationContext(context) { _ in }
        uptime = 10
        clock.now = Date(timeIntervalSince1970: 1_010)
        pendingFetches.removeFirst()(success)
        XCTAssertEqual(repository.state.currentState, .ready)
        XCTAssertEqual(scheduler.delays, [50])
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        XCTAssertNotEqual(repository.flagAssignment(for: "flag")?.reason, FlagsRepository.staleReason)
        repository.flush()
        guard case .value(let data, _)? = dataStore.storage["client"] else {
            return XCTFail("expected stored flags")
        }
        XCTAssertEqual(try JSONDecoder().decode(FlagsData.self, from: data).date, Date(timeIntervalSince1970: 1_000))

        uptime = 60
        clock.now = Date(timeIntervalSince1970: 100_000)
        scheduler.calls[0].work()
        XCTAssertEqual(repository.state.currentState, .stale)
        XCTAssertEqual(repository.flagAssignment(for: "flag")?.reason, FlagsRepository.staleReason)
        XCTAssertEqual(repository.flagAssignments()?["flag"]?.reason, FlagsRepository.staleReason)
        XCTAssertEqual(repository.assignmentsSnapshot()?.flags["flag"]?.reason, FlagsRepository.staleReason)
        XCTAssertEqual(scheduler.calls.count, 1, "no expiration timer")
    }

    /// C9, T1: with `staleAfter` 0 and no `expireAfter`, every served value has reason `STALE`, with its value and
    /// variant and no error.
    func testAZeroStaleAfterServesEveryValueAsStale() {
        let repository = makeRepository(
            expireAfter: nil,
            clock: DateProviderMock(now: Date(timeIntervalSince1970: 1_000)),
            scheduler: ExpiryScheduler(),
            staleAfter: 0
        )
        var result: Result<Void, FlagsError>?
        repository.setEvaluationContext(context) { result = $0 }
        guard case .success? = result else {
            return XCTFail("expected success, got \(String(describing: result))")
        }
        XCTAssertEqual(repository.state.currentState, .stale)
        let snapshot = repository.evaluationSnapshot(for: "flag")
        XCTAssertNil(snapshot.error)
        let expected = try? success.get().flags["flag"]
        XCTAssertEqual(snapshot.assignment?.variation, expected?.variation)
        XCTAssertEqual(snapshot.assignment?.variationKey, expected?.variationKey)
        XCTAssertEqual(snapshot.assignment?.reason, FlagsRepository.staleReason)
        repository.flush()
    }

    // MARK: Age (A1-A9)

    /// C4, A1, A2, A4: ready, then stale at `staleAfter` with one event, then error at `expireAfter` with one event.
    func testTheFlagsBecomeStaleThenExpire() {
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: 120, clock: clock, scheduler: scheduler, staleAfter: 60) { uptime }
        repository.setEvaluationContext(context) { _ in }
        let recorder = recordStates(of: repository)
        XCTAssertEqual(repository.state.currentState, .ready)
        XCTAssertEqual(scheduler.delays, [120, 60])
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        XCTAssertNotEqual(repository.flagAssignment(for: "flag")?.reason, FlagsRepository.staleReason)

        uptime = 60
        clock.now = Date(timeIntervalSince1970: 1_060)
        scheduler.calls[1].work()
        XCTAssertEqual(repository.state.currentState, .stale)
        XCTAssertEqual(repository.flagAssignment(for: "flag")?.reason, FlagsRepository.staleReason)
        XCTAssertEqual(dd.logger.debugMessages.filter { $0.contains("staleAfter") }.count, 1)

        uptime = 120
        clock.now = Date(timeIntervalSince1970: 1_120)
        scheduler.calls[0].work()
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertNil(repository.flagAssignment(for: "flag"))
        XCTAssertEqual(repository.evaluationSnapshot(for: "flag").error, .general)
        XCTAssertEqual(recorder.states(), [.stale, .error])
        withExtendedLifetime(recorder.listener) {}
        repository.flush()
    }

    /// A3, A5: an evaluation finds the flags past `staleAfter` before the timer runs. Many evaluations and the late
    /// timer send one event and one log.
    func testAnEvaluationPastStaleAfterBeforeTheTimerSendsOneEvent() {
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: 120, clock: clock, scheduler: scheduler, staleAfter: 60) { uptime }
        repository.setEvaluationContext(context) { _ in }
        let recorder = recordStates(of: repository)
        clock.now = Date(timeIntervalSince1970: 1_060)
        for _ in 0..<5 {
            XCTAssertEqual(repository.flagAssignment(for: "flag")?.reason, FlagsRepository.staleReason)
        }
        XCTAssertEqual(repository.state.currentState, .stale)
        uptime = 60
        scheduler.calls[1].work()
        XCTAssertEqual(recorder.states(), [.stale])
        XCTAssertEqual(dd.logger.debugMessages.filter { $0.contains("staleAfter") }.count, 1)
        withExtendedLifetime(recorder.listener) {}
        repository.flush()
    }

    /// A6, A8: a fresh response while stale returns the client to `ready`, and the old timer changes nothing.
    func testAFreshResponseWhileStaleReturnsToReady() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: 120, clock: clock, scheduler: scheduler, staleAfter: 60) { uptime }
        repository.setEvaluationContext(context) { _ in }
        uptime = 60
        clock.now = Date(timeIntervalSince1970: 1_060)
        scheduler.calls[1].work()
        XCTAssertEqual(repository.state.currentState, .stale)

        repository.setEvaluationContext(context) { _ in }
        XCTAssertEqual(repository.state.currentState, .ready)
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        XCTAssertNotEqual(repository.flagAssignment(for: "flag")?.reason, FlagsRepository.staleReason)
        XCTAssertEqual(scheduler.delays, [120, 60, 120, 60])
        XCTAssertTrue(scheduler.cancelled.contains(0))
        // The timers of the first response find newer flags and change nothing.
        uptime = 125
        scheduler.calls[0].work()
        scheduler.calls[1].work()
        XCTAssertEqual(repository.state.currentState, .ready)
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        repository.flush()
    }

    /// A7: a fresh response after expiration returns the client to `ready`.
    func testAFreshResponseAfterExpirationReturnsToReady() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: 120, clock: clock, scheduler: scheduler, staleAfter: 60) { uptime }
        repository.setEvaluationContext(context) { _ in }
        uptime = 120
        clock.now = Date(timeIntervalSince1970: 1_120)
        scheduler.calls[0].work()
        XCTAssertEqual(repository.state.currentState, .error)
        repository.setEvaluationContext(context) { _ in }
        XCTAssertEqual(repository.state.currentState, .ready)
        XCTAssertNotNil(repository.flagAssignment(for: "flag"))
        XCTAssertNotEqual(repository.flagAssignment(for: "flag")?.reason, FlagsRepository.staleReason)
        repository.flush()
    }

    /// A9: a reset while stale returns to `notReady` and cancels both timers.
    func testAResetWhileStaleCancelsBothTimers() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: 120, clock: clock, scheduler: scheduler, staleAfter: 60) { uptime }
        repository.setEvaluationContext(context) { _ in }
        // An evaluation finds the flags stale, so both timers are still armed.
        uptime = 60
        clock.now = Date(timeIntervalSince1970: 1_060)
        XCTAssertEqual(repository.flagAssignment(for: "flag")?.reason, FlagsRepository.staleReason)
        XCTAssertEqual(repository.state.currentState, .stale)
        repository.reset()
        XCTAssertEqual(repository.state.currentState, .notReady)
        XCTAssertEqual(Set(scheduler.cancelled), [0, 1])
        XCTAssertEqual(scheduler.activeCount, 0)
        repository.flush()
    }

    // MARK: Failed refresh (F1-F6)

    /// F1, F2: a failed refresh serves the fallback as `stale`. Before `staleAfter` it keeps its reason. Past it, the
    /// reason is `STALE`.
    func testAFailedRefreshFallbackHasReasonStaleOnlyPastStaleAfter() {
        for (age, isStale) in [(30, false), (70, true)] as [(TimeInterval, Bool)] {
            let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
            let scheduler = ExpiryScheduler()
            var uptime: TimeInterval = 0
            let repository = makeRepository(expireAfter: 120, clock: clock, scheduler: scheduler, staleAfter: 60) { uptime }
            repository.setEvaluationContext(context) { _ in }
            let reason = repository.flagAssignment(for: "flag")?.reason
            failFetch = true
            uptime = age
            clock.now = Date(timeIntervalSince1970: 1_000 + age)
            var result: Result<Void, FlagsError>?
            repository.setEvaluationContext(context) { result = $0 }
            guard case .failure(.networkError)? = result else {
                return XCTFail("\(age): expected networkError, got \(String(describing: result))")
            }
            XCTAssertEqual(repository.state.currentState, .stale, "\(age)")
            XCTAssertEqual(repository.flagAssignment(for: "flag")?.reason, isStale ? FlagsRepository.staleReason : reason, "\(age)")
            failFetch = false
            repository.flush()
        }
    }

    /// F3, F4: a fallback that is already `stale` reaches `staleAfter` with no event, then `expireAfter` with an error.
    func testAStaleFallbackReachesStaleAfterWithoutAnEventThenExpires() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: 120, clock: clock, scheduler: scheduler, staleAfter: 60) { uptime }
        repository.setEvaluationContext(context) { _ in }
        failFetch = true
        uptime = 30
        repository.setEvaluationContext(context) { _ in }
        XCTAssertEqual(repository.state.currentState, .stale)
        let recorder = recordStates(of: repository)
        uptime = 60
        scheduler.calls[1].work()
        XCTAssertEqual(repository.state.currentState, .stale)
        XCTAssertEqual(repository.flagAssignment(for: "flag")?.reason, FlagsRepository.staleReason)
        uptime = 120
        clock.now = Date(timeIntervalSince1970: 1_120)
        scheduler.calls[0].work()
        XCTAssertEqual(repository.state.currentState, .error)
        XCTAssertEqual(repository.evaluationSnapshot(for: "flag").error, .general)
        XCTAssertEqual(recorder.states(), [.error])
        withExtendedLifetime(recorder.listener) {}
        repository.flush()
    }

    /// F6: an authorization rejection past `staleAfter` keeps its error. The same-subject fallback has reason `STALE`.
    func testAnAuthorizationRejectionPastStaleAfterKeepsItsError() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: 120, clock: clock, scheduler: scheduler, staleAfter: 60) { uptime }
        repository.setEvaluationContext(context) { _ in }
        uptime = 70
        clock.now = Date(timeIntervalSince1970: 1_070)
        deferFetch = true
        var result: Result<Void, FlagsError>?
        repository.setEvaluationContext(context) { result = $0 }
        pendingFetches.removeFirst()(.failure(.assignmentAuthorizationFailed))
        guard case .failure(.assignmentAuthorizationFailed)? = result else {
            return XCTFail("expected assignmentAuthorizationFailed, got \(String(describing: result))")
        }
        XCTAssertEqual(repository.state.currentState, .stale)
        XCTAssertEqual(repository.flagAssignment(for: "flag")?.reason, FlagsRepository.staleReason)
        repository.flush()
    }

    /// An older success restores `ready`, then the latest request gets an authorization rejection past `staleAfter`
    /// before the soft timer runs. Listeners receive `stale` once.
    func testAnOverlappingRejectionPastStaleAfterNotifiesStale() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: 120, clock: clock, scheduler: scheduler, staleAfter: 60) { uptime }
        deferFetch = true
        repository.setEvaluationContext(context) { _ in }
        repository.setEvaluationContext(context) { _ in }
        pendingFetches.removeFirst()(success)
        XCTAssertEqual(repository.state.currentState, .ready)
        let recorder = recordStates(of: repository)
        uptime = 70
        clock.now = Date(timeIntervalSince1970: 1_070)
        pendingFetches.removeFirst()(.failure(.assignmentAuthorizationFailed))
        XCTAssertEqual(repository.state.currentState, .stale)
        XCTAssertEqual(recorder.states(), [.stale])
        XCTAssertEqual(repository.flagAssignment(for: "flag")?.reason, FlagsRepository.staleReason)
        withExtendedLifetime(recorder.listener) {}
        repository.flush()
    }

    // MARK: Reconciling (R1-R5)

    /// R1, R2, R5: the soft timer runs while a refresh is in flight. The state stays `reconciling`, and evaluations
    /// return reason `STALE`. A success then returns the client to `ready`.
    func testStaleAfterDuringAReconcilingRefreshKeepsTheState() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: 120, clock: clock, scheduler: scheduler, staleAfter: 60) { uptime }
        repository.setEvaluationContext(context) { _ in }
        deferFetch = true
        uptime = 50
        clock.now = Date(timeIntervalSince1970: 1_050)
        repository.setEvaluationContext(context) { _ in }
        XCTAssertEqual(repository.state.currentState, .reconciling)
        let recorder = recordStates(of: repository)
        uptime = 60
        scheduler.calls[1].work()
        XCTAssertEqual(repository.state.currentState, .reconciling)
        XCTAssertEqual(repository.flagAssignment(for: "flag")?.reason, FlagsRepository.staleReason)
        XCTAssertEqual(repository.state.currentState, .reconciling)
        pendingFetches.removeFirst()(success)
        XCTAssertEqual(repository.state.currentState, .ready)
        XCTAssertEqual(recorder.states(), [.ready])
        withExtendedLifetime(recorder.listener) {}
        repository.flush()
    }

    /// R3: past `staleAfter` during a refresh, a failure with a fallback sends one `stale` event.
    func testAFailedRefreshPastStaleAfterSendsOneStaleEvent() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: 120, clock: clock, scheduler: scheduler, staleAfter: 60) { uptime }
        repository.setEvaluationContext(context) { _ in }
        deferFetch = true
        repository.setEvaluationContext(context) { _ in }
        let recorder = recordStates(of: repository)
        uptime = 60
        clock.now = Date(timeIntervalSince1970: 1_060)
        scheduler.calls[1].work()
        pendingFetches.removeFirst()(failure)
        XCTAssertEqual(repository.state.currentState, .stale)
        XCTAssertEqual(repository.flagAssignment(for: "flag")?.reason, FlagsRepository.staleReason)
        XCTAssertEqual(recorder.states(), [.stale])
        withExtendedLifetime(recorder.listener) {}
        repository.flush()
    }

    // MARK: Late response (L1)

    /// L1: a response that arrives past `staleAfter` but before `expireAfter` installs, caches, announces the first
    /// flags and succeeds, with the state `stale`.
    func testAResponseInTheStaleWindowInstallsAsStale() throws {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        let dataStore = DataStoreMock()
        var uptime: TimeInterval = 0
        deferFetch = true
        let repository = makeRepository(expireAfter: 120, clock: clock, scheduler: scheduler, staleAfter: 60, dataStore: dataStore) { uptime }
        let firstFlags = expectation(description: "first flags")
        let subscription = repository.onFirstFlags { _ in firstFlags.fulfill() }
        var result: Result<Void, FlagsError>?
        repository.setEvaluationContext(context) { result = $0 }
        let recorder = recordStates(of: repository)
        uptime = 70
        clock.now = Date(timeIntervalSince1970: 1_070)
        pendingFetches.removeFirst()(success)
        guard case .success? = result else {
            return XCTFail("expected success, got \(String(describing: result))")
        }
        XCTAssertEqual(repository.state.currentState, .stale)
        XCTAssertEqual(recorder.states(), [.stale])
        XCTAssertEqual(repository.flagAssignment(for: "flag")?.reason, FlagsRepository.staleReason)
        XCTAssertEqual(scheduler.delays, [50])
        wait(for: [firstFlags], timeout: 2)
        repository.flush()
        XCTAssertNotNil(dataStore.storage["client"])
        withExtendedLifetime((recorder.listener, subscription)) {}
    }

    // MARK: Cached flags (K1-K9)

    /// K1: cached flags younger than `staleAfter` load with reason `CACHED` and the rest of the limit.
    func testCachedFlagsBeforeStaleAfterLoadAsCached() throws {
        let scheduler = ExpiryScheduler()
        let repository = makeRepository(
            expireAfter: 120,
            clock: DateProviderMock(now: Date(timeIntervalSince1970: 1_000)),
            scheduler: scheduler,
            staleAfter: 60,
            dataStore: try cachedStore(date: storedDate(980))
        )
        XCTAssertEqual(repository.flagAssignment(for: "flag")?.reason, "CACHED")
        XCTAssertEqual(scheduler.delays, [100, 40])
        repository.flush()
    }

    /// K2: cached flags in the `staleAfter` window load with reason `STALE`. The client stays `notReady`, with no event.
    func testCachedFlagsInTheStaleWindowLoadAsStale() throws {
        let scheduler = ExpiryScheduler()
        let repository = makeRepository(
            expireAfter: 120,
            clock: DateProviderMock(now: Date(timeIntervalSince1970: 1_000)),
            scheduler: scheduler,
            staleAfter: 60,
            dataStore: try cachedStore(date: storedDate(930))
        )
        let recorder = recordStates(of: repository)
        XCTAssertEqual(repository.flagAssignment(for: "flag")?.reason, FlagsRepository.staleReason)
        XCTAssertEqual(repository.state.currentState, .notReady)
        XCTAssertEqual(recorder.states(), [])
        XCTAssertEqual(scheduler.delays, [50])
        withExtendedLifetime(recorder.listener) {}
        repository.flush()
    }

    /// K4: a stored time after now counts as age 0 for both limits. K5: no stored time loads no flags.
    func testCachedFlagsWithAFutureTimeCountFromTheLoadForBothLimits() throws {
        for date in [storedDate(2_000)] as [Any?] {
            let scheduler = ExpiryScheduler()
            let repository = makeRepository(
                expireAfter: 120,
                clock: DateProviderMock(now: Date(timeIntervalSince1970: 1_000)),
                scheduler: scheduler,
                staleAfter: 60,
                dataStore: try cachedStore(date: date)
            )
            XCTAssertEqual(scheduler.delays, [120, 60], "\(String(describing: date))")
            repository.flush()
        }
    }

    /// K7, K8: the soft timer decides from the monotonic clock. A wall clock set back does not delay it, and an early
    /// wake re-arms it.
    func testTheStaleTimerUsesTheMonotonicClock() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(expireAfter: nil, clock: clock, scheduler: scheduler, staleAfter: 60) { uptime }
        repository.setEvaluationContext(context) { _ in }
        uptime = 20
        scheduler.calls[0].work()
        XCTAssertEqual(repository.state.currentState, .ready)
        XCTAssertEqual(scheduler.delays, [60, 40])
        uptime = 60
        clock.now = Date(timeIntervalSince1970: 500)
        scheduler.calls[1].work()
        XCTAssertEqual(repository.state.currentState, .stale)
        XCTAssertEqual(repository.flagAssignment(for: "flag")?.reason, FlagsRepository.staleReason)
        repository.flush()
    }

    /// K9: the soft limit counts from the request start.
    func testStaleAfterCountsFromTheRequestStart() {
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 500
        deferFetch = true
        let repository = makeRepository(expireAfter: nil, clock: clock, scheduler: scheduler, staleAfter: 60) { uptime }
        repository.setEvaluationContext(context) { _ in }
        uptime = 520
        clock.now = Date(timeIntervalSince1970: 1_020)
        pendingFetches.removeFirst()(success)
        XCTAssertEqual(scheduler.delays, [40])
        clock.now = Date(timeIntervalSince1970: 1_060)
        XCTAssertEqual(repository.flagAssignment(for: "flag")?.reason, FlagsRepository.staleReason)
        XCTAssertEqual(repository.state.currentState, .stale)
        repository.flush()
    }

    /// A device clock change re-arms the soft timer from the monotonic clock.
    func testAClockChangeReArmsTheStaleTimer() {
        let notificationCenter = NotificationCenter()
        let clock = DateProviderMock(now: Date(timeIntervalSince1970: 1_000))
        let scheduler = ExpiryScheduler()
        var uptime: TimeInterval = 0
        let repository = makeRepository(
            expireAfter: nil, clock: clock, scheduler: scheduler, staleAfter: 60, notificationCenter: notificationCenter
        ) { uptime }
        repository.setEvaluationContext(context) { _ in }
        uptime = 10
        notificationCenter.post(name: .NSSystemClockDidChange, object: nil)
        XCTAssertEqual(scheduler.delays, [60, 50])
        uptime = 61
        notificationCenter.post(name: .NSSystemClockDidChange, object: nil)
        XCTAssertEqual(repository.state.currentState, .stale)
        repository.flush()
    }
}
