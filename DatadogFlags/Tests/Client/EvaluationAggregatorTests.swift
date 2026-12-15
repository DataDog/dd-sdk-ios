/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/)
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
import DatadogInternal
import TestUtilities

@_spi(Internal)
@testable import DatadogFlags

class EvaluationAggregatorTests: XCTestCase {
    private let featureScope = FeatureScopeMock()

    func testTelemetryUsesEffectiveReasonAndPreservesErrorClassification() throws {
        for originalReason in ["DEFAULT", "TARGETING_MATCH"] {
            for cached in [false, true] {
                for error in [nil, "TYPE_MISMATCH"] as [String?] {
                    let scope = FeatureScopeMock()
                    let aggregator = EvaluationAggregator(
                        dateProvider: DateProviderMock(),
                        featureScope: scope,
                        flushInterval: 100
                    )
                    var assignment = FlagAssignment(
                        allocationKey: "allocation",
                        variationKey: "variant",
                        variation: .boolean(true),
                        reason: originalReason,
                        doLog: false
                    )
                    if cached {
                        assignment.reason = "CACHED"
                    }
                    aggregator.recordEvaluation(
                        for: "flag",
                        assignment: assignment,
                        evaluationContext: .mockAny(),
                        flagError: error
                    )
                    aggregator.sendEvaluations()
                    let event = try XCTUnwrap(scope.eventsWritten(ofType: FlagEvaluationEvent.self).first)
                    let isDefault = (!cached && originalReason == "DEFAULT") || error != nil
                    XCTAssertEqual(event.runtimeDefaultUsed, isDefault ? true : nil)
                    XCTAssertEqual(event.variant?.key, isDefault ? nil : "variant")
                    XCTAssertEqual(event.allocation?.key, isDefault ? nil : "allocation")
                    XCTAssertEqual(event.error?.message, error)
                }
            }
        }
    }

    func testFirstRecordClassificationUsesEffectiveReasonInBothOrders() throws {
        for projected in [false, true] {
            for defaultFirst in [false, true] {
                let scope = FeatureScopeMock()
                let aggregator = EvaluationAggregator(
                    dateProvider: DateProviderMock(),
                    featureScope: scope,
                    flushInterval: 100
                )
                var defaultAssignment = FlagAssignment(
                    allocationKey: "allocation",
                    variationKey: "variant",
                    variation: .boolean(true),
                    reason: "DEFAULT",
                    doLog: true
                )
                var networkAssignment = defaultAssignment
                networkAssignment.reason = "TARGETING_MATCH"
                if projected {
                    defaultAssignment.reason = "CACHED"
                }
                let assignments = defaultFirst
                    ? [defaultAssignment, networkAssignment]
                    : [networkAssignment, defaultAssignment]
                for assignment in assignments {
                    aggregator.recordEvaluation(
                        for: "flag",
                        assignment: assignment,
                        evaluationContext: .mockAny(),
                        flagError: nil
                    )
                }
                aggregator.sendEvaluations()
                let events = scope.eventsWritten(ofType: FlagEvaluationEvent.self)
                XCTAssertEqual(events.count, 1)
                XCTAssertEqual(events.first?.evaluationCount, 2)
                XCTAssertEqual(events.first?.runtimeDefaultUsed, (defaultFirst && !projected) ? true : nil)
                XCTAssertEqual(events.first?.variant?.key, (defaultFirst && !projected) ? nil : "variant")
                XCTAssertEqual(events.first?.allocation?.key, (defaultFirst && !projected) ? nil : "allocation")
            }
        }
    }

    // MARK: - Implementation Details

    func testGivenPendingAggregations_whenSendEvaluations_itClearsPending() {
        // Given
        let aggregator = EvaluationAggregator(
            dateProvider: DateProviderMock(now: .mockAny()),
            featureScope: featureScope,
            flushInterval: 100.0,
            maxAggregations: 1_000
        )

        // When
        aggregator.recordEvaluation(
            for: "flag-1",
            assignment: .mockAnyBoolean(),
            evaluationContext: .mockAny(),
            flagError: nil
        )
        aggregator.recordEvaluation(
            for: "flag-2",
            assignment: .mockAnyBoolean(),
            evaluationContext: .mockAny(),
            flagError: nil
        )

        // Then
        aggregator.sendEvaluations()
        XCTAssertEqual(featureScope.eventsWritten.count, 2)

        aggregator.recordEvaluation(
            for: "flag-3",
            assignment: .mockAnyBoolean(),
            evaluationContext: .mockAny(),
            flagError: nil
        )

        aggregator.sendEvaluations()
        XCTAssertEqual(featureScope.eventsWritten.count, 3, "Should have 2 from first flush + 1 from second flush")
    }

    func testClearingAllDataDropsThePendingEvaluations() {
        let aggregator = EvaluationAggregator(
            dateProvider: DateProviderMock(now: .mockAny()),
            featureScope: featureScope,
            flushInterval: 100.0
        )
        aggregator.recordEvaluation(for: "before-clear", assignment: .mockAnyBoolean(), evaluationContext: .mockAny(), flagError: nil)

        aggregator.clearAllData()
        aggregator.sendEvaluations()
        XCTAssertTrue(featureScope.eventsWritten.isEmpty)

        aggregator.recordEvaluation(for: "after-clear", assignment: .mockAnyBoolean(), evaluationContext: .mockAny(), flagError: nil)
        aggregator.sendEvaluations()
        XCTAssertEqual(featureScope.eventsWritten(ofType: FlagEvaluationEvent.self).map(\.flag.key), ["after-clear"])
    }

    // MARK: - Thread Safety

    func testGivenConcurrentAccess_whenRecordAndSend_itHandlesSafely() {
        // Given
        let aggregator = EvaluationAggregator(
            dateProvider: DateProviderMock(now: .mockAny()),
            featureScope: featureScope,
            flushInterval: 100.0,
            maxAggregations: 1_000
        )

        let iterations = 50
        let expectation = self.expectation(description: "All operations complete")
        expectation.expectedFulfillmentCount = iterations * 2

        // When
        DispatchQueue.global().async {
            for index in 0..<iterations {
                aggregator.recordEvaluation(
                    for: "flag-\(index)",
                    assignment: .mockAnyBoolean(),
                    evaluationContext: .mockAny(),
                    flagError: nil
                )
                expectation.fulfill()
            }
        }

        DispatchQueue.global().async {
            for _ in 0..<iterations {
                aggregator.sendEvaluations()
                expectation.fulfill()
            }
        }

        // Then
        wait(for: [expectation], timeout: 5.0)
        aggregator.sendEvaluations()

        XCTAssertEqual(featureScope.eventsWritten.count, 50, "Should have written exactly one event per unique flag")
    }
}

extension EvaluationAggregatorTests {
    func testPrivacyHashAndUnicodeVectors() throws {
        let vectors = [
            ("jane.doe@datadoghq.com", "sha256_b4698f9b6d186781fa8dc59e533578fa2d8379a46b1cf6db85cda6aa9c99e51b"),
            ("", ""),
            ("é", "sha256_4a99557e4033c3539de2eb65472017cad5f9557f7a0625a09f1c3f6e2ba69c4c"),
            ("e\u{301}", "sha256_bf12767b0f2a56b2190075bae8169f656e3ce8d6357d4aff184bc6c7ea48f9f6")
        ]
        for (targetingKey, expected) in vectors {
            let scope = FeatureScopeMock()
            let aggregator = EvaluationAggregator(dateProvider: DateProviderMock(), featureScope: scope, flushInterval: 100)
            aggregator.recordEvaluation(
                for: "flag",
                assignment: .mockAnyBoolean(doLog: false),
                evaluationContext: .init(targetingKey: targetingKey, attributes: ["private": .string("CONTEXT_CANARY")]),
                flagError: nil
            )
            aggregator.sendEvaluations()
            let event = try XCTUnwrap(scope.eventsWritten(ofType: FlagEvaluationEvent.self).first)
            XCTAssertEqual(event.targetingKey, expected)
            XCTAssertNil(event.context)
            XCTAssertNil(event.error)
            let json = String(decoding: try JSONEncoder().encode(event), as: UTF8.self)
            XCTAssertFalse(json.contains("CONTEXT_CANARY"))
        }
    }

    func testConsentAndSanitizedErrorsDefineBucketsBeforeFlush() throws {
        let scope = FeatureScopeMock()
        let aggregator = EvaluationAggregator(dateProvider: DateProviderMock(), featureScope: scope, flushInterval: 100)
        var assignment = FlagAssignment.mockAnyBoolean(doLog: false)
        for consent in [false, true] {
            assignment.observeFullEvaluationData = consent
            for canary in ["ONE", "TWO"] {
                aggregator.recordEvaluation(
                    for: "flag",
                    assignment: assignment,
                    evaluationContext: .init(targetingKey: "", attributes: ["private": .string(canary)]),
                    flagError: "ERROR_CANARY_" + canary
                )
            }
        }
        assignment.observeFullEvaluationData = false
        aggregator.sendEvaluations()
        aggregator.sendEvaluations()
        let events = scope.eventsWritten(ofType: FlagEvaluationEvent.self)
        XCTAssertEqual(events.count, 3)
        XCTAssertEqual(events.reduce(0) { $0 + $1.evaluationCount }, 4)
        XCTAssertEqual(events.first { $0.context == nil }?.evaluationCount, 2)
        XCTAssertTrue(events.allSatisfy { $0.error?.message == "GENERAL" && $0.runtimeDefaultUsed == true })
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(events), as: UTF8.self).contains("ERROR_CANARY"))
    }

    func testAllStableErrorsAndAbsentErrorsInBothModes() throws {
        let codes = [
            "PROVIDER_NOT_READY", "PROVIDER_FATAL", "FLAG_NOT_FOUND", "PARSE_ERROR",
            "TYPE_MISMATCH", "TARGETING_KEY_MISSING", "INVALID_CONTEXT", "GENERAL"
        ]
        for consent in [false, true] {
            let scope = FeatureScopeMock()
            let aggregator = EvaluationAggregator(dateProvider: DateProviderMock(), featureScope: scope, flushInterval: 100)
            var assignment = FlagAssignment.mockAnyBoolean()
            assignment.observeFullEvaluationData = consent
            for code in codes.map(Optional.some) + [nil] {
                aggregator.recordEvaluation(for: "flag", assignment: assignment, evaluationContext: .mockAny(), flagError: code)
            }
            aggregator.sendEvaluations()
            let events = scope.eventsWritten(ofType: FlagEvaluationEvent.self)
            XCTAssertEqual(events.count, 9)
            XCTAssertEqual(Set(events.compactMap { $0.error?.message }), Set(codes))
            XCTAssertEqual(events.filter { $0.error == nil }.count, 1)
        }
    }

    func testMissingTargetingAndOwnedFullDataContext() throws {
        let scope = FeatureScopeMock()
        let aggregator = EvaluationAggregator(dateProvider: DateProviderMock(), featureScope: scope, flushInterval: 100)
        aggregator.recordEvaluation(for: "missing", assignment: .mockAnyBoolean(), evaluationContext: .empty, flagError: "PROVIDER_NOT_READY")
        var attributes: [String: AnyValue] = ["nested": .dictionary(["value": .string("original")])]
        var assignment = FlagAssignment.mockAnyBoolean()
        assignment.observeFullEvaluationData = true
        let context = FlagsEvaluationContext(targetingKey: "raw", attributes: attributes)
        aggregator.recordEvaluation(for: "full", assignment: assignment, evaluationContext: context, flagError: nil)
        attributes["nested"] = .dictionary(["value": .string("mutated")])
        aggregator.sendEvaluations()
        let events = scope.eventsWritten(ofType: FlagEvaluationEvent.self)
        let missing = try XCTUnwrap(events.first { $0.flag.key == "missing" })
        XCTAssertNil(missing.targetingKey)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(missing), as: UTF8.self).contains("targeting_key"))
        XCTAssertEqual(events.first { $0.flag.key == "full" }?.context?.evaluation, context.attributes)
    }

    func testMalformedTargetingKeyIsOmittedInBothModesWithoutLosingEvaluations() throws {
        var units: [unichar] = [0x61, 0xD800, 0x62]
        let unpaired = NSString(characters: &units, length: units.count) as String
        for consent in [false, true] {
            let scope = FeatureScopeMock()
            let aggregator = EvaluationAggregator(dateProvider: DateProviderMock(), featureScope: scope, flushInterval: 100)
            var assignment = FlagAssignment.mockAnyBoolean(doLog: false)
            assignment.observeFullEvaluationData = consent
            for targetingKey in ["a\u{FFFD}b", unpaired, unpaired] {
                aggregator.recordEvaluation(for: "flag", assignment: assignment, evaluationContext: .init(targetingKey: targetingKey, attributes: [:]), flagError: nil)
            }
            aggregator.sendEvaluations()
            let events = scope.eventsWritten(ofType: FlagEvaluationEvent.self)
            XCTAssertEqual(events.count, 2)
            XCTAssertEqual(events.first { $0.targetingKey == nil }?.evaluationCount, 2)
            let replacement = consent ? "a\u{FFFD}b" : "sha256_05087813392efc16fe8ff448920c6328e53af865df39419436659d9ffda90f7b"
            XCTAssertEqual(events.first { $0.targetingKey != nil }?.targetingKey, replacement)
        }
    }

    func testTargetingKeyCacheSeparatesCanonicallyEquivalentKeysAndConsent() throws {
        let scope = FeatureScopeMock()
        let aggregator = EvaluationAggregator(dateProvider: DateProviderMock(), featureScope: scope, flushInterval: 100)
        var assignment = FlagAssignment.mockAnyBoolean(doLog: false)
        for (targetingKey, consent) in [("é", false), ("e\u{301}", false), ("e\u{301}", true)] {
            assignment.observeFullEvaluationData = consent
            aggregator.recordEvaluation(for: "flag", assignment: assignment, evaluationContext: .init(targetingKey: targetingKey, attributes: [:]), flagError: nil)
        }
        aggregator.sendEvaluations()
        let keys: [[UInt8]] = scope.eventsWritten(ofType: FlagEvaluationEvent.self).compactMap { $0.targetingKey.map { Array($0.utf8) } }
        let expected: [String] = [
            "sha256_4a99557e4033c3539de2eb65472017cad5f9557f7a0625a09f1c3f6e2ba69c4c",
            "sha256_bf12767b0f2a56b2190075bae8169f656e3ce8d6357d4aff184bc6c7ea48f9f6",
            "e\u{301}"
        ]
        XCTAssertEqual(Set(keys), Set(expected.map { Array($0.utf8) }))
    }

    func testFullDataKeepsRawTargetingKeyAndContextAndErrorReasonIsGeneral() throws {
        let scope = FeatureScopeMock()
        let aggregator = EvaluationAggregator(dateProvider: DateProviderMock(), featureScope: scope, flushInterval: 100)
        var assignment = FlagAssignment.mockAnyBoolean(doLog: false)
        assignment.observeFullEvaluationData = true
        let context = FlagsEvaluationContext(targetingKey: "jane.doe@datadoghq.com", attributes: ["tier": .string("premium")])
        aggregator.recordEvaluation(for: "full", assignment: assignment, evaluationContext: context, flagError: nil)
        var errorAssignment = FlagAssignment.mockAnyBoolean(doLog: false)
        errorAssignment.reason = "ERROR"
        aggregator.recordEvaluation(for: "error", assignment: errorAssignment, evaluationContext: context, flagError: nil)
        aggregator.sendEvaluations()
        let events = scope.eventsWritten(ofType: FlagEvaluationEvent.self)
        let full = try XCTUnwrap(events.first { $0.flag.key == "full" })
        XCTAssertEqual(full.targetingKey, "jane.doe@datadoghq.com")
        XCTAssertEqual(full.context?.evaluation, context.attributes)
        XCTAssertEqual(events.first { $0.flag.key == "error" }?.error?.message, "GENERAL")
    }
}

final class EvaluationFeaturesAggregationTests: XCTestCase {
    private func assignment(features: [SplitFeature], serialID: Int? = 1) -> FlagAssignment {
        var assignment = FlagAssignment(allocationKey: "allocation", variationKey: "on", variation: .boolean(true), reason: "TARGETING_MATCH", doLog: true, serialID: serialID)
        assignment.features = features
        return assignment
    }

    func testEvaluationFeaturesSplitBucketsAndAppearOnRows() throws {
        let scope = FeatureScopeMock()
        let aggregator = EvaluationAggregator(dateProvider: DateProviderMock(), featureScope: scope, flushInterval: 100)
        let control = [
            SplitFeature(key: "holdout.key", value: .string("h-1"), destinations: ["HOOK"]),
            SplitFeature(key: "group", value: .string("control"), destinations: ["EVALUATION"]),
        ]
        let treatment = [SplitFeature(key: "group", value: .string("treatment"), destinations: ["EVALUATION", "EXPOSURE"])]

        for features in [control, control, treatment] {
            aggregator.recordEvaluation(for: "flag", assignment: assignment(features: features), evaluationContext: .mockAny(), flagError: nil)
        }
        aggregator.recordEvaluation(for: "flag", assignment: assignment(features: []), evaluationContext: .mockAny(), flagError: nil)
        aggregator.sendEvaluations()

        let events = scope.eventsWritten(ofType: FlagEvaluationEvent.self)
        XCTAssertEqual(events.count, 3)
        XCTAssertEqual(events.first { $0.features?["group"] == .string("control") }?.evaluationCount, 2)
        XCTAssertEqual(events.first { $0.features?["group"] == .string("treatment") }?.evaluationCount, 1)
        let plain = try XCTUnwrap(events.first { $0.features == nil })
        XCTAssertEqual(plain.evaluationCount, 1)
        XCTAssertFalse(events.contains { $0.features?["holdout.key"] != nil }, "only EVALUATION features reach counts")
    }

    func testEvaluationFeaturesAndConsentEachSplitBuckets() throws {
        let scope = FeatureScopeMock()
        let aggregator = EvaluationAggregator(dateProvider: DateProviderMock(), featureScope: scope, flushInterval: 100)
        let control = [SplitFeature(key: "group", value: .string("control"), destinations: ["EVALUATION"])]
        let treatment = [SplitFeature(key: "group", value: .string("treatment"), destinations: ["EVALUATION"])]
        for (features, consent) in [(control, false), (control, true), (treatment, false), (control, false)] {
            var evaluated = assignment(features: features)
            evaluated.observeFullEvaluationData = consent
            aggregator.recordEvaluation(for: "flag", assignment: evaluated, evaluationContext: .init(targetingKey: "user"), flagError: nil)
        }
        aggregator.sendEvaluations()

        let events = scope.eventsWritten(ofType: FlagEvaluationEvent.self)
        XCTAssertEqual(events.count, 3)
        let protectedControl = try XCTUnwrap(events.first { $0.features?["group"] == .string("control") && $0.targetingKey != "user" })
        XCTAssertEqual(protectedControl.evaluationCount, 2)
        XCTAssertEqual(events.first { $0.features?["group"] == .string("control") && $0.targetingKey == "user" }?.evaluationCount, 1)
        XCTAssertEqual(events.first { $0.features?["group"] == .string("treatment") }?.evaluationCount, 1)
    }

    func testSerialIDIsNotPartOfTheBucketKey() {
        let scope = FeatureScopeMock()
        let aggregator = EvaluationAggregator(dateProvider: DateProviderMock(), featureScope: scope, flushInterval: 100)
        let features = [SplitFeature(key: "group", value: .string("control"), destinations: ["EVALUATION"])]
        aggregator.recordEvaluation(for: "flag", assignment: assignment(features: features, serialID: 1), evaluationContext: .mockAny(), flagError: nil)
        aggregator.recordEvaluation(for: "flag", assignment: assignment(features: features, serialID: 2), evaluationContext: .mockAny(), flagError: nil)
        aggregator.sendEvaluations()
        XCTAssertEqual(scope.eventsWritten(ofType: FlagEvaluationEvent.self).map(\.evaluationCount), [2])
    }

    func testFailedEvaluationsCarryNoFeatures() throws {
        let scope = FeatureScopeMock()
        let aggregator = EvaluationAggregator(dateProvider: DateProviderMock(), featureScope: scope, flushInterval: 100)
        let features = [SplitFeature(key: "group", value: .string("control"), destinations: ["EVALUATION"])]
        aggregator.recordEvaluation(for: "flag", assignment: assignment(features: features), evaluationContext: .mockAny(), flagError: "TYPE_MISMATCH")
        aggregator.sendEvaluations()
        XCTAssertNil(try XCTUnwrap(scope.eventsWritten(ofType: FlagEvaluationEvent.self).first).features)
    }

    func testEvaluationEventEncodesFeaturesOnlyWhenPresent() throws {
        func encoded(_ features: [String: AnyValue]?) throws -> [String: Any] {
            let event = FlagEvaluationEvent(
                timestamp: 1,
                flag: .init(key: "f"),
                firstEvaluation: 1,
                lastEvaluation: 1,
                evaluationCount: 1,
                variant: nil,
                allocation: nil,
                targetingRule: nil,
                targetingKey: nil,
                runtimeDefaultUsed: nil,
                error: nil,
                context: nil,
                features: features
            )
            return try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(event)) as? [String: Any])
        }
        XCTAssertNil(try encoded(nil)["features"])
        XCTAssertEqual(try encoded(["group": .string("control")])["features"] as? [String: String], ["group": "control"])
    }
}

extension EvaluationAggregatorTests {
    func testProtectedAndFullBucketsStaySeparateWhenWireFieldsCollide() {
        let scope = FeatureScopeMock()
        let aggregator = EvaluationAggregator(dateProvider: DateProviderMock(), featureScope: scope, flushInterval: 100)
        var protected = FlagAssignment.mockAnyBoolean(doLog: false)
        protected.observeFullEvaluationData = false
        var full = protected
        full.observeFullEvaluationData = true
        aggregator.recordEvaluation(for: "flag", assignment: protected, evaluationContext: .init(targetingKey: "jane.doe@datadoghq.com"), flagError: nil)
        aggregator.recordEvaluation(
            for: "flag",
            assignment: full,
            evaluationContext: .init(targetingKey: "sha256_b4698f9b6d186781fa8dc59e533578fa2d8379a46b1cf6db85cda6aa9c99e51b"),
            flagError: nil
        )
        aggregator.sendEvaluations()
        XCTAssertEqual(scope.eventsWritten(ofType: FlagEvaluationEvent.self).count, 2)
    }
}

extension EvaluationAggregatorTests {
    func testWithoutAnEvaluationDateTheCurrentDateIsUsed() throws {
        // FlagsClient records without a date. Its buckets keep the date of the latest evaluation as the last one.
        let start = Date(timeIntervalSince1970: 1_000)
        let dateProvider = DateProviderMock(now: start)
        let scope = FeatureScopeMock()
        let aggregator = EvaluationAggregator(dateProvider: dateProvider, featureScope: scope, flushInterval: 100)

        aggregator.recordEvaluation(for: "flag", assignment: .mockAnyBoolean(), evaluationContext: .mockAny(), flagError: nil)
        dateProvider.now = start.addingTimeInterval(-10)
        aggregator.recordEvaluation(for: "flag", assignment: .mockAnyBoolean(), evaluationContext: .mockAny(), flagError: nil)
        aggregator.sendEvaluations()

        let event = try XCTUnwrap(scope.eventsWritten(ofType: FlagEvaluationEvent.self).first)
        XCTAssertEqual(event.timestamp, start.timeIntervalSince1970.dd.toInt64Milliseconds)
        XCTAssertEqual(event.firstEvaluation, start.timeIntervalSince1970.dd.toInt64Milliseconds)
        XCTAssertEqual(event.lastEvaluation, start.addingTimeInterval(-10).timeIntervalSince1970.dd.toInt64Milliseconds)
    }

    func testEvaluationDatesSetTheFirstAndLastEvaluationInAnyOrder() throws {
        let scope = FeatureScopeMock()
        let aggregator = EvaluationAggregator(dateProvider: DateProviderMock(now: Date(timeIntervalSince1970: 1)), featureScope: scope, flushInterval: 100)
        let first = Date(timeIntervalSince1970: 1_700_000_000.25)
        let dates = [first.addingTimeInterval(5), first, first.addingTimeInterval(30), first.addingTimeInterval(10)]

        for date in dates {
            aggregator.recordEvaluation(for: "flag", assignment: .mockAnyBoolean(), evaluationContext: .mockAny(), flagError: nil, evaluationDate: date)
        }
        aggregator.sendEvaluations()

        let event = try XCTUnwrap(scope.eventsWritten(ofType: FlagEvaluationEvent.self).first)
        XCTAssertEqual(event.evaluationCount, 4)
        XCTAssertEqual(event.timestamp, first.timeIntervalSince1970.dd.toInt64Milliseconds)
        XCTAssertEqual(event.firstEvaluation, first.timeIntervalSince1970.dd.toInt64Milliseconds)
        XCTAssertEqual(event.lastEvaluation, first.addingTimeInterval(30).timeIntervalSince1970.dd.toInt64Milliseconds)
    }
}
