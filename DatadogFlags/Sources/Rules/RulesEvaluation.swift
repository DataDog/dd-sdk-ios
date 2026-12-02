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

    /// The browser SDK's `variationType` metadata: `boolean`, `string`, `number` or `object`.
    var valueType: String {
        switch self {
        case .boolean: return "boolean"
        case .string: return "string"
        case .integer, .numeric: return "number"
        case .json: return "object"
        }
    }
}

/// A variation value as the configuration stores it. Integers keep all 64 bits.
internal enum RulesValue: Equatable {
    case boolean(Bool)
    case string(String)
    case integer(Int64)
    case double(Double)
    case object(AnyValue)
}

internal enum RulesFeatureValue: Equatable {
    case string(String)
    case number(Double)
    case boolean(Bool)

    var metadataValue: RulesMetadataValue {
        switch self {
        case .string(let value): return .string(value)
        case .number(let value): return .double(value)
        case .boolean(let value): return .boolean(value)
        }
    }
}

/// An OpenFeature flag metadata value. OpenFeature metadata values are booleans, strings, 64-bit integers and doubles.
internal enum RulesMetadataValue: Equatable {
    case boolean(Bool)
    case string(String)
    case integer(Int64)
    case double(Double)
}

/// The features of the selected split, by destination. Features never change the served variation.
internal struct RulesSplitFeatures: Equatable {
    /// Features for the application's hooks. The browser SDK publishes them as `__dd_feature.<key>` metadata.
    var hook: [String: RulesFeatureValue] = [:]
    /// Features for exposure events.
    var exposure: [String: RulesFeatureValue] = [:]
    /// Features for evaluation events.
    var evaluation: [String: RulesFeatureValue] = [:]
}

/// A served variation: the variation, and the allocation and split that selected it.
internal struct RulesAssignment: Equatable {
    let value: RulesValue
    let variationKey: String
    let variationType: RulesVariationType
    let allocationKey: String
    let reason: RulesEvaluationReason
    /// Whether the allocation logs exposures.
    let doLog: Bool
    let serialID: Int?
    let features: RulesSplitFeatures
}

/// A prerequisite flag that a flag-evaluation condition evaluated, in evaluation order.
/// This is the server's `dependencyEvaluations` list of a precomputed assignment.
internal struct RulesDependencyEvaluation: Equatable {
    enum Outcome: Equatable {
        case assigned(RulesAssignment)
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
    /// The served assignment. `nil` when the default value is returned.
    let assignment: RulesAssignment?
    /// The clock reading of the evaluation, in Unix milliseconds. Prerequisites use the same reading.
    let evaluationTimestampMs: Int64
    /// The configuration's consent for full evaluation data, read once per evaluation.
    let observeFullEvaluationData: Bool
    let dependencies: [RulesDependencyEvaluation]
}

extension RulesEvaluation: Equatable where T: Equatable {}

extension RulesEvaluation {
    /// The OpenFeature flag metadata that the browser SDK returns for the same evaluation.
    var flagMetadata: [String: RulesMetadataValue] {
        var metadata: [String: RulesMetadataValue] = [
            "__dd_eval_timestamp_ms": .integer(evaluationTimestampMs),
            "__dd_observe_full_evaluation_data": .boolean(observeFullEvaluationData),
        ]
        guard let assignment else {
            return metadata
        }
        metadata["__dd_allocation_key"] = .string(assignment.allocationKey)
        metadata["__dd_do_log"] = .boolean(assignment.doLog)
        if let serialID = assignment.serialID {
            metadata["__dd_split_serial_id"] = .integer(Int64(serialID))
        }
        for (key, value) in assignment.features.hook {
            metadata["__dd_feature." + key] = value.metadataValue
        }
        for (key, value) in assignment.features.exposure {
            metadata["__dd_exposure_feature." + key] = value.metadataValue
        }
        for (key, value) in assignment.features.evaluation {
            metadata["__dd_evaluation_feature." + key] = value.metadataValue
        }
        if !assignment.features.evaluation.isEmpty {
            metadata["__dd_has_evaluation_features"] = .boolean(true)
        }
        metadata["allocationKey"] = .string(assignment.allocationKey)
        metadata["variationType"] = .string(assignment.variationType.valueType)
        metadata["doLog"] = .boolean(assignment.doLog)
        return metadata
    }
}
