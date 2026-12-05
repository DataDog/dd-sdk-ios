/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

internal enum DatadogFlagValueType: String, Codable {
    case boolean
    case string
    case integer
    case double
    case object
}

/// OpenFeature error-code vocabulary used at the provider normalization boundary.
internal enum OpenFeatureErrorCode: String, Codable {
    case providerNotReady = "PROVIDER_NOT_READY"
    case providerFatal = "PROVIDER_FATAL"
    case flagNotFound = "FLAG_NOT_FOUND"
    case parseError = "PARSE_ERROR"
    case typeMismatch = "TYPE_MISMATCH"
    case targetingKeyMissing = "TARGETING_KEY_MISSING"
    case invalidContext = "INVALID_CONTEXT"
    case general = "GENERAL"

    init(_ error: FlagEvaluationError?) {
        switch error {
        case .providerNotReady: self = .providerNotReady
        case .flagNotFound: self = .flagNotFound
        case .typeMismatch: self = .typeMismatch
        case .invalidContext: self = .invalidContext
        case .parseError: self = .parseError
        case .general, .none: self = .general
        }
    }
}

internal enum TelemetryDetailLevel: String, Codable {
    case none = "NONE"
    case anonymous = "ANONYMOUS"
    case pseudonymous = "PSEUDONYMOUS"
    case full = "FULL"
}

internal struct TelemetryPolicy: Equatable {
    let evaluations: TelemetryDetailLevel
    let exposures: TelemetryDetailLevel

    init(
        evaluations: TelemetryDetailLevel = .full,
        exposures: TelemetryDetailLevel = .full
    ) {
        self.evaluations = evaluations
        self.exposures = exposures
    }

    static func resolve(
        observeFullEvaluationData: Bool,
        evaluationTelemetryOptedOut: Bool,
        trackEvaluations: Bool,
        trackExposures: Bool
    ) -> TelemetryPolicy {
        let evaluations: TelemetryDetailLevel
        if !trackEvaluations {
            evaluations = .none
        } else if evaluationTelemetryOptedOut {
            evaluations = .anonymous
        } else {
            evaluations = observeFullEvaluationData ? .full : .pseudonymous
        }
        return TelemetryPolicy(
            evaluations: evaluations,
            exposures: trackExposures ? .full : .none
        )
    }
}

internal struct RoutedFeatureMaps: Equatable {
    let publicHook: [String: AnyValue]?
    let exposureEvent: [String: AnyValue]?
    let evaluationEvent: [String: AnyValue]?
}

/// One immutable, normalized flag evaluation consumed by Datadog telemetry writers.
internal struct DatadogFlagEvaluationDetails<Value: Equatable>: Equatable {
    let flagKey: String
    let value: Value?
    let valueType: DatadogFlagValueType?
    let variant: String?
    let reason: String
    let errorCode: OpenFeatureErrorCode?
    let errorMessage: String?

    let evaluatedAtMs: Int64
    let telemetryPolicy: TelemetryPolicy

    let allocationKey: String?
    let targetingRuleKey: String?
    let serialId: Int64?
    let doLog: Bool
    let isPresentInAssignment: Bool
    let exposureCacheHit: Bool?

    let features: RoutedFeatureMaps?

    init(
        native details: FlagDetails<Value>,
        valueType: DatadogFlagValueType?,
        evaluatedAtMs: Int64,
        telemetryPolicy: TelemetryPolicy,
        doLog: Bool,
        isPresentInAssignment: Bool,
        targetingRuleKey: String? = nil,
        serialId: Int64? = nil,
        exposureCacheHit: Bool? = nil,
        features: RoutedFeatureMaps? = nil
    ) {
        self.flagKey = details.key
        self.value = details.value
        self.valueType = valueType
        self.variant = details.variant
        self.reason = details.reason ?? (details.error == nil ? "DEFAULT" : "ERROR")
        self.errorCode = details.error.map(OpenFeatureErrorCode.init)
        self.errorMessage = nil
        self.evaluatedAtMs = evaluatedAtMs
        self.telemetryPolicy = telemetryPolicy
        self.allocationKey = details.allocationKey
        self.doLog = doLog
        self.isPresentInAssignment = isPresentInAssignment
        self.targetingRuleKey = targetingRuleKey
        self.serialId = serialId
        self.exposureCacheHit = exposureCacheHit
        self.features = features
    }
}

/// Raw final-hook fields accepted by the single Datadog normalization boundary.
internal struct DatadogFlagEvaluationInput<Value: Equatable> {
    let flagKey: String
    let value: Value?
    let valueType: DatadogFlagValueType?
    let variant: String?
    let reason: String
    let errorCode: OpenFeatureErrorCode?
    let errorMessage: String?
    let allocationKey: String?
    let targetingRuleKey: String?
    let serialId: Int64?
    let doLog: Bool
    let isPresentInAssignment: Bool
    let exposureCacheHit: Bool?
    let flagMetadata: [String: AnyValue]
}

/// The only boundary that maps final evaluation fields and Datadog metadata into observer input.
internal enum DatadogFlagEvaluationNormalizer {
    static func rehydrate<Value: Equatable>(
        _ input: DatadogFlagEvaluationInput<Value>,
        fallbackEvaluatedAtMs: Int64,
        warn: (String) -> Void = { _ in }
    ) -> DatadogFlagEvaluationDetails<Value> {
        DatadogFlagEvaluationDetails(
            flagKey: input.flagKey,
            value: input.value,
            valueType: input.valueType,
            variant: input.variant,
            reason: input.reason,
            errorCode: input.errorCode,
            errorMessage: input.errorMessage,
            evaluatedAtMs: DatadogFlagEvaluationMetadata.evaluatedAtMs(
                from: input.flagMetadata,
                fallback: fallbackEvaluatedAtMs
            ),
            telemetryPolicy: DatadogFlagEvaluationMetadata.policy(from: input.flagMetadata, warn: warn),
            allocationKey: input.allocationKey,
            targetingRuleKey: input.targetingRuleKey,
            serialId: input.serialId,
            doLog: input.doLog,
            isPresentInAssignment: input.isPresentInAssignment,
            exposureCacheHit: input.exposureCacheHit,
            features: DatadogFlagEvaluationMetadata.routedFeatures(from: input.flagMetadata)
        )
    }
}

internal extension DatadogFlagEvaluationDetails {
    init(
        flagKey: String,
        value: Value?,
        valueType: DatadogFlagValueType?,
        variant: String?,
        reason: String,
        errorCode: OpenFeatureErrorCode?,
        errorMessage: String?,
        evaluatedAtMs: Int64,
        telemetryPolicy: TelemetryPolicy,
        allocationKey: String?,
        targetingRuleKey: String?,
        serialId: Int64?,
        doLog: Bool,
        isPresentInAssignment: Bool,
        exposureCacheHit: Bool?,
        features: RoutedFeatureMaps?
    ) {
        self.flagKey = flagKey
        self.value = value
        self.valueType = valueType
        self.variant = variant
        self.reason = reason
        self.errorCode = errorCode
        self.errorMessage = errorMessage
        self.evaluatedAtMs = evaluatedAtMs
        self.telemetryPolicy = telemetryPolicy
        self.allocationKey = allocationKey
        self.targetingRuleKey = targetingRuleKey
        self.serialId = serialId
        self.doLog = doLog
        self.isPresentInAssignment = isPresentInAssignment
        self.exposureCacheHit = exposureCacheHit
        self.features = features
    }
}

internal enum DatadogFlagEvaluationMetadata {
    static let timestampKey = "__dd_eval_timestamp_ms"
    static let legacyObserveFullEvaluationDataKey = "__dd_observe_full_evaluation_data"
    static let evaluationsPolicyKey = "__dd_telemetry_policy.evaluations"
    static let exposuresPolicyKey = "__dd_telemetry_policy.exposures"
    static let publicHookFeaturePrefix = "__dd_feature."
    static let exposureFeaturePrefix = "__dd_exposure_feature."
    static let evaluationFeaturePrefix = "__dd_evaluation_feature."

    /// Reads the existing full root feature maps without adding or changing their metadata encoding.
    static func routedFeatures(from metadata: [String: AnyValue]) -> RoutedFeatureMaps? {
        func route(_ prefix: String) -> [String: AnyValue]? {
            let values = metadata.reduce(into: [String: AnyValue]()) { result, entry in
                guard entry.key.hasPrefix(prefix), isFeatureValue(entry.value) else {
                    return
                }
                result[String(entry.key.dropFirst(prefix.count))] = entry.value
            }
            return values.isEmpty ? nil : values
        }
        let features = RoutedFeatureMaps(
            publicHook: route(publicHookFeaturePrefix),
            exposureEvent: route(exposureFeaturePrefix),
            evaluationEvent: route(evaluationFeaturePrefix)
        )
        return features.publicHook == nil && features.exposureEvent == nil && features.evaluationEvent == nil
            ? nil
            : features
    }

    private static func isFeatureValue(_ value: AnyValue) -> Bool {
        switch value {
        case .string, .bool, .int: return true
        case .double(let value): return value.isFinite
        default: return false
        }
    }

    static func adding(
        policy: TelemetryPolicy,
        evaluatedAtMs: Int64,
        legacyObserveFullEvaluationData: Bool,
        to metadata: [String: AnyValue]
    ) -> [String: AnyValue] {
        var metadata = metadata
        metadata[timestampKey] = .double(Double(evaluatedAtMs))
        metadata[legacyObserveFullEvaluationDataKey] = .bool(legacyObserveFullEvaluationData)

        if policy.evaluations == .full {
            metadata.removeValue(forKey: evaluationsPolicyKey)
        } else {
            metadata[evaluationsPolicyKey] = .string(policy.evaluations.rawValue)
        }
        if policy.exposures == .full {
            metadata.removeValue(forKey: exposuresPolicyKey)
        } else {
            metadata[exposuresPolicyKey] = .string(policy.exposures.rawValue)
        }
        return metadata
    }

    /// Reads policy categories independently. A present malformed category fails closed.
    static func policy(
        from metadata: [String: AnyValue],
        fallbackLegacyObserveFullEvaluationData: Bool = false,
        warn: (String) -> Void = { _ in }
    ) -> TelemetryPolicy {
        let evaluations: TelemetryDetailLevel
        if let value = metadata[evaluationsPolicyKey] {
            evaluations = detailLevel(value, category: "evaluations", warn: warn)
        } else {
            let legacy: Bool
            if let value = metadata[legacyObserveFullEvaluationDataKey] {
                if case .bool(let decoded) = value {
                    legacy = decoded
                } else {
                    warn("Malformed legacy evaluation telemetry metadata; using protected evaluation telemetry")
                    legacy = false
                }
            } else {
                legacy = fallbackLegacyObserveFullEvaluationData
            }
            evaluations = legacy ? .full : .pseudonymous
        }

        let exposures: TelemetryDetailLevel
        if let value = metadata[exposuresPolicyKey] {
            exposures = detailLevel(value, category: "exposures", warn: warn)
        } else {
            exposures = .full
        }
        return TelemetryPolicy(evaluations: evaluations, exposures: exposures)
    }

    static func evaluatedAtMs(from metadata: [String: AnyValue], fallback: Int64) -> Int64 {
        switch metadata[timestampKey] {
        case .int(let value):
            return Int64(value)
        case .double(let value) where value.isFinite && value.rounded() == value:
            return Int64(exactly: value) ?? fallback
        default:
            return fallback
        }
    }

    private static func detailLevel(
        _ value: AnyValue,
        category: String,
        warn: (String) -> Void
    ) -> TelemetryDetailLevel {
        guard case .string(let rawValue) = value,
              let level = TelemetryDetailLevel(rawValue: rawValue)
        else {
            warn("Malformed \(category) telemetry policy metadata; telemetry is disabled for this category")
            return .none
        }
        return level
    }
}
