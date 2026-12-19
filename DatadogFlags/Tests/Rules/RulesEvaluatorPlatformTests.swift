/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2019-Present Datadog, Inc.
 */

import XCTest

@_spi(Internal)
@testable import DatadogFlags

/// Places where JavaScript, Swift and the server's evaluator (Rust) can disagree. Each test follows the server's
/// evaluator, so a subject gets the same result on the device and in a precomputed assignment. Expected values
/// come from Rust (`f64` `Display` and `parse`, and the `regex` crate at 1.13.1), not from this SDK.
final class RulesEvaluatorPlatformTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_796_083_200)

    // swiftlint:disable:next function_default_parameter_at_end
    private func evaluate<T: FlagValue>(_ builder: RulesTestConfiguration, _ flagKey: String = "flag", defaultValue: T, _ attributes: [String: AnyValue] = [:], now: Date? = nil) -> RulesEvaluation<T> {
        RulesEvaluator(configuration: builder.configuration)
            .evaluate(flagKey: flagKey, defaultValue: defaultValue, context: .init(targetingKey: "subject", attributes: attributes), now: now ?? self.now)
    }

    /// Whether `ONE_OF [expected]` matches the attribute.
    private func isOneOf(_ value: AnyValue, _ expected: String) -> Bool {
        var builder = RulesTestConfiguration()
        var condition = UFCStringMembershipCondition()
        condition.attributeIndex = builder.attribute("value")
        condition.stringIndexes = [builder.string(expected)]
        builder.conditionalFlag(targeting: builder.condition(.stringMembership(condition)))
        return evaluate(builder, defaultValue: "", ["value": value]).value == "match"
    }

    /// Whether `value > comparand` matches the attribute.
    private func isGreater(_ value: AnyValue, than comparand: Double) -> Bool {
        var builder = RulesTestConfiguration()
        var condition = UFCNumericCondition()
        condition.attributeIndex = builder.attribute("value")
        condition.comparator = .greaterThan
        condition.comparand = comparand
        builder.conditionalFlag(targeting: builder.condition(.numeric(condition)))
        return evaluate(builder, defaultValue: "", ["value": value]).value == "match"
    }

    private func regex(_ pattern: String, negate: Bool = false) -> (String) -> String {
        var builder = RulesTestConfiguration()
        var condition = UFCRegexCondition()
        condition.attributeIndex = builder.attribute("value")
        condition.regexIndex = builder.regex(pattern)
        condition.negate = negate
        builder.conditionalFlag(targeting: builder.condition(.regex(condition)))
        let evaluator = RulesEvaluator(configuration: builder.configuration)
        return { text in
            let evaluation = evaluator.evaluate(flagKey: "flag", defaultValue: "default", context: .init(targetingKey: "subject", attributes: ["value": .string(text)]), now: self.now)
            return evaluation.error?.code.rawValue ?? evaluation.value
        }
    }

    /// The result of a regex condition on an attribute of any type.
    private func regexOnValue(_ pattern: String, _ value: AnyValue) -> String {
        var builder = RulesTestConfiguration()
        var condition = UFCRegexCondition()
        condition.attributeIndex = builder.attribute("value")
        condition.regexIndex = builder.regex(pattern)
        builder.conditionalFlag(targeting: builder.condition(.regex(condition)))
        let evaluation = evaluate(builder, defaultValue: "default", ["value": value])
        return evaluation.error?.code.rawValue ?? evaluation.value
    }

    // MARK: - Numbers as strings

    /// JavaScript writes `30.0` as `"30"` and Swift as `"30.0"`. The server writes Rust's `f64` `Display`, which is
    /// JavaScript's digits without an exponent: `1e21` is `"1000000000000000000000"` (JavaScript `"1e+21"`).
    func testNumbersBecomeStringsLikeTheServer() {
        XCTAssertTrue(isOneOf(.double(30.0), "30"))
        XCTAssertFalse(isOneOf(.double(30.0), "30.0"))
        XCTAssertTrue(isOneOf(.int(30), "30"))
        XCTAssertTrue(isOneOf(.double(30.5), "30.5"))
        XCTAssertTrue(isOneOf(.double(0.1 + 0.2), "0.30000000000000004"))
        XCTAssertTrue(isOneOf(.double(1e21), "1000000000000000000000"))
        XCTAssertTrue(isOneOf(.double(1e-7), "0.0000001"))
        XCTAssertTrue(isOneOf(.double(-0.0), "-0"), "JavaScript writes -0 as \"0\"")
        XCTAssertTrue(isOneOf(.bool(true), "true"))

        let rustDisplay: [(Double, String)] = [
            (30, "30"), (-1.5, "-1.5"), (100, "100"), (0.001, "0.001"), (1e-5, "0.00001"), (2.5e-8, "0.000000025"),
            (1e15, "1000000000000000"), (1e16, "10000000000000000"), (123e18, "123000000000000000000"),
            (123_456_789.123, "123456789.123"), (Double(9_007_199_254_740_993 as Int), "9007199254740992"), (4_294_967_296, "4294967296"),
            (.infinity, "inf"), (-.infinity, "-inf"), (.nan, "NaN"),
            (5e-324, "0." + String(repeating: "0", count: 323) + "5"),
            (.greatestFiniteMagnitude, "17976931348623157" + String(repeating: "0", count: 292)),
        ]
        for (value, expected) in rustDisplay {
            XCTAssertEqual(RulesCoercion.string(from: value), expected)
        }
    }

    // MARK: - Integers above 2^53

    /// Native SDKs can hold integers above 2^53, and an integer variation keeps all 64 bits. The browser rejects these
    /// values with `PARSE_ERROR`. The server writes them exactly.
    func testIntegerVariationsKeepAll64Bits() {
        var builder = RulesTestConfiguration()
        builder.flag("big", type: .integer, variations: [("v", .integerValue(9_007_199_254_740_993))], allocations: [.make("a", splits: [.make(variation: 0)])])
        builder.flag("max", type: .integer, variations: [("v", .integerValue(.max))], allocations: [.make("a", splits: [.make(variation: 0)])])
        let json = builder.json("{\"id\":9007199254740993,\"min\":-9223372036854775808}")
        builder.flag("json", type: .json, variations: [("v", .jsonStringIndex(json))], allocations: [.make("a", splits: [.make(variation: 0)])])

        XCTAssertEqual(evaluate(builder, "big", defaultValue: 0).value, 9_007_199_254_740_993)
        XCTAssertEqual(evaluate(builder, "max", defaultValue: 0).value, .max)
        XCTAssertEqual(evaluate(builder, "big", defaultValue: 0.0).error?.code, .typeMismatch, "No Double is exactly 2^53 + 1")
        XCTAssertEqual(evaluate(builder, "json", defaultValue: AnyValue.null).value, .dictionary(["id": .int(9_007_199_254_740_993), "min": .int(.min)]))
    }

    func testJSONVariationsNestedDeeperThan100LevelsFailWithoutDecoding() {
        // `JSONDecoder` and `AnyValue` recurse once per level: a 400-deep array overflowed a 512 KB thread in Debug.
        func nested(_ depth: Int) -> String { String(repeating: "[", count: depth) + String(repeating: "]", count: depth) }
        var builder = RulesTestConfiguration()
        let allowed = builder.json(nested(100))
        let tooDeep = builder.json(nested(101))
        let inString = builder.json("[\"" + String(repeating: "[", count: 200) + "\"]")
        builder.flag("allowed", type: .json, variations: [("v", .jsonStringIndex(allowed))], allocations: [.make("a", splits: [.make(variation: 0)])])
        builder.flag("too-deep", type: .json, variations: [("v", .jsonStringIndex(tooDeep))], allocations: [.make("a", splits: [.make(variation: 0)])])
        builder.flag("in-string", type: .json, variations: [("v", .jsonStringIndex(inString))], allocations: [.make("a", splits: [.make(variation: 0)])])

        XCTAssertNil(evaluate(builder, "allowed", defaultValue: AnyValue.null).error)
        XCTAssertEqual(evaluate(builder, "too-deep", defaultValue: AnyValue.null).error?.code, .parseError)
        XCTAssertNil(evaluate(builder, "in-string", defaultValue: AnyValue.null).error, "Brackets in a string are not nesting")
        XCTAssertEqual(RulesPreparation.jsonNesting(#"{"a":[1,{"b":"]]"}]}"#), 3)
    }

    func testJSONVariationsWithRawNULsFailWithoutDecoding() {
        // `JSONDecoder` reads text with NUL bytes as UTF-16 or UTF-32, which the UTF-8 nesting check does not scan.
        var builder = RulesTestConfiguration()
        let utf16 = builder.json("[\u{0}1\u{0}]\u{0}")
        builder.flag("utf16", type: .json, variations: [("v", .jsonStringIndex(utf16))], allocations: [.make("a", splits: [.make(variation: 0)])])

        XCTAssertEqual(evaluate(builder, "utf16", defaultValue: AnyValue.null).error?.code, .parseError)
    }

    func testIntegerVariationsAboveIntAreNotRoundedOn32BitWatches() {
        // On 32-bit watchOS, `Int` holds at most `Int32.max`. `Int32` stands in for that `Int` here.
        func reads(_ value: Int64) -> (variation: FlagAssignment.Variation, double: Double?) {
            let variation = RulesPreparation.integerVariation(value, as: Int32.self)
            let assignment = FlagAssignment(allocationKey: "a", variationKey: "v", variation: variation, reason: "STATIC", doLog: false)
            return (variation, assignment.variation(as: Double.self))
        }
        XCTAssertEqual(reads(7).variation, .integer(7))
        XCTAssertEqual(reads(1 << 40).variation, .double(1_099_511_627_776))
        XCTAssertEqual(reads(1 << 40).double, 1_099_511_627_776)
        XCTAssertNil(reads(9_007_199_254_740_993).double, "No Double is exactly 2^53 + 1, as on 64-bit platforms")
        XCTAssertEqual(RulesPreparation.integerVariation(9_007_199_254_740_993, as: Int.self), .integer(9_007_199_254_740_993))
    }

    /// The server reads every attribute number as a `Double` (`f64`), for numeric and string conditions alike, so an
    /// integer attribute above 2^53 is rounded before it is compared or written as a string. The device does the same,
    /// so both modes give the same result: 2^53 + 1 is the string `"9007199254740992"`.
    func testIntegerAttributesAbove2Pow53CompareAsDoubles() {
        XCTAssertFalse(isOneOf(.int(9_007_199_254_740_993), "9007199254740993"))
        XCTAssertTrue(isOneOf(.int(9_007_199_254_740_993), "9007199254740992"))
        XCTAssertFalse(isGreater(.int(9_007_199_254_740_993), than: 9_007_199_254_740_992))
        XCTAssertEqual(regex("^9007199254740992$")(String(9_007_199_254_740_993)), "fallback", "A string attribute keeps its digits")
        XCTAssertEqual(regexOnValue("^9007199254740992$", .int(9_007_199_254_740_993)), "match")
        XCTAssertEqual(regexOnValue("3$", .int(9_007_199_254_740_993)), "fallback")
        XCTAssertEqual(RulesCoercion.string(from: .int(.max)), "9223372036854776000", "Rust prints 2^63 as an f64 this way")
    }

    // MARK: - Numeric strings

    /// A string attribute converts as the server's evaluator in production reads it, with Rust's `f64` `parse`: a decimal
    /// number, or `inf`, `infinity` or `nan` in any case, and an out-of-range decimal is an infinity or zero. Swift's
    /// `Double(_:)` alone would also accept hexadecimal `"0x10"`. The server's newer evaluator rejects non-finite values,
    /// and this test follows the one in production.
    func testNumericStrings() {
        let rustParse: [(String, Double?)] = [
            ("5", 5), ("+5", 5), ("-5", -5), (".5", 0.5), ("5.", 5), ("5e1", 50), ("5E+1", 50), ("1.e5", 100_000), ("-.5", -0.5),
            ("00012", 12), ("1e-400", 0), ("9007199254740993", 9_007_199_254_740_992),
            ("1e400", .infinity), ("-1e400", -.infinity), ("Infinity", .infinity), ("-Infinity", -.infinity), ("+inf", .infinity),
            ("inf", .infinity), ("INFINITY", .infinity), ("inF", .infinity),
            ("infinit", nil), ("infinityy", nil), ("+-inf", nil), ("in f", nil),
            ("0x10", nil), ("0b1", nil), (" 5", nil), ("5 ", nil), ("1_000", nil), ("\u{0663}", nil), ("", nil),
            ("1e", nil), ("e5", nil), (".", nil), ("+", nil), ("1e+", nil),
        ]
        for (text, expected) in rustParse {
            XCTAssertEqual(RulesCoercion.number(from: .string(text)), expected, text)
        }
        for text in ["NaN", "nan", "nAn", "-NaN", "+nan"] {
            XCTAssertEqual(RulesCoercion.number(from: .string(text))?.isNaN, true, text)
        }
        XCTAssertTrue(isGreater(.string("10"), than: 5))
        XCTAssertTrue(isGreater(.string("Infinity"), than: 5))
        XCTAssertTrue(isGreater(.string("1e400"), than: .greatestFiniteMagnitude))
        XCTAssertFalse(isGreater(.string("-Infinity"), than: -.greatestFiniteMagnitude))
        XCTAssertFalse(isGreater(.string("0x10"), than: 5), "Swift's Double(\"0x10\") is 16")
        XCTAssertFalse(isGreater(.string("NaN"), than: -.infinity), "A NaN never matches")
    }

    // MARK: - Integer and double reads

    /// A number reads as `Int` or `Double` only when the conversion is exact, as for precomputed assignments.
    func testIntegerAndDoubleReads() {
        var builder = RulesTestConfiguration()
        for (key, value) in [("three", 3.0), ("fraction", 2.5), ("negative-zero", -0.0), ("huge", 1e300), ("two-pow-60", 1_152_921_504_606_846_976.0)] {
            builder.flag(key, type: .numeric, variations: [("v", .numericValue(value))], allocations: [.make("a", splits: [.make(variation: 0)])])
        }
        builder.flag("integer", type: .integer, variations: [("v", .integerValue(3))], allocations: [.make("a", splits: [.make(variation: 0)])])

        XCTAssertEqual(evaluate(builder, "three", defaultValue: 0).value, 3)
        XCTAssertEqual(evaluate(builder, "fraction", defaultValue: 0).error?.code, .typeMismatch)
        XCTAssertEqual(evaluate(builder, "fraction", defaultValue: 0.0).value, 2.5)
        XCTAssertEqual(evaluate(builder, "negative-zero", defaultValue: 1).value, 0)
        XCTAssertEqual(evaluate(builder, "huge", defaultValue: 0).error?.code, .typeMismatch)
        XCTAssertEqual(evaluate(builder, "two-pow-60", defaultValue: 0).error?.code, .typeMismatch, "As for a precomputed flag, a Double above 2^53 does not read as Int")
        XCTAssertEqual(evaluate(builder, "integer", defaultValue: 0.0).value, 3)
        XCTAssertEqual(evaluate(builder, "fraction", defaultValue: 0).value, 0, "A mismatch returns the default value")
    }

    // MARK: - Regular expressions

    /// Regex conditions use the server's dialect (the Rust `regex` crate), not JavaScript's or ICU's. `RulesRegexTests`
    /// covers the dialect. The browser rewrites only a leading flag group and `[:alnum:]` before it uses `RegExp`.
    func testRegexConditionsUseTheServersDialect() {
        XCTAssertEqual(regex("ab(?i)c")("abC"), "match", "The browser fails to compile a flag group that is not leading")
        XCTAssertEqual(regex("^[[:alpha:]]+$")("\u{00E9}"), "fallback", "POSIX classes are ASCII-only")
        XCTAssertEqual(regex("\\.test$")("site.test\n"), "fallback", "ICU also matches $ before a final line feed")
        XCTAssertEqual(regex("^\\d+$")("\u{0663}"), "match", "JavaScript's \\d is ASCII-only")
        XCTAssertEqual(regex("(?=a)a")("a"), "PARSE_ERROR", "The server rejects look-around, and JavaScript accepts it")
        XCTAssertEqual(regex("^(a+)+$", negate: true)("aaab"), "match", "A negated pattern matches a value that it does not match")
    }

    // MARK: - Dates and time zones

    /// Allocation times are Unix milliseconds and the clock reading is a `Date`, an instant, so neither the device's
    /// time zone nor a formatted date's zone changes the result. A wall-clock time in another zone is another instant.
    func testTimeWindowsCompareInstants() throws {
        var builder = RulesTestConfiguration()
        let on = builder.string("on")
        let off = builder.string("off")
        // 2026-12-01T00:00:00Z to 2026-12-01T01:00:00Z.
        builder.flag("flag", variations: [("on", .stringValueIndex(on)), ("off", .stringValueIndex(off))], allocations: [
            .make("window", partitionKeys: [.time], splits: [.make(variation: 0, ranges: [.range(1_796_083_200_000, 1_796_086_800_000)])]),
            .make("fallback", splits: [.make(variation: 1)]),
        ])
        func value(at timestamp: String) throws -> String {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let date = try XCTUnwrap(formatter.date(from: timestamp), timestamp)
            return evaluate(builder, defaultValue: "", now: date).value
        }
        XCTAssertEqual(try value(at: "2026-12-01T00:30:00.000Z"), "on")
        XCTAssertEqual(try value(at: "2026-12-01T14:30:00.000+14:00"), "on", "The same instant in UTC+14")
        XCTAssertEqual(try value(at: "2026-11-30T12:30:00.000-12:00"), "on", "The same instant in UTC-12")
        XCTAssertEqual(try value(at: "2026-12-01T00:30:00.000+14:00"), "off", "The same wall-clock time in UTC+14")
        XCTAssertEqual(try value(at: "2026-12-01T01:00:00.000Z"), "on", "The end is included")
        XCTAssertEqual(try value(at: "2026-12-01T01:00:00.001Z"), "off")
        XCTAssertEqual(try value(at: "2026-11-30T23:59:59.999Z"), "off")
    }

    /// The evaluation timestamp is Unix milliseconds, rounded down like JavaScript's `Date.now()`.
    func testEvaluationTimestampIsUnixMilliseconds() {
        let evaluation = evaluate(RulesTestConfiguration(), "missing", defaultValue: "", now: Date(timeIntervalSince1970: 1_796_083_200.9999))
        XCTAssertEqual(evaluation.evaluationTimestampMs, 1_796_083_200_999)
        XCTAssertEqual(evaluate(RulesTestConfiguration(), "missing", defaultValue: "", now: Date(timeIntervalSince1970: -0.5)).evaluationTimestampMs, -500)
    }

    // MARK: - Unicode strings

    /// Swift compares strings with canonical equivalence: `"é"` equals `"e\u{301}"`, and `"e\u{301}"` does not start with
    /// `"e"`. JavaScript, Rust and the configuration compare Unicode scalars, so the evaluator does too.
    func testStringsCompareByUnicodeScalars() {
        XCTAssertFalse(isOneOf(.string("e\u{0301}"), "\u{00E9}"))
        XCTAssertTrue(isOneOf(.string("\u{00E9}"), "\u{00E9}"))

        var builder = RulesTestConfiguration()
        var startsWith = UFCStringComparisonCondition()
        startsWith.attributeIndex = builder.attribute("value")
        startsWith.comparator = .startsWith
        startsWith.stringIndex = builder.string("cafe")
        builder.conditionalFlag(targeting: builder.condition(.stringComparison(startsWith)))
        XCTAssertEqual(evaluate(builder, defaultValue: "", ["value": .string("cafe\u{0301}")]).value, "match")

        // Attribute names are exact too.
        var nameBuilder = RulesTestConfiguration()
        var presence = UFCAttributePresenceCondition()
        presence.attributeIndex = nameBuilder.attribute("caf\u{00E9}")
        nameBuilder.conditionalFlag(targeting: nameBuilder.condition(.attributePresence(presence)))
        XCTAssertEqual(evaluate(nameBuilder, defaultValue: "", ["cafe\u{0301}": .bool(true)]).value, "fallback")
        XCTAssertEqual(evaluate(nameBuilder, defaultValue: "", ["caf\u{00E9}": .bool(true)]).value, "match")
    }

    /// Hashed values use the UTF-8 bytes as provided, without normalization.
    func testSHA256UsesTheUTF8BytesAsProvided() {
        // sha256("salt" + "é") with the precomposed and the decomposed "é", computed outside the SDK.
        let precomposed = Data(hex: "39c03ef9dea665591b8340cca4a2792a25587a02afea1999fb641c268840ae2b")
        let decomposed = Data(hex: "6d88a84be7df2f8fb99d336550b125454422ff0b72145fb50a2f4ff22f52cb19")
        var builder = RulesTestConfiguration()
        var condition = UFCSHA256MembershipCondition()
        condition.attributeIndex = builder.attribute("value")
        condition.salt = Data("salt".utf8)
        condition.sha256 = [precomposed]
        builder.conditionalFlag(targeting: builder.condition(.sha256Membership(condition)))
        XCTAssertEqual(evaluate(builder, defaultValue: "", ["value": .string("\u{00E9}")]).value, "match")
        XCTAssertEqual(evaluate(builder, defaultValue: "", ["value": .string("e\u{0301}")]).value, "fallback")
        condition.sha256 = [decomposed]
        builder.configuration.conditions[0].kind = .sha256Membership(condition)
        XCTAssertEqual(evaluate(builder, defaultValue: "", ["value": .string("e\u{0301}")]).value, "match")

        // sha256("salt" + "30") and sha256("salt" + "true"): numbers and booleans are hashed as their strings.
        var numbers = RulesTestConfiguration()
        var hashedNumber = UFCSHA256MembershipCondition()
        hashedNumber.attributeIndex = numbers.attribute("value")
        hashedNumber.salt = Data("salt".utf8)
        hashedNumber.sha256 = [
            Data(hex: "abc94605db36d4152547f907eef8200ab891fda8af8fae1d2e2cbbeaf7803239"),
            Data(hex: "910bee3e76f3b98a4296add95da6a6ea236b3313a02506cdc9e1ef0e7ce048c8"),
        ]
        numbers.conditionalFlag(targeting: numbers.condition(.sha256Membership(hashedNumber)))
        XCTAssertEqual(evaluate(numbers, defaultValue: "", ["value": .double(30.0)]).value, "match")
        XCTAssertEqual(evaluate(numbers, defaultValue: "", ["value": .bool(true)]).value, "match")
    }
}
