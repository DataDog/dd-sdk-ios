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

final class FlagsClientTests: XCTestCase {
    func testSubjectAuthorizationIsolationReturnsGeneralDefaultAndUsesSanitizedRequestedContext() {
        let requestedContext = FlagsEvaluationContext(
            targetingKey: "subject",
            attributes: [
                "plan": .string("premium"),
                AssignmentAuthorization.contextAttribute: .string("must-not-be-reported")
            ]
        )
        let repository = FlagsRepositoryMock()
        repository.evaluationError = .general
        repository.requestedContext = requestedContext.extractingAssignmentAuthorization().context
        let evaluations = EvaluationLoggerMock()
        let client = FlagsClient(
            repository: repository,
            exposureLogger: ExposureLoggerMock(),
            evaluationLogger: evaluations,
            rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
        )

        let details = client.getBooleanDetails(key: "flag", defaultValue: false)

        XCTAssertEqual(details, .init(key: "flag", value: false, reason: "ERROR", error: .general))
        XCTAssertEqual(evaluations.logEvaluationCalls.count, 1)
        XCTAssertEqual(evaluations.logEvaluationCalls.first?.error, "GENERAL")
        XCTAssertEqual(evaluations.logEvaluationCalls.first?.context.targetingKey, "subject")
        XCTAssertEqual(evaluations.logEvaluationCalls.first?.context.attributes, ["plan": .string("premium")])
    }

    func testProviderResolutionIsPureAndFinalObservationEmitsDependenciesThenRoot() throws {
        let fixture = makeTelemetryFixture(enabled: false)
        var root = FlagAssignment(
            allocationKey: "root-allocation",
            variationKey: "root-variant",
            variation: .boolean(true),
            reason: "TARGETING_MATCH",
            doLog: true
        )
        root.targetingRuleKey = "root-rule"
        root.dependencyEvaluations = [
            .success(flagKey: "selected-parent", isPresentInAssignment: true),
            .success(flagKey: "reached-parent", isPresentInAssignment: false),
        ]
        var selectedParent = FlagAssignment(
            allocationKey: "selected-allocation",
            variationKey: "selected-variant",
            variation: .string("on"),
            reason: "TARGETING_MATCH",
            doLog: true,
            serialID: 7
        )
        selectedParent.targetingRuleKey = "parent-rule"
        selectedParent.features = [
            SplitFeature(
                key: "all-routes",
                value: .string("feature-value"),
                destinations: ["HOOK", "EXPOSURE", "EVALUATION"]
            )
        ]
        fixture.repository.flagsData = FlagsData(
            flags: [
                "root": root,
                "selected-parent": selectedParent,
                "reached-parent": .init(
                    allocationKey: "reached-allocation",
                    variationKey: "reached-variant",
                    variation: .string("off"),
                    reason: "DEFAULT",
                    doLog: true
                ),
            ],
            context: telemetryContext(nil),
            date: .mockAny()
        )

        let result = fixture.client.resolveDetails(key: "root", defaultValue: false)
        let details = try XCTUnwrap(result?.details)

        XCTAssertTrue(details.value)
        XCTAssertNil(details.error)
        let envelope = ExtendedEvaluationDetailsCodec.decode(result?.extendedEvaluationDetails)
        XCTAssertEqual(envelope?.parentEvaluations.map(\.flagKey), ["selected-parent", "reached-parent"])
        XCTAssertEqual(envelope?.parentEvaluations.map(\.isPresentInAssignment), [true, false])
        XCTAssertEqual(envelope?.parentEvaluations.map(\.exposureCacheHit), [false, nil])
        XCTAssertEqual(envelope?.parentEvaluations.first?.value, .string("on"))
        XCTAssertEqual(envelope?.parentEvaluations.first?.valueType, .string)
        XCTAssertEqual(envelope?.parentEvaluations.first?.serialId, 7)
        XCTAssertEqual(envelope?.parentEvaluations.first?.targetingRuleKey, "parent-rule")
        XCTAssertEqual(envelope?.parentEvaluations.first?.features?.publicHook, [0])
        XCTAssertEqual(envelope?.parentEvaluations.first?.features?.exposureEvent, [0])
        XCTAssertEqual(envelope?.parentEvaluations.first?.features?.evaluationEvent, [0])
        XCTAssertTrue(fixture.evaluations.logEvaluationCalls.isEmpty)
        XCTAssertTrue(fixture.exposures.logExposureCalls.isEmpty)
        XCTAssertTrue(fixture.rum.sendFlagEvaluationCalls.isEmpty)

        let telemetry = try XCTUnwrap(result?.telemetry)
        XCTAssertEqual(telemetry.targetingRuleKey, "root-rule")
        fixture.client.observeEvaluation(FlagEvaluationObservation(
            flagKey: "root",
            value: .bool(true),
            variant: details.variant,
            reason: details.reason ?? "UNKNOWN",
            errorCode: nil,
            allocationKey: details.allocationKey,
            evaluatedAtMs: telemetry.evaluatedAtMs,
            observeFullEvaluationData: telemetry.observeFullEvaluationData,
            evaluationTelemetryOptedOut: telemetry.evaluationTelemetryOptedOut,
            valueType: telemetry.valueType,
            doLog: telemetry.doLog,
            serialID: telemetry.serialID,
            exposureCacheHit: result?.exposure.isCacheHit,
            features: RoutedFeatures(
                publicHook: result?.exposure.features,
                exposureEvent: telemetry.exposureFeatures,
                evaluationEvent: telemetry.evaluationFeatures
            ),
            extendedEvaluationDetails: result?.extendedEvaluationDetails
        ), context: telemetryContext(nil))

        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.map(\.flagKey), ["selected-parent", "reached-parent", "root"])
        XCTAssertEqual(
            fixture.evaluations.logEvaluationCalls.map(\.evaluatedAtMs),
            [telemetry.evaluatedAtMs, telemetry.evaluatedAtMs, telemetry.evaluatedAtMs]
        )
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls[0].assignment.variation, .string("on"))
        XCTAssertEqual(
            fixture.evaluations.logEvaluationCalls[0].assignment.features.values(for: .evaluation),
            ["all-routes": .string("feature-value")]
        )
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls[2].assignment.variation, .boolean(true))
        XCTAssertEqual(fixture.exposures.logExposureCalls.map(\.flagKey), ["selected-parent", "root"])
        XCTAssertEqual(
            fixture.exposures.logExposureCalls[0].assignment.features.values(for: .exposure),
            ["all-routes": .string("feature-value")]
        )
        XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.map { $0.0 }, ["selected-parent", "reached-parent", "root"])
    }

    func testSelectedParentWithoutDoLogEmitsEvaluationAndRUMButNoExposure() throws {
        let fixture = makeTelemetryFixture(enabled: false)
        var root = FlagAssignment(
            allocationKey: "root-allocation",
            variationKey: "root-variant",
            variation: .boolean(true),
            reason: "TARGETING_MATCH",
            doLog: true
        )
        root.dependencyEvaluations = [.success(flagKey: "silent-parent", isPresentInAssignment: true)]
        fixture.repository.flagsData = FlagsData(
            flags: [
                "root": root,
                "silent-parent": .init(
                    allocationKey: "parent-allocation",
                    variationKey: "parent-variant",
                    variation: .boolean(true),
                    reason: "TARGETING_MATCH",
                    doLog: false
                ),
            ],
            context: telemetryContext(nil),
            date: .mockAny()
        )

        let result = try XCTUnwrap(fixture.client.resolveDetails(key: "root", defaultValue: false))
        let telemetry = try XCTUnwrap(result.telemetry)
        fixture.client.observeEvaluation(FlagEvaluationObservation(
            flagKey: "root",
            value: .bool(true),
            variant: result.details.variant,
            reason: result.details.reason ?? "UNKNOWN",
            errorCode: nil,
            allocationKey: result.details.allocationKey,
            evaluatedAtMs: telemetry.evaluatedAtMs,
            observeFullEvaluationData: telemetry.observeFullEvaluationData,
            evaluationTelemetryOptedOut: false,
            valueType: telemetry.valueType,
            doLog: telemetry.doLog,
            serialID: telemetry.serialID,
            exposureCacheHit: result.exposure.isCacheHit,
            features: nil,
            extendedEvaluationDetails: result.extendedEvaluationDetails
        ), context: telemetryContext(nil))

        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.map(\.flagKey), ["silent-parent", "root"])
        XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.map { $0.0 }, ["silent-parent", "root"])
        XCTAssertEqual(fixture.exposures.logExposureCalls.map(\.flagKey), ["root"])
    }

    func testFinalRootErrorEmitsDependencyEvaluationsAndRUMButSuppressesAllExposures() throws {
        let fixture = makeTelemetryFixture(enabled: false)
        fixture.repository.flagsData = FlagsData(
            flags: [
                "parent": .init(
                    allocationKey: "parent-allocation",
                    variationKey: "parent-variant",
                    variation: .boolean(true),
                    reason: "TARGETING_MATCH",
                    doLog: true
                ),
            ],
            flagEvaluationErrors: [
                "root": .init(
                    dependencyEvaluations: [
                        .success(flagKey: "parent", isPresentInAssignment: true),
                        .failure(flagKey: "missing", errorCode: "FLAG_NOT_FOUND", errorMessage: "missing dependency"),
                    ]
                ),
            ],
            context: telemetryContext(nil),
            date: .mockAny()
        )

        let result = fixture.client.resolveDetails(key: "root", defaultValue: "fallback")
        let details = try XCTUnwrap(result?.details)

        XCTAssertEqual(details.value, "fallback")
        XCTAssertEqual(details.error, .general)
        let envelope = ExtendedEvaluationDetailsCodec.decode(result?.extendedEvaluationDetails)
        XCTAssertEqual(envelope?.parentEvaluations.map(\.flagKey), ["parent", "missing"])
        XCTAssertEqual(envelope?.parentEvaluations.last?.errorCode, .flagNotFound)
        XCTAssertEqual(envelope?.parentEvaluations.last?.sanitizedErrorMessage, "missing dependency")
        XCTAssertNil(envelope?.parentEvaluations.first?.exposureCacheHit)
        XCTAssertTrue(fixture.evaluations.logEvaluationCalls.isEmpty)
        let telemetry = try XCTUnwrap(result?.telemetry)
        fixture.client.observeEvaluation(FlagEvaluationObservation(
            flagKey: "root",
            value: .string("fallback"),
            variant: nil,
            reason: "ERROR",
            errorCode: "GENERAL",
            allocationKey: nil,
            evaluatedAtMs: telemetry.evaluatedAtMs,
            observeFullEvaluationData: telemetry.observeFullEvaluationData,
            evaluationTelemetryOptedOut: telemetry.evaluationTelemetryOptedOut,
            valueType: telemetry.valueType,
            doLog: false,
            serialID: nil,
            exposureCacheHit: nil,
            features: nil,
            extendedEvaluationDetails: result?.extendedEvaluationDetails
        ), context: telemetryContext(nil))

        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.map(\.flagKey), ["parent", "missing", "root"])
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.map(\.error), [nil, "FLAG_NOT_FOUND", "GENERAL"])
        XCTAssertTrue(fixture.exposures.logExposureCalls.isEmpty)
        XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.map { $0.0 }, ["parent"])
    }

    func testIndependentEvaluationDoesNotAttachExtendedDetails() throws {
        let fixture = makeTelemetryFixture(enabled: false)

        let result = try XCTUnwrap(fixture.client.resolveDetails(key: "flag", defaultValue: false))

        XCTAssertNil(result.extendedEvaluationDetails)
    }

    func testAbsentOrInvalidDependencyEnvelopeObservesOnlyTheRoot() {
        let oversizedParents = (0...64)
            .map {
                #"{"flagKey":"parent-\#($0)","reason":"DEFAULT","doLog":false,"isPresentInAssignment":false}"#
            }
            .joined(separator: ",")
        let envelopes: [String?] = [
            nil,
            "not-json",
            #"{"version":99,"parentEvaluations":[{"flagKey":"partial","reason":"DEFAULT","doLog":false,"isPresentInAssignment":false}]}"#,
            #"{"version":1,"parentEvaluations":[\#(oversizedParents)]}"#,
        ]

        for envelope in envelopes {
            let fixture = makeTelemetryFixture(enabled: false)
            fixture.client.observeEvaluation(FlagEvaluationObservation(
                flagKey: "root",
                value: .bool(true),
                variant: "root-on",
                reason: "TARGETING_MATCH",
                errorCode: nil,
                allocationKey: "root-allocation",
                evaluatedAtMs: 1,
                observeFullEvaluationData: false,
                evaluationTelemetryOptedOut: false,
                valueType: "boolean",
                doLog: false,
                serialID: nil,
                exposureCacheHit: nil,
                features: nil,
                extendedEvaluationDetails: envelope
            ), context: telemetryContext(nil))

            XCTAssertEqual(fixture.evaluations.logEvaluationCalls.map(\.flagKey), ["root"])
            XCTAssertEqual(fixture.evaluations.logEvaluationCalls.first?.assignment.variation, .boolean(true))
            XCTAssertTrue(fixture.exposures.logExposureCalls.isEmpty)
        }
    }

    func testRehydrationUsesOneFallbackTimestampAndAbsentPrivacyIsFalse() throws {
        let parent = ParentEvaluationDetailsWire(
            flagKey: "parent",
            value: .bool(true),
            valueType: .boolean,
            variant: "on",
            reason: "TARGETING_MATCH",
            errorCode: nil,
            sanitizedErrorMessage: nil,
            allocationKey: "parent-allocation",
            targetingRuleKey: nil,
            serialId: nil,
            doLog: true,
            isPresentInAssignment: true,
            exposureCacheHit: false,
            features: nil
        )
        let wire = ExtendedEvaluationDetailsWire(parentEvaluations: [parent])
        let envelope = try XCTUnwrap(ExtendedEvaluationDetailsCodec.encode(wire))
        for invalidTimestamp: Int64? in [nil, -1, 9_007_199_254_740_992] {
            let extended = FlagEvaluationObservation(
                flagKey: "root",
                value: .bool(true),
                variant: "on",
                reason: "TARGETING_MATCH",
                errorCode: nil,
                allocationKey: "root-allocation",
                evaluatedAtMs: invalidTimestamp,
                observeFullEvaluationData: nil,
                evaluationTelemetryOptedOut: false,
                valueType: "boolean",
                doLog: true,
                serialID: nil,
                exposureCacheHit: false,
                features: nil,
                extendedEvaluationDetails: envelope
            ).rehydrated()
            let records = extended.parentEvaluations + [extended.root]

            XCTAssertEqual(records.map(\.flagKey), ["parent", "root"])
            XCTAssertEqual(Set(records.map(\.evaluatedAtMs)).count, 1)
            XCTAssertGreaterThan(records[0].evaluatedAtMs, 0)
            XCTAssertTrue(records.allSatisfy { !$0.observeFullEvaluationData })
        }

        for validTimestamp: Int64 in [0, 9_007_199_254_740_991] {
            let extended = FlagEvaluationObservation(
                flagKey: "root",
                value: .bool(true),
                variant: "on",
                reason: "TARGETING_MATCH",
                errorCode: nil,
                allocationKey: "root-allocation",
                evaluatedAtMs: validTimestamp,
                observeFullEvaluationData: false,
                evaluationTelemetryOptedOut: false,
                valueType: "boolean",
                doLog: true,
                serialID: nil,
                exposureCacheHit: false,
                features: nil,
                extendedEvaluationDetails: envelope
            ).rehydrated()
            let records = extended.parentEvaluations + [extended.root]

            XCTAssertEqual(records.map(\.evaluatedAtMs), [validTimestamp, validTimestamp])
        }
    }

    func testDirectEvaluationObservesImmediatelyOnceWhileProviderResolutionWaitsForFinally() throws {
        let direct = makeTelemetryFixture(enabled: false)

        _ = direct.client.getBooleanDetails(key: "flag", defaultValue: false)

        XCTAssertEqual(direct.evaluations.logEvaluationCalls.count, 1)
        XCTAssertEqual(direct.exposures.logExposureCalls.count, 1)
        XCTAssertEqual(direct.rum.sendFlagEvaluationCalls.count, 1)

        let deferred = makeTelemetryFixture(enabled: false)
        let result = try XCTUnwrap(deferred.client.resolveDetails(key: "flag", defaultValue: false))
        XCTAssertTrue(deferred.evaluations.logEvaluationCalls.isEmpty)
        XCTAssertTrue(deferred.exposures.logExposureCalls.isEmpty)
        XCTAssertTrue(deferred.rum.sendFlagEvaluationCalls.isEmpty)
        let telemetry = try XCTUnwrap(result.telemetry)

        deferred.client.observeEvaluation(FlagEvaluationObservation(
            flagKey: result.details.key,
            value: .bool(result.details.value),
            variant: result.details.variant,
            reason: result.details.reason ?? "UNKNOWN",
            errorCode: nil,
            allocationKey: result.details.allocationKey,
            evaluatedAtMs: telemetry.evaluatedAtMs,
            observeFullEvaluationData: telemetry.observeFullEvaluationData,
            evaluationTelemetryOptedOut: telemetry.evaluationTelemetryOptedOut,
            valueType: telemetry.valueType,
            doLog: telemetry.doLog,
            serialID: telemetry.serialID,
            exposureCacheHit: result.exposure.isExposure ? result.exposure.isCacheHit : nil,
            features: RoutedFeatures(
                publicHook: result.exposure.features,
                exposureEvent: telemetry.exposureFeatures,
                evaluationEvent: telemetry.evaluationFeatures
            ),
            extendedEvaluationDetails: result.extendedEvaluationDetails
        ), context: telemetryContext(nil))

        XCTAssertEqual(deferred.evaluations.logEvaluationCalls.count, 1)
        XCTAssertEqual(deferred.exposures.logExposureCalls.count, 1)
        XCTAssertEqual(deferred.rum.sendFlagEvaluationCalls.count, 1)
    }

    func testDeferredObservationPreservesEvaluationTelemetryOptOutButStillAdmitsExposure() throws {
        let fixture = makeTelemetryFixture(enabled: true)
        fixture.repository.flagsData = telemetryFlagsData(context: telemetryContext(.bool(true)))
        let result = try XCTUnwrap(fixture.client.resolveDetails(key: "flag", defaultValue: false))
        let telemetry = try XCTUnwrap(result.telemetry)
        XCTAssertTrue(telemetry.evaluationTelemetryOptedOut)

        fixture.client.observeEvaluation(FlagEvaluationObservation(
            flagKey: result.details.key,
            value: .bool(result.details.value),
            variant: result.details.variant,
            reason: result.details.reason ?? "UNKNOWN",
            errorCode: nil,
            allocationKey: result.details.allocationKey,
            evaluatedAtMs: telemetry.evaluatedAtMs,
            observeFullEvaluationData: telemetry.observeFullEvaluationData,
            evaluationTelemetryOptedOut: telemetry.evaluationTelemetryOptedOut,
            valueType: telemetry.valueType,
            doLog: telemetry.doLog,
            serialID: telemetry.serialID,
            exposureCacheHit: result.exposure.isCacheHit,
            features: RoutedFeatures(
                publicHook: result.exposure.features,
                exposureEvent: telemetry.exposureFeatures,
                evaluationEvent: telemetry.evaluationFeatures
            ),
            extendedEvaluationDetails: result.extendedEvaluationDetails
        ), context: telemetryContext(.bool(true)))

        XCTAssertTrue(fixture.evaluations.logEvaluationCalls.isEmpty)
        XCTAssertTrue(fixture.rum.sendFlagEvaluationCalls.isEmpty)
        XCTAssertEqual(fixture.exposures.logExposureCalls.map(\.flagKey), ["flag"])
    }

    func testFinalObservationUsesLiveAtomicAdmissionNotTheProvisionalVerdict() throws {
        let scope = FeatureScopeMock()
        let repository = FlagsRepositoryMock(flagsData: telemetryFlagsData(context: telemetryContext(nil)))
        let client = FlagsClient(
            repository: repository,
            exposureLogger: ExposureLogger(dateProvider: DateProviderMock(), featureScope: scope),
            evaluationLogger: NOPEvaluationLogger(),
            rumFlagEvaluationReporter: NOPRUMFlagEvaluationReporter()
        )
        let resolutions = try [
            XCTUnwrap(client.resolveDetails(key: "flag", defaultValue: false)),
            XCTUnwrap(client.resolveDetails(key: "flag", defaultValue: false)),
        ]
        XCTAssertEqual(resolutions.map(\.exposure.isCacheHit), [false, false])

        for (index, result) in resolutions.enumerated() {
            let telemetry = try XCTUnwrap(result.telemetry)
            client.observeEvaluation(FlagEvaluationObservation(
                flagKey: "flag",
                value: .bool(true),
                variant: "variant",
                reason: "TARGETING_MATCH",
                errorCode: nil,
                allocationKey: "allocation",
                evaluatedAtMs: telemetry.evaluatedAtMs,
                observeFullEvaluationData: false,
                evaluationTelemetryOptedOut: false,
                valueType: "boolean",
                doLog: true,
                serialID: nil,
                exposureCacheHit: index == 0 ? true : false,
                features: nil,
                extendedEvaluationDetails: nil
            ), context: telemetryContext(nil))
        }

        XCTAssertEqual(scope.eventsWritten(ofType: ExposureEvent.self).count, 1)
    }

    func testParentAndRootUseIndependentLiveExposureCacheAdmission() throws {
        let context = telemetryContext(nil)

        for primedFlag in ["parent", "root"] {
            let scope = FeatureScopeMock()
            let logger = ExposureLogger(dateProvider: DateProviderMock(), featureScope: scope)
            var root = FlagAssignment(
                allocationKey: "root-allocation",
                variationKey: "root-variant",
                variation: .boolean(true),
                reason: "TARGETING_MATCH",
                doLog: true
            )
            root.dependencyEvaluations = [.success(flagKey: "parent", isPresentInAssignment: true)]
            let parent = FlagAssignment(
                allocationKey: "parent-allocation",
                variationKey: "parent-variant",
                variation: .boolean(true),
                reason: "TARGETING_MATCH",
                doLog: true
            )
            let repository = FlagsRepositoryMock(flagsData: FlagsData(
                flags: ["root": root, "parent": parent],
                context: context,
                date: .mockAny()
            ))
            let client = FlagsClient(
                repository: repository,
                exposureLogger: logger,
                evaluationLogger: NOPEvaluationLogger(),
                rumFlagEvaluationReporter: NOPRUMFlagEvaluationReporter()
            )
            logger.logExposure(
                for: primedFlag,
                assignment: primedFlag == "root" ? root : parent,
                evaluationContext: context,
                sendsToDatadog: false
            )

            let result = try XCTUnwrap(client.resolveDetails(key: "root", defaultValue: false))
            let telemetry = try XCTUnwrap(result.telemetry)
            let envelope = try XCTUnwrap(ExtendedEvaluationDetailsCodec.decode(result.extendedEvaluationDetails))
            XCTAssertEqual(envelope.parentEvaluations.count, 1)
            XCTAssertEqual(envelope.parentEvaluations.first?.exposureCacheHit, primedFlag == "parent")
            XCTAssertEqual(result.exposure.isCacheHit, primedFlag == "root")

            client.observeEvaluation(FlagEvaluationObservation(
                flagKey: "root",
                value: .bool(true),
                variant: result.details.variant,
                reason: result.details.reason ?? "UNKNOWN",
                errorCode: nil,
                allocationKey: result.details.allocationKey,
                evaluatedAtMs: telemetry.evaluatedAtMs,
                observeFullEvaluationData: telemetry.observeFullEvaluationData,
                evaluationTelemetryOptedOut: false,
                valueType: telemetry.valueType,
                doLog: telemetry.doLog,
                serialID: telemetry.serialID,
                exposureCacheHit: result.exposure.isCacheHit,
                features: nil,
                extendedEvaluationDetails: result.extendedEvaluationDetails
            ), context: context)

            XCTAssertEqual(
                scope.eventsWritten(ofType: ExposureEvent.self).map(\.flag.key),
                [primedFlag == "parent" ? "root" : "parent"]
            )
        }
    }

    func testStaleProvisionalCacheHitCannotSuppressLiveAdmissionAfterEviction() throws {
        let scope = FeatureScopeMock()
        let client = FlagsClient(
            repository: FlagsRepositoryMock(flagsData: telemetryFlagsData(context: telemetryContext(nil))),
            exposureLogger: ExposureLogger(dateProvider: DateProviderMock(), featureScope: scope),
            evaluationLogger: NOPEvaluationLogger(),
            rumFlagEvaluationReporter: NOPRUMFlagEvaluationReporter()
        )
        let result = try XCTUnwrap(client.resolveDetails(key: "flag", defaultValue: false))
        let telemetry = try XCTUnwrap(result.telemetry)

        // A cache can evict between resolution and finalization. The stale provisional hit is
        // advisory only; native finalization rechecks its live cache, which is empty here.
        client.observeEvaluation(FlagEvaluationObservation(
            flagKey: "flag",
            value: .bool(true),
            variant: result.details.variant,
            reason: result.details.reason ?? "UNKNOWN",
            errorCode: nil,
            allocationKey: result.details.allocationKey,
            evaluatedAtMs: telemetry.evaluatedAtMs,
            observeFullEvaluationData: telemetry.observeFullEvaluationData,
            evaluationTelemetryOptedOut: false,
            valueType: telemetry.valueType,
            doLog: telemetry.doLog,
            serialID: telemetry.serialID,
            exposureCacheHit: true,
            features: nil,
            extendedEvaluationDetails: nil
        ), context: telemetryContext(nil))

        XCTAssertEqual(scope.eventsWritten(ofType: ExposureEvent.self).map(\.flag.key), ["flag"])
    }

    func testRefreshBetweenResolveAndFinallyDoesNotSuppressTheCapturedCandidate() throws {
        let fixture = makeTelemetryFixture(enabled: false)
        fixture.exposures.decision = ExposureDecision(isExposure: true, isCacheHit: true)
        let result = try XCTUnwrap(fixture.client.resolveDetails(key: "flag", defaultValue: false))
        let telemetry = try XCTUnwrap(result.telemetry)
        fixture.repository.flagsData = telemetryFlagsData(context: telemetryContext(nil, subject: "new-user"))

        fixture.client.observeEvaluation(FlagEvaluationObservation(
            flagKey: "flag",
            value: .bool(true),
            variant: result.details.variant,
            reason: result.details.reason ?? "UNKNOWN",
            errorCode: nil,
            allocationKey: result.details.allocationKey,
            evaluatedAtMs: telemetry.evaluatedAtMs,
            observeFullEvaluationData: telemetry.observeFullEvaluationData,
            evaluationTelemetryOptedOut: false,
            valueType: telemetry.valueType,
            doLog: telemetry.doLog,
            serialID: telemetry.serialID,
            exposureCacheHit: true,
            features: RoutedFeatures(
                publicHook: result.exposure.features,
                exposureEvent: telemetry.exposureFeatures,
                evaluationEvent: telemetry.evaluationFeatures
            ),
            extendedEvaluationDetails: nil
        ), context: telemetryContext(nil, subject: "user"))

        XCTAssertEqual(fixture.exposures.logExposureCalls.count, 1)
        XCTAssertEqual(fixture.exposures.logExposureCalls.first?.context.targetingKey, "user")
        XCTAssertEqual(fixture.exposures.logExposureCalls.first?.assignment.variationKey, "variant")
    }

    func testRootPrivacyAbsentFalseAndTrueOnlyChangesEvaluationPrivacy() throws {
        for rootPrivacy: Bool? in [nil, false, true] {
            let observeFullEvaluationData = rootPrivacy ?? false
            let fixture = makeTelemetryFixture(enabled: false)
            var root = FlagAssignment(
                allocationKey: "root-allocation",
                variationKey: "root-variant",
                variation: .boolean(true),
                reason: "TARGETING_MATCH",
                doLog: true
            )
            root.dependencyEvaluations = [
                .success(flagKey: "parent", isPresentInAssignment: true),
            ]
            let parent = FlagAssignment(
                allocationKey: "parent-allocation",
                variationKey: "parent-variant",
                variation: .boolean(true),
                reason: "TARGETING_MATCH",
                doLog: true
            )
            fixture.repository.flagsData = FlagsData(
                flags: ["root": root, "parent": parent],
                context: telemetryContext(nil),
                date: .mockAny(),
                observeFullEvaluationData: observeFullEvaluationData
            )

            let result = try XCTUnwrap(fixture.client.resolveDetails(key: "root", defaultValue: false))
            let encoded = try XCTUnwrap(result.extendedEvaluationDetails)
            let telemetry = try XCTUnwrap(result.telemetry)

            XCTAssertFalse(encoded.contains("observeFullEvaluationData"))
            XCTAssertFalse(encoded.contains("evaluatedAtMs"))
            XCTAssertEqual(result.details.observeFullEvaluationData, observeFullEvaluationData)
            fixture.client.observeEvaluation(FlagEvaluationObservation(
                flagKey: "root",
                value: .bool(true),
                variant: result.details.variant,
                reason: result.details.reason ?? "UNKNOWN",
                errorCode: nil,
                allocationKey: result.details.allocationKey,
                evaluatedAtMs: telemetry.evaluatedAtMs,
                observeFullEvaluationData: rootPrivacy,
                evaluationTelemetryOptedOut: false,
                valueType: telemetry.valueType,
                doLog: telemetry.doLog,
                serialID: telemetry.serialID,
                exposureCacheHit: result.exposure.isCacheHit,
                features: RoutedFeatures(
                    publicHook: result.exposure.features,
                    exposureEvent: telemetry.exposureFeatures,
                    evaluationEvent: telemetry.evaluationFeatures
                ),
                extendedEvaluationDetails: encoded
            ), context: telemetryContext(nil))

            XCTAssertEqual(fixture.evaluations.logEvaluationCalls.map(\.assignment.observeFullEvaluationData), [observeFullEvaluationData, observeFullEvaluationData])
            XCTAssertEqual(fixture.exposures.logExposureCalls.map(\.flagKey), ["parent", "root"])
        }
    }

    func testOversizedParentTraceOmitsEnvelopeWithoutChangingRootOrCarrier() throws {
        let fixture = makeTelemetryFixture(enabled: false)
        fixture.exposures.decision = ExposureDecision(isExposure: true, isCacheHit: true)
        let parentKeys = (0...64).map { "parent-\($0)" }
        var root = FlagAssignment(
            allocationKey: "root-allocation",
            variationKey: "root-variant",
            variation: .boolean(true),
            reason: "TARGETING_MATCH",
            doLog: true
        )
        root.dependencyEvaluations = parentKeys.map {
            .success(flagKey: $0, isPresentInAssignment: false)
        }
        root.features = [
            SplitFeature(key: "root-feature", value: .string("root-value"), destinations: ["HOOK"])
        ]
        var flags = Dictionary(uniqueKeysWithValues: parentKeys.map { ($0, FlagAssignment.mockAnyBoolean()) })
        flags["root"] = root
        fixture.repository.flagsData = FlagsData(
            flags: flags,
            context: telemetryContext(nil),
            date: .mockAny()
        )

        let result = try XCTUnwrap(fixture.client.resolveDetails(key: "root", defaultValue: false))

        XCTAssertNil(result.extendedEvaluationDetails)
        XCTAssertEqual(result.details.key, "root")
        XCTAssertTrue(result.details.value)
        XCTAssertEqual(result.details.variant, "root-variant")
        XCTAssertEqual(result.details.reason, "TARGETING_MATCH")
        XCTAssertNil(result.details.error)
        XCTAssertEqual(result.details.allocationKey, "root-allocation")
        XCTAssertEqual(result.details.flagMetadata, ["__dd_feature.root-feature": .string("root-value")])
        XCTAssertTrue(result.exposure.isExposure)
        XCTAssertTrue(result.exposure.isCacheHit)
        XCTAssertEqual(result.exposure.targetingKey, "user")
        XCTAssertEqual(result.exposure.features, ["root-feature": .string("root-value")])
    }

    func testDependentRootTypeMismatchEmitsSuccessfulAncestorRUMButNoExposure() {
        let fixture = makeTelemetryFixture(enabled: false)
        var root = FlagAssignment(
            allocationKey: "root-allocation",
            variationKey: "root-variant",
            variation: .boolean(true),
            reason: "TARGETING_MATCH",
            doLog: true
        )
        root.dependencyEvaluations = [.success(flagKey: "parent", isPresentInAssignment: true)]
        fixture.repository.flagsData = FlagsData(
            flags: [
                "root": root,
                "parent": .init(
                    allocationKey: "parent-allocation",
                    variationKey: "parent-variant",
                    variation: .boolean(true),
                    reason: "TARGETING_MATCH",
                    doLog: true
                ),
            ],
            context: telemetryContext(nil),
            date: .mockAny()
        )

        let details = fixture.client.getDetails(key: "root", defaultValue: "fallback")

        XCTAssertEqual(details.value, "fallback")
        XCTAssertEqual(details.error, .typeMismatch)
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.map(\.flagKey), ["parent", "root"])
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.map(\.error), [nil, "TYPE_MISMATCH"])
        XCTAssertTrue(fixture.exposures.logExposureCalls.isEmpty)
        XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.map { $0.0 }, ["parent"])
    }

    func testMalformedDependencyGraphReportsParseErrorAndReturnsPublicGeneral() {
        let fixture = makeTelemetryFixture(enabled: false)
        var root = FlagAssignment.mockAnyBoolean()
        root.dependencyEvaluations = [
            .success(flagKey: "missing-parent", isPresentInAssignment: true),
        ]
        fixture.repository.flagsData = FlagsData(
            flags: ["root": root],
            context: telemetryContext(nil),
            date: .mockAny()
        )

        let details = fixture.client.getBooleanDetails(key: "root", defaultValue: false)

        XCTAssertEqual(details.error, .general)
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.map(\.error), ["PARSE_ERROR"])
        XCTAssertTrue(fixture.exposures.logExposureCalls.isEmpty)
        XCTAssertTrue(fixture.rum.sendFlagEvaluationCalls.isEmpty)
    }

    func testDependentAncestorExposuresUseExistingDeduplication() {
        let scope = FeatureScopeMock()
        var root = FlagAssignment(
            allocationKey: "root-allocation",
            variationKey: "root-variant",
            variation: .boolean(true),
            reason: "TARGETING_MATCH",
            doLog: true
        )
        root.dependencyEvaluations = [.success(flagKey: "parent", isPresentInAssignment: true)]
        let repository = FlagsRepositoryMock(flagsData: FlagsData(
            flags: [
                "root": root,
                "parent": .init(
                    allocationKey: "parent-allocation",
                    variationKey: "parent-variant",
                    variation: .boolean(true),
                    reason: "TARGETING_MATCH",
                    doLog: true
                ),
            ],
            context: .init(targetingKey: "subject"),
            date: .mockAny()
        ))
        let client = FlagsClient(
            repository: repository,
            exposureLogger: ExposureLogger(dateProvider: DateProviderMock(), featureScope: scope),
            evaluationLogger: EvaluationLoggerMock(),
            rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
        )

        XCTAssertTrue(client.getBooleanValue(key: "root", defaultValue: false))
        XCTAssertTrue(client.getBooleanValue(key: "root", defaultValue: false))

        XCTAssertEqual(scope.eventsWritten(ofType: ExposureEvent.self).map(\.flag.key), ["parent", "root"])
    }

    func testDifferentSubjectCannotReenableInstalledSubjectsTelemetryDuringRefresh() throws {
        let fixture = makeSubjectTransitionFixture()
        fixture.client.setEvaluationContext(telemetryContext(.bool(true), subject: "A")) { _ in }
        fixture.complete(0, .success(()))

        fixture.client.setEvaluationContext(telemetryContext(.bool(false), subject: "B")) { _ in }
        XCTAssertTrue(fixture.client.getBooleanValue(key: "flag", defaultValue: false))
        fixture.aggregator.sendEvaluations()
        XCTAssertTrue(fixture.scope.eventsWritten.isEmpty)
        XCTAssertTrue(fixture.rum.sendFlagEvaluationCalls.isEmpty)
        XCTAssertEqual(fixture.exposures.logExposureCalls.count, 1)

        fixture.complete(1, .success(()))
        XCTAssertTrue(fixture.client.getBooleanValue(key: "flag", defaultValue: false))
        fixture.aggregator.sendEvaluations()
        XCTAssertEqual(fixture.scope.eventsWritten(ofType: FlagEvaluationEvent.self).count, 1)
        XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.count, 1)
        XCTAssertEqual(fixture.exposures.logExposureCalls.count, 2)
    }

    func testSameSubjectReenableSurvivesAnotherSubjectsPendingRefresh() {
        let fixture = makeSubjectTransitionFixture()
        fixture.client.setEvaluationContext(telemetryContext(.bool(true), subject: "A")) { _ in }
        fixture.complete(0, .success(()))

        fixture.client.setEvaluationContext(telemetryContext(.bool(false), subject: "A")) { _ in }
        fixture.client.setEvaluationContext(telemetryContext(.bool(false), subject: "B")) { _ in }
        XCTAssertTrue(fixture.client.getBooleanValue(key: "flag", defaultValue: false))
        fixture.aggregator.sendEvaluations()
        XCTAssertEqual(fixture.scope.eventsWritten(ofType: FlagEvaluationEvent.self).count, 1)
        XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.count, 1)
        XCTAssertEqual(fixture.exposures.logExposureCalls.first?.context.targetingKey, "A")
    }

    func testLateAssignmentResponseCannotRestoreAnOlderSubjectsOptIn() {
        let fixture = makeSubjectTransitionFixture()
        fixture.client.setEvaluationContext(telemetryContext(.bool(false), subject: "A")) { _ in }
        fixture.complete(0, .success(()))

        fixture.client.setEvaluationContext(telemetryContext(.bool(false), subject: "A")) { _ in }
        fixture.client.setEvaluationContext(telemetryContext(.bool(true), subject: "A")) { _ in }
        fixture.client.setEvaluationContext(telemetryContext(.bool(false), subject: "B")) { _ in }

        fixture.complete(1, .success(()))
        XCTAssertTrue(fixture.client.getBooleanValue(key: "flag", defaultValue: false))
        fixture.aggregator.sendEvaluations()
        XCTAssertTrue(fixture.scope.eventsWritten.isEmpty)
        XCTAssertTrue(fixture.rum.sendFlagEvaluationCalls.isEmpty)
        XCTAssertEqual(fixture.exposures.logExposureCalls.count, 1)
    }

    func testNewSubjectOptOutSuppressesPreviouslyAllowedAssignmentsImmediately() {
        let fixture = makeSubjectTransitionFixture()
        fixture.client.setEvaluationContext(telemetryContext(.bool(false), subject: "A")) { _ in }
        fixture.complete(0, .success(()))

        fixture.client.setEvaluationContext(telemetryContext(.bool(true), subject: "B")) { _ in }
        XCTAssertTrue(fixture.client.getBooleanValue(key: "flag", defaultValue: false))
        fixture.aggregator.sendEvaluations()
        XCTAssertTrue(fixture.scope.eventsWritten.isEmpty)
        XCTAssertTrue(fixture.rum.sendFlagEvaluationCalls.isEmpty)
        XCTAssertEqual(fixture.exposures.logExposureCalls.count, 1)
    }

    func testObfuscatedAssignmentsPreserveSubjectOptOutDuringRefresh() throws {
        // Given
        let obfuscation = try JSONDecoder().decode(
            FlagKeyObfuscation.self,
            from: Data(#"{"scheme":"flag-key-sha256-v1","salt":"000102030405060708090a0b0c0d0e0f"}"#.utf8)
        )
        let fixture = makeSubjectTransitionFixture(obfuscation: obfuscation)
        fixture.client.setEvaluationContext(telemetryContext(.bool(true), subject: "A")) { _ in }
        fixture.complete(0, .success(()))

        // When: resolve both a cold and warm hash lookup, then switch subjects.
        for _ in 0..<2 {
            XCTAssertTrue(fixture.client.getBooleanValue(key: "flag", defaultValue: false))
        }
        fixture.client.setEvaluationContext(telemetryContext(.bool(false), subject: "B")) { _ in }
        XCTAssertTrue(fixture.client.getBooleanValue(key: "flag", defaultValue: false))
        fixture.aggregator.sendEvaluations()

        // Then
        XCTAssertTrue(fixture.scope.eventsWritten.isEmpty)
        XCTAssertTrue(fixture.rum.sendFlagEvaluationCalls.isEmpty)
        XCTAssertEqual(fixture.exposures.logExposureCalls.count, 3)
        XCTAssertTrue(fixture.exposures.logExposureCalls.allSatisfy { $0.context.targetingKey == "A" })

        fixture.complete(1, .success(()))
        XCTAssertTrue(fixture.client.getBooleanValue(key: "flag", defaultValue: false))
        fixture.aggregator.sendEvaluations()
        XCTAssertEqual(fixture.scope.eventsWritten(ofType: FlagEvaluationEvent.self).count, 1)
        XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.count, 1)
        XCTAssertEqual(fixture.exposures.logExposureCalls.last?.context.targetingKey, "B")
    }

    private func makeSubjectTransitionFixture(obfuscation: FlagKeyObfuscation? = nil) -> (
        client: FlagsClient,
        aggregator: EvaluationAggregator,
        scope: FeatureScopeMock,
        rum: RUMFlagEvaluationReporterMock,
        exposures: ExposureLoggerMock,
        complete: (Int, Result<Void, FlagsError>) -> Void
    ) {
        let scope = FeatureScopeMock(context: .mockWith(source: "ios"))
        var pending: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void] = []
        let fetcher = FlagAssignmentsFetcherMock { _, completion in pending.append(completion) }
        let repository = FlagsRepository(
            clientName: "subject-transitions",
            flagAssignmentsFetcher: fetcher,
            dateProvider: DateProviderMock(),
            featureScope: scope,
            flagSelection: nil,
            initializationTimeout: nil
        )
        scope.dataStore.flush()
        let aggregator = EvaluationAggregator(dateProvider: DateProviderMock(), featureScope: scope, flushInterval: 100)
        let rum = RUMFlagEvaluationReporterMock()
        let exposures = ExposureLoggerMock()
        let client = FlagsClient(
            repository: repository,
            exposureLogger: exposures,
            evaluationLogger: EvaluationLogger(aggregator: aggregator),
            rumFlagEvaluationReporter: rum,
            configuration: .init(enableEvaluationTelemetryOptOutParameter: true)
        )
        let flags = Dictionary(uniqueKeysWithValues: telemetryFlagsData(context: telemetryContext(nil)).flags.map {
            (obfuscation?.lookupKey(for: $0.key) ?? $0.key, $0.value)
        })
        return (client, aggregator, scope, rum, exposures, { index, result in
            pending[index](result.map { FlagAssignmentsResponse(flags: flags, obfuscation: obfuscation) })
        })
    }

    func testPreviousConfigurationInitializerKeepsDisabledMode() {
        let initializer: (Bool) -> FlagsClient.Configuration = FlagsClient.Configuration.init(enableEvaluationTelemetryOptOutParameter:)
        for enabled in [false, true] {
            let configuration = initializer(enabled)
            XCTAssertEqual(configuration.enableEvaluationTelemetryOptOutParameter, enabled)
            XCTAssertEqual(configuration.experimentationOptOutMode, .disabled)
        }
    }

    func testEvaluationTelemetryConfigurationDefaultsToDisabled() {
        XCTAssertFalse(FlagsClient.Configuration().enableEvaluationTelemetryOptOutParameter)
    }

    func testEvaluationTelemetryOptOutRequiresActivationAndTypedTrue() {
        let values: [AnyValue?] = [nil, .bool(false), .bool(true), .null, .string("true"), .int(1), .double(1), .array([.bool(true)]), .dictionary(["value": .bool(true)])]
        for enabled in [false, true] {
            for value in values {
                let fixture = makeTelemetryFixture(enabled: enabled)
                let context = telemetryContext(value)
                fixture.client.setEvaluationContext(context) { _ in }
                let details = fixture.client.getDetails(key: "flag", defaultValue: false)
                XCTAssertTrue(details.value)
                XCTAssertEqual(details.variant, "variant")
                XCTAssertEqual(details.allocationKey, "allocation")
                XCTAssertEqual(details.reason, "TARGETING_MATCH")
                XCTAssertNil(details.error)
                let expectedCount = enabled && value == .bool(true) ? 0 : 1
                XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, expectedCount, "enabled=\(enabled), value=\(String(describing: value))")
                XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.count, expectedCount)
                XCTAssertEqual(fixture.exposures.logExposureCalls.count, 1)
                XCTAssertEqual(fixture.repository.context?.attributes["dd_evaluation_telemetry_opt_out"], value)
                XCTAssertEqual(fixture.exposures.logExposureCalls.first?.context.attributes["dd_evaluation_telemetry_opt_out"], value)
            }
        }
    }

    func testOptOutSuppressesAllEvaluationErrorsAndDefaults() {
        let fixture = makeTelemetryFixture(enabled: true)
        fixture.client.setEvaluationContext(telemetryContext(.bool(true))) { _ in }
        XCTAssertEqual(fixture.client.getDetails(key: "missing", defaultValue: false).error, .flagNotFound)
        XCTAssertEqual(fixture.client.getDetails(key: "flag", defaultValue: "fallback").error, .typeMismatch)
        fixture.repository.flagsData = nil
        XCTAssertEqual(fixture.client.getDetails(key: "flag", defaultValue: false).error, .providerNotReady)
        XCTAssertTrue(fixture.evaluations.logEvaluationCalls.isEmpty)
        XCTAssertTrue(fixture.rum.sendFlagEvaluationCalls.isEmpty)
        XCTAssertTrue(fixture.exposures.logExposureCalls.isEmpty)
    }

    func testTelemetryAttributeUpdatesRefreshWithTheFullContext() {
        let fixture = makeTelemetryFixture(enabled: true)
        var requested: [FlagsEvaluationContext] = []
        fixture.repository.setEvaluationContextStub = { [weak repository = fixture.repository] context, completion in
            requested.append(context)
            repository?.flagsData?.context = context
            completion(.success(()))
        }
        fixture.client.setEvaluationContext(telemetryContext(.bool(false))) { _ in }
        var completed = 0
        fixture.client.setEvaluationContext(telemetryContext(.bool(true))) { _ in completed += 1 }
        XCTAssertEqual(completed, 1)
        XCTAssertEqual(requested.count, 2)
        XCTAssertEqual(fixture.repository.context, telemetryContext(.bool(true)))
        _ = fixture.client.getDetails(key: "flag", defaultValue: false)
        XCTAssertTrue(fixture.evaluations.logEvaluationCalls.isEmpty)
        fixture.client.setEvaluationContext(telemetryContext(.bool(false))) { _ in completed += 1 }
        _ = fixture.client.getDetails(key: "flag", defaultValue: false)
        XCTAssertEqual(completed, 2)
        XCTAssertEqual(requested.count, 3)
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, 1)
        XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.count, 1)
        XCTAssertEqual(fixture.repository.context, telemetryContext(.bool(false)))

        // Repeating the same full context preserves the existing explicit refresh behavior.
        fixture.client.setEvaluationContext(telemetryContext(.bool(false))) { _ in }
        XCTAssertEqual(requested.count, 4)
        fixture.client.setEvaluationContext(telemetryContext(.bool(false), subject: "other-user")) { _ in }
        XCTAssertEqual(requested.count, 5)
        fixture.client.setEvaluationContext(.init(targetingKey: "other-user", attributes: ["plan": .string("new")])) { _ in }
        XCTAssertEqual(requested.count, 6)
    }

    func testDisabledControlPreservesAllContextUpdates() {
        let fixture = makeTelemetryFixture(enabled: false)
        var requested: [FlagsEvaluationContext] = []
        fixture.repository.setEvaluationContextStub = { [weak repository = fixture.repository] context, completion in
            requested.append(context)
            repository?.flagsData?.context = context
            completion(.success(()))
        }
        fixture.client.setEvaluationContext(telemetryContext(.bool(false))) { _ in }
        fixture.client.setEvaluationContext(telemetryContext(.bool(true))) { _ in }
        _ = fixture.client.getDetails(key: "flag", defaultValue: false)
        XCTAssertEqual(requested.map { $0.attributes["dd_evaluation_telemetry_opt_out"] }, [.bool(false), .bool(true)])
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, 1)
        XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.count, 1)
    }

    func testPendingOrFailedAssignmentCannotRestorePreviousTelemetryPolicy() throws {
        let fixture = makeTelemetryFixture(enabled: true)
        var pending: [(FlagsEvaluationContext, (Result<Void, FlagsError>) -> Void)] = []
        fixture.repository.setEvaluationContextStub = { context, completion in pending.append((context, completion)) }
        fixture.repository.flagsData = nil
        fixture.client.setEvaluationContext(telemetryContext(.bool(false))) { _ in }
        var completed = false
        fixture.client.setEvaluationContext(telemetryContext(.bool(true))) { _ in completed = true }
        XCTAssertFalse(completed)
        XCTAssertEqual(pending.count, 2)
        XCTAssertEqual(fixture.client.getDetails(key: "flag", defaultValue: false).error, .providerNotReady)
        XCTAssertTrue(fixture.evaluations.logEvaluationCalls.isEmpty)

        fixture.repository.flagsData = telemetryFlagsData(context: pending[0].0)
        pending[0].1(.success(()))
        XCTAssertTrue(fixture.client.getDetails(key: "flag", defaultValue: false).value)
        XCTAssertTrue(fixture.evaluations.logEvaluationCalls.isEmpty)

        pending[1].1(.failure(.invalidResponse))
        XCTAssertTrue(completed)
        XCTAssertTrue(fixture.client.getDetails(key: "flag", defaultValue: false).value)
        XCTAssertTrue(fixture.evaluations.logEvaluationCalls.isEmpty)

        fixture.client.setEvaluationContext(telemetryContext(.bool(true), subject: "other-user")) { _ in }
        XCTAssertEqual(pending.count, 3)
        fixture.repository.flagsData = nil
        pending[2].1(.failure(.invalidResponse))
        XCTAssertEqual(fixture.client.getDetails(key: "flag", defaultValue: false).error, .providerNotReady)
        XCTAssertTrue(fixture.evaluations.logEvaluationCalls.isEmpty)
        fixture.client.setEvaluationContext(telemetryContext(.bool(false), subject: "other-user")) { _ in }
        XCTAssertEqual(pending.count, 4)
        _ = fixture.client.getDetails(key: "flag", defaultValue: false)
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, 1)
    }

    func testTelemetryPolicyIsIndependentAcrossClientsAndCachedAssignments() {
        let optedOut = makeTelemetryFixture(enabled: true)
        let normal = makeTelemetryFixture(enabled: true)
        optedOut.repository.flagsData?.flags["flag"]?.reason = "CACHED"
        optedOut.client.setEvaluationContext(telemetryContext(.bool(true))) { _ in }
        normal.client.setEvaluationContext(telemetryContext(.bool(false))) { _ in }
        XCTAssertEqual(optedOut.client.getDetails(key: "flag", defaultValue: false).reason, "CACHED")
        XCTAssertTrue(normal.client.getDetails(key: "flag", defaultValue: false).value)
        XCTAssertTrue(optedOut.evaluations.logEvaluationCalls.isEmpty)
        XCTAssertEqual(normal.evaluations.logEvaluationCalls.count, 1)
        XCTAssertEqual(optedOut.exposures.logExposureCalls.count, 1)
    }

    func testSPIUsesTypedContextWithoutSuppressingExposures() throws {
        for enabled in [false, true] {
            let fixture = makeTelemetryFixture(enabled: enabled)
            let assignment = try XCTUnwrap(fixture.repository.flagAssignment(for: "flag"))
            fixture.client.sendFlagEvaluation(key: "flag", assignment: assignment, context: telemetryContext(.bool(true)))
            fixture.client.sendFlagEvaluation(key: "flag", assignment: assignment, context: telemetryContext(.string("true")))
            XCTAssertEqual(fixture.exposures.logExposureCalls.count, 2)
            XCTAssertEqual(fixture.exposures.logExposureCalls.map { $0.context.attributes["dd_evaluation_telemetry_opt_out"] }, [.bool(true), .string("true")])
            XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, enabled ? 1 : 2)
            XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.count, enabled ? 1 : 2)
        }
    }

    func testSPIStripsAssignmentTokenFromAllTrackingPaths() throws {
        let fixture = makeTelemetryFixture(enabled: true)
        let assignment = try XCTUnwrap(fixture.repository.flagAssignment(for: "flag"))
        let context = FlagsEvaluationContext(
            targetingKey: "subject",
            attributes: [
                "plan": .string("premium"),
                AssignmentAuthorization.contextAttribute: .string("opaque-token")
            ]
        )

        fixture.client.sendFlagEvaluation(key: "flag", assignment: assignment, context: context)
        fixture.client.sendFlagExposure(key: "flag", assignment: assignment, context: context)
        fixture.client.sendFlagEvaluationEvent(key: "flag", assignment: assignment, context: context, errorCode: nil)
        fixture.client.sendFlagEvaluationEvent(
            key: "flag",
            assignment: assignment,
            context: context,
            telemetryTargetingKey: context.targetingKey,
            observeFullEvaluationData: true,
            errorCode: nil
        )
        fixture.client.sendFlagRUMEvaluation(key: "flag", variant: "variant", context: context)

        XCTAssertTrue(fixture.exposures.logExposureCalls.allSatisfy {
            $0.context.attributes[AssignmentAuthorization.contextAttribute] == nil
        })
        XCTAssertTrue(fixture.evaluations.logEvaluationCalls.allSatisfy {
            $0.context.attributes[AssignmentAuthorization.contextAttribute] == nil
        })
    }

    func testCapturedConsentDoesNotOverrideSubjectTelemetryOptOut() throws {
        for consent in [false, true] {
            for enabled in [false, true] {
                // Given
                let fixture = makeTelemetryFixture(enabled: enabled)
                let data = try XCTUnwrap(fixture.repository.flagsData)
                fixture.repository.flagsData = FlagsData(
                    flags: data.flags,
                    context: telemetryContext(.bool(true)),
                    date: data.date,
                    observeFullEvaluationData: consent
                )

                // When
                let success = fixture.client.getBooleanDetails(key: "flag", defaultValue: false)
                let missing = fixture.client.getBooleanDetails(key: "missing", defaultValue: false)
                let mismatch = fixture.client.getStringDetails(key: "flag", defaultValue: "fallback")

                // Then
                XCTAssertTrue(success.value)
                XCTAssertEqual(missing.error, .flagNotFound)
                XCTAssertEqual(mismatch.error, .typeMismatch)
                XCTAssertEqual(success.observeFullEvaluationData, consent)
                XCTAssertEqual(missing.observeFullEvaluationData, consent)
                XCTAssertEqual(mismatch.observeFullEvaluationData, consent)
                XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, enabled ? 0 : 3)
                XCTAssertTrue(fixture.evaluations.logEvaluationCalls.allSatisfy { $0.assignment.observeFullEvaluationData == consent })
                XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.count, enabled ? 0 : 1)
                XCTAssertEqual(fixture.exposures.logExposureCalls.count, 1)
            }
        }
    }

    func testConsentAwareSPIRespectsOptOutForSuccessAndErrorReplay() throws {
        for consent in [false, true] {
            for enabled in [false, true] {
                for error in [nil, "FLAG_NOT_FOUND"] as [String?] {
                    // Given
                    let fixture = makeTelemetryFixture(enabled: enabled)
                    var assignment = try XCTUnwrap(fixture.repository.flagAssignment(for: "flag"))
                    assignment.observeFullEvaluationData = !consent

                    // When
                    for optOut in [AnyValue.bool(true), .string("true")] {
                        fixture.client.sendFlagEvaluationEvent(
                            key: "flag",
                            assignment: assignment,
                            context: telemetryContext(optOut),
                            telemetryTargetingKey: "user",
                            observeFullEvaluationData: consent,
                            errorCode: error
                        )
                    }

                    // Then
                    XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, enabled ? 1 : 2)
                    XCTAssertTrue(fixture.evaluations.logEvaluationCalls.allSatisfy { $0.assignment.observeFullEvaluationData == consent })
                    XCTAssertTrue(fixture.evaluations.logEvaluationCalls.allSatisfy { $0.error == error })
                    XCTAssertTrue(fixture.exposures.logExposureCalls.isEmpty)
                    XCTAssertTrue(fixture.rum.sendFlagEvaluationCalls.isEmpty)
                }
            }
        }
    }

    func testNullableTelemetryKeySPIEncodesOmissionEmptyAndUnicodeWithoutExposuresOrRUM() throws {
        let vectors: [(key: String?, protectedKey: String?)] = [
            (nil, nil),
            ("", ""),
            ("é", "sha256_4a99557e4033c3539de2eb65472017cad5f9557f7a0625a09f1c3f6e2ba69c4c"),
            ("\u{FFFD}", "sha256_83d544ccc223c057d2bf80d3f2a32982c32c3c0db8e2674820da5064783fb097")
        ]
        let scenarios: [(reason: String, error: String?)] = [
            ("TARGETING_MATCH", nil), ("DEFAULT", nil), ("ERROR", "FLAG_NOT_FOUND")
        ]
        for consent in [false, true] {
            for scenario in scenarios {
                // Given
                let scope = FeatureScopeMock()
                let aggregator = EvaluationAggregator(dateProvider: DateProviderMock(), featureScope: scope, flushInterval: 100)
                let fixture = makeTelemetryFixture(enabled: true)
                let client: FlagsClientInternal = FlagsClient(
                    repository: fixture.repository,
                    exposureLogger: fixture.exposures,
                    evaluationLogger: EvaluationLogger(aggregator: aggregator),
                    rumFlagEvaluationReporter: fixture.rum,
                    configuration: .init(enableEvaluationTelemetryOptOutParameter: true)
                )
                let context = FlagsEvaluationContext(targetingKey: "ASSIGNMENT_SUBJECT", attributes: ["private": .string("CONTEXT_CANARY")])
                var assignment = try XCTUnwrap(fixture.repository.flagAssignment(for: "flag"))
                assignment.reason = scenario.reason
                assignment.observeFullEvaluationData = !consent

                // When
                for vector in vectors {
                    for _ in 0..<2 {
                        client.sendFlagEvaluationEvent(
                            key: "flag",
                            assignment: assignment,
                            context: context,
                            telemetryTargetingKey: vector.key,
                            observeFullEvaluationData: consent,
                            errorCode: scenario.error
                        )
                    }
                }
                aggregator.sendEvaluations()

                // Then
                let events = scope.eventsWritten(ofType: FlagEvaluationEvent.self)
                XCTAssertEqual(events.count, vectors.count)
                XCTAssertEqual(events.reduce(0) { $0 + $1.evaluationCount }, 8)
                for vector in vectors {
                    let expectedKey = consent ? vector.key : vector.protectedKey
                    let event = try XCTUnwrap(events.first { $0.targetingKey == expectedKey })
                    XCTAssertEqual(event.evaluationCount, 2)
                    XCTAssertEqual(event.context?.evaluation, consent ? context.attributes : nil)
                    XCTAssertEqual(event.error?.message, scenario.error)
                    XCTAssertEqual(event.runtimeDefaultUsed, scenario.reason == "TARGETING_MATCH" ? nil : true)
                    let data = try JSONEncoder().encode(event)
                    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
                    XCTAssertEqual(json["targeting_key"] as? String, expectedKey)
                    if vector.key == nil {
                        XCTAssertNil(json["targeting_key"])
                    }
                    XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("ASSIGNMENT_SUBJECT"))
                }
                XCTAssertTrue(fixture.exposures.logExposureCalls.isEmpty)
                XCTAssertTrue(fixture.rum.sendFlagEvaluationCalls.isEmpty)
            }
        }
    }

    func testNullableTelemetryKeySPIKeepsSubjectOptOut() throws {
        for consent in [false, true] {
            for telemetryKey in [nil, "", "different-subject"] as [String?] {
                for error in [nil, "TYPE_MISMATCH"] as [String?] {
                    let fixture = makeTelemetryFixture(enabled: true)
                    let client: FlagsClientInternal = fixture.client
                    let assignment = try XCTUnwrap(fixture.repository.flagAssignment(for: "flag"))
                    let context = telemetryContext(.bool(true), subject: "original-subject")
                    client.sendFlagEvaluationEvent(
                        key: "flag",
                        assignment: assignment,
                        context: context,
                        telemetryTargetingKey: telemetryKey,
                        observeFullEvaluationData: consent,
                        errorCode: error
                    )
                    XCTAssertTrue(fixture.evaluations.logEvaluationCalls.isEmpty)
                }
            }
        }
    }

    func testCachedContextControlsTelemetryUntilTheFirstContextUpdate() {
        for enabled in [false, true] {
            let fixture = makeTelemetryFixture(enabled: enabled)
            fixture.repository.flagsData = telemetryFlagsData(context: telemetryContext(.bool(true)))
            XCTAssertTrue(fixture.client.getDetails(key: "flag", defaultValue: false).value)
            XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, enabled ? 0 : 1)
            XCTAssertEqual(fixture.exposures.logExposureCalls.count, 1)
            fixture.repository.setEvaluationContextStub = { _, _ in }
            fixture.client.setEvaluationContext(telemetryContext(.bool(false))) { _ in }
            XCTAssertTrue(fixture.client.getDetails(key: "flag", defaultValue: false).value)
            XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, enabled ? 1 : 2)
        }
    }

    private func telemetryContext(_ value: AnyValue?, subject: String = "user") -> FlagsEvaluationContext {
        var attributes: [String: AnyValue] = ["plan": .string("standard")]
        attributes["dd_evaluation_telemetry_opt_out"] = value
        return .init(targetingKey: subject, attributes: attributes)
    }

    private func telemetryFlagsData(context: FlagsEvaluationContext) -> FlagsData {
        .init(
            flags: ["flag": .init(allocationKey: "allocation", variationKey: "variant", variation: .boolean(true), reason: "TARGETING_MATCH", doLog: true)],
            context: context,
            date: .mockAny()
        )
    }

    private func makeTelemetryFixture(enabled: Bool) -> (
        client: FlagsClient,
        repository: FlagsRepositoryMock,
        exposures: ExposureLoggerMock,
        evaluations: EvaluationLoggerMock,
        rum: RUMFlagEvaluationReporterMock
    ) {
        let repository = FlagsRepositoryMock(flagsData: telemetryFlagsData(context: telemetryContext(nil)))
        repository.setEvaluationContextStub = { [weak repository] context, completion in
            repository?.flagsData?.context = context
            completion(.success(()))
        }
        let exposures = ExposureLoggerMock()
        let evaluations = EvaluationLoggerMock()
        let rum = RUMFlagEvaluationReporterMock()
        return (
            FlagsClient(
                repository: repository,
                exposureLogger: exposures,
                evaluationLogger: evaluations,
                rumFlagEvaluationReporter: rum,
                configuration: .init(enableEvaluationTelemetryOptOutParameter: enabled)
            ),
            repository, exposures, evaluations, rum
        )
    }

    func testConfigurationForwardsExperimentationMode() {
        let core = FeatureRegistrationCoreMock()
        Flags.enable(in: core)
        XCTAssertEqual(FlagsClient.Configuration().experimentationOptOutMode, .disabled)
        let invalid = FlagsEvaluationContext(targetingKey: "subject", attributes: ["dd_experimentation_opt_out_at": .bool(true)])
        for mode in [FlagsClient.ExperimentationOptOutMode.immediate, .futureExperimentsOnly] {
            let client = FlagsClient.create(configuration: .init(experimentationOptOutMode: mode), name: "\(mode)", in: core)
            let completed = expectation(description: "invalid context \(mode)")
            client.setEvaluationContext(invalid) { result in
                defer { completed.fulfill() }
                guard case .failure(.invalidContext) = result else {
                    return XCTFail("Configuration must forward the mode")
                }
            }
            wait(for: [completed], timeout: 1)
            XCTAssertEqual(client.getDetails(key: "flag", defaultValue: false).error, .invalidContext)
        }
    }

    func testExistingNamedClientPreservesConfiguration() {
        let printFunction = PrintFunctionSpy()
        consolePrint = printFunction.print
        defer { consolePrint = { message, _ in print(message) } }
        let core = FeatureRegistrationCoreMock()
        Flags.enable(in: core)
        let original = FlagsClient.create(name: "existing", in: core)
        let duplicate = FlagsClient.create(configuration: .init(experimentationOptOutMode: .immediate), name: "existing", in: core)
        XCTAssertIdentical(original, duplicate)
        XCTAssertTrue(printFunction.printedMessages.contains { $0.contains("mode `.immediate`") && $0.contains("mode `.disabled`") })
    }

    func testCreate() {
        // Given
        let printFunction = PrintFunctionSpy()
        consolePrint = printFunction.print
        defer { consolePrint = { message, _ in print(message) } }

        let core = FeatureRegistrationCoreMock()
        Flags.enable(in: core)

        // When
        let defaultClient = FlagsClient.create(in: core)
        let otherDefaultClient = FlagsClient.create(in: core)
        let namedClient = FlagsClient.create(name: "test", in: core)
        let otherNamedClient = FlagsClient.create(name: "test", in: core)

        // Then
        XCTAssertTrue(defaultClient is FlagsClient)
        XCTAssertIdentical(defaultClient, otherDefaultClient)
        XCTAssertTrue(namedClient is FlagsClient)
        XCTAssertIdentical(namedClient, otherNamedClient)
        XCTAssertEqual(
            printFunction.printedMessages,
            [
                "🔥 Datadog SDK usage error: Attempted to create a `FlagsClient` named 'default', but one already exists. The existing client will be used, and new configuration will be ignored.",
                "🔥 Datadog SDK usage error: Attempted to create a `FlagsClient` named 'test', but one already exists. The existing client will be used, and new configuration will be ignored."
            ]
        )
    }

    func testCreateWhenFlagsNotEnabled() {
        // Given
        let printFunction = PrintFunctionSpy()
        consolePrint = printFunction.print
        defer { consolePrint = { message, _ in print(message) } }

        let core = FeatureRegistrationCoreMock()

        // When
        let client = FlagsClient.create(in: core)

        // Then
        XCTAssertTrue(client is FallbackFlagsClient)
        XCTAssertEqual(
            printFunction.printedMessage,
            "🔥 Datadog SDK usage error: Failed to create `FlagsClient` named 'default': Flags feature must be enabled first. Call `Flags.enable()` before creating clients. Operating in no-op mode."
        )
    }

    func testSharedInstance() {
        // Given
        let core = FeatureRegistrationCoreMock()
        Flags.enable(in: core)

        // When
        let createdClient = FlagsClient.create(in: core)
        let client = FlagsClient.shared(in: core)
        let createdNamedClient = FlagsClient.create(name: "test", in: core)
        let namedClient = FlagsClient.shared(named: "test", in: core)

        // Then
        XCTAssertIdentical(client, createdClient)
        XCTAssertIdentical(namedClient, createdNamedClient)
    }

    func testNotFoundSharedInstance() {
        // Given
        let printFunction = PrintFunctionSpy()
        consolePrint = printFunction.print
        defer { consolePrint = { message, _ in print(message) } }

        let core = FeatureRegistrationCoreMock()
        Flags.enable(in: core)

        // When
        let notFoundClient = FlagsClient.shared(named: "foo", in: core)

        // Then
        XCTAssertTrue(notFoundClient is FallbackFlagsClient)
        XCTAssertEqual(
            printFunction.printedMessage,
            "🔥 Datadog SDK usage error: Attempted to use a `FlagsClient` named 'foo', but no such client exists. Create the client with `FlagsClient.create(name:in:)` before using it. Operating in no-op mode."
        )
    }

    func testSharedInstanceWhenFlagsNotEnabled() {
        // Given
        let printFunction = PrintFunctionSpy()
        consolePrint = printFunction.print
        defer { consolePrint = { message, _ in print(message) } }

        let core = FeatureRegistrationCoreMock()

        // When
        let client = FlagsClient.shared(in: core)

        // Then
        XCTAssertTrue(client is FallbackFlagsClient)
        XCTAssertEqual(
            printFunction.printedMessage,
            "🔥 Datadog SDK usage error: Attempted to use a `FlagsClient` named 'default', but no such client exists. Create the client with `FlagsClient.create(name:in:)` before using it. Operating in no-op mode."
        )
    }

    func testSetEvaluationContext() {
        // Given
        var capturedContext: FlagsEvaluationContext?
        let client = FlagsClient(
            repository: FlagsRepositoryMock { context, completion in
                capturedContext = context
                completion(.success(()))
            },
            exposureLogger: ExposureLoggerMock(),
            evaluationLogger: EvaluationLoggerMock(),
            rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
        )

        let context = FlagsEvaluationContext(targetingKey: "test")
        let completed = expectation(description: "completed")

        // When
        var capturedResult: Result<Void, FlagsError>?
        client.setEvaluationContext(context) { result in
            capturedResult = result
            completed.fulfill()
        }

        // Then
        waitForExpectations(timeout: 0)
        XCTAssertNotNil(capturedResult)
        XCTAssertNoThrow(try capturedResult?.get())
        XCTAssertEqual(capturedContext?.targetingKey, "test")
    }

    func testFlagEvaluation() {
        // Given
        let exposureLogger = ExposureLoggerMock()
        let evaluationLogger = EvaluationLoggerMock()
        let rumFlagEvaluationReporter = RUMFlagEvaluationReporterMock()
        let client = FlagsClient(
            repository: FlagsRepositoryMock(
                flagsData: .init(
                    flags: [
                        "string-flag": .init(
                            allocationKey: "allocation-123",
                            variationKey: "variation-123",
                            variation: .string("red"),
                            reason: "TARGETING_MATCH",
                            doLog: true
                        ),
                        "boolean-flag": .init(
                            allocationKey: "allocation-124",
                            variationKey: "variation-124",
                            variation: .boolean(true),
                            reason: "TARGETING_MATCH",
                            doLog: true
                        ),
                        "integer-flag": .init(
                            allocationKey: "allocation-125",
                            variationKey: "variation-125",
                            variation: .integer(42),
                            reason: "TARGETING_MATCH",
                            doLog: true
                        ),
                        "numeric-flag": .init(
                            allocationKey: "allocation-126",
                            variationKey: "variation-126",
                            variation: .double(3.14),
                            reason: "TARGETING_MATCH",
                            doLog: true
                        ),
                        "json-flag": .init(
                            allocationKey: "allocation-127",
                            variationKey: "variation-127",
                            variation: .object(
                                .dictionary(["key": .string("value"), "prop": .int(123)])
                            ),
                            reason: "TARGETING_MATCH",
                            doLog: true
                        ),
                    ],
                    context: .mockAny(),
                    date: .mockAny()
                )
            ),
            exposureLogger: exposureLogger,
            evaluationLogger: evaluationLogger,
            rumFlagEvaluationReporter: rumFlagEvaluationReporter
        )

        // When
        let boolValue = client.getBooleanValue(key: "boolean-flag", defaultValue: false)
        let stringValue = client.getStringValue(key: "string-flag", defaultValue: "default")
        let integerValue = client.getIntegerValue(key: "integer-flag", defaultValue: 0)
        let doubleValue = client.getDoubleValue(key: "numeric-flag", defaultValue: 0.0)
        let objectValue = client.getObjectValue(key: "json-flag", defaultValue: .null)

        let boolDetails = client.getBooleanDetails(key: "boolean-flag", defaultValue: false)
        let flagNotFoundDetails = client.getBooleanDetails(key: "missing-flag", defaultValue: false)
        let typeMismatchDetails = client.getBooleanDetails(key: "string-flag", defaultValue: false)

        // Then
        XCTAssertTrue(boolValue)
        XCTAssertEqual(stringValue, "red")
        XCTAssertEqual(integerValue, 42)
        XCTAssertEqual(doubleValue, 3.14, accuracy: 0.001)
        XCTAssertEqual(
            objectValue,
            .dictionary(
                [
                    "key": .string("value"),
                    "prop": .int(123)
                ]
            )
        )
        XCTAssertEqual(
            boolDetails,
            FlagDetails(
                key: "boolean-flag",
                value: true,
                variant: "variation-124",
                reason: "TARGETING_MATCH",
                allocationKey: "allocation-124"
            )
        )
        XCTAssertEqual(
            flagNotFoundDetails,
            .init(
                key: "missing-flag",
                value: false,
                reason: "ERROR",
                error: .flagNotFound
            )
        )
        XCTAssertEqual(
            typeMismatchDetails,
            .init(
                key: "string-flag",
                value: false,
                reason: "ERROR",
                error: .typeMismatch
            )
        )

        // Test exposure logging and RUM reporting (only successful evaluations)
        XCTAssertEqual(exposureLogger.logExposureCalls.count, 6)
        XCTAssertEqual(rumFlagEvaluationReporter.sendFlagEvaluationCalls.count, 6)

        // Test evaluation logging (all evaluations including errors)
        XCTAssertEqual(evaluationLogger.logEvaluationCalls.count, 8)
        for i in 0..<6 {
            XCTAssertNil(evaluationLogger.logEvaluationCalls[i].error, "Call \(i) should have no error")
        }
        XCTAssertNotNil(evaluationLogger.logEvaluationCalls[6].error, "flagNotFound should have error")
        XCTAssertNotNil(evaluationLogger.logEvaluationCalls[7].error, "typeMismatch should have error")
    }

    func testNumericEvaluationConvertsWithoutLoss() {
        // Given - whole and fractional numeric variations
        let exposureLogger = ExposureLoggerMock()
        let evaluationLogger = EvaluationLoggerMock()
        let client = FlagsClient(
            repository: FlagsRepositoryMock(
                flagsData: .init(
                    flags: [
                        "integer-flag": .init(
                            allocationKey: "allocation-128",
                            variationKey: "5",
                            variation: .integer(5),
                            reason: "TARGETING_MATCH",
                            doLog: true
                        ),
                        "whole-double-flag": .init(
                            allocationKey: "allocation-129",
                            variationKey: "7.0",
                            variation: .double(7),
                            reason: "TARGETING_MATCH",
                            doLog: true
                        ),
                        "fractional-double-flag": .init(
                            allocationKey: "allocation-130",
                            variationKey: "1.2",
                            variation: .double(1.2),
                            reason: "TARGETING_MATCH",
                            doLog: true
                        ),
                    ],
                    context: .mockAny(),
                    date: .mockAny()
                )
            ),
            exposureLogger: exposureLogger,
            evaluationLogger: evaluationLogger,
            rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
        )

        // When
        let integerAsDouble = client.getDoubleDetails(key: "integer-flag", defaultValue: 3.14)
        let integerAsInteger = client.getIntegerDetails(key: "integer-flag", defaultValue: 0)
        let wholeDoubleAsInteger = client.getIntegerDetails(key: "whole-double-flag", defaultValue: 0)
        let fractionalAsDouble = client.getDoubleDetails(key: "fractional-double-flag", defaultValue: 3.14)
        let exposuresBeforeMismatch = exposureLogger.logExposureCalls.map(\.flagKey)
        let fractionalAsInteger = client.getIntegerDetails(key: "fractional-double-flag", defaultValue: 0)

        // Then
        XCTAssertEqual(
            integerAsDouble,
            FlagDetails(
                key: "integer-flag",
                value: 5.0,
                variant: "5",
                reason: "TARGETING_MATCH",
                allocationKey: "allocation-128"
            )
        )
        XCTAssertEqual(integerAsInteger.value, 5)
        XCTAssertNil(integerAsInteger.error)
        XCTAssertEqual(
            wholeDoubleAsInteger,
            FlagDetails(
                key: "whole-double-flag",
                value: 7,
                variant: "7.0",
                reason: "TARGETING_MATCH",
                allocationKey: "allocation-129"
            )
        )
        XCTAssertEqual(fractionalAsDouble.value, 1.2)
        XCTAssertNil(fractionalAsDouble.error)
        XCTAssertEqual(fractionalAsInteger, FlagDetails(key: "fractional-double-flag", value: 0, reason: "ERROR", error: .typeMismatch))
        let expectedExposures = ["integer-flag", "integer-flag", "whole-double-flag", "fractional-double-flag"]
        XCTAssertEqual(exposuresBeforeMismatch, expectedExposures)
        XCTAssertEqual(exposureLogger.logExposureCalls.map(\.flagKey), expectedExposures)
        XCTAssertEqual(evaluationLogger.logEvaluationCalls.map(\.error), [nil, nil, nil, nil, "TYPE_MISMATCH"])
    }

    func testFlagEvaluationTracking() {
        // Given
        let exposureLogger = ExposureLoggerMock()
        let evaluationLogger = EvaluationLoggerMock()
        let rumFlagEvaluationReporter = RUMFlagEvaluationReporterMock()
        let client = FlagsClient(
            repository: FlagsRepositoryMock(
                flagsData: .init(
                    flags: [
                        "string-flag": .init(
                            allocationKey: "allocation-123",
                            variationKey: "variation-123",
                            variation: .string("red"),
                            reason: "TARGETING_MATCH",
                            doLog: true
                        ),
                    ],
                    context: .mockAny(),
                    date: .mockAny()
                )
            ),
            exposureLogger: exposureLogger,
            evaluationLogger: evaluationLogger,
            rumFlagEvaluationReporter: rumFlagEvaluationReporter
        )

        // When
        _ = client.getDetails(key: "string-flag", defaultValue: "default")

        // Then
        XCTAssertEqual(exposureLogger.logExposureCalls.count, 1)
        XCTAssertEqual(evaluationLogger.logEvaluationCalls.count, 1)
        XCTAssertEqual(rumFlagEvaluationReporter.sendFlagEvaluationCalls.count, 1)
    }

    func testExposureTrackingDisabled() throws {
        // Given
        let initialState = FlagsData(
            flags: ["test": .mockAnyString()],
            context: .mockAny(),
            date: .mockAny()
        )
        let data = try JSONEncoder().encode(initialState)
        let messageReceiver = FeatureMessageReceiverMock()
        let core = SingleFeatureCoreMock<FlagsFeature>(
            dataStore: DataStoreMock(
                storage: [
                    FlagsClient.defaultName: .value(data, dataStoreDefaultKeyVersion)
                ]
            ),
            messageReceiver: messageReceiver
        )

        // When
        Flags.enable(with: .init(trackExposures: false), in: core)
        let client = FlagsClient.create(in: core)

        _ = client.getStringValue(key: "test", defaultValue: "default")

        // Then
        XCTAssertEqual(core.events(ofType: ExposureEvent.self).count, 0, "No exposure events should be written")
        XCTAssertEqual(messageReceiver.messages.filter(\.isRUMMessage).count, 1, "RUM integration should still work")
    }

    func testRUMIntegrationDisabled() throws {
        // Given
        let initialState = FlagsData(
            flags: ["test": .mockAnyString()],
            context: .mockAny(),
            date: .mockAny()
        )
        let data = try JSONEncoder().encode(initialState)
        let messageReceiver = FeatureMessageReceiverMock()
        let core = SingleFeatureCoreMock<FlagsFeature>(
            dataStore: DataStoreMock(
                storage: [
                    FlagsClient.defaultName: .value(data, dataStoreDefaultKeyVersion)
                ]
            ),
            messageReceiver: messageReceiver
        )

        // When
        Flags.enable(with: .init(rumIntegrationEnabled: false), in: core)
        let client = FlagsClient.create(in: core)

        _ = client.getStringValue(key: "test", defaultValue: "default")

        // Then
        XCTAssertEqual(core.events(ofType: ExposureEvent.self).count, 1, "Exposure should still be logged")
        XCTAssertEqual(messageReceiver.messages.filter(\.isRUMMessage).count, 0, "No RUM messages should be sent")
    }

    func testClientsCreatedAfterEnableUseTheConfiguredFlagSelectionForTheirCache() throws {
        // Given
        func encodedCache(selectedTags tags: [String]) throws -> Data {
            try JSONEncoder().encode(
                FlagsData(
                    flags: ["test": .mockAnyString()],
                    context: .mockAny(),
                    date: .mockAny(),
                    flagSelection: CanonicalFlagSelection(tags: tags, keyPatterns: [])
                )
            )
        }
        let core = SingleFeatureCoreMock<FlagsFeature>(
            dataStore: DataStoreMock(
                storage: [
                    "other-selection": .value(try encodedCache(selectedTags: ["web"]), 3),
                    "same-selection": .value(try encodedCache(selectedTags: ["mobile"]), 3),
                ]
            )
        )

        // When
        Flags.enable(with: .init(flagSelection: .init(tags: ["mobile"])), in: core)
        let otherSelectionClient = FlagsClient.create(name: "other-selection", in: core)
        let sameSelectionClient = FlagsClient.create(name: "same-selection", in: core)

        // Then
        // A cache written under another selection is not loaded, so that client has no flags data yet.
        XCTAssertEqual(otherSelectionClient.getDetails(key: "test", defaultValue: "default").error, .providerNotReady)
        XCTAssertNil(sameSelectionClient.getDetails(key: "test", defaultValue: "default").error)
    }

    func testSnapshot() {
        // Given
        let exposureLogger = ExposureLoggerMock()
        let evaluationLogger = EvaluationLoggerMock()
        let rumFlagEvaluationReporter = RUMFlagEvaluationReporterMock()
        let client: FlagsClientProtocol = FlagsClient(
            repository: FlagsRepositoryMock(
                flagsData: .init(
                    flags: [
                        "string-flag": .init(
                            allocationKey: "allocation-123",
                            variationKey: "variation-123",
                            variation: .string("red"),
                            reason: "TARGETING_MATCH",
                            doLog: true
                        ),
                        "boolean-flag": .init(
                            allocationKey: "allocation-124",
                            variationKey: "variation-124",
                            variation: .boolean(true),
                            reason: "TARGETING_MATCH",
                            doLog: true
                        ),
                        "integer-flag": .init(
                            allocationKey: "allocation-125",
                            variationKey: "variation-125",
                            variation: .integer(42),
                            reason: "TARGETING_MATCH",
                            doLog: true
                        ),
                        "numeric-flag": .init(
                            allocationKey: "allocation-126",
                            variationKey: "variation-126",
                            variation: .double(3.14),
                            reason: "TARGETING_MATCH",
                            doLog: true
                        ),
                        "json-flag": .init(
                            allocationKey: "allocation-127",
                            variationKey: "variation-127",
                            variation: .object(
                                .dictionary(["key": .string("value"), "prop": .int(123)])
                            ),
                            reason: "TARGETING_MATCH",
                            doLog: true
                        ),
                    ],
                    context: .mockAny(),
                    date: .mockAny()
                )
            ),
            exposureLogger: exposureLogger,
            evaluationLogger: evaluationLogger,
            rumFlagEvaluationReporter: rumFlagEvaluationReporter
        )

        // When
        guard let snapshot = client.snapshot() else {
            XCTFail("Failed to get snapshot")
            return
        }

        // Then
        XCTAssertEqual(
            snapshot,
            FlagsSnapshot(
                assignments: [
                    "string-flag": FlagSnapshot(
                        value: .string("red"),
                        variant: "variation-123",
                        reason: "TARGETING_MATCH"
                    ),
                    "boolean-flag": FlagSnapshot(
                        value: .bool(true),
                        variant: "variation-124",
                        reason: "TARGETING_MATCH"
                    ),
                    "integer-flag": FlagSnapshot(
                        value: .int(42),
                        variant: "variation-125",
                        reason: "TARGETING_MATCH"
                    ),
                    "numeric-flag": FlagSnapshot(
                        value: .double(3.14),
                        variant: "variation-126",
                        reason: "TARGETING_MATCH"
                    ),
                    "json-flag": FlagSnapshot(
                        value: .dictionary(["key": .string("value"), "prop": .int(123)]),
                        variant: "variation-127",
                        reason: "TARGETING_MATCH"
                    ),
                ]
            )
        )
        XCTAssertEqual(exposureLogger.logExposureCalls.count, 0)
        XCTAssertEqual(evaluationLogger.logEvaluationCalls.count, 0)
        XCTAssertEqual(rumFlagEvaluationReporter.sendFlagEvaluationCalls.count, 0)
    }

    func testSnapshotOmitsUnrepresentableNumbersBeforeAndAfterCacheRestore() throws {
        let cases: [(String, AnyValue?)] = [
            ("100000000000000000001", nil), ("1e400", nil), ("1e-400", nil),
            ("0", .int(0)), ("5.0", .int(5)), ("1.00000000000000001", .double(1)),
            ("1.20000000000000001", .double(1.2))
        ]
        for (literal, expected) in cases {
            let json = #"{"allocationKey":"a","variationKey":"v","variationType":"number","variationValue":\#(literal),"reason":"STATIC","doLog":true}"#
            let assignment = try FlagsNumericJSON.decode(FlagAssignment.self, from: Data(json.utf8))
            let sibling = FlagAssignment(allocationKey: "a", variationKey: "v", variation: .boolean(true), reason: "STATIC", doLog: false)
            let initial = FlagsData(flags: ["flag": assignment, "sibling": sibling], context: .mockAny(), date: .mockAny())
            let restored = try FlagsNumericJSON.decode(FlagsData.self, from: JSONEncoder().encode(initial), cached: true)
            for state in [initial, restored] {
                let exposureLogger = ExposureLoggerMock()
                let evaluationLogger = EvaluationLoggerMock()
                let rumReporter = RUMFlagEvaluationReporterMock()
                let client = FlagsClient(
                    repository: FlagsRepositoryMock(flagsData: state),
                    exposureLogger: exposureLogger,
                    evaluationLogger: evaluationLogger,
                    rumFlagEvaluationReporter: rumReporter
                )
                let snapshot = try XCTUnwrap(client.snapshot())
                XCTAssertEqual(snapshot.assignments["flag"]?.value, expected, literal)
                XCTAssertEqual(client.getFlagAssignments()?["flag"] != nil, expected != nil, literal)
                let withConsent = try XCTUnwrap(client.getFlagAssignmentsWithConsent())
                XCTAssertEqual(withConsent.assignments["flag"] != nil, expected != nil, literal)
                XCTAssertNotNil(withConsent.assignments["sibling"], literal)
                XCTAssertEqual(snapshot.assignments["sibling"]?.value, .bool(true), literal)
                XCTAssertNoThrow(try JSONEncoder().encode(snapshot), literal)
                XCTAssertTrue(exposureLogger.logExposureCalls.isEmpty)
                XCTAssertTrue(evaluationLogger.logEvaluationCalls.isEmpty)
                XCTAssertTrue(rumReporter.sendFlagEvaluationCalls.isEmpty)
                if expected == nil {
                    XCTAssertEqual(client.getDoubleDetails(key: "flag", defaultValue: 123).error, .typeMismatch, literal)
                }
            }
        }
    }

    func testPlaintextLookupMatchesFlagKeysByteForByte() throws {
        let nfc = "caf\u{00E9}"
        let nfd = "cafe\u{0301}"
        XCTAssertEqual(nfc, nfd, "Swift String equality treats the two spellings as equal")
        let scope = FeatureScopeMock(context: .mockWith(source: "ios"))
        let date = DateProviderMock()
        let assignment = FlagAssignment(allocationKey: "a", variationKey: "v", variation: .boolean(true), reason: "STATIC", doLog: true)
        let repository = FlagsRepository(
            clientName: UUID().uuidString,
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, complete in
                complete(.success(FlagAssignmentsResponse(flags: [nfc: assignment])))
            },
            dateProvider: date,
            featureScope: scope,
            flagSelection: nil,
            initializationTimeout: nil
        )
        let aggregator = EvaluationAggregator(dateProvider: date, featureScope: scope, flushInterval: 100)
        let client = FlagsClient(
            repository: repository,
            exposureLogger: ExposureLogger(dateProvider: date, featureScope: scope),
            evaluationLogger: EvaluationLogger(aggregator: aggregator),
            rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
        )
        let loaded = expectation(description: "plaintext configuration loaded")
        client.setEvaluationContext(.init(targetingKey: "subject")) { _ in loaded.fulfill() }
        wait(for: [loaded], timeout: 2)

        let composed = client.getDetails(key: nfc, defaultValue: false)
        XCTAssertTrue(composed.value)
        XCTAssertNil(composed.error)
        let decomposed = client.getDetails(key: nfd, defaultValue: false)
        XCTAssertFalse(decomposed.value)
        XCTAssertEqual(decomposed.error, .flagNotFound)
        XCTAssertNil(repository.flagAssignment(for: nfd))
        XCTAssertNotNil(repository.flagAssignment(for: nfc))

        repository.flush()
        aggregator.sendEvaluations()
        let exposures = try scope.eventsWritten(ofType: ExposureEvent.self)
        XCTAssertEqual(exposures.count, 1)
        XCTAssertEqual(exposures.first.map { Array($0.flag.key.utf8) }, Array(nfc.utf8))
    }

    func testPlaintextLookupKeepsBothServedSpellingsOfAFlagKey() throws {
        let nfc = "caf\u{00E9}"
        let nfd = "cafe\u{0301}"
        let assignment = { (value: String) in
            #"{"allocationKey":"a","variationKey":"v","variationType":"number","variationValue":\#(value),"reason":"STATIC","doLog":true}"#
        }
        // The decomposed key uses a `\u` escape, and the composed key uses raw UTF-8 bytes.
        let body = #"{"data":{"attributes":{"flags":{"caf\#u{00E9}":\#(assignment("1")),"cafe\u0301":\#(assignment("2.5"))}}}}"#
        let scope = FeatureScopeMock(context: .mockWith(source: "ios"))
        let fetcher = FlagAssignmentsFetcher(
            customEndpoint: nil,
            customHeaders: nil,
            flagSelection: nil,
            featureScope: scope,
            fetch: { _, complete in complete(.success((Data(body.utf8), .mockAny()))) }
        )
        let fetched = expectation(description: "response fetched")
        var result: Result<FlagAssignmentsResponse, FlagsError>?
        fetcher.flagAssignments(for: .init(targetingKey: "subject")) { value in
            result = value
            fetched.fulfill()
        }
        wait(for: [fetched], timeout: 2)
        let response = try XCTUnwrap(result).get()
        XCTAssertEqual(response.flags.count + response.keySpellings.count, 2)

        let date = DateProviderMock()
        let repository = FlagsRepository(
            clientName: UUID().uuidString,
            flagAssignmentsFetcher: FlagAssignmentsFetcherMock { _, complete in complete(.success(response)) },
            dateProvider: date,
            featureScope: scope,
            flagSelection: nil,
            initializationTimeout: nil
        )
        let client = FlagsClient(
            repository: repository,
            exposureLogger: ExposureLoggerMock(),
            evaluationLogger: EvaluationLoggerMock(),
            rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
        )
        let loaded = expectation(description: "plaintext configuration loaded")
        client.setEvaluationContext(.init(targetingKey: "subject")) { _ in loaded.fulfill() }
        wait(for: [loaded], timeout: 2)
        XCTAssertEqual(client.getIntegerValue(key: nfc, defaultValue: 0), 1)
        XCTAssertEqual(client.getDoubleValue(key: nfd, defaultValue: 0), 2.5)
        XCTAssertEqual(client.getIntegerDetails(key: nfd, defaultValue: 0).error, .typeMismatch)

        let flagsData = FlagsData(flags: response.flags, context: .mockAny(), date: .mockAny(), keySpellings: response.keySpellings)
        let store = FeatureScopeMock()
        store.flagsDataStore.setFlagsData(flagsData, forClientNamed: "spellings")
        let restored = expectation(description: "cache restored")
        store.flagsDataStore.flagsData(forClientNamed: "spellings") { data in
            XCTAssertEqual(data, flagsData)
            let cached = data.map { FlagsRepository.CachedFlagsData(data: $0) }
            // The decoder can keep either spelling in `flags`, so select the expected assignment by UTF-8 bytes.
            let expected = { (key: String) in
                response.flags.first { $0.key.utf8.elementsEqual(key.utf8) }?.value
                    ?? response.keySpellings.first { $0.key.utf8.elementsEqual(key.utf8) }?.assignment
            }
            XCTAssertEqual(cached?.cachedAssignment(for: nfc, supportsObfuscation: false), .resolved(expected(nfc)))
            XCTAssertEqual(cached?.cachedAssignment(for: nfd, supportsObfuscation: false), .resolved(expected(nfd)))
            XCTAssertNotNil(expected(nfc))
            XCTAssertNotEqual(expected(nfc), expected(nfd))
            restored.fulfill()
        }
        wait(for: [restored], timeout: 2)
    }

    func testKeySpellingsRebuildTheAssignmentThatDecodingKept() throws {
        let nfc = "caf\u{00E9}"
        let nfd = "cafe\u{0301}"
        let assignment = { (value: String) in
            #"{"allocationKey":"a","variationKey":"v","variationType":"number","variationValue":\#(value),"reason":"STATIC","doLog":true}"#
        }
        let body = #"{"data":{"attributes":{"flags":{"caf\#u{00E9}":\#(assignment("1")),"cafe\u0301":\#(assignment("2.5"))}}}}"#
        let composed = try FlagsNumericJSON.decode(FlagAssignment.self, from: Data(assignment("1").utf8))
        let decomposed = try FlagsNumericJSON.decode(FlagAssignment.self, from: Data(assignment("2.5").utf8))
        // Some decoders keep the composed key with the decomposed key's value.
        let merged = FlagAssignmentsResponse(flags: [nfc: decomposed])
        let response = try merged.addingKeySpellings(from: Data(body.utf8))
        let assignments = response.flags.map { ($0.key, $0.value) } + response.keySpellings.map { ($0.key, $0.assignment) }
        XCTAssertEqual(assignments.count, 2)
        XCTAssertEqual(assignments.first { $0.0.utf8.elementsEqual(nfc.utf8) }?.1, composed)
        XCTAssertEqual(assignments.first { $0.0.utf8.elementsEqual(nfd.utf8) }?.1, decomposed)
    }

    func testSnapshotWhenNoCachedAssignments() {
        // Given
        let client: FlagsClientProtocol = FlagsClient(
            repository: FlagsRepositoryMock(),
            exposureLogger: ExposureLoggerMock(),
            evaluationLogger: EvaluationLoggerMock(),
            rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
        )

        // When
        let snapshot = client.snapshot()

        // Then
        XCTAssertNil(snapshot)
    }

    // MARK: - Internal methods consumed by the React Native SDK

    func testGetFlagAssignments() {
        // Given
        let exposureLogger = ExposureLoggerMock()
        let rumFlagEvaluationReporter = RUMFlagEvaluationReporterMock()
        let client = FlagsClient(
            repository: FlagsRepositoryMock(
                flagsData: .init(
                    flags: [
                        "string-flag": .init(
                            allocationKey: "allocation-123",
                            variationKey: "variation-123",
                            variation: .string("red"),
                            reason: "TARGETING_MATCH",
                            doLog: true
                        ),
                        "boolean-flag": .init(
                            allocationKey: "allocation-124",
                            variationKey: "variation-124",
                            variation: .boolean(true),
                            reason: "TARGETING_MATCH",
                            doLog: true
                        ),
                        "integer-flag": .init(
                            allocationKey: "allocation-125",
                            variationKey: "variation-125",
                            variation: .integer(42),
                            reason: "TARGETING_MATCH",
                            doLog: true
                        ),
                        "numeric-flag": .init(
                            allocationKey: "allocation-126",
                            variationKey: "variation-126",
                            variation: .double(3.14),
                            reason: "TARGETING_MATCH",
                            doLog: true
                        ),
                        "json-flag": .init(
                            allocationKey: "allocation-127",
                            variationKey: "variation-127",
                            variation: .object(
                                .dictionary(["key": .string("value"), "prop": .int(123)])
                            ),
                            reason: "TARGETING_MATCH",
                            doLog: true
                        ),
                    ],
                    context: .mockAny(),
                    date: .mockAny()
                )
            ),
            exposureLogger: exposureLogger,
            evaluationLogger: EvaluationLoggerMock(),
            rumFlagEvaluationReporter: rumFlagEvaluationReporter
        )

        // When
        guard let flagAssignments = client.getFlagAssignments() else {
            XCTFail("Failed to get flag assignments")
            return
        }

        // Then
        XCTAssertEqual(flagAssignments.count, 5)

        // Test boolean flag
        XCTAssertEqual(flagAssignments["boolean-flag"]?.variation, .boolean(true))
        XCTAssertEqual(flagAssignments["boolean-flag"]?.allocationKey, "allocation-124")
        XCTAssertEqual(flagAssignments["boolean-flag"]?.variationKey, "variation-124")
        XCTAssertEqual(flagAssignments["boolean-flag"]?.reason, "TARGETING_MATCH")
        XCTAssertEqual(flagAssignments["boolean-flag"]?.doLog, true)

        // Test string flag
        XCTAssertEqual(flagAssignments["string-flag"]?.variation, .string("red"))
        XCTAssertEqual(flagAssignments["string-flag"]?.allocationKey, "allocation-123")
        XCTAssertEqual(flagAssignments["string-flag"]?.variationKey, "variation-123")
        XCTAssertEqual(flagAssignments["string-flag"]?.reason, "TARGETING_MATCH")
        XCTAssertEqual(flagAssignments["string-flag"]?.doLog, true)

        // Test integer flag
        XCTAssertEqual(flagAssignments["integer-flag"]?.variation, .integer(42))
        XCTAssertEqual(flagAssignments["integer-flag"]?.allocationKey, "allocation-125")
        XCTAssertEqual(flagAssignments["integer-flag"]?.variationKey, "variation-125")
        XCTAssertEqual(flagAssignments["integer-flag"]?.reason, "TARGETING_MATCH")
        XCTAssertEqual(flagAssignments["integer-flag"]?.doLog, true)

        // Test double flag
        XCTAssertEqual(flagAssignments["numeric-flag"]?.variation, .double(3.14))
        XCTAssertEqual(flagAssignments["numeric-flag"]?.allocationKey, "allocation-126")
        XCTAssertEqual(flagAssignments["numeric-flag"]?.variationKey, "variation-126")
        XCTAssertEqual(flagAssignments["numeric-flag"]?.reason, "TARGETING_MATCH")
        XCTAssertEqual(flagAssignments["numeric-flag"]?.doLog, true)

        // Test object flag
        XCTAssertEqual(
            flagAssignments["json-flag"]?.variation,
            .object(.dictionary(["key": .string("value"), "prop": .int(123)]))
        )
        XCTAssertEqual(flagAssignments["json-flag"]?.allocationKey, "allocation-127")
        XCTAssertEqual(flagAssignments["json-flag"]?.variationKey, "variation-127")
        XCTAssertEqual(flagAssignments["json-flag"]?.reason, "TARGETING_MATCH")
        XCTAssertEqual(flagAssignments["json-flag"]?.doLog, true)

        // Test that missing flag is not present
        XCTAssertNil(flagAssignments["missing-flag"])

        // Test full assignment equality for one flag
        XCTAssertEqual(
            flagAssignments["boolean-flag"],
            FlagAssignment(
                allocationKey: "allocation-124",
                variationKey: "variation-124",
                variation: .boolean(true),
                reason: "TARGETING_MATCH",
                doLog: true
            )
        )
        XCTAssertNil(flagAssignments["missing-flag"])
    }

    func testGetDetails_errorPathsHaveEmptyAllocationKey() {
        // Given — a client with no context (providerNotReady) and one string flag (for typeMismatch)
        let providerNotReadyClient = FlagsClient(
            repository: FlagsRepositoryMock(),
            exposureLogger: ExposureLoggerMock(),
            evaluationLogger: EvaluationLoggerMock(),
            rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
        )

        let clientWithFlags = FlagsClient(
            repository: FlagsRepositoryMock(
                flagsData: .init(
                    flags: [
                        "string-flag": .init(
                            allocationKey: "allocation-123",
                            variationKey: "variation-123",
                            variation: .string("red"),
                            reason: "CACHED",
                            doLog: false
                        )
                    ],
                    context: .mockAny(),
                    date: .mockAny()
                )
            ),
            exposureLogger: ExposureLoggerMock(),
            evaluationLogger: EvaluationLoggerMock(),
            rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
        )

        // When
        let providerNotReadyDetails = providerNotReadyClient.getDetails(key: "any-flag", defaultValue: false)
        let flagNotFoundDetails = clientWithFlags.getDetails(key: "missing-flag", defaultValue: false)
        let typeMismatchDetails = clientWithFlags.getDetails(key: "string-flag", defaultValue: false)

        // Then — all error paths return nil allocationKey and the OpenFeature ERROR reason
        XCTAssertEqual(providerNotReadyDetails.error, .providerNotReady)
        XCTAssertNil(providerNotReadyDetails.allocationKey)
        XCTAssertEqual(providerNotReadyDetails.reason, "ERROR")

        XCTAssertEqual(flagNotFoundDetails.error, .flagNotFound)
        XCTAssertNil(flagNotFoundDetails.allocationKey)
        XCTAssertEqual(flagNotFoundDetails.reason, "ERROR")

        XCTAssertEqual(typeMismatchDetails.error, .typeMismatch)
        XCTAssertNil(typeMismatchDetails.allocationKey)
        XCTAssertEqual(typeMismatchDetails.reason, "ERROR")
    }

    func testIndependentTrackingOperations() throws {
        for trackExposure in [false, true] {
            for trackEvaluation in [false, true] {
                let exposureLogger = ExposureLoggerMock()
                let evaluationLogger = EvaluationLoggerMock()
                let rumReporter = RUMFlagEvaluationReporterMock()
                let client: FlagsClientInternal = FlagsClient(
                    repository: FlagsRepositoryMock { _, _ in XCTFail("Tracking must not fetch configuration") },
                    exposureLogger: exposureLogger,
                    evaluationLogger: evaluationLogger,
                    rumFlagEvaluationReporter: rumReporter
                )
                let context = FlagsEvaluationContext(targetingKey: "captured-user", attributes: ["tier": .string("premium")])
                let assignment = FlagAssignment(
                    allocationKey: "allocation",
                    variationKey: "variant",
                    variation: .boolean(true),
                    reason: "TARGETING_MATCH",
                    doLog: true,
                    serialID: 123
                )

                if trackExposure {
                    client.sendFlagExposure(key: "flag", assignment: assignment, context: context)
                }
                if trackEvaluation {
                    client.sendFlagEvaluationEvent(key: "flag", assignment: assignment, context: context, errorCode: nil)
                }

                XCTAssertEqual(exposureLogger.logExposureCalls.count, trackExposure ? 1 : 0)
                XCTAssertEqual(evaluationLogger.logEvaluationCalls.count, trackEvaluation ? 1 : 0)
                XCTAssertTrue(rumReporter.sendFlagEvaluationCalls.isEmpty)
                if trackExposure {
                    let call = try XCTUnwrap(exposureLogger.logExposureCalls.first)
                    XCTAssertEqual(call.flagKey, "flag")
                    XCTAssertEqual(call.assignment, assignment)
                    XCTAssertEqual(call.context, context)
                }
                if trackEvaluation {
                    let call = try XCTUnwrap(evaluationLogger.logEvaluationCalls.first)
                    XCTAssertEqual(call.flagKey, "flag")
                    XCTAssertEqual(call.assignment, assignment)
                    XCTAssertEqual(call.context, context)
                    XCTAssertNil(call.error)
                }
            }
        }
    }

    func testIndependentTrackingRespectsTelemetryOptOut() {
        let values: [AnyValue?] = [nil, .bool(false), .bool(true), .null, .string("true"), .int(1)]
        for enabled in [false, true] {
            for value in values {
                let fixture = makeTelemetryFixture(enabled: enabled)
                fixture.repository.setEvaluationContextStub = { _, _ in XCTFail("Tracking must not fetch configuration") }
                let context = telemetryContext(value, subject: "captured-user")
                let assignment = FlagAssignment.mockAnyBoolean(doLog: true)
                let client: FlagsClientInternal = fixture.client

                client.sendFlagExposure(key: "flag", assignment: assignment, context: context)
                client.sendFlagEvaluationEvent(key: "flag", assignment: assignment, context: context, errorCode: nil)

                let configuration = "enabled=\(enabled), value=\(String(describing: value))"
                let expectedCount = enabled && value == .bool(true) ? 0 : 1
                XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, expectedCount, configuration)
                XCTAssertTrue(fixture.evaluations.logEvaluationCalls.allSatisfy { $0.context == context }, configuration)
                XCTAssertEqual(fixture.exposures.logExposureCalls.count, 1, configuration)
                XCTAssertEqual(fixture.exposures.logExposureCalls.first?.context, context, configuration)
                XCTAssertTrue(fixture.rum.sendFlagEvaluationCalls.isEmpty, configuration)

                client.sendFlagRUMEvaluation(key: "flag", variant: "variant", context: context)

                XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.count, expectedCount, configuration)
                if expectedCount == 1 {
                    XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.first?.0, "flag", configuration)
                    XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.first?.1 as? String, "variant", configuration)
                }
                XCTAssertEqual(fixture.exposures.logExposureCalls.count, 1, configuration)
                XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, expectedCount, configuration)
                XCTAssertEqual(fixture.repository.context, telemetryContext(nil), configuration)
            }
        }
    }

    func testIndependentEvaluationTrackingRespectsTelemetryOptOutForDefaultsAndErrors() {
        let cases: [(enabled: Bool, value: AnyValue?)] = [(true, .bool(true)), (true, .bool(false)), (false, .bool(true))]
        for (enabled, value) in cases {
            let fixture = makeTelemetryFixture(enabled: enabled)
            fixture.repository.setEvaluationContextStub = { _, _ in XCTFail("Tracking must not fetch configuration") }
            let context = telemetryContext(value, subject: "captured-user")
            let client: FlagsClientInternal = fixture.client

            client.sendFlagEvaluationEvent(key: "default", assignment: nil, context: context, errorCode: nil)
            client.sendFlagEvaluationEvent(key: "missing", assignment: nil, context: context, errorCode: "FLAG_NOT_FOUND")
            client.sendFlagEvaluationEvent(key: "wrong-type", assignment: .mockAny(), context: context, errorCode: "TYPE_MISMATCH")

            let configuration = "enabled=\(enabled), value=\(String(describing: value))"
            let optedOut = enabled && value == .bool(true)
            let calls = fixture.evaluations.logEvaluationCalls
            XCTAssertEqual(calls.map(\.flagKey), optedOut ? [] : ["default", "missing", "wrong-type"], configuration)
            XCTAssertEqual(calls.map(\.error), optedOut ? [] : [nil, "FLAG_NOT_FOUND", "TYPE_MISMATCH"], configuration)
            XCTAssertTrue(calls.allSatisfy { $0.context == context }, configuration)
            XCTAssertTrue(fixture.exposures.logExposureCalls.isEmpty, configuration)
            XCTAssertTrue(fixture.rum.sendFlagEvaluationCalls.isEmpty, configuration)
            XCTAssertEqual(fixture.repository.context, telemetryContext(nil), configuration)
        }
    }

    func testIndependentRUMTrackingRespectsIntegrationSetting() throws {
        for enabled in [false, true] {
            let messageReceiver = FeatureMessageReceiverMock()
            let core = SingleFeatureCoreMock<FlagsFeature>(messageReceiver: messageReceiver)
            Flags.enable(with: .init(rumIntegrationEnabled: enabled), in: core)
            let client = try XCTUnwrap(FlagsClient.create(in: core) as? FlagsClientInternal)

            client.sendFlagRUMEvaluation(key: "flag", variant: "variant", context: .mockAny())

            XCTAssertEqual(messageReceiver.messages.filter(\.isRUMMessage).count, enabled ? 1 : 0)
            XCTAssertTrue(core.events(ofType: ExposureEvent.self).isEmpty)
            XCTAssertTrue(core.events(ofType: FlagEvaluationEvent.self).isEmpty)
        }
    }

    func testIndependentEvaluationTrackingHandlesDefaultsAndErrors() throws {
        let exposureLogger = ExposureLoggerMock()
        let evaluationLogger = EvaluationLoggerMock()
        let rumReporter = RUMFlagEvaluationReporterMock()
        let client: FlagsClientInternal = FlagsClient(
            repository: FlagsRepositoryMock(),
            exposureLogger: exposureLogger,
            evaluationLogger: evaluationLogger,
            rumFlagEvaluationReporter: rumReporter
        )
        let context = FlagsEvaluationContext(targetingKey: "captured-user")
        let errors: [String?] = [
            nil, "PROVIDER_NOT_READY", "PROVIDER_FATAL", "FLAG_NOT_FOUND", "PARSE_ERROR", "TYPE_MISMATCH",
            "TARGETING_KEY_MISSING", "INVALID_CONTEXT", "GENERAL", "customer-sensitive-error", ""
        ]

        for error in errors {
            client.sendFlagEvaluationEvent(key: "flag", assignment: nil, context: context, errorCode: error)

            let call = try XCTUnwrap(evaluationLogger.logEvaluationCalls.last)
            XCTAssertEqual(call.flagKey, "flag")
            XCTAssertEqual(call.context, context)
            XCTAssertEqual(call.assignment.reason, "DEFAULT")
            XCTAssertEqual(call.assignment.variationKey, "")
            XCTAssertEqual(call.assignment.allocationKey, "")
            XCTAssertFalse(call.assignment.doLog)
            XCTAssertEqual(call.error, error == "customer-sensitive-error" || error == "" ? "GENERAL" : error)
        }

        XCTAssertEqual(evaluationLogger.logEvaluationCalls.count, errors.count)
        XCTAssertTrue(exposureLogger.logExposureCalls.isEmpty)
        XCTAssertTrue(rumReporter.sendFlagEvaluationCalls.isEmpty)
    }

    func testIndependentEvaluationTrackingUsesNativeAggregation() throws {
        let featureScope = FeatureScopeMock()
        let aggregator = EvaluationAggregator(
            dateProvider: DateProviderMock(now: .mockAny()),
            featureScope: featureScope,
            flushInterval: 60
        )
        let exposureLogger = ExposureLoggerMock()
        let rumReporter = RUMFlagEvaluationReporterMock()
        let client: FlagsClientInternal = FlagsClient(
            repository: FlagsRepositoryMock(),
            exposureLogger: exposureLogger,
            evaluationLogger: EvaluationLogger(aggregator: aggregator),
            rumFlagEvaluationReporter: rumReporter
        )
        let context = FlagsEvaluationContext(targetingKey: "captured-user", attributes: ["tier": .string("premium")])
        let assignment = FlagAssignment(
            allocationKey: "allocation", variationKey: "variant", variation: .boolean(true), reason: "MATCH", doLog: false
        )

        client.sendFlagEvaluationEvent(key: "success", assignment: assignment, context: context, errorCode: nil)
        client.sendFlagEvaluationEvent(key: "success", assignment: assignment, context: context, errorCode: nil)
        client.sendFlagEvaluationEvent(key: "default", assignment: nil, context: context, errorCode: nil)
        client.sendFlagEvaluationEvent(key: "error", assignment: assignment, context: context, errorCode: "TYPE_MISMATCH")
        aggregator.sendEvaluations()

        let events = featureScope.eventsWritten(ofType: FlagEvaluationEvent.self)
        XCTAssertEqual(events.count, 3)
        let success = try XCTUnwrap(events.first { $0.flag.key == "success" })
        XCTAssertEqual(success.evaluationCount, 2)
        XCTAssertEqual(success.variant?.key, "variant")
        XCTAssertEqual(success.allocation?.key, "allocation")
        XCTAssertNil(success.runtimeDefaultUsed)
        XCTAssertNil(success.error)
        for key in ["default", "error"] {
            let event = try XCTUnwrap(events.first { $0.flag.key == key })
            XCTAssertEqual(event.evaluationCount, 1)
            XCTAssertTrue(event.runtimeDefaultUsed == true)
            XCTAssertNil(event.variant)
            XCTAssertNil(event.allocation)
            XCTAssertEqual(event.error?.message, key == "error" ? "TYPE_MISMATCH" : nil)
        }
        for event in events {
            XCTAssertEqual(event.targetingKey, "sha256_320d01bdc4586767c33c70753dc2eb543f4024de1c60f7ee5c1aba76596ec2f4")
            XCTAssertNil(event.context)
        }
        XCTAssertTrue(exposureLogger.logExposureCalls.isEmpty)
        XCTAssertTrue(rumReporter.sendFlagEvaluationCalls.isEmpty)
    }

    func testIndependentEvaluationTrackingUsesConsentCarriedByTheAssignment() throws {
        let featureScope = FeatureScopeMock()
        let aggregator = EvaluationAggregator(dateProvider: DateProviderMock(now: .mockAny()), featureScope: featureScope, flushInterval: 60)
        let client: FlagsClientInternal = FlagsClient(
            repository: FlagsRepositoryMock(),
            exposureLogger: ExposureLoggerMock(),
            evaluationLogger: EvaluationLogger(aggregator: aggregator),
            rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
        )
        let context = FlagsEvaluationContext(targetingKey: "captured-user", attributes: ["tier": .string("premium")])
        var assignment = FlagAssignment(
            allocationKey: "allocation", variationKey: "variant", variation: .boolean(true), reason: "MATCH", doLog: false
        )
        assignment.observeFullEvaluationData = true

        client.sendFlagEvaluationEvent(key: "flag", assignment: assignment, context: context, errorCode: "customer-error")
        aggregator.sendEvaluations()

        let event = try XCTUnwrap(featureScope.eventsWritten(ofType: FlagEvaluationEvent.self).first)
        XCTAssertEqual(event.targetingKey, "captured-user")
        XCTAssertEqual(event.context?.evaluation?["tier"], .string("premium"))
        XCTAssertEqual(event.error?.message, "GENERAL")
    }

    func testIndependentExposureTrackingPreservesDeduplicationAndDoLog() throws {
        let core = DatadogCoreProxy(context: .mockWith(trackingConsent: .granted))
        defer { XCTAssertNoThrow(try core.flushAndTearDown()) }

        Flags.enable(in: core)
        let client = try XCTUnwrap(FlagsClient.create(in: core) as? FlagsClientInternal)
        let context = FlagsEvaluationContext(targetingKey: "captured-user")
        var assignment = FlagAssignment(
            allocationKey: "allocation",
            variationKey: "variant",
            variation: .boolean(true),
            reason: "TARGETING_MATCH",
            doLog: true,
            serialID: 123
        )

        client.sendFlagExposure(key: "flag", assignment: assignment, context: context)
        client.sendFlagExposure(key: "flag", assignment: assignment, context: context)
        assignment.serialID = 124
        client.sendFlagExposure(key: "flag", assignment: assignment, context: context)
        assignment.doLog = false
        client.sendFlagExposure(key: "other-flag", assignment: assignment, context: context)
        core.get(feature: FlagsFeature.self)?.flush()

        let events = core.waitAndReturnEvents(ofFeature: FlagsFeature.name, ofType: ExposureEvent.self)
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events.map(\.serialID), [123, 124])
        XCTAssertTrue(core.waitAndReturnEvents(ofFeature: FlagsEvaluationFeature.name, ofType: FlagEvaluationEvent.self).isEmpty)
    }

    func testIndependentTrackingRespectsEnabledFeatures() throws {
        for trackExposures in [false, true] {
            for trackEvaluations in [false, true] {
                let core = DatadogCoreProxy(context: .mockWith(trackingConsent: .granted))
                defer { XCTAssertNoThrow(try core.flushAndTearDown()) }

                Flags.enable(with: .init(trackExposures: trackExposures, trackEvaluations: trackEvaluations), in: core)
                let client = try XCTUnwrap(FlagsClient.create(in: core) as? FlagsClientInternal)
                let context = FlagsEvaluationContext(targetingKey: "captured-user")
                let assignment = FlagAssignment.mockAnyBoolean(doLog: true)

                client.sendFlagExposure(key: "flag", assignment: assignment, context: context)
                client.sendFlagEvaluationEvent(key: "flag", assignment: assignment, context: context, errorCode: nil)
                client.sendFlagEvaluationEvent(key: "missing", assignment: nil, context: context, errorCode: "FLAG_NOT_FOUND")
                core.get(feature: FlagsFeature.self)?.flush()

                let configuration = "trackExposures=\(trackExposures), trackEvaluations=\(trackEvaluations)"
                let exposures = core.waitAndReturnEvents(ofFeature: FlagsFeature.name, ofType: ExposureEvent.self)
                let evaluations = core.waitAndReturnEvents(ofFeature: FlagsEvaluationFeature.name, ofType: FlagEvaluationEvent.self)
                XCTAssertEqual(exposures.count, trackExposures ? 1 : 0, configuration)
                XCTAssertEqual(evaluations.count, trackEvaluations ? 2 : 0, configuration)
                if trackEvaluations {
                    let success = try XCTUnwrap(evaluations.first { $0.flag.key == "flag" }, configuration)
                    XCTAssertEqual(success.evaluationCount, 1, configuration)
                    XCTAssertNil(success.error, configuration)

                    let error = try XCTUnwrap(evaluations.first { $0.flag.key == "missing" }, configuration)
                    XCTAssertEqual(error.evaluationCount, 1, configuration)
                    XCTAssertEqual(error.error?.message, "FLAG_NOT_FOUND", configuration)
                    XCTAssertTrue(error.runtimeDefaultUsed == true, configuration)
                }
            }
        }
    }

    func testSendFlagEvaluation() {
        // Given
        let exposureLogger = ExposureLoggerMock()
        let evaluationLogger = EvaluationLoggerMock()
        let rumFlagEvaluationReporter = RUMFlagEvaluationReporterMock()
        let client = FlagsClient(
            repository: FlagsRepositoryMock(),
            exposureLogger: exposureLogger,
            evaluationLogger: evaluationLogger,
            rumFlagEvaluationReporter: rumFlagEvaluationReporter
        )

        let context = FlagsEvaluationContext(targetingKey: "user-123")
        let booleanAssignment = FlagAssignment(
            allocationKey: "alloc-1",
            variationKey: "var-1",
            variation: .boolean(true),
            reason: "TARGETING_MATCH",
            doLog: true
        )
        let stringAssignment = FlagAssignment(
            allocationKey: "alloc-2",
            variationKey: "var-2",
            variation: .string("test"),
            reason: "TARGETING_MATCH",
            doLog: true
        )
        let integerAssignment = FlagAssignment(
            allocationKey: "alloc-3",
            variationKey: "var-3",
            variation: .integer(42),
            reason: "TARGETING_MATCH",
            doLog: true
        )
        let doubleAssignment = FlagAssignment(
            allocationKey: "alloc-4",
            variationKey: "var-4",
            variation: .double(3.14),
            reason: "TARGETING_MATCH",
            doLog: true
        )
        let objectAssignment = FlagAssignment(
            allocationKey: "alloc-5",
            variationKey: "var-5",
            variation: .object(.dictionary(["key": .string("value")])),
            reason: "TARGETING_MATCH",
            doLog: true
        )

        // When
        client.sendFlagEvaluation(key: "bool-flag", assignment: booleanAssignment, context: context)
        client.sendFlagEvaluation(key: "string-flag", assignment: stringAssignment, context: context)
        client.sendFlagEvaluation(key: "int-flag", assignment: integerAssignment, context: context)
        client.sendFlagEvaluation(key: "double-flag", assignment: doubleAssignment, context: context)
        client.sendFlagEvaluation(key: "object-flag", assignment: objectAssignment, context: context)

        // Then
        XCTAssertEqual(exposureLogger.logExposureCalls.count, 5)
        XCTAssertEqual(rumFlagEvaluationReporter.sendFlagEvaluationCalls.count, 5)

        // Test boolean tracking
        XCTAssertEqual(exposureLogger.logExposureCalls[0].flagKey, "bool-flag")
        XCTAssertEqual(exposureLogger.logExposureCalls[0].assignment, booleanAssignment)
        XCTAssertEqual(exposureLogger.logExposureCalls[0].context.targetingKey, "user-123")
        XCTAssertEqual(rumFlagEvaluationReporter.sendFlagEvaluationCalls[0].0, "bool-flag")
        XCTAssertEqual(rumFlagEvaluationReporter.sendFlagEvaluationCalls[0].1 as? String, "var-1")

        // Test string tracking
        XCTAssertEqual(exposureLogger.logExposureCalls[1].flagKey, "string-flag")
        XCTAssertEqual(exposureLogger.logExposureCalls[1].assignment, stringAssignment)
        XCTAssertEqual(rumFlagEvaluationReporter.sendFlagEvaluationCalls[1].0, "string-flag")
        XCTAssertEqual(rumFlagEvaluationReporter.sendFlagEvaluationCalls[1].1 as? String, "var-2")

        // Test integer tracking
        XCTAssertEqual(exposureLogger.logExposureCalls[2].flagKey, "int-flag")
        XCTAssertEqual(exposureLogger.logExposureCalls[2].assignment, integerAssignment)
        XCTAssertEqual(rumFlagEvaluationReporter.sendFlagEvaluationCalls[2].0, "int-flag")
        XCTAssertEqual(rumFlagEvaluationReporter.sendFlagEvaluationCalls[2].1 as? String, "var-3")

        // Test double tracking
        XCTAssertEqual(exposureLogger.logExposureCalls[3].flagKey, "double-flag")
        XCTAssertEqual(exposureLogger.logExposureCalls[3].assignment, doubleAssignment)
        XCTAssertEqual(rumFlagEvaluationReporter.sendFlagEvaluationCalls[3].0, "double-flag")
        XCTAssertEqual(rumFlagEvaluationReporter.sendFlagEvaluationCalls[3].1 as? String, "var-4")

        // Test object tracking
        XCTAssertEqual(exposureLogger.logExposureCalls[4].flagKey, "object-flag")
        XCTAssertEqual(exposureLogger.logExposureCalls[4].assignment, objectAssignment)
        XCTAssertEqual(rumFlagEvaluationReporter.sendFlagEvaluationCalls[4].0, "object-flag")
        XCTAssertEqual(rumFlagEvaluationReporter.sendFlagEvaluationCalls[4].1 as? String, "var-5")

        // Test evaluation logging
        XCTAssertEqual(evaluationLogger.logEvaluationCalls.count, 5)
        XCTAssertEqual(evaluationLogger.logEvaluationCalls[0].flagKey, "bool-flag")
        XCTAssertEqual(evaluationLogger.logEvaluationCalls[0].assignment, booleanAssignment)
        XCTAssertEqual(evaluationLogger.logEvaluationCalls[0].context.targetingKey, "user-123")
        XCTAssertNil(evaluationLogger.logEvaluationCalls[0].error)
    }
}

extension FeatureMessage {
    fileprivate var isRUMMessage: Bool {
        switch self {
        case .payload(let message) where message is RUMFlagEvaluationMessage:
            return true
        default:
            return false
        }
    }
}

final class FlagsClientExposureDecisionTests: XCTestCase {
    private let context = FlagsEvaluationContext(targetingKey: "user-1", attributes: ["tier": .string("gold")])

    private var holdoutAssignment: FlagAssignment {
        var assignment = FlagAssignment(allocationKey: "allocation", variationKey: "on", variation: .boolean(true), reason: "TARGETING_MATCH", doLog: true, serialID: 7)
        assignment.features = [
            SplitFeature(key: "holdout.key", value: .string("h-1"), destinations: ["HOOK"]),
            SplitFeature(key: "holdout.should_include_in_holdout_analysis", value: .bool(false), destinations: ["HOOK"]),
            SplitFeature(key: "cohort", value: .string("c"), destinations: ["EXPOSURE"]),
            SplitFeature(key: "group", value: .double(2), destinations: ["EVALUATION"]),
            SplitFeature(key: "nowhere", value: .string("n"), destinations: ["FUTURE"]),
        ]
        return assignment
    }

    private func makeClient(
        flags: [String: FlagAssignment]?,
        exposureLogger: any ExposureLogging = ExposureLoggerMock()
    ) -> FlagsClient {
        FlagsClient(
            repository: FlagsRepositoryMock(flagsData: flags.map { FlagsData(flags: $0, context: context, date: .mockAny()) }),
            exposureLogger: exposureLogger,
            evaluationLogger: EvaluationLoggerMock(),
            rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
        )
    }

    private func evaluate<T: Equatable & FlagValue>(_ client: FlagsClient, _ key: String, _ defaultValue: T) throws -> FlagDetailsWithExposure<T> {
        try XCTUnwrap(client.resolveDetails(key: key, defaultValue: defaultValue))
    }

    func testOnlyHookFeaturesAppearInPublicMetadata() {
        let client = makeClient(flags: ["flag": holdoutAssignment])

        let details = client.getBooleanDetails(key: "flag", defaultValue: false)

        XCTAssertEqual(details.flagMetadata, [
            "__dd_feature.holdout.key": .string("h-1"),
            "__dd_feature.holdout.should_include_in_holdout_analysis": .bool(false),
        ])
    }

    func testSplitWithoutFeaturesAndFailedEvaluationsAddNoMetadata() {
        let client = makeClient(flags: ["plain": .mockAnyBoolean(), "flag": holdoutAssignment])

        XCTAssertEqual(client.getBooleanDetails(key: "plain", defaultValue: false).flagMetadata, [:])
        XCTAssertEqual(client.getStringDetails(key: "flag", defaultValue: "x").flagMetadata, [:], "type mismatch")
        XCTAssertEqual(client.getBooleanDetails(key: "missing", defaultValue: false).flagMetadata, [:])
    }

    func testPureResolutionCarriesTheProvisionalVerdictAndHookFeatures() throws {
        let client = makeClient(flags: ["flag": holdoutAssignment], exposureLogger: ExposureLogger(dateProvider: DateProviderMock(), featureScope: FeatureScopeMock()))

        let first = try evaluate(client, "flag", false)
        let repeated = try evaluate(client, "flag", false)

        XCTAssertEqual(first.details, client.getBooleanDetails(key: "flag", defaultValue: false), "the SPI returns the getDetails result")
        XCTAssertEqual(first.exposure, FlagExposureDecision(
            isExposure: true,
            isCacheHit: false,
            targetingKey: "user-1",
            features: ["holdout.key": .string("h-1"), "holdout.should_include_in_holdout_analysis": .bool(false)]
        ))
        XCTAssertTrue(first.exposure.shouldSend)
        XCTAssertTrue(repeated.exposure.isExposure)
        XCTAssertFalse(repeated.exposure.isCacheHit)
        XCTAssertTrue(repeated.exposure.shouldSend)
    }

    func testFailedEvaluationsAreNonExposuresAndRecordNothing() throws {
        let exposureLogger = ExposureLoggerMock()
        let client = makeClient(flags: ["flag": holdoutAssignment], exposureLogger: exposureLogger)

        for result in [try evaluate(client, "flag", "x").exposure, try evaluate(client, "missing", false).exposure] {
            XCTAssertFalse(result.isExposure)
            XCTAssertFalse(result.isCacheHit)
            XCTAssertTrue(result.features.isEmpty)
            XCTAssertEqual(result.targetingKey, "user-1")
        }
        XCTAssertTrue(exposureLogger.logExposureCalls.isEmpty)
    }

    func testAllocationWithoutDoLogIsNotAnExposure() throws {
        var assignment = holdoutAssignment
        assignment.doLog = false
        let client = makeClient(flags: ["flag": assignment], exposureLogger: ExposureLogger(dateProvider: DateProviderMock(), featureScope: FeatureScopeMock()))

        let result = try evaluate(client, "flag", false)

        XCTAssertTrue(result.details.value)
        XCTAssertFalse(result.exposure.isExposure)
        XCTAssertEqual(result.exposure.features["holdout.key"], .string("h-1"))
    }

    func testPureResolutionWithBlankAllocationOrVariantIsNotAnExposureAndWritesNothing() throws {
        for (allocationKey, variationKey) in [("", "on"), (" ", "on"), ("allocation", ""), ("allocation", "\t")] {
            let scope = FeatureScopeMock()
            var assignment = holdoutAssignment
            assignment.allocationKey = allocationKey
            assignment.variationKey = variationKey
            let client = makeClient(flags: ["flag": assignment], exposureLogger: ExposureLogger(dateProvider: DateProviderMock(), featureScope: scope))

            let result = try evaluate(client, "flag", false)

            XCTAssertFalse(result.exposure.isExposure, "\(allocationKey)/\(variationKey)")
            XCTAssertFalse(result.exposure.shouldSend, "\(allocationKey)/\(variationKey)")
            XCTAssertEqual(scope.eventsWritten(ofType: ExposureEvent.self).count, 0, "\(allocationKey)/\(variationKey)")
        }
    }

    func testNotReadyEvaluationHasNoTargetingKey() throws {
        let client = makeClient(flags: nil)

        let result = try evaluate(client, "flag", false)

        XCTAssertEqual(result.details.error, .providerNotReady)
        XCTAssertEqual(result.details.flagMetadata, [:])
        XCTAssertNil(result.exposure.targetingKey, "an evaluation before any context has no targeting key")
        XCTAssertFalse(result.exposure.isExposure)
        XCTAssertTrue(result.exposure.features.isEmpty)
    }

    func testRejectedContextEvaluationKeepsTheRequestedTargetingKey() throws {
        let core = FeatureRegistrationCoreMock()
        Flags.enable(with: .init(), in: core)
        let invalid = FlagsEvaluationContext(targetingKey: "subject", attributes: ["dd_experimentation_opt_out_at": .bool(true)])
        let client = try XCTUnwrap(FlagsClient.create(configuration: .init(experimentationOptOutMode: .immediate), in: core) as? FlagsClientInternal)
        let completed = expectation(description: "invalid context")
        (client as? FlagsClientProtocol)?.setEvaluationContext(invalid) { _ in completed.fulfill() }
        wait(for: [completed], timeout: 1)

        let result = try XCTUnwrap(client.resolveDetails(key: "flag", defaultValue: false))

        XCTAssertEqual(result.details.error, .invalidContext)
        XCTAssertEqual(result.exposure.targetingKey, "subject")
        XCTAssertFalse(result.exposure.isExposure)
    }

    func testConcurrentPureResolutionsDoNotMutateTheExposureCache() {
        let keys = ["a", "b", "c", "d"]
        // Each round uses a fresh cache, so every round has one new exposure per flag to race for.
        for round in 0..<100 {
            let decisions = ExposureDecisionRecorder()
            // The evaluation and RUM mocks are not thread-safe, so this test uses the NOP implementations.
            let client = FlagsClient(
                repository: FlagsRepositoryMock(flagsData: FlagsData(
                    flags: Dictionary(uniqueKeysWithValues: keys.map { ($0, holdoutAssignment) }),
                    context: context,
                    date: .mockAny()
                )),
                exposureLogger: ExposureLogger(dateProvider: DateProviderMock(), featureScope: FeatureScopeMock()),
                evaluationLogger: NOPEvaluationLogger(),
                rumFlagEvaluationReporter: NOPRUMFlagEvaluationReporter()
            )

            DispatchQueue.concurrentPerform(iterations: 400) { index in
                let key = keys[index % keys.count]
                if let result = client.resolveDetails(key: key, defaultValue: false) {
                    decisions.record(key, result.exposure)
                }
            }

            let all = decisions.all
            XCTAssertEqual(all.count, 400, "round \(round)")
            for key in keys {
                XCTAssertEqual(all.filter { $0.key == key && $0.decision.shouldSend }.count, 100, "round \(round), flag \(key)")
            }
        }
    }

    func testFallbackClientReturnsNoDecision() {
        let fallback = FallbackFlagsClient(name: "fallback", core: FeatureRegistrationCoreMock())
        XCTAssertNil(fallback.resolveDetails(key: "flag", defaultValue: false))
    }

    func testBridgedEvaluationEventKeepsFeaturesWithCapturedConsent() throws {
        let evaluationLogger = EvaluationLoggerMock()
        let client = FlagsClient(
            repository: FlagsRepositoryMock(),
            exposureLogger: ExposureLoggerMock(),
            evaluationLogger: evaluationLogger,
            rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
        )

        client.sendFlagEvaluationEvent(
            key: "flag",
            assignment: holdoutAssignment,
            context: context,
            telemetryTargetingKey: "user-1",
            observeFullEvaluationData: true,
            errorCode: nil
        )

        let call = try XCTUnwrap(evaluationLogger.logEvaluationCalls.first)
        XCTAssertEqual(call.assignment.features, holdoutAssignment.features)
        XCTAssertTrue(call.assignment.observeFullEvaluationData)
    }

    func testPureResolutionsDoNotSendWhenExposureTrackingIsDisabled() throws {
        let data = try JSONEncoder().encode(FlagsData(flags: ["flag": holdoutAssignment], context: context, date: .mockAny()))
        let core = SingleFeatureCoreMock<FlagsFeature>(
            dataStore: DataStoreMock(storage: [FlagsClient.defaultName: .value(data, dataStoreDefaultKeyVersion)])
        )
        Flags.enable(with: .init(trackExposures: false), in: core)
        let client = try XCTUnwrap(FlagsClient.create(in: core) as? FlagsClientInternal)

        let first = try XCTUnwrap(client.resolveDetails(key: "flag", defaultValue: false))
        let repeated = try XCTUnwrap(client.resolveDetails(key: "flag", defaultValue: false))

        XCTAssertEqual(core.events(ofType: ExposureEvent.self).count, 0)
        XCTAssertEqual([first.exposure.shouldSend, repeated.exposure.shouldSend], [true, true])
        XCTAssertEqual([first.exposure.isCacheHit, repeated.exposure.isCacheHit], [false, false])
    }

    func testPureResolutionsDoNotSendWhenExposureTrackingIsEnabled() throws {
        let data = try JSONEncoder().encode(FlagsData(flags: ["flag": holdoutAssignment], context: context, date: .mockAny()))
        let core = SingleFeatureCoreMock<FlagsFeature>(
            dataStore: DataStoreMock(storage: [FlagsClient.defaultName: .value(data, dataStoreDefaultKeyVersion)])
        )
        Flags.enable(with: .init(), in: core)
        let client = try XCTUnwrap(FlagsClient.create(in: core) as? FlagsClientInternal)

        var newExposures = 0
        for _ in 0..<3 where try XCTUnwrap(client.resolveDetails(key: "flag", defaultValue: false)).exposure.shouldSend {
            newExposures += 1
        }

        let exposures = core.events(ofType: ExposureEvent.self)
        XCTAssertEqual(newExposures, 3)
        XCTAssertTrue(exposures.isEmpty)
    }
}

final class FlagDetailsEqualityTests: XCTestCase {
    private let details = FlagDetails(key: "flag", value: true, variant: "on", reason: "TARGETING_MATCH", allocationKey: "a")

    func testFlagDetailsEqualityIgnoresInternalConsent() {
        var withConsent = details
        withConsent.observeFullEvaluationData = true
        XCTAssertEqual(withConsent, details)
    }

    func testFlagDetailsEqualityComparesEveryPublicField() {
        let changes: [(inout FlagDetails<Bool>) -> Void] = [
            { $0.key = "other" },
            { $0.value = false },
            { $0.variant = "off" },
            { $0.reason = "DEFAULT" },
            { $0.error = .flagNotFound },
            { $0.allocationKey = "b" },
            { $0.flagMetadata = ["__dd_feature.holdout.key": .string("h-1")] },
        ]
        for change in changes {
            var changed = details
            change(&changed)
            XCTAssertNotEqual(changed, details)
        }
    }
}

extension FlagsClientTests {
    func testFullReplayUsesConsentCarriedByTheAssignment() throws {
        for consent in [false, true] {
            let scope = FeatureScopeMock()
            let aggregator = EvaluationAggregator(dateProvider: DateProviderMock(), featureScope: scope, flushInterval: 100)
            let client = FlagsClient(
                repository: FlagsRepositoryMock(),
                exposureLogger: ExposureLoggerMock(),
                evaluationLogger: EvaluationLogger(aggregator: aggregator),
                rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
            )
            var assignment = FlagAssignment(allocationKey: "a", variationKey: "v", variation: .boolean(true), reason: "TARGETING_MATCH", doLog: false)
            assignment.observeFullEvaluationData = consent
            client.sendFlagEvaluation(
                key: "flag",
                assignment: assignment,
                context: .init(targetingKey: "jane.doe@datadoghq.com", attributes: ["tier": .string("premium")])
            )
            aggregator.sendEvaluations()
            let event = try XCTUnwrap(scope.eventsWritten(ofType: FlagEvaluationEvent.self).first)
            XCTAssertEqual(event.targetingKey, consent ? "jane.doe@datadoghq.com" : "sha256_b4698f9b6d186781fa8dc59e533578fa2d8379a46b1cf6db85cda6aa9c99e51b")
            XCTAssertEqual(event.context != nil, consent)
        }
    }
}

/// Collects decisions from several threads under a lock.
final class ExposureDecisionRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [(key: String, decision: FlagExposureDecision)] = []

    func record(_ key: String, _ decision: FlagExposureDecision) {
        lock.lock()
        defer { lock.unlock() }
        values.append((key, decision))
    }

    var all: [(key: String, decision: FlagExposureDecision)] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

final class SnapshotExposureAdmissionTests: XCTestCase {
    private final class Consent {
        var value: TrackingConsent? = .granted
    }

    private let consent = Consent()
    private let featureScope = FeatureScopeMock()
    private let repository = FlagsRepositoryMock()
    private let evaluationLogger = EvaluationLoggerMock()
    private let rumReporter = RUMFlagEvaluationReporterMock()
    private let subject = FlagsEvaluationContext(targetingKey: "subject", attributes: ["plan": .string("pro")])

    private func makeClient(trackExposures: Bool = true) -> FlagsClient {
        FlagsClient(
            repository: repository,
            exposureLogger: ExposureLogger(dateProvider: DateProviderMock(), featureScope: featureScope, sendsExposures: trackExposures),
            evaluationLogger: evaluationLogger,
            rumFlagEvaluationReporter: rumReporter,
            trackingConsent: { [consent] in consent.value }
        )
    }

    private func assignment(
        allocation: String = "allocation",
        variation: String = "on",
        serialID: Int? = 7,
        doLog: Bool = true,
        features: [FlagSnapshotFeature] = []
    ) -> FlagAssignment {
        FlagAssignment(
            allocationKey: allocation,
            variationKey: variation,
            variation: .boolean(true),
            reason: "TARGETING_MATCH",
            doLog: doLog,
            serialID: serialID,
            observeFullEvaluationData: false,
            snapshotFeatures: features
        )
    }

    private var exposures: [ExposureEvent] { featureScope.eventsWritten(ofType: ExposureEvent.self) }

    func testAdmitsTheSuppliedOfflineAssignmentWithoutReadingTheClientAssignments() throws {
        repository.flagsData = FlagsData(
            flags: ["flag": .init(allocationKey: "installed", variationKey: "installed", variation: .boolean(false), reason: "STATIC", doLog: true, serialID: 1)],
            context: subject,
            date: Date(),
            observeFullEvaluationData: false
        )
        let client = makeClient()
        let supplied = assignment(serialID: 0, features: [
            FlagSnapshotFeature(key: "holdout.key", value: .string("h-1"), destinations: ["HOOK"]),
            FlagSnapshotFeature(key: "holdout.assignment_group", value: .string("2026"), destinations: ["EXPOSURE"]),
            FlagSnapshotFeature(key: "weight", value: .number(2), destinations: ["EVALUATION"]),
        ])

        XCTAssertEqual(client.admitSnapshotExposure(key: "flag", assignment: supplied, context: subject, sendToDatadog: true), .admitted)

        let exposure = try XCTUnwrap(exposures.first)
        XCTAssertEqual(exposures.count, 1)
        XCTAssertEqual(exposure.allocation.key, "allocation")
        XCTAssertEqual(exposure.variant.key, "on")
        XCTAssertEqual(exposure.serialID, 0)
        XCTAssertEqual(exposure.subject.id, "subject")
        XCTAssertEqual(exposure.features, ["holdout.assignment_group": .string("2026")])
        XCTAssertTrue(evaluationLogger.logEvaluationCalls.isEmpty)
        XCTAssertTrue(rumReporter.sendFlagEvaluationCalls.isEmpty)
    }

    func testAClientWithoutSupportIsUnavailable() {
        let core = SingleFeatureCoreMock<FlagsFeature>()
        Flags.enable(in: core)
        let client: FlagsClientInternal = FallbackFlagsClient(name: FlagsClient.defaultName, core: core)

        XCTAssertEqual(client.admitSnapshotExposure(key: "flag", assignment: assignment(), context: subject, sendToDatadog: true), .unavailable)
    }

    func testAMissingSubjectOrAnAssignmentWithoutExposureKeysIsIneligible() {
        let client = makeClient()
        let empty = FlagsEvaluationContext(targetingKey: "", attributes: [:])
        let ineligible: [(FlagAssignment, FlagsEvaluationContext?)] = [
            (assignment(), nil),
            (assignment(), .empty),
            (assignment(doLog: false), empty),
            (assignment(allocation: " \t"), empty),
            (assignment(variation: "\n"), empty),
            (assignment(allocation: "", variation: ""), empty),
        ]
        for (index, (assignment, context)) in ineligible.enumerated() {
            XCTAssertEqual(client.admitSnapshotExposure(key: "flag", assignment: assignment, context: context, sendToDatadog: true), .ineligible, "case \(index)")
        }
        XCTAssertEqual(exposures.count, 0)
        XCTAssertTrue(repository.capturedExposureContexts.isEmpty)

        XCTAssertEqual(client.admitSnapshotExposure(key: "flag", assignment: assignment(), context: empty, sendToDatadog: true), .admitted)
        XCTAssertEqual(client.admitSnapshotExposure(key: "flag", assignment: assignment(), context: empty, sendToDatadog: true), .duplicate)
        XCTAssertEqual(exposures.map(\.subject.id), [""])
    }

    func testConsentOtherThanGrantedIsUnavailableAndLeavesTheCacheEmpty() {
        let client = makeClient()
        for value in [nil, TrackingConsent.pending, .notGranted] {
            consent.value = value
            XCTAssertEqual(client.admitSnapshotExposure(key: "flag", assignment: assignment(), context: subject, sendToDatadog: true), .unavailable)
        }
        XCTAssertEqual(exposures.count, 0)

        consent.value = .granted
        XCTAssertEqual(client.admitSnapshotExposure(key: "flag", assignment: assignment(), context: subject, sendToDatadog: true), .admitted)
        XCTAssertEqual(exposures.count, 1)
    }

    func testTheNativeContextPolicyGatesAdmissionAndSeesTheContextWithoutCredentials() throws {
        let client = makeClient()
        let credentialed = FlagsEvaluationContext(targetingKey: "subject", attributes: [
            "plan": .string("pro"),
            "dd_assignment_token": .string("secret-token"),
        ])

        repository.acceptsCapturedExposures = false
        XCTAssertEqual(client.admitSnapshotExposure(key: "flag", assignment: assignment(), context: credentialed, sendToDatadog: true), .unavailable)
        XCTAssertEqual(exposures.count, 0)

        repository.acceptsCapturedExposures = true
        XCTAssertEqual(client.admitSnapshotExposure(key: "flag", assignment: assignment(), context: credentialed, sendToDatadog: true), .admitted)
        XCTAssertEqual(repository.capturedExposureContexts, [subject, subject])
        XCTAssertEqual(try XCTUnwrap(exposures.first).subject.attributes, ["plan": .string("pro")])
    }

    func testRecordOnlyAndSendingCallsShareOneCache() {
        let client = makeClient()
        let hook = [FlagSnapshotFeature(key: "holdout.key", value: .string("h-1"), destinations: ["HOOK"])]

        XCTAssertEqual(client.admitSnapshotExposure(key: "flag", assignment: assignment(), context: subject, sendToDatadog: false), .admitted)
        XCTAssertEqual(exposures.count, 0)
        XCTAssertEqual(client.admitSnapshotExposure(key: "flag", assignment: assignment(), context: subject, sendToDatadog: true), .duplicate)
        XCTAssertEqual(client.admitSnapshotExposure(key: "flag", assignment: assignment(features: hook), context: subject, sendToDatadog: true), .duplicate)
        XCTAssertEqual(exposures.count, 0)

        XCTAssertEqual(client.admitSnapshotExposure(key: "flag", assignment: assignment(variation: "off"), context: subject, sendToDatadog: true), .admitted)
        XCTAssertEqual(client.admitSnapshotExposure(key: "flag", assignment: assignment(variation: "off", serialID: 8), context: subject, sendToDatadog: true), .admitted)
        XCTAssertEqual(exposures.map(\.serialID), [7, 8])
    }

    func testDisabledExposureTrackingAdmitsAndWritesNothing() {
        let client = makeClient(trackExposures: false)

        XCTAssertEqual(client.admitSnapshotExposure(key: "flag", assignment: assignment(), context: subject, sendToDatadog: true), .admitted)
        XCTAssertEqual(client.admitSnapshotExposure(key: "flag", assignment: assignment(), context: subject, sendToDatadog: true), .duplicate)
        XCTAssertEqual(exposures.count, 0)
    }

    func testNativeEvaluationsAndAdmissionsShareTheCache() {
        repository.flagsData = FlagsData(flags: ["flag": assignment()], context: subject, date: Date(), observeFullEvaluationData: false)
        let client = makeClient()

        XCTAssertTrue(client.getBooleanValue(key: "flag", defaultValue: false))
        XCTAssertEqual(exposures.count, 1)
        XCTAssertEqual(client.admitSnapshotExposure(key: "flag", assignment: assignment(), context: subject, sendToDatadog: true), .duplicate)
        XCTAssertEqual(exposures.count, 1)
    }

    func testConcurrentMatchingCallsAdmitOnce() {
        for round in 0..<100 {
            let featureScope = FeatureScopeMock()
            let client = FlagsClient(
                repository: FlagsRepositoryMock(),
                exposureLogger: ExposureLogger(dateProvider: DateProviderMock(), featureScope: featureScope),
                evaluationLogger: NOPEvaluationLogger(),
                rumFlagEvaluationReporter: NOPRUMFlagEvaluationReporter(),
                trackingConsent: { .granted }
            )
            let supplied = assignment()
            let subject = subject
            let lock = NSLock()
            var decisions: [FlagSnapshotExposureDecision] = []
            DispatchQueue.concurrentPerform(iterations: 16) { _ in
                let decision = client.admitSnapshotExposure(key: "flag", assignment: supplied, context: subject, sendToDatadog: true)
                lock.lock()
                decisions.append(decision)
                lock.unlock()
            }
            XCTAssertEqual(decisions.filter { $0 == .admitted }.count, 1, "round \(round)")
            XCTAssertEqual(decisions.filter { $0 == .duplicate }.count, 15, "round \(round)")
            XCTAssertEqual(featureScope.eventsWritten.count, 1, "round \(round)")
        }
    }
}

final class TrackingConsentObserverTests: XCTestCase {
    func testItKeepsTheConsentOfTheLatestCoreContext() {
        let observer = TrackingConsentObserver()
        let core = PassthroughCoreMock()
        XCTAssertNil(observer.trackingConsent)

        XCTAssertFalse(observer.receive(message: .payload("other"), from: core))
        XCTAssertNil(observer.trackingConsent)

        XCTAssertTrue(observer.receive(message: .context(.mockWith(trackingConsent: .granted)), from: core))
        XCTAssertEqual(observer.trackingConsent, .granted)
        XCTAssertTrue(observer.receive(message: .context(.mockWith(trackingConsent: .notGranted)), from: core))
        XCTAssertEqual(observer.trackingConsent, .notGranted)
    }

    func testTheFeatureReceivesCoreMessagesThroughTheObserver() {
        let feature = FlagsFeature(configuration: .init(), featureScope: FeatureScopeMock(), core: FeatureRegistrationCoreMock())

        XCTAssertTrue((feature.messageReceiver as? TrackingConsentObserver) === feature.trackingConsentObserver)
    }
}
