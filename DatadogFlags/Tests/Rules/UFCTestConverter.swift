/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

@testable import DatadogFlags

/// Converts a JSON rules-based configuration (`ufc-config.json`) to the protobuf models, in the shapes that the
/// backend converter emits for the client rules endpoint:
/// - an allocation's rules become `any(all(leaf...))`, or a single `all(leaf...)`;
/// - a condition on `id` becomes `any(all(is_null(id), C(targeting key)), all(is_not_null(id), C(id)))`;
/// - shards become MD5 partition keys on the targeting key, with the `-` separator in the salt;
/// - `startAt` and `endAt` become a leading time partition key, and splits get the Cartesian product of their ranges;
/// - `randomizationActivatedAt` becomes the allocation's randomization activation;
/// - every split gets a reason: its JSON `reason`, or the reason that the backend's compiler derives from the
///   allocation list (see `reason(ofAllocationAt:in:)`).
///
/// The shared fixtures publish only the main configuration as protobuf, and without randomization activations. The
/// tests use this converter for the feature suites, which only exist as JSON, and for the experimentation opt-out
/// cases. Disabled flags are left out, as the backend leaves them out.
internal struct UFCTestConverter {
    struct Unsupported: Error {
        let reason: String
    }

    private var configuration = UFCFlagsConfiguration()
    private var strings: [RulesExactString: UInt32] = [:]
    private var attributes: [String: UInt32] = [:]
    private var targetingKeyIndex: UInt32?
    private var regexes: [String: UInt32] = [:]

    /// Converts the attributes object of a configuration: `createdAt`, `environment`, `evaluatorParams` and `flags`.
    static func configuration(fromJSON data: Data) throws -> UFCFlagsConfiguration {
        let json = try JSONDecoder().decode(AnyValue.self, from: data)
        var converter = UFCTestConverter()
        try converter.convert(json)
        return converter.configuration
    }

    private mutating func convert(_ json: AnyValue) throws {
        guard case .dictionary(let root) = json, case .dictionary(let flags)? = root["flags"] else {
            throw Unsupported(reason: "Missing flags")
        }
        if case .dictionary(let environment)? = root["environment"], case .string(let name)? = environment["name"] {
            configuration.environmentName = name
        }
        if case .bool(let observe)? = root["observeFullEvaluationData"] {
            configuration.observeFullEvaluationData = observe
        }
        if case .dictionary(let parameters)? = root["evaluatorParams"], let depth = parameters["maxDependencyDepth"]?.integer {
            var evaluatorParams = UFCEvaluatorParams()
            evaluatorParams.maxDependencyDepth = UInt64(truncatingIfNeeded: depth)
            configuration.evaluatorParams = evaluatorParams
        }
        for key in flags.keys.sorted() {
            guard case .dictionary(let flag)? = flags[key], flag["enabled"] != .bool(false) else {
                continue
            }
            configuration.flags[key] = try convertFlag(flag)
        }
    }

    private mutating func convertFlag(_ json: [String: AnyValue]) throws -> UFCFlag {
        var flag = UFCFlag()
        guard case .string(let type)? = json["variationType"] else {
            throw Unsupported(reason: "Missing variation type")
        }
        switch type {
        case "BOOLEAN": flag.variationType = .boolean
        case "STRING": flag.variationType = .string
        case "INTEGER": flag.variationType = .integer
        case "NUMERIC": flag.variationType = .numeric
        case "JSON": flag.variationType = .json
        default: throw Unsupported(reason: "Unknown variation type \(type)")
        }
        guard case .dictionary(let variations)? = json["variations"], case .array(let allocations)? = json["allocations"] else {
            throw Unsupported(reason: "Missing variations or allocations")
        }
        var variationIndexes: [String: UInt32] = [:]
        for key in variations.keys.sorted() {
            guard case .dictionary(let variation)? = variations[key], let value = variation["value"] else {
                throw Unsupported(reason: "Invalid variation")
            }
            var converted = UFCVariation()
            converted.keyStringIndex = string(key)
            switch (flag.variationType, value) {
            case (.string, .string(let string)): converted.value = .stringValueIndex(self.string(string))
            case (.boolean, .bool(let bool)): converted.value = .booleanValue(bool)
            case (.integer, .int(let int)): converted.value = .integerValue(Int64(int))
            case (.numeric, .int(let int)): converted.value = .numericValue(Double(int))
            case (.numeric, .double(let double)): converted.value = .numericValue(double)
            case (.json, _):
                configuration.jsonStrings.append(String(decoding: try JSONEncoder().encode(value), as: UTF8.self))
                converted.value = .jsonStringIndex(UInt32(configuration.jsonStrings.count - 1))
            default: throw Unsupported(reason: "Variation value does not match the variation type")
            }
            variationIndexes[key] = UInt32(flag.variations.count)
            flag.variations.append(converted)
        }
        let allocationObjects = try allocations.map { allocation -> [String: AnyValue] in
            guard case .dictionary(let allocation) = allocation else {
                throw Unsupported(reason: "Invalid allocation")
            }
            return allocation
        }
        flag.allocations = try allocationObjects.indices.map { index in
            let reason = Self.reason(ofAllocationAt: index, in: allocationObjects)
            return try convertAllocation(allocationObjects[index], variationIndexes: variationIndexes, reason: reason)
        }
        return flag
    }

    /// `reason` is the reason of a split without a `reason` in the JSON.
    private mutating func convertAllocation(_ json: [String: AnyValue], variationIndexes: [String: UInt32], reason: UFCReason) throws -> UFCAllocation {
        var allocation = UFCAllocation()
        allocation.key = json["key"]?.stringValue ?? ""
        allocation.logExposureEvent = json["doLog"] == .bool(true)
        if let activation = json["randomizationActivatedAt"]?.stringValue {
            // A `google.protobuf.Timestamp` with nanoseconds, as the backend converter writes it. `null` is no activation.
            guard let instant = try? OptOutInstant(rfc3339: activation) else {
                throw Unsupported(reason: "Invalid randomization activation \(activation)")
            }
            var timestamp = UFCTimestamp()
            timestamp.seconds = instant.seconds
            timestamp.nanos = instant.nanoseconds
            allocation.randomizationActivatedAt = timestamp
        }
        if case .array(let rules)? = json["rules"], !rules.isEmpty {
            let ruleIndexes = try rules.map { rule -> UInt32 in
                guard case .dictionary(let rule) = rule, case .array(let conditions)? = rule["conditions"] else {
                    throw Unsupported(reason: "Invalid rule")
                }
                var leaves: [UInt32] = []
                for condition in conditions {
                    leaves.append(try leaf(condition))
                }
                return all(leaves)
            }
            allocation.targetingConditionIndex = ruleIndexes.count == 1 ? ruleIndexes[0] : any(ruleIndexes)
        }

        guard case .array(let splits)? = json["splits"] else {
            throw Unsupported(reason: "Missing splits")
        }
        // Every split's shards share one ordered set of dimensions, identified by salt and total shards.
        // Numbers convert like the backend's unsigned casts, so a negative bound wraps around.
        var dimensions: [String] = []
        var totals: [String: UInt64] = [:]
        for case .dictionary(let split) in splits {
            for case .dictionary(let shard) in split["shards"]?.arrayValue ?? [] {
                let salt = shard["salt"]?.stringValue ?? ""
                let total = UInt64(truncatingIfNeeded: shard["totalShards"]?.integer ?? 0)
                let key = "\(salt)|\(total)"
                if totals[key] == nil {
                    dimensions.append(key)
                    totals[key] = total
                }
            }
        }
        let startAt = try json["startAt"]?.stringValue.map(Self.milliseconds)
        let endAt = try json["endAt"]?.stringValue.map(Self.milliseconds)
        let hasTimeWindow = startAt != nil || endAt != nil
        if hasTimeWindow {
            var key = UFCPartitionKey()
            key.kind = .time
            allocation.partitionKey.append(key)
        }
        for dimension in dimensions {
            var shard = UFCMD5ShardPartitionKey()
            shard.salt = String(dimension[..<(dimension.lastIndex(of: "|") ?? dimension.endIndex)]) + "-"
            shard.attributeIndex = targetingKey()
            shard.totalShards = totals[dimension] ?? 0
            var key = UFCPartitionKey()
            key.kind = .shardMD5(shard)
            allocation.partitionKey.append(key)
        }

        for case .dictionary(let split) in splits {
            guard let variationKey = split["variationKey"]?.stringValue, let variationIndex = variationIndexes[variationKey] else {
                throw Unsupported(reason: "Unknown split variation")
            }
            var perDimension: [[UFCPartitionRange]] = dimensions.map { _ in [UFCPartitionRange()] }
            for case .dictionary(let shard) in split["shards"]?.arrayValue ?? [] {
                let key = "\(shard["salt"]?.stringValue ?? "")|\(shard["totalShards"]?.integer ?? 0)"
                guard let index = dimensions.firstIndex(of: key) else {
                    throw Unsupported(reason: "Unknown shard")
                }
                var ranges: [UFCPartitionRange] = []
                for case .dictionary(let range) in shard["ranges"]?.arrayValue ?? [] {
                    var converted = UFCPartitionRange()
                    converted.from = UInt64(truncatingIfNeeded: range["start"]?.integer ?? 0)
                    converted.to = UInt64(truncatingIfNeeded: range["end"]?.integer ?? 0)
                    ranges.append(converted)
                }
                if ranges.isEmpty {
                    var empty = UFCPartitionRange()
                    empty.from = 0
                    empty.to = 0
                    ranges = [empty]
                }
                perDimension[index] = ranges
            }
            var timeRange = UFCPartitionRange()
            timeRange.from = startAt
            timeRange.to = endAt
            for ranges in Self.cartesianProduct(perDimension) {
                var converted = UFCSplit()
                converted.ranges = hasTimeWindow ? [timeRange] + ranges : ranges
                converted.variationIndex = variationIndex
                converted.serialID = split["serialId"]?.integer.map { Int32(truncatingIfNeeded: $0) }
                converted.reason = split["reason"]?.stringValue.map(Self.reason(named:)) ?? reason
                converted.features = Self.features(split["features"])
                allocation.splits.append(converted)
            }
        }
        return allocation
    }

    // MARK: - Conditions

    private mutating func leaf(_ json: AnyValue) throws -> UInt32 {
        guard case .dictionary(let condition) = json, let operatorName = condition["operator"]?.stringValue else {
            throw Unsupported(reason: "Invalid condition")
        }
        if case .dictionary(let flagEvaluation)? = condition["flagEvaluation"], let flagKey = flagEvaluation["key"]?.stringValue {
            guard operatorName == "ONE_OF" || operatorName == "NOT_ONE_OF", case .array(let values)? = condition["value"] else {
                throw Unsupported(reason: "Invalid flag evaluation condition")
            }
            var membership = UFCFlagEvaluationStringMembershipCondition()
            membership.flagKeyStringIndex = string(flagKey)
            membership.variantKeyStringIndexes = values.compactMap(\.stringValue).map { string($0) }
            membership.negate = operatorName == "NOT_ONE_OF"
            return append(.flagEvaluationStringMembership(membership))
        }
        guard let name = condition["attribute"]?.stringValue else {
            throw Unsupported(reason: "Missing attribute")
        }
        let attributeIndex = attribute(name)
        guard name == "id" else {
            return try leaf(operatorName, condition["value"], attributeIndex)
        }
        // The backend's fallback from `id` to the targeting key.
        let onAttribute = try leaf(operatorName, condition["value"], attributeIndex)
        let onTargetingKey = try leaf(operatorName, condition["value"], targetingKey())
        let useTargetingKey = all([presence(attributeIndex, expectNull: true), onTargetingKey])
        let useAttribute = all([presence(attributeIndex, expectNull: false), onAttribute])
        return any([useTargetingKey, useAttribute])
    }

    private mutating func leaf(_ operatorName: String, _ value: AnyValue?, _ attributeIndex: UInt32) throws -> UInt32 {
        switch operatorName {
        case "LT", "LTE", "GT", "GTE":
            guard let comparand = value?.number else {
                throw Unsupported(reason: "Numeric condition without a number")
            }
            var numeric = UFCNumericCondition()
            numeric.attributeIndex = attributeIndex
            numeric.comparand = comparand
            numeric.comparator = ["LT": .lessThan, "LTE": .lessThanOrEqual, "GT": .greaterThan, "GTE": .greaterThanOrEqual][operatorName] ?? .unspecified
            return append(.numeric(numeric))
        case "MATCHES", "NOT_MATCHES":
            guard let pattern = value?.stringValue else {
                throw Unsupported(reason: "Regex condition without a pattern")
            }
            var regex = UFCRegexCondition()
            regex.attributeIndex = attributeIndex
            regex.regexIndex = self.regex(pattern)
            regex.negate = operatorName == "NOT_MATCHES"
            return append(.regex(regex))
        case "ONE_OF", "NOT_ONE_OF":
            guard case .array(let values)? = value else {
                throw Unsupported(reason: "Membership condition without a list")
            }
            var membership = UFCStringMembershipCondition()
            membership.attributeIndex = attributeIndex
            membership.stringIndexes = try values.map { value in
                guard let string = value.stringValue else {
                    throw Unsupported(reason: "Membership condition with a value that is not a string")
                }
                return self.string(string)
            }
            membership.negate = operatorName == "NOT_ONE_OF"
            return append(.stringMembership(membership))
        case "IS_NULL":
            guard case .bool(let expectNull)? = value else {
                throw Unsupported(reason: "IS_NULL without a boolean")
            }
            return presence(attributeIndex, expectNull: expectNull)
        case "SEMVER_EQ", "SEMVER_NEQ", "SEMVER_LT", "SEMVER_LTE", "SEMVER_GT", "SEMVER_GTE":
            guard let text = value?.stringValue else {
                throw Unsupported(reason: "Version condition without a version")
            }
            var version = UFCVersionCondition()
            version.attributeIndex = attributeIndex
            version.versionIndex = self.version(text)
            let comparators: [String: UFCVersionComparator] = [
                "SEMVER_EQ": .equal, "SEMVER_NEQ": .notEqual, "SEMVER_LT": .lessThan,
                "SEMVER_LTE": .lessThanOrEqual, "SEMVER_GT": .greaterThan, "SEMVER_GTE": .greaterThanOrEqual,
            ]
            version.comparator = comparators[operatorName] ?? .unspecified
            return append(.version(version))
        default:
            throw Unsupported(reason: "Unknown operator \(operatorName)")
        }
    }

    private mutating func presence(_ attributeIndex: UInt32, expectNull: Bool) -> UInt32 {
        var presence = UFCAttributePresenceCondition()
        presence.attributeIndex = attributeIndex
        presence.expectNull = expectNull
        return append(.attributePresence(presence))
    }

    private mutating func all(_ indexes: [UInt32]) -> UInt32 {
        var operands = UFCConditionOperands()
        operands.conditionIndexes = indexes
        return append(.all(operands))
    }

    private mutating func any(_ indexes: [UInt32]) -> UInt32 {
        var operands = UFCConditionOperands()
        operands.conditionIndexes = indexes
        return append(.any(operands))
    }

    private mutating func append(_ kind: UFCCondition.Kind) -> UInt32 {
        var condition = UFCCondition()
        condition.kind = kind
        configuration.conditions.append(condition)
        return UInt32(configuration.conditions.count - 1)
    }

    // MARK: - Interned tables

    private mutating func string(_ value: String) -> UInt32 {
        if let index = strings[RulesExactString(value)] {
            return index
        }
        configuration.strings.append(value)
        let index = UInt32(configuration.strings.count - 1)
        strings[RulesExactString(value)] = index
        return index
    }

    private mutating func attribute(_ name: String) -> UInt32 {
        if let index = attributes[name] {
            return index
        }
        var segment = UFCAttributePathSegment()
        segment.kind = .objectKeyStringIndex(string(name))
        var path = UFCAttributePath()
        path.segments = [segment]
        var reference = UFCAttributeReference()
        reference.kind = .attributePath(path)
        configuration.attributes.append(reference)
        let index = UInt32(configuration.attributes.count - 1)
        attributes[name] = index
        return index
    }

    private mutating func targetingKey() -> UInt32 {
        if let targetingKeyIndex {
            return targetingKeyIndex
        }
        var reference = UFCAttributeReference()
        reference.kind = .targetingKey
        configuration.attributes.append(reference)
        let index = UInt32(configuration.attributes.count - 1)
        targetingKeyIndex = index
        return index
    }

    private mutating func regex(_ pattern: String) -> UInt32 {
        if let index = regexes[pattern] {
            return index
        }
        configuration.regexes.append(pattern)
        let index = UInt32(configuration.regexes.count - 1)
        regexes[pattern] = index
        return index
    }

    /// Splits a version into components and prerelease identifiers, and drops build metadata. The configured text
    /// is not validated: the evaluator validates the parts.
    private mutating func version(_ text: String) -> UInt32 {
        let withoutBuild = text.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)[0]
        let parts = withoutBuild.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        var version = UFCVersion()
        version.components = parts[0].split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if parts.count > 1 {
            version.prerelease = parts[1].split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        }
        configuration.versions.append(version)
        return UInt32(configuration.versions.count - 1)
    }

    // MARK: - Helpers

    private static func milliseconds(_ timestamp: String) throws -> UInt64 {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        guard let date = formatter.date(from: timestamp) ?? plain.date(from: timestamp) else {
            throw Unsupported(reason: "Invalid timestamp \(timestamp)")
        }
        return UInt64((date.timeIntervalSince1970 * 1_000).rounded(.down))
    }

    private static func reason(named name: String) -> UFCReason {
        switch name {
        case "TARGETING_MATCH": return .targetingMatch
        case "SPLIT": return .split
        case "STATIC": return .static
        case "DEFAULT": return .default
        default: return .unspecified
        }
    }

    /// The reason that the backend's compiler gives the splits of the allocation at `index`. It derives the reason from
    /// the final allocation list:
    /// - `SPLIT` when the allocation has more than one split, or a split with shards;
    /// - `TARGETING_MATCH` when the allocation has rules;
    /// - `STATIC` for the first allocation, when it has no time window and no later allocation is reachable;
    /// - `DEFAULT` otherwise, for example the last allocation of a list, or an allocation with a time window.
    private static func reason(ofAllocationAt index: Int, in allocations: [[String: AnyValue]]) -> UFCReason {
        let allocation = allocations[index]
        let splits = allocation["splits"]?.arrayValue ?? []
        let hasShards = splits.contains { !($0.dictionaryValue?["shards"]?.arrayValue ?? []).isEmpty }
        if splits.count > 1 || hasShards {
            return .split
        }
        if !(allocation["rules"]?.arrayValue ?? []).isEmpty {
            return .targetingMatch
        }
        // The allocations after the first one that serves every subject are unreachable.
        let reachableCount = allocations.firstIndex(where: servesEverySubject).map { $0 + 1 } ?? allocations.count
        if index == 0, reachableCount == 1, !hasTimeWindow(allocation) {
            return .static
        }
        return .default
    }

    /// Whether an allocation serves every subject: it has no rules and no time window, and a split without shards. The
    /// backend also checks whether sharded splits cover every shard. The shared suites do not need that check.
    private static func servesEverySubject(_ allocation: [String: AnyValue]) -> Bool {
        let splits = allocation["splits"]?.arrayValue ?? []
        return (allocation["rules"]?.arrayValue ?? []).isEmpty
            && !hasTimeWindow(allocation)
            && splits.contains { ($0.dictionaryValue?["shards"]?.arrayValue ?? []).isEmpty }
    }

    private static func hasTimeWindow(_ allocation: [String: AnyValue]) -> Bool {
        allocation["startAt"]?.stringValue != nil || allocation["endAt"]?.stringValue != nil
    }

    private static func features(_ json: AnyValue?) -> [UFCFeature] {
        guard case .array(let features)? = json else {
            return []
        }
        return features.compactMap { item in
            guard case .dictionary(let feature) = item else {
                return nil
            }
            var converted = UFCFeature()
            converted.key = feature["key"]?.stringValue ?? ""
            switch feature["value"] {
            case .string(let value)?: converted.value = .stringValue(value)
            case .bool(let value)?: converted.value = .boolValue(value)
            case .int(let value)?: converted.value = .numberValue(Double(value))
            case .double(let value)?: converted.value = .numberValue(value)
            default: converted.value = nil
            }
            converted.destinations = (feature["destinations"]?.arrayValue ?? []).compactMap(\.stringValue)
            return converted
        }
    }

    private static func cartesianProduct(_ options: [[UFCPartitionRange]]) -> [[UFCPartitionRange]] {
        options.reduce([[]]) { combinations, ranges in
            combinations.flatMap { combination in ranges.map { combination + [$0] } }
        }
    }
}

internal extension AnyValue {
    var stringValue: String? {
        guard case .string(let value) = self else {
            return nil
        }
        return value
    }

    var arrayValue: [AnyValue]? {
        guard case .array(let value) = self else {
            return nil
        }
        return value
    }

    var dictionaryValue: [String: AnyValue]? {
        guard case .dictionary(let value) = self else {
            return nil
        }
        return value
    }

    var integer: Int? {
        switch self {
        case .int(let value): return value
        case .double(let value): return Int(exactly: value)
        default: return nil
        }
    }

    var number: Double? {
        switch self {
        case .int(let value): return Double(value)
        case .double(let value): return value
        default: return nil
        }
    }
}
