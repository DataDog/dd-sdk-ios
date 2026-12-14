/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

public protocol FlagsClientInternal: AnyObject {
    /// Resolves a flag without emitting evaluation, RUM, or exposure telemetry. Provider adapters must call
    /// `observeEvaluation(_:context:)` once from their final lifecycle hook.
    @_spi(Internal)
    func resolveDetails<T>(key: String, defaultValue: T) -> FlagDetailsWithExposure<T>? where T: Equatable, T: FlagValue

    /// Emits telemetry for the final result supplied by a provider lifecycle hook.
    @_spi(Internal)
    func observeEvaluation(_ evaluation: FlagEvaluationObservation, context: FlagsEvaluationContext)

    /// Evaluates like `getDetails(key:defaultValue:)`, records and sends the exposure the same way,
    /// and returns the exposure decision for the Datadog OpenFeature provider's exposure hook.
    /// Returns nil for a client that cannot evaluate.
    /// > Warning: This is an internal method and can break in the future.
    @_spi(Internal)
    func getDetailsWithExposure<T>(key: String, defaultValue: T) -> FlagDetailsWithExposure<T>? where T: Equatable, T: FlagValue

    /// Omits numeric assignments without a representable Integer or Double value.
    /// > Warning: This is an internal method and can break in the future.
    @_spi(Internal)
    func getFlagAssignments() -> [String: FlagAssignment]?

    /// Returns the readable assignments and the `observeFullEvaluationData` consent of the configuration they came from.
    /// Returns nil in the error state and when the readable configuration is missing or obfuscated.
    /// Cache both together, and use that consent for missing-flag evaluations.
    /// Omits numeric assignments without a representable Integer or Double value.
    /// > Warning: This is an internal method and can break in the future.
    @_spi(Internal)
    func getFlagAssignmentsWithConsent() -> (assignments: [String: FlagAssignment], observeFullEvaluationData: Bool)?

    /// Records exposure, evaluation, and RUM tracking according to the enabled native features.
    /// Use the separate operations below for independently selected tracking hooks.
    /// > Warning: This is an internal method and can break in the future.
    @_spi(Internal)
    func sendFlagEvaluation(key: String, assignment: FlagAssignment, context: FlagsEvaluationContext)

    /// Records only an exposure, using the assignment and context captured by the caller.
    /// Does not fetch configuration, record an evaluation event, or report to RUM.
    /// > Warning: This is an internal method and can break in the future.
    @_spi(Internal)
    func sendFlagExposure(key: String, assignment: FlagAssignment, context: FlagsEvaluationContext)

    /// Records only an evaluation event. A missing assignment represents a runtime default and reports in protected mode.
    /// For a present assignment, its `observeFullEvaluationData` selects the mode: full mode sends the raw targeting key
    /// and the context attributes, and protected mode sends the hashed key and omits the attributes.
    /// Respects the client's telemetry opt-out configuration using the supplied context.
    /// `errorCode` must be an OpenFeature error code; unrecognized codes are reported as `GENERAL`.
    /// Does not fetch configuration, record an exposure, or report to RUM.
    /// > Warning: This is an internal method and can break in the future.
    @_spi(Internal)
    func sendFlagEvaluationEvent(key: String, assignment: FlagAssignment?, context: FlagsEvaluationContext, errorCode: String?)

    /// Records only an evaluation event with the consent the caller captured with its assignments, never the
    /// current configuration. A nil `telemetryTargetingKey` omits the key; the context still controls opt-out.
    /// > Warning: This is an internal method and can break in the future.
    @_spi(Internal)
    func sendFlagEvaluationEvent(
        key: String,
        assignment: FlagAssignment?,
        context: FlagsEvaluationContext,
        telemetryTargetingKey: String?,
        observeFullEvaluationData: Bool,
        errorCode: String?
    )

    /// Records only a RUM flag annotation. Subject evaluation opt-out anonymizes evaluation events but does not
    /// suppress this flag-and-variant annotation; client-level evaluation tracking still applies.
    /// Does not fetch configuration, record an exposure, or record an evaluation event.
    /// > Warning: This is an internal method and can break in the future.
    @_spi(Internal)
    func sendFlagRUMEvaluation(key: String, variant: String, context: FlagsEvaluationContext)
}

extension FlagsClientInternal {
    @_spi(Internal)
    public func resolveDetails<T>(key: String, defaultValue: T) -> FlagDetailsWithExposure<T>? where T: Equatable, T: FlagValue {
        nil
    }

    @_spi(Internal)
    public func observeEvaluation(_ evaluation: FlagEvaluationObservation, context: FlagsEvaluationContext) {}

    @_spi(Internal)
    public func getDetailsWithExposure<T>(key: String, defaultValue: T) -> FlagDetailsWithExposure<T>? where T: Equatable, T: FlagValue {
        nil
    }

    @_spi(Internal)
    public func getFlagAssignments() -> [String: FlagAssignment]? {
        // no-op
        return nil
    }

    @_spi(Internal)
    public func sendFlagEvaluation(key: String, assignment: FlagAssignment, context: FlagsEvaluationContext) {
        // no-op
    }

    @_spi(Internal)
    public func sendFlagExposure(key: String, assignment: FlagAssignment, context: FlagsEvaluationContext) {
        // no-op
    }

    @_spi(Internal)
    public func sendFlagEvaluationEvent(key: String, assignment: FlagAssignment?, context: FlagsEvaluationContext, errorCode: String?) {
        // no-op
    }

    @_spi(Internal)
    public func sendFlagRUMEvaluation(key: String, variant: String, context: FlagsEvaluationContext) {
        // no-op
    }
}

/// The final root evaluation supplied by a provider final hook.
@_spi(Internal)
public struct FlagEvaluationObservation: Equatable {
    public let flagKey: String
    public let value: AnyValue?
    public let variant: String?
    public let reason: String
    public let errorCode: String?
    public let allocationKey: String?
    /// The evaluation-time key for telemetry.
    /// Nil means no targeting key was present; an empty string is a present key.
    public let telemetryTargetingKey: String?
    public let flagMetadata: [String: AnyValue]
    public let valueType: String?
    public let doLog: Bool
    public let serialID: Int64?
    /// The raw evaluation-time cache verdict, independent of the public exposure-hook eligibility filter.
    public let exposureCacheHit: Bool?

    public init(
        flagKey: String,
        value: AnyValue?,
        variant: String?,
        reason: String,
        errorCode: String?,
        allocationKey: String?,
        flagMetadata: [String: AnyValue],
        valueType: String?,
        doLog: Bool,
        serialID: Int64?,
        exposureCacheHit: Bool?,
        telemetryTargetingKey: String? = nil
    ) {
        self.flagKey = flagKey
        self.value = value
        self.variant = variant
        self.reason = reason
        self.errorCode = errorCode
        self.allocationKey = allocationKey
        self.telemetryTargetingKey = telemetryTargetingKey
        self.flagMetadata = flagMetadata
        self.valueType = valueType
        self.doLog = doLog
        self.serialID = serialID
        self.exposureCacheHit = exposureCacheHit
    }
}

extension FlagsClientInternal {
    @_spi(Internal)
    public func getFlagAssignmentsWithConsent() -> (assignments: [String: FlagAssignment], observeFullEvaluationData: Bool)? {
        nil
    }

    @_spi(Internal)
    public func sendFlagEvaluationEvent(
        key: String,
        assignment: FlagAssignment?,
        context: FlagsEvaluationContext,
        telemetryTargetingKey: String?,
        observeFullEvaluationData: Bool,
        errorCode: String?
    ) {
        // no-op
    }
}

/// The exposure decision of one evaluation, for the Datadog OpenFeature provider.
@_spi(Internal)
public struct FlagExposureDecision: Equatable {
    /// A successful evaluation of an allocation that logs exposures, with a non-blank allocation key and variant.
    public let isExposure: Bool
    /// For an exposure, this client's exposure cache holds the same allocation, variant and serial ID
    /// for the subject and flag.
    public let isCacheHit: Bool
    /// The targeting key of the evaluation, or `nil` for an evaluation made before any context was set.
    public let targetingKey: String?
    /// `HOOK` features of the selected split, keyed by feature key without prefix.
    public let features: [String: AnyValue]

    /// A new exposure: `isExposure` and a cache miss.
    public var shouldSend: Bool { isExposure && !isCacheHit }

    public init(isExposure: Bool, isCacheHit: Bool, targetingKey: String?, features: [String: AnyValue]) {
        self.isExposure = isExposure
        self.isCacheHit = isCacheHit
        self.targetingKey = targetingKey
        self.features = features
    }
}

/// An evaluation result with its exposure decision.
@_spi(Internal)
public struct FlagDetailsWithExposure<T: Equatable> {
    public let details: FlagDetails<T>
    public let exposure: FlagExposureDecision
    /// Root evaluation facts for provider adapters. This is internal SPI, not customer metadata.
    public let telemetry: FlagEvaluationTelemetry?

    public init(
        details: FlagDetails<T>,
        exposure: FlagExposureDecision,
        telemetry: FlagEvaluationTelemetry? = nil
    ) {
        self.details = details
        self.exposure = exposure
        self.telemetry = telemetry
    }
}

/// Root facts projected into provider-owned OpenFeature metadata.
@_spi(Internal)
public struct FlagEvaluationTelemetry: Equatable {
    public let evaluatedAtMs: Int64
    public let evaluationsPolicy: String
    public let exposuresPolicy: String
    public let observeFullEvaluationData: Bool
    public let valueType: String?
    public let doLog: Bool
    /// The raw evaluation-time cache verdict, independent of public exposure-hook eligibility.
    public let exposureCacheHit: Bool?
    /// The telemetry error when it intentionally differs from the public evaluation error.
    public let telemetryErrorCode: String?
    public let serialID: Int64?
    public let targetingRuleKey: String?
    /// Compact dependent-parent envelope projected into provider-owned metadata.
    public let extendedEvaluationDetails: String?
    /// Existing root routing decisions carried only across the internal SDK/provider boundary.
    public let exposureFeatures: [String: AnyValue]
    public let evaluationFeatures: [String: AnyValue]

    public init(
        evaluatedAtMs: Int64,
        evaluationsPolicy: String,
        exposuresPolicy: String,
        observeFullEvaluationData: Bool,
        valueType: String?,
        doLog: Bool,
        exposureCacheHit: Bool?,
        serialID: Int64?,
        targetingRuleKey: String?,
        exposureFeatures: [String: AnyValue],
        evaluationFeatures: [String: AnyValue],
        telemetryErrorCode: String? = nil,
        extendedEvaluationDetails: String? = nil
    ) {
        self.evaluatedAtMs = evaluatedAtMs
        self.evaluationsPolicy = evaluationsPolicy
        self.exposuresPolicy = exposuresPolicy
        self.observeFullEvaluationData = observeFullEvaluationData
        self.valueType = valueType
        self.doLog = doLog
        self.exposureCacheHit = exposureCacheHit
        self.telemetryErrorCode = telemetryErrorCode
        self.serialID = serialID
        self.targetingRuleKey = targetingRuleKey
        self.exposureFeatures = exposureFeatures
        self.evaluationFeatures = evaluationFeatures
        self.extendedEvaluationDetails = extendedEvaluationDetails
    }

    /// Flat metadata consumed by a provider final hook. FULL categories are omitted.
    public var flagMetadata: [String: AnyValue] {
        let policy = TelemetryPolicy(
            evaluations: TelemetryDetailLevel(rawValue: evaluationsPolicy) ?? .none,
            exposures: TelemetryDetailLevel(rawValue: exposuresPolicy) ?? .none
        )
        var metadata = DatadogFlagEvaluationMetadata.adding(
            policy: policy,
            evaluatedAtMs: evaluatedAtMs,
            legacyObserveFullEvaluationData: observeFullEvaluationData,
            to: [:]
        )
        if let extendedEvaluationDetails {
            metadata[extendedEvaluationDetailsMetadataKey] = .string(extendedEvaluationDetails)
        }
        return metadata
    }
}
