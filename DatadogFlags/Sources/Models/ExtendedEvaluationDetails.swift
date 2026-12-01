/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

internal let extendedEvaluationDetailsMetadataKey = "__dd_extended_evaluation_details"

internal enum EvaluationValueType: String, Codable {
    case boolean, string, integer, double, object
}

internal enum OpenFeatureErrorCode: String, Codable {
    case providerNotReady = "PROVIDER_NOT_READY"
    case providerFatal = "PROVIDER_FATAL"
    case flagNotFound = "FLAG_NOT_FOUND"
    case parseError = "PARSE_ERROR"
    case typeMismatch = "TYPE_MISMATCH"
    case targetingKeyMissing = "TARGETING_KEY_MISSING"
    case invalidContext = "INVALID_CONTEXT"
    case general = "GENERAL"
}

internal struct FeatureEntry: Equatable, Codable {
    let key: String
    let value: AnyValue

    init(_ key: String, _ value: AnyValue) {
        self.key = key
        self.value = value
    }

    init(from decoder: Decoder) throws {
        var values = try decoder.unkeyedContainer()
        key = try values.decode(String.self)
        value = try values.decode(AnyValue.self)
        guard values.isAtEnd else { throw EnvelopeError.invalid }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.unkeyedContainer()
        try values.encode(key)
        try values.encode(value)
    }
}

internal struct RoutedFeaturesWire: Equatable, Codable {
    let values: [FeatureEntry]
    let publicHook: [Int]?
    let exposureEvent: [Int]?
    let evaluationEvent: [Int]?
}

internal struct RoutedFeatures: Equatable {
    let publicHook: [String: AnyValue]?
    let exposureEvent: [String: AnyValue]?
    let evaluationEvent: [String: AnyValue]?
}

internal struct ParentEvaluationDetailsWire: Equatable, Codable {
    let flagKey: String
    let value: AnyValue?
    let valueType: EvaluationValueType?
    let variant: String?
    let reason: String
    let errorCode: OpenFeatureErrorCode?
    let sanitizedErrorMessage: String?
    let allocationKey: String?
    let targetingRuleKey: String?
    let serialId: Double?
    let doLog: Bool
    let isPresentInAssignment: Bool
    let exposureCacheHit: Bool?
    let features: RoutedFeaturesWire?

    init(
        flagKey: String,
        value: AnyValue?,
        valueType: EvaluationValueType?,
        variant: String?,
        reason: String,
        errorCode: OpenFeatureErrorCode?,
        sanitizedErrorMessage: String?,
        allocationKey: String?,
        targetingRuleKey: String?,
        serialId: Double?,
        doLog: Bool,
        isPresentInAssignment: Bool,
        exposureCacheHit: Bool?,
        features: RoutedFeaturesWire?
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
    }

    private enum CodingKeys: String, CodingKey {
        case flagKey, value, valueType, variant, reason, errorCode, sanitizedErrorMessage, allocationKey
        case targetingRuleKey, serialId, doLog, isPresentInAssignment, exposureCacheHit, features
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            flagKey: try values.decode(String.self, forKey: .flagKey),
            value: values.contains(.value) ? try values.decode(AnyValue.self, forKey: .value) : nil,
            valueType: try values.decodeIfPresent(EvaluationValueType.self, forKey: .valueType),
            variant: try values.decodeIfPresent(String.self, forKey: .variant),
            reason: try values.decode(String.self, forKey: .reason),
            errorCode: try values.decodeIfPresent(OpenFeatureErrorCode.self, forKey: .errorCode),
            sanitizedErrorMessage: try values.decodeIfPresent(String.self, forKey: .sanitizedErrorMessage),
            allocationKey: try values.decodeIfPresent(String.self, forKey: .allocationKey),
            targetingRuleKey: try values.decodeIfPresent(String.self, forKey: .targetingRuleKey),
            serialId: try values.decodeIfPresent(Double.self, forKey: .serialId),
            doLog: try values.decode(Bool.self, forKey: .doLog),
            isPresentInAssignment: try values.decode(Bool.self, forKey: .isPresentInAssignment),
            exposureCacheHit: try values.decodeIfPresent(Bool.self, forKey: .exposureCacheHit),
            features: try values.decodeIfPresent(RoutedFeaturesWire.self, forKey: .features)
        )
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(flagKey, forKey: .flagKey)
        if let value { try values.encode(value, forKey: .value) }
        try values.encodeIfPresent(valueType, forKey: .valueType)
        try values.encodeIfPresent(variant, forKey: .variant)
        try values.encode(reason, forKey: .reason)
        try values.encodeIfPresent(errorCode, forKey: .errorCode)
        try values.encodeIfPresent(sanitizedErrorMessage, forKey: .sanitizedErrorMessage)
        try values.encodeIfPresent(allocationKey, forKey: .allocationKey)
        try values.encodeIfPresent(targetingRuleKey, forKey: .targetingRuleKey)
        try values.encodeIfPresent(serialId, forKey: .serialId)
        try values.encode(doLog, forKey: .doLog)
        try values.encode(isPresentInAssignment, forKey: .isPresentInAssignment)
        try values.encodeIfPresent(exposureCacheHit, forKey: .exposureCacheHit)
        try values.encodeIfPresent(features, forKey: .features)
    }
}

internal struct ExtendedEvaluationDetailsWire: Equatable, Codable {
    let version: Int
    let evaluatedAtMs: Int64
    let observeFullEvaluationData: Bool
    let parentEvaluations: [ParentEvaluationDetailsWire]

    init(evaluatedAtMs: Int64, observeFullEvaluationData: Bool, parentEvaluations: [ParentEvaluationDetailsWire]) {
        self.version = 1
        self.evaluatedAtMs = evaluatedAtMs
        self.observeFullEvaluationData = observeFullEvaluationData
        self.parentEvaluations = parentEvaluations
    }
}

internal struct DatadogEvaluationDetails: Equatable {
    let flagKey: String
    let value: AnyValue?
    let valueType: EvaluationValueType?
    let variant: String?
    let reason: String
    let errorCode: OpenFeatureErrorCode?
    let errorMessage: String?
    let evaluatedAtMs: Int64
    let observeFullEvaluationData: Bool
    let allocationKey: String?
    let targetingRuleKey: String?
    let serialId: Double?
    let doLog: Bool
    let isPresentInAssignment: Bool
    let exposureCacheHit: Bool?
    let features: RoutedFeatures?
}

internal struct RootEvaluationDetails {
    let details: DatadogEvaluationDetails
    let flagMetadata: [String: AnyValue]
}

internal struct ExtendedEvaluationDetails: Equatable {
    let root: DatadogEvaluationDetails
    let parentEvaluations: [DatadogEvaluationDetails]
}

private enum EnvelopeError: Error { case invalid }

internal enum ExtendedEvaluationDetailsCodec {
    private static let maxBytes = 64 * 1_024
    private static let maxParents = 64
    private static let maxString = 2 * 1_024
    private static let maxFeatureKey = 256
    private static let maxFeatures = 128
    private static let maxDepth = 16
    private static let maxNodes = 2 * 1_024
    private static let maxSafeInteger: Int64 = 9_007_199_254_740_991

    static func encode(_ wire: ExtendedEvaluationDetailsWire) -> String? {
        guard let normalized = normalize(wire) else {
            return nil
        }
        let result = canonicalEnvelope(normalized)
        return result.utf8.count <= maxBytes ? result : nil
    }

    static func decode(_ encoded: String?) -> ExtendedEvaluationDetailsWire? {
        guard let encoded, encoded.utf8.count <= maxBytes,
              let data = encoded.data(using: .utf8),
              !hasInvalidOptionalNull(data),
              let decoded = try? JSONDecoder().decode(ExtendedEvaluationDetailsWire.self, from: data)
        else {
            return nil
        }
        return normalize(decoded)
    }

    private static func hasInvalidOptionalNull(_ data: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let envelope = object as? [String: Any],
              let parents = envelope["parentEvaluations"] as? [[String: Any]]
        else { return true }
        let optionalParentKeys = [
            "valueType", "variant", "errorCode", "sanitizedErrorMessage", "allocationKey",
            "targetingRuleKey", "serialId", "exposureCacheHit", "features"
        ]
        let optionalRouteKeys = ["publicHook", "exposureEvent", "evaluationEvent"]
        for parent in parents {
            if optionalParentKeys.contains(where: { parent[$0] is NSNull }) {
                return true
            }
            if let features = parent["features"] as? [String: Any],
               optionalRouteKeys.contains(where: { features[$0] is NSNull }) { return true }
        }
        return false
    }

    static func rehydrate(_ root: RootEvaluationDetails) -> ExtendedEvaluationDetails {
        let encoded: String?
        if case .string(let value) = root.flagMetadata[extendedEvaluationDetailsMetadataKey] {
            encoded = value
        } else {
            encoded = nil
        }
        guard let wire = decode(encoded) else {
            return ExtendedEvaluationDetails(root: root.details, parentEvaluations: [])
        }
        let parents = wire.parentEvaluations.map { parent in
            DatadogEvaluationDetails(
                flagKey: parent.flagKey,
                value: parent.value,
                valueType: parent.valueType,
                variant: parent.variant,
                reason: parent.reason,
                errorCode: parent.errorCode,
                errorMessage: parent.sanitizedErrorMessage,
                evaluatedAtMs: wire.evaluatedAtMs,
                observeFullEvaluationData: wire.observeFullEvaluationData,
                allocationKey: parent.allocationKey,
                targetingRuleKey: parent.targetingRuleKey,
                serialId: parent.serialId,
                doLog: parent.doLog,
                isPresentInAssignment: parent.isPresentInAssignment,
                exposureCacheHit: parent.exposureCacheHit,
                features: parent.features.map(runtimeFeatures)
            )
        }
        return ExtendedEvaluationDetails(root: root.details, parentEvaluations: parents)
    }

    private static func normalize(_ wire: ExtendedEvaluationDetailsWire) -> ExtendedEvaluationDetailsWire? {
        guard wire.version == 1, wire.evaluatedAtMs >= 0, wire.evaluatedAtMs <= maxSafeInteger,
              wire.parentEvaluations.count <= maxParents
        else {
            return nil
        }
        var parents: [ParentEvaluationDetailsWire] = []
        for parent in wire.parentEvaluations {
            guard let normalized = normalize(parent) else {
                return nil
            }
            parents.append(normalized)
        }
        return ExtendedEvaluationDetailsWire(
            evaluatedAtMs: wire.evaluatedAtMs,
            observeFullEvaluationData: wire.observeFullEvaluationData,
            parentEvaluations: parents
        )
    }

    private static func normalize(_ parent: ParentEvaluationDetailsWire) -> ParentEvaluationDetailsWire? {
        guard bounded(parent.flagKey), bounded(parent.reason) else {
            return nil
        }
        for value in [parent.variant, parent.sanitizedErrorMessage, parent.allocationKey, parent.targetingRuleKey] {
            if let value, !bounded(value) {
                return nil
            }
        }
        if let serialId = parent.serialId, !serialId.isFinite {
            return nil
        }
        if let value = parent.value, !boundedValue(value) {
            return nil
        }
        guard let features = normalizedFeatures(parent.features) else {
            return nil
        }
        return ParentEvaluationDetailsWire(
            flagKey: parent.flagKey,
            value: parent.value,
            valueType: parent.valueType,
            variant: parent.variant,
            reason: parent.reason,
            errorCode: parent.errorCode,
            sanitizedErrorMessage: parent.sanitizedErrorMessage,
            allocationKey: parent.allocationKey,
            targetingRuleKey: parent.targetingRuleKey,
            serialId: parent.serialId,
            doLog: parent.doLog,
            isPresentInAssignment: parent.isPresentInAssignment,
            exposureCacheHit: parent.exposureCacheHit,
            features: features
        )
    }

    /// A nil input is valid and returns a double-optional sentinel through the caller's guard.
    private static func normalizedFeatures(_ features: RoutedFeaturesWire?) -> RoutedFeaturesWire?? {
        guard let features else {
            return .some(nil)
        }
        guard features.values.count <= maxFeatures,
              Set(features.values.map(\.key)).count == features.values.count,
              features.values.allSatisfy({ bounded($0.key, max: maxFeatureKey) && featureValue($0.value) })
        else {
            return nil
        }
        let ordered = features.values.enumerated().sorted { $0.element.key < $1.element.key }
        let remap = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($0.element.offset, $0.offset) })
        func route(_ indices: [Int]?) -> [Int]?? {
            guard let indices else {
                return .some(nil)
            }
            guard Set(indices).count == indices.count,
                  indices.allSatisfy({ features.values.indices.contains($0) })
            else {
                return nil
            }
            var result: [Int] = []
            for index in indices {
                guard let mapped = remap[index] else {
                    return nil
                }
                result.append(mapped)
            }
            let sorted = result.sorted()
            return .some(sorted.isEmpty ? nil : sorted)
        }
        guard let publicHook = route(features.publicHook),
              let exposureEvent = route(features.exposureEvent),
              let evaluationEvent = route(features.evaluationEvent)
        else {
            return nil
        }
        return .some(RoutedFeaturesWire(
            values: ordered.map(\.element),
            publicHook: publicHook,
            exposureEvent: exposureEvent,
            evaluationEvent: evaluationEvent
        ))
    }

    private static func runtimeFeatures(_ features: RoutedFeaturesWire) -> RoutedFeatures {
        func route(_ indices: [Int]?) -> [String: AnyValue]? {
            indices.map { Dictionary(uniqueKeysWithValues: $0.map { (features.values[$0].key, features.values[$0].value) }) }
        }
        return RoutedFeatures(publicHook: route(features.publicHook), exposureEvent: route(features.exposureEvent), evaluationEvent: route(features.evaluationEvent))
    }

    private static func boundedValue(_ value: AnyValue, nodes: inout Int, depth: Int = 0) -> Bool {
        guard depth <= maxDepth else {
            return false
        }
        nodes += 1
        guard nodes <= maxNodes else {
            return false
        }
        switch value {
        case .string(let value):
            return value.utf16.count <= maxString
        case .double(let value):
            return value.isFinite
        case .dictionary(let value):
            return value.allSatisfy {
                $0.key.utf16.count <= maxFeatureKey && boundedValue($0.value, nodes: &nodes, depth: depth + 1)
            }
        case .array(let value):
            return value.allSatisfy { boundedValue($0, nodes: &nodes, depth: depth + 1) }
        default:
            return true
        }
    }

    private static func boundedValue(_ value: AnyValue) -> Bool {
        var nodes = 0
        return boundedValue(value, nodes: &nodes)
    }
    private static func featureValue(_ value: AnyValue) -> Bool {
        switch value {
        case .string(let value):
            return value.utf16.count <= maxString
        case .bool:
            return true
        case .double(let value):
            return value.isFinite
        case .int:
            return true
        default:
            return false
        }
    }
    private static func bounded(_ value: String, max: Int = maxString) -> Bool { !value.isEmpty && value.utf16.count <= max }

    private static func canonicalEnvelope(_ wire: ExtendedEvaluationDetailsWire) -> String {
        "{\"version\":1,\"evaluatedAtMs\":\(wire.evaluatedAtMs),\"observeFullEvaluationData\":\(wire.observeFullEvaluationData),\"parentEvaluations\":[\(wire.parentEvaluations.map(canonicalParent).joined(separator: ","))]}"
    }

    private static func canonicalParent(_ parent: ParentEvaluationDetailsWire) -> String {
        var fields = ["\"flagKey\":\(json(parent.flagKey))"]
        if let value = parent.value { fields.append("\"value\":\(json(value))") }
        if let value = parent.valueType { fields.append("\"valueType\":\(json(value.rawValue))") }
        if let value = parent.variant { fields.append("\"variant\":\(json(value))") }
        fields.append("\"reason\":\(json(parent.reason))")
        if let value = parent.errorCode { fields.append("\"errorCode\":\(json(value.rawValue))") }
        if let value = parent.sanitizedErrorMessage { fields.append("\"sanitizedErrorMessage\":\(json(value))") }
        if let value = parent.allocationKey { fields.append("\"allocationKey\":\(json(value))") }
        if let value = parent.targetingRuleKey { fields.append("\"targetingRuleKey\":\(json(value))") }
        if let value = parent.serialId { fields.append("\"serialId\":\(number(value))") }
        fields.append("\"doLog\":\(parent.doLog)")
        fields.append("\"isPresentInAssignment\":\(parent.isPresentInAssignment)")
        if let value = parent.exposureCacheHit { fields.append("\"exposureCacheHit\":\(value)") }
        if let value = parent.features { fields.append("\"features\":\(json(value))") }
        return "{\(fields.joined(separator: ","))}"
    }

    private static func json(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value), let result = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return result
    }

    private static func json(_ value: AnyValue) -> String {
        switch value {
        case .string(let value): return json(value)
        case .bool(let value): return "\(value)"
        case .int(let value): return "\(value)"
        case .double(let value): return number(value)
        case .null: return "null"
        case .array(let values): return "[\(values.map(json).joined(separator: ","))]"
        case .dictionary(let values):
            let fields = values.keys.sorted().compactMap { key in values[key].map { "\(json(key)):\(json($0))" } }
            return "{\(fields.joined(separator: ","))}"
        }
    }

    private static func json(_ features: RoutedFeaturesWire) -> String {
        var fields = ["\"values\":[\(features.values.map { "[\(json($0.key)),\(json($0.value))]" }.joined(separator: ","))]"]
        func append(_ key: String, _ values: [Int]?) { if let values { fields.append("\"\(key)\":[\(values.map { String($0) }.joined(separator: ","))]") } }
        append("publicHook", features.publicHook); append("exposureEvent", features.exposureEvent); append("evaluationEvent", features.evaluationEvent)
        return "{\(fields.joined(separator: ","))}"
    }

    private static func number(_ value: Double) -> String {
        value.rounded() == value && abs(value) <= 9_007_199_254_740_991 ? String(format: "%.0f", locale: Locale(identifier: "en_US_POSIX"), value) : String(value)
    }
}

extension FlagEvaluationObservation {
    /// Rehydrates dependencies followed by the final root, without reading mutable SDK state.
    @_spi(Internal)
    public func rehydrated() -> [RehydratedFlagEvaluation] {
        let root = DatadogEvaluationDetails(
            flagKey: flagKey,
            value: value,
            valueType: valueType.flatMap(EvaluationValueType.init(rawValue:)),
            variant: variant,
            reason: reason,
            errorCode: errorCode.flatMap {
                OpenFeatureErrorCode(rawValue: EvaluationErrorCode.sanitized($0) ?? EvaluationErrorCode.general)
            },
            errorMessage: nil,
            evaluatedAtMs: evaluatedAtMs,
            observeFullEvaluationData: observeFullEvaluationData,
            allocationKey: allocationKey,
            targetingRuleKey: nil,
            serialId: serialID.map(Double.init),
            doLog: doLog,
            isPresentInAssignment: errorCode == nil && reason != "ERROR",
            exposureCacheHit: exposureCacheHit,
            features: RoutedFeatures(
                publicHook: publicHookFeatures.isEmpty ? nil : publicHookFeatures,
                exposureEvent: exposureFeatures.isEmpty ? nil : exposureFeatures,
                evaluationEvent: evaluationFeatures.isEmpty ? nil : evaluationFeatures
            )
        )
        let extended = ExtendedEvaluationDetailsCodec.rehydrate(RootEvaluationDetails(
            details: root,
            flagMetadata: extendedEvaluationDetails.map {
                [extendedEvaluationDetailsMetadataKey: .string($0)]
            } ?? [:]
        ))
        return (extended.parentEvaluations + [extended.root]).map(RehydratedFlagEvaluation.init)
    }
}
