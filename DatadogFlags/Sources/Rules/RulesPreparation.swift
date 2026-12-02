/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import Foundation

/// A flag of the configuration, validated and ready to evaluate.
internal struct RulesPreparedFlag {
    let key: String
    let variationType: RulesVariationType
    let allocations: [RulesPreparedAllocation]
}

internal struct RulesPreparedAllocation {
    let key: String
    let targeting: RulesPreparedCondition?
    let partitionKeys: [RulesPreparedPartitionKey]
    let splits: [RulesPreparedSplit]
    let doLog: Bool
}

internal enum RulesPreparedPartitionKey {
    /// The clock reading, in whole Unix milliseconds.
    case time
    /// `uint32_be(md5(salt || attribute)[0..<4]) % totalShards`. The salt includes any separator.
    case shard(salt: Data, attribute: RulesPreparedAttribute, totalShards: UInt32)
}

/// A range of one partition key coordinate. Shard ranges are half-open: `from <= shard < to`.
/// Time ranges include their end, as in the server's evaluator: `from <= now <= to`.
internal struct RulesPreparedRange {
    let from: UInt64?
    let to: UInt64?

    /// Whether the time range contains `now`, the clock reading in whole Unix milliseconds. The converter writes the
    /// start and end instants of an allocation in whole milliseconds, so the comparison drops the fraction of the
    /// clock reading: an allocation stays active for the whole millisecond of its end.
    func containsTime(_ now: Int64) -> Bool {
        guard now >= 0 else {
            // Before 1970: before every start.
            return from == nil
        }
        return (from.map { UInt64(now) >= $0 } ?? true) && (to.map { UInt64(now) <= $0 } ?? true)
    }
}

internal struct RulesPreparedSplit {
    /// One range per partition key of the allocation.
    let ranges: [RulesPreparedRange]
    let variationKey: String
    let value: RulesValue
    let serialID: Int?
    let reason: RulesEvaluationReason
    let features: RulesSplitFeatures
}

internal struct RulesPreparedAttribute {
    enum Segment {
        case key(String)
        case index(Int)
    }

    enum Kind {
        case targetingKey
        /// An attribute path. The first segment is always an attribute name.
        case path(name: String, segments: [Segment])
    }

    /// The index in the configuration's attribute table, which identifies the attribute in one evaluation.
    let index: UInt32
    let kind: Kind
}

internal struct RulesPreparedCondition {
    enum NumericComparator {
        case lessThan, lessThanOrEqual, greaterThan, greaterThanOrEqual
    }

    enum StringComparator {
        case startsWith, endsWith, contains
    }

    enum VersionComparator {
        case equal, notEqual, lessThan, lessThanOrEqual, greaterThan, greaterThanOrEqual
    }

    enum Kind {
        case all([RulesPreparedCondition])
        case any([RulesPreparedCondition])
        case numeric(RulesPreparedAttribute, NumericComparator, comparand: Double)
        case regex(RulesPreparedAttribute, RulesRegex, negate: Bool)
        case stringMembership(RulesPreparedAttribute, Set<RulesExactString>, negate: Bool)
        case sha256Membership(RulesPreparedAttribute, salt: Data, digests: Set<Data>, negate: Bool)
        case attributePresence(RulesPreparedAttribute, expectNull: Bool)
        case version(RulesPreparedAttribute, VersionComparator, RulesVersion)
        case stringComparison(RulesPreparedAttribute, StringComparator, String, negate: Bool)
        /// Only `startsWith` and `endsWith`.
        case sha256StringComparison(RulesPreparedAttribute, StringComparator, salt: Data, length: Int, digest: Data, negate: Bool)
        case flagEvaluation(flagKey: String, variantKeys: Set<RulesExactString>, negate: Bool)
    }

    /// The index in the configuration's condition table. One evaluation caches results by index.
    let index: UInt32
    let kind: Kind
    /// 0 for a leaf condition, otherwise one more than the highest operand.
    let height: Int
}

/// Validates the flags of one configuration when they are first evaluated, and keeps the results.
///
/// A flag is invalid, and evaluates to `PARSE_ERROR`, if any of its allocations has an invalid part, even an
/// allocation that a subject never reaches. This matches the server's evaluator, which rejects such a flag when it
/// loads the configuration. Conditions, regular expressions and attributes are shared by flags, so each one is
/// prepared once. The class is thread-safe.
internal final class RulesPreparation {
    enum FlagLookup {
        case missing
        case invalid(String)
        case valid(RulesPreparedFlag)
    }

    struct Invalid: Error {
        let message: String
        /// The failure depends on where the condition is used, so it is not kept for the condition.
        var dependsOnDepth = false

        static let nestedTooDeeply = Invalid(message: "Conditions are nested too deeply", dependsOnDepth: true)
    }

    /// The highest flag feature level this evaluator supports.
    static let supportedFeatureLevel: UInt32 = 0
    /// The deepest nesting of `all` and `any` conditions. The backend nests at most four levels.
    static let maxConditionHeight = 64
    /// The latest allocation start, in Unix milliseconds, that the server's evaluator accepts.
    static let maxStartMilliseconds = UInt64(Int64.max / 1_000_000)

    let configuration: RulesConfiguration
    private let lock = NSLock()
    private var flags: [RulesExactString: FlagLookup] = [:]
    private var conditions: [UInt32: Result<RulesPreparedCondition, Invalid>] = [:]
    private var attributes: [UInt32: Result<RulesPreparedAttribute, Invalid>] = [:]
    private var regexes: [UInt32: Result<RulesRegex, Invalid>] = [:]
    private var jsonValues: [UInt32: Result<AnyValue, Invalid>] = [:]

    init(configuration: RulesConfiguration) {
        self.configuration = configuration
    }

    /// Finds and validates a flag by its exact key.
    func flag(_ key: String) -> FlagLookup {
        let exactKey = RulesExactString(key)
        lock.lock()
        defer { lock.unlock() }
        if let cached = flags[exactKey] {
            return cached
        }
        let lookup: FlagLookup
        if let flag = configuration.flags.exactValue(forKey: key) {
            do {
                lookup = .valid(try prepare(flag, key: key))
            } catch {
                lookup = .invalid((error as? Invalid)?.message ?? "Invalid flag")
            }
        } else {
            lookup = .missing
        }
        flags[exactKey] = lookup
        return lookup
    }

    // MARK: - Flags

    private func prepare(_ flag: UFCFlag, key: String) throws -> RulesPreparedFlag {
        guard flag.minimumFeatureLevel <= Self.supportedFeatureLevel else {
            throw Invalid(message: "Flag requires an unsupported feature level")
        }
        let variationType: RulesVariationType
        switch flag.variationType {
        case .boolean: variationType = .boolean
        case .string: variationType = .string
        case .integer: variationType = .integer
        case .numeric: variationType = .numeric
        case .json: variationType = .json
        default: throw Invalid(message: "Unsupported variation type")
        }
        let allocations = try flag.allocations.map { allocation in
            try prepare(allocation, of: flag, variationType: variationType)
        }
        return RulesPreparedFlag(key: key, variationType: variationType, allocations: allocations)
    }

    private func prepare(_ allocation: UFCAllocation, of flag: UFCFlag, variationType: RulesVariationType) throws -> RulesPreparedAllocation {
        let targeting = try allocation.targetingConditionIndex.map { index in
            try condition(at: index, depth: 0)
        }
        let partitionKeys = try allocation.partitionKey.map(partitionKey)

        var splits: [(split: UFCSplit, ranges: [RulesPreparedRange])] = []
        for split in allocation.splits {
            guard split.ranges.count == partitionKeys.count else {
                throw Invalid(message: "Split ranges do not match the partition keys")
            }
            let ranges = try zip(partitionKeys, split.ranges).map { partitionKey, range in
                try prepare(range, for: partitionKey)
            }
            splits.append((split, ranges))
        }

        let reason = Self.structuralReason(hasTargeting: targeting != nil, partitionKeys: partitionKeys, splits: splits.map(\.ranges))
        let preparedSplits = try splits.map { split, ranges in
            try prepare(split, ranges: ranges, of: flag, variationType: variationType, structuralReason: reason)
        }
        return RulesPreparedAllocation(
            key: allocation.key,
            targeting: targeting,
            partitionKeys: partitionKeys,
            splits: preparedSplits,
            doLog: allocation.logExposureEvent
        )
    }

    private func partitionKey(_ partitionKey: UFCPartitionKey) throws -> RulesPreparedPartitionKey {
        switch partitionKey.kind {
        case .time:
            return .time
        case .shardMD5(let shard):
            // The server's evaluator keeps shard counts and bounds in 32 bits.
            guard (1...UInt64(UInt32.max)).contains(shard.totalShards) else {
                throw Invalid(message: "Total shards must be between 1 and 4294967295")
            }
            return .shard(salt: Data(shard.salt.utf8), attribute: try attribute(at: shard.attributeIndex), totalShards: UInt32(shard.totalShards))
        case nil:
            throw Invalid(message: "Unsupported partition key")
        }
    }

    private func prepare(_ range: UFCPartitionRange, for partitionKey: RulesPreparedPartitionKey) throws -> RulesPreparedRange {
        switch partitionKey {
        case .time:
            if let from = range.from, from > Self.maxStartMilliseconds {
                throw Invalid(message: "Allocation start is out of range")
            }
        case .shard:
            guard (range.from ?? 0) <= UInt64(UInt32.max), (range.to ?? 0) <= UInt64(UInt32.max) else {
                throw Invalid(message: "Shard range is out of range")
            }
        }
        return RulesPreparedRange(from: range.from, to: range.to)
    }

    private func prepare(
        _ split: UFCSplit,
        ranges: [RulesPreparedRange],
        of flag: UFCFlag,
        variationType: RulesVariationType,
        structuralReason: RulesEvaluationReason
    ) throws -> RulesPreparedSplit {
        guard split.variationIndex < flag.variations.count else {
            throw Invalid(message: "Invalid split variation index")
        }
        let variation = flag.variations[Int(split.variationIndex)]
        var serialID: Int?
        if let id = split.serialID {
            // The server's evaluator rejects a negative serial ID.
            guard id >= 0 else {
                throw Invalid(message: "Split serial ID must not be negative")
            }
            serialID = Int(id)
        }
        let reason: RulesEvaluationReason
        switch split.reason {
        case .targetingMatch: reason = .targetingMatch
        case .split: reason = .split
        case .static: reason = .static
        case .default: reason = .default
        default: reason = structuralReason
        }
        return RulesPreparedSplit(
            ranges: ranges,
            variationKey: try string(at: variation.keyStringIndex, "variation key"),
            value: try value(of: variation, variationType: variationType),
            serialID: serialID,
            reason: reason,
            features: Self.features(split.features)
        )
    }

    private func value(of variation: UFCVariation, variationType: RulesVariationType) throws -> RulesValue {
        switch (variation.value, variationType) {
        case let (.stringValueIndex(index)?, .string):
            return .string(try string(at: index, "string variation value"))
        case let (.integerValue(value)?, .integer):
            return .integer(value)
        case let (.numericValue(value)?, .numeric):
            guard value.isFinite else {
                throw Invalid(message: "Numeric variation value is not finite")
            }
            return .double(value)
        case let (.booleanValue(value)?, .boolean):
            return .boolean(value)
        case let (.jsonStringIndex(index)?, .json):
            return .object(try jsonValue(at: index))
        default:
            throw Invalid(message: "Variation value does not match flag variation type")
        }
    }

    /// The reason of a split without one: the server's evaluator derives every reason from the allocation's shape.
    private static func structuralReason(hasTargeting: Bool, partitionKeys: [RulesPreparedPartitionKey], splits: [[RulesPreparedRange]]) -> RulesEvaluationReason {
        if hasTargeting {
            return .targetingMatch
        }
        guard splits.count == 1, let ranges = splits.first else {
            return .split
        }
        var hasTimeWindow = false
        for (partitionKey, range) in zip(partitionKeys, ranges) {
            switch partitionKey {
            case .time:
                // An end past the server's timestamp range never closes, so it is no window.
                hasTimeWindow = hasTimeWindow || range.from != nil || (range.to.map { $0 <= maxStartMilliseconds } ?? false)
            case .shard:
                if range.from != nil || range.to != nil {
                    return .split
                }
            }
        }
        return hasTimeWindow ? .default : .static
    }

    /// Reads split features leniently, as the server's evaluator and the browser SDK do: an invalid feature is skipped
    /// and never fails the flag. A valid feature has a key, a string, finite number or boolean value, and at least one
    /// destination. The first valid feature wins for a repeated key, even if it names only unknown destinations.
    private static func features(_ features: [UFCFeature]) -> RulesSplitFeatures {
        var result = RulesSplitFeatures()
        var seenKeys: Set<RulesExactString> = []
        for feature in features {
            let value: RulesFeatureValue
            switch feature.value {
            case .stringValue(let string)?: value = .string(string)
            case .numberValue(let number)? where number.isFinite: value = .number(number)
            case .boolValue(let bool)?: value = .boolean(bool)
            default: continue
            }
            let destinations = feature.destinations.filter { !$0.isEmpty }
            guard !feature.key.isEmpty, !destinations.isEmpty, seenKeys.insert(RulesExactString(feature.key)).inserted else {
                continue
            }
            for destination in destinations.map(RulesExactString.init) {
                switch destination {
                case RulesExactString("HOOK"): result.hook[feature.key] = value
                case RulesExactString("EXPOSURE"): result.exposure[feature.key] = value
                case RulesExactString("EVALUATION"): result.evaluation[feature.key] = value
                default: break
                }
            }
        }
        return result
    }

    // MARK: - Conditions

    /// Prepares a condition and its operands. `depth` is the nesting depth from the allocation's root condition.
    private func condition(at index: UInt32, depth: Int) throws -> RulesPreparedCondition {
        if let cached = conditions[index] {
            let condition = try cached.get()
            guard depth + condition.height <= Self.maxConditionHeight else {
                throw Invalid.nestedTooDeeply
            }
            return condition
        }
        // Checking the depth before preparing the operands also bounds the recursion.
        guard depth <= Self.maxConditionHeight else {
            throw Invalid.nestedTooDeeply
        }
        let result = Result { try prepareCondition(at: index, depth: depth) }.mapError { error in
            (error as? Invalid) ?? Invalid(message: "Invalid condition")
        }
        if case .failure(let error) = result, error.dependsOnDepth {
            throw error
        }
        conditions[index] = result
        return try result.get()
    }

    private func prepareCondition(at index: UInt32, depth: Int) throws -> RulesPreparedCondition {
        guard index < configuration.conditions.count else {
            throw Invalid(message: "Invalid condition index")
        }
        func operands(_ operands: UFCConditionOperands) throws -> [RulesPreparedCondition] {
            try operands.conditionIndexes.map { operand in
                // Operands must come before the condition, so conditions cannot form a cycle.
                guard operand < index else {
                    throw Invalid(message: "Condition must only reference preceding conditions")
                }
                return try condition(at: operand, depth: depth + 1)
            }
        }
        let kind: RulesPreparedCondition.Kind
        switch configuration.conditions[Int(index)].kind {
        case .all(let all):
            kind = .all(try operands(all))
        case .any(let any):
            kind = .any(try operands(any))
        case .numeric(let condition):
            kind = .numeric(try attribute(at: condition.attributeIndex), try Self.comparator(condition.comparator), comparand: condition.comparand)
        case .regex(let condition):
            kind = .regex(try attribute(at: condition.attributeIndex), try regex(at: condition.regexIndex), negate: condition.negate)
        case .stringMembership(let condition):
            kind = .stringMembership(try attribute(at: condition.attributeIndex), try exactStrings(at: condition.stringIndexes), negate: condition.negate)
        case .sha256Membership(let condition):
            kind = .sha256Membership(try attribute(at: condition.attributeIndex), salt: condition.salt, digests: Set(condition.sha256), negate: condition.negate)
        case .attributePresence(let condition):
            kind = .attributePresence(try attribute(at: condition.attributeIndex), expectNull: condition.expectNull)
        case .version(let condition):
            kind = .version(try attribute(at: condition.attributeIndex), try Self.comparator(condition.comparator), try version(at: condition.versionIndex))
        case .stringComparison(let condition):
            kind = .stringComparison(
                try attribute(at: condition.attributeIndex),
                try Self.comparator(condition.comparator),
                try string(at: condition.stringIndex, "condition string"),
                negate: condition.negate
            )
        case .sha256StringComparison(let condition):
            kind = .sha256StringComparison(
                try attribute(at: condition.attributeIndex),
                try Self.comparator(condition.comparator),
                salt: condition.salt,
                length: Int(condition.length),
                digest: condition.sha256,
                negate: condition.negate
            )
        case .flagEvaluationStringMembership(let condition):
            kind = .flagEvaluation(
                flagKey: try string(at: condition.flagKeyStringIndex, "flag key"),
                variantKeys: try exactStrings(at: condition.variantKeyStringIndexes),
                negate: condition.negate
            )
        case nil:
            throw Invalid(message: "Unsupported condition")
        }
        let height: Int
        switch kind {
        case .all(let operands), .any(let operands):
            height = 1 + (operands.map(\.height).max() ?? 0)
        default:
            height = 0
        }
        return RulesPreparedCondition(index: index, kind: kind, height: height)
    }

    private static func comparator(_ comparator: UFCNumericComparator) throws -> RulesPreparedCondition.NumericComparator {
        switch comparator {
        case .lessThan: return .lessThan
        case .lessThanOrEqual: return .lessThanOrEqual
        case .greaterThan: return .greaterThan
        case .greaterThanOrEqual: return .greaterThanOrEqual
        default: throw Invalid(message: "Unsupported numeric comparator")
        }
    }

    private static func comparator(_ comparator: UFCStringComparator) throws -> RulesPreparedCondition.StringComparator {
        switch comparator {
        case .startsWith: return .startsWith
        case .endsWith: return .endsWith
        case .contains: return .contains
        default: throw Invalid(message: "Unsupported string comparator")
        }
    }

    private static func comparator(_ comparator: UFCSHA256StringComparator) throws -> RulesPreparedCondition.StringComparator {
        switch comparator {
        case .startsWith: return .startsWith
        case .endsWith: return .endsWith
        default: throw Invalid(message: "Unsupported SHA-256 string comparator")
        }
    }

    private static func comparator(_ comparator: UFCVersionComparator) throws -> RulesPreparedCondition.VersionComparator {
        switch comparator {
        case .equal: return .equal
        case .notEqual: return .notEqual
        case .lessThan: return .lessThan
        case .lessThanOrEqual: return .lessThanOrEqual
        case .greaterThan: return .greaterThan
        case .greaterThanOrEqual: return .greaterThanOrEqual
        default: throw Invalid(message: "Unsupported version comparator")
        }
    }

    // MARK: - Interned values

    private func attribute(at index: UInt32) throws -> RulesPreparedAttribute {
        if let cached = attributes[index] {
            return try cached.get()
        }
        let result = Result { () throws -> RulesPreparedAttribute in
            guard index < configuration.attributes.count else {
                throw Invalid(message: "Invalid attribute index")
            }
            switch configuration.attributes[Int(index)].kind {
            case .targetingKey:
                return RulesPreparedAttribute(index: index, kind: .targetingKey)
            case .attributePath(let path):
                guard case .objectKeyStringIndex(let nameIndex)? = path.segments.first?.kind else {
                    throw Invalid(message: "Invalid attribute path")
                }
                let segments = try path.segments.dropFirst().map { segment -> RulesPreparedAttribute.Segment in
                    switch segment.kind {
                    case .objectKeyStringIndex(let keyIndex)?: return .key(try string(at: keyIndex, "attribute path"))
                    case .arrayIndex(let arrayIndex)?: return .index(Int(arrayIndex))
                    case nil: throw Invalid(message: "Invalid attribute path")
                    }
                }
                return RulesPreparedAttribute(index: index, kind: .path(name: try string(at: nameIndex, "attribute path"), segments: segments))
            case nil:
                throw Invalid(message: "Unsupported attribute reference")
            }
        }.mapError { ($0 as? Invalid) ?? Invalid(message: "Invalid attribute") }
        attributes[index] = result
        return try result.get()
    }

    private func regex(at index: UInt32) throws -> RulesRegex {
        if let cached = regexes[index] {
            return try cached.get()
        }
        let result: Result<RulesRegex, Invalid>
        if index < configuration.regexes.count, let regex = RulesRegex(pattern: configuration.regexes[Int(index)]) {
            result = .success(regex)
        } else {
            result = .failure(Invalid(message: index < configuration.regexes.count ? "Invalid regular expression" : "Invalid regex index"))
        }
        regexes[index] = result
        return try result.get()
    }

    private func version(at index: UInt32) throws -> RulesVersion {
        guard index < configuration.versions.count else {
            throw Invalid(message: "Invalid version index")
        }
        let version = configuration.versions[Int(index)]
        guard let parsed = RulesVersion(components: version.components, prerelease: version.prerelease) else {
            throw Invalid(message: "Invalid version comparator")
        }
        return parsed
    }

    /// Parses a JSON variation value. Integers stay exact, as `AnyValue` decoding keeps them.
    private func jsonValue(at index: UInt32) throws -> AnyValue {
        if let cached = jsonValues[index] {
            return try cached.get()
        }
        let result: Result<AnyValue, Invalid>
        if index < configuration.jsonStrings.count, let value = try? JSONDecoder().decode(AnyValue.self, from: Data(configuration.jsonStrings[Int(index)].utf8)) {
            result = .success(value)
        } else {
            result = .failure(Invalid(message: index < configuration.jsonStrings.count ? "JSON variation value is invalid" : "Invalid JSON variation value index"))
        }
        jsonValues[index] = result
        return try result.get()
    }

    private func string(at index: UInt32, _ description: String) throws -> String {
        guard index < configuration.strings.count else {
            throw Invalid(message: "Invalid \(description) index")
        }
        return configuration.strings[Int(index)]
    }

    private func exactStrings(at indexes: [UInt32]) throws -> Set<RulesExactString> {
        Set(try indexes.map { RulesExactString(try string(at: $0, "condition string")) })
    }
}
