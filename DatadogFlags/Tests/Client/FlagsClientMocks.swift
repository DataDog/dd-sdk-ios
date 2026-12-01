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

extension FlagsEvaluationContext: AnyMockable, RandomMockable {
    public static func mockAny() -> FlagsEvaluationContext {
        .init(targetingKey: .mockAny(), attributes: .mockAny())
    }

    public static func mockRandom() -> FlagsEvaluationContext {
        .init(targetingKey: .mockRandom(), attributes: .mockRandom())
    }
}

extension FlagAssignmentsResponse: AnyMockable {
    public static func mockAny() -> FlagAssignmentsResponse {
        .init(flags: [.mockAny(): .mockAny()])
    }
}

extension Data {
    static func mockAnyFlagAssignmentsResponse() -> Data {
        // swiftlint:disable:next force_unwrapping
        try! JSONEncoder().encode(FlagAssignmentsResponse.mockAny())
    }
}

extension FlagAssignment: AnyMockable, RandomMockable {
    public static func mockAny() -> FlagAssignment {
        .mockAnyBoolean()
    }

    public static func mockRandom() -> FlagAssignment {
        .init(
            allocationKey: .mockRandom(),
            variationKey: .mockRandom(),
            variation: .mockRandom(),
            reason: .mockRandom(),
            doLog: .mockRandom()
        )
    }

    static func mockAnyBoolean(doLog: Bool = true) -> FlagAssignment {
        .init(
            allocationKey: .mockAny(),
            variationKey: .mockAny(),
            variation: .mockAnyBoolean(),
            reason: .mockAny(),
            doLog: doLog
        )
    }

    static func mockAnyString(doLog: Bool = true) -> FlagAssignment {
        .init(
            allocationKey: .mockAny(),
            variationKey: .mockAny(),
            variation: .mockAnyString(),
            reason: .mockAny(),
            doLog: doLog
        )
    }

    static func mockAnyInteger(doLog: Bool = true) -> FlagAssignment {
        .init(
            allocationKey: .mockAny(),
            variationKey: .mockAny(),
            variation: .mockAnyInteger(),
            reason: .mockAny(),
            doLog: doLog
        )
    }

    static func mockAnyDouble(doLog: Bool = true) -> FlagAssignment {
        .init(
            allocationKey: .mockAny(),
            variationKey: .mockAny(),
            variation: .mockAnyDouble(),
            reason: .mockAny(),
            doLog: doLog
        )
    }

    static func mockAnyObject(doLog: Bool = true) -> FlagAssignment {
        .init(
            allocationKey: .mockAny(),
            variationKey: .mockAny(),
            variation: .mockAnyObject(),
            reason: .mockAny(),
            doLog: doLog
        )
    }
}

extension FlagAssignment.Variation: AnyMockable, RandomMockable {
    public static func mockAny() -> FlagAssignment.Variation {
        .mockAnyBoolean()
    }

    public static func mockRandom() -> FlagAssignment.Variation {
        .boolean(.mockRandom())
    }

    static func mockAnyBoolean() -> FlagAssignment.Variation {
        .boolean(.mockAny())
    }

    static func mockAnyString() -> FlagAssignment.Variation {
        .string(.mockAny())
    }

    static func mockAnyInteger() -> FlagAssignment.Variation {
        .integer(.mockAny())
    }

    static func mockAnyDouble() -> FlagAssignment.Variation {
        .double(.mockAny())
    }

    static func mockAnyObject() -> FlagAssignment.Variation {
        .object(.mockAny())
    }
}

extension AnyValue: AnyMockable, RandomMockable {
    public static func mockAny() -> AnyValue {
        .string(.mockAny())
    }

    public static func mockRandom() -> AnyValue {
        .string(.mockRandom())
    }
}

final class FlagsRepositoryMock: FlagsRepositoryProtocol {
    var firstFlags = FirstFlagsCallbacks()

    func onFirstFlags(_ listener: @escaping FlagsClientEventListener) -> any FlagsSubscription {
        firstFlags.register(listener)
    }

    var clientName: String
    var flagsData: FlagsData?
    let state: FlagsStateObservable = NOPStateObservable.notReady
    var setEvaluationContextStub: ((FlagsEvaluationContext, @escaping (Result<Void, FlagsError>) -> Void) -> Void)?
    var evaluationError: FlagEvaluationError?
    var requestedContext: FlagsEvaluationContext?
    private var telemetry = SubjectTelemetryPolicy()
    var flushCallsCount = 0

    var context: FlagsEvaluationContext? {
        flagsData?.context
    }

    init(
        clientName: String = .mockAny(),
        flagsData: FlagsData? = nil,
        setEvaluationContextStub: ((FlagsEvaluationContext, @escaping (Result<Void, FlagsError>) -> Void) -> Void)? = nil
    ) {
        self.clientName = clientName
        self.flagsData = flagsData
        self.setEvaluationContextStub = setEvaluationContextStub
    }

    func setEvaluationContext(
        _ context: FlagsEvaluationContext,
        completion: @escaping (Result<Void, FlagsError>) -> Void
    ) {
        telemetry.begin(context, installed: flagsData?.context)
        setEvaluationContextStub?(context, completion)
    }

    func flagAssignment(for key: String) -> DatadogFlags.FlagAssignment? {
        var cached = flagsData.map { FlagsRepository.CachedFlagsData(data: $0) }
        return cached?.flagAssignment(for: key)
    }

    func evaluationSnapshot(for key: String) -> FlagEvaluationSnapshot {
        let lookupKey = flagsData?.obfuscation?.lookupKey(for: key) ?? key
        let assignment = flagsData?.flags[lookupKey]
        let failure = flagsData?.flagEvaluationErrors[lookupKey]
        let trace = assignment?.dependencyEvaluations ?? failure?.dependencyEvaluations ?? []
        let dependencies = trace.compactMap { evaluation -> ResolvedDependencyEvaluation? in
            switch evaluation {
            case .success(let dependencyKey, let isPresent):
                guard let dependency = flagsData?.flags[dependencyKey] else {
                    return nil
                }
                return .success(flagKey: dependencyKey, assignment: dependency, isPresentInAssignment: isPresent)
            case .failure(let dependencyKey, let errorCode, let errorMessage):
                return .failure(flagKey: dependencyKey, errorCode: errorCode, errorMessage: errorMessage)
            }
        }
        return FlagEvaluationSnapshot(
            context: flagsData?.context,
            assignment: assignment,
            telemetryOptedOut: telemetry.isOptedOut(evaluating: flagsData?.context),
            observeFullEvaluationData: flagsData?.observeFullEvaluationData ?? false,
            evaluationFailure: failure,
            dependencyEvaluations: dependencies,
            hasInvalidDependencyGraph: dependencies.count != trace.count,
            requestedContext: requestedContext,
            error: evaluationError
        )
    }

    func flagAssignments() -> [String: DatadogFlags.FlagAssignment]? {
        guard let data = flagsData, data.obfuscation == nil else {
            return nil
        }
        return data.flags
    }

    func assignmentsSnapshot() -> FlagsData? {
        flagsData?.obfuscation == nil ? flagsData : nil
    }

    var acceptsCapturedExposures = true
    /// Lock-protected because concurrency tests call the policy from many threads.
    @ReadWriteLock
    var capturedExposureContexts: [FlagsEvaluationContext] = []

    func acceptsCapturedExposure(for context: FlagsEvaluationContext) -> Bool {
        _capturedExposureContexts.mutate { $0.append(context) }
        return acceptsCapturedExposures
    }

    func reset() {
        flagsData = nil
    }

    func flush() {
        flushCallsCount += 1
    }
}

final class FlagAssignmentsFetcherMock: FlagAssignmentsFetching {
    var experimentationOptOutPolicies: [ExperimentationOptOut?] = []
    var assignmentTokens: [String?] = []
    var flagAssignmentsStub: (
        (
            FlagsEvaluationContext,
            @escaping (Result<FlagAssignmentsResponse, FlagsError>) -> Void
        ) -> Void
    )?

    init(
        flagAssignmentsStub: (
            (
                FlagsEvaluationContext,
                @escaping (Result<FlagAssignmentsResponse, FlagsError>) -> Void
            ) -> Void
        )? = nil
    ) {
        self.flagAssignmentsStub = flagAssignmentsStub
    }

    func flagAssignments(
        for evaluationContext: FlagsEvaluationContext,
        experimentationOptOut: ExperimentationOptOut?,
        diagnostics: FlagsRequestDiagnostics.Snapshot?,
        assignmentToken: String?,
        completion: @escaping (Result<FlagAssignmentsResponse, FlagsError>) -> Void
    ) {
        experimentationOptOutPolicies.append(experimentationOptOut)
        assignmentTokens.append(assignmentToken)
        flagAssignmentsStub?(evaluationContext, completion)
    }
}

final class RUMFlagEvaluationReporterMock: RUMFlagEvaluationReporting {
    var sendFlagEvaluationCalls: [(String, Any)] = []

    func sendFlagEvaluation<T>(flagKey: String, value: T) where T: FlagValue {
        sendFlagEvaluationCalls.append((flagKey, value))
    }
}
