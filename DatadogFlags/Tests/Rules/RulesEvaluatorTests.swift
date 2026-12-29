/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest

@_spi(Internal)
@testable import DatadogFlags

final class RulesEvaluatorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_796_083_200.1234) // 2026-12-01T00:00:00.1234Z

    /// Whether the condition that `build` returns matches the context.
    // swiftlint:disable function_default_parameter_at_end
    private func matches(
        _ attributes: [String: AnyValue] = [:],
        targetingKey: String? = "subject",
        file: StaticString = #filePath,
        line: UInt = #line,
        _ build: (inout RulesTestConfiguration) -> UFCCondition.Kind
    ) -> Bool {
        // swiftlint:enable function_default_parameter_at_end
        var builder = RulesTestConfiguration()
        let condition = builder.condition(build(&builder))
        builder.conditionalFlag(targeting: condition)
        let evaluation = RulesEvaluator(configuration: builder.configuration)
            .evaluate(flagKey: "flag", defaultValue: "default", context: .init(targetingKey: targetingKey, attributes: attributes), now: now)
        XCTAssertNil(evaluation.error, file: file, line: line)
        return evaluation.value == "match"
    }

    // swiftlint:disable function_default_parameter_at_end
    private func evaluate<T: FlagValue>(
        _ builder: RulesTestConfiguration,
        _ flagKey: String = "flag",
        defaultValue: T,
        targetingKey: String? = "subject",
        _ attributes: [String: AnyValue] = [:],
        now: Date? = nil,
        optOut: ExperimentationOptOut? = nil
    ) -> RulesEvaluation<T> {
        // swiftlint:enable function_default_parameter_at_end
        RulesEvaluator(configuration: builder.configuration).evaluate(
            flagKey: flagKey,
            defaultValue: defaultValue,
            context: .init(targetingKey: targetingKey, attributes: attributes),
            now: now ?? self.now,
            experimentationOptOut: optOut
        )
    }

    // MARK: - Condition operators

    func testNumericComparators() {
        func numeric(_ comparator: UFCNumericComparator, _ comparand: Double, _ value: AnyValue) -> Bool {
            matches(["age": value]) { builder in
                var condition = UFCNumericCondition()
                condition.attributeIndex = builder.attribute("age")
                condition.comparator = comparator
                condition.comparand = comparand
                return .numeric(condition)
            }
        }
        XCTAssertTrue(numeric(.lessThan, 18, .int(17)))
        XCTAssertFalse(numeric(.lessThan, 18, .int(18)))
        XCTAssertTrue(numeric(.lessThanOrEqual, 18, .double(18)))
        XCTAssertTrue(numeric(.greaterThan, 18, .string("18.5")))
        XCTAssertFalse(numeric(.greaterThan, 18, .double(18)))
        XCTAssertTrue(numeric(.greaterThanOrEqual, 18, .int(18)))
        XCTAssertFalse(numeric(.greaterThanOrEqual, 18, .bool(true)), "A boolean is not a number")
        XCTAssertFalse(numeric(.greaterThanOrEqual, 18, .null))
        XCTAssertTrue(numeric(.lessThan, .infinity, .int(18)), "An infinite comparand is valid")
    }

    func testRegexConditionAndNegation() {
        func regex(_ pattern: String, _ value: AnyValue?, negate: Bool = false) -> Bool {
            matches(value.map { ["email": $0] } ?? [:]) { builder in
                var condition = UFCRegexCondition()
                condition.attributeIndex = builder.attribute("email")
                condition.regexIndex = builder.regex(pattern)
                condition.negate = negate
                return .regex(condition)
            }
        }
        XCTAssertTrue(regex("@example\\.com$", .string("a@example.com")))
        XCTAssertFalse(regex("@example\\.com$", .string("a@example.org")))
        XCTAssertTrue(regex("@example\\.com$", .string("a@example.org"), negate: true))
        XCTAssertFalse(regex("@example\\.com$", nil, negate: true), "A missing attribute never matches")
        XCTAssertTrue(regex("^4", .int(42)), "A number matches as its string")
        XCTAssertTrue(regex("", .string("a@example.org")), "An empty pattern matches every string, as in Rust")
    }

    func testStringMembershipAndNegation() {
        func oneOf(_ values: [String], _ value: AnyValue?, negate: Bool = false) -> Bool {
            matches(value.map { ["country": $0] } ?? [:]) { builder in
                var condition = UFCStringMembershipCondition()
                condition.attributeIndex = builder.attribute("country")
                condition.stringIndexes = values.map { builder.string($0) }
                condition.negate = negate
                return .stringMembership(condition)
            }
        }
        XCTAssertTrue(oneOf(["US", "CA"], .string("CA")))
        XCTAssertFalse(oneOf(["US", "CA"], .string("us")))
        XCTAssertTrue(oneOf(["US"], .string("FR"), negate: true))
        XCTAssertFalse(oneOf(["US"], nil, negate: true), "NOT_ONE_OF does not match a missing attribute")
        XCTAssertTrue(oneOf(["true"], .bool(true)))
        XCTAssertFalse(oneOf(["1"], .bool(true)))
    }

    func testSHA256MembershipMatchesTheSaltedDigest() {
        // sha256("salt" + "alice@example.com"), computed outside the SDK.
        let alice = Data(hex: "109f0b7ded1d94140eda40c1286befd64aec56290dba9e6642f3d096e9fc3b05")
        func hashedOneOf(_ value: AnyValue?, negate: Bool = false) -> Bool {
            matches(value.map { ["email": $0] } ?? [:]) { builder in
                var condition = UFCSHA256MembershipCondition()
                condition.attributeIndex = builder.attribute("email")
                condition.salt = Data("salt".utf8)
                condition.sha256 = [alice]
                condition.negate = negate
                return .sha256Membership(condition)
            }
        }
        XCTAssertTrue(hashedOneOf(.string("alice@example.com")))
        XCTAssertFalse(hashedOneOf(.string("bob@example.com")))
        XCTAssertTrue(hashedOneOf(.string("bob@example.com"), negate: true))
        XCTAssertFalse(hashedOneOf(nil, negate: true))
    }

    func testSHA256StringComparisonExtractsWholeCodePoints() {
        func hashed(_ comparator: UFCSHA256StringComparator, length: UInt32, digest: String, _ value: String, negate: Bool = false) -> Bool {
            matches(["email": .string(value)]) { builder in
                var condition = UFCSHA256StringComparisonCondition()
                condition.attributeIndex = builder.attribute("email")
                condition.salt = Data("s".utf8)
                condition.comparator = comparator
                condition.length = length
                condition.sha256 = Data(hex: digest)
                condition.negate = negate
                return .sha256StringComparison(condition)
            }
        }
        // sha256("s" + "user@"), sha256("s" + "example.com") and sha256("s" + "hé"), computed outside the SDK.
        let userPrefix = "ce7535d21e42728b109082ba0ed3b143d49b952e974b674f61cef385e91f68c7"
        let domainSuffix = "8ae9b3bd9f6f909507d9fe5cc01dcf71fb09d7f5e560ab9ccccb68abd090e70a"
        let accentedPrefix = "ba7b6df659ba0acd1ba80b926ef96f22ca7f5fde2aad12adb34b0d1128e85e6c"
        XCTAssertTrue(hashed(.startsWith, length: 5, digest: userPrefix, "user@example.com"))
        XCTAssertFalse(hashed(.startsWith, length: 5, digest: userPrefix, "admin@example.com"))
        XCTAssertTrue(hashed(.endsWith, length: 11, digest: domainSuffix, "user@example.com"))
        XCTAssertTrue(hashed(.endsWith, length: 11, digest: domainSuffix, "user@example.org", negate: true))
        XCTAssertFalse(hashed(.startsWith, length: 50, digest: userPrefix, "user@"), "The attribute is shorter than the length")
        // "hé" is 3 UTF-8 bytes. A length of 2 would split "é".
        XCTAssertTrue(hashed(.startsWith, length: 3, digest: accentedPrefix, "héllo"))
        XCTAssertFalse(hashed(.startsWith, length: 2, digest: accentedPrefix, "héllo"))
        XCTAssertTrue(hashed(.startsWith, length: 2, digest: accentedPrefix, "héllo", negate: true), "A split code point does not match, so the negated condition does")
    }

    func testLengthsAndIndexesAboveInt32DoNotMatch() {
        // On 32-bit watchOS, `Int(UInt32.max)` traps. A value above `Int32.max` fits no string or array there.
        XCTAssertEqual(RulesPreparation.int(UInt32.max, as: Int32.self), Int32.max)
        XCTAssertEqual(RulesPreparation.int(UInt32(Int32.max) + 1, as: Int32.self), Int32.max)
        XCTAssertEqual(RulesPreparation.int(UInt32(Int32.max), as: Int32.self), Int32.max)
        XCTAssertEqual(RulesPreparation.int(7, as: Int32.self), 7)

        XCTAssertFalse(matches(["email": .string("user@example.com")]) { builder in
            var condition = UFCSHA256StringComparisonCondition()
            condition.attributeIndex = builder.attribute("email")
            condition.comparator = .startsWith
            condition.length = UInt32.max
            return .sha256StringComparison(condition)
        }, "A length longer than the attribute does not match")
        XCTAssertFalse(matches(["plans": .array([.string("pro")])]) { builder in
            var condition = UFCAttributePresenceCondition()
            condition.attributeIndex = builder.attribute("plans", Int(UInt32.max))
            condition.expectNull = false
            return .attributePresence(condition)
        }, "An index past the end is missing")
    }

    func testAttributePresence() {
        func isNull(_ expectNull: Bool, _ attributes: [String: AnyValue]) -> Bool {
            matches(attributes) { builder in
                var condition = UFCAttributePresenceCondition()
                condition.attributeIndex = builder.attribute("deleted")
                condition.expectNull = expectNull
                return .attributePresence(condition)
            }
        }
        XCTAssertTrue(isNull(true, [:]))
        XCTAssertTrue(isNull(true, ["deleted": .null]))
        XCTAssertFalse(isNull(true, ["deleted": .bool(false)]))
        XCTAssertTrue(isNull(false, ["deleted": .string("")]))
        XCTAssertFalse(isNull(false, ["deleted": .null]))
    }

    func testVersionComparators() {
        func version(_ comparator: UFCVersionComparator, _ comparand: [String], _ value: AnyValue, prerelease: [String] = []) -> Bool {
            matches(["app": value]) { builder in
                var condition = UFCVersionCondition()
                condition.attributeIndex = builder.attribute("app")
                condition.comparator = comparator
                condition.versionIndex = builder.version(comparand, prerelease: prerelease)
                return .version(condition)
            }
        }
        XCTAssertTrue(version(.equal, ["1", "2", "0"], .string("1.2")), "Missing components are zero")
        XCTAssertTrue(version(.notEqual, ["1", "2", "0"], .string("1.2.1")))
        XCTAssertTrue(version(.lessThan, ["2", "0", "0"], .string("2.0.0-rc.1")))
        XCTAssertTrue(version(.lessThanOrEqual, ["2", "0", "0"], .string("2.0.0+build.7")), "Build metadata is ignored")
        XCTAssertTrue(version(.greaterThan, ["1", "0", "0"], .string("1.0.0-beta.11"), prerelease: ["beta", "2"]))
        XCTAssertTrue(version(.greaterThanOrEqual, ["1", "0", "0"], .string("1.0.0.1")), "Extra components are compared")
        XCTAssertFalse(version(.equal, ["1", "0", "0"], .double(1)), "Only a string is a version")
        XCTAssertFalse(version(.equal, ["1", "0", "0"], .string("v1.0.0")))
        XCTAssertTrue(version(.equal, ["18446744073709551615"], .string("18446744073709551615")), "A component can be 2^64 - 1")
        XCTAssertTrue(version(.lessThan, ["1", "0", "0"], .string("1.0.0-rc-1.1"), prerelease: ["rc-1", "2"]), "An identifier can hold a hyphen")
    }

    func testStringComparators() {
        func compare(_ comparator: UFCStringComparator, _ expected: String, _ value: AnyValue?, negate: Bool = false) -> Bool {
            matches(value.map { ["path": $0] } ?? [:]) { builder in
                var condition = UFCStringComparisonCondition()
                condition.attributeIndex = builder.attribute("path")
                condition.comparator = comparator
                condition.stringIndex = builder.string(expected)
                condition.negate = negate
                return .stringComparison(condition)
            }
        }
        XCTAssertTrue(compare(.startsWith, "/api", .string("/api/v1")))
        XCTAssertTrue(compare(.endsWith, "v1", .string("/api/v1")))
        XCTAssertTrue(compare(.contains, "pi/v", .string("/api/v1")))
        XCTAssertTrue(compare(.contains, "", .string("anything")))
        XCTAssertTrue(compare(.startsWith, "/web", .string("/api/v1"), negate: true))
        XCTAssertFalse(compare(.startsWith, "/web", nil, negate: true))
        XCTAssertTrue(compare(.startsWith, "4", .int(42)))
    }

    func testAllAndAnyConditions() {
        var builder = RulesTestConfiguration()
        var us = UFCStringMembershipCondition()
        us.attributeIndex = builder.attribute("country")
        us.stringIndexes = [builder.string("US")]
        var adult = UFCNumericCondition()
        adult.attributeIndex = builder.attribute("age")
        adult.comparator = .greaterThanOrEqual
        adult.comparand = 18
        let usIndex = builder.condition(.stringMembership(us))
        let adultIndex = builder.condition(.numeric(adult))
        var allOperands = UFCConditionOperands()
        allOperands.conditionIndexes = [usIndex, adultIndex]
        let all = builder.condition(.all(allOperands))
        var emptyOperands = UFCConditionOperands()
        emptyOperands.conditionIndexes = []
        let emptyAll = builder.condition(.all(emptyOperands))
        let emptyAny = builder.condition(.any(emptyOperands))
        builder.conditionalFlag("all", targeting: all)
        builder.conditionalFlag("empty-all", targeting: emptyAll)
        builder.conditionalFlag("empty-any", targeting: emptyAny)

        XCTAssertEqual(evaluate(builder, "all", defaultValue: "", ["country": .string("US"), "age": .int(20)]).value, "match")
        XCTAssertEqual(evaluate(builder, "all", defaultValue: "", ["country": .string("US"), "age": .int(17)]).value, "fallback")
        XCTAssertEqual(evaluate(builder, "empty-all", defaultValue: "").value, "match", "An empty ALL is true")
        XCTAssertEqual(evaluate(builder, "empty-any", defaultValue: "").value, "fallback", "An empty ANY is false")
    }

    // MARK: - Attributes

    func testAttributePathsReadDictionariesAndArrays() {
        let attributes: [String: AnyValue] = ["user": .dictionary(["plans": .array([.string("free"), .string("pro")])])]
        XCTAssertTrue(matches(attributes) { builder in
            var condition = UFCStringMembershipCondition()
            condition.attributeIndex = builder.attribute("user", "plans", 1)
            condition.stringIndexes = [builder.string("pro")]
            return .stringMembership(condition)
        })
        XCTAssertFalse(matches(attributes) { builder in
            var condition = UFCAttributePresenceCondition()
            condition.attributeIndex = builder.attribute("user", "plans", 2)
            condition.expectNull = false
            return .attributePresence(condition)
        }, "An index past the end is missing")
        XCTAssertFalse(matches(attributes) { builder in
            var condition = UFCStringMembershipCondition()
            condition.attributeIndex = builder.attribute("user")
            condition.stringIndexes = [builder.string("user")]
            return .stringMembership(condition)
        }, "A dictionary has no string form")
    }

    /// As on Android, only a targeting key reference reads the targeting key. An attribute named `id` or `targetingKey`
    /// is an ordinary attribute.
    func testTheTargetingKeyIsNotAnAttribute() {
        func oneOf(_ name: String?, _ attributes: [String: AnyValue], targetingKey: String?) -> Bool {
            matches(attributes, targetingKey: targetingKey) { builder in
                var condition = UFCStringMembershipCondition()
                condition.attributeIndex = name.map { builder.attribute($0) } ?? builder.targetingKey()
                condition.stringIndexes = [builder.string("alice")]
                return .stringMembership(condition)
            }
        }
        XCTAssertTrue(oneOf(nil, [:], targetingKey: "alice"))
        XCTAssertFalse(oneOf(nil, [:], targetingKey: nil))
        XCTAssertFalse(oneOf("targetingKey", [:], targetingKey: "alice"))
        XCTAssertFalse(oneOf("id", [:], targetingKey: "alice"))
        XCTAssertTrue(oneOf("id", ["id": .string("alice")], targetingKey: "bob"))
    }

    /// The converter writes a condition C on `id` as `any(all(is_null(id), C(targeting key)), all(is_not_null(id), C(id)))`,
    /// the backend's fallback from `id` to the targeting key.
    func testTheConvertersFallbackFromIdToTheTargetingKey() {
        func oneOf(_ attributes: [String: AnyValue], targetingKey: String?) -> Bool {
            matches(attributes, targetingKey: targetingKey) { builder in
                let id = builder.attribute("id")
                let alice = builder.string("alice")
                func isAlice(_ attribute: UInt32) -> UInt32 {
                    var condition = UFCStringMembershipCondition()
                    condition.attributeIndex = attribute
                    condition.stringIndexes = [alice]
                    return builder.condition(.stringMembership(condition))
                }
                func idIsNull(_ expectNull: Bool) -> UInt32 {
                    var presence = UFCAttributePresenceCondition()
                    presence.attributeIndex = id
                    presence.expectNull = expectNull
                    return builder.condition(.attributePresence(presence))
                }
                var useTargetingKey = UFCConditionOperands()
                useTargetingKey.conditionIndexes = [idIsNull(true), isAlice(builder.targetingKey())]
                var useID = UFCConditionOperands()
                useID.conditionIndexes = [idIsNull(false), isAlice(id)]
                var either = UFCConditionOperands()
                either.conditionIndexes = [builder.condition(.all(useTargetingKey)), builder.condition(.all(useID))]
                return .any(either)
            }
        }
        XCTAssertTrue(oneOf([:], targetingKey: "alice"))
        XCTAssertTrue(oneOf(["id": .null], targetingKey: "alice"), "A null id falls back too")
        XCTAssertFalse(oneOf(["id": .string("bob")], targetingKey: "alice"), "An id attribute wins")
        XCTAssertTrue(oneOf(["id": .string("alice")], targetingKey: nil))
        XCTAssertFalse(oneOf([:], targetingKey: nil))
    }

    func testContextFromFlagsEvaluationContext() {
        var context = FlagsEvaluationContext(targetingKey: "user", attributes: ["a": .int(1)])
        XCTAssertEqual(RulesEvaluationContext(context), RulesEvaluationContext(targetingKey: "user", attributes: ["a": .int(1)]))
        context.hasTargetingKey = false
        XCTAssertNil(RulesEvaluationContext(context).targetingKey)
    }

    // MARK: - Allocations, splits and shards

    func testTimeWindowIncludesItsStartAndEnd() {
        var builder = RulesTestConfiguration()
        let on = builder.string("on")
        let off = builder.string("off")
        let start: UInt64 = 1_796_083_200_000
        let end: UInt64 = 1_796_083_201_000
        builder.flag(
            "flag",
            variations: [("on", .stringValueIndex(on)), ("off", .stringValueIndex(off))],
            allocations: [
                .make("window", partitionKeys: [.time], splits: [.make(variation: 0, ranges: [.range(start, end)])]),
                .make("fallback", splits: [.make(variation: 1)]),
            ]
        )
        func value(atMilliseconds milliseconds: Double) -> String {
            evaluate(builder, defaultValue: "", now: Date(timeIntervalSince1970: milliseconds / 1_000)).value
        }
        XCTAssertEqual(value(atMilliseconds: Double(start) - 1), "off")
        XCTAssertEqual(value(atMilliseconds: Double(start) - 0.5), "off")
        XCTAssertEqual(value(atMilliseconds: Double(start)), "on")
        XCTAssertEqual(value(atMilliseconds: Double(end)), "on", "Like the server's evaluator, the end is included")
        XCTAssertEqual(value(atMilliseconds: Double(end) + 0.5), "on", "The clock reading is compared in whole milliseconds")
        XCTAssertEqual(value(atMilliseconds: Double(end) + 1), "off")
        XCTAssertEqual(value(atMilliseconds: -1), "off", "A clock reading before 1970 is before the start")
    }

    func testShardsUseMD5OfTheSaltAndTheTargetingKey() {
        var builder = RulesTestConfiguration()
        let key = builder.targetingKey()
        let control = builder.string("control")
        let treatment = builder.string("treatment")
        // md5("flag-salt-" + subject) % 10000, computed outside the SDK: alice 5075, bob 7762.
        builder.flag(
            "flag",
            variations: [("control", .stringValueIndex(control)), ("treatment", .stringValueIndex(treatment))],
            allocations: [
                .make(
                    "experiment",
                    partitionKeys: [.shard(salt: "flag-salt-", attribute: key, totalShards: 10_000)],
                    splits: [
                        .make(variation: 0, ranges: [.range(0, 5_076)], serialID: 1, reason: .split),
                        .make(variation: 1, ranges: [.range(5_076, 10_000)], serialID: 2, reason: .split),
                    ],
                    doLog: true
                ),
            ]
        )
        let alice = evaluate(builder, defaultValue: "", targetingKey: "alice")
        XCTAssertEqual(alice.value, "control")
        XCTAssertEqual(alice.reason, .split)
        XCTAssertEqual(alice.assignment?.serialID, 1)
        let bob = evaluate(builder, defaultValue: "", targetingKey: "bob")
        XCTAssertEqual(bob.value, "treatment")
        XCTAssertEqual(bob.assignment?.serialID, 2)

        let missing = evaluate(builder, defaultValue: "default", targetingKey: nil)
        XCTAssertEqual(missing.value, "default")
        XCTAssertEqual(missing.error?.code, .targetingKeyMissing)
    }

    func testASplitWithoutShardRangesNeedsNoTargetingKey() {
        var builder = RulesTestConfiguration()
        let key = builder.targetingKey()
        let on = builder.string("on")
        builder.flag(
            "flag",
            variations: [("on", .stringValueIndex(on))],
            allocations: [
                .make("rollout", partitionKeys: [.shard(salt: "s-", attribute: key, totalShards: 100)], splits: [.make(variation: 0, ranges: [.range(nil, nil)])]),
            ]
        )
        XCTAssertEqual(evaluate(builder, defaultValue: "", targetingKey: nil).value, "on")
    }

    func testShardOnAnAttributeReportsInvalidContextWhenItIsMissing() {
        var builder = RulesTestConfiguration()
        let device = builder.attribute("device_id")
        let on = builder.string("on")
        builder.flag(
            "flag",
            variations: [("on", .stringValueIndex(on))],
            allocations: [
                .make("rollout", partitionKeys: [.shard(salt: "s-", attribute: device, totalShards: 100)], splits: [.make(variation: 0, ranges: [.range(0, 100)])]),
            ]
        )
        XCTAssertEqual(evaluate(builder, defaultValue: "", ["device_id": .string("d-1")]).value, "on")
        XCTAssertEqual(evaluate(builder, defaultValue: "", [:]).error?.code, .invalidContext)
        XCTAssertEqual(evaluate(builder, defaultValue: "", ["device_id": .array([])]).error?.code, .invalidContext)
    }

    func testTheReasonComesFromTheSplit() {
        var builder = RulesTestConfiguration()
        let on = builder.string("on")
        for (key, reason) in [("targeting", UFCReason.targetingMatch), ("split", .split), ("static", .static), ("default", .default)] {
            builder.flag(key, variations: [("on", .stringValueIndex(on))], allocations: [.make("a", splits: [.make(variation: 0, reason: reason)])])
        }
        builder.flag("unspecified", variations: [("on", .stringValueIndex(on))], allocations: [.make("a", splits: [.make(variation: 0)])])
        builder.flag("future", variations: [("on", .stringValueIndex(on))], allocations: [.make("a", splits: [.make(variation: 0, reason: UFCReason(rawValue: 42))])])

        XCTAssertEqual(evaluate(builder, "targeting", defaultValue: "").reason, .targetingMatch)
        XCTAssertEqual(evaluate(builder, "split", defaultValue: "").reason, .split)
        XCTAssertEqual(evaluate(builder, "static", defaultValue: "").reason, .static)
        XCTAssertEqual(evaluate(builder, "default", defaultValue: "").reason, .default)
        // The converter writes every reason. Like the browser SDK and Android, a missing or unknown one is UNKNOWN.
        let unspecified = evaluate(builder, "unspecified", defaultValue: "")
        XCTAssertEqual(unspecified.reason, .unknown)
        XCTAssertEqual(unspecified.value, "on")
        XCTAssertNil(unspecified.error)
        XCTAssertEqual(evaluate(builder, "future", defaultValue: "").reason, .unknown)
    }

    func testNoMatchingAllocationReturnsTheDefaultValue() {
        var builder = RulesTestConfiguration()
        builder.flag("flag", variations: [], allocations: [])
        let evaluation = evaluate(builder, defaultValue: "default")
        XCTAssertEqual(evaluation.value, "default")
        XCTAssertEqual(evaluation.reason, .default)
        XCTAssertNil(evaluation.variant)
        XCTAssertNil(evaluation.error)
    }

    // MARK: - Variation types

    func testEveryVariationType() {
        var builder = RulesTestConfiguration()
        let text = builder.string("text")
        let json = builder.json("{\"a\":[1,2.5,true,null,\"x\"]}")
        builder.flag("string", type: .string, variations: [("v", .stringValueIndex(text))], allocations: [.make("a", splits: [.make(variation: 0)])])
        builder.flag("boolean", type: .boolean, variations: [("v", .booleanValue(true))], allocations: [.make("a", splits: [.make(variation: 0)])])
        builder.flag("integer", type: .integer, variations: [("v", .integerValue(42))], allocations: [.make("a", splits: [.make(variation: 0)])])
        builder.flag("numeric", type: .numeric, variations: [("v", .numericValue(4.5))], allocations: [.make("a", splits: [.make(variation: 0)])])
        builder.flag("json", type: .json, variations: [("v", .jsonStringIndex(json))], allocations: [.make("a", splits: [.make(variation: 0)])])

        XCTAssertEqual(evaluate(builder, "string", defaultValue: "").value, "text")
        XCTAssertTrue(evaluate(builder, "boolean", defaultValue: false).value)
        XCTAssertEqual(evaluate(builder, "integer", defaultValue: 0).value, 42)
        XCTAssertEqual(evaluate(builder, "integer", defaultValue: 0.0).value, 42)
        XCTAssertEqual(evaluate(builder, "numeric", defaultValue: 0.0).value, 4.5)
        XCTAssertEqual(
            evaluate(builder, "json", defaultValue: AnyValue.null).value,
            .dictionary(["a": .array([.int(1), .double(2.5), .bool(true), .null, .string("x")])])
        )
    }

    func testTypeMismatchReturnsTheDefaultValueWithoutEvaluating() {
        var builder = RulesTestConfiguration()
        var prerequisite = UFCFlagEvaluationStringMembershipCondition()
        prerequisite.flagKeyStringIndex = builder.string("missing")
        prerequisite.variantKeyStringIndexes = [builder.string("on")]
        builder.conditionalFlag(targeting: builder.condition(.flagEvaluationStringMembership(prerequisite)))

        for evaluation in [
            evaluate(builder, defaultValue: false).error,
            evaluate(builder, defaultValue: 0).error,
            evaluate(builder, defaultValue: 0.0).error,
            evaluate(builder, defaultValue: AnyValue.null).error,
        ] {
            XCTAssertEqual(evaluation?.code, .typeMismatch)
        }
        XCTAssertTrue(evaluate(builder, defaultValue: false).dependencies.isEmpty, "A type mismatch evaluates no prerequisite")
    }

    // MARK: - Errors

    func testFlagNotFound() {
        let evaluation = evaluate(RulesTestConfiguration(), "missing", defaultValue: "default")
        XCTAssertEqual(evaluation.value, "default")
        XCTAssertEqual(evaluation.reason, .error)
        XCTAssertEqual(evaluation.error?.code, .flagNotFound)
    }

    func testFlagKeysCompareByUnicodeScalars() {
        var builder = RulesTestConfiguration()
        let on = builder.string("on")
        builder.flag("caf\u{00E9}", variations: [("on", .stringValueIndex(on))], allocations: [.make("a", splits: [.make(variation: 0)])])
        XCTAssertEqual(evaluate(builder, "caf\u{00E9}", defaultValue: "").value, "on")
        XCTAssertEqual(evaluate(builder, "cafe\u{0301}", defaultValue: "").error?.code, .flagNotFound, "Swift strings would be equal")
    }

    func testAnInvalidPartRejectsTheWholeFlag() {
        func parseError(_ message: String, file: StaticString = #filePath, line: UInt = #line, _ build: (inout RulesTestConfiguration) -> Void) {
            var builder = RulesTestConfiguration()
            build(&builder)
            let evaluation = evaluate(builder, defaultValue: "default")
            XCTAssertEqual(evaluation.value, "default", file: file, line: line)
            XCTAssertEqual(evaluation.error?.code, .parseError, file: file, line: line)
            XCTAssertEqual(evaluation.error?.message, message, file: file, line: line)
        }
        // The invalid regex is in the second allocation, which the subject never reaches.
        parseError("Invalid regular expression") { builder in
            let on = builder.string("on")
            var regex = UFCRegexCondition()
            regex.attributeIndex = builder.attribute("email")
            regex.regexIndex = builder.regex("(?=lookahead)")
            builder.flag("flag", variations: [("on", .stringValueIndex(on))], allocations: [
                .make("first", splits: [.make(variation: 0)]),
                .make("second", targeting: builder.condition(.regex(regex)), splits: [.make(variation: 0)]),
            ])
        }
        parseError("Flag requires an unsupported feature level") { builder in
            builder.flag("flag", variations: [], allocations: [])
            builder.configuration.flags["flag"]?.minimumFeatureLevel = 1
        }
        parseError("Unsupported variation type") { builder in
            builder.flag("flag", type: UFCVariationType(rawValue: 42), variations: [], allocations: [])
        }
        parseError("Split ranges do not match the partition keys") { builder in
            let on = builder.string("on")
            builder.flag("flag", variations: [("on", .stringValueIndex(on))], allocations: [.make("a", partitionKeys: [.time], splits: [.make(variation: 0)])])
        }
        parseError("Total shards must be between 1 and 4294967295") { builder in
            let on = builder.string("on")
            let key = builder.targetingKey()
            builder.flag("flag", variations: [("on", .stringValueIndex(on))], allocations: [
                .make("a", partitionKeys: [.shard(salt: "s-", attribute: key, totalShards: 0)], splits: [.make(variation: 0, ranges: [.range(nil, nil)])]),
            ])
        }
        parseError("Condition must only reference preceding conditions") { builder in
            var operands = UFCConditionOperands()
            operands.conditionIndexes = [0]
            builder.conditionalFlag(targeting: builder.condition(.all(operands)))
        }
        parseError("Invalid attribute index") { builder in
            var presence = UFCAttributePresenceCondition()
            presence.attributeIndex = 9
            builder.conditionalFlag(targeting: builder.condition(.attributePresence(presence)))
        }
        parseError("Unsupported numeric comparator") { builder in
            var numeric = UFCNumericCondition()
            numeric.attributeIndex = builder.attribute("age")
            builder.conditionalFlag(targeting: builder.condition(.numeric(numeric)))
        }
        parseError("Invalid numeric comparand") { builder in
            var numeric = UFCNumericCondition()
            numeric.attributeIndex = builder.attribute("age")
            numeric.comparator = .greaterThan
            numeric.comparand = .nan
            builder.conditionalFlag(targeting: builder.condition(.numeric(numeric)))
        }
        // Each part of a configured version must be valid on its own. Joined, the middle three would be valid versions.
        let invalidVersions: [(components: [String], prerelease: [String])] = [
            (["01", "0"], []), (["1.2", "0"], []), (["1", "0", "0-rc"], []), (["1", "0", "0"], ["alpha+build"]), (["18446744073709551616"], []),
        ]
        for (components, prerelease) in invalidVersions {
            parseError("Invalid version comparator") { builder in
                var version = UFCVersionCondition()
                version.attributeIndex = builder.attribute("app")
                version.comparator = .equal
                version.versionIndex = builder.version(components, prerelease: prerelease)
                builder.conditionalFlag(targeting: builder.condition(.version(version)))
            }
        }
        parseError("Flag evaluation key must not be empty") { builder in
            var prerequisite = UFCFlagEvaluationStringMembershipCondition()
            prerequisite.flagKeyStringIndex = builder.string("")
            prerequisite.variantKeyStringIndexes = [builder.string("on")]
            builder.conditionalFlag(targeting: builder.condition(.flagEvaluationStringMembership(prerequisite)))
        }
        parseError("Flag evaluation condition must list variant keys") { builder in
            var prerequisite = UFCFlagEvaluationStringMembershipCondition()
            prerequisite.flagKeyStringIndex = builder.string("other")
            prerequisite.negate = true
            builder.conditionalFlag(targeting: builder.condition(.flagEvaluationStringMembership(prerequisite)))
        }
        parseError("Unsupported condition") { builder in
            builder.conditionalFlag(targeting: builder.condition(.all(UFCConditionOperands())))
            builder.configuration.conditions[0].kind = nil
        }
    }

    /// Like the server's evaluator and Android, an invalid variation fails only the evaluations that select it.
    func testAnInvalidVariationFailsOnlyTheEvaluationsThatSelectIt() {
        var builder = RulesTestConfiguration()
        var vip = UFCAttributePresenceCondition()
        vip.attributeIndex = builder.attribute("vip")
        vip.expectNull = false
        let isVIP = builder.condition(.attributePresence(vip))
        // A VIP subject gets variation 0. Other subjects get the variation of `split`.
        func flag(_ key: String, type: UFCVariationType, variations: [(key: String, value: UFCVariation.Value)], split: UFCSplit = .make(variation: 1)) {
            builder.flag(key, type: type, variations: variations, allocations: [
                .make("vip", targeting: isVIP, splits: [.make(variation: 0)]),
                .make("others", splits: [split]),
            ])
        }
        let on = builder.string("on")
        flag("mismatch", type: .string, variations: [("on", .stringValueIndex(on)), ("bad", .booleanValue(true))])
        flag("index", type: .string, variations: [("on", .stringValueIndex(on))], split: .make(variation: 3))
        flag("key", type: .string, variations: [("on", .stringValueIndex(on)), ("bad", .stringValueIndex(on))])
        builder.configuration.flags["key"]?.variations[1].keyStringIndex = 999
        flag("infinite", type: .numeric, variations: [("on", .numericValue(1.5)), ("bad", .numericValue(.infinity))])
        flag("json", type: .json, variations: [("on", .jsonStringIndex(builder.json("{\"a\":1}"))), ("bad", .jsonStringIndex(builder.json("{not json")))])

        func check<T: FlagValue & Equatable>(_ key: String, defaultValue: T, served: T, message: String, file: StaticString = #filePath, line: UInt = #line) {
            let selectsValid = evaluate(builder, key, defaultValue: defaultValue, ["vip": .bool(true)])
            XCTAssertEqual(selectsValid.value, served, file: file, line: line)
            XCTAssertNil(selectsValid.error, file: file, line: line)
            let selectsInvalid = evaluate(builder, key, defaultValue: defaultValue)
            XCTAssertEqual(selectsInvalid.value, defaultValue, file: file, line: line)
            XCTAssertEqual(selectsInvalid.error, RulesEvaluationError(code: .parseError, message: message), file: file, line: line)
        }
        check("mismatch", defaultValue: "default", served: "on", message: "Variation value does not match flag variation type")
        check("index", defaultValue: "default", served: "on", message: "Invalid split variation index")
        check("key", defaultValue: "default", served: "on", message: "Invalid variation key index")
        check("infinite", defaultValue: 0.0, served: 1.5, message: "Numeric variation value is not finite")
        check("json", defaultValue: AnyValue.null, served: .dictionary(["a": .int(1)]), message: "JSON variation value is invalid")
    }

    /// Conditions nest up to 64 levels under an allocation, counting the leaf conditions, as on Android.
    func testConditionsNestUpTo64Levels() {
        func evaluation(levels: Int, emptyBottom: Bool = false) -> RulesEvaluation<String> {
            var builder = RulesTestConfiguration()
            var presence = UFCAttributePresenceCondition()
            presence.attributeIndex = builder.attribute("a")
            var index = emptyBottom ? builder.condition(.any(UFCConditionOperands())) : builder.condition(.attributePresence(presence))
            for _ in 1..<levels {
                var operands = UFCConditionOperands()
                operands.conditionIndexes = [index]
                index = builder.condition(.all(operands))
            }
            builder.conditionalFlag(targeting: index)
            return evaluate(builder, defaultValue: "")
        }
        XCTAssertEqual(evaluation(levels: 64).value, "fallback")
        XCTAssertNil(evaluation(levels: 64).error)
        XCTAssertNil(evaluation(levels: 64, emptyBottom: true).error, "An empty ANY is one level, like a leaf")
        XCTAssertEqual(evaluation(levels: 65).error, RulesEvaluationError(code: .parseError, message: "Conditions are nested too deeply"))
        XCTAssertEqual(evaluation(levels: 65, emptyBottom: true).error?.code, .parseError)
        XCTAssertEqual(evaluation(levels: 200).error?.code, .parseError)
    }

    /// Like Android, a time range can hold any 64-bit bound. A start that is never reached is not an error.
    func testATimeRangeAcceptsAny64BitBound() {
        var builder = RulesTestConfiguration()
        let on = builder.string("on")
        let off = builder.string("off")
        builder.flag("flag", variations: [("on", .stringValueIndex(on)), ("off", .stringValueIndex(off))], allocations: [
            .make("never", partitionKeys: [.time], splits: [.make(variation: 0, ranges: [.range(.max, nil)])]),
            .make("always", partitionKeys: [.time], splits: [.make(variation: 1, ranges: [.range(0, .max)])]),
        ])
        let evaluation = evaluate(builder, defaultValue: "")
        XCTAssertNil(evaluation.error)
        XCTAssertEqual(evaluation.value, "off")
    }

    // MARK: - Assignments

    /// The server's evaluator in production accepts any 32-bit serial ID. Its newer evaluator rejects a negative one, and
    /// this test follows the one in production.
    func testANegativeSerialIDIsServed() {
        var builder = RulesTestConfiguration()
        let on = builder.string("on")
        builder.flag("flag", variations: [("on", .stringValueIndex(on))], allocations: [.make("a", splits: [.make(variation: 0, serialID: .min)])])
        let evaluation = evaluate(builder, defaultValue: "")
        XCTAssertEqual(evaluation.value, "on")
        XCTAssertEqual(evaluation.assignment?.serialID, Int(Int32.min))
    }

    func testAssignmentOfAServedVariation() {
        var builder = RulesTestConfiguration()
        let on = builder.string("on")
        builder.configuration.observeFullEvaluationData = true
        let features: [UFCFeature] = [
            .make("holdout", .stringValue("q3"), destinations: ["HOOK", "EXPOSURE"]),
            .make("weight", .numberValue(0.5), destinations: ["EVALUATION", "TELEMETRY"]),
            .make("holdout", .boolValue(true), destinations: ["HOOK"]),
            .make("", .boolValue(true), destinations: ["HOOK"]),
            .make("nowhere", .boolValue(true), destinations: [""]),
            .make("valueless", nil, destinations: ["HOOK"]),
        ]
        let split = UFCSplit.make(variation: 0, serialID: 7, reason: .static, features: features)
        builder.flag("flag", variations: [("on", .stringValueIndex(on))], allocations: [.make("allocation", splits: [split], doLog: true)])
        let evaluation = evaluate(builder, defaultValue: "")
        var expected = FlagAssignment(allocationKey: "allocation", variationKey: "on", variation: .string("on"), reason: "STATIC", doLog: true, serialID: 7)
        expected.observeFullEvaluationData = true
        // The invalid features are skipped, and the first valid one wins for a repeated key.
        expected.features = [
            SplitFeature(key: "holdout", value: .string("q3"), destinations: ["HOOK", "EXPOSURE"]),
            SplitFeature(key: "weight", value: .double(0.5), destinations: ["EVALUATION", "TELEMETRY"]),
        ]
        XCTAssertEqual(evaluation.variant, "on")
        XCTAssertEqual(evaluation.assignment, expected)
        XCTAssertEqual(evaluation.assignment?.features.hookMetadata(), ["__dd_feature.holdout": .string("q3")])
        XCTAssertEqual(evaluation.evaluationTimestampMs, 1_796_083_200_123)
        XCTAssertTrue(evaluation.observeFullEvaluationData)
    }

    func testADefaultOrErrorResultHasNoAssignment() {
        let evaluation = evaluate(RulesTestConfiguration(), "missing", defaultValue: 0)
        XCTAssertNil(evaluation.assignment)
        XCTAssertEqual(evaluation.evaluationTimestampMs, 1_796_083_200_123)
        XCTAssertFalse(evaluation.observeFullEvaluationData)
    }

    // MARK: - Dependent flags

    /// `root` serves `match` when `prerequisite` serves one of `variants`, otherwise `fallback`.
    private func dependentFlag(_ builder: inout RulesTestConfiguration, _ key: String, on prerequisite: String, variants: [String], negate: Bool = false) {
        var condition = UFCFlagEvaluationStringMembershipCondition()
        condition.flagKeyStringIndex = builder.string(prerequisite)
        condition.variantKeyStringIndexes = variants.map { builder.string($0) }
        condition.negate = negate
        builder.conditionalFlag(key, targeting: builder.condition(.flagEvaluationStringMembership(condition)))
    }

    private func staticFlag(_ builder: inout RulesTestConfiguration, _ key: String, variant: String = "on", doLog: Bool = true) {
        let value = builder.string(variant)
        builder.flag(key, variations: [(variant, .stringValueIndex(value))], allocations: [.make("static", splits: [.make(variation: 0)], doLog: doLog)])
    }

    func testDependentFlagTraceMarksTheSelectedPrerequisites() {
        var builder = RulesTestConfiguration()
        staticFlag(&builder, "leaf")
        dependentFlag(&builder, "middle", on: "leaf", variants: ["on"])
        dependentFlag(&builder, "root", on: "middle", variants: ["match"])
        dependentFlag(&builder, "rejected", on: "leaf", variants: ["off"])

        let root = evaluate(builder, "root", defaultValue: "")
        XCTAssertEqual(root.value, "match")
        XCTAssertEqual(root.dependencies.map(\.flagKey), ["leaf", "middle"])
        XCTAssertEqual(root.dependencies.map(\.isPresentInAssignment), [true, true])

        let rejected = evaluate(builder, "rejected", defaultValue: "")
        XCTAssertEqual(rejected.value, "fallback")
        XCTAssertEqual(rejected.dependencies.map(\.isPresentInAssignment), [false])
    }

    func testDependentFlagFailures() {
        var builder = RulesTestConfiguration()
        dependentFlag(&builder, "missing-root", on: "missing", variants: ["on"])
        dependentFlag(&builder, "cycle-a", on: "cycle-b", variants: ["match"])
        dependentFlag(&builder, "cycle-b", on: "cycle-a", variants: ["match"])
        builder.flag("unassigned", variations: [], allocations: [])
        dependentFlag(&builder, "unassigned-root", on: "unassigned", variants: ["on"])
        let key = builder.targetingKey()
        let on = builder.string("on")
        builder.flag("sharded", variations: [("on", .stringValueIndex(on))], allocations: [
            .make("a", partitionKeys: [.shard(salt: "s-", attribute: key, totalShards: 2)], splits: [.make(variation: 0, ranges: [.range(0, 2)])]),
        ])
        dependentFlag(&builder, "sharded-root", on: "sharded", variants: ["on"])

        let missing = evaluate(builder, "missing-root", defaultValue: "default")
        XCTAssertEqual(missing.value, "default")
        XCTAssertEqual(missing.error, RulesEvaluationError(code: .general, message: "prerequisite flag \"missing\" failed: prerequisite flag is missing"))
        XCTAssertEqual(missing.dependencies, [
            RulesDependencyEvaluation(flagKey: "missing", outcome: .failed(.init(code: .flagNotFound, message: "prerequisite flag is missing")), isPresentInAssignment: false),
        ])

        let cycle = evaluate(builder, "cycle-a", defaultValue: "default")
        XCTAssertEqual(cycle.error?.code, .general)
        XCTAssertEqual(cycle.dependencies.map(\.flagKey), ["cycle-b"])

        XCTAssertEqual(evaluate(builder, "unassigned-root", defaultValue: "").error?.code, .general)

        // Like the browser SDK and Android, the prerequisite keeps TARGETING_KEY_MISSING, and the requested flag reports GENERAL.
        let sharded = evaluate(builder, "sharded-root", defaultValue: "", targetingKey: nil)
        XCTAssertEqual(sharded.error, RulesEvaluationError(code: .general, message: "prerequisite flag \"sharded\" failed: Targeting key is required for split evaluation"))
        XCTAssertEqual(sharded.dependencies.first?.outcome, .failed(.init(code: .targetingKeyMissing, message: "Targeting key is required for split evaluation")))
    }

    func testMaxDependencyDepth() {
        func rootValue(maxDepth: UInt64?) -> RulesEvaluation<String> {
            var builder = RulesTestConfiguration()
            staticFlag(&builder, "leaf")
            dependentFlag(&builder, "middle", on: "leaf", variants: ["on"])
            dependentFlag(&builder, "root", on: "middle", variants: ["match"])
            if let maxDepth {
                var parameters = UFCEvaluatorParams()
                parameters.maxDependencyDepth = maxDepth
                builder.configuration.evaluatorParams = parameters
            }
            return evaluate(builder, "root", defaultValue: "default")
        }
        XCTAssertEqual(rootValue(maxDepth: nil).value, "match", "The default depth is 10")
        XCTAssertEqual(rootValue(maxDepth: 2).value, "match")
        XCTAssertEqual(rootValue(maxDepth: 1).error?.code, .general)
        XCTAssertEqual(rootValue(maxDepth: 0).error?.code, .general)
        XCTAssertEqual(rootValue(maxDepth: 255).value, "match")
        XCTAssertEqual(rootValue(maxDepth: 256).error?.code, .general, "Like the server's evaluator, a depth above 255 rejects every dependency")
        XCTAssertEqual(RulesEvaluator(configuration: UFCFlagsConfiguration()).maxDependencyDepth, 10)
    }

    /// Like the server's `EvaluatorParams`: an absent depth is 10, and a present depth that is not from 0 to 255 is 0.
    /// `max_dependency_depth` has explicit presence, so the decoder tells an absent depth from a depth of 0.
    func testMaxDependencyDepthFromTheProtobuf() throws {
        func depth(_ bytes: [UInt8]) throws -> Int {
            RulesEvaluator(configuration: try RulesConfigurationDecoder.decode(Data(bytes))).maxDependencyDepth
        }
        // Field 11 is `evaluator_params`, and its field 1 is `max_dependency_depth`.
        XCTAssertEqual(try depth([]), 10, "No evaluator parameters")
        XCTAssertEqual(try depth([0x5A, 0x00]), 10, "Evaluator parameters without a depth")
        XCTAssertEqual(try depth([0x5A, 0x02, 0x08, 0x00]), 0, "A depth of 0 is present")
        XCTAssertEqual(try depth([0x5A, 0x02, 0x08, 0x03]), 3)
        XCTAssertEqual(try depth([0x5A, 0x03, 0x08, 0xFF, 0x01]), 255)
        XCTAssertEqual(try depth([0x5A, 0x03, 0x08, 0x80, 0x02]), 0, "256 is out of range")
        XCTAssertEqual(try depth([0x5A, 0x0B, 0x08, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x01]), 0, "2^64 - 1 is out of range")
    }

    func testAPrerequisiteIsEvaluatedOncePerEvaluation() {
        var builder = RulesTestConfiguration()
        staticFlag(&builder, "leaf")
        var first = UFCFlagEvaluationStringMembershipCondition()
        first.flagKeyStringIndex = builder.string("leaf")
        first.variantKeyStringIndexes = [builder.string("on")]
        var second = first
        second.variantKeyStringIndexes = [builder.string("off")]
        second.negate = true
        var operands = UFCConditionOperands()
        operands.conditionIndexes = [builder.condition(.flagEvaluationStringMembership(first)), builder.condition(.flagEvaluationStringMembership(second))]
        builder.conditionalFlag("root", targeting: builder.condition(.all(operands)))

        let root = evaluate(builder, "root", defaultValue: "")
        XCTAssertEqual(root.value, "match")
        XCTAssertEqual(root.dependencies.count, 1)
    }

    // MARK: - Experimentation opt-out

    /// 2026-10-19T12:00:00Z, the default cutoff of `futureOnly(_:)`.
    private let cutoffSeconds: Int64 = 1_792_411_200

    private func futureOnly(_ timestamp: String = "2026-10-19T12:00:00Z") throws -> ExperimentationOptOut {
        .futureExperimentsOnly(cutoff: try OptOutInstant(rfc3339: timestamp))
    }

    /// `flag` serves `experiment` from an allocation that logs exposures, otherwise `feature`.
    private func experimentFlag(activation: UFCTimestamp?) -> RulesTestConfiguration {
        var builder = RulesTestConfiguration()
        let experimentValue = builder.string("experiment")
        let featureValue = builder.string("feature")
        builder.flag("flag", variations: [("experiment", .stringValueIndex(experimentValue)), ("feature", .stringValueIndex(featureValue))], allocations: [
            .make("experiment", splits: [.make(variation: 0)], doLog: true, activation: activation),
            .make("feature", splits: [.make(variation: 1)]),
        ])
        return builder
    }

    func testImmediateOptOutSkipsEveryAllocationThatLogsExposures() throws {
        let builder = experimentFlag(activation: .make(seconds: cutoffSeconds - 86_400))
        XCTAssertEqual(evaluate(builder, defaultValue: "").value, "experiment")
        XCTAssertEqual(evaluate(builder, defaultValue: "", optOut: .immediate).value, "feature")
        XCTAssertEqual(evaluate(builder, defaultValue: "", optOut: try futureOnly()).value, "experiment", "The experiment started before the cutoff")

        // The opt-out applies before targeting and sharding: the skipped allocation needs no targeting key.
        var sharded = RulesTestConfiguration()
        let key = sharded.targetingKey()
        let experimentValue = sharded.string("experiment")
        let featureValue = sharded.string("feature")
        sharded.flag("flag", variations: [("experiment", .stringValueIndex(experimentValue)), ("feature", .stringValueIndex(featureValue))], allocations: [
            .make("experiment", partitionKeys: [.shard(salt: "s-", attribute: key, totalShards: 10)], splits: [.make(variation: 0, ranges: [.range(0, 10)])], doLog: true),
            .make("feature", splits: [.make(variation: 1)]),
        ])
        XCTAssertEqual(evaluate(sharded, defaultValue: "", targetingKey: nil).error?.code, .targetingKeyMissing)
        let skipped = evaluate(sharded, defaultValue: "", targetingKey: nil, optOut: .immediate)
        XCTAssertEqual(skipped.value, "feature")
        XCTAssertNil(skipped.error)
    }

    func testFutureExperimentsOnlyOptOutComparesTheActivationWithTheCutoff() throws {
        func value(activation: UFCTimestamp?, cutoff: String = "2026-10-19T12:00:00Z") throws -> String {
            evaluate(experimentFlag(activation: activation), defaultValue: "", optOut: try futureOnly(cutoff)).value
        }
        XCTAssertEqual(try value(activation: .make(seconds: cutoffSeconds - 1, nanos: 999_999_999)), "experiment", "Before the cutoff")
        XCTAssertEqual(try value(activation: .make(seconds: cutoffSeconds)), "feature", "At the cutoff")
        XCTAssertEqual(try value(activation: .make(seconds: cutoffSeconds + 1)), "feature", "After the cutoff")
        XCTAssertEqual(try value(activation: nil), "feature", "A missing activation is skipped")
        // Instants compare to the nanosecond, as in the browser SDK.
        XCTAssertEqual(try value(activation: .make(seconds: cutoffSeconds), cutoff: "2026-10-19T12:00:00.000000001Z"), "experiment")
        XCTAssertEqual(try value(activation: .make(seconds: cutoffSeconds, nanos: 1), cutoff: "2026-10-19T12:00:00.000000001Z"), "feature")
        XCTAssertEqual(try value(activation: .make(seconds: cutoffSeconds - 1), cutoff: "2026-10-19T08:00:00-04:00"), "experiment", "The cutoff is 12:00:00Z")
        XCTAssertEqual(try value(activation: .make(seconds: cutoffSeconds), cutoff: "2026-10-19T08:00:00-04:00"), "feature")

        // An allocation that logs no exposures is never skipped.
        var builder = RulesTestConfiguration()
        let on = builder.string("on")
        builder.flag("flag", variations: [("on", .stringValueIndex(on))], allocations: [.make("feature", splits: [.make(variation: 0)], activation: nil)])
        XCTAssertEqual(evaluate(builder, defaultValue: "", optOut: try futureOnly()).value, "on")
        XCTAssertEqual(evaluate(builder, defaultValue: "", optOut: .immediate).value, "on")
    }

    /// Like the browser SDK, a future-experiments-only policy fails a flag with an invalid activation, even in an
    /// allocation that is not reached or logs no exposures. The other policies never read activations.
    func testAnInvalidActivationFailsTheFlagOnlyForAFutureExperimentsOnlyOptOut() throws {
        var builder = RulesTestConfiguration()
        let feature = builder.string("feature")
        builder.flag("flag", variations: [("feature", .stringValueIndex(feature))], allocations: [
            .make("feature", splits: [.make(variation: 0)]),
            .make("unreached", splits: [.make(variation: 0)], activation: .make(seconds: cutoffSeconds, nanos: 1_000_000_000)),
        ])
        let failed = evaluate(builder, defaultValue: "default", optOut: try futureOnly())
        XCTAssertEqual(failed.value, "default")
        XCTAssertEqual(failed.error, RulesEvaluationError(code: .parseError, message: "Invalid randomization activation timestamp"))
        XCTAssertEqual(evaluate(builder, defaultValue: "default").value, "feature")
        XCTAssertEqual(evaluate(builder, defaultValue: "default", optOut: .immediate).value, "feature")
        XCTAssertEqual(evaluate(builder, defaultValue: false, optOut: try futureOnly()).error?.code, .typeMismatch, "The type is checked first")

        // A prerequisite fails the same way, and the requested flag reports GENERAL.
        dependentFlag(&builder, "root", on: "flag", variants: ["feature"])
        let root = evaluate(builder, "root", defaultValue: "", optOut: try futureOnly())
        XCTAssertEqual(root.error?.code, .general)
        XCTAssertEqual(root.dependencies.first?.outcome, .failed(.init(code: .parseError, message: "Invalid randomization activation timestamp")))
    }

    /// The browser SDK's range for a protobuf activation: 0001-01-01T00:00:00Z to 9999-12-31T23:59:59.999999999Z.
    func testRandomizationActivationRange() {
        XCTAssertEqual(RulesRandomizationActivation(nil), .missing)
        XCTAssertEqual(RulesRandomizationActivation(.make(seconds: -62_135_596_800)), .valid(seconds: -62_135_596_800, nanoseconds: 0))
        XCTAssertEqual(RulesRandomizationActivation(.make(seconds: 253_402_300_799, nanos: 999_999_999)), .valid(seconds: 253_402_300_799, nanoseconds: 999_999_999))
        XCTAssertEqual(RulesRandomizationActivation(.make(seconds: -62_135_596_801)), .invalid)
        XCTAssertEqual(RulesRandomizationActivation(.make(seconds: 253_402_300_800)), .invalid)
        XCTAssertEqual(RulesRandomizationActivation(.make(seconds: 0, nanos: -1)), .invalid)
        XCTAssertEqual(RulesRandomizationActivation(.make(seconds: 0, nanos: 1_000_000_000)), .invalid)
    }

    /// A prerequisite is evaluated with the same policy. Here its only allocation is skipped, so it has no variant.
    func testAPrerequisiteUsesTheSameOptOut() {
        var builder = RulesTestConfiguration()
        let experiment = builder.string("experiment")
        builder.flag("flag", variations: [("experiment", .stringValueIndex(experiment))], allocations: [.make("experiment", splits: [.make(variation: 0)], doLog: true)])
        dependentFlag(&builder, "root", on: "flag", variants: ["experiment"])
        XCTAssertEqual(evaluate(builder, "root", defaultValue: "").value, "match")
        let root = evaluate(builder, "root", defaultValue: "", optOut: .immediate)
        XCTAssertEqual(root.error, RulesEvaluationError(code: .general, message: "prerequisite flag \"flag\" failed: prerequisite flag evaluation returned no variant"))
    }

    // MARK: - Concurrency

    func testConcurrentEvaluations() {
        var builder = RulesTestConfiguration()
        var regex = UFCRegexCondition()
        regex.attributeIndex = builder.attribute("email")
        regex.regexIndex = builder.regex("@example\\.com$")
        builder.conditionalFlag(targeting: builder.condition(.regex(regex)))
        let evaluator = RulesEvaluator(configuration: builder.configuration)
        let results = ReadWriteLockedArray()
        DispatchQueue.concurrentPerform(iterations: 200) { iteration in
            let email = iteration.isMultiple(of: 2) ? "user\(iteration)@example.com" : "user\(iteration)@example.org"
            let value = evaluator.evaluate(flagKey: "flag", defaultValue: "", context: .init(targetingKey: "s", attributes: ["email": .string(email)]), now: now).value
            results.append(value == (iteration.isMultiple(of: 2) ? "match" : "fallback"))
        }
        XCTAssertEqual(results.values.count, 200)
        XCTAssertTrue(results.values.allSatisfy { $0 })
    }
}

private final class ReadWriteLockedArray {
    private let lock = NSLock()
    private var storage: [Bool] = []

    var values: [Bool] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func append(_ value: Bool) {
        lock.lock()
        storage.append(value)
        lock.unlock()
    }
}
