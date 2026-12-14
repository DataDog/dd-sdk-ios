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

    func testTrackEvaluationsFalseSuppressesEveryNativeEarlyOutcome() {
        let context = FlagsEvaluationContext(targetingKey: "subject")

        func assertSuppressed(
            _ expectedError: FlagEvaluationError,
            repository: FlagsRepositoryMock,
            file: StaticString = #filePath,
            line: UInt = #line
        ) {
            let exposures = ExposureLoggerMock()
            let evaluations = EvaluationLoggerMock()
            let rum = RUMFlagEvaluationReporterMock()
            let client = FlagsClient(
                repository: repository,
                exposureLogger: exposures,
                evaluationLogger: evaluations,
                rumFlagEvaluationReporter: rum,
                configuration: .init(trackEvaluations: false)
            )

            let details = client.getStringDetails(key: "flag", defaultValue: "default")

            XCTAssertEqual(details.error, expectedError, file: file, line: line)
            XCTAssertTrue(evaluations.logEvaluationCalls.isEmpty, file: file, line: line)
            XCTAssertTrue(rum.sendFlagEvaluationCalls.isEmpty, file: file, line: line)
            XCTAssertTrue(exposures.logExposureCalls.isEmpty, file: file, line: line)
        }

        let general = FlagsRepositoryMock()
        general.evaluationError = .general
        general.requestedContext = context
        assertSuppressed(.general, repository: general)

        let invalidContext = FlagsRepositoryMock()
        invalidContext.evaluationError = .invalidContext
        invalidContext.requestedContext = context
        assertSuppressed(.invalidContext, repository: invalidContext)

        assertSuppressed(.providerNotReady, repository: FlagsRepositoryMock())

        let parseError = FlagsRepositoryMock(flagsData: .init(flags: [:], context: context, date: .mockAny()))
        parseError.evaluationError = .parseError
        assertSuppressed(.parseError, repository: parseError)

        assertSuppressed(
            .flagNotFound,
            repository: FlagsRepositoryMock(flagsData: .init(flags: [:], context: context, date: .mockAny()))
        )
        assertSuppressed(
            .typeMismatch,
            repository: FlagsRepositoryMock(flagsData: .init(
                flags: ["flag": .mockAnyBoolean()],
                context: context,
                date: .mockAny()
            ))
        )
    }

    func testNativeRUMAdmissionFollowsEvaluationPolicy() {
        let cases: [(TelemetryDetailLevel, Bool, Bool, Bool)] = [
            (.none, false, false, false),
            (.anonymous, false, true, true),
            (.pseudonymous, false, false, true),
            (.full, true, false, true)
        ]

        for (expectedPolicy, observeFullEvaluationData, optedOut, expectedRUM) in cases {
            let context = FlagsEvaluationContext(
                targetingKey: "subject",
                attributes: ["dd_evaluation_telemetry_opt_out": .bool(optedOut)]
            )
            let evaluations = EvaluationLoggerMock()
            let rum = RUMFlagEvaluationReporterMock()
            let client = FlagsClient(
                repository: FlagsRepositoryMock(flagsData: .init(
                    flags: ["flag": .mockAnyBoolean()],
                    context: context,
                    date: .mockAny(),
                    observeFullEvaluationData: observeFullEvaluationData
                )),
                exposureLogger: ExposureLoggerMock(),
                evaluationLogger: evaluations,
                rumFlagEvaluationReporter: rum,
                configuration: .init(
                    enableEvaluationTelemetryOptOutParameter: true,
                    trackExposures: false,
                    trackEvaluations: expectedPolicy != .none
                )
            )

            _ = client.getBooleanDetails(key: "flag", defaultValue: false)

            XCTAssertEqual(evaluations.logEvaluationCalls.count, expectedPolicy == .none ? 0 : 1, expectedPolicy.rawValue)
            XCTAssertEqual(rum.sendFlagEvaluationCalls.count, expectedRUM ? 1 : 0, expectedPolicy.rawValue)
        }
    }

    func testDependentAssignmentsEmitOrderedTelemetryAndOnlySelectedAncestorSideEffects() {
        let fixture = makeTelemetryFixture(enabled: false)
        var root = FlagAssignment(
            allocationKey: "root-allocation",
            variationKey: "root-variant",
            variation: .boolean(true),
            reason: "TARGETING_MATCH",
            doLog: true
        )
        root.dependencyEvaluations = [
            .success(flagKey: "selected-parent", isPresentInAssignment: true),
            .success(flagKey: "reached-parent", isPresentInAssignment: false),
        ]
        fixture.repository.flagsData = FlagsData(
            flags: [
                "root": root,
                "selected-parent": .init(
                    allocationKey: "selected-allocation",
                    variationKey: "selected-variant",
                    variation: .string("on"),
                    reason: "TARGETING_MATCH",
                    doLog: true
                ),
                "reached-parent": .init(
                    allocationKey: "reached-allocation",
                    variationKey: "reached-variant",
                    variation: .string("off"),
                    reason: "DEFAULT",
                    doLog: true
                ),
            ],
            context: telemetryContext(nil),
            date: .mockAny(),
            observeFullEvaluationData: true
        )

        let details = fixture.client.getDetails(key: "root", defaultValue: false)

        XCTAssertTrue(details.value)
        XCTAssertNil(details.error)
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.map(\.flagKey), ["selected-parent", "reached-parent", "root"])
        XCTAssertEqual(fixture.exposures.logExposureCalls.map(\.flagKey), ["selected-parent", "root"])
        XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.map(\.0), ["selected-parent", "reached-parent", "root"])
    }

    func testDependentRootErrorReturnsCallerDefaultWithoutAncestorExposureOrRUM() {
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
            context: telemetryContext(nil),
            date: .mockAny(),
            flagEvaluationErrors: [
                "root": .init(
                    dependencyEvaluations: [
                        .success(flagKey: "parent", isPresentInAssignment: true),
                        .failure(flagKey: "missing", errorCode: "FLAG_NOT_FOUND", errorMessage: nil),
                    ]
                ),
            ]
        )

        let details = fixture.client.getDetails(key: "root", defaultValue: "fallback")

        XCTAssertEqual(details.value, "fallback")
        XCTAssertEqual(details.error, .general)
        XCTAssertEqual(details.reason, "ERROR")
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.map(\.flagKey), ["parent", "missing", "root"])
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.map(\.error), [nil, "FLAG_NOT_FOUND", "GENERAL"])
        XCTAssertTrue(fixture.exposures.logExposureCalls.isEmpty)
        XCTAssertTrue(fixture.rum.sendFlagEvaluationCalls.isEmpty)
    }

    func testDependentRootTypeMismatchDoesNotEmitAncestorExposureOrRUM() {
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
        XCTAssertTrue(fixture.rum.sendFlagEvaluationCalls.isEmpty)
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
        XCTAssertEqual(details.reason, "ERROR")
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
        XCTAssertEqual(fixture.scope.eventsWritten(ofType: FlagEvaluationEvent.self).count, 1)
        XCTAssertNil(fixture.scope.eventsWritten(ofType: FlagEvaluationEvent.self).first?.targetingKey)
        XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.count, 1)
        XCTAssertEqual(fixture.exposures.logExposureCalls.count, 1)

        fixture.complete(1, .success(()))
        XCTAssertTrue(fixture.client.getBooleanValue(key: "flag", defaultValue: false))
        fixture.aggregator.sendEvaluations()
        XCTAssertEqual(fixture.scope.eventsWritten(ofType: FlagEvaluationEvent.self).count, 2)
        XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.count, 2)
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

        // Finish both refreshes before the fixture is released. Leaving their callbacks in flight can
        // race the next watchOS test process while this local repository is being torn down.
        fixture.complete(1, .success(()))
        fixture.complete(2, .success(()))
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
        XCTAssertEqual(fixture.scope.eventsWritten(ofType: FlagEvaluationEvent.self).count, 1)
        XCTAssertNil(fixture.scope.eventsWritten(ofType: FlagEvaluationEvent.self).first?.targetingKey)
        XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.count, 1)
        XCTAssertEqual(fixture.exposures.logExposureCalls.count, 1)
    }

    func testNewSubjectOptOutMakesPreviouslyAllowedAssignmentsAnonymousImmediately() {
        let fixture = makeSubjectTransitionFixture()
        fixture.client.setEvaluationContext(telemetryContext(.bool(false), subject: "A")) { _ in }
        fixture.complete(0, .success(()))

        fixture.client.setEvaluationContext(telemetryContext(.bool(true), subject: "B")) { _ in }
        XCTAssertTrue(fixture.client.getBooleanValue(key: "flag", defaultValue: false))
        fixture.aggregator.sendEvaluations()
        XCTAssertEqual(fixture.scope.eventsWritten(ofType: FlagEvaluationEvent.self).count, 1)
        XCTAssertNil(fixture.scope.eventsWritten(ofType: FlagEvaluationEvent.self).first?.targetingKey)
        XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.count, 1)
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
        let anonymous = fixture.scope.eventsWritten(ofType: FlagEvaluationEvent.self)
        XCTAssertEqual(anonymous.count, 1)
        XCTAssertEqual(anonymous.first?.evaluationCount, 3)
        XCTAssertNil(anonymous.first?.targetingKey)
        XCTAssertNil(anonymous.first?.context)
        XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.count, 3)
        XCTAssertEqual(fixture.exposures.logExposureCalls.count, 3)
        XCTAssertTrue(fixture.exposures.logExposureCalls.allSatisfy { $0.context.targetingKey == "A" })

        fixture.complete(1, .success(()))
        XCTAssertTrue(fixture.client.getBooleanValue(key: "flag", defaultValue: false))
        fixture.aggregator.sendEvaluations()
        XCTAssertEqual(fixture.scope.eventsWritten(ofType: FlagEvaluationEvent.self).count, 2)
        XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.count, 4)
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
        let pending = ReadWriteLock(wrappedValue: [(Result<FlagAssignmentsResponse, FlagsError>) -> Void]())
        let fetcher = FlagAssignmentsFetcherMock { _, completion in
            pending.mutate { $0.append(completion) }
        }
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
            let completions = pending.wrappedValue
            guard completions.indices.contains(index) else {
                XCTFail("Missing pending assignment response at index \(index)")
                return
            }
            completions[index](result.map {
                FlagAssignmentsResponse(
                    flags: flags,
                    obfuscation: obfuscation,
                    observeFullEvaluationData: true
                )
            })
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
                let optedOut = enabled && value == .bool(true)
                XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, 1, "enabled=\(enabled), value=\(String(describing: value))")
                XCTAssertEqual(fixture.evaluations.logEvaluationCalls.first?.context, optedOut ? .empty : context)
                XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.count, 1)
                XCTAssertEqual(fixture.exposures.logExposureCalls.count, 1)
                XCTAssertEqual(fixture.repository.context?.attributes["dd_evaluation_telemetry_opt_out"], value)
                XCTAssertEqual(fixture.exposures.logExposureCalls.first?.context.attributes["dd_evaluation_telemetry_opt_out"], value)
            }
        }
    }

    func testOptOutMakesAllEvaluationErrorsAndDefaultsAnonymous() {
        let fixture = makeTelemetryFixture(enabled: true)
        fixture.client.setEvaluationContext(telemetryContext(.bool(true))) { _ in }
        XCTAssertEqual(fixture.client.getDetails(key: "missing", defaultValue: false).error, .flagNotFound)
        XCTAssertEqual(fixture.client.getDetails(key: "flag", defaultValue: "fallback").error, .typeMismatch)
        fixture.repository.flagsData = nil
        XCTAssertEqual(fixture.client.getDetails(key: "flag", defaultValue: false).error, .providerNotReady)
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.map(\.error), ["FLAG_NOT_FOUND", "TYPE_MISMATCH", "PROVIDER_NOT_READY"])
        XCTAssertTrue(fixture.evaluations.logEvaluationCalls.allSatisfy { $0.context == .empty })
        XCTAssertTrue(fixture.evaluations.logEvaluationCalls.allSatisfy { !$0.assignment.observeFullEvaluationData })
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
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, 1)
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.first?.context, .empty)
        fixture.client.setEvaluationContext(telemetryContext(.bool(false))) { _ in completed += 1 }
        _ = fixture.client.getDetails(key: "flag", defaultValue: false)
        XCTAssertEqual(completed, 2)
        XCTAssertEqual(requested.count, 3)
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, 2)
        XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.count, 2)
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
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, 1)

        fixture.repository.flagsData = telemetryFlagsData(context: pending[0].0)
        pending[0].1(.success(()))
        XCTAssertTrue(fixture.client.getDetails(key: "flag", defaultValue: false).value)
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, 2)

        pending[1].1(.failure(.invalidResponse))
        XCTAssertTrue(completed)
        XCTAssertTrue(fixture.client.getDetails(key: "flag", defaultValue: false).value)
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, 3)

        fixture.client.setEvaluationContext(telemetryContext(.bool(true), subject: "other-user")) { _ in }
        XCTAssertEqual(pending.count, 3)
        fixture.repository.flagsData = nil
        pending[2].1(.failure(.invalidResponse))
        XCTAssertEqual(fixture.client.getDetails(key: "flag", defaultValue: false).error, .providerNotReady)
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, 4)
        fixture.client.setEvaluationContext(telemetryContext(.bool(false), subject: "other-user")) { _ in }
        XCTAssertEqual(pending.count, 4)
        _ = fixture.client.getDetails(key: "flag", defaultValue: false)
        XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, 5)
    }

    func testTelemetryPolicyIsIndependentAcrossClientsAndCachedAssignments() {
        let optedOut = makeTelemetryFixture(enabled: true)
        let normal = makeTelemetryFixture(enabled: true)
        optedOut.repository.flagsData?.flags["flag"]?.reason = "CACHED"
        optedOut.client.setEvaluationContext(telemetryContext(.bool(true))) { _ in }
        normal.client.setEvaluationContext(telemetryContext(.bool(false))) { _ in }
        XCTAssertEqual(optedOut.client.getDetails(key: "flag", defaultValue: false).reason, "CACHED")
        XCTAssertTrue(normal.client.getDetails(key: "flag", defaultValue: false).value)
        XCTAssertEqual(optedOut.evaluations.logEvaluationCalls.count, 1)
        XCTAssertEqual(optedOut.evaluations.logEvaluationCalls.first?.context, .empty)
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
            XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, 2)
            XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.count, 2)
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
                XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, 3)
                XCTAssertTrue(fixture.evaluations.logEvaluationCalls.allSatisfy {
                    $0.assignment.observeFullEvaluationData == (enabled ? false : consent)
                })
                XCTAssertTrue(fixture.evaluations.logEvaluationCalls.allSatisfy {
                    $0.context == (enabled ? .empty : telemetryContext(.bool(true)))
                })
                XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.count, 1)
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
                    XCTAssertEqual(event.runtimeDefaultUsed, scenario.error == nil ? nil : true)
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
            XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, 1)
            XCTAssertEqual(fixture.exposures.logExposureCalls.count, 1)
            fixture.repository.setEvaluationContextStub = { _, _ in }
            fixture.client.setEvaluationContext(telemetryContext(.bool(false))) { _ in }
            XCTAssertTrue(fixture.client.getDetails(key: "flag", defaultValue: false).value)
            XCTAssertEqual(fixture.evaluations.logEvaluationCalls.count, 2)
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
            date: .mockAny(),
            observeFullEvaluationData: true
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

    func testExistingNamedClientReportsIgnoredTrackingOptions() {
        let printFunction = PrintFunctionSpy()
        consolePrint = printFunction.print
        defer { consolePrint = { message, _ in print(message) } }
        let core = FeatureRegistrationCoreMock()
        Flags.enable(in: core)
        let original = FlagsClient.create(name: "existing", in: core)
        let duplicate = FlagsClient.create(configuration: .init(trackExposures: false), name: "existing", in: core)
        XCTAssertIdentical(original, duplicate)
        XCTAssertEqual(
            printFunction.printedMessages,
            [
                "🔥 Datadog SDK usage error: Attempted to create a `FlagsClient` named 'existing' with `trackExposures: false` and `trackEvaluations: true`, but one already exists with `trackExposures: true` and `trackEvaluations: true`. The existing client will be used, and new configuration will be ignored."
            ]
        )
    }

    func testExistingNamedClientReportsIgnoredEvaluationTrackingOption() {
        let printFunction = PrintFunctionSpy()
        consolePrint = printFunction.print
        defer { consolePrint = { message, _ in print(message) } }
        let core = FeatureRegistrationCoreMock()
        Flags.enable(in: core)
        let original = FlagsClient.create(name: "existing", in: core)
        let duplicate = FlagsClient.create(configuration: .init(trackEvaluations: false), name: "existing", in: core)
        XCTAssertIdentical(original, duplicate)
        XCTAssertEqual(
            printFunction.printedMessages,
            [
                "🔥 Datadog SDK usage error: Attempted to create a `FlagsClient` named 'existing' with `trackExposures: true` and `trackEvaluations: false`, but one already exists with `trackExposures: true` and `trackEvaluations: true`. The existing client will be used, and new configuration will be ignored."
            ]
        )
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
                    date: .mockAny(),
                    observeFullEvaluationData: true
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

    func testIncompleteDependentResponseFailsClosed() throws {
        // Given
        let responseJSON = """
        {
          "data": {
            "type": "precomputed-assignments",
            "attributes": {
              "observeFullEvaluationData": true,
              "flags": {
                "root-flag": {
                  "allocationKey": "root-allocation",
                  "variationKey": "root-variant",
                  "variationType": "boolean",
                  "variationValue": true,
                  "doLog": true,
                  "reason": "TARGETING_MATCH",
                  "dependencyEvaluations": [{
                    "flagKey": "Eb_cST-0-FZKdvcpKLHbDDG_CX2hK4Xfrw7h5o-47Gp6GyFntOGTZO3wmLg",
                    "isPresentInAssignment": true
                  }]
                }
              },
              "flagEvaluationErrors": {
                "failed-flag": {
                  "reason": "ERROR",
                  "errorCode": "GENERAL",
                  "dependencyEvaluations": [{
                    "flagKey": "Eb_cST-0-FZKdvcpKLHbDDG_CX2hK4Xfrw7h5o-47Gp6GyFntOGTZO3wmLg",
                    "isPresentInAssignment": true
                  }]
                }
              }
            }
          }
        }
        """
        let response = try JSONDecoder().decode(FlagAssignmentsResponse.self, from: Data(responseJSON.utf8))
        let exposureLogger = ExposureLoggerMock()
        let evaluationLogger = EvaluationLoggerMock()
        let rumReporter = RUMFlagEvaluationReporterMock()
        let client = FlagsClient(
            repository: FlagsRepositoryMock(
                flagsData: .init(
                    flags: response.flags,
                    context: .mockAny(),
                    date: .mockAny(),
                    observeFullEvaluationData: response.observeFullEvaluationData
                )
            ),
            exposureLogger: exposureLogger,
            evaluationLogger: evaluationLogger,
            rumFlagEvaluationReporter: rumReporter
        )

        // When
        let details = client.getBooleanDetails(key: "root-flag", defaultValue: false)

        // Then
        XCTAssertFalse(details.value)
        XCTAssertEqual(details.error, .general)
        XCTAssertNil(details.variant)
        XCTAssertEqual(response.failedFlags, [:])
        XCTAssertTrue(exposureLogger.logExposureCalls.isEmpty)
        XCTAssertEqual(evaluationLogger.logEvaluationCalls.map(\.error), ["PARSE_ERROR"])
        XCTAssertTrue(rumReporter.sendFlagEvaluationCalls.isEmpty)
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
                    date: .mockAny(),
                    observeFullEvaluationData: true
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

    func testPseudonymousPolicyTracksRUMAndOtherTelemetry() {
        let exposures = ExposureLoggerMock()
        let evaluations = EvaluationLoggerMock()
        let rum = RUMFlagEvaluationReporterMock()
        let client = FlagsClient(
            repository: FlagsRepositoryMock(flagsData: .init(
                flags: ["flag": .mockAnyBoolean(doLog: true)],
                context: .mockAny(),
                date: .mockAny()
            )),
            exposureLogger: exposures,
            evaluationLogger: evaluations,
            rumFlagEvaluationReporter: rum
        )

        _ = client.getBooleanValue(key: "flag", defaultValue: false)

        XCTAssertEqual(evaluations.logEvaluationCalls.count, 1)
        XCTAssertEqual(exposures.logExposureCalls.count, 1)
        XCTAssertEqual(rum.sendFlagEvaluationCalls.map { $0.0 }, ["flag"])
    }

    func testExposureTrackingDisabled() throws {
        // Given
        let initialState = FlagsData(
            flags: ["test": .mockAnyString()],
            context: .mockAny(),
            date: .mockAny(),
            observeFullEvaluationData: true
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
            date: .mockAny(),
            observeFullEvaluationData: true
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

    // MARK: - Per-client tracking

    private static let cachedAssignment = FlagAssignment(
        allocationKey: "allocation",
        variationKey: "variant",
        variation: .string("cached"),
        reason: "TARGETING_MATCH",
        doLog: true
    )

    private func coreWithCachedFlags(
        forClientsNamed names: [String],
        messageReceiver: FeatureMessageReceiver
    ) throws -> SingleFeatureCoreMock<FlagsFeature> {
        let data = try JSONEncoder().encode(
            FlagsData(
                flags: ["test": Self.cachedAssignment],
                context: FlagsEvaluationContext(targetingKey: "subject"),
                date: .mockAny(),
                observeFullEvaluationData: true
            )
        )
        return SingleFeatureCoreMock<FlagsFeature>(
            dataStore: DataStoreMock(
                storage: Dictionary(uniqueKeysWithValues: names.map { ($0, DataStoreValueResult.value(data, dataStoreDefaultKeyVersion)) })
            ),
            messageReceiver: messageReceiver
        )
    }

    func testStaleAfterReachesTheClientAndTracksStaleEvaluations() throws {
        // Given
        let messageReceiver = FeatureMessageReceiverMock()
        let core = try coreWithCachedFlags(forClientsNamed: ["client"], messageReceiver: messageReceiver)
        Flags.enable(with: Flags.Configuration(staleAfter: 0), in: core)
        let client = FlagsClient.create(name: "client", in: core)

        // When
        let details = client.getDetails(key: "test", defaultValue: "default")

        // Then
        XCTAssertNil(details.error)
        XCTAssertEqual(details.value, "cached")
        XCTAssertEqual(details.reason, "STALE")
        XCTAssertEqual(core.events(ofType: ExposureEvent.self).count, 1)
        XCTAssertEqual(messageReceiver.messages.filter(\.isRUMMessage).count, 1)
    }

    func testExpireAfterReachesTheClient() throws {
        // Given
        let core = try coreWithCachedFlags(forClientsNamed: ["client"], messageReceiver: FeatureMessageReceiverMock())
        Flags.enable(with: Flags.Configuration(expireAfter: 0), in: core)
        let client = FlagsClient.create(name: "client", in: core)

        // When
        let details = client.getDetails(key: "test", defaultValue: "default")

        // Then
        XCTAssertEqual(details.value, "default")
        XCTAssertEqual(details.error, .providerNotReady)
    }

    func testClientTrackingConfigurationDefaultsToEnabled() {
        let configurations: [FlagsClient.Configuration] = [
            .init(),
            .init(enableEvaluationTelemetryOptOutParameter: true),
            .init(enableEvaluationTelemetryOptOutParameter: true, experimentationOptOutMode: .immediate),
            .init(experimentationOptOutMode: .futureExperimentsOnly)
        ]
        for configuration in configurations {
            XCTAssertTrue(configuration.trackExposures)
            XCTAssertTrue(configuration.trackEvaluations)
        }
    }

    func testClientTrackingOptionsControlExposuresAndRUMWithoutChangingValues() throws {
        for trackExposures in [false, true] {
            for trackEvaluations in [false, true] {
                // Given
                let messageReceiver = FeatureMessageReceiverMock()
                let core = try coreWithCachedFlags(forClientsNamed: ["client"], messageReceiver: messageReceiver)
                Flags.enable(in: core)
                let client = FlagsClient.create(
                    configuration: .init(trackExposures: trackExposures, trackEvaluations: trackEvaluations),
                    name: "client",
                    in: core
                )

                // When
                let details = client.getDetails(key: "test", defaultValue: "default")

                // Then
                let configuration = "trackExposures=\(trackExposures), trackEvaluations=\(trackEvaluations)"
                XCTAssertNil(details.error, configuration)
                XCTAssertEqual(details.value, "cached", configuration)
                XCTAssertEqual(details.variant, "variant", configuration)
                XCTAssertEqual(details.allocationKey, "allocation", configuration)
                XCTAssertEqual(core.events(ofType: ExposureEvent.self).count, trackExposures ? 1 : 0, configuration)
                XCTAssertEqual(messageReceiver.messages.filter(\.isRUMMessage).count, trackEvaluations ? 1 : 0, configuration)
            }
        }
    }

    func testClientTrackingOptionsControlEvaluationEvents() throws {
        for trackExposures in [false, true] {
            for trackEvaluations in [false, true] {
                // Given
                let core = DatadogCoreProxy(context: .mockWith(trackingConsent: .granted))
                defer { XCTAssertNoThrow(try core.flushAndTearDown()) }

                Flags.enable(in: core)
                let client = try XCTUnwrap(
                    FlagsClient.create(
                        configuration: .init(trackExposures: trackExposures, trackEvaluations: trackEvaluations),
                        name: "client",
                        in: core
                    ) as? FlagsClientInternal
                )
                let context = FlagsEvaluationContext(targetingKey: "subject")

                // When
                client.sendFlagEvaluation(key: "flag", assignment: .mockAnyBoolean(doLog: true), context: context)
                client.sendFlagEvaluationEvent(key: "missing", assignment: nil, context: context, errorCode: "FLAG_NOT_FOUND")
                core.get(feature: FlagsFeature.self)?.flush()

                // Then
                let configuration = "trackExposures=\(trackExposures), trackEvaluations=\(trackEvaluations)"
                let exposures = core.waitAndReturnEvents(ofFeature: FlagsFeature.name, ofType: ExposureEvent.self)
                let evaluations = core.waitAndReturnEvents(ofFeature: FlagsEvaluationFeature.name, ofType: FlagEvaluationEvent.self)
                XCTAssertEqual(exposures.count, trackExposures ? 1 : 0, configuration)
                XCTAssertEqual(evaluations.count, trackEvaluations ? 2 : 0, configuration)
            }
        }
    }

    func testClientWithoutExposuresDoesNotSuppressLaterExposureFromDefaultClient() throws {
        // Given
        let core = try coreWithCachedFlags(
            forClientsNamed: [FlagsClient.defaultName, "peek"],
            messageReceiver: FeatureMessageReceiverMock()
        )
        Flags.enable(in: core)
        let peekClient = FlagsClient.create(
            configuration: .init(trackExposures: false, trackEvaluations: false),
            name: "peek",
            in: core
        )
        let defaultClient = FlagsClient.create(in: core)

        // When
        let peeked = peekClient.getDetails(key: "test", defaultValue: "default")
        XCTAssertTrue(core.events(ofType: ExposureEvent.self).isEmpty, "Peeking must not log an exposure")
        let recorded = defaultClient.getDetails(key: "test", defaultValue: "default")
        _ = defaultClient.getDetails(key: "test", defaultValue: "default")

        // Then
        XCTAssertEqual(peeked, recorded)
        let exposures = core.events(ofType: ExposureEvent.self)
        XCTAssertEqual(exposures.count, 1, "The default client logs the exposure once, unaffected by the earlier peek")
        XCTAssertEqual(exposures.first?.flag.key, "test")
        XCTAssertEqual(exposures.first?.subject.id, "subject")
        XCTAssertEqual(exposures.first?.variant.key, "variant")
    }

    func testClientTrackingOptionsCannotReenableSDKWideExposuresOrRUM() throws {
        let sdkConfigurations: [(name: String, configuration: Flags.Configuration, exposures: Int, rumMessages: Int)] = [
            ("trackExposures=false", .init(trackExposures: false), 0, 1),
            ("rumIntegrationEnabled=false", .init(rumIntegrationEnabled: false), 1, 0)
        ]
        for (name, sdkConfiguration, expectedExposures, expectedRUMMessages) in sdkConfigurations {
            // Given
            let messageReceiver = FeatureMessageReceiverMock()
            let core = try coreWithCachedFlags(forClientsNamed: ["client"], messageReceiver: messageReceiver)
            Flags.enable(with: sdkConfiguration, in: core)
            let client = FlagsClient.create(
                configuration: .init(trackExposures: true, trackEvaluations: true),
                name: "client",
                in: core
            )

            // When
            let details = client.getDetails(key: "test", defaultValue: "default")

            // Then
            XCTAssertEqual(details.value, "cached", name)
            XCTAssertEqual(core.events(ofType: ExposureEvent.self).count, expectedExposures, name)
            XCTAssertEqual(messageReceiver.messages.filter(\.isRUMMessage).count, expectedRUMMessages, name)
        }
    }

    func testClientTrackingOptionsControlBridgeExposureAndRUMMethods() throws {
        for trackExposures in [false, true] {
            for trackEvaluations in [false, true] {
                // Given
                let messageReceiver = FeatureMessageReceiverMock()
                let core = try coreWithCachedFlags(forClientsNamed: ["client"], messageReceiver: messageReceiver)
                Flags.enable(in: core)
                let client = try XCTUnwrap(
                    FlagsClient.create(
                        configuration: .init(trackExposures: trackExposures, trackEvaluations: trackEvaluations),
                        name: "client",
                        in: core
                    ) as? FlagsClientInternal
                )
                let context = FlagsEvaluationContext(targetingKey: "subject")

                // When
                client.sendFlagExposure(key: "test", assignment: Self.cachedAssignment, context: context)
                client.sendFlagRUMEvaluation(key: "test", variant: "variant", context: context)

                // Then
                let configuration = "trackExposures=\(trackExposures), trackEvaluations=\(trackEvaluations)"
                XCTAssertEqual(core.events(ofType: ExposureEvent.self).count, trackExposures ? 1 : 0, configuration)
                XCTAssertEqual(messageReceiver.messages.filter(\.isRUMMessage).count, trackEvaluations ? 1 : 0, configuration)
            }
        }
    }

    func testClientTrackingOptionsCannotReenableSDKWideEvaluations() throws {
        // Given
        let core = DatadogCoreProxy(context: .mockWith(trackingConsent: .granted))
        defer { XCTAssertNoThrow(try core.flushAndTearDown()) }

        Flags.enable(with: .init(trackEvaluations: false), in: core)
        let client = try XCTUnwrap(
            FlagsClient.create(
                configuration: .init(trackExposures: true, trackEvaluations: true),
                name: "client",
                in: core
            ) as? FlagsClientInternal
        )
        let context = FlagsEvaluationContext(targetingKey: "subject")

        // When
        client.sendFlagEvaluation(key: "flag", assignment: .mockAnyBoolean(doLog: true), context: context)
        client.sendFlagEvaluationEvent(key: "missing", assignment: nil, context: context, errorCode: "FLAG_NOT_FOUND")
        core.get(feature: FlagsFeature.self)?.flush()

        // Then
        let exposures = core.waitAndReturnEvents(ofFeature: FlagsFeature.name, ofType: ExposureEvent.self)
        let evaluations = core.waitAndReturnEvents(ofFeature: FlagsEvaluationFeature.name, ofType: FlagEvaluationEvent.self)
        XCTAssertEqual(exposures.count, 1, "Exposure logging stays enabled")
        // The SDK-wide setting registers no evaluation feature, so this holds whatever the client asks for.
        XCTAssertNil(core.get(feature: FlagsEvaluationFeature.self))
        XCTAssertTrue(evaluations.isEmpty)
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

                XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.count, 1, configuration)
                XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.first?.0, "flag", configuration)
                XCTAssertEqual(fixture.rum.sendFlagEvaluationCalls.first?.1 as? String, "variant", configuration)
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
        var booleanAssignment = FlagAssignment(
            allocationKey: "alloc-1",
            variationKey: "var-1",
            variation: .boolean(true),
            reason: "TARGETING_MATCH",
            doLog: true
        )
        booleanAssignment.observeFullEvaluationData = true
        var stringAssignment = FlagAssignment(
            allocationKey: "alloc-2",
            variationKey: "var-2",
            variation: .string("test"),
            reason: "TARGETING_MATCH",
            doLog: true
        )
        stringAssignment.observeFullEvaluationData = true
        var integerAssignment = FlagAssignment(
            allocationKey: "alloc-3",
            variationKey: "var-3",
            variation: .integer(42),
            reason: "TARGETING_MATCH",
            doLog: true
        )
        integerAssignment.observeFullEvaluationData = true
        var doubleAssignment = FlagAssignment(
            allocationKey: "alloc-4",
            variationKey: "var-4",
            variation: .double(3.14),
            reason: "TARGETING_MATCH",
            doLog: true
        )
        doubleAssignment.observeFullEvaluationData = true
        var objectAssignment = FlagAssignment(
            allocationKey: "alloc-5",
            variationKey: "var-5",
            variation: .object(.dictionary(["key": .string("value")])),
            reason: "TARGETING_MATCH",
            doLog: true
        )
        objectAssignment.observeFullEvaluationData = true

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
        exposureLogger: any ExposureLogging = ExposureLoggerMock(),
        configuration: FlagsClient.Configuration = .init()
    ) -> FlagsClient {
        FlagsClient(
            repository: FlagsRepositoryMock(flagsData: flags.map { FlagsData(flags: $0, context: context, date: .mockAny()) }),
            exposureLogger: exposureLogger,
            evaluationLogger: EvaluationLoggerMock(),
            rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock(),
            configuration: configuration
        )
    }

    private func evaluate<T: Equatable & FlagValue>(_ client: FlagsClient, _ key: String, _ defaultValue: T) throws -> FlagDetailsWithExposure<T> {
        try XCTUnwrap(client.getDetailsWithExposure(key: key, defaultValue: defaultValue))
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

    func testDecisionCarriesTheVerdictAndHookFeatures() throws {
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
        XCTAssertTrue(repeated.exposure.isCacheHit)
        XCTAssertFalse(repeated.exposure.shouldSend)
        XCTAssertEqual(first.telemetry?.evaluationsPolicy, "PSEUDONYMOUS")
        XCTAssertEqual(first.telemetry?.exposuresPolicy, "FULL")
        XCTAssertEqual(first.telemetry?.valueType, "boolean")
        XCTAssertEqual(first.telemetry?.doLog, true)
        XCTAssertEqual(first.telemetry?.serialID, 7)
        XCTAssertEqual(first.telemetry?.exposureFeatures, ["cohort": .string("c")])
        XCTAssertEqual(first.telemetry?.evaluationFeatures, ["group": .double(2)])
    }

    func testClientTrackingControlsNarrowProviderTelemetryPolicy() throws {
        let client = makeClient(
            flags: ["flag": holdoutAssignment],
            configuration: .init(trackExposures: false, trackEvaluations: false)
        )

        let result = try evaluate(client, "flag", false)

        XCTAssertEqual(result.telemetry?.evaluationsPolicy, "NONE")
        XCTAssertEqual(result.telemetry?.exposuresPolicy, "NONE")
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

    func testBlankAllocationOrVariantIsNotAnExposureAndDatadogReceivesOnlyPresentIdentity() throws {
        for (allocationKey, variationKey) in [("", "on"), (" ", "on"), ("allocation", ""), ("allocation", "\t")] {
            let scope = FeatureScopeMock()
            var assignment = holdoutAssignment
            assignment.allocationKey = allocationKey
            assignment.variationKey = variationKey
            let client = makeClient(flags: ["flag": assignment], exposureLogger: ExposureLogger(dateProvider: DateProviderMock(), featureScope: scope))

            let result = try evaluate(client, "flag", false)

            XCTAssertFalse(result.exposure.isExposure, "\(allocationKey)/\(variationKey)")
            XCTAssertFalse(result.exposure.shouldSend, "\(allocationKey)/\(variationKey)")
            let hasAssignmentIdentity = !allocationKey.allSatisfy(\.isWhitespace)
                && !variationKey.allSatisfy(\.isWhitespace)
            XCTAssertEqual(
                scope.eventsWritten(ofType: ExposureEvent.self).count,
                hasAssignmentIdentity ? 1 : 0,
                "\(allocationKey)/\(variationKey)"
            )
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

        let result = try XCTUnwrap(client.getDetailsWithExposure(key: "flag", defaultValue: false))

        XCTAssertEqual(result.details.error, .invalidContext)
        XCTAssertEqual(result.exposure.targetingKey, "subject")
        XCTAssertFalse(result.exposure.isExposure)
    }

    func testConcurrentEvaluationsShareOneNewExposurePerSubjectAndFlag() {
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
                if let result = client.getDetailsWithExposure(key: key, defaultValue: false) {
                    decisions.record(key, result.exposure)
                }
            }

            let all = decisions.all
            XCTAssertEqual(all.count, 400, "round \(round)")
            for key in keys {
                XCTAssertEqual(all.filter { $0.key == key && $0.decision.shouldSend }.count, 1, "round \(round), flag \(key)")
            }
        }
    }

    func testFallbackClientReturnsNoDecision() {
        let fallback = FallbackFlagsClient(name: "fallback", core: FeatureRegistrationCoreMock())
        XCTAssertNil(fallback.getDetailsWithExposure(key: "flag", defaultValue: false))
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

    func testWithTrackExposuresDisabledDecisionsStayCorrectAndNothingIsSent() throws {
        let data = try JSONEncoder().encode(FlagsData(flags: ["flag": holdoutAssignment], context: context, date: .mockAny()))
        let core = SingleFeatureCoreMock<FlagsFeature>(
            dataStore: DataStoreMock(storage: [FlagsClient.defaultName: .value(data, dataStoreDefaultKeyVersion)])
        )
        Flags.enable(with: .init(trackExposures: false), in: core)
        let client = try XCTUnwrap(FlagsClient.create(in: core) as? FlagsClientInternal)

        let first = try XCTUnwrap(client.getDetailsWithExposure(key: "flag", defaultValue: false))
        let repeated = try XCTUnwrap(client.getDetailsWithExposure(key: "flag", defaultValue: false))

        XCTAssertEqual(core.events(ofType: ExposureEvent.self).count, 0)
        XCTAssertEqual([first.exposure.shouldSend, repeated.exposure.shouldSend], [true, false])
        XCTAssertEqual([first.exposure.isCacheHit, repeated.exposure.isCacheHit], [false, true])
    }

    func testWithClientTrackExposuresDisabledEvaluationsAreNotExposures() throws {
        let data = try JSONEncoder().encode(FlagsData(flags: ["flag": holdoutAssignment], context: context, date: .mockAny()))
        let core = SingleFeatureCoreMock<FlagsFeature>(
            dataStore: DataStoreMock(storage: [
                "peek": .value(data, dataStoreDefaultKeyVersion),
                FlagsClient.defaultName: .value(data, dataStoreDefaultKeyVersion),
            ])
        )
        Flags.enable(in: core)
        let peekClient = try XCTUnwrap(FlagsClient.create(configuration: .init(trackExposures: false), name: "peek", in: core) as? FlagsClientInternal)
        let defaultClient = try XCTUnwrap(FlagsClient.create(in: core) as? FlagsClientInternal)

        let peeks = try (0..<2).map { _ in try XCTUnwrap(peekClient.getDetailsWithExposure(key: "flag", defaultValue: false)) }
        let recorded = try XCTUnwrap(defaultClient.getDetailsWithExposure(key: "flag", defaultValue: false))

        // The provider's hook sees no exposure from the peek client, and the default client's exposure stays new.
        XCTAssertEqual(peeks.map(\.exposure.isExposure), [false, false])
        XCTAssertEqual(peeks.map(\.exposure.isCacheHit), [false, false])
        XCTAssertEqual(peeks.map(\.details.value), [recorded.details.value, recorded.details.value])
        XCTAssertTrue(recorded.exposure.isExposure)
        XCTAssertFalse(recorded.exposure.isCacheHit)
        XCTAssertEqual(core.events(ofType: ExposureEvent.self).count, 1)
    }

    func testWithTrackExposuresEnabledDatadogAndTheDecisionAgree() throws {
        let data = try JSONEncoder().encode(FlagsData(flags: ["flag": holdoutAssignment], context: context, date: .mockAny()))
        let core = SingleFeatureCoreMock<FlagsFeature>(
            dataStore: DataStoreMock(storage: [FlagsClient.defaultName: .value(data, dataStoreDefaultKeyVersion)])
        )
        Flags.enable(with: .init(), in: core)
        let client = try XCTUnwrap(FlagsClient.create(in: core) as? FlagsClientInternal)

        var newExposures = 0
        for _ in 0..<3 where try XCTUnwrap(client.getDetailsWithExposure(key: "flag", defaultValue: false)).exposure.shouldSend {
            newExposures += 1
        }

        let exposures = core.events(ofType: ExposureEvent.self)
        XCTAssertEqual(exposures.count, newExposures)
        XCTAssertEqual(exposures.count, 1)
        XCTAssertEqual(exposures.first?.features, ["cohort": .string("c")])
    }

    func testResolveDetailsDefersAllTelemetryUntilFinalObservation() throws {
        let exposures = ExposureLoggerMock()
        let evaluations = EvaluationLoggerMock()
        let rum = RUMFlagEvaluationReporterMock()
        let client = FlagsClient(
            repository: FlagsRepositoryMock(flagsData: FlagsData(flags: ["flag": holdoutAssignment], context: context, date: .mockAny())),
            exposureLogger: exposures,
            evaluationLogger: evaluations,
            rumFlagEvaluationReporter: rum
        )

        let result = try XCTUnwrap(client.resolveDetails(key: "flag", defaultValue: false))

        XCTAssertTrue(result.exposure.shouldSend)
        XCTAssertTrue(exposures.logExposureCalls.isEmpty)
        XCTAssertTrue(evaluations.logEvaluationCalls.isEmpty)
        XCTAssertTrue(rum.sendFlagEvaluationCalls.isEmpty)
    }

    func testDependentResolveProducesCompactEnvelopeAndFinalObservationEmitsParentsBeforeRoot() throws {
        var root = FlagAssignment(
            allocationKey: "root-allocation",
            variationKey: "root-on",
            variation: .boolean(true),
            reason: "TARGETING_MATCH",
            doLog: true,
            serialID: 12
        )
        root.dependencyEvaluations = [
            .success(flagKey: "parent", isPresentInAssignment: true),
            .success(flagKey: "reached", isPresentInAssignment: false),
        ]
        var parent = FlagAssignment(
            allocationKey: "parent-allocation",
            variationKey: "parent-on",
            variation: .string("on"),
            reason: "TARGETING_MATCH",
            doLog: true,
            serialID: 9_007_199_254_740_993
        )
        parent.features = [
            SplitFeature(key: "parent-exposure", value: .string("x"), destinations: ["EXPOSURE"]),
            SplitFeature(key: "parent-evaluation", value: .string("e"), destinations: ["EVALUATION"]),
            SplitFeature(key: "parent-number", value: .double(3), destinations: ["EVALUATION"]),
        ]
        let reached = FlagAssignment(
            allocationKey: "reached-allocation",
            variationKey: "reached-off",
            variation: .boolean(false),
            reason: "DEFAULT",
            doLog: true
        )
        let exposures = ExposureLoggerMock()
        let evaluations = EvaluationLoggerMock()
        let rum = RUMFlagEvaluationReporterMock()
        let client = FlagsClient(
            repository: FlagsRepositoryMock(flagsData: FlagsData(
                flags: ["root": root, "parent": parent, "reached": reached],
                context: context,
                date: .mockAny(),
                observeFullEvaluationData: true
            )),
            exposureLogger: exposures,
            evaluationLogger: evaluations,
            rumFlagEvaluationReporter: rum
        )

        let result = try XCTUnwrap(client.resolveDetails(key: "root", defaultValue: false))
        let telemetry = try XCTUnwrap(result.telemetry)
        let encoded = try XCTUnwrap(telemetry.extendedEvaluationDetails)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(encoded.utf8)) as? [String: Any])
        let parents = try XCTUnwrap(json["p"] as? [[String: Any]])

        XCTAssertEqual(json["v"] as? Int, 1)
        XCTAssertEqual(parents.map { $0["k"] as? String }, ["parent", "reached"])
        XCTAssertEqual((parents.first?["s"] as? NSNumber)?.int64Value, 9_007_199_254_740_993)
        XCTAssertEqual((parents.first?["f"] as? [String: Any])?["x"] as? [Int], [0])
        XCTAssertEqual((parents.first?["f"] as? [String: Any])?["e"] as? [Int], [1, 2])
        XCTAssertFalse(encoded.contains("parentEvaluations"))
        XCTAssertFalse(encoded.contains("flagKey"))
        XCTAssertFalse(encoded.contains("\n"))
        XCTAssertTrue(exposures.logExposureCalls.isEmpty)
        XCTAssertTrue(evaluations.logEvaluationCalls.isEmpty)
        XCTAssertTrue(rum.sendFlagEvaluationCalls.isEmpty)

        var metadata = result.details.flagMetadata
        metadata.merge(telemetry.flagMetadata) { _, telemetryValue in telemetryValue }
        for (key, value) in telemetry.exposureFeatures {
            metadata["__dd_exposure_feature.\(key)"] = value
        }
        for (key, value) in telemetry.evaluationFeatures {
            metadata["__dd_evaluation_feature.\(key)"] = value
        }
        client.observeEvaluation(
            FlagEvaluationObservation(
                flagKey: result.details.key,
                value: .bool(result.details.value),
                variant: result.details.variant,
                reason: result.details.reason ?? "DEFAULT",
                errorCode: result.details.error.map { _ in "GENERAL" },
                allocationKey: result.details.allocationKey,
                flagMetadata: metadata,
                valueType: telemetry.valueType,
                doLog: telemetry.doLog,
                serialID: telemetry.serialID,
                exposureCacheHit: result.exposure.isCacheHit,
                telemetryTargetingKey: result.exposure.targetingKey
            ),
            context: context
        )

        XCTAssertEqual(evaluations.logEvaluationCalls.map(\.flagKey), ["parent", "reached", "root"])
        XCTAssertEqual(exposures.logExposureCalls.map(\.flagKey), ["parent", "root"])
        XCTAssertEqual(rum.sendFlagEvaluationCalls.map(\.0), ["parent", "reached", "root"])
        XCTAssertTrue(evaluations.logEvaluationCalls.allSatisfy { $0.context == context })
        XCTAssertTrue(exposures.logExposureCalls.allSatisfy { $0.context == context })
        XCTAssertEqual(evaluations.logEvaluationCalls.first?.assignment.serialID, 9_007_199_254_740_993)
        XCTAssertEqual(
            exposures.logExposureCalls.first?.assignment.features.values(for: .exposure),
            ["parent-exposure": .string("x")]
        )
        XCTAssertEqual(
            evaluations.logEvaluationCalls.first?.assignment.features.values(for: .evaluation),
            ["parent-evaluation": .string("e"), "parent-number": .double(3)]
        )

        let replayedParent = try XCTUnwrap(evaluations.logEvaluationCalls.first?.assignment)
        var directlyEvaluatedParent = parent
        directlyEvaluatedParent.observeFullEvaluationData = true
        let scope = FeatureScopeMock()
        let aggregator = EvaluationAggregator(
            dateProvider: DateProviderMock(),
            featureScope: scope,
            flushInterval: 100
        )
        aggregator.recordEvaluation(
            for: "parent",
            assignment: directlyEvaluatedParent,
            evaluationContext: context,
            flagError: nil
        )
        aggregator.recordEvaluation(
            for: "parent",
            assignment: replayedParent,
            evaluationContext: context,
            flagError: nil
        )
        aggregator.sendEvaluations()
        let parentEvents = scope.eventsWritten(ofType: FlagEvaluationEvent.self)
        XCTAssertEqual(parentEvents.count, 1)
        XCTAssertEqual(parentEvents.first?.evaluationCount, 2)
        XCTAssertEqual(
            parentEvents.first?.features,
            ["parent-evaluation": .string("e"), "parent-number": .double(3)]
        )
    }

    func testMalformedDependencyResolveCarriesParseErrorThroughFinalObservation() throws {
        var root = holdoutAssignment
        root.dependencyEvaluations = [.success(flagKey: "missing", isPresentInAssignment: true)]
        let evaluations = EvaluationLoggerMock()
        let client = FlagsClient(
            repository: FlagsRepositoryMock(flagsData: FlagsData(
                flags: ["root": root],
                context: context,
                date: .mockAny()
            )),
            exposureLogger: ExposureLoggerMock(),
            evaluationLogger: evaluations,
            rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
        )

        let result = try XCTUnwrap(client.resolveDetails(key: "root", defaultValue: false))
        let telemetry = try XCTUnwrap(result.telemetry)
        XCTAssertEqual(result.details.error, .general)
        XCTAssertEqual(telemetry.telemetryErrorCode, "PARSE_ERROR")

        client.observeEvaluation(
            FlagEvaluationObservation(
                flagKey: result.details.key,
                value: .bool(result.details.value),
                variant: result.details.variant,
                reason: result.details.reason ?? "ERROR",
                errorCode: telemetry.telemetryErrorCode,
                allocationKey: result.details.allocationKey,
                flagMetadata: telemetry.flagMetadata,
                valueType: telemetry.valueType,
                doLog: telemetry.doLog,
                serialID: telemetry.serialID,
                exposureCacheHit: telemetry.exposureCacheHit
            ),
            context: context
        )

        XCTAssertEqual(evaluations.logEvaluationCalls.map(\.error), ["PARSE_ERROR"])
    }

    func testOversizedParentEnvelopeDoesNotConsumeParentExposureVerdict() throws {
        var root = holdoutAssignment
        root.dependencyEvaluations = (0..<65).map {
            .success(flagKey: "parent-\($0)", isPresentInAssignment: true)
        }
        let parents = Dictionary(uniqueKeysWithValues: (0..<65).map { ("parent-\($0)", holdoutAssignment) })
        let scope = FeatureScopeMock()
        let client = FlagsClient(
            repository: FlagsRepositoryMock(flagsData: FlagsData(
                flags: parents.merging(["root": root]) { _, root in root },
                context: context,
                date: .mockAny()
            )),
            exposureLogger: ExposureLogger(dateProvider: DateProviderMock(), featureScope: scope),
            evaluationLogger: EvaluationLoggerMock(),
            rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
        )

        let rootResult = try XCTUnwrap(client.resolveDetails(key: "root", defaultValue: false))
        let parentResult = try XCTUnwrap(client.resolveDetails(key: "parent-0", defaultValue: false))

        XCTAssertNil(rootResult.telemetry?.extendedEvaluationDetails)
        XCTAssertTrue(parentResult.exposure.shouldSend)
    }

    func testRootWithoutAssignmentIdentityDoesNotConsumeParentExposureVerdict() throws {
        let invalidIdentities = [
            (allocationKey: "", variant: "variant"),
            (allocationKey: "allocation", variant: ""),
            (allocationKey: " ", variant: "variant"),
            (allocationKey: "allocation", variant: "\t"),
        ]
        for identity in invalidIdentities {
            var root = holdoutAssignment
            root.allocationKey = identity.allocationKey
            root.variationKey = identity.variant
            root.dependencyEvaluations = [.success(flagKey: "parent", isPresentInAssignment: true)]
            let scope = FeatureScopeMock()
            let rum = RUMFlagEvaluationReporterMock()
            let client = FlagsClient(
                repository: FlagsRepositoryMock(flagsData: FlagsData(
                    flags: ["root": root, "parent": holdoutAssignment],
                    context: context,
                    date: .mockAny()
                )),
                exposureLogger: ExposureLogger(dateProvider: DateProviderMock(), featureScope: scope),
                evaluationLogger: EvaluationLoggerMock(),
                rumFlagEvaluationReporter: rum
            )

            let rootResult = try XCTUnwrap(client.resolveDetails(key: "root", defaultValue: false))
            let encoded = try XCTUnwrap(rootResult.telemetry?.extendedEvaluationDetails)
            let decoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.decode(encoded))
            XCTAssertEqual(decoded.parentEvaluations.count, 1)
            let parent = try XCTUnwrap(decoded.parentEvaluations.first)
            XCTAssertNil(parent.exposureCacheHit)

            var metadata = rootResult.details.flagMetadata
            metadata.merge(rootResult.telemetry?.flagMetadata ?? [:]) { _, telemetryValue in telemetryValue }
            client.observeEvaluation(
                FlagEvaluationObservation(
                    flagKey: "root",
                    value: .bool(rootResult.details.value),
                    variant: rootResult.details.variant,
                    reason: rootResult.details.reason ?? "DEFAULT",
                    errorCode: nil,
                    allocationKey: rootResult.details.allocationKey,
                    flagMetadata: metadata,
                    valueType: rootResult.telemetry?.valueType,
                    doLog: rootResult.telemetry?.doLog ?? false,
                    serialID: rootResult.telemetry?.serialID,
                    exposureCacheHit: rootResult.telemetry?.exposureCacheHit
                ),
                context: context
            )
            XCTAssertTrue(scope.eventsWritten(ofType: ExposureEvent.self).isEmpty)
            XCTAssertTrue(rum.sendFlagEvaluationCalls.isEmpty)

            let parentResult = try XCTUnwrap(client.resolveDetails(key: "parent", defaultValue: false))
            XCTAssertTrue(parentResult.exposure.shouldSend)
        }
    }

    func testRootErrorDoesNotConsumeParentExposureVerdict() throws {
        var root = holdoutAssignment
        root.reason = "ERROR"
        root.dependencyEvaluations = [.success(flagKey: "parent", isPresentInAssignment: true)]
        let scope = FeatureScopeMock()
        let rum = RUMFlagEvaluationReporterMock()
        let client = FlagsClient(
            repository: FlagsRepositoryMock(flagsData: FlagsData(
                flags: ["root": root, "parent": holdoutAssignment],
                context: context,
                date: .mockAny()
            )),
            exposureLogger: ExposureLogger(dateProvider: DateProviderMock(), featureScope: scope),
            evaluationLogger: EvaluationLoggerMock(),
            rumFlagEvaluationReporter: rum
        )

        let rootResult = try XCTUnwrap(client.resolveDetails(key: "root", defaultValue: false))
        let encoded = try XCTUnwrap(rootResult.telemetry?.extendedEvaluationDetails)
        let decoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.decode(encoded))
        XCTAssertEqual(decoded.parentEvaluations.count, 1)
        XCTAssertNil(try XCTUnwrap(decoded.parentEvaluations.first).exposureCacheHit)
        XCTAssertTrue(scope.eventsWritten(ofType: ExposureEvent.self).isEmpty)
        XCTAssertTrue(rum.sendFlagEvaluationCalls.isEmpty)

        let parentResult = try XCTUnwrap(client.resolveDetails(key: "parent", defaultValue: false))
        XCTAssertTrue(parentResult.exposure.shouldSend)
    }

    func testParentErrorDoesNotConsumeExposureVerdict() throws {
        var root = holdoutAssignment
        root.dependencyEvaluations = [.success(flagKey: "parent", isPresentInAssignment: true)]
        var parent = holdoutAssignment
        parent.reason = "ERROR"
        let scope = FeatureScopeMock()
        let exposureLogger = ExposureLogger(dateProvider: DateProviderMock(), featureScope: scope)
        let rum = RUMFlagEvaluationReporterMock()
        let client = FlagsClient(
            repository: FlagsRepositoryMock(flagsData: FlagsData(
                flags: ["root": root, "parent": parent],
                context: context,
                date: .mockAny()
            )),
            exposureLogger: exposureLogger,
            evaluationLogger: EvaluationLoggerMock(),
            rumFlagEvaluationReporter: rum
        )

        let rootResult = try XCTUnwrap(client.resolveDetails(key: "root", defaultValue: false))
        let encoded = try XCTUnwrap(rootResult.telemetry?.extendedEvaluationDetails)
        let decoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.decode(encoded))
        XCTAssertEqual(decoded.parentEvaluations.count, 1)
        XCTAssertNil(try XCTUnwrap(decoded.parentEvaluations.first).exposureCacheHit)

        let refreshedClient = FlagsClient(
            repository: FlagsRepositoryMock(flagsData: FlagsData(
                flags: ["parent": holdoutAssignment],
                context: context,
                date: .mockAny()
            )),
            exposureLogger: exposureLogger,
            evaluationLogger: EvaluationLoggerMock(),
            rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
        )
        let parentResult = try XCTUnwrap(refreshedClient.resolveDetails(key: "parent", defaultValue: false))
        XCTAssertTrue(parentResult.exposure.shouldSend)
    }

    func testUnrepresentableParentNumberIsOmittedFromEnvelope() throws {
        var root = holdoutAssignment
        root.dependencyEvaluations = [.success(flagKey: "parent", isPresentInAssignment: true)]
        var parent = FlagAssignment(
            allocationKey: "parent-allocation",
            variationKey: "parent-variant",
            variation: .double(0),
            reason: "TARGETING_MATCH",
            doLog: false
        )
        parent.numericConversion = FlagNumericConversion("1e400")
        let client = makeClient(flags: ["root": root, "parent": parent])

        let result = try XCTUnwrap(client.resolveDetails(key: "root", defaultValue: false))
        let encoded = try XCTUnwrap(result.telemetry?.extendedEvaluationDetails)
        let decoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.decode(encoded))
        XCTAssertEqual(decoded.parentEvaluations.count, 1)
        let wireParent = try XCTUnwrap(decoded.parentEvaluations.first)

        XCTAssertNil(wireParent.value)
        XCTAssertEqual(wireParent.valueType, .double)
    }

    func testRootWithoutExposureIdentityHasNoCacheVerdictOrAdmission() throws {
        var assignment = holdoutAssignment
        assignment.allocationKey = ""
        let exposureLogger = ExposureLoggingSpy(wrapping: ExposureLogger(
            dateProvider: DateProviderMock(),
            featureScope: FeatureScopeMock()
        ))
        let client = makeClient(flags: ["flag": assignment], exposureLogger: exposureLogger)

        let invalid = try XCTUnwrap(client.resolveDetails(key: "flag", defaultValue: false))

        XCTAssertFalse(invalid.exposure.isExposure)
        XCTAssertNil(invalid.telemetry?.exposureCacheHit)
        XCTAssertTrue(exposureLogger.decisionCalls.isEmpty)

        let validClient = makeClient(flags: ["flag": holdoutAssignment], exposureLogger: exposureLogger)
        let valid = try XCTUnwrap(validClient.resolveDetails(key: "flag", defaultValue: false))

        XCTAssertTrue(valid.exposure.shouldSend)
        XCTAssertEqual(valid.telemetry?.exposureCacheHit, false)
        XCTAssertEqual(exposureLogger.decisionCalls.map(\.flagKey), ["flag"])
    }

    func testParentWithoutExposureIdentityHasNoCacheVerdictOrAdmission() throws {
        var root = holdoutAssignment
        root.dependencyEvaluations = [.success(flagKey: "parent", isPresentInAssignment: true)]
        var parent = holdoutAssignment
        parent.variationKey = ""
        let exposureLogger = ExposureLoggingSpy(wrapping: ExposureLogger(
            dateProvider: DateProviderMock(),
            featureScope: FeatureScopeMock()
        ))
        let client = makeClient(
            flags: ["root": root, "parent": parent],
            exposureLogger: exposureLogger
        )

        let rootResult = try XCTUnwrap(client.resolveDetails(key: "root", defaultValue: false))
        let encoded = try XCTUnwrap(rootResult.telemetry?.extendedEvaluationDetails)
        let decoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.decode(encoded))

        XCTAssertEqual(decoded.parentEvaluations.count, 1)
        XCTAssertNil(try XCTUnwrap(decoded.parentEvaluations.first).exposureCacheHit)
        XCTAssertEqual(exposureLogger.decisionCalls.map(\.flagKey), ["root"])

        let validClient = makeClient(flags: ["parent": holdoutAssignment], exposureLogger: exposureLogger)
        let valid = try XCTUnwrap(validClient.resolveDetails(key: "parent", defaultValue: false))

        XCTAssertTrue(valid.exposure.shouldSend)
        XCTAssertEqual(valid.telemetry?.exposureCacheHit, false)
        XCTAssertEqual(exposureLogger.decisionCalls.map(\.flagKey), ["root", "parent"])
    }

    func testObserveEvaluationUsesCarriedPolicyAndCacheVerdict() {
        let serialID: Int64 = 9_007_199_254_740_993
        let exposures = ExposureLoggerMock()
        let evaluations = EvaluationLoggerMock()
        let rum = RUMFlagEvaluationReporterMock()
        let client = FlagsClient(
            repository: FlagsRepositoryMock(),
            exposureLogger: exposures,
            evaluationLogger: evaluations,
            rumFlagEvaluationReporter: rum
        )
        let observation = FlagEvaluationObservation(
            flagKey: "flag",
            value: .bool(true),
            variant: "on",
            reason: "TARGETING_MATCH",
            errorCode: nil,
            allocationKey: "allocation",
            flagMetadata: DatadogFlagEvaluationMetadata.adding(
                policy: TelemetryPolicy(evaluations: .pseudonymous, exposures: .full),
                evaluatedAtMs: 123,
                legacyObserveFullEvaluationData: false,
                to: [
                    "__dd_exposure_feature.cohort": .string("c"),
                    "__dd_evaluation_feature.cohort": .string("evaluation"),
                    "__dd_evaluation_feature.group": .double(2)
                ]
            ),
            valueType: "boolean",
            doLog: true,
            serialID: serialID,
            exposureCacheHit: false
        )

        client.observeEvaluation(observation, context: context)

        XCTAssertEqual(evaluations.logEvaluationCalls.count, 1)
        XCTAssertEqual(evaluations.logEvaluationCalls[0].assignment.serialID, Int(exactly: serialID))
        XCTAssertFalse(evaluations.logEvaluationCalls[0].assignment.observeFullEvaluationData)
        XCTAssertEqual(rum.sendFlagEvaluationCalls.map { $0.0 }, ["flag"])
        XCTAssertEqual(exposures.logExposureCalls.count, 1)
        XCTAssertEqual(evaluations.logEvaluationCalls[0].evaluatedAtMs, 123)
        XCTAssertEqual(exposures.logExposureCalls[0].evaluatedAtMs, 123)
        XCTAssertEqual(exposures.logExposureCalls[0].assignment.features.values(for: .exposure), ["cohort": .string("c")])
        XCTAssertEqual(
            evaluations.logEvaluationCalls[0].assignment.features.values(for: .evaluation),
            ["cohort": .string("evaluation"), "group": .double(2)]
        )
    }

    func testObserveEvaluationFailsClosedForHitOrAbsentCacheVerdict() {
        let cacheVerdicts: [Bool?] = [true, nil]
        for cacheVerdict in cacheVerdicts {
            let exposures = ExposureLoggerMock()
            let evaluations = EvaluationLoggerMock()
            let rum = RUMFlagEvaluationReporterMock()
            let client = FlagsClient(
                repository: FlagsRepositoryMock(),
                exposureLogger: exposures,
                evaluationLogger: evaluations,
                rumFlagEvaluationReporter: rum
            )
            let observation = FlagEvaluationObservation(
                flagKey: "flag",
                value: .bool(true),
                variant: "on",
                reason: "TARGETING_MATCH",
                errorCode: nil,
                allocationKey: "allocation",
                flagMetadata: DatadogFlagEvaluationMetadata.adding(
                    policy: TelemetryPolicy(evaluations: .full, exposures: .full),
                    evaluatedAtMs: 123,
                    legacyObserveFullEvaluationData: true,
                    to: [:]
                ),
                valueType: "boolean",
                doLog: true,
                serialID: 7,
                exposureCacheHit: cacheVerdict
            )

            client.observeEvaluation(observation, context: context)

            XCTAssertEqual(evaluations.logEvaluationCalls.count, 1)
            XCTAssertEqual(rum.sendFlagEvaluationCalls.count, 1)
            XCTAssertTrue(exposures.logExposureCalls.isEmpty)
        }
    }

    func testObserveEvaluationPreservesAbsentAndExplicitlyEmptyTargetingKeys() throws {
        let cases: [(telemetryTargetingKey: String?, expectedPresence: Bool)] = [(nil, false), ("", true)]
        for (telemetryTargetingKey, expectedPresence) in cases {
            let evaluations = EvaluationLoggerMock()
            let client = FlagsClient(
                repository: FlagsRepositoryMock(),
                exposureLogger: ExposureLoggerMock(),
                evaluationLogger: evaluations,
                rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
            )
            let observation = FlagEvaluationObservation(
                flagKey: "flag",
                value: nil,
                variant: nil,
                reason: "ERROR",
                errorCode: "PROVIDER_NOT_READY",
                allocationKey: nil,
                flagMetadata: DatadogFlagEvaluationMetadata.adding(
                    policy: TelemetryPolicy(evaluations: .full, exposures: .none),
                    evaluatedAtMs: 123,
                    legacyObserveFullEvaluationData: true,
                    to: [:]
                ),
                valueType: "boolean",
                doLog: false,
                serialID: nil,
                exposureCacheHit: nil,
                telemetryTargetingKey: telemetryTargetingKey
            )

            client.observeEvaluation(observation, context: .empty)

            XCTAssertEqual(evaluations.logEvaluationCalls.count, 1)
            let recordedContext = try XCTUnwrap(evaluations.logEvaluationCalls.first).context
            XCTAssertEqual(recordedContext.hasTargetingKey, expectedPresence)
            XCTAssertEqual(recordedContext.targetingKey, "")
        }
    }

    func testObserveEvaluationWarnsWhenExtendedDetailsAreMalformed() {
        let dd = DD.mockWith(logger: CoreLoggerMock())
        defer { dd.reset() }
        let client = FlagsClient(
            repository: FlagsRepositoryMock(),
            exposureLogger: ExposureLoggerMock(),
            evaluationLogger: EvaluationLoggerMock(),
            rumFlagEvaluationReporter: RUMFlagEvaluationReporterMock()
        )
        let observation = FlagEvaluationObservation(
            flagKey: "flag",
            value: .bool(true),
            variant: "on",
            reason: "TARGETING_MATCH",
            errorCode: nil,
            allocationKey: "allocation",
            flagMetadata: [extendedEvaluationDetailsMetadataKey: .string("not-json")],
            valueType: "boolean",
            doLog: false,
            serialID: nil,
            exposureCacheHit: nil
        )

        client.observeEvaluation(observation, context: context)

        XCTAssertTrue(dd.logger.warnMessages.contains(
            "Invalid extended evaluation details envelope; parent telemetry was dropped"
        ))
    }

    func testProviderRUMAdmissionFollowsCarriedEvaluationPolicy() {
        for policy in [TelemetryDetailLevel.none, .anonymous, .pseudonymous, .full] {
            let exposures = ExposureLoggerMock()
            let evaluations = EvaluationLoggerMock()
            let rum = RUMFlagEvaluationReporterMock()
            let client = FlagsClient(
                repository: FlagsRepositoryMock(),
                exposureLogger: exposures,
                evaluationLogger: evaluations,
                rumFlagEvaluationReporter: rum
            )
            let observation = FlagEvaluationObservation(
                flagKey: "flag",
                value: .bool(true),
                variant: "on",
                reason: "TARGETING_MATCH",
                errorCode: nil,
                allocationKey: "allocation",
                flagMetadata: DatadogFlagEvaluationMetadata.adding(
                    policy: TelemetryPolicy(evaluations: policy, exposures: .none),
                    evaluatedAtMs: 123,
                    legacyObserveFullEvaluationData: policy == .full,
                    to: [:]
                ),
                valueType: "boolean",
                doLog: false,
                serialID: 7,
                exposureCacheHit: false
            )

            client.observeEvaluation(observation, context: context)

            XCTAssertEqual(evaluations.logEvaluationCalls.count, policy == .none ? 0 : 1, policy.rawValue)
            XCTAssertEqual(rum.sendFlagEvaluationCalls.count, policy == .none ? 0 : 1, policy.rawValue)
            XCTAssertTrue(exposures.logExposureCalls.isEmpty, policy.rawValue)
        }
    }

    func testObserveEvaluationProcessesParentRecordsThenRootWithoutCrossChannelLeakage() throws {
        let exposures = ExposureLoggerMock()
        let evaluations = EvaluationLoggerMock()
        let rum = RUMFlagEvaluationReporterMock()
        let client = FlagsClient(
            repository: FlagsRepositoryMock(),
            exposureLogger: exposures,
            evaluationLogger: evaluations,
            rumFlagEvaluationReporter: rum
        )
        let parentFeatures = RoutedFeaturesWire(
            values: [
                RoutedFeatureWireEntry(key: "parent-channel", value: .string("x")),
                RoutedFeatureWireEntry(key: "parent-channel", value: .string("e")),
            ],
            exposureEvent: [0],
            evaluationEvent: [1]
        )
        let envelope = ExtendedEvaluationDetailsWire(parentEvaluations: [
            ParentEvaluationDetailsWire(
                flagKey: "parent-one",
                reason: "TARGETING_MATCH",
                doLog: true,
                isPresentInAssignment: true,
                value: .bool(true),
                valueType: .boolean,
                variant: "on",
                allocationKey: "parent-allocation",
                serialId: 1,
                exposureCacheHit: false,
                features: parentFeatures
            ),
            ParentEvaluationDetailsWire(
                flagKey: "parent-two",
                reason: "STATIC",
                doLog: false,
                isPresentInAssignment: true,
                value: .string("control"),
                valueType: .string,
                variant: "control"
            ),
        ])
        let encoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.encode(envelope))
        let metadata = DatadogFlagEvaluationMetadata.adding(
            policy: TelemetryPolicy(evaluations: .full, exposures: .full),
            evaluatedAtMs: 123,
            legacyObserveFullEvaluationData: true,
            to: [
                extendedEvaluationDetailsMetadataKey: .string(encoded),
                "__dd_exposure_feature.root-exposure": .string("rx"),
                "__dd_evaluation_feature.root-evaluation": .string("re"),
            ]
        )
        let observation = FlagEvaluationObservation(
            flagKey: "root",
            value: .bool(true),
            variant: "root-on",
            reason: "TARGETING_MATCH",
            errorCode: nil,
            allocationKey: "root-allocation",
            flagMetadata: metadata,
            valueType: "boolean",
            doLog: true,
            serialID: 2,
            exposureCacheHit: false
        )

        client.observeEvaluation(observation, context: context)

        XCTAssertEqual(evaluations.logEvaluationCalls.map(\.flagKey), ["parent-one", "parent-two", "root"])
        XCTAssertEqual(exposures.logExposureCalls.map(\.flagKey), ["parent-one", "root"])
        XCTAssertEqual(
            evaluations.logEvaluationCalls.map { $0.assignment.features.values(for: .evaluation) },
            [
                ["parent-channel": .string("e")],
                [:],
                ["root-evaluation": .string("re")],
            ]
        )
        XCTAssertEqual(
            exposures.logExposureCalls.map { $0.assignment.features.values(for: .exposure) },
            [
                ["parent-channel": .string("x")],
                ["root-exposure": .string("rx")],
            ]
        )
    }

    func testParentsInheritRootEvaluationPolicyForEvaluationAndRUM() throws {
        let envelope = ExtendedEvaluationDetailsWire(parentEvaluations: [
            ParentEvaluationDetailsWire(
                flagKey: "parent",
                reason: "TARGETING_MATCH",
                doLog: false,
                isPresentInAssignment: true,
                value: .bool(true),
                valueType: .boolean,
                variant: "parent-on",
                allocationKey: "parent-allocation"
            )
        ])
        let encoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.encode(envelope))

        for policy in [TelemetryDetailLevel.none, .anonymous, .pseudonymous, .full] {
            let evaluations = EvaluationLoggerMock()
            let rum = RUMFlagEvaluationReporterMock()
            let client = FlagsClient(
                repository: FlagsRepositoryMock(),
                exposureLogger: ExposureLoggerMock(),
                evaluationLogger: evaluations,
                rumFlagEvaluationReporter: rum
            )
            let metadata = DatadogFlagEvaluationMetadata.adding(
                policy: TelemetryPolicy(evaluations: policy, exposures: .none),
                evaluatedAtMs: 123,
                legacyObserveFullEvaluationData: policy == .full,
                to: [extendedEvaluationDetailsMetadataKey: .string(encoded)]
            )
            let observation = FlagEvaluationObservation(
                flagKey: "root",
                value: .bool(true),
                variant: "root-on",
                reason: "TARGETING_MATCH",
                errorCode: nil,
                allocationKey: "root-allocation",
                flagMetadata: metadata,
                valueType: "boolean",
                doLog: false,
                serialID: nil,
                exposureCacheHit: false,
                telemetryTargetingKey: context.targetingKey
            )

            client.observeEvaluation(observation, context: context)

            let expectedKeys: [String] = policy == .none ? [] : ["parent", "root"]
            XCTAssertEqual(evaluations.logEvaluationCalls.map(\.flagKey), expectedKeys, policy.rawValue)
            XCTAssertEqual(rum.sendFlagEvaluationCalls.map { $0.0 }, expectedKeys, policy.rawValue)
            XCTAssertTrue(evaluations.logEvaluationCalls.allSatisfy {
                $0.assignment.observeFullEvaluationData == (policy == .full)
            }, policy.rawValue)
            XCTAssertTrue(evaluations.logEvaluationCalls.allSatisfy {
                $0.context == (policy == .anonymous ? .empty : context)
            }, policy.rawValue)
        }
    }

    func testRootFailureSuppressesParentSuccessOnlyTelemetryButRetainsEvaluations() throws {
        let envelope = ExtendedEvaluationDetailsWire(parentEvaluations: [
            ParentEvaluationDetailsWire(
                flagKey: "parent",
                reason: "TARGETING_MATCH",
                doLog: true,
                isPresentInAssignment: true,
                value: .bool(true),
                valueType: .boolean,
                variant: "parent-on",
                allocationKey: "parent-allocation",
                exposureCacheHit: false
            )
        ])
        let encoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.encode(envelope))
        let evaluations = EvaluationLoggerMock()
        let exposures = ExposureLoggerMock()
        let rum = RUMFlagEvaluationReporterMock()
        let client = FlagsClient(
            repository: FlagsRepositoryMock(),
            exposureLogger: exposures,
            evaluationLogger: evaluations,
            rumFlagEvaluationReporter: rum
        )
        let observation = FlagEvaluationObservation(
            flagKey: "root",
            value: .bool(false),
            variant: nil,
            reason: "ERROR",
            errorCode: "GENERAL",
            allocationKey: nil,
            flagMetadata: DatadogFlagEvaluationMetadata.adding(
                policy: TelemetryPolicy(evaluations: .full, exposures: .full),
                evaluatedAtMs: 123,
                legacyObserveFullEvaluationData: true,
                to: [extendedEvaluationDetailsMetadataKey: .string(encoded)]
            ),
            valueType: "boolean",
            doLog: false,
            serialID: nil,
            exposureCacheHit: false
        )

        client.observeEvaluation(observation, context: context)

        XCTAssertEqual(evaluations.logEvaluationCalls.map(\.flagKey), ["parent", "root"])
        XCTAssertTrue(rum.sendFlagEvaluationCalls.isEmpty)
        XCTAssertTrue(exposures.logExposureCalls.isEmpty)
    }

    func testWhitespaceRootIdentitySuppressesParentSuccessOnlyTelemetryButRetainsEvaluations() throws {
        let envelope = ExtendedEvaluationDetailsWire(parentEvaluations: [
            ParentEvaluationDetailsWire(
                flagKey: "parent",
                reason: "TARGETING_MATCH",
                doLog: true,
                isPresentInAssignment: true,
                value: .bool(true),
                valueType: .boolean,
                variant: "parent-on",
                allocationKey: "parent-allocation",
                exposureCacheHit: false
            )
        ])
        let encoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.encode(envelope))

        for (allocationKey, variant) in [(" \t", "root-on"), ("root-allocation", " \n")] {
            let evaluations = EvaluationLoggerMock()
            let exposures = ExposureLoggerMock()
            let rum = RUMFlagEvaluationReporterMock()
            let client = FlagsClient(
                repository: FlagsRepositoryMock(),
                exposureLogger: exposures,
                evaluationLogger: evaluations,
                rumFlagEvaluationReporter: rum
            )
            let observation = FlagEvaluationObservation(
                flagKey: "root",
                value: .bool(true),
                variant: variant,
                reason: "TARGETING_MATCH",
                errorCode: nil,
                allocationKey: allocationKey,
                flagMetadata: DatadogFlagEvaluationMetadata.adding(
                    policy: TelemetryPolicy(evaluations: .full, exposures: .full),
                    evaluatedAtMs: 123,
                    legacyObserveFullEvaluationData: true,
                    to: [extendedEvaluationDetailsMetadataKey: .string(encoded)]
                ),
                valueType: "boolean",
                doLog: true,
                serialID: nil,
                exposureCacheHit: false
            )

            client.observeEvaluation(observation, context: context)

            XCTAssertEqual(evaluations.logEvaluationCalls.map(\.flagKey), ["parent", "root"])
            XCTAssertTrue(rum.sendFlagEvaluationCalls.isEmpty)
            XCTAssertTrue(exposures.logExposureCalls.isEmpty)
        }
    }

    func testFinalObservationUsesEffectiveFailureAndSuppressesSuccessOnlyTelemetry() {
        let exposures = ExposureLoggerMock()
        let evaluations = EvaluationLoggerMock()
        let rum = RUMFlagEvaluationReporterMock()
        let client = FlagsClient(
            repository: FlagsRepositoryMock(),
            exposureLogger: exposures,
            evaluationLogger: evaluations,
            rumFlagEvaluationReporter: rum
        )
        let observation = FlagEvaluationObservation(
            flagKey: "flag",
            value: .bool(false),
            variant: "retained-variant",
            reason: "ERROR",
            errorCode: nil,
            allocationKey: "allocation",
            flagMetadata: DatadogFlagEvaluationMetadata.adding(
                policy: TelemetryPolicy(evaluations: .full, exposures: .full),
                evaluatedAtMs: 123,
                legacyObserveFullEvaluationData: true,
                to: [:]
            ),
            valueType: "boolean",
            doLog: true,
            serialID: 7,
            exposureCacheHit: false
        )

        client.observeEvaluation(observation, context: context)

        XCTAssertEqual(evaluations.logEvaluationCalls.count, 1)
        XCTAssertEqual(evaluations.logEvaluationCalls[0].error, "GENERAL")
        XCTAssertEqual(evaluations.logEvaluationCalls[0].assignment.variation, .boolean(false))
        XCTAssertTrue(rum.sendFlagEvaluationCalls.isEmpty)
        XCTAssertTrue(exposures.logExposureCalls.isEmpty)
    }

    func testConfiguredDefaultAssignmentAndParentsEmitSuccessOnlyTelemetry() throws {
        let exposures = ExposureLoggerMock()
        let evaluations = EvaluationLoggerMock()
        let rum = RUMFlagEvaluationReporterMock()
        let client = FlagsClient(
            repository: FlagsRepositoryMock(),
            exposureLogger: exposures,
            evaluationLogger: evaluations,
            rumFlagEvaluationReporter: rum
        )
        let envelope = ExtendedEvaluationDetailsWire(parentEvaluations: [
            ParentEvaluationDetailsWire(
                flagKey: "parent",
                reason: "TARGETING_MATCH",
                doLog: true,
                isPresentInAssignment: true,
                value: .bool(true),
                valueType: .boolean,
                variant: "parent-on",
                allocationKey: "parent-allocation",
                exposureCacheHit: false
            )
        ])
        let encoded = try XCTUnwrap(ExtendedEvaluationDetailsCodec.encode(envelope))
        let observation = FlagEvaluationObservation(
            flagKey: "flag",
            value: .bool(false),
            variant: "configured-default",
            reason: "DEFAULT",
            errorCode: nil,
            allocationKey: "allocation",
            flagMetadata: DatadogFlagEvaluationMetadata.adding(
                policy: TelemetryPolicy(evaluations: .full, exposures: .full),
                evaluatedAtMs: 123,
                legacyObserveFullEvaluationData: true,
                to: [extendedEvaluationDetailsMetadataKey: .string(encoded)]
            ),
            valueType: "boolean",
            doLog: true,
            serialID: 7,
            exposureCacheHit: false
        )

        client.observeEvaluation(observation, context: context)

        XCTAssertEqual(evaluations.logEvaluationCalls.map(\.flagKey), ["parent", "flag"])
        XCTAssertEqual(rum.sendFlagEvaluationCalls.map(\.0), ["parent", "flag"])
        XCTAssertEqual(exposures.logExposureCalls.map(\.flagKey), ["parent", "flag"])
    }

    func testRuntimeDefaultWithoutAssignmentIdentitySuppressesSuccessOnlyTelemetry() {
        let missingIdentity: [(allocationKey: String?, variant: String?)] = [
            (nil, "retained-variant"),
            ("retained-allocation", nil),
            ("", "retained-variant"),
            ("retained-allocation", ""),
            (" \t", "retained-variant"),
            ("retained-allocation", " \n")
        ]
        for (allocationKey, variant) in missingIdentity {
            let exposures = ExposureLoggerMock()
            let evaluations = EvaluationLoggerMock()
            let rum = RUMFlagEvaluationReporterMock()
            let client = FlagsClient(
                repository: FlagsRepositoryMock(),
                exposureLogger: exposures,
                evaluationLogger: evaluations,
                rumFlagEvaluationReporter: rum
            )
            let observation = FlagEvaluationObservation(
                flagKey: "flag",
                value: .bool(false),
                variant: variant,
                reason: "DEFAULT",
                errorCode: nil,
                allocationKey: allocationKey,
                flagMetadata: DatadogFlagEvaluationMetadata.adding(
                    policy: TelemetryPolicy(evaluations: .full, exposures: .full),
                    evaluatedAtMs: 123,
                    legacyObserveFullEvaluationData: true,
                    to: [:]
                ),
                valueType: "boolean",
                doLog: true,
                serialID: 7,
                exposureCacheHit: false
            )

            client.observeEvaluation(observation, context: context)

            XCTAssertEqual(evaluations.logEvaluationCalls.count, 1)
            XCTAssertTrue(rum.sendFlagEvaluationCalls.isEmpty)
            XCTAssertTrue(exposures.logExposureCalls.isEmpty)
        }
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
