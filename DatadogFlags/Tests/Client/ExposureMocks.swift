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

extension ExposureEvent: AnyMockable, RandomMockable {
    public static func mockAny() -> ExposureEvent {
        .init(
            timestamp: .mockAny(),
            allocation: .mockAny(),
            flag: .mockAny(),
            variant: .mockAny(),
            serialID: nil,
            subject: .mockAny()
        )
    }

    public static func mockRandom() -> ExposureEvent {
        .init(
            timestamp: .mockRandom(),
            allocation: .mockRandom(),
            flag: .mockRandom(),
            variant: .mockRandom(),
            serialID: .mockRandom(),
            subject: .mockRandom()
        )
    }
}

extension ExposureEvent.Identifier: AnyMockable, RandomMockable {
    public static func mockAny() -> ExposureEvent.Identifier {
        .init(key: .mockAny())
    }

    public static func mockRandom() -> ExposureEvent.Identifier {
        .init(key: .mockRandom())
    }
}

extension ExposureEvent.Subject: AnyMockable, RandomMockable {
    public static func mockAny() -> ExposureEvent.Subject {
        .init(id: .mockAny(), attributes: .mockAny())
    }

    public static func mockRandom() -> ExposureEvent.Subject {
        .init(id: .mockRandom(), attributes: .mockRandom())
    }
}

final class ExposureLoggerMock: ExposureLogging {
    var logExposureCalls: [(
        flagKey: String,
        assignment: FlagAssignment,
        context: FlagsEvaluationContext,
        evaluatedAtMs: Int64?
    )] = []

    var decision: ExposureDecision?

    func decision(
        for flagKey: String,
        assignment: FlagAssignment,
        evaluationContext: FlagsEvaluationContext
    ) -> ExposureDecision {
        decision ?? ExposureDecision(isExposure: assignment.doLog, isCacheHit: false)
    }

    func finalizeExposure(
        for flagKey: String,
        assignment: FlagAssignment,
        evaluationContext: FlagsEvaluationContext,
        decision: ExposureDecision,
        evaluatedAtMs: Int64? = nil
    ) {
        guard decision.shouldSend else {
            return
        }
        logExposureCalls.append((flagKey, assignment, evaluationContext, evaluatedAtMs))
    }

    func logExposure(
        for flagKey: String,
        assignment: FlagAssignment,
        evaluationContext: FlagsEvaluationContext
    ) -> ExposureDecision {
        logExposureCalls.append((flagKey, assignment, evaluationContext, nil))
        return decision ?? ExposureDecision(isExposure: assignment.doLog, isCacheHit: false)
    }
}

final class ExposureLoggingSpy: ExposureLogging {
    private let wrapped: any ExposureLogging
    private(set) var decisionCalls: [(flagKey: String, assignment: FlagAssignment)] = []

    init(wrapping wrapped: any ExposureLogging) {
        self.wrapped = wrapped
    }

    func decision(
        for flagKey: String,
        assignment: FlagAssignment,
        evaluationContext: FlagsEvaluationContext
    ) -> ExposureDecision {
        decisionCalls.append((flagKey, assignment))
        return wrapped.decision(
            for: flagKey,
            assignment: assignment,
            evaluationContext: evaluationContext
        )
    }

    func finalizeExposure(
        for flagKey: String,
        assignment: FlagAssignment,
        evaluationContext: FlagsEvaluationContext,
        decision: ExposureDecision,
        evaluatedAtMs: Int64?
    ) {
        wrapped.finalizeExposure(
            for: flagKey,
            assignment: assignment,
            evaluationContext: evaluationContext,
            decision: decision,
            evaluatedAtMs: evaluatedAtMs
        )
    }

    func logExposure(
        for flagKey: String,
        assignment: FlagAssignment,
        evaluationContext: FlagsEvaluationContext
    ) -> ExposureDecision {
        wrapped.logExposure(
            for: flagKey,
            assignment: assignment,
            evaluationContext: evaluationContext
        )
    }
}
