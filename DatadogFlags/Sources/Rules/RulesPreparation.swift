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
    /// Whether an allocation has an invalid randomization activation. Only a future-experiments-only opt-out reads the
    /// activations, so only that policy fails the flag, as in the browser SDK.
    let hasInvalidActivation: Bool
}

internal struct RulesPreparedAllocation {
    let key: String
    let targeting: RulesPreparedCondition?
    let partitionKeys: [RulesPreparedPartitionKey]
    let splits: [RulesPreparedSplit]
    /// Whether the allocation logs exposures. Experimentation opt-out skips only these allocations, the experiments.
    let doLog: Bool
    let activation: RulesRandomizationActivation
}

/// When the experiment of an allocation started to randomize subjects, for a future-experiments-only opt-out.
internal enum RulesRandomizationActivation: Equatable {
    case missing
    /// A `google.protobuf.Timestamp` from 0001-01-01T00:00:00Z to 9999-12-31T23:59:59.999999999Z.
    case valid(seconds: Int64, nanoseconds: Int32)
    case invalid

    /// The browser SDK's range for a protobuf activation.
    static let validSeconds: ClosedRange<Int64> = -62_135_596_800...253_402_300_799

    init(_ timestamp: UFCTimestamp?) {
        guard let timestamp else {
            self = .missing
            return
        }
        guard Self.validSeconds.contains(timestamp.seconds), (0..<1_000_000_000).contains(timestamp.nanos) else {
            self = .invalid
            return
        }
        self = .valid(seconds: timestamp.seconds, nanoseconds: timestamp.nanos)
    }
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
    /// The variation that the split serves, or why it is invalid. Like the server's evaluator and Android, an invalid
    /// variation fails only an evaluation that selects the split, with `PARSE_ERROR`.
    let variation: Result<RulesPreparedVariation, RulesPreparation.Invalid>
    let serialID: Int?
    let reason: RulesEvaluationReason
    /// The valid features, in the order of the configuration. Features never change the served variation.
    let features: [SplitFeature]
}

internal struct RulesPreparedVariation {
    let key: String
    let value: FlagAssignment.Variation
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
    /// The number of levels below this condition: 0 for a leaf or an empty `all` or `any`, otherwise one more than the
    /// highest operand.
    let height: Int
}

/// Validates the flags of one configuration when they are first evaluated, and keeps the results.
///
/// A flag is invalid, and evaluates to `PARSE_ERROR`, if any of its allocations has an invalid condition, partition
/// key or range, even an allocation that a subject never reaches. This matches the server's evaluator, which rejects
/// such a flag when it loads the configuration. An invalid variation is different: as on the server, it fails only an
/// evaluation that selects it. Conditions, regular expressions and attributes are shared by flags, so each one is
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
    /// The most levels of conditions under an allocation, counting the leaf conditions, as on Android. The backend
    /// nests at most four levels. The limit also bounds the recursion of preparation and evaluation.
    static let maxConditionDepth = 64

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
        // Each variation is read once. A split that serves an invalid variation fails only when it is selected.
        let variations = flag.variations.map { variation in
            Result {
                RulesPreparedVariation(key: try string(at: variation.keyStringIndex, "variation key"), value: try value(of: variation, variationType: variationType))
            }
            .mapError { ($0 as? Invalid) ?? Invalid(message: "Invalid variation") }
        }
        let allocations = try flag.allocations.map { allocation in
            try prepare(allocation, variations: variations)
        }
        return RulesPreparedFlag(
            key: key,
            variationType: variationType,
            allocations: allocations,
            hasInvalidActivation: allocations.contains { $0.activation == .invalid }
        )
    }

    private func prepare(_ allocation: UFCAllocation, variations: [Result<RulesPreparedVariation, Invalid>]) throws -> RulesPreparedAllocation {
        let targeting = try allocation.targetingConditionIndex.map { index in
            try condition(at: index, depth: 0)
        }
        let partitionKeys = try allocation.partitionKey.map(partitionKey)

        let preparedSplits = try allocation.splits.map { split in
            guard split.ranges.count == partitionKeys.count else {
                throw Invalid(message: "Split ranges do not match the partition keys")
            }
            let ranges = try zip(partitionKeys, split.ranges).map { partitionKey, range in
                try prepare(range, for: partitionKey)
            }
            return prepare(split, ranges: ranges, variations: variations)
        }
        return RulesPreparedAllocation(
            key: allocation.key,
            targeting: targeting,
            partitionKeys: partitionKeys,
            splits: preparedSplits,
            doLog: allocation.logExposureEvent,
            activation: RulesRandomizationActivation(allocation.randomizationActivatedAt)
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

    /// A time range can hold any 64-bit bound. A shard range must fit in 32 bits, as in the server's evaluator.
    private func prepare(_ range: UFCPartitionRange, for partitionKey: RulesPreparedPartitionKey) throws -> RulesPreparedRange {
        if case .shard = partitionKey {
            guard (range.from ?? 0) <= UInt64(UInt32.max), (range.to ?? 0) <= UInt64(UInt32.max) else {
                throw Invalid(message: "Shard range is out of range")
            }
        }
        return RulesPreparedRange(from: range.from, to: range.to)
    }

    private func prepare(_ split: UFCSplit, ranges: [RulesPreparedRange], variations: [Result<RulesPreparedVariation, Invalid>]) -> RulesPreparedSplit {
        // Any 32-bit serial ID is valid, a negative one included, as in the server's evaluator in production.
        let serialID = split.serialID.map { Int($0) }
        // The converter writes the reason of every split. Like the browser SDK and Android, a split without a reason, or
        // with a reason that this SDK does not know, reports UNKNOWN.
        let reason: RulesEvaluationReason
        switch split.reason {
        case .targetingMatch: reason = .targetingMatch
        case .split: reason = .split
        case .static: reason = .static
        case .default: reason = .default
        default: reason = .unknown
        }
        return RulesPreparedSplit(
            ranges: ranges,
            variation: split.variationIndex < variations.count ? variations[Int(split.variationIndex)] : .failure(Invalid(message: "Invalid split variation index")),
            serialID: serialID,
            reason: reason,
            features: Self.features(split.features)
        )
    }

    private func value(of variation: UFCVariation, variationType: RulesVariationType) throws -> FlagAssignment.Variation {
        switch (variation.value, variationType) {
        case let (.stringValueIndex(index)?, .string):
            return .string(try string(at: index, "string variation value"))
        case let (.integerValue(value)?, .integer):
            return Self.integerVariation(value, as: Int.self)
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

    /// Reads split features leniently, as the server's evaluator and the browser SDK do, and as `FlagAssignment` reads the
    /// features of a precomputed assignment: an invalid feature is skipped and never fails the flag, and the first valid
    /// feature wins for a repeated key.
    private static func features(_ features: [UFCFeature]) -> [SplitFeature] {
        SplitFeature.firstValidPerKey(features.lazy.map { feature -> SplitFeature? in
            let value: AnyValue
            switch feature.value {
            case .stringValue(let string)?: value = .string(string)
            case .numberValue(let number)?: value = .double(number)
            case .boolValue(let bool)?: value = .bool(bool)
            case nil: return nil
            }
            return SplitFeature.validated(key: feature.key, value: value, destinations: feature.destinations)
        })
    }

    // MARK: - Conditions

    /// Prepares a condition and its operands. `depth` is the number of levels above the condition: 0 for the
    /// allocation's root condition. The condition and the levels below it must fit in `maxConditionDepth`.
    private func condition(at index: UInt32, depth: Int) throws -> RulesPreparedCondition {
        if let cached = conditions[index] {
            let condition = try cached.get()
            guard depth + 1 + condition.height <= Self.maxConditionDepth else {
                throw Invalid.nestedTooDeeply
            }
            return condition
        }
        // Checking the depth before preparing the operands also bounds the recursion.
        guard depth + 1 <= Self.maxConditionDepth else {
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
            let attribute = try attribute(at: condition.attributeIndex)
            let comparator = try Self.comparator(condition.comparator)
            // As in the browser SDK and Android. The server's JSON configuration cannot hold a NaN comparand.
            guard !condition.comparand.isNaN else {
                throw Invalid(message: "Invalid numeric comparand")
            }
            kind = .numeric(attribute, comparator, comparand: condition.comparand)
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
                length: Self.int(condition.length, as: Int.self),
                digest: condition.sha256,
                negate: condition.negate
            )
        case .flagEvaluationStringMembership(let condition):
            let flagKey = try string(at: condition.flagKeyStringIndex, "flag key")
            // The server's evaluator rejects these conditions when it loads the configuration, and so does Android.
            guard !flagKey.isEmpty else {
                throw Invalid(message: "Flag evaluation key must not be empty")
            }
            guard !condition.variantKeyStringIndexes.isEmpty else {
                throw Invalid(message: "Flag evaluation condition must list variant keys")
            }
            kind = .flagEvaluation(flagKey: flagKey, variantKeys: try exactStrings(at: condition.variantKeyStringIndexes), negate: condition.negate)
        case nil:
            throw Invalid(message: "Unsupported condition")
        }
        let height: Int
        switch kind {
        case .all(let operands), .any(let operands):
            height = operands.map { $0.height + 1 }.max() ?? 0
        default:
            height = 0
        }
        return RulesPreparedCondition(index: index, kind: kind, height: height)
    }

    /// An integer variation. `Int` has 64 bits on every platform with a 64-bit word. On a 32-bit watch, an integer above
    /// `Int32.max` is a `Double` when one holds it exactly. Otherwise no typed read returns it, so that it is not rounded:
    /// on 64-bit platforms, a `Double` read of it also returns `TYPE_MISMATCH`.
    static func integerVariation<T: FixedWidthInteger & SignedInteger>(_ value: Int64, as type: T.Type) -> FlagAssignment.Variation {
        guard T(exactly: value) != nil, let integer = Int(exactly: value) else {
            return Double(exactly: value).map(FlagAssignment.Variation.double) ?? .unknown("integer")
        }
        return .integer(integer)
    }

    /// A length or an array index from the configuration. On 32-bit watchOS, `Int` holds at most `Int32.max`, and
    /// `Int(_:)` traps above it. A larger value becomes `T.max` instead: no string or array is that long, so the
    /// condition does not match, as on 64-bit platforms and in the browser.
    static func int<T: FixedWidthInteger & SignedInteger>(_ value: UInt32, as type: T.Type) -> T {
        T(exactly: value) ?? T.max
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
                    case .arrayIndex(let arrayIndex)?: return .index(Self.int(arrayIndex, as: Int.self))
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
    /// `JSONDecoder` and `AnyValue` recurse once per level, so a deeply nested value can overflow a thread stack. A deeper
    /// variation fails only the evaluations that select it, as libdatadog rejects one deeper than serde_json's 127 levels.
    static let maxJSONNesting = 100

    /// The deepest nesting of arrays and objects in JSON text, outside strings.
    static func jsonNesting(_ json: String) -> Int {
        var depth = 0, deepest = 0, inString = false, escaped = false
        for byte in json.utf8 {
            if inString {
                if escaped {
                    escaped = false
                } else if byte == UInt8(ascii: "\\") {
                    escaped = true
                } else if byte == UInt8(ascii: "\"") {
                    inString = false
                }
                continue
            }
            switch byte {
            case UInt8(ascii: "\""): inString = true
            case UInt8(ascii: "["), UInt8(ascii: "{"):
                depth += 1
                deepest = max(deepest, depth)
            case UInt8(ascii: "]"), UInt8(ascii: "}"): depth -= 1
            default: break
            }
        }
        return deepest
    }

    private func jsonValue(at index: UInt32) throws -> AnyValue {
        if let cached = jsonValues[index] {
            return try cached.get()
        }
        let result: Result<AnyValue, Invalid>
        // A raw NUL is invalid in JSON text, and it makes `JSONDecoder` read the bytes as UTF-16 or UTF-32, which the
        // nesting check does not scan.
        if index < configuration.jsonStrings.count,
           !configuration.jsonStrings[Int(index)].utf8.contains(0),
           Self.jsonNesting(configuration.jsonStrings[Int(index)]) <= Self.maxJSONNesting,
           let value = try? JSONDecoder().decode(AnyValue.self, from: Data(configuration.jsonStrings[Int(index)].utf8)) {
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
