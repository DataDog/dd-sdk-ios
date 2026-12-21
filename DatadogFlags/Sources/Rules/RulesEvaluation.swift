/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// The OpenFeature reason of a rules-based evaluation.
internal enum RulesEvaluationReason: String, Equatable {
    case targetingMatch = "TARGETING_MATCH"
    case split = "SPLIT"
    case `static` = "STATIC"
    case `default` = "DEFAULT"
    /// The selected split has no reason, or a reason that this SDK version does not know.
    case unknown = "UNKNOWN"
    case error = "ERROR"
}

/// The OpenFeature error code of a failed rules-based evaluation.
internal enum RulesEvaluationErrorCode: String, Equatable {
    case flagNotFound = "FLAG_NOT_FOUND"
    case parseError = "PARSE_ERROR"
    case typeMismatch = "TYPE_MISMATCH"
    case targetingKeyMissing = "TARGETING_KEY_MISSING"
    case invalidContext = "INVALID_CONTEXT"
    case general = "GENERAL"
}

internal struct RulesEvaluationError: Error, Equatable {
    let code: RulesEvaluationErrorCode
    let message: String
}

/// The variation type of a flag.
internal enum RulesVariationType: Equatable {
    case boolean, string, integer, numeric, json

    /// The type in error messages, as the browser SDK names it: `boolean`, `string`, `number` or `object`.
    var valueType: String {
        switch self {
        case .boolean: return "boolean"
        case .string: return "string"
        case .integer, .numeric: return "number"
        case .json: return "object"
        }
    }
}

/// A prerequisite flag that a flag-evaluation condition evaluated, in evaluation order.
/// This is the server's `dependencyEvaluations` list of a precomputed assignment.
internal struct RulesDependencyEvaluation: Equatable {
    enum Outcome: Equatable {
        case assigned(FlagAssignment)
        case failed(RulesEvaluationError)
    }

    let flagKey: String
    let outcome: Outcome
    /// Whether the prerequisite is part of the requested flag's selected assignment: every condition of the selected
    /// rule matched. Only these prerequisites can log exposures. Always `false` when the requested flag fails.
    let isPresentInAssignment: Bool
}

/// The result of evaluating one flag of a rules-based configuration.
internal struct RulesEvaluation<T> {
    let flagKey: String
    /// The served value, or the caller's default value.
    let value: T
    /// The served variation key. `nil` when the default value is returned.
    let variant: String?
    let reason: RulesEvaluationReason
    /// Set when `reason` is `.error`.
    let error: RulesEvaluationError?
    /// The served assignment, with the split's features and the configuration's consent for full evaluation data.
    /// `nil` when the default value is returned.
    let assignment: FlagAssignment?
    /// The clock reading of the evaluation, in Unix milliseconds. Prerequisites use the same reading.
    let evaluationTimestampMs: Int64
    /// The configuration's consent for full evaluation data, read once per evaluation.
    let observeFullEvaluationData: Bool
    let dependencies: [RulesDependencyEvaluation]
}

extension RulesEvaluation: Equatable where T: Equatable {}
