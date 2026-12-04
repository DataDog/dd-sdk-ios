/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import CryptoKit
import Foundation

/// Evaluates the flags of one rules-based configuration on the device, as the server's evaluator does for
/// precomputed assignments. It does no I/O and sends no exposures, evaluation events or telemetry.
///
/// One evaluation reads one configuration, one context, one clock reading and one experimentation opt-out policy,
/// including for prerequisite flags. The evaluator validates each flag when it is first evaluated and keeps the
/// result, so create one evaluator per configuration. It is thread-safe.
internal final class RulesEvaluator {
    static let defaultMaxDependencyDepth = 10

    /// The deepest prerequisite edge, counted from the requested flag at depth 0.
    let maxDependencyDepth: Int
    let observeFullEvaluationData: Bool
    private let preparation: RulesPreparation

    init(configuration: RulesConfiguration) {
        if let depth = configuration.evaluatorParams?.maxDependencyDepth {
            // Like the server's evaluator, an out-of-range depth rejects every dependency edge.
            self.maxDependencyDepth = depth <= 255 ? Int(depth) : 0
        } else {
            self.maxDependencyDepth = Self.defaultMaxDependencyDepth
        }
        self.observeFullEvaluationData = configuration.observeFullEvaluationData
        self.preparation = RulesPreparation(configuration: configuration)
    }

    /// Evaluates a flag as `T`, one of the `FlagValue` types. Returns `defaultValue` with an error or the `DEFAULT` reason
    /// when no variation is served.
    ///
    /// `experimentationOptOut` is the subject's policy, as `FlagsEvaluationContext.experimentationOptOut(mode:)`
    /// builds it from `dd_experimentation_opt_out_at`. `nil` applies every allocation. As in the browser SDK, an opt-out
    /// skips allocations that log exposures, before the time window, targeting and sharding:
    /// - `.immediate` skips all of them;
    /// - `.futureExperimentsOnly` skips one whose randomization activation is missing, or at or after the cutoff.
    ///   It fails a flag with an invalid activation with `PARSE_ERROR`, even in an allocation that is not reached.
    func evaluate<T: FlagValue>(
        flagKey: String,
        defaultValue: T,
        context: RulesEvaluationContext,
        now: Date,
        experimentationOptOut: ExperimentationOptOut? = nil
    ) -> RulesEvaluation<T> {
        let milliseconds = (now.timeIntervalSince1970 * 1_000).rounded(.down)
        let timestamp = Int64(exactly: milliseconds) ?? (milliseconds < 0 ? .min : .max)

        func result(_ reason: RulesEvaluationReason, error: RulesEvaluationError? = nil, dependencies: [RulesDependencyEvaluation] = []) -> RulesEvaluation<T> {
            RulesEvaluation(
                flagKey: flagKey,
                value: defaultValue,
                variant: nil,
                reason: reason,
                error: error,
                assignment: nil,
                evaluationTimestampMs: timestamp,
                observeFullEvaluationData: observeFullEvaluationData,
                dependencies: dependencies
            )
        }
        func failure(_ code: RulesEvaluationErrorCode, _ message: String, dependencies: [RulesDependencyEvaluation] = []) -> RulesEvaluation<T> {
            result(.error, error: RulesEvaluationError(code: code, message: message), dependencies: dependencies)
        }

        let flag: RulesPreparedFlag
        switch preparation.flag(flagKey) {
        case .missing:
            return failure(.flagNotFound, "Flag not found")
        case .invalid(let message):
            return failure(.parseError, message)
        case .valid(let prepared):
            flag = prepared
        }
        guard Self.accepts(flag.variationType, as: T.self) else {
            return failure(.typeMismatch, "Flag variation type is \(flag.variationType.valueType)")
        }

        var session = RulesEvaluationSession(
            preparation: preparation,
            context: context,
            nowMilliseconds: timestamp,
            experimentationOptOut: experimentationOptOut,
            maxDependencyDepth: maxDependencyDepth
        )
        let outcome: RulesEvaluationSession.Outcome?
        do {
            outcome = try session.evaluate(flag, depth: 0).outcome
        } catch {
            let failure = error as? RulesEvaluationSession.Failure ?? .init(code: .general, message: "Flag evaluation failed")
            return result(.error, error: failure.rootError, dependencies: session.dependencies(selectedKeys: []))
        }
        guard let outcome else {
            return result(.default, dependencies: session.dependencies(selectedKeys: []))
        }
        guard let value = Self.value(outcome.assignment.value, as: T.self) else {
            return failure(.typeMismatch, "Variation value cannot be read as \(T.self)", dependencies: session.dependencies(selectedKeys: []))
        }
        return RulesEvaluation(
            flagKey: flagKey,
            value: value,
            variant: outcome.assignment.variationKey,
            reason: outcome.assignment.reason,
            error: nil,
            assignment: outcome.assignment,
            evaluationTimestampMs: timestamp,
            observeFullEvaluationData: observeFullEvaluationData,
            dependencies: session.dependencies(selectedKeys: outcome.selectedDependencyKeys)
        )
    }

    /// Whether a flag of `variationType` can be read as `T` before evaluating it. A number flag can be read as
    /// `Int` or `Double`. Whether its value converts exactly is checked after evaluation.
    private static func accepts<T>(_ variationType: RulesVariationType, as type: T.Type) -> Bool {
        switch variationType {
        case .boolean: return T.self == Bool.self
        case .string: return T.self == String.self
        case .integer, .numeric: return T.self == Int.self || T.self == Double.self
        case .json: return T.self == AnyValue.self
        }
    }

    /// Reads a served value as `T`. Numbers convert between `Int` and `Double` only when the conversion is exact:
    /// `3.0` reads as `Int` 3, but `2.5` does not, and neither does an integer above 2^53 as `Double`.
    private static func value<T>(_ value: RulesValue, as type: T.Type) -> T? {
        switch value {
        case .boolean(let value):
            return value as? T
        case .string(let value):
            return value as? T
        case .integer(let value):
            return T.self == Double.self ? Double(exactly: value) as? T : Int(exactly: value) as? T
        case .double(let value):
            return T.self == Int.self ? Int(exactly: value) as? T : value as? T
        case .object(let value):
            return value as? T
        }
    }
}

/// The state of one evaluation, shared by the requested flag and its prerequisites: one context and one clock reading.
private struct RulesEvaluationSession {
    struct Outcome {
        let assignment: RulesAssignment
        /// The prerequisites of the selected rule, including theirs.
        let selectedDependencyKeys: [String]
    }

    struct Failure: Error {
        let code: RulesEvaluationErrorCode
        let message: String
        /// The prerequisite where the failure started, if it started in a prerequisite.
        var prerequisite: String?

        /// The error of the requested flag. A failed prerequisite fails the requested flag with `GENERAL`.
        var rootError: RulesEvaluationError {
            guard let prerequisite else {
                return RulesEvaluationError(code: code, message: message)
            }
            return RulesEvaluationError(code: .general, message: "prerequisite flag \"\(prerequisite)\" failed: \(message)")
        }
    }

    private struct Memo {
        let assignment: RulesAssignment
        let descendantDepth: Int
        let selectedKeys: [String]
    }

    private enum Resolution {
        case value(AnyValue)
        case missing
    }

    let preparation: RulesPreparation
    let context: RulesEvaluationContext
    /// The clock reading in whole Unix milliseconds, rounded down.
    let nowMilliseconds: Int64
    let experimentationOptOut: ExperimentationOptOut?
    let maxDependencyDepth: Int

    private var attributes: [UInt32: Resolution] = [:]
    /// The flags being evaluated, from the requested flag to the current prerequisite.
    private var path: [RulesExactString] = []
    private var completed: [RulesExactString: Memo] = [:]
    private var records: [(flagKey: String, outcome: RulesDependencyEvaluation.Outcome)] = []
    private var recordedKeys: Set<RulesExactString> = []
    /// Set when a prerequisite fails. Only the prerequisite where a failure starts reports its own error code.
    private var dependencyFailed = false

    init(
        preparation: RulesPreparation,
        context: RulesEvaluationContext,
        nowMilliseconds: Int64,
        experimentationOptOut: ExperimentationOptOut?,
        maxDependencyDepth: Int
    ) {
        self.preparation = preparation
        self.context = context
        self.nowMilliseconds = nowMilliseconds
        self.experimentationOptOut = experimentationOptOut
        self.maxDependencyDepth = maxDependencyDepth
    }

    /// The prerequisites in evaluation order. Those in `selectedKeys` are present in the served assignment.
    func dependencies(selectedKeys: [String]) -> [RulesDependencyEvaluation] {
        let selected = Set(selectedKeys.map(RulesExactString.init))
        return records.map { record in
            var isPresent = false
            if case .assigned = record.outcome {
                isPresent = selected.contains(RulesExactString(record.flagKey))
            }
            return RulesDependencyEvaluation(flagKey: record.flagKey, outcome: record.outcome, isPresentInAssignment: isPresent)
        }
    }

    // MARK: - Flags

    /// Evaluates a flag at a prerequisite depth. Returns `nil` as the outcome when no allocation serves a variation.
    mutating func evaluate(_ flag: RulesPreparedFlag, depth: Int) throws -> (outcome: Outcome?, descendantDepth: Int) {
        path.append(RulesExactString(flag.key))
        defer { path.removeLast() }
        var maxReachedDepth = depth
        var conditionResults: [UInt32: (matches: Bool, dependencyKeys: [String])] = [:]

        // Like the browser SDK, a policy that reads activations checks all of them first, also in allocations that are
        // not reached, so the result never depends on which allocation a subject reaches.
        if case .futureExperimentsOnly? = experimentationOptOut, flag.hasInvalidActivation {
            throw Failure(code: .parseError, message: "Invalid randomization activation timestamp")
        }
        for allocation in flag.allocations {
            // Opt-out applies first, as in the server's evaluator and the browser SDK, so an excluded experiment
            // evaluates no condition, no prerequisite and no shard.
            guard !excludesForOptOut(allocation) else {
                continue
            }
            // Like the server's evaluator, the allocation's time window applies before its targeting rules.
            let splits = allocation.splits.filter { split in
                zip(allocation.partitionKeys, split.ranges).allSatisfy { partitionKey, range in
                    guard case .time = partitionKey else {
                        return true
                    }
                    return range.containsTime(nowMilliseconds)
                }
            }
            guard !splits.isEmpty else {
                continue
            }
            var dependencyKeys: [String] = []
            if let targeting = allocation.targeting {
                let targetingResult = try evaluate(targeting, depth: depth, results: &conditionResults, maxReachedDepth: &maxReachedDepth)
                guard targetingResult.matches else {
                    continue
                }
                dependencyKeys = targetingResult.dependencyKeys
            }
            var shards = [UInt32?](repeating: nil, count: allocation.partitionKeys.count)
            for split in splits {
                guard try matchesShards(split, of: allocation, shards: &shards) else {
                    continue
                }
                // Like the server's evaluator, an invalid variation fails only the evaluations that select it.
                let variation: RulesPreparedVariation
                switch split.variation {
                case .success(let valid):
                    variation = valid
                case .failure(let invalid):
                    throw Failure(code: .parseError, message: invalid.message)
                }
                let assignment = RulesAssignment(
                    value: variation.value,
                    variationKey: variation.key,
                    variationType: flag.variationType,
                    allocationKey: allocation.key,
                    reason: split.reason,
                    doLog: allocation.doLog,
                    serialID: split.serialID,
                    features: split.features
                )
                return (Outcome(assignment: assignment, selectedDependencyKeys: dependencyKeys), maxReachedDepth - depth)
            }
        }
        return (nil, maxReachedDepth - depth)
    }

    /// Whether the subject's experimentation opt-out skips the allocation, as the browser SDK's `excludesExperimentAt`
    /// and the server's evaluator decide. Only an allocation that logs exposures, an experiment, can be skipped.
    private func excludesForOptOut(_ allocation: RulesPreparedAllocation) -> Bool {
        guard allocation.doLog, let policy = experimentationOptOut else {
            return false
        }
        switch policy {
        case .immediate:
            return true
        case .futureExperimentsOnly(let cutoff):
            guard case let .valid(seconds, nanoseconds) = allocation.activation else {
                // A missing activation is skipped. An invalid one already failed the flag.
                return true
            }
            // Compare whole seconds, then nanoseconds: `Date` cannot hold every nanosecond of these instants.
            return (seconds, nanoseconds) >= (cutoff.seconds, cutoff.nanoseconds)
        }
    }

    /// Whether the subject's shards are in the split's ranges. A shard is computed only for a split that constrains it,
    /// so a split without shard ranges needs no targeting key.
    private mutating func matchesShards(_ split: RulesPreparedSplit, of allocation: RulesPreparedAllocation, shards: inout [UInt32?]) throws -> Bool {
        for (index, (partitionKey, range)) in zip(allocation.partitionKeys, split.ranges).enumerated() {
            guard case let .shard(salt, attribute, totalShards) = partitionKey, range.from != nil || range.to != nil else {
                continue
            }
            let shard: UInt32
            if let computed = shards[index] {
                shard = computed
            } else {
                shard = try self.shard(salt: salt, attribute: attribute, totalShards: totalShards)
                shards[index] = shard
            }
            if let from = range.from, UInt64(shard) < from {
                return false
            }
            if let to = range.to, UInt64(shard) >= to {
                return false
            }
        }
        return true
    }

    private mutating func shard(salt: Data, attribute: RulesPreparedAttribute, totalShards: UInt32) throws -> UInt32 {
        guard let value = resolve(attribute) else {
            if case .targetingKey = attribute.kind {
                throw Failure(code: .targetingKeyMissing, message: "Targeting key is required for split evaluation")
            }
            throw Failure(code: .invalidContext, message: "Evaluation context is missing a required partition attribute")
        }
        guard let text = RulesCoercion.string(from: value) else {
            throw Failure(code: .invalidContext, message: "Evaluation context has an invalid partition attribute")
        }
        var md5 = Insecure.MD5()
        md5.update(data: salt)
        md5.update(data: Data(text.utf8))
        let prefix = md5.finalize().prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return prefix % totalShards
    }

    // MARK: - Conditions

    private mutating func evaluate(
        _ condition: RulesPreparedCondition,
        depth: Int,
        results: inout [UInt32: (matches: Bool, dependencyKeys: [String])],
        maxReachedDepth: inout Int
    ) throws -> (matches: Bool, dependencyKeys: [String]) {
        if let cached = results[condition.index] {
            return cached
        }
        var result: (matches: Bool, dependencyKeys: [String]) = (false, [])
        switch condition.kind {
        case .all(let operands):
            var keys: [String] = []
            result = (true, [])
            for operand in operands {
                let operandResult = try evaluate(operand, depth: depth, results: &results, maxReachedDepth: &maxReachedDepth)
                guard operandResult.matches else {
                    result = (false, [])
                    break
                }
                let newKeys = operandResult.dependencyKeys.filter { !keys.contains($0) }
                keys.append(contentsOf: newKeys)
                result = (true, keys)
            }
        case .any(let operands):
            for operand in operands {
                let operandResult = try evaluate(operand, depth: depth, results: &results, maxReachedDepth: &maxReachedDepth)
                if operandResult.matches {
                    result = operandResult
                    break
                }
            }
        case let .flagEvaluation(flagKey, variantKeys, negate):
            result = try evaluatePrerequisite(flagKey, variantKeys: variantKeys, negate: negate, depth: depth, maxReachedDepth: &maxReachedDepth)
        default:
            result = (matches(condition.kind), [])
        }
        results[condition.index] = result
        return result
    }

    /// A leaf condition. A missing or null attribute never matches, even for a negated condition, except for
    /// attribute presence. A value that a condition cannot use, such as a dictionary for a string check, does not match.
    private mutating func matches(_ condition: RulesPreparedCondition.Kind) -> Bool {
        switch condition {
        case let .numeric(attribute, comparator, comparand):
            guard let value = resolve(attribute), let number = RulesCoercion.number(from: value) else {
                return false
            }
            // A NaN attribute never matches, as in the server's evaluator. A NaN comparand fails preparation.
            switch comparator {
            case .lessThan: return number < comparand
            case .lessThanOrEqual: return number <= comparand
            case .greaterThan: return number > comparand
            case .greaterThanOrEqual: return number >= comparand
            }
        case let .regex(attribute, regex, negate):
            guard let text = string(attribute) else {
                return false
            }
            return regex.matches(text) != negate
        case let .stringMembership(attribute, values, negate):
            guard let text = string(attribute) else {
                return false
            }
            return values.contains(RulesExactString(text)) != negate
        case let .sha256Membership(attribute, salt, digests, negate):
            guard let text = string(attribute) else {
                return false
            }
            return digests.contains(Self.sha256(salt, Data(text.utf8))) != negate
        case let .attributePresence(attribute, expectNull):
            return (resolve(attribute) == nil) == expectNull
        case let .version(attribute, comparator, comparand):
            // Only a string attribute can be a version.
            guard case .string(let text)? = resolve(attribute), let version = RulesVersion(text) else {
                return false
            }
            let ordering = version.comparePrecedence(to: comparand)
            switch comparator {
            case .equal: return ordering == .orderedSame
            case .notEqual: return ordering != .orderedSame
            case .lessThan: return ordering == .orderedAscending
            case .lessThanOrEqual: return ordering != .orderedDescending
            case .greaterThan: return ordering == .orderedDescending
            case .greaterThanOrEqual: return ordering != .orderedAscending
            }
        case let .stringComparison(attribute, comparator, expected, negate):
            guard let text = string(attribute) else {
                return false
            }
            // Compare UTF-8 bytes: Swift's `hasPrefix` compares characters, so `"e\u{301}"` would not start with `"e"`.
            let matches: Bool
            switch comparator {
            case .startsWith: matches = text.utf8.starts(with: expected.utf8)
            case .endsWith: matches = text.utf8.reversed().starts(with: expected.utf8.reversed())
            case .contains: matches = expected.isEmpty || (text as NSString).range(of: expected, options: .literal).location != NSNotFound
            }
            return matches != negate
        case let .sha256StringComparison(attribute, comparator, salt, length, digest, negate):
            guard let text = string(attribute) else {
                return false
            }
            let bytes = Array(text.utf8)
            var matches = false
            if length <= bytes.count {
                let start = comparator == .endsWith ? bytes.count - length : 0
                let end = start + length
                // The extracted bytes must start and end on a code point boundary.
                let isBoundary = { (index: Int) in index == 0 || index == bytes.count || bytes[index] & 0xC0 != 0x80 }
                matches = isBoundary(start) && isBoundary(end) && Self.sha256(salt, Data(bytes[start..<end])) == digest
            }
            return matches != negate
        case .all, .any, .flagEvaluation:
            return false
        }
    }

    private static func sha256(_ salt: Data, _ value: Data) -> Data {
        var hash = SHA256()
        hash.update(data: salt)
        hash.update(data: value)
        return Data(hash.finalize())
    }

    // MARK: - Prerequisites

    /// Evaluates a flag-evaluation condition, as the server's evaluator does. A prerequisite is evaluated once per
    /// evaluation. A missing prerequisite, a prerequisite without an assignment, a cycle or a depth above
    /// `maxDependencyDepth` fails the whole evaluation.
    private mutating func evaluatePrerequisite(
        _ flagKey: String,
        variantKeys: Set<RulesExactString>,
        negate: Bool,
        depth: Int,
        maxReachedDepth: inout Int
    ) throws -> (matches: Bool, dependencyKeys: [String]) {
        let key = RulesExactString(flagKey)
        let dependencyDepth = depth + 1
        if let memo = completed[key] {
            guard dependencyDepth + memo.descendantDepth <= maxDependencyDepth else {
                dependencyFailed = true
                throw Failure(code: .general, message: "maximum flag dependency depth exceeded", prerequisite: flagKey)
            }
            maxReachedDepth = max(maxReachedDepth, dependencyDepth + memo.descendantDepth)
            let matches = variantKeys.contains(RulesExactString(memo.assignment.variationKey)) != negate
            return (matches, matches ? memo.selectedKeys : [])
        }
        guard !path.contains(key) else {
            dependencyFailed = true
            throw Failure(code: .general, message: "flag dependency cycle detected", prerequisite: flagKey)
        }
        guard dependencyDepth <= maxDependencyDepth else {
            return try fail(flagKey, .general, "maximum flag dependency depth exceeded")
        }
        let flag: RulesPreparedFlag
        switch preparation.flag(flagKey) {
        case .missing:
            return try fail(flagKey, .flagNotFound, "prerequisite flag is missing")
        case .invalid(let message):
            return try fail(flagKey, .parseError, message)
        case .valid(let prepared):
            flag = prepared
        }

        let evaluated: (outcome: Outcome?, descendantDepth: Int)
        do {
            evaluated = try evaluate(flag, depth: dependencyDepth)
        } catch {
            var failure = error as? Failure ?? Failure(code: .general, message: "prerequisite flag evaluation failed")
            if dependencyFailed {
                // A failure in a deeper prerequisite: this prerequisite reports `GENERAL`.
                record(flagKey, .failed(failure.rootError))
            } else {
                // The prerequisite where the failure starts keeps its error code, `TARGETING_KEY_MISSING` included, as in
                // the browser SDK and on Android.
                record(flagKey, .failed(RulesEvaluationError(code: failure.code, message: failure.message)))
                failure.prerequisite = flagKey
                dependencyFailed = true
            }
            throw failure
        }
        guard let outcome = evaluated.outcome else {
            return try fail(flagKey, .general, "prerequisite flag evaluation returned no variant")
        }
        record(flagKey, .assigned(outcome.assignment))
        var selectedKeys = outcome.selectedDependencyKeys
        if !selectedKeys.contains(flagKey) {
            selectedKeys.append(flagKey)
        }
        completed[key] = Memo(assignment: outcome.assignment, descendantDepth: evaluated.descendantDepth, selectedKeys: selectedKeys)
        maxReachedDepth = max(maxReachedDepth, dependencyDepth + evaluated.descendantDepth)
        let matches = variantKeys.contains(RulesExactString(outcome.assignment.variationKey)) != negate
        return (matches, matches ? selectedKeys : [])
    }

    /// Records a prerequisite that failed before or after its own evaluation, and fails the evaluation.
    private mutating func fail(_ flagKey: String, _ code: RulesEvaluationErrorCode, _ message: String) throws -> (matches: Bool, dependencyKeys: [String]) {
        record(flagKey, .failed(RulesEvaluationError(code: code, message: message)))
        dependencyFailed = true
        throw Failure(code: code, message: message, prerequisite: flagKey)
    }

    private mutating func record(_ flagKey: String, _ outcome: RulesDependencyEvaluation.Outcome) {
        if recordedKeys.insert(RulesExactString(flagKey)).inserted {
            records.append((flagKey, outcome))
        }
    }

    // MARK: - Attributes

    /// The attribute's value, or `nil` if it is missing or null.
    private mutating func resolve(_ attribute: RulesPreparedAttribute) -> AnyValue? {
        if let cached = attributes[attribute.index] {
            guard case .value(let value) = cached else {
                return nil
            }
            return value
        }
        let value = Self.value(of: attribute, in: context)
        attributes[attribute.index] = value.map(Resolution.value) ?? .missing
        return value
    }

    private mutating func string(_ attribute: RulesPreparedAttribute) -> String? {
        resolve(attribute).flatMap(RulesCoercion.string(from:))
    }

    private static func value(of attribute: RulesPreparedAttribute, in context: RulesEvaluationContext) -> AnyValue? {
        switch attribute.kind {
        case .targetingKey:
            return context.targetingKey.map(AnyValue.string)
        case let .path(name, segments):
            // The targeting key is not an attribute, as on Android: only a targeting key reference reads it. The
            // converter writes a condition on `id` with an explicit fallback to the targeting key.
            var value = context.attributes.exactValue(forKey: name)
            for segment in segments {
                switch (segment, value) {
                case let (.key(key), .dictionary(dictionary)?):
                    value = dictionary.exactValue(forKey: key)
                case let (.index(index), .array(array)?) where index < array.count:
                    value = array[index]
                default:
                    return nil
                }
            }
            if case .null? = value {
                return nil
            }
            return value
        }
    }
}
