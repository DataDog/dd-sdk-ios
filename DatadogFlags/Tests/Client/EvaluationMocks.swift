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

final class EvaluationLoggerMock: EvaluationLogging {
    var logEvaluationCalls: [(
        flagKey: String,
        assignment: FlagAssignment,
        context: FlagsEvaluationContext,
        error: String?,
        evaluatedAtMs: Int64?
    )] = []

    func logEvaluation(
        for flagKey: String,
        assignment: FlagAssignment,
        evaluationContext: FlagsEvaluationContext,
        flagError: String?,
        evaluatedAtMs: Int64? = nil
    ) {
        logEvaluationCalls.append((flagKey, assignment, evaluationContext, flagError, evaluatedAtMs))
    }
}
