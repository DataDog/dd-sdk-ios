/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

@testable import DatadogFlags

/// Builds a rules-based configuration for unit tests, including the protobuf-only shapes that `UFCTestConverter`
/// cannot express: SHA-256 conditions, string comparisons, attribute paths and generic partition keys.
internal struct RulesTestConfiguration {
    var configuration = UFCFlagsConfiguration()

    mutating func string(_ value: String) -> UInt32 {
        configuration.strings.append(value)
        return UInt32(configuration.strings.count - 1)
    }

    /// An attribute path: a name, then dictionary keys (strings) or array indexes (integers).
    mutating func attribute(_ name: String, _ path: Any...) -> UInt32 {
        var segments = [UFCAttributePathSegment.Kind.objectKeyStringIndex(string(name))]
        for segment in path {
            if let index = segment as? Int {
                segments.append(.arrayIndex(UInt32(index)))
            } else {
                segments.append(.objectKeyStringIndex(string("\(segment)")))
            }
        }
        var attributePath = UFCAttributePath()
        attributePath.segments = segments.map { kind in
            var segment = UFCAttributePathSegment()
            segment.kind = kind
            return segment
        }
        var reference = UFCAttributeReference()
        reference.kind = .attributePath(attributePath)
        configuration.attributes.append(reference)
        return UInt32(configuration.attributes.count - 1)
    }

    mutating func targetingKey() -> UInt32 {
        var reference = UFCAttributeReference()
        reference.kind = .targetingKey
        configuration.attributes.append(reference)
        return UInt32(configuration.attributes.count - 1)
    }

    mutating func condition(_ kind: UFCCondition.Kind) -> UInt32 {
        var condition = UFCCondition()
        condition.kind = kind
        configuration.conditions.append(condition)
        return UInt32(configuration.conditions.count - 1)
    }

    mutating func regex(_ pattern: String) -> UInt32 {
        configuration.regexes.append(pattern)
        return UInt32(configuration.regexes.count - 1)
    }

    mutating func version(_ components: [String], prerelease: [String] = []) -> UInt32 {
        var version = UFCVersion()
        version.components = components
        version.prerelease = prerelease
        configuration.versions.append(version)
        return UInt32(configuration.versions.count - 1)
    }

    mutating func json(_ text: String) -> UInt32 {
        configuration.jsonStrings.append(text)
        return UInt32(configuration.jsonStrings.count - 1)
    }

    /// Adds a flag. `variations` are in order, so a split's `variation` is an index into it.
    // swiftlint:disable function_default_parameter_at_end
    mutating func flag(
        _ key: String,
        type: UFCVariationType = .string,
        variations: [(key: String, value: UFCVariation.Value)],
        allocations: [UFCAllocation]
    ) {
        // swiftlint:enable function_default_parameter_at_end
        var flag = UFCFlag()
        flag.variationType = type
        flag.variations = variations.map { variation in
            var converted = UFCVariation()
            converted.keyStringIndex = string(variation.key)
            converted.value = variation.value
            return converted
        }
        flag.allocations = allocations
        configuration.flags[key] = flag
    }

    /// Adds a string flag that serves `match` (index 0) when `targeting` matches, and `fallback` (index 1) otherwise.
    // swiftlint:disable:next function_default_parameter_at_end
    mutating func conditionalFlag(_ key: String = "flag", targeting: UInt32) {
        let match = string("match")
        let fallback = string("fallback")
        flag(
            key,
            variations: [("match", .stringValueIndex(match)), ("fallback", .stringValueIndex(fallback))],
            allocations: [
                .make("targeted", targeting: targeting, splits: [.make(variation: 0)]),
                .make("fallback", splits: [.make(variation: 1)]),
            ]
        )
    }
}

internal extension UFCAllocation {
    // swiftlint:disable function_default_parameter_at_end
    static func make(
        _ key: String,
        targeting: UInt32? = nil,
        partitionKeys: [UFCPartitionKey] = [],
        splits: [UFCSplit],
        doLog: Bool = false,
        activation: UFCTimestamp? = nil
    ) -> UFCAllocation {
        // swiftlint:enable function_default_parameter_at_end
        var allocation = UFCAllocation()
        allocation.key = key
        allocation.targetingConditionIndex = targeting
        allocation.partitionKey = partitionKeys
        allocation.splits = splits
        allocation.logExposureEvent = doLog
        allocation.randomizationActivatedAt = activation
        return allocation
    }
}

internal extension UFCTimestamp {
    static func make(seconds: Int64, nanos: Int32 = 0) -> UFCTimestamp {
        var timestamp = UFCTimestamp()
        timestamp.seconds = seconds
        timestamp.nanos = nanos
        return timestamp
    }
}

internal extension UFCSplit {
    static func make(
        variation: UInt32,
        ranges: [UFCPartitionRange] = [],
        serialID: Int32? = nil,
        reason: UFCReason = .unspecified,
        features: [UFCFeature] = []
    ) -> UFCSplit {
        var split = UFCSplit()
        split.variationIndex = variation
        split.ranges = ranges
        split.serialID = serialID
        split.reason = reason
        split.features = features
        return split
    }
}

internal extension UFCPartitionKey {
    static var time: UFCPartitionKey {
        var key = UFCPartitionKey()
        key.kind = .time
        return key
    }

    static func shard(salt: String, attribute: UInt32, totalShards: UInt64) -> UFCPartitionKey {
        var shard = UFCMD5ShardPartitionKey()
        shard.salt = salt
        shard.attributeIndex = attribute
        shard.totalShards = totalShards
        var key = UFCPartitionKey()
        key.kind = .shardMD5(shard)
        return key
    }
}

internal extension UFCPartitionRange {
    static func range(_ from: UInt64?, _ to: UInt64?) -> UFCPartitionRange {
        var range = UFCPartitionRange()
        range.from = from
        range.to = to
        return range
    }
}

internal extension UFCFeature {
    static func make(_ key: String, _ value: UFCFeature.Value?, destinations: [String]) -> UFCFeature {
        var feature = UFCFeature()
        feature.key = key
        feature.value = value
        feature.destinations = destinations
        return feature
    }
}

internal extension Data {
    init(hex: String) {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            bytes.append(UInt8(hex[index..<next], radix: 16) ?? 0)
            index = next
        }
        self.init(bytes)
    }
}
