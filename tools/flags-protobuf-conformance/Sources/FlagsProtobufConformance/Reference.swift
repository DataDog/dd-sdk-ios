/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation
import SwiftProtobuf
@testable import DatadogFlags

typealias ReferenceConfiguration = Datadog_Ffe_Flagging_Ufc_V1_FlagsConfiguration

/// The reference decoder: SwiftProtobuf, with the types that `generate.sh` generates from `ufc.proto`.
enum Reference {
    /// Decodes `bytes` with the default SwiftProtobuf options, or returns `nil` if SwiftProtobuf rejects them.
    static func decode(_ bytes: Data) -> ReferenceConfiguration? {
        try? ReferenceConfiguration(serializedBytes: bytes)
    }

    /// Decodes `bytes` without their unknown fields, to compare the values with `DatadogFlags`, which skips them.
    static func decodeValues(_ bytes: Data) throws -> ReferenceConfiguration {
        var options = BinaryDecodingOptions()
        options.discardUnknownFields = true
        return try ReferenceConfiguration(serializedBytes: bytes, options: options)
    }

    /// A canonical encoding: map entries are sorted by key. It keeps the bits of each double, so two NaN values with the
    /// same bits compare equal.
    static func canonicalEncoding(of configuration: ReferenceConfiguration) throws -> Data {
        var options = BinaryEncodingOptions()
        options.useDeterministicOrdering = true
        return try configuration.serializedBytes(options: options)
    }

    /// The text format of `configuration`, without unknown fields, to show a value difference.
    static func text(of configuration: ReferenceConfiguration) -> String {
        var options = TextFormatEncodingOptions()
        options.printUnknownFields = false
        return configuration.textFormatString(options: options)
    }
}

// MARK: - From the `DatadogFlags` types to the reference types
// Each mapping copies every field that the `DatadogFlags` type keeps. A field with presence is set only when the
// `DatadogFlags` value has it, so the comparison also checks presence.

extension UFCFlagsConfiguration {
    var reference: ReferenceConfiguration {
        var message = ReferenceConfiguration()
        if let createdAt { message.createdAt = createdAt.reference }
        message.environmentName = environmentName
        message.flags = flags.mapValues { $0.reference }
        message.attributes = attributes.map { $0.reference }
        message.strings = strings
        message.regexes = regexes
        message.versions = versions.map { $0.reference }
        message.jsonStrings = jsonStrings
        message.conditions = conditions.map { $0.reference }
        message.observeFullEvaluationData = observeFullEvaluationData
        if let evaluatorParams { message.evaluatorParams = evaluatorParams.reference }
        message.environmentID = environmentID
        return message
    }
}

extension UFCTimestamp {
    var reference: Google_Protobuf_Timestamp {
        var message = Google_Protobuf_Timestamp()
        message.seconds = seconds
        message.nanos = nanos
        return message
    }
}

extension UFCEvaluatorParams {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_EvaluatorParams {
        var message = Datadog_Ffe_Flagging_Ufc_V1_EvaluatorParams()
        if let maxDependencyDepth { message.maxDependencyDepth = maxDependencyDepth }
        return message
    }
}

extension UFCVersion {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_Version {
        var message = Datadog_Ffe_Flagging_Ufc_V1_Version()
        message.components = components
        message.prerelease = prerelease
        return message
    }
}

extension UFCFlag {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_Flag {
        var message = Datadog_Ffe_Flagging_Ufc_V1_Flag()
        message.minimumFeatureLevel = minimumFeatureLevel
        message.variationType = .init(rawValue: Int(variationType.rawValue))!
        message.variations = variations.map { $0.reference }
        message.allocations = allocations.map { $0.reference }
        return message
    }
}

extension UFCVariation {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_Variation {
        var message = Datadog_Ffe_Flagging_Ufc_V1_Variation()
        message.keyStringIndex = keyStringIndex
        switch value {
        case .stringValueIndex(let index)?: message.stringValueIndex = index
        case .integerValue(let value)?: message.integerValue = value
        case .numericValue(let value)?: message.numericValue = value
        case .booleanValue(let value)?: message.booleanValue = value
        case .jsonStringIndex(let index)?: message.jsonStringIndex = index
        case nil: break
        }
        return message
    }
}

extension UFCAllocation {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_Allocation {
        var message = Datadog_Ffe_Flagging_Ufc_V1_Allocation()
        message.key = key
        if let targetingConditionIndex { message.targetingConditionIndex = targetingConditionIndex }
        message.partitionKey = partitionKey.map { $0.reference }
        message.splits = splits.map { $0.reference }
        message.logExposureEvent = logExposureEvent
        if let randomizationActivatedAt { message.randomizationActivatedAt = randomizationActivatedAt.reference }
        return message
    }
}

extension UFCPartitionKey {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_PartitionKey {
        var message = Datadog_Ffe_Flagging_Ufc_V1_PartitionKey()
        switch kind {
        case .time?: message.time = Datadog_Ffe_Flagging_Ufc_V1_TimePartitionKey()
        case .shardMD5(let shard)?: message.shardMd5 = shard.reference
        case nil: break
        }
        return message
    }
}

extension UFCMD5ShardPartitionKey {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_Md5ShardPartitionKey {
        var message = Datadog_Ffe_Flagging_Ufc_V1_Md5ShardPartitionKey()
        message.salt = salt
        message.attributeIndex = attributeIndex
        message.totalShards = totalShards
        return message
    }
}

extension UFCSplit {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_Split {
        var message = Datadog_Ffe_Flagging_Ufc_V1_Split()
        message.ranges = ranges.map { $0.reference }
        message.variationIndex = variationIndex
        if let serialID { message.serialID = serialID }
        message.reason = .init(rawValue: Int(reason.rawValue))!
        message.features = features.map { $0.reference }
        return message
    }
}

extension UFCPartitionRange {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_PartitionRange {
        var message = Datadog_Ffe_Flagging_Ufc_V1_PartitionRange()
        if let from { message.from = from }
        if let to { message.to = to }
        return message
    }
}

extension UFCFeature {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_Feature {
        var message = Datadog_Ffe_Flagging_Ufc_V1_Feature()
        message.key = key
        switch value {
        case .stringValue(let value)?: message.stringValue = value
        case .numberValue(let value)?: message.numberValue = value
        case .boolValue(let value)?: message.boolValue = value
        case nil: break
        }
        message.destinations = destinations
        return message
    }
}

extension UFCAttributeReference {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_AttributeReference {
        var message = Datadog_Ffe_Flagging_Ufc_V1_AttributeReference()
        switch kind {
        case .targetingKey?: message.targetingKey = Google_Protobuf_Empty()
        case .attributePath(let path)?: message.attributePath = path.reference
        case nil: break
        }
        return message
    }
}

extension UFCAttributePath {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_AttributePath {
        var message = Datadog_Ffe_Flagging_Ufc_V1_AttributePath()
        message.segments = segments.map { $0.reference }
        return message
    }
}

extension UFCAttributePathSegment {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_AttributePathSegment {
        var message = Datadog_Ffe_Flagging_Ufc_V1_AttributePathSegment()
        switch kind {
        case .objectKeyStringIndex(let index)?: message.objectKeyStringIndex = index
        case .arrayIndex(let index)?: message.arrayIndex = index
        case nil: break
        }
        return message
    }
}

extension UFCCondition {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_Condition {
        var message = Datadog_Ffe_Flagging_Ufc_V1_Condition()
        switch kind {
        case .all(let operands)?: message.all = operands.reference
        case .any(let operands)?: message.any = operands.reference
        case .numeric(let condition)?: message.numeric = condition.reference
        case .regex(let condition)?: message.regex = condition.reference
        case .stringMembership(let condition)?: message.stringMembership = condition.reference
        case .sha256Membership(let condition)?: message.sha256Membership = condition.reference
        case .attributePresence(let condition)?: message.attributePresence = condition.reference
        case .version(let condition)?: message.version = condition.reference
        case .stringComparison(let condition)?: message.stringComparison = condition.reference
        case .sha256StringComparison(let condition)?: message.sha256StringComparison = condition.reference
        case .flagEvaluationStringMembership(let condition)?: message.flagEvaluationStringMembership = condition.reference
        case nil: break
        }
        return message
    }
}

extension UFCConditionOperands {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_ConditionOperands {
        var message = Datadog_Ffe_Flagging_Ufc_V1_ConditionOperands()
        message.conditionIndexes = conditionIndexes
        return message
    }
}

extension UFCFlagEvaluationStringMembershipCondition {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_FlagEvaluationStringMembershipCondition {
        var message = Datadog_Ffe_Flagging_Ufc_V1_FlagEvaluationStringMembershipCondition()
        message.flagKeyStringIndex = flagKeyStringIndex
        message.variantKeyStringIndexes = variantKeyStringIndexes
        message.negate = negate
        return message
    }
}

extension UFCNumericCondition {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_NumericCondition {
        var message = Datadog_Ffe_Flagging_Ufc_V1_NumericCondition()
        message.attributeIndex = attributeIndex
        message.comparator = .init(rawValue: Int(comparator.rawValue))!
        message.comparand = comparand
        return message
    }
}

extension UFCRegexCondition {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_RegexCondition {
        var message = Datadog_Ffe_Flagging_Ufc_V1_RegexCondition()
        message.attributeIndex = attributeIndex
        message.regexIndex = regexIndex
        message.negate = negate
        return message
    }
}

extension UFCStringMembershipCondition {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_StringMembershipCondition {
        var message = Datadog_Ffe_Flagging_Ufc_V1_StringMembershipCondition()
        message.attributeIndex = attributeIndex
        message.stringIndexes = stringIndexes
        message.negate = negate
        return message
    }
}

extension UFCStringComparisonCondition {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_StringComparisonCondition {
        var message = Datadog_Ffe_Flagging_Ufc_V1_StringComparisonCondition()
        message.attributeIndex = attributeIndex
        message.comparator = .init(rawValue: Int(comparator.rawValue))!
        message.stringIndex = stringIndex
        message.negate = negate
        return message
    }
}

extension UFCSHA256StringComparisonCondition {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_Sha256StringComparisonCondition {
        var message = Datadog_Ffe_Flagging_Ufc_V1_Sha256StringComparisonCondition()
        message.attributeIndex = attributeIndex
        message.salt = salt
        message.comparator = .init(rawValue: Int(comparator.rawValue))!
        message.length = length
        message.sha256 = sha256
        message.negate = negate
        return message
    }
}

extension UFCSHA256MembershipCondition {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_Sha256MembershipCondition {
        var message = Datadog_Ffe_Flagging_Ufc_V1_Sha256MembershipCondition()
        message.attributeIndex = attributeIndex
        message.salt = salt
        message.sha256 = sha256
        message.negate = negate
        return message
    }
}

extension UFCAttributePresenceCondition {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_AttributePresenceCondition {
        var message = Datadog_Ffe_Flagging_Ufc_V1_AttributePresenceCondition()
        message.attributeIndex = attributeIndex
        message.expectNull = expectNull
        return message
    }
}

extension UFCVersionCondition {
    var reference: Datadog_Ffe_Flagging_Ufc_V1_VersionCondition {
        var message = Datadog_Ffe_Flagging_Ufc_V1_VersionCondition()
        message.attributeIndex = attributeIndex
        message.comparator = .init(rawValue: Int(comparator.rawValue))!
        message.versionIndex = versionIndex
        return message
    }
}
