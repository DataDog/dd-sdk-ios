/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest
@_spi(Internal)
@testable import DatadogFlags

final class DatadogFlagEvaluationDetailsTests: XCTestCase {
    private let largeSerialID: Int64 = 9_007_199_254_740_993

    func testMetadataRoundTripPreservesPolicyTimestampAndLegacyField() {
        let policy = TelemetryPolicy(evaluations: .anonymous, exposures: .none)

        let metadata = DatadogFlagEvaluationMetadata.adding(
            policy: policy,
            evaluatedAtMs: 42,
            legacyObserveFullEvaluationData: false,
            to: ["feature": .string("value")]
        )

        XCTAssertEqual(metadata["feature"], .string("value"))
        XCTAssertEqual(metadata[DatadogFlagEvaluationMetadata.timestampKey], .double(42))
        XCTAssertEqual(metadata[DatadogFlagEvaluationMetadata.legacyObserveFullEvaluationDataKey], .bool(false))
        XCTAssertEqual(DatadogFlagEvaluationMetadata.policy(from: metadata), policy)
        XCTAssertEqual(DatadogFlagEvaluationMetadata.evaluatedAtMs(from: metadata, fallback: 0), 42)
    }

    func testFullPolicyIsOmittedAndDefaultsToLegacyCompatibility() {
        let metadata = DatadogFlagEvaluationMetadata.adding(
            policy: TelemetryPolicy(),
            evaluatedAtMs: 42,
            legacyObserveFullEvaluationData: true,
            to: [:]
        )

        XCTAssertNil(metadata[DatadogFlagEvaluationMetadata.evaluationsPolicyKey])
        XCTAssertNil(metadata[DatadogFlagEvaluationMetadata.exposuresPolicyKey])
        XCTAssertEqual(
            DatadogFlagEvaluationMetadata.policy(from: metadata),
            TelemetryPolicy(evaluations: .full, exposures: .full)
        )
    }

    func testAbsentPolicyUsesProtectedEvaluationsAndFullExposures() {
        XCTAssertEqual(
            DatadogFlagEvaluationMetadata.policy(from: [:]),
            TelemetryPolicy(evaluations: .pseudonymous, exposures: .full)
        )
    }

    func testPolicyResolutionChoosesNarrowestApplicablePermission() {
        XCTAssertEqual(
            TelemetryPolicy.resolve(
                observeFullEvaluationData: true,
                evaluationTelemetryOptedOut: true,
                trackEvaluations: true,
                trackExposures: true
            ),
            TelemetryPolicy(evaluations: .anonymous, exposures: .full)
        )
        XCTAssertEqual(
            TelemetryPolicy.resolve(
                observeFullEvaluationData: true,
                evaluationTelemetryOptedOut: false,
                trackEvaluations: false,
                trackExposures: false
            ),
            TelemetryPolicy(evaluations: .none, exposures: .none)
        )
    }

    func testMalformedCategoriesFailClosedIndependentlyAndWarn() {
        var warnings: [String] = []
        let policy = DatadogFlagEvaluationMetadata.policy(
            from: [
                DatadogFlagEvaluationMetadata.evaluationsPolicyKey: .string("UNKNOWN"),
                DatadogFlagEvaluationMetadata.exposuresPolicyKey: .bool(true),
                DatadogFlagEvaluationMetadata.legacyObserveFullEvaluationDataKey: .bool(true)
            ],
            warn: { warnings.append($0) }
        )

        XCTAssertEqual(policy, TelemetryPolicy(evaluations: .none, exposures: .none))
        XCTAssertEqual(warnings.count, 2)
    }

    func testMalformedLegacyFieldFallsBackToProtectedEvaluations() {
        var warnings: [String] = []

        let policy = DatadogFlagEvaluationMetadata.policy(
            from: [DatadogFlagEvaluationMetadata.legacyObserveFullEvaluationDataKey: .string("true")],
            fallbackLegacyObserveFullEvaluationData: true,
            warn: { warnings.append($0) }
        )

        XCTAssertEqual(policy, TelemetryPolicy(evaluations: .pseudonymous, exposures: .full))
        XCTAssertEqual(warnings.count, 1)
    }

    func testRuntimeShapePreservesUnknownCacheVerdict() {
        let details = DatadogFlagEvaluationDetails(
            native: FlagDetails(
                key: "flag",
                value: true,
                variant: "on",
                reason: "TARGETING_MATCH",
                allocationKey: "allocation"
            ),
            valueType: .boolean,
            evaluatedAtMs: 42,
            telemetryPolicy: TelemetryPolicy(evaluations: .full, exposures: .full),
            doLog: true,
            isPresentInAssignment: true,
            targetingRuleKey: nil,
            serialId: largeSerialID,
            exposureCacheHit: nil,
            features: nil
        )

        XCTAssertNil(details.exposureCacheHit)
        XCTAssertEqual(details.serialId, largeSerialID)
    }

    func testSingleRootNormalizerReadsDatadogMetadata() {
        let metadata = DatadogFlagEvaluationMetadata.adding(
            policy: TelemetryPolicy(evaluations: .pseudonymous, exposures: .none),
            evaluatedAtMs: 42,
            legacyObserveFullEvaluationData: false,
            to: [:]
        )
        let input = DatadogFlagEvaluationInput(
            flagKey: "root",
            value: AnyValue.bool(true),
            valueType: .boolean,
            variant: "on",
            reason: "STATIC",
            errorCode: nil,
            errorMessage: nil,
            allocationKey: "allocation",
            targetingRuleKey: nil,
            serialId: 7,
            doLog: true,
            isPresentInAssignment: true,
            exposureCacheHit: false,
            flagMetadata: metadata.merging([
                "__dd_feature.hook": .string("h"),
                "__dd_exposure_feature.exposure": .bool(true),
                "__dd_evaluation_feature.evaluation": .int(2)
            ]) { _, new in new }
        )

        let details = DatadogFlagEvaluationNormalizer.rehydrate(input, fallbackEvaluatedAtMs: 1)

        XCTAssertEqual(details.evaluatedAtMs, 42)
        XCTAssertEqual(details.telemetryPolicy, TelemetryPolicy(evaluations: .pseudonymous, exposures: .none))
        XCTAssertEqual(details.features?.publicHook, ["hook": .string("h")])
        XCTAssertEqual(details.features?.exposureEvent, ["exposure": .bool(true)])
        XCTAssertEqual(details.features?.evaluationEvent, ["evaluation": .int(2)])
    }

    func testProviderTelemetryProjectsFlatPolicyMetadata() {
        let telemetry = FlagEvaluationTelemetry(
            evaluatedAtMs: 42,
            evaluationsPolicy: "ANONYMOUS",
            exposuresPolicy: "NONE",
            observeFullEvaluationData: false,
            valueType: "boolean",
            doLog: true,
            exposureCacheHit: false,
            serialID: largeSerialID,
            targetingRuleKey: "rule",
            exposureFeatures: [:],
            evaluationFeatures: [:]
        )

        XCTAssertEqual(
            telemetry.flagMetadata[DatadogFlagEvaluationMetadata.evaluationsPolicyKey],
            .string("ANONYMOUS")
        )
        XCTAssertEqual(
            telemetry.flagMetadata[DatadogFlagEvaluationMetadata.exposuresPolicyKey],
            .string("NONE")
        )
        XCTAssertEqual(
            telemetry.flagMetadata[DatadogFlagEvaluationMetadata.legacyObserveFullEvaluationDataKey],
            .bool(false)
        )
        XCTAssertEqual(telemetry.serialID, largeSerialID)
    }
}
