/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import DatadogInternal

internal let extendedEvaluationDetailsMetadataKey = "__dd_extended_evaluation_details"

internal struct RoutedFeatureWireEntry: Equatable, Codable {
    let key: AnyValue?
    let value: AnyValue?

    init(key: String, value: AnyValue) {
        self.key = .string(key)
        self.value = value
    }

    private enum CodingKeys: String, CodingKey { case key = "k", value = "v" }

    init(from decoder: any Decoder) throws {
        guard case .dictionary(let entry)? = try? AnyValue(from: decoder) else {
            key = nil
            value = nil
            return
        }
        key = entry["k"]
        value = entry["v"]
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encodeIfPresent(key, forKey: .key)
        try values.encodeIfPresent(value, forKey: .value)
    }
}

internal struct RoutedFeatureWireIndex: Equatable, Codable {
    let value: AnyValue?

    init(_ value: Int) {
        self.value = .int(value)
    }

    init(from decoder: any Decoder) throws {
        value = try? AnyValue(from: decoder)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

internal struct RoutedFeaturesWire: Equatable, Codable {
    let values: [RoutedFeatureWireEntry]
    let publicHook: [RoutedFeatureWireIndex]?
    let exposureEvent: [RoutedFeatureWireIndex]?
    let evaluationEvent: [RoutedFeatureWireIndex]?

    init(
        values: [RoutedFeatureWireEntry],
        publicHook: [Int]? = nil,
        exposureEvent: [Int]? = nil,
        evaluationEvent: [Int]? = nil
    ) {
        self.values = values
        self.publicHook = publicHook?.map(RoutedFeatureWireIndex.init)
        self.exposureEvent = exposureEvent?.map(RoutedFeatureWireIndex.init)
        self.evaluationEvent = evaluationEvent?.map(RoutedFeatureWireIndex.init)
    }

    private enum CodingKeys: String, CodingKey {
        case values = "v", publicHook = "h", exposureEvent = "x", evaluationEvent = "e"
    }
}

internal struct ParentEvaluationDetailsWire: Equatable, Codable {
    let flagKey: String
    let value: AnyValue?
    let valueType: DatadogFlagValueType?
    let variant: String?
    let reason: String
    let errorCode: OpenFeatureErrorCode?
    let sanitizedErrorMessage: String?
    let allocationKey: String?
    let targetingRuleKey: String?
    let serialId: Int64?
    let doLog: Bool
    let isPresentInAssignment: Bool
    let exposureCacheHit: Bool?
    let features: RoutedFeaturesWire?
    let featuresWereMalformed: Bool

    init(
        flagKey: String,
        reason: String,
        doLog: Bool,
        isPresentInAssignment: Bool,
        value: AnyValue? = nil,
        valueType: DatadogFlagValueType? = nil,
        variant: String? = nil,
        errorCode: OpenFeatureErrorCode? = nil,
        sanitizedErrorMessage: String? = nil,
        allocationKey: String? = nil,
        targetingRuleKey: String? = nil,
        serialId: Int64? = nil,
        exposureCacheHit: Bool? = nil,
        features: RoutedFeaturesWire? = nil,
        featuresWereMalformed: Bool = false
    ) {
        self.flagKey = flagKey
        self.value = value
        self.valueType = valueType
        self.variant = variant
        self.reason = reason
        self.errorCode = errorCode
        self.sanitizedErrorMessage = sanitizedErrorMessage
        self.allocationKey = allocationKey
        self.targetingRuleKey = targetingRuleKey
        self.serialId = serialId
        self.doLog = doLog
        self.isPresentInAssignment = isPresentInAssignment
        self.exposureCacheHit = exposureCacheHit
        self.features = features
        self.featuresWereMalformed = featuresWereMalformed
    }

    private enum CodingKeys: String, CodingKey {
        case flagKey = "k", value = "v", valueType = "t", variant = "vr", reason = "r", errorCode = "ec"
        case sanitizedErrorMessage = "em", allocationKey = "a", targetingRuleKey = "tr", serialId = "s"
        case doLog = "l", isPresentInAssignment = "p", exposureCacheHit = "c", features = "f"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let rawError = try values.decodeIfPresent(String.self, forKey: .errorCode)
        let serialId: Int64?
        if !values.contains(.serialId) {
            serialId = nil
        } else if try values.decodeNil(forKey: .serialId) {
            serialId = nil
        } else {
            serialId = try values.decode(Int64.self, forKey: .serialId)
        }
        let features: RoutedFeaturesWire?
        let featuresWereMalformed: Bool
        if values.contains(.features), !(try values.decodeNil(forKey: .features)) {
            features = try? values.decode(RoutedFeaturesWire.self, forKey: .features)
            featuresWereMalformed = features == nil
        } else {
            features = nil
            featuresWereMalformed = false
        }
        let decodedValue = try values.decodeIfPresent(AnyValue.self, forKey: .value)
        let decodedValueType = try values.decodeIfPresent(DatadogFlagValueType.self, forKey: .valueType)
        let normalizedValue: AnyValue?
        if case .double? = decodedValueType,
           case .int(let value)? = decodedValue {
            normalizedValue = .double(Double(value))
        } else {
            normalizedValue = decodedValue
        }
        self.init(
            flagKey: try values.decode(String.self, forKey: .flagKey),
            reason: try values.decode(String.self, forKey: .reason),
            doLog: try values.decode(Bool.self, forKey: .doLog),
            isPresentInAssignment: try values.decode(Bool.self, forKey: .isPresentInAssignment),
            value: normalizedValue,
            valueType: decodedValueType,
            variant: try values.decodeIfPresent(String.self, forKey: .variant),
            errorCode: rawError.map { OpenFeatureErrorCode(rawValue: $0) ?? .general },
            sanitizedErrorMessage: try values.decodeIfPresent(String.self, forKey: .sanitizedErrorMessage),
            allocationKey: try values.decodeIfPresent(String.self, forKey: .allocationKey),
            targetingRuleKey: try values.decodeIfPresent(String.self, forKey: .targetingRuleKey),
            serialId: serialId,
            exposureCacheHit: try values.decodeIfPresent(Bool.self, forKey: .exposureCacheHit),
            features: features,
            featuresWereMalformed: featuresWereMalformed
        )
    }
}

internal struct ExtendedEvaluationDetailsWire: Equatable, Codable {
    let version: Int
    let parentEvaluations: [ParentEvaluationDetailsWire]

    init(parentEvaluations: [ParentEvaluationDetailsWire]) {
        version = 1
        self.parentEvaluations = parentEvaluations
    }

    private enum CodingKeys: String, CodingKey { case version = "v", parentEvaluations = "p" }
}

internal struct ExtendedEvaluationDetails<Value: Equatable>: Equatable {
    let root: DatadogFlagEvaluationDetails<Value>
    let parentEvaluations: [DatadogFlagEvaluationDetails<AnyValue>]
}

internal enum ExtendedEvaluationDetailsCodec {
    private static let maxBytes = 64 * 1_024
    private static let maxParents = 64

    private struct LossyParent: Decodable {
        let value: ParentEvaluationDetailsWire?

        init(from decoder: any Decoder) throws {
            value = try? ParentEvaluationDetailsWire(from: decoder)
        }
    }

    private struct DecodedEnvelope: Decodable {
        let version: Int
        let parents: [LossyParent]

        private enum CodingKeys: String, CodingKey { case version = "v", parents = "p" }
    }

    static func encode(_ wire: ExtendedEvaluationDetailsWire) -> String? {
        guard wire.version == 1, wire.parentEvaluations.count <= maxParents,
              wire.parentEvaluations.allSatisfy(validParent),
              let data = try? makeEncoder().encode(wire),
              data.count <= maxBytes
        else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func decode(_ encoded: String?, warn: (String) -> Void = { _ in }) -> ExtendedEvaluationDetailsWire? {
        guard let encoded, encoded.utf8.count <= maxBytes,
              let data = encoded.data(using: .utf8),
              let envelope = try? JSONDecoder().decode(DecodedEnvelope.self, from: data)
        else {
            if encoded != nil { warn("Invalid extended evaluation details envelope; parent telemetry was dropped") }
            return nil
        }
        guard envelope.version == 1 else {
            warn("Unsupported extended evaluation details version; parent telemetry was dropped")
            return nil
        }
        guard envelope.parents.count <= maxParents else {
            warn("Invalid extended evaluation details parents; parent telemetry was dropped")
            return nil
        }

        var droppedParent = false
        let parents = envelope.parents.compactMap { lossy -> ParentEvaluationDetailsWire? in
            guard let parent = lossy.value, validParent(parent)
            else {
                droppedParent = true
                return nil
            }
            return parent
        }
        if droppedParent { warn("Invalid parent evaluation details were dropped") }
        return ExtendedEvaluationDetailsWire(parentEvaluations: parents)
    }

    static func rehydrate<Value: Equatable>(
        _ input: DatadogFlagEvaluationInput<Value>,
        fallbackEvaluatedAtMs: Int64,
        warn: (String) -> Void = { _ in }
    ) -> ExtendedEvaluationDetails<Value> {
        let root = DatadogFlagEvaluationNormalizer.rehydrate(
            input,
            fallbackEvaluatedAtMs: fallbackEvaluatedAtMs,
            warn: warn
        )
        let encoded: String?
        if case .string(let value) = input.flagMetadata[extendedEvaluationDetailsMetadataKey] {
            encoded = value
        } else {
            encoded = nil
        }
        guard let parents = decode(encoded, warn: warn)?.parentEvaluations else {
            return ExtendedEvaluationDetails(root: root, parentEvaluations: [])
        }

        var malformedFeatureLookup = false
        let runtimeParents = parents.map { parent in
            if parent.featuresWereMalformed { malformedFeatureLookup = true }
            return DatadogFlagEvaluationDetails<AnyValue>(
                flagKey: parent.flagKey,
                value: parent.value,
                valueType: parent.valueType,
                variant: parent.variant,
                reason: parent.reason,
                errorCode: parent.errorCode,
                errorMessage: parent.sanitizedErrorMessage,
                evaluatedAtMs: root.evaluatedAtMs,
                telemetryPolicy: root.telemetryPolicy,
                allocationKey: parent.allocationKey,
                targetingRuleKey: parent.targetingRuleKey,
                serialId: parent.serialId,
                doLog: parent.doLog,
                isPresentInAssignment: parent.isPresentInAssignment,
                exposureCacheHit: parent.exposureCacheHit,
                features: parent.features.map { features in
                    runtimeFeatures(features) { malformedFeatureLookup = true }
                }
            )
        }
        if malformedFeatureLookup { warn("Invalid routed feature references were ignored") }
        return ExtendedEvaluationDetails(root: root, parentEvaluations: runtimeParents)
    }

    private static func makeEncoder() -> JSONEncoder {
        JSONEncoder()
    }

    private static func validParent(_ parent: ParentEvaluationDetailsWire) -> Bool {
        !parent.flagKey.isEmpty && !parent.reason.isEmpty
    }

    private static func runtimeFeatures(
        _ features: RoutedFeaturesWire,
        malformed: () -> Void
    ) -> RoutedFeatureMaps {
        func route(_ indices: [RoutedFeatureWireIndex]?) -> [String: AnyValue]? {
            guard let indices else {
                return nil
            }
            var result: [String: AnyValue] = [:]
            for rawIndex in indices {
                guard case .int(let index)? = rawIndex.value,
                      features.values.indices.contains(index),
                      case .string(let key)? = features.values[index].key,
                      let value = features.values[index].value,
                      isFeatureValue(value)
                else {
                    malformed()
                    continue
                }
                result[key] = value
            }
            return result
        }
        return RoutedFeatureMaps(
            publicHook: route(features.publicHook),
            exposureEvent: route(features.exposureEvent),
            evaluationEvent: route(features.evaluationEvent)
        )
    }

    private static func isFeatureValue(_ value: AnyValue) -> Bool {
        switch value {
        case .string, .bool, .int: return true
        case .double(let value): return value.isFinite
        default: return false
        }
    }
}
